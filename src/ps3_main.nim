## PS3 host entry points. The C shim owns RSX, pad and sysutil; everything
## below is the same save/content/simulation/renderer core used by the host
## tools, driven at an exact 1/60 s step by the C frame loop.

import std/[options, sets, strformat, strutils, tables]
import stardew_ps3/fileio
import stardew_ps3/save_xml
import stardew_ps3/content/[actions, data, map, warps]
import stardew_ps3/content/machines as machine_content
import stardew_ps3/render/[intro_view, scene, texture, uv]
import stardew_ps3/sim/[calendar, collision, crafting, dialogue, fatigue, festival, items, machines, model, npc_facade, resources, rng, shop, weather, world]
from stardew_ps3/sim/movement import warpLookahead
import stardew_ps3/platform/ps3_api
import stardew_ps3/ui/[dialogue, game_menu, hud, intro, layout, machine_adapter, machine_ui, shipping_summary, shop_helpers, sleep_prompt, stamina_hud, ux_hints, ux_machine]

type
  LocationKind = enum
    locationFarm
    locationFarmHouse
    locationBusStop
    locationTown
    locationSeedShop

  Sfx = enum
    sfxNone = 0
    sfxHoe
    sfxWater
    sfxSeeds
    sfxHarvest
    sfxPickup
    sfxCoin
    sfxDoorOpen
    sfxDoorClose
    sfxToolSwap
    sfxSelect
    sfxShip
    sfxBusDoor
    sfxCancel
    sfxGrassStep
    sfxWoodStep
    sfxStoneStep

  WarpEntry = object
    sourceX, sourceY: int
    target: LocationKind
    targetX, targetY: int

  ShopMenuMode = enum
    shopBrowse   ## scrolling the stock list, choosing quantity
    shopSell     ## scrolling the player's inventory to sell

const
  AssetRoot = "/app_home/assets"
  ## Spare texture-bank slot that holds the splash atlas while the intro runs
  ## (TextureBank has 15 slots; the farm uses 0..10 and the menu none extra).
  IntroSlot = 14
  SavePath = "/app_home/save.xml"
  ## Seed save shipped inside the package. It is copied to SavePath only when no
  ## player save exists, so reinstalling or updating the package never
  ## overwrites a save that already lives on the console.
  DefaultSavePath = "/app_home/save_default.xml"
  DefaultScreenWidth = 1280
  DefaultScreenHeight = 720
  MaxCommands = 8192
  FadeStep = 16

var
  gSaveDocument: SaveDocument
  gWorld: FarmWorld
  gView: FarmView
  ## Wave 2 NPC registry handle (opaque distinct int from sim/npc_facade).
  ## -1 means "no runtime allocated yet"; every accessor in the facade treats
  ## an invalid handle as empty, so early-return paths stay safe.
  gNpcHandle = NpcHandle(-1)
  gFarmMap: GameMap
  gHouseMap: GameMap
  gBusMap: GameMap
  gTownMap: GameMap
  gSeedShopMap: GameMap
  gContent: ContentData
  # Wave 2 social core: per-NPC dialogue tables keyed by character name,
  # each holding the Dictionary<string,string> shape vanilla loads from
  # Characters/Dialogue/<Name> (NPC.cs:438-472). Populated with hand-authored
  # placeholders until tools/assetdump extracts the real XNB payloads; the
  # resolver falls back to $neutral when a contextual key is missing, exactly
  # as loadCurrentDialogue does (NPC.cs:3940-3950).
  gDialogues: Table[string, Table[string, string]]
  # Wave 3 weather seam: flat Characters/Dialogue/rainy payload keyed by NPC
  # name (loadCurrentDialogue consults it before the season/bare ladder when
  # isRaining && NextBool, NPC.cs:3868-3880). Empty table disables the override
  # entirely, matching a missing rainy.xnb in vanilla.
  gRainyLines: Table[string, string]
  # Wave 3 stochastic weather: Data/LocationContexts WeatherConditions table
  # dumped by tools/assetdump into data/location_contexts.json. Empty table
  # keeps the anchor-only roll in sim/model.nim's applyWeatherForNewDay, so a
  # pre-dump install still produces correct early-game skies; once loaded,
  # the world's weatherReroll hook overrides that result with vanilla's
  # declarative condition ladder (LocationWeather.cs:171-178) on every new
  # day, sleep or debug advance alike.
  gLocationContexts: Table[string, LocationContext]
  # Wave 3 festivals + birthdays: Data/Festivals/FestivalDates joined with each
  # per-id "conditions" row (Event.tryToLoadFestivalData, Event.cs:4312+), and
  # Data/PassiveFestivals flattened by tools/assetdump's dynamic-dispatch
  # block. Both optional like every other dump artifact; empty tables disable
  # the two short-circuits that run BEFORE WeatherConditions in vanilla
  # (LocationWeather.cs:158-170) without changing any other behavior.
  gFestivals: seq[FestivalInfo]
  gPassiveFestivals: Table[string, PassiveFestivalInfo]
  gLocation = locationFarm
  gWarps: array[LocationKind, seq[MapWarp]]
  gClock: GameClock
  gError = ""
  ## Init failure stage for hardware diagnosis: 1 = save unreadable,
  ## 2 = asset/view error, 3 = exception. main.c paints the failure colour.
  gErrorStage = 0
  gStatus = ""
  gStatusTicks = 0
  gNoticeTicks = 0
  gPresentationHz = 60
  gScreenWidth = DefaultScreenWidth
  gScreenHeight = DefaultScreenHeight
  # D-pad edges for menu navigation. Vanilla menus act on key/button *presses*
  # (IClickableMenu.receiveKeyPress / receiveGamePadButton, Game1.cs:4885),
  # never on a held direction, so the shop and crafting lists move one row per
  # tap instead of once per 60 Hz frame.
  gPrevHeldUp = false
  gPrevHeldDown = false
  gPrevHeldLeft = false
  gPrevHeldRight = false
  # Farmer walk cycle, presentation only. The sim owns position; this phase
  # only selects the sprite cell (three atlas frames interleaved [A,N,B,N]).
  gWalkTicks = 0
  gWalkPhase = 1
  # Auto-run is the vanilla option default (Options.cs:679), so the farmer
  # moves at speed 5 unless a walk modifier is wired later.
  gAutoRun = true
  gFade = 0
  gFadeDirection = 0
  gPendingWarp: Option[WarpEntry]
  gWarpArmed = true
  gStepDistance = 0.0'f32
  gVolumeHudTicks = 0
  gLastTouchTileX = -1
  gLastTouchTileY = -1
  # Shop menu state. The stock list is rebuilt whenever the menu opens so it
  # always reflects the current date (season/year gates) and gold; per-session
  # finite-stock decrements live in gShopEntries until the menu closes.
  gShopOpen = false
  gShopId = ""
  gShopMode = shopBrowse
  gShopEntries: seq[StockEntry]
  gShopCursor = 0
  gShopScroll = 0
  # Wave 2 social core. The dialogue trigger is a one-shot interaction, not a
  # modal menu yet (no DialogueBox render exists), so it lives as two globals
  # instead of extending the gShopOpen boolean pattern that cannot scale to
  # store/dialogue/inventory/pause at once. gDialogueNpcIndex is -1 whenever no
  # conversation is in flight; the tick() early-return below owns routing.
  gDialogueNpcIndex = -1
  # Modal DialogueBox state (Wave 2 social core). Vanilla types text one
  # character per ~30 ms and advances pages on Cross (Menus/DialogueBox.cs
  # characterDelay / numberOfCharactersDisplayed); we approximate with a
  # frame-counted reveal driven off the same 60 Hz fixed step so typing speed
  # is framerate-independent. The resolved line lives here until the box closes,
  # at which point it resets to "" and gDialogueNpcIndex returns to -1.
  gDialogueCharsShown = 0
  gDialogueTypingTicks = 0
  # The decorated line split into '#' pages (Dialogue.cs:597), then wrapped and
  # subdivided so no page overflows the box. Each page is a list of pre-wrapped
  # lines; gDialoguePageLines is the page being revealed and gDialoguePageChars
  # its flat length (each newline counts as one character). tickDialogueInput
  # advances gDialoguePageIndex on Cross until the last page dismisses the box.
  gDialoguePages: seq[seq[string]] = @[]
  gDialoguePageIndex = 0
  gDialoguePageLines: seq[string] = @[]
  gDialoguePageChars = 0
  gShopQuantity = 1
  # Wave 4 crafting menu. gCraftRecipes mirrors CraftingPage.GetRecipesToDisplay
  # (known recipes in Data/CraftingRecipes order); gCraftReady caches the
  # ingredient probe so row drawing stays allocation-free. Both rebuild on open
  # and after every craft, because crafting is the only thing that can change
  # readiness while the menu is up.
  gCraftOpen = false
  gCraftRecipes: seq[string]
  gCraftReady: seq[bool]
  gCraftCursor = 0
  gCraftScroll = 0
  # GameMenu (Start/Circle). Pure state lives in ui/game_menu; this is only the
  # live instance. gExitRequested is the Nim->C hand-off for the Exit tab's
  # Quit row (Start no longer quits directly).
  gGameMenu: GameMenuState
  gExitRequested = false
  # ConcernedApe splash. It owns the screen until the 5 s timeline ends or the
  # player skips it with Cross/Start; the world does not tick while it shows.
  # Slot 14 is the intro atlas (Minigames_TitleButtons_intro.rgba); it is
  # uploaded once at boot and released from the bank when the splash ends.
  gIntro = initIntro()
  gIntroActive = true
  gIntroBound = false
  gIntroShades = false
  ## Boot breadcrumbs written to /app_home/boot.log (sdv_log) so a hardware
  ## launch that dies before the first visible frame still shows how far it
  ## got. Each flag keeps the log to one line per phase.
  gLoggedFirstFrame = false
  gLoggedFirstWorldTick = false
  gFrameCount = 0
  ## Diagnostic stage fill: after the splash the frame loop paints the screen
  ## solid blue for 1.5 s before the world is drawn. Seeing the blue proves the
  ## intro finished and the crash is in the world draw; no blue means the app
  ## died on the intro-to-world transition. Remove once hardware boot is fixed.
  gStageFillTicks = 0
  # Bed sleep confirmation. Vanilla turns the FarmHouse bed action into a
  # Yes/No QuestionDialogue (GameLocation.cs:3786) and only Sleep_Yes reaches
  # startSleep (:12380). The pure choice/routing lives in ui/sleep_prompt; this
  # pair only tracks whether the prompt owns the pad and which answer is lit.
  gSleepConfirmOpen = false
  gSleepChoice = sleepYes
  # Previous D-pad state for the sleep prompt. Navigation is press-driven, so
  # a held direction flips Yes/No once instead of every 60 Hz frame.
  gSleepNavUpPrev = false
  gSleepNavDownPrev = false
  # Machine interaction session. The pure ux_machine flow owns the mode,
  # pending confirmation and notice lifetime; ps3_main only tracks which
  # placed machine is currently faced and caches the line to draw.
  gMachineUx: MachineUxState
  gMachineFocus = -1
  gMachineRules: MachineRuleSet
  gMachinePrompt = ""
  # Re-entrancy guard for the synchronous collapse hand-off. FarmWorld.passedOut
  # is the once-per-day latch (cleared by the next advanceToNextDay); this bool
  # only stops the same frame from starting a second pass-out while the first
  # one is still running.
  gPassOutHandling = false
  # Overnight shipping report. beginNextDay already sold the bin and credited
  # the money (Game1.cs:8050-8078); this modal is informational only and is
  # cleared when the player closes it (Game1.cs:9112-9122). Pages are cached on
  # open so the draw path never rebuilds the row list per frame.
  gShippingOpen: ShippingSummaryState
  gShippingPages: seq[seq[ShippingRow]] = @[]
  # Vanilla clock HUD cache (DayTimeMoneyBox). The face, date, time, money dial
  # and season/weather icons are static between clock ticks / day rollovers /
  # purchases / season changes, so the command list is rebuilt only when one of
  # those inputs changes and copied verbatim into the frame buffer otherwise.
  # The transient overlays (volume, status notice) still draw every frame.
  gHudCache: seq[Rsx2dCmd]
  gHudCacheLen = 0
  gHudCacheValid = false
  gHudKeyTime = -1
  gHudKeyDay = -1
  gHudKeyMoney = -1
  gHudKeySeason = -1
  gHudKeyRaining = false
  gHudKeyPassing = false

proc sdvError*(): cstring {.exportc: "sdv_error", cdecl.} =
  gError.cstring

proc sdvErrorStage*(): cint {.exportc: "sdv_error_stage", cdecl.} =
  cint(gErrorStage)

proc setStatus(message: string) =
  gStatus = message
  gStatusTicks = 180

proc locationName(location: LocationKind): string =
  case location
  of locationFarm: "Farm"
  of locationFarmHouse: "FarmHouse"
  of locationBusStop: "Bus Stop"
  of locationTown: "Town"
  of locationSeedShop: "Pierre's"

proc locationFromName(name: string): Option[LocationKind] =
  case name
  of "Farm": some(locationFarm)
  of "FarmHouse": some(locationFarmHouse)
  of "BusStop": some(locationBusStop)
  of "Town": some(locationTown)
  of "SeedShop": some(locationSeedShop)
  else: none(LocationKind)

proc mapFor(location: LocationKind): GameMap =
  case location
  of locationFarm: gFarmMap
  of locationFarmHouse: gHouseMap
  of locationBusStop: gBusMap
  of locationTown: gTownMap
  of locationSeedShop: gSeedShopMap

proc ensureLocationMap(location: LocationKind) =
  ## Town is already close to the PS3's 128 MiB heap limit during startup.
  ## SeedShop is only needed after a successful door action, so defer its
  ## JSON/property-table allocation until then instead of penalizing every
  ## Farm/Town boot.
  if location == locationSeedShop and gSeedShopMap.width == 0:
    gSeedShopMap = loadMap(AssetRoot & "/maps/SeedShop.json")
    gWarps[locationSeedShop] = warps.parseWarps(gSeedShopMap)
    sdvLog("seed shop map parsed")

proc playSfx(sfx: Sfx) =
  if sfx != sfxNone:
    sdvAudioPlay(cint(ord(sfx)))

proc seasonTrack(prefix: string): string =
  let index = ((gWorld.state.date.day - 1) mod 3) + 1
  prefix & $index

proc musicForLocation(): string =
  case gLocation
  of locationFarm, locationBusStop:
    case gWorld.state.date.season
    of Spring: seasonTrack("spring")
    of Summer: seasonTrack("summer")
    of Fall: seasonTrack("fall")
    of Winter: seasonTrack("winter")
  of locationTown:
    if gWorld.state.date.season == Winter:
      "winter_day_ambient"
    else:
      "springtown"
  of locationFarmHouse, locationSeedShop:
    ""

proc refreshMusic() =
  let track = musicForLocation()
  if track.len == 0:
    sdvAudioMusic(nil)
  else:
    sdvAudioMusic(track.cstring)

proc sdvMusicRefresh*() {.exportc: "sdv_music_refresh", cdecl.} =
  if not gWorld.isNil:
    refreshMusic()

const
  ## Vanilla walk animations advance every 200 ms scaled by intervalModifier
  ## (FarmerSprite.cs:1183-1211, Farmer.cs:8551). At run speed the modifier
  ## lands near 165 ms, i.e. ten 60 Hz ticks.
  WalkFrameTicks = 10
  ## The four-phase sprite cycle interleaves steps with the neutral frame.
  WalkPhaseFrames = [0, 1, 2, 1]

proc advanceWalkAnimation(up, down, left, right: bool) =
  ## Presentation-only walk cycle. A held direction keeps animating even when
  ## a wall blocks the step, mirroring Farmer.updateMovementAnimation, which
  ## keys off movementDirections rather than a successful MovePositionImpl.
  if not (up or down or left or right):
    gWalkTicks = 0
    gWalkPhase = 1
    return
  inc gWalkTicks
  if gWalkTicks >= WalkFrameTicks:
    gWalkTicks = 0
    gWalkPhase = (gWalkPhase + 1) mod WalkPhaseFrames.len

proc updateFootsteps(oldX, oldY: float32) =
  ## Integrate actual movement instead of counting ticks.  The test harness
  ## sends repeated short arrow taps, so a tick-counted step would reset during
  ## each release gap even though the farmer is walking.
  gStepDistance += abs(gWorld.state.farmer.positionX - oldX) +
                   abs(gWorld.state.farmer.positionY - oldY)
  if gStepDistance >= 80.0'f32:
    gStepDistance = 0.0'f32
    # One completed walk step feeds Game1.stats.StepsTaken, the cumulative
    # component of tomorrow's weather seed (_newDayAfterFade, Game1.cs:7854).
    inc gWorld.state.farmer.stepsTaken
    case gLocation
    of locationFarmHouse, locationSeedShop:
      playSfx(sfxWoodStep)
    of locationTown:
      playSfx(sfxStoneStep)
    else:
      playSfx(sfxGrassStep)

proc uploadTextureSlot(bank: var TextureBank, slot: int) =
  sdvPump()
  if slot < 0 or slot >= bank.len:
    return
  let texture = bank[slot]
  if texture.width <= 0 or texture.height <= 0:
    return
  let pixelCount = texture.width * texture.height
  if texture.rgba.len < pixelCount * 4:
    return
  var words = newSeq[uint32](pixelCount)
  for i in 0 ..< pixelCount:
    let offset = i * 4
    let a = uint32(texture.rgba[offset + 3])
    let r = uint32(texture.rgba[offset])
    let g = uint32(texture.rgba[offset + 1])
    let b = uint32(texture.rgba[offset + 2])
    words[i] = (a shl 24) or (r shl 16) or (g shl 8) or b
  if rsx2dSetTextureSlot(cint(slot), cint(texture.width),
                         cint(texture.height), addr words[0]) == 0:
    setStatus("texture slot " & $slot & " failed")

proc uploadTextureBank(bank: var TextureBank) =
  for slot in 0 ..< bank.len:
    bank.uploadTextureSlot(slot)

proc releaseTexturePixels(bank: var TextureBank) =
  ## RGBA pixels are only needed to upload. The renderer reads width/height
  ## from the bank afterwards, so dropping the CPU copy right after the upload
  ## returns ~12.7 MB at the peak of the boot on the 128 MiB PS3 heap.
  for slot in 0 ..< bank.len:
    if bank[slot].rgba.len > 0:
      bank[slot].rgba = @[]

proc safeSpawn(map: GameMap, x, y, fallbackX, fallbackY: int):
    tuple[x, y: int] =
  if map.isRectPassable(farmerBox(x, y)):
    return (x, y)
  if map.isRectPassable(farmerBox(fallbackX, fallbackY)):
    return (fallbackX, fallbackY)
  (x, y)

proc defaultSpawn(location: LocationKind): tuple[x, y: int] =
  case location
  of locationFarm: (64 * 64, 16 * 64)
  of locationFarmHouse: (3 * 64, 11 * 64)
  of locationBusStop: (11 * 64, 23 * 64)
  of locationTown: (0, 54 * 64)
  of locationSeedShop: (6 * 64, 29 * 64)

proc useLocation(location: LocationKind, spawnX, spawnY: int,
                 initial = false) =
  ensureLocationMap(location)
  gLocation = location
  sdvPump()
  sdvLog(("location " & locationName(location)).cstring)
  gWorld.map = mapFor(location)
  # GameLocation.loadObjects only runs from the map constructor, never when a
  # location is restored from XML (GameLocation.cs:1549-1566). The port mirrors
  # that with objectsLoaded: a save with a Farm node keeps exactly the litter
  # it had, and only a brand-new Farm gets the Paths spawn.
  if location == locationFarm and not gWorld.state.farm.objectsLoaded:
    gWorld.state.farm.objects = spawnPathsLitter(
      gWorld.map, gWorld.state.date.season, gWorld.rng)
    gWorld.state.farm.objectsLoaded = true
    sdvLog(("farm litter spawned: " &
            $gWorld.state.farm.objects.len).cstring)
  let fallback = defaultSpawn(location)
  let spawn = safeSpawn(gWorld.map, spawnX, spawnY,
                        fallback.x, fallback.y)
  gWorld.state.farmer.positionX = float32(spawn.x)
  gWorld.state.farmer.positionY = float32(spawn.y)
  if not initial:
    gWorld.state.farmer.facing = 2
  let farmLike = location == locationFarm or
    location == locationFarmHouse
  let indoor = location == locationFarmHouse or location == locationSeedShop
  # Release the previous map's texture bank before allocating the new one.
  # Warping between large seasonal maps otherwise peaks above the 128 MiB
  # PS3 heap even though the steady-state footprint fits.
  gView = default(FarmView)
  gView = loadFarmView(AssetRoot, gWorld.map,
                       indoor = indoor,
                       farmer = gWorld.state.farmer,
                       mapSlotStart = (if farmLike: 2 else: 1),
                       loadFarmTextures = farmLike,
                       season = (if indoor: ""
                                 else: seasonName(gWorld.state.date.season)))
  if gView.error.len > 0:
    gError = gView.error
  uploadTextureBank(gView.bank)
  releaseTexturePixels(gView.bank)
  gWorld.notice = ""
  gStepDistance = 0.0'f32
  # GameLocation uses a sentinel lastTouchActionLocation. On the first tick
  # on a tile it evaluates Back.TouchAction once; after leaving the tile it
  # clears the sentinel and waits for the next tick before evaluating again.
  gLastTouchTileX = -1
  gLastTouchTileY = -1
  gWarpArmed = initial
  refreshMusic()
  if not initial:
    setStatus("Entered " & locationName(location))

proc rebindSeasonalView(initial: bool) =
  ## B2: recompose the texture bank for the CURRENT season without a warp.
  ## useLocation already does this on entry; day advance and sleep must do it
  ## too, otherwise crossing spring->summer shows stale seasonal sheets until
  ## the next door transition (ps3_main.nim rebind site in useLocation).
  let farmLike = gLocation == locationFarm or gLocation == locationFarmHouse
  let indoor = gLocation == locationFarmHouse or gLocation == locationSeedShop
  # Release the previous bank before allocating the new one so warping between
  # large seasonal maps never peaks above the 128 MiB PS3 heap.
  gView = default(FarmView)
  gView = loadFarmView(AssetRoot, gWorld.map,
                       indoor = indoor,
                       farmer = gWorld.state.farmer,
                       mapSlotStart = (if farmLike: 2 else: 1),
                       loadFarmTextures = farmLike,
                       season = (if indoor: ""
                                 else: seasonName(gWorld.state.date.season)))
  if gView.error.len > 0:
    gError = gView.error
  uploadTextureBank(gView.bank)
  releaseTexturePixels(gView.bank)
  refreshMusic()

proc saveNow() =
  if gSaveDocument.isNil or gWorld.isNil:
    return
  gSaveDocument.setGameState(gWorld.state)
  if writeTextFile(SavePath, gSaveDocument.toXml()):
    setStatus("Saved")
  else:
    setStatus("Save failed")

proc doorAhead(): bool =
  if gLocation != locationFarmHouse and gLocation != locationFarm:
    return false
  let target = frontTile(int(gWorld.state.farmer.positionX),
                         int(gWorld.state.farmer.positionY),
                         gWorld.facing)
  if gLocation == locationFarmHouse:
    target.x in 2 .. 4 and target.y in 10 .. 11 and
      gWorld.state.farmer.facing == 2
  else:
    target.x in 63 .. 65 and target.y in 14 .. 16 and
      gWorld.state.farmer.facing == 0

proc beginWarp(target: LocationKind, targetX, targetY: int,
               sound = sfxNone) =
  if gFadeDirection != 0 or gPendingWarp.isSome:
    return
  gPendingWarp = some(WarpEntry(target: target, targetX: targetX,
                                targetY: targetY))
  gFadeDirection = 1
  gWarpArmed = false
  playSfx(sound)

proc beginDoorWarp() =
  if gLocation == locationFarmHouse:
    beginWarp(locationFarm, 64, 15, sfxDoorOpen)
  elif gLocation == locationFarm:
    beginWarp(locationFarmHouse, 3, 11, sfxDoorOpen)

proc showActionNotice(message: string) =
  gWorld.notice = message
  gNoticeTicks = 150

# --- social core ---------------------------------------------------------------
#
# NPC.checkAction's first-conversation-of-the-day grant lives in
# sim/dialogue.conversationFriendship (grantConversationFriendship,
# NPC.cs:2923-2937; Farmer.changeFriendship clamps the total, Farmer.cs:5589).
# talkToNpc below applies it and then opens the modal, so a repeat conversation
# the same day still shows the line but awards no extra points.

proc openDialogueLine(line: string): bool

proc talkToNpc(index: int) =
  ## Grant the daily first-talk friendship bonus and open the speech modal for
  ## the villager at spawn index `index`. The grant fires only once per day
  ## (sim/dialogue.conversationFriendship); a later conversation the same day
  ## reopens the dialogue and repeats the line without extra points.
  if int(gNpcHandle) == -1:
    return
  # Dialogue/friendship/schedule data is keyed by the internal Data/Characters
  # name ("Penny"). displayName is a localized UI token, so it must never be a
  # lookup key; resolve it separately only for the visible notice/header.
  let internalName = npcInternalName(gNpcHandle, index)
  if internalName.len == 0:
    return
  var displayName = npcName(gNpcHandle, index)
  if displayName.len == 0:
    displayName = internalName
  playSfx(sfxSelect)
  # Table[string, T] stores values, so getOrDefault returns an immutable
  # snapshot. conversationFriendship returns a fresh state (granted or not) and
  # we assign it back once, covering both the lazy-create path (Game1.cs:7349-7351)
  # and the point-grant update.
  let old = gWorld.state.friendships.getOrDefault(internalName)
  let updated = conversationFriendship(old)
  gWorld.state.friendships[internalName] = updated
  # Build the display context before choosing the source row: festival rows
  # bypass resolveLine, but still need the same gender/token/code pass
  # (decorateLine) so neither path leaks a raw %token or mood code.
  let ctx = DialogueContext(
    playerName: gWorld.state.farmer.name,
    farmName: gWorld.state.farmer.farmName,
    female: gWorld.state.farmer.female,
    timeOfDay: gClock.timeOfDay,
    locationName: locationName(gLocation),
    tileX: npcTileX(gNpcHandle, index),
    tileY: npcTileY(gNpcHandle, index),
    hearts: clamp(updated.points div 250, 0, 10),
    # Game1.stats.DaysPlayed, read from the save: the counter is 0 on Spring 1
    # (Game1.cs:7796) and CreateDaySaveRandom consumes it as stored
    # (NPC.cs:3613). Re-deriving from the calendar would seed one day ahead.
    daysPlayed: uint32(gWorld.state.daysPlayed),
    # season/year drive the tryToRetrieveDialogue ladder in sim/dialogue
    # (NPC.cs:3881-3884, 4038-4075): the season-prefixed pass runs first,
    # then the bare pass. getSeasonKey stringifies lowercase (Utility.cs:
    # 1676-1686), which is exactly what seasonName returns.
    season: seasonName(gWorld.state.date.season),
    year: gWorld.state.date.year,
    # Rainy override (NPC.cs:3868-3880): the resolver rolls NextBool with the
    # same day-seeded RNG, so only isRaining needs threading here; internalName
    # lets it look up this villager in the flat rainy table and apply the
    # Krobus-on-Friday exclusion.
    npcName: internalName,
    rainy: gWorld.state.isRaining,
    uniqueIDForThisGame: gSaveDocument.summary.uniqueIDForThisGame)
  # Wave 3 festival dialogue: when TODAY is an active Town festival day and the
  # dumped payload carries a row for this villager, serve it through the same
  # modal instead of the ordinary daily line. This closes step 1 of
  # loadCurrentDialogue's deferred special-context branch without pretending
  # the event engine exists -- vanilla pulls these rows from Data/Festivals/<id>
  # via TryGetFestivalDialogueForYear(actor.Name [+ _roommate|_spouse]) with a
  # modular year-suffix walk (Event.cs:4401-4443); festivalLineFor reproduces
  # both. Unlike the weather gate, which forecasts TOMORROW (LocationWeather.cs:
  # 158-160), conversation happens during the live festival, so we look up
  # today's date. The friendship grant above still fires exactly like vanilla,
  # which awards points normally on festival days; only the text changes.
  # None-result falls straight through to the daily resolver untouched.
  var festivalLine = none(string)
  let todayFest = festivalOn(gFestivals, gWorld.state.date)
  if todayFest.isSome and locationName(gLocation) == todayFest.get.locationName:
    festivalLine = festivalLineFor(todayFest.get, internalName,
                                   gWorld.state.date.year, false)
  if festivalLine.isSome:
    if openDialogueLine(decorateLine(festivalLine.get, ctx)):
      gDialogueNpcIndex = index
    else:
      showActionNotice("Spoke with " & displayName)
    return
  # Resolve today's line through sim/dialogue so the modal shows real text
  # instead of a bare greeting notice. Falls back to the notice when the table
  # has no entry for this NPC or resolveLine returns none, preserving the
  # pre-modal behavior for NPCs whose dialogue has not been authored yet.
  let resolved = resolveLine(gDialogues.getOrDefault(internalName), ctx,
                             gWorld.state.date.day, gRainyLines)
  if resolved.isSome and openDialogueLine(resolved.get):
    gDialogueNpcIndex = index
  else:
    showActionNotice("Spoke with " & displayName)

proc makeWeatherContext(): WeatherContext =
  ## Everything sim/weather's evaluator needs from the live world. daysPlayed
  ## comes straight from the save: Game1.stats.DaysPlayed is persisted in
  ## <stats> and drives CreateRandomSeed exactly as stored (Game1.cs:7857) —
  ## no date re-derivation, which would be off by one against the 0-based
  ## counter.
  WeatherContext(
    date: gWorld.state.date,
    daysPlayed: uint32(gWorld.state.daysPlayed),
    stepsTaken: gWorld.state.farmer.stepsTaken,
    uniqueIdForThisGame: gSaveDocument.summary.uniqueIDForThisGame,
    # Green rain belongs to its own event system (Wave 3+); disabled today so
    # IS_GREEN_RAIN_DAY never fires, matching a world where the calendar
    # feature has not unlocked yet.
    greenRainEnabled: false)

proc installWeatherReroll() =
  ## Wire the world's weatherReroll hook to sim/weather's pure evaluator once
  ## the world exists. The hook runs inside FarmWorld.advanceToNextDay on the
  ## freshly seeded morning stream, so the forecast roll consumes the same
  ## shared Game1.random that Farm.DayUpdate's litter draws continue from
  ## (UpdateWeatherForNewDay passes `random` straight into
  ## UpdateDailyWeather, Game1.cs:8851). Pre-dump installs leave the hook nil
  ## and keep the anchor-only roll.
  if gLocationContexts.len == 0:
    return
  gWorld.weatherReroll = proc(rng: var CompatRandom): string =
    # The two optional tables drive the pre-ladder short-circuits
    # (LocationWeather.cs:158-170): an active festival tomorrow forces
    # "Festival", an active passive festival forces "Sun", and only then does
    # the declarative condition ladder run. Empty tables disable both gates,
    # which is why pre-dump installs still get correct early-game skies.
    rollForecastRng(gLocationContexts, "Default", makeWeatherContext(),
                    rng, gFestivals, gPassiveFestivals)

#
# Utility.TryOpenShopMenu equivalent: resolve the Data/Shops row for the tile's
# stock hint, rebuild the visible list from the current date/gold, and take over
# input until the player backs out. Stock is rebuilt on every open because all
# SeedShop rows are infinite; per-session finite-stock decrements would live in
# gShopEntries, which resets here exactly like vanilla recreates the menu.

const ShopVisibleRows = 8


proc openShopMenu(shopId: string) =
  if shopId.len == 0 or not gContent.shops.hasKey(shopId):
    showActionNotice("Unavailable: " & shopId)
    return
  var env = defaultConditionEnv(gWorld.state.date)
  # ShopMenu.AddForSale filters recipes the player already knows
  # (ShopMenu.cs:436-448), so the same knowledge set has to reach the stock
  # resolver.
  for recipe in gWorld.state.farmer.knownRecipes:
    env.knownRecipes[recipe] = true
  gShopId = shopId
  gShopEntries = resolveShopStock(shopId, gContent, env)
  if gShopEntries.len == 0:
    showActionNotice("Nothing in stock right now")
    return
  gShopOpen = true
  gShopMode = shopBrowse
  gShopCursor = 0
  gShopScroll = 0
  gShopQuantity = 1
  playSfx(sfxSelect)

proc closeShopMenu() =
  gShopOpen = false
  gShopId = ""
  gShopEntries = @[]
  playSfx(sfxCancel)

proc clampShopCursor() =
  ## Thin facade over the pure arithmetic in ui/shop_helpers; keeps the global
  ## state mutation here so the extracted module stays side-effect-free.
  ## The sell pane draws inventory.slots (drawShopMenu below), so its real
  ## cursor range is inventory.slots.len (36 today, sim/items.nim:84), not
  ## gShopEntries.len. The old stock-length clamp left most of the bag
  ## unreachable and could index past the inventory when stock > 36 on device
  ## (--checks:off). This is the port's clamp entry point for both panes.
  let paneLen =
    if gShopMode == shopSell: gWorld.state.farmer.inventory.slots.len
    else: gShopEntries.len
  let clamped = shop_helpers.clampShopCursor(
    paneLen, gShopCursor, gShopScroll, ShopVisibleRows)
  gShopCursor = clamped.cursor
  gShopScroll = clamped.scroll

proc selectedEntry(): var StockEntry =
  gShopEntries[gShopCursor]

proc buySelected() =
  ## ShopMenu.tryToPurchaseItem (held_item == null branch): charge price * qty,
  ## add one stack to the inventory, decrement finite stock. A failed purchase
  ## leaves money and stock untouched, matching vanilla's early returns.
  let entryAddr = addr gShopEntries[gShopCursor]
  let units = gShopQuantity
  let isRecipe = entryAddr[].isRecipe
  let itemName = entryAddr[].item.name
  let outcome = purchase(gWorld.state, entryAddr[], units)
  case outcome
  of purchaseOk:
    if isRecipe:
      # Item.LearnRecipe plays "newRecipe" (ShopMenu.cs:1374); the port has no
      # dedicated cue yet, so sfxSelect marks the learn without pretending a
      # sale happened.
      playSfx(sfxSelect)
      setStatus("Learned recipe: " & itemName)
    else:
      playSfx(sfxCoin)
      setStatus("Bought " & $units & "x " & itemName)
  of purchaseNoMoney:
    playSfx(sfxCancel)
    setStatus("Not enough gold")
  of purchaseInventoryFull:
    playSfx(sfxCancel)
    setStatus("Inventory full")
  of purchaseOutOfStock:
    playSfx(sfxCancel)
    setStatus("Out of stock")
  of purchaseNotSellable:
    playSfx(sfxCancel)
    setStatus("Cannot buy this")

proc sellSelectedSlot() =
  ## ShopMenu sell branch: refund sellToStorePrice per unit and remove them from
  ## the slot. Vanilla animates coins flying; the PS3 build reports via status.
  ## sellFromSlot indexes inventory.slots directly (sim/shop.nim:456), so guard
  ## the real bag length before the call.
  let slotCount = gWorld.state.farmer.inventory.slots.len
  if slotCount == 0:
    playSfx(sfxCancel)
    setStatus("Nothing to sell")
    return
  gShopCursor = shop_helpers.clampSlotIndex(gShopCursor, slotCount)
  let sold = sellFromSlot(gWorld.state, gShopCursor, gShopQuantity)
  if sold == 0:
    playSfx(sfxCancel)
    setStatus("Nothing to sell")
  else:
    playSfx(sfxCoin)
    setStatus("Sold " & $sold & " item(s)")

proc tickShopInput(up, down, left, right, use, prevSlot, nextSlot: bool) =
  ## D-pad navigates rows / adjusts quantity, Square toggles buy/sell panes,
  ## Cross confirms, Circle backs out. The clock keeps running underneath, like
  ## an active vanilla ShopMenu.
  case gShopMode
  of shopBrowse:
    if up:
      dec gShopCursor
      clampShopCursor()
      playSfx(sfxSelect)
    elif down:
      inc gShopCursor
      clampShopCursor()
      playSfx(sfxSelect)
    if left:
      gShopQuantity = max(1, gShopQuantity - 1)
    elif right:
      let cap = selectedEntry().maximumStackSize()
      gShopQuantity = min(cap, gShopQuantity + 1)
    if use:
      buySelected()
      clampShopCursor()
    if prevSlot or nextSlot:
      gShopMode = shopSell
      gShopCursor = 0
      clampShopCursor()
      playSfx(sfxToolSwap)
  of shopSell:
    if up:
      dec gShopCursor
      clampShopCursor()
      playSfx(sfxSelect)
    elif down:
      inc gShopCursor
      clampShopCursor()
      playSfx(sfxSelect)
    if left:
      gShopQuantity = max(1, gShopQuantity - 1)
    elif right:
      gShopQuantity = min(MaxItemStack, gShopQuantity + 1)
    if use:
      sellSelectedSlot()
    if prevSlot or nextSlot:
      gShopMode = shopBrowse
      gShopCursor = 0
      clampShopCursor()
      playSfx(sfxToolSwap)

proc drawShopMenu(commands: ptr Rsx2dCmd, count, maxCommands: cint): cint =
  ## Geometry locals are cint so they bind directly to the ps3_rsx2d_ui ABI
  ## without relying on implicit int->cint coercion, which std/tables' selective
  ## import no longer guarantees once hasKey enters scope.
  result = count
  # Centered panel sized for eight rows plus header/footer chrome.
  let panelW = cint(760)
  let panelH = cint(460)
  let px = cint((gScreenWidth - int(panelW)) div 2)
  let py = cint((gScreenHeight - int(panelH)) div 2)
  result = uiBlend(commands, result, maxCommands, px, py, panelW, panelH,
                   0xE0201810'u32)
  result = uiFill(commands, result, maxCommands, px, py, panelW, cint(4),
                  0xFFC8A050'u32)
  result = uiFill(commands, result, maxCommands, px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A050'u32)
  let title =
    if gShopMode == shopBrowse: "Pierre's General Store - Buy"
    else: "Pierre's General Store - Sell"
  result = uiText(commands, result, maxCommands, px + cint(24), py + cint(16),
                  title.cstring, cint(2), 0xFFFFE0A0'u32)
  result = uiText(commands, result, maxCommands, px + panelW - cint(300), py + cint(16),
                  ("$" & $gWorld.state.farmer.money).cstring, cint(2),
                  0xFFFFFFFF'u32)
  if gShopMode == shopBrowse:
    let last = min(gShopScroll + ShopVisibleRows, gShopEntries.len)
    for i in gShopScroll ..< last:
      let entry = gShopEntries[i]
      let y = py + cint(56 + (i - gShopScroll) * 40)
      let highlighted = i == gShopCursor
      if highlighted:
        result = uiBlend(commands, result, maxCommands, px + cint(12), y - cint(4),
                         panelW - cint(24), cint(36), 0x40FFFFFF'u32)
      var label = entry.item.name
      if entry.stock != HighValueStock:
        label.add "  [" & $entry.stock & "]"
      if entry.outOfSeason:
        label.add "  (out of season)"
      result = uiText(commands, result, maxCommands, px + cint(24), y,
                      label.cstring, cint(2),
                      if highlighted: 0xFFFFFFFF'u32 else: 0xFFD0C0A8'u32)
      result = uiText(commands, result, maxCommands, px + panelW - cint(190), y,
                      ($entry.price & "g").cstring, cint(2), 0xFF80E080'u32)
    let sel = selectedEntry()
    let qtyLine = "Qty x" & $gShopQuantity & "   Total " &
      $(sel.price * gShopQuantity) & "g"
    result = uiText(commands, result, maxCommands, px + cint(24),
                    py + panelH - cint(60), qtyLine.cstring, cint(2),
                    0xFFFFE0A0'u32)
  else:
    let slots = gWorld.state.farmer.inventory.slots
    # Read-only clamp so a stale cursor/scroll from the buy pane (or a large
    # stock list) can never index slots outside the real bag length. The facade
    # also clamps on input, but the draw path must be independently safe.
    let clamped = shop_helpers.clampShopCursor(
      slots.len, gShopCursor, gShopScroll, ShopVisibleRows)
    let cursor = clamped.cursor
    let scroll = clamped.scroll
    let last = min(scroll + ShopVisibleRows, slots.len)
    for i in scroll ..< last:
      let y = py + cint(56 + (i - scroll) * 40)
      let highlighted = i == cursor
      if highlighted:
        result = uiBlend(commands, result, maxCommands, px + cint(12), y - cint(4),
                         panelW - cint(24), cint(36), 0x40FFFFFF'u32)
      var label = "(empty)"
      var price = 0
      if slots[i].isSome:
        label = slots[i].get.name & " x" & $slots[i].get.stack
        price = sellUnitPrice(slots[i].get)
      result = uiText(commands, result, maxCommands, px + cint(24), y,
                      label.cstring, cint(2),
                      if highlighted: 0xFFFFFFFF'u32 else: 0xFFD0C0A8'u32)
      result = uiText(commands, result, maxCommands, px + panelW - cint(190), y,
                      ($price & "g").cstring, cint(2), 0xFF80E080'u32)
    let qtyLine = "Qty x" & $gShopQuantity
    result = uiText(commands, result, maxCommands, px + cint(24),
                    py + panelH - cint(60), qtyLine.cstring, cint(2),
                    0xFFFFE0A0'u32)
  result = uiText(commands, result, maxCommands, px + cint(24),
                  py + panelH - cint(32),
                  flowHintText(if gShopMode == shopSell: flowShopSell else: flowShopBuy).cstring,
                  cint(1), 0xFFB0A898'u32)

const
  CraftVisibleRows = 7
  CraftPanelW = 760
  CraftPanelH = 560
  CraftRowH = 38

proc clampCraftCursor() =
  ## Same window arithmetic as the shop list; the pure helper works on any
  ## (entriesLen, cursor, scroll, visibleRows) tuple.
  let clamped = shop_helpers.clampShopCursor(
    gCraftRecipes.len, gCraftCursor, gCraftScroll, CraftVisibleRows)
  gCraftCursor = clamped.cursor
  gCraftScroll = clamped.scroll

proc rebuildCraftList() =
  ## CraftingPage.GetRecipesToDisplay (CraftingPage.cs:110-123): walk
  ## Data/CraftingRecipes in data order and keep the keys present in
  ## Farmer.craftingRecipes. Readiness is cached per row because
  ## hasIngredients allocates a token table.
  gCraftRecipes.setLen(0)
  gCraftReady.setLen(0)
  for name in gContent.craftingRecipeOrder:
    if not gWorld.state.farmer.knownRecipes.contains(name):
      continue
    if not gContent.craftingRecipes.hasKey(name):
      continue
    gCraftRecipes.add name
    gCraftReady.add hasIngredients(gWorld.state.farmer.inventory,
                                   gContent.craftingRecipes[name], gContent)
  clampCraftCursor()

proc openCraftMenu() =
  rebuildCraftList()
  if gCraftRecipes.len == 0:
    showActionNotice("No crafting recipes learned")
    return
  gCraftOpen = true
  gCraftCursor = 0
  gCraftScroll = 0
  clampCraftCursor()
  playSfx(sfxSelect)

proc closeCraftMenu() =
  gCraftOpen = false
  playSfx(sfxCancel)

proc craftSelected() =
  ## CraftingPage.clickCraftingRecipe gamepad path (CraftingPage.cs:433-497):
  ## consume the ingredients, add the product straight to the inventory and
  ## play "coin". tryCraft stays atomic, so a full backpack refuses before
  ## anything is consumed (vanilla would hold the item on the cursor instead).
  let recipeName = gCraftRecipes[gCraftCursor]
  # Game1.random is the shared per-session stream on the PC (recreated each
  # morning, Game1.cs:7854-7865); the port's equivalent is the world stream.
  let (outcome, crafted) = tryCraft(gWorld.state.farmer.inventory, recipeName,
                                    gContent.craftingRecipes, gContent,
                                    gWorld.rng)
  case outcome
  of craftOk:
    playSfx(sfxCoin)
    setStatus("Crafted " & (if crafted.isSome: crafted.get.name else: recipeName))
  of craftMissingIngredients:
    playSfx(sfxCancel)
    setStatus("Missing ingredients")
  of craftInventoryFull:
    playSfx(sfxCancel)
    setStatus("Inventory full")
  of craftUnknownRecipe:
    playSfx(sfxCancel)
    setStatus("Recipe unavailable")
  rebuildCraftList()

proc tickCraftInput(up, down, use, prevSlot, nextSlot: bool) =
  ## D-pad moves the highlighted recipe, L1/R1 page by a window, Cross crafts.
  ## The clock keeps running underneath, matching an open vanilla CraftingPage.
  if up:
    dec gCraftCursor
    clampCraftCursor()
    playSfx(sfxSelect)
  elif down:
    inc gCraftCursor
    clampCraftCursor()
    playSfx(sfxSelect)
  if prevSlot:
    gCraftCursor -= CraftVisibleRows
    clampCraftCursor()
    playSfx(sfxSelect)
  elif nextSlot:
    gCraftCursor += CraftVisibleRows
    clampCraftCursor()
    playSfx(sfxSelect)
  if use:
    craftSelected()

proc drawCraftMenu(commands: ptr Rsx2dCmd, count, maxCommands: cint): cint =
  ## Text-only recipe list until the object/portrait atlases carry icons, so
  ## each row is the recipe name plus a Ready/Missing marker and the panel
  ## footer expands the highlighted recipe's ingredient counts.
  result = count
  let panelW = cint(CraftPanelW)
  let panelH = cint(CraftPanelH)
  let px = cint((gScreenWidth - int(panelW)) div 2)
  let py = cint((gScreenHeight - int(panelH)) div 2)
  result = uiBlend(commands, result, maxCommands, px, py, panelW, panelH,
                   0xE0201810'u32)
  result = uiFill(commands, result, maxCommands, px, py, panelW, cint(4),
                  0xFFC8A050'u32)
  result = uiFill(commands, result, maxCommands, px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A050'u32)
  let title = "Crafting  (" & $gCraftRecipes.len & " recipes)"
  result = uiText(commands, result, maxCommands, px + cint(24), py + cint(16),
                  title.cstring, cint(2), 0xFFFFE0A0'u32)
  let last = min(gCraftScroll + CraftVisibleRows, gCraftRecipes.len)
  for i in gCraftScroll ..< last:
    let name = gCraftRecipes[i]
    let y = py + cint(56 + (i - gCraftScroll) * CraftRowH)
    let highlighted = i == gCraftCursor
    if highlighted:
      result = uiBlend(commands, result, maxCommands, px + cint(12), y - cint(4),
                       panelW - cint(24), cint(36), 0x40FFFFFF'u32)
    var label = name
    if gContent.craftingRecipes.hasKey(name) and
       gContent.craftingRecipes[name].outputs.len > 0:
      let produced = gContent.craftingRecipes[name].outputs[0].count
      if produced > 1:
        label.add "  x" & $produced
    result = uiText(commands, result, maxCommands, px + cint(24), y,
                    label.cstring, cint(2),
                    if highlighted: 0xFFFFFFFF'u32 else: 0xFFD0C0A8'u32)
    let ready = gCraftReady[i]
    result = uiText(commands, result, maxCommands, px + panelW - cint(140), y,
                    (if ready: "Ready" else: "Missing").cstring, cint(2),
                    if ready: 0xFF80E080'u32 else: 0xFFE08080'u32)
  # Divider between the list and the selected recipe's ingredient detail.
  result = uiFill(commands, result, maxCommands, px + cint(16),
                  py + cint(330), panelW - cint(32), cint(2),
                  0x60C8A050'u32)
  if gCraftCursor >= 0 and gCraftCursor < gCraftRecipes.len:
    let name = gCraftRecipes[gCraftCursor]
    if gContent.craftingRecipes.hasKey(name):
      result = uiText(commands, result, maxCommands, px + cint(24),
                      py + cint(340), ("Ingredients: " & name).cstring,
                      cint(2), 0xFFFFE0A0'u32)
      let recipe = gContent.craftingRecipes[name]
      var lineY = py + cint(368)
      for ing in recipe.ingredients:
        let owned = countMatching(gWorld.state.farmer.inventory, ing.itemId,
                                  gContent)
        let line = ingredientLabel(ing.itemId, gContent) & "   " &
          $owned & "/" & $ing.count
        result = uiText(commands, result, maxCommands, px + cint(32), lineY,
                        line.cstring, cint(2),
                        if owned >= ing.count: 0xFF80E080'u32
                        else: 0xFFE08080'u32)
        lineY += cint(26)
  result = uiText(commands, result, maxCommands, px + cint(24),
                  py + panelH - cint(32),
                  flowHintText(flowCrafting).cstring,
                  cint(1), 0xFFB0A898'u32)

proc emitQuad(commands: ptr Rsx2dCmd, index: int, quad: SceneQuad)

proc gameMenuTabName(tab: GameMenuTab): string =
  case tab
  of gmInventory: "Inventory"
  of gmSkills: "Skills"
  of gmSocial: "Social"
  of gmMap: "Map"
  of gmCrafting: "Crafting"
  of gmAnimals: "Animals"
  of gmPowers: "Powers"
  of gmCollections: "Collections"
  of gmOptions: "Options"
  of gmExit: "Exit"

proc menuSprite(commands: ptr Rsx2dCmd, index: var cint, maxCommands: cint,
                slot, dstX, dstY, dstW, dstH: int,
                srcX, srcY, srcW, srcH: int, alpha: uint8 = 255) =
  if index >= maxCommands or slot < 0 or slot >= gView.bank.len:
    return
  let tex = gView.bank[slot]
  if tex.width <= 0 or tex.height <= 0:
    return
  emitQuad(commands, int(index), SceneQuad(
    kind: quadSprite, slot: slot,
    dstX: dstX, dstY: dstY, dstW: dstW, dstH: dstH,
    srcX: srcX, srcY: srcY, srcW: srcW, srcH: srcH,
    texW: tex.width, texH: tex.height,
    color: 0xFFFFFF'u32, alpha: alpha))
  inc index

proc menuLabel(commands: ptr Rsx2dCmd, index: var cint, maxCommands: cint,
               x, y: int, text: string, scale: int, argb: uint32) =
  if index >= maxCommands:
    return
  index = uiText(commands, index, maxCommands, cint(x), cint(y),
                 text.cstring, cint(scale), argb)

proc menuItemSource(item: ItemStack): Option[IconRect] =
  ## Object rows index Maps/springobjects by their local item id, which equals
  ## parentSheetIndex for every crop/ore/forage row. Loaded inventory items do
  ## not carry <parentSheetIndex> yet (save_xml.parseItemNode leaves spriteIndex
  ## at its 0 default), so spriteIndex must not drive this lookup. Tools,
  ## weapons and clothing have no cell on that sheet and draw a flat square
  ## instead of borrowing an unrelated springobjects icon.
  if item.itemType == "Object":
    objectSourceRect(item.itemId)
  else:
    none(IconRect)

proc gameMenuTabShort(tab: GameMenuTab): string =
  ## Compact tab-strip label. Vanilla draws a Cursors icon per tab; the port
  ## labels the strip until the menu atlas lands, because binding that slot
  ## together with the panel stalls RPCS3's texture pass (see drawGameMenu).
  case tab
  of gmInventory: "Inv"
  of gmSkills: "Skill"
  of gmSocial: "Social"
  of gmMap: "Map"
  of gmCrafting: "Craft"
  of gmAnimals: "Animal"
  of gmPowers: "Power"
  of gmCollections: "Coll"
  of gmOptions: "Opt"
  of gmExit: "Exit"

# Pending menu chrome, from Catadora A's 1.6.15 reference (not staged yet):
# Game1.menuTexture is Maps/MenuTiles (256x1152, Game1.cs:2941), NOT
# LooseSprites/menuTexture. IClickableMenu.drawTextureBox samples its corners
# from (0,256,60,60) (IClickableMenu.cs:950-953) with 64x64 partition cells
# (Game1.cs:15897-15908): 1=(64,0), 4=(0,64), 5=(64,64), 6=(128,64),
# 7=(192,64), 13=(64,192), 25=(64,384), 26=(128,384). LooseSprites/Cursors_1_6
# is 512x512 (Game1.cs:2385) and holds the powers tab icon (216,494,16,16) and
# the animals tab icon (257,246,16,16) (GameMenu.cs:530,533). When those sheets
# are staged, replace the flat panel with the 9-slice and the text strip with
# icons drawn through the UI texture slot (TEXTURED_QUAD_UI); retest the frame
# rate, because scene-slot tab sprites plus the panel stalled RPCS3 at ~21 FPS
# with the current Cursors sheet and forced the text-tab fallback below.

proc drawGameMenu(commands: ptr Rsx2dCmd, count, maxCommands: cint): cint =
  ## GameMenu shell: 880x680 cream panel, ten vanilla tabs and the live
  ## inventory page. Vanilla draws fadeToBlackRect over the viewport at 0.4
  ## (GameMenu.cs:489); the port dims only the four bands the opaque panel does
  ## not cover, which is visually identical and avoids a full-screen blend.
  result = count
  if not gGameMenu.open:
    return
  let menu = layout.gameMenuRect(gScreenWidth, gScreenHeight)
  let topH = max(0, menu.y)
  let bottomY = menu.y + menu.h
  let bottomH = max(0, gScreenHeight - bottomY)
  let leftW = max(0, menu.x)
  let rightX = menu.x + menu.w
  let rightW = max(0, gScreenWidth - rightX)
  if topH > 0:
    result = uiBlend(commands, result, maxCommands, 0, 0,
                     cint(gScreenWidth), cint(topH), 0x70000000'u32)
  if bottomH > 0:
    result = uiBlend(commands, result, maxCommands, 0, cint(bottomY),
                     cint(gScreenWidth), cint(bottomH), 0x70000000'u32)
  if leftW > 0:
    result = uiBlend(commands, result, maxCommands, 0, cint(menu.y),
                     cint(leftW), cint(menu.h), 0x70000000'u32)
  if rightW > 0:
    result = uiBlend(commands, result, maxCommands, cint(rightX),
                     cint(menu.y), cint(rightW), cint(menu.h), 0x70000000'u32)
  result = uiBlend(commands, result, maxCommands, cint(menu.x), cint(menu.y),
                   cint(menu.w), cint(menu.h), 0xFFF3E6C8'u32)
  const Border = 4
  result = uiBlend(commands, result, maxCommands, cint(menu.x), cint(menu.y),
                   cint(menu.w), cint(Border), 0xFF7A4E2D'u32)
  result = uiBlend(commands, result, maxCommands, cint(menu.x),
                   cint(menu.y + menu.h - Border), cint(menu.w),
                   cint(Border), 0xFF7A4E2D'u32)
  result = uiBlend(commands, result, maxCommands, cint(menu.x), cint(menu.y),
                   cint(Border), cint(menu.h), 0xFF7A4E2D'u32)
  result = uiBlend(commands, result, maxCommands,
                   cint(menu.x + menu.w - Border), cint(menu.y),
                   cint(Border), cint(menu.h), 0xFF7A4E2D'u32)

  for i in 0 ..< layout.TabCount:
    let tab = GameMenuTab(i)
    let tr = layout.tabRect(menu, i)
    let selected = tab == gGameMenu.tab
    let ty = tr.y + (if selected: 8 else: 0)
    if selected:
      result = uiBlend(commands, result, maxCommands, cint(tr.x), cint(ty),
                       cint(tr.w), cint(tr.h), 0x50FFFFFF'u32)
    menuLabel(commands, result, maxCommands, tr.x + 6, ty + 20,
              tab.gameMenuTabShort, 1,
              if selected: 0xFF3A2410'u32 else: 0xFF6A4A28'u32)

  menuLabel(commands, result, maxCommands, menu.x + 32, menu.y + 96,
            gGameMenu.tab.gameMenuTabName, 2, 0xFF3A2410'u32)
  if gGameMenu.noticeTicks > 0 and gGameMenu.notice.len > 0:
    menuLabel(commands, result, maxCommands, menu.x + 32, menu.y + 130,
              gGameMenu.notice, 1, 0xFF8A2A1A'u32)

  case gGameMenu.tab
  of gmInventory:
    let origin = layout.inventoryOrigin(menu)
    let inv = gWorld.state.farmer.inventory
    let selected = gGameMenu.cursorClamp(inv)
    let objectsBound = gView.bank[ObjectsSlot].width > 0
    for i in 0 ..< game_menu.GridCapacity:
      let cell = layout.inventoryCellRect(origin, i)
      let isSel = i == selected
      result = uiBlend(commands, result, maxCommands,
                       cint(cell.x + 2), cint(cell.y + 2),
                       cint(cell.w - 4), cint(cell.h - 4),
                       if isSel: 0x70D8B060'u32 else: 0x28A07040'u32)
      if i >= inv.slots.len or inv.slots[i].isNone:
        continue
      let item = inv.slots[i].get
      if objectsBound:
        let src = menuItemSource(item)
        if src.isSome:
          let s = src.get
          menuSprite(commands, result, maxCommands, ObjectsSlot,
                     cell.x, cell.y, 64, 64, s.x, s.y, s.w, s.h)
        else:
          result = uiBlend(commands, result, maxCommands,
                           cint(cell.x + 16), cint(cell.y + 16),
                           cint(32), cint(32), 0xC09A6A3A'u32)
      if item.stack > 1:
        menuLabel(commands, result, maxCommands, cell.x + 36, cell.y + 42,
                  $item.stack, 1, 0xFFFFFFFF'u32)
    if gGameMenu.held.isSome:
      let src = menuItemSource(gGameMenu.held.get)
      if src.isSome:
        let s = src.get
        let cell = layout.inventoryCellRect(origin, selected)
        menuSprite(commands, result, maxCommands, ObjectsSlot,
                   cell.x + 10, cell.y + 10, 44, 44, s.x, s.y, s.w, s.h, 190)
    let footerY = origin.y + origin.h + 20
    if selected < inv.slots.len and inv.slots[selected].isSome:
      let item = inv.slots[selected].get
      menuLabel(commands, result, maxCommands, origin.x, footerY,
                item.name & "  x" & $item.stack, 2, 0xFF3A2410'u32)
      let kind = if item.objType.len > 0: item.objType else: item.itemType
      menuLabel(commands, result, maxCommands, origin.x, footerY + 30,
                kind & "   " & $item.price & "g", 1, 0xFF6A4A28'u32)
    else:
      menuLabel(commands, result, maxCommands, origin.x, footerY,
                "Empty slot", 2, 0xFF6A4A28'u32)
    var footer = flowHintText(flowGameMenu)
    when defined(sdvDebug):
      # -d:sdvDebug keeps Square=save and Triangle=advance-day, so the release
      # "Square split" hint would be false in a debug build.
      footer = hintText([hintMove, hintBack, hintSwitchTab])
    menuLabel(commands, result, maxCommands, origin.x,
              menu.y + menu.h - 36, footer, 1, 0xFF6A4A28'u32)
  of gmExit:
    ## Catadora B's 1.6.15 reference: ExitPage shows "Exit to Title" and
    ## "Exit to Desktop" and asks nothing. The port has no title screen, so it
    ## keeps only the Desktop action, labelled "Quit game", and quits on the
    ## first Cross.
    let cx = menu.x + menu.w div 2
    menuLabel(commands, result, maxCommands, cx - 70, menu.y + 260,
              "Quit game", 3, 0xFF3A2410'u32)
    menuLabel(commands, result, maxCommands, cx - 90, menu.y + 330,
              buttonLabel(padCross) & " quit   " & hintText(hintBack),
              1, 0xFF6A4A28'u32)
  else:
    menuLabel(commands, result, maxCommands, menu.x + 32, menu.y + 180,
              "Not implemented yet", 2, 0xFF6A4A28'u32)
    menuLabel(commands, result, maxCommands, menu.x + 32, menu.y + 220,
              hintText(hintPage) & " switches tabs; the inventory page is live.",
              1, 0xFF6A4A28'u32)

const
  DialogueTypingFramesPerChar = 2 ## ~33 ms per glyph at 60 Hz, close to
                                  ## Menus/DialogueBox.cs characterDelay.
  DialoguePanelW = 760
  DialoguePanelMinH = 180
  DialoguePanelMaxH = 360
  DialoguePanelBottom = 40
  DialoguePadX = 28
  DialogueLineH = 34
  DialogueHeaderH = 40
  DialogueHintH = 44
  DialogueInnerW = DialoguePanelW - DialoguePadX * 2
  ## A paginated page may use at most the lines that fit in the tallest box.
  ## (360 - 40 header - 44 hint) / 34 = 8 lines.
  DialogueMaxLines =
    (DialoguePanelMaxH - DialogueHeaderH - DialogueHintH) div DialogueLineH

proc dialogueMeasure(s: string): int =
  ## Font width for dialogue text at scale 2, injected into ui/dialogue.wrapText
  ## so the pure wrapper stays free of the ps3_rsx2d_ui ABI. A plain proc (no
  ## captures) so passing it does not allocate a closure per frame.
  int(uiTextWidth(s.cstring, cint(2)))

proc openDialogueLine(line: string): bool =
  ## Populate the modal from a decorated display line. The line is split into
  ## '#' pages (Dialogue.cs:597), then each page is wrapped and subdivided so
  ## it fits the box; a long page becomes several Cross-advanced pages instead
  ## of overflowing. Returns false when there is nothing to show, letting the
  ## caller fall back to the HUD notice rather than opening an empty box.
  gDialoguePages = paginatePages(splitPages(line), DialogueInnerW,
                                 DialogueMaxLines, dialogueMeasure)
  gDialoguePageIndex = 0
  gDialogueCharsShown = 0
  gDialogueTypingTicks = 0
  if gDialoguePages.len == 0:
    gDialoguePageLines = @[]
    gDialoguePageChars = 0
    return false
  gDialoguePageLines = gDialoguePages[0]
  gDialoguePageChars = pageLength(gDialoguePageLines)
  true

proc drawDialogueBox(commands: ptr Rsx2dCmd, count, maxCommands: cint): cint =
  ## Modal NPC speech box. No portrait atlas yet (Wave 2 social core ships text
  ## only), so the header carries the speaker name where vanilla draws a face.
  ## Text is revealed one character per DialogueTypingFramesPerChar ticks via
  ## tickDialogueInput; until fully shown Cross fast-forwards, afterwards it
  ## advances to the next page or dismisses the box. Geometry follows the same
  ## explicit-cint discipline as drawShopMenu so std/tables' selective import
  ## cannot bite us here.
  result = count
  if gDialoguePageLines.len == 0:
    return
  let panelW = cint(DialoguePanelW)
  # Size the box to the full page, not the revealed prefix, so it does not
  # jump while typing. paginatePages already capped the page to DialogueMaxLines,
  # so the computed height always fits between the min and max.
  let neededH = DialogueHeaderH +
                gDialoguePageLines.len * DialogueLineH + DialogueHintH
  let panelH = cint(clamp(neededH, DialoguePanelMinH, DialoguePanelMaxH))
  let px = cint((gScreenWidth - int(panelW)) div 2)
  let py = cint(max(8, gScreenHeight - int(panelH) - DialoguePanelBottom))
  # Panel body + gold border strips, matching the shop chrome palette.
  result = uiBlend(commands, result, maxCommands, px, py, panelW, panelH,
                   0xE0201810'u32)
  result = uiFill(commands, result, maxCommands, px, py, panelW, cint(4),
                  0xFFC8A050'u32)
  result = uiFill(commands, result, maxCommands, px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A050'u32)
  # Speaker name header. npcName returns "" for dead indices; fall back to a
  # blank string rather than crashing on .cstring of a missing entry.
  var speaker = ""
  if int(gNpcHandle) != -1 and gDialogueNpcIndex >= 0:
    speaker = npcName(gNpcHandle, gDialogueNpcIndex)
  if speaker.len > 0:
    result = uiText(commands, result, maxCommands, px + cint(DialoguePadX),
                    py + cint(10), speaker.cstring, cint(2), 0xFFFFE0A0'u32)
  # Body text: paginatePages pre-wrapped the page, so the typewriter only
  # reveals whole lines plus a prefix of the line it is currently typing. That
  # keeps the line breaks stable and avoids re-wrapping every frame; only the
  # partially revealed line allocates a substring.
  var remaining = min(gDialogueCharsShown, gDialoguePageChars)
  var y = py + cint(DialogueHeaderH)
  for line in gDialoguePageLines:
    if remaining <= 0:
      break
    let visible = min(line.len, remaining)
    let text = if visible >= line.len: line else: line[0 ..< visible]
    result = uiText(commands, result, maxCommands,
                    px + cint(DialoguePadX), y, text.cstring, cint(2),
                    0xFFFFFFFF'u32)
    remaining -= line.len + 1
    y += cint(DialogueLineH)
  # Advance hint appears once every glyph is on screen; show the page counter
  # when the line split into more than one page.
  if gDialogueCharsShown >= gDialoguePageChars:
    let hint =
      if gDialoguePages.len > 1:
        $(gDialoguePageIndex + 1) & "/" & $gDialoguePages.len & "  Cross >>"
      else:
        "Cross >>"
    result = uiText(commands, result, maxCommands,
                    px + panelW - cint(160), py + panelH - cint(32),
                    hint.cstring, cint(1), 0xFFB0A898'u32)

proc drawSleepConfirm(commands: ptr Rsx2dCmd, count, maxCommands: cint): cint =
  ## Minimal bed prompt. Vanilla routes the FarmHouse bed action through a
  ## QuestionDialogue with Yes/No responses (GameLocation.cs:3786); the port
  ## draws the same two choices over the map without the event/question engine.
  result = count
  let panelW = cint(460)
  let panelH = cint(190)
  let px = cint((gScreenWidth - int(panelW)) div 2)
  let py = cint((gScreenHeight - int(panelH)) div 2)
  result = uiBlend(commands, result, maxCommands, px, py, panelW, panelH,
                   0xE0201810'u32)
  result = uiFill(commands, result, maxCommands, px, py, panelW, cint(4),
                  0xFFC8A060'u32)
  result = uiFill(commands, result, maxCommands, px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A060'u32)
  result = uiText(commands, result, maxCommands, px + cint(24), py + cint(20),
                  "Go to sleep?".cstring, cint(2), 0xFFFFFFFF'u32)
  let yesX = px + cint(90)
  let noX = px + cint(280)
  let choiceY = py + cint(100)
  if gSleepChoice == sleepYes:
    result = uiBlend(commands, result, maxCommands, yesX - cint(14),
                     choiceY - cint(8), cint(120), cint(44), 0x40FFFFFF'u32)
  else:
    result = uiBlend(commands, result, maxCommands, noX - cint(14),
                     choiceY - cint(8), cint(120), cint(44), 0x40FFFFFF'u32)
  result = uiText(commands, result, maxCommands, yesX, choiceY,
                  "Yes".cstring, cint(2), 0xFFFFFFFF'u32)
  result = uiText(commands, result, maxCommands, noX, choiceY,
                  "No".cstring, cint(2), 0xFFFFFFFF'u32)
  result = uiText(commands, result, maxCommands, px + cint(24),
                  py + panelH - cint(34),
                  "Cross confirm   Circle cancel".cstring, cint(1),
                  0xFFB0A898'u32)

proc drawShippingSummary(commands: ptr Rsx2dCmd, count,
                         maxCommands: cint): cint =
  ## Informational overnight shipping panel. The chrome intentionally mirrors
  ## drawSleepConfirm; the money was already credited, so this only reports the
  ## shipped lines, non-zero category totals and the grand total.
  result = count
  let panelW = cint(640)
  let panelH = cint(480)
  let px = cint((gScreenWidth - int(panelW)) div 2)
  let py = cint((gScreenHeight - int(panelH)) div 2)
  result = uiBlend(commands, result, maxCommands, px, py, panelW, panelH,
                   0xE0201810'u32)
  result = uiFill(commands, result, maxCommands, px, py, panelW, cint(4),
                  0xFFC8A060'u32)
  result = uiFill(commands, result, maxCommands, px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A060'u32)
  result = uiText(commands, result, maxCommands, px + cint(24), py + cint(16),
                  "Shipping".cstring, cint(2), 0xFFFFE0A0'u32)
  let pageIndex =
    if gShippingPages.len == 0: 0
    else: min(max(0, gShippingOpen.page), gShippingPages.len - 1)
  var rows: seq[ShippingRow] = @[]
  if gShippingPages.len > 0:
    rows = gShippingPages[pageIndex]
  var y = py + cint(56)
  for row in rows:
    let label =
      if row.kind == shippingItemRow: row.label
      else: "  " & row.label
    let color =
      case row.kind
      of shippingItemRow: 0xFFFFFFFF'u32
      of shippingCategoryRow: 0xFFFFE0A0'u32
      of shippingTotalRow: 0xFF80E080'u32
    result = uiText(commands, result, maxCommands, px + cint(28), y,
                    label.cstring, cint(2), color)
    if row.kind == shippingItemRow:
      result = uiText(commands, result, maxCommands, px + cint(370), y,
                      ("x" & $row.count).cstring, cint(2), color)
    result = uiText(commands, result, maxCommands, px + cint(480), y,
                    (formatMoney(row.value) & "g").cstring, cint(2), color)
    y += cint(30)
  result = uiText(commands, result, maxCommands, px + cint(24),
                  py + panelH - cint(34),
                  "L1/R1 page   Cross/Circle close".cstring, cint(1),
                  0xFFB0A898'u32)
  if gShippingPages.len > 1:
    let pageText = $(pageIndex + 1) & "/" & $gShippingPages.len
    result = uiText(commands, result, maxCommands,
                    px + panelW - cint(24 + uiTextWidth(pageText.cstring,
                                                        cint(1))),
                    py + panelH - cint(34), pageText.cstring, cint(1),
                    0xFFB0A898'u32)

proc tickDialogueInput(use: bool) =
  ## Drives the typewriter reveal, page advance and dismissal. Called from
  ## tick() whenever gDialogueNpcIndex >= 0; owns the pad exclusively while a
  ## conversation is open so movement/tool-use never leak through underneath.
  inc gDialogueTypingTicks
  if gDialogueTypingTicks >= DialogueTypingFramesPerChar:
    gDialogueTypingTicks = 0
    if gDialogueCharsShown < gDialoguePageChars:
      inc gDialogueCharsShown
  if use:
    if gDialogueCharsShown < gDialoguePageChars:
      # Fast-forward: dump the rest immediately, mirroring vanilla's behaviour
      # where pressing the action button during typing reveals the full page.
      gDialogueCharsShown = gDialoguePageChars
    elif gDialoguePageIndex + 1 < gDialoguePages.len:
      # Advance to the next page, retyping it from the top.
      inc gDialoguePageIndex
      gDialoguePageLines = gDialoguePages[gDialoguePageIndex]
      gDialoguePageChars = pageLength(gDialoguePageLines)
      gDialogueCharsShown = 0
      gDialogueTypingTicks = 0
      playSfx(sfxSelect)
    else:
      # Last page: dismiss and reset so the next talk re-resolves a fresh line.
      gDialoguePageLines = @[]
      gDialoguePageChars = 0
      gDialogueCharsShown = 0
      gDialogueTypingTicks = 0
      gDialoguePages = @[]
      gDialoguePageIndex = 0
      gDialogueNpcIndex = -1
      playSfx(sfxSelect)

proc tryMapAction(): bool =
  ## GameLocation.checkAction resolves Buildings.Action on the tile in front
  ## of the farmer. Layer-tile properties take precedence over tilesheet
  ## properties, matching GameLocation's PickTile/doesTileHaveProperty path.
  let target = frontTile(int(gWorld.state.farmer.positionX),
                         int(gWorld.state.farmer.positionY),
                         gWorld.facing)
  let value = gWorld.map.effectiveTileProperty("Buildings", target.x,
                                                target.y, "Action")
  let action = parseMapAction(value)
  case action.kind
  of mapActionNone:
    return false
  of mapActionWarp, mapActionLockedDoorWarp:
    if not action.isOpen(gClock.timeOfDay):
      showActionNotice("Closed: " & clockLabel(action.openTime) &
                       " - " & clockLabel(action.closeTime))
      return true
    let destination = locationFromName(action.targetName)
    if destination.isNone:
      showActionNotice("Unsupported destination: " & action.targetName)
      return true
    beginWarp(destination.get, action.targetX, action.targetY, sfxDoorClose)
    return true
  of mapActionOpenShop:
    # Utility.TryOpenShopMenu picks the Data/Shops row by location context; the
    # stock hint on the tile only distinguishes counters within one building.
    openShopMenu(shopIdForLocation(ord(gLocation)))
    return true
  of mapActionUnsupported:
    showActionNotice("Unavailable: " & action.name)
    return true

proc tryTouchAction() =
  let standing = tileForStanding(int(gWorld.state.farmer.positionX),
                                 int(gWorld.state.farmer.positionY))
  if gLastTouchTileX < 0 or gLastTouchTileY < 0:
    gLastTouchTileX = standing.x
    gLastTouchTileY = standing.y
    let value = gWorld.map.effectiveTileProperty("Back", standing.x,
                                                  standing.y, "TouchAction")
    let action = parseTouchAction(value)
    if action.kind == mapActionWarp:
      let destination = locationFromName(action.targetName)
      if destination.isSome:
        beginWarp(destination.get, action.targetX, action.targetY)
  elif gLastTouchTileX != standing.x or gLastTouchTileY != standing.y:
    gLastTouchTileX = -1
    gLastTouchTileY = -1

proc switchLocation() =
  ## Direct debug cycle used by the R2 button. Normal play uses the fade and
  ## map-warp/action path above.
  playSfx(sfxToolSwap)
  gStepDistance = 0.0'f32
  case gLocation
  of locationFarm:
    useLocation(locationFarmHouse, 3 * 64, 11 * 64)
  of locationFarmHouse:
    useLocation(locationBusStop, 11 * 64, 23 * 64)
  of locationBusStop:
    useLocation(locationTown, 0, 54 * 64)
  of locationTown:
    useLocation(locationSeedShop, 6 * 64, 29 * 64)
  of locationSeedShop:
    useLocation(locationFarm, 64 * 64, 16 * 64)

proc advanceFade() =
  if gFadeDirection > 0:
    gFade = min(255, gFade + FadeStep)
    if gFade >= 255:
      if gPendingWarp.isSome:
        let warp = gPendingWarp.get
        useLocation(warp.target, warp.targetX * 64, warp.targetY * 64)
        gPendingWarp = none(WarpEntry)
      gFadeDirection = -1
  elif gFadeDirection < 0:
    gFade = max(0, gFade - FadeStep)
    if gFade <= 0:
      gFadeDirection = 0

proc tryMapWarp(input: PlayerInput): bool =
  if not gWarpArmed or gFadeDirection != 0:
    return false
  let found = warps.findWarp(
    gWarps[gLocation], gWorld.map.width, gWorld.map.height,
    int(gWorld.state.farmer.positionX), int(gWorld.state.farmer.positionY),
    input.up, input.down, input.left, input.right,
    warpLookahead(input))
  if found.isSome:
    let target = locationFromName(found.get.targetName)
    if target.isSome:
      beginWarp(target.get, found.get.targetX, found.get.targetY,
                sfxDoorClose)
      return true
  false

proc emitIntroQuad(commands: ptr Rsx2dCmd, index: int, quad: IntroQuad) =
  ## One splash quad, same command encoding as emitQuad. The white background
  ## is an opaque fill; the two logo sprites use the alpha-cutout textured kind
  ## with their own alpha byte and point-sampled texel-centre UVs.
  let table = cast[ptr UncheckedArray[Rsx2dCmd]](commands)
  var command = table[index]
  command.x = int32(quad.dstX)
  command.y = int32(quad.dstY)
  command.w = int32(quad.dstW)
  command.h = int32(quad.dstH)
  command.u0 = 0
  command.v0 = 0
  command.u1 = int32(Rsx2dUvScale)
  command.v1 = int32(Rsx2dUvScale)
  case quad.kind
  of introFill:
    command.kind = Rsx2dFillRect
    command.color = quad.color and 0x00FFFFFF'u32
  of introSprite:
    command.kind = Rsx2dTexturedQuadAlpha or
      (uint32(quad.slot + 1) shl Rsx2dTextureSlotShift)
    command.color = (uint32(quad.alpha) shl 24) or
      (quad.color and 0x00FFFFFF'u32)
    let mapped = spriteUv(quad.srcX, quad.srcY, quad.srcW, quad.srcH,
                          quad.texW, quad.texH, Rsx2dUvScale, false)
    command.u0 = mapped.u0
    command.v0 = mapped.v0
    command.u1 = mapped.u1
    command.v1 = mapped.v1
  table[index] = command

proc seasonTitle(date: GameDate): string

proc npcTilePassable(tx, ty: int): bool =
  ## Passability predicate handed to the NPC pathfinder. Mirrors vanilla's
  ## isPositionImpassableForNPCSchedule (PathFindController.cs:513-536)
  ## through map.tilePassableForNpcSchedule, then blocks the location's warp
  ## source tiles the same way vanilla walks loc.warps (:531-534). The
  ## NPC-vs-NPC test stays out: two characters sharing a tile is tolerated
  ## here because schedules are authored so Town NPCs never collide, and
  ## blocking each other would deadlock routes that only exist for one frame.
  if not (tx >= 0 and ty >= 0 and tx < gWorld.map.width and
          ty < gWorld.map.height and
          gWorld.map.tilePassableForNpcSchedule(tx, ty)):
    return false
  let warps = gWarps[gLocation]
  for warp in warps:
    if warp.sourceX == tx and warp.sourceY == ty:
      return false
  true

proc npcTerrainBonus(tx, ty: int): int =
  ## getPreferenceValueForTerrainType for the live map
  ## (PathFindController.cs:539-548): Stone -7, Wood -4, Dirt -2, Grass -1.
  gWorld.map.scheduleTerrainBonus(tx, ty)

proc shouldTimePass(): bool =
  ## Port of Game1.shouldTimePass (Game1.cs:9277-9310), reduced to the modal
  ## menus the port actually opens. Any open clickable menu freezes the clock;
  ## a DialogueBox is an activeClickableMenu in vanilla (Game1.cs:9539), so the
  ## conversation, shop, crafting page, bed prompt and shipping report all
  ## pause time and NPCs.
  not gShopOpen and not gCraftOpen and not gGameMenu.open and
    gDialogueNpcIndex < 0 and not gSleepConfirmOpen and
    not gShippingOpen.open and not machineUxBlocksTime(gMachineUx)

proc handlePassOut() =
  ## One collapse hand-off. The sim owns the day pass, fee and bed-edge spot;
  ## ps3_main owns the location switch and the view/clock/save follow-up. Only
  ## called from advanceClockAndTickNpcs, after shouldTimePass and the menu
  ## gates have already excluded modal frames.
  let fellLocation = locationName(gLocation)
  let fellInFarmHouse = gLocation == locationFarmHouse
  let previousSeason = gWorld.state.date.season
  # Pass the collapse clock so the sim can run CalculateMinutesUntilMorning
  # (2600 -> 400) through the overnight machine pass before the day update.
  if not gWorld.passOut(fellLocation, gClock.timeOfDay):
    return
  let wakeX = int(gWorld.state.farmer.positionX)
  let wakeY = int(gWorld.state.farmer.positionY)
  let wakeFacing = gWorld.state.farmer.facing
  if not fellInFarmHouse:
    # Reuse the normal entry path so FarmHouse's map and texture bank load
    # exactly like a warp. useLocation resets spawn/facing, so reapply the
    # sim's bed-edge result afterwards.
    useLocation(locationFarmHouse, wakeX, wakeY)
    gWorld.state.farmer.positionX = float32(wakeX)
    gWorld.state.farmer.positionY = float32(wakeY)
    gWorld.state.farmer.facing = wakeFacing
  gClock.resetForNewDay()
  saveNow()
  # Same seasonal rebind treatment as performSleep. When the collapse came
  # from another map, useLocation already loaded FarmHouse's new-season view.
  if gWorld.state.date.season != previousSeason:
    if fellInFarmHouse:
      rebindSeasonalView(false)
  else:
    refreshMusic()
  # Vanilla's pass-out is not a sleep, so do not open the shipping summary
  # here even though the day advance produced one.
  setStatus("You passed out...")

proc advanceClockAndTickNpcs() =
  ## Single owner of the game clock step and NPC motion. Vanilla's frame loop
  ## runs Character.MovePosition every frame and pulls schedule entries on
  ## ten-minute boundaries (Game1.cs:5882-6023); the port mirrors both here.
  ## advanceWorldClock owns the clock step and dispatches exactly one
  ## fireTenMinuteTick (and therefore one machine passTimeForObjects step) per
  ## ten-minute boundary; do not call the machine tick again here.
  ## NpcHandle is a distinct int, so equality goes through its underlying value
  ## rather than lifting == onto the nominal type.
  if not shouldTimePass():
    # An open menu freezes the clock and the villagers exactly like vanilla:
    # Game1.cs:6052 gates the time step on shouldTimePass, and
    # GameLocation.cs:4350-4354 skips NPC update when it returns false.
    return
  let steps = gWorld.advanceWorldClock(gClock, FixedStepSeconds)
  # Game1.cs:6452's collapse check runs once, after the clock step, and only
  # while no menu/fade/warp owns the frame. passedOut is the once-per-day
  # latch (cleared by the next advanceToNextDay); the bool covers re-entry
  # during the synchronous hand-off.
  if not gPassOutHandling and not gWorld.passedOut and
     gFadeDirection == 0 and gPendingWarp.isNone and
     passOutDue(gWorld.state.farmer.stamina, gClock.timeOfDay):
    gPassOutHandling = true
    try:
      handlePassOut()
    finally:
      gPassOutHandling = false
    return
  if int(gNpcHandle) != -1:
    # Per-frame pixel walk (PathFindController.cs:163 -> Character.cs:822+):
    # speed 2 px per fixed step at 60 Hz reproduces vanilla's 840 px per
    # ten-minute step exactly. Runs every tick, not only on ten-minute
    # boundaries.
    npcWalkFrame(gNpcHandle)
  if steps > 0 and int(gNpcHandle) != -1:
    discard npcUpdateAll(gNpcHandle, npcTilePassable, gClock.timeOfDay,
                         npcTerrainBonus)

const ShippingRowsPerPage = 10

proc openShippingModal() =
  ## Push the overnight report over the new day, but only when the sleep path
  ## actually produced lines. The money is already in the wallet at this point;
  ## this only builds the display rows (Game1.cs:9112-9122).
  if openShippingSummary(gShippingOpen, gWorld.state.shippingSummary):
    gShippingPages = paginateShipping(
      shippingRows(gWorld.state.shippingSummary), ShippingRowsPerPage)
  else:
    gShippingPages = @[]

proc performSleep() =
  ## The pre-existing sleep path, extracted so the prompt's Yes answer can call
  ## it after closing. No behavior change: advance the day, reset the clock,
  ## save, and rebind seasonal art when the season rolled over.
  let previousSeason = gWorld.state.date.season
  # The sleep time is the moment the player went to bed; the sim turns it into
  # CalculateMinutesUntilMorning for the overnight machine pass.
  if gWorld.sleep(gClock.timeOfDay):
    gClock.resetForNewDay()
    saveNow()
    setStatus("Slept - " & seasonTitle(gWorld.state.date))
    # B2: sleeping across a season boundary must recompose the texture bank
    # for the new season before the player walks outside; otherwise Farm,
    # Bus Stop and Town keep showing the old season's sheets until the next
    # warp. Indoors (this is always FarmHouse here) has no seasonal sheet,
    # so only the outdoor locations need the rebind.
    if gWorld.state.date.season != previousSeason:
      rebindSeasonalView(false)
    else:
      refreshMusic()
    openShippingModal()

proc hydrateMachineHeld(index: int) =
  ## The sim's outputItem() intentionally carries only the local item id
  ## (sim/machines.outputItem); Data/Objects fields such as the name are applied
  ## by the caller, exactly like crops/shop/crafting do. Without this the
  ## prompt and the collected stack would show "(O)334" instead of "Copper Bar".
  if index < 0 or index >= gWorld.state.machines.len:
    return
  if gWorld.state.machines[index].heldObject.isNone:
    return
  var item = gWorld.state.machines[index].heldObject.get
  if item.name.len > 0:
    return
  if gContent.objects.hasKey(item.itemId):
    item.applyObjectData(gContent.objects[item.itemId])
    gWorld.state.machines[index].heldObject = some(item)

proc consumeSelectedItems(count: int) =
  if count <= 0:
    return
  let index = gWorld.selectedSlot
  if index < 0 or index >= gWorld.state.farmer.inventory.slots.len:
    return
  if gWorld.state.farmer.inventory.slots[index].isNone:
    return
  var item = gWorld.state.farmer.inventory.slots[index].get
  item.stack -= count
  if item.stack <= 0:
    gWorld.state.farmer.inventory.slots[index] = none(ItemStack)
  else:
    gWorld.state.farmer.inventory.slots[index] = some(item)

proc machineUxContext(index: int): MachineUxContext =
  hydrateMachineHeld(index)
  MachineUxContext(
    machine: gWorld.state.machines[index],
    rules: gMachineRules,
    inventory: gWorld.state.farmer.inventory,
    held: gWorld.selectedItem,
    invalidMessage: "")

proc applyMachineUxEvent(index: int, event: MachineUxEvent): string =
  ## Apply a flow action to the sim. Returns a refusal notice from the
  ## canonical ui/ux_machine text mapping when a post-probe mutation fails
  ## (the flow already re-probed, so this is a stale-snapshot guard). ps3_main
  ## owns no machine strings; machineStatusNotice is the single source.
  result = ""
  if index < 0 or index >= gWorld.state.machines.len:
    return
  case event.action
  of machineUxLoad:
    let held = gWorld.selectedItem
    if held.isNone:
      return
    let load = loadIntoMachine(gWorld.state.machines[index], held.get,
                               gMachineRules)
    if load.status == machineUseSuccess:
      consumeSelectedItems(event.itemCount)
    else:
      result = machineStatusNotice(load.status,
        requiredCount = event.itemCount,
        itemName = held.get.name,
        machineName = gWorld.state.machines[index].name)
  of machineUxCollect:
    # Hydrate before moving the stack: collectMachineOutput copies heldObject
    # into the inventory verbatim.
    hydrateMachineHeld(index)
    let collected = collectMachineOutput(gWorld.state.machines[index],
                                         gWorld.state.farmer.inventory)
    if collected.status != machineUseSuccess:
      result = machineStatusNotice(collected.status,
        machineName = gWorld.state.machines[index].name)
  of machineUxDismiss, machineUxNothing:
    discard

proc tickMachineInteraction(use, cancel: bool): bool =
  ## One sample of the pure ux_machine flow for the machine in front. Returns
  ## true when the press/modal was consumed and the caller must not fall
  ## through to tool use or the world. A passive prompt, processing timer and
  ## empty/no-held press return false so the tool path still runs.
  var index = -1
  if gLocation == locationFarm:
    let target = frontTile(int(gWorld.state.farmer.positionX),
                           int(gWorld.state.farmer.positionY), gWorld.facing)
    index = gWorld.state.machineIndexAt(target.x, target.y)
  if index != gMachineFocus:
    gMachineFocus = index
    machineUxDismiss(gMachineUx)
    if index >= 0:
      machineUxBegin(gMachineUx)
    gMachinePrompt = ""
  if index < 0:
    return false
  let confirmMode = gMachineUx.mode == machineUxConfirm
  let event = machineUxStep(gMachineUx, machineUxContext(index),
                            MachineUxInput(confirm: use,
                                           cancel: cancel and confirmMode))
  let actionNotice = applyMachineUxEvent(index, event)
  # The flow's notice and the stale-mutation fallback both come from
  # ui/ux_machine's machineStatusNotice; otherwise rebuild from the post-action
  # machine so a load/collect immediately shows the new state.
  gMachinePrompt =
    if actionNotice.len > 0: actionNotice
    elif event.notice.len > 0: event.notice
    else: machineUxPrompt(gMachineUx, machineUxContext(index))
  confirmMode or event.consumed

proc tick(up, down, left, right, use, prevSlot, nextSlot, saveIt,
          advanceDay, openCraft, menu, craftTab, secondary: bool) =
  # Menus navigate on press edges; the world keeps using the held state. The
  # previous state is updated before any early return so an open modal and the
  # world below it always see the same edge.
  let upPressed = up and not gPrevHeldUp
  let downPressed = down and not gPrevHeldDown
  let leftPressed = left and not gPrevHeldLeft
  let rightPressed = right and not gPrevHeldRight
  gPrevHeldUp = up
  gPrevHeldDown = down
  gPrevHeldLeft = left
  gPrevHeldRight = right

  if gStatusTicks > 0:
    dec gStatusTicks
    if gStatusTicks == 0:
      gStatus = ""
  if gNoticeTicks > 0:
    dec gNoticeTicks
    if gNoticeTicks == 0:
      gWorld.notice = ""
  if gVolumeHudTicks > 0:
    dec gVolumeHudTicks

  if gDialogueNpcIndex >= 0:
    # The dialogue modal owns the pad. Only Cross advances or dismisses it;
    # movement, tool-use and slot switching never leak through underneath.
    # Start still quits at the C shim, so Triangle (advanceDay) doubles as a
    # hard close for debugging without waiting for the typewriter to finish.
    if advanceDay:
      gDialoguePageLines = @[]
      gDialoguePageChars = 0
      gDialogueCharsShown = 0
      gDialogueTypingTicks = 0
      gDialoguePages = @[]
      gDialoguePageIndex = 0
      gDialogueNpcIndex = -1
      return
    tickDialogueInput(use)
    advanceClockAndTickNpcs()
    return

  if gGameMenu.open:
    # The GameMenu owns the pad. Start (menu) and Circle both close it like
    # vanilla's B; Cross/face buttons stay inside the page.
    let menuInput = GameMenuInput(
      up: upPressed, down: downPressed, left: leftPressed, right: rightPressed,
      confirm: use, secondary: secondary,
      back: menu or openCraft,
      prevTab: prevSlot, nextTab: nextSlot)
    case gGameMenu.handle(gWorld.state.farmer.inventory, menuInput)
    of gmaClose:
      playSfx(sfxCancel)
    of gmaCloseBlocked:
      # The bag cannot take the held stack: say so inside the menu instead of
      # swallowing the press (vanilla keeps the page open with the item in
      # hand). The line lives in the menu state so drawGameMenu can show it.
      gGameMenu.notice = MachineInventoryFullMessage
      gGameMenu.noticeTicks = MachineNoticeTicks
      playSfx(sfxCancel)
    of gmaRequestExit:
      gExitRequested = true
    of gmaChanged:
      playSfx(sfxToolSwap)
    of gmaNone:
      discard
    return

  if gShopOpen:
    # An open shop owns the pad. Circle is the normal cancel button and
    # Triangle remains the debug hard-close; either closes before any menu
    # action, so the same press cannot buy, open crafting, or reach the world.
    if shop_helpers.shopCloseRequested(advanceDay, openCraft):
      closeShopMenu()
      return
    tickShopInput(upPressed, downPressed, leftPressed, rightPressed, use,
                  prevSlot, nextSlot)
    advanceClockAndTickNpcs()
    return

  if gCraftOpen:
    # An open crafting page owns the pad. Circle or the debug Triangle close
    # it; the rest navigates or crafts.
    if advanceDay or openCraft:
      closeCraftMenu()
      return
    tickCraftInput(upPressed, downPressed, use, prevSlot, nextSlot)
    advanceClockAndTickNpcs()
    return

  if gSleepConfirmOpen:
    # The bed prompt owns the pad. D-pad toggles Yes/No, Cross confirms, and
    # Circle or the debug Triangle cancels. Returning without an internal
    # clock tick on a closing frame lets sdvTick's single advance run exactly
    # once, matching the old direct-sleep path; while the prompt stays open
    # shouldTimePass keeps both advances frozen.
    case sleepConfirmAction(gSleepChoice, confirm = use,
                            cancel = advanceDay or openCraft)
    of sleepConfirmSleep:
      gSleepConfirmOpen = false
      performSleep()
      return
    of sleepConfirmCancel:
      gSleepConfirmOpen = false
      playSfx(sfxCancel)
      return
    of sleepConfirmNone:
      # Fold the horizontal and vertical D-pad into the same rising-edge pair:
      # a tap flips once, holding does not repeat, and Up wins when both
      # vertical directions arrive together (Game1.cs:4995-5007).
      let navUp = up or left
      let navDown = down or right
      let delta = sleepPromptDelta(navUp, navDown,
                                   gSleepNavUpPrev, gSleepNavDownPrev)
      gSleepNavUpPrev = navUp
      gSleepNavDownPrev = navDown
      if delta != 0:
        gSleepChoice = toggleSleepChoice(gSleepChoice)
        playSfx(sfxSelect)
      advanceClockAndTickNpcs()
      return

  if gShippingOpen.open:
    # The overnight report owns the pad. Cross or Circle closes it, L1/R1 pages
    # when the rows do not fit, and everything else (movement/tools/slots/shop)
    # stays blocked. Closing only clears the runtime summary: the money was
    # already credited by beginNextDay (Game1.cs:8050-8078).
    if shippingCloseRequested(use, advanceDay or openCraft):
      closeShippingSummary(gShippingOpen)
      gShippingPages = @[]
      gWorld.state.clearShippingSummary()
      playSfx(sfxCancel)
      return
    if prevSlot or nextSlot:
      let delta = if nextSlot: 1 else: -1
      advanceShippingPage(gShippingOpen, gShippingPages.len, delta)
      playSfx(sfxSelect)
    advanceClockAndTickNpcs()
    return

  if tickMachineInteraction(use, openCraft):
    # A machine action, refusal, notice or open confirmation owns the press;
    # processing/empty/no-held returns false and lets the tool path run.
    return

  if menu or openCraft or craftTab:
    # Start and Circle open the GameMenu (vanilla Start / B, Game1.cs:13384-
    # 13399). Triangle is vanilla's crafting shortcut (Game1.cs:13402-13408),
    # but the crafting tab is still a placeholder, so it keeps opening the
    # legacy crafting overlay until that page exists.
    if craftTab:
      openCraftMenu()
    else:
      gGameMenu.openMenu(gmInventory)
    playSfx(sfxSelect)
    return

  let oldSlot = gWorld.selectedSlot
  if prevSlot:
    gWorld.setSelectedSlot(gWorld.selectedSlot - 1)
  if nextSlot:
    gWorld.setSelectedSlot(gWorld.selectedSlot + 1)
  if gWorld.selectedSlot != oldSlot:
    playSfx(sfxToolSwap)

  if saveIt:
    saveNow()
  if advanceDay:
    let previousSeason = gWorld.state.date.season
    # The weatherReroll hook installed at boot re-rolls tomorrow's forecast
    # through vanilla's declarative condition ladder inside advanceToNextDay
    # itself, consuming the same morning stream as Farm.DayUpdate
    # (Game1.cs:8359). Deterministic given (date, stepsTaken, uniqueID), so
    # saveNow below persists the corrected value and a reload mid-day reopens
    # under the same sky.
    # The debug path uses the live clock for the same
    # CalculateMinutesUntilMorning pass the normal sleep uses; it is coherent
    # because this button advances from whatever time the day is currently at.
    gWorld.advanceToNextDay(calculateMinutesUntilMorning(gClock.timeOfDay))
    gClock.resetForNewDay()
    saveNow()
    setStatus("Advanced to " & seasonTitle(gWorld.state.date))
    # B2: crossing a season without a warp must recompose the texture bank,
    # otherwise outdoor maps keep showing the old season's sheets until the
    # next door transition.
    if gWorld.state.date.season != previousSeason and
       (gLocation == locationFarm or gLocation == locationBusStop or
        gLocation == locationTown):
      rebindSeasonalView(false)
    else:
      refreshMusic()

  var action = ActionResult(kind: actionNone)
  if use:
    gStepDistance = 0.0'f32
    # Wave 2 social core: a villager standing on the tile in front of the farmer
    # owns the use button before any map action, door, bed or tool dispatch.
    # Vanilla resolves this inside GameLocation.checkAction via bounding-box
    # intersection with each character (GameLocation.cs:7695) and NPC.checkAction
    # granting +20 points on the first conversation of the day via
    # grantConversationFriendship (NPC.cs:2923-2937; call-sites in checkAction
    # at :2766/:2807; Farmer.talkToFriend is the second path, Farmer.cs:5639).
    # changeFriendship clamps to (maxHearts + 1) * 250 - 1 (Farmer.cs:5589). The port approximates
    # the bbox test with the same frontTile lookup tryMapAction already uses, so
    # the trigger fires exactly when the farmer faces an occupied tile.
    let dialogueTarget = frontTile(int(gWorld.state.farmer.positionX),
                                   int(gWorld.state.farmer.positionY),
                                   gWorld.facing)
    let npcIndex = npcAtTile(gNpcHandle, gWorld.map.name,
                             dialogueTarget.x, dialogueTarget.y)
    if npcIndex >= 0:
      talkToNpc(npcIndex)
      return
    # Nobody in front: clear the seam so a stale index from an earlier frame
    # cannot leak into the next tick's routing once DialogueBox lands.
    gDialogueNpcIndex = -1
    if tryMapAction():
      discard
    elif doorAhead():
      beginDoorWarp()
    elif gLocation == locationFarmHouse and gWorld.canSleep():
      # Vanilla turns the bed action into a Yes/No QuestionDialogue
      # (GameLocation.cs:3786); only Sleep_Yes reaches startSleep (:12380).
      # The tick is consumed so the same Cross press cannot confirm the prompt.
      # TODO(hasMoved): vanilla also gates this on Farmer.hasMoved
      # (GameLocation.cs:3786). The port does not track it yet; adding it means
      # extending FarmerState/PlayerInput in sim, which this slice deliberately
      # avoids.
      gSleepConfirmOpen = true
      gSleepChoice = sleepYes
      # Seed the edge state with whatever is held when the prompt opens so the
      # opening Cross press cannot also count as a direction press.
      gSleepNavUpPrev = up or left
      gSleepNavDownPrev = down or right
      playSfx(sfxSelect)
      return
    elif gLocation == locationFarm or gLocation == locationFarmHouse:
      let previousNotice = gWorld.notice
      action = gWorld.step(PlayerInput(up: up, down: down, left: left,
                                       right: right, running: gAutoRun,
                                       use: true))
      if gWorld.notice != previousNotice:
        gNoticeTicks = 150
    else:
      gWorld.notice = "Nothing to use here"
      gNoticeTicks = 150
  else:
    let oldX = gWorld.state.farmer.positionX
    let oldY = gWorld.state.farmer.positionY
    action = gWorld.step(PlayerInput(up: up, down: down, left: left,
                                     right: right, running: gAutoRun))
    updateFootsteps(oldX, oldY)

  advanceWalkAnimation(up, down, left, right)

  case action.kind
  of actionHoed:
    playSfx(sfxHoe)
  of actionWatered, actionRefilled:
    playSfx(sfxWater)
  of actionPlanted:
    playSfx(sfxSeeds)
  of actionHarvested:
    playSfx(sfxHarvest)
  of actionChopped, actionMined:
    # Dedicated axchop/hammer cues are not extracted yet; the hoe hit is the
    # closest thud in the current bank.
    playSfx(sfxHoe)
  of actionShipped:
    playSfx(sfxShip)
  of actionBlocked, actionNone:
    discard

  # Map warps are edge- or tile-based. The player must release the direction
  # keys after a transition before the same edge can fire again.
  if not (up or down or left or right):
    gWarpArmed = true
  if gWarpArmed:
    tryTouchAction()
    discard tryMapWarp(PlayerInput(up: up, down: down, left: left,
                                   right: right, running: gAutoRun))

proc sdvInit*(width, height: cint): cint {.exportc: "sdv_init", cdecl.} =
  try:
    sdvLog("sdv_init begin")
    if width > 0 and height > 0:
      gScreenWidth = int(width)
      gScreenHeight = int(height)
    sdvLog("reading save")
    sdvPump()
    var saveXml = readTextFile(SavePath)
    if saveXml.len == 0:
      # A packaged build has no writable save until the first launch. Adopt the
      # seed save shipped next to EBOOT.BIN so a fresh install boots instead of
      # exiting with "cannot read /app_home/save.xml"; later saves land in
      # SavePath and the seed is never touched again.
      saveXml = readTextFile(DefaultSavePath)
      if saveXml.len > 0:
        # Do not write here: the installed app home is not a save location on
        # hardware (writes can fail or block before the first frame). The seed
        # is adopted in memory; saving goes through the regular save action.
        sdvLog("adopted save_default.xml in memory")
    if saveXml.len == 0:
      gError = "cannot read " & SavePath
      gErrorStage = 1
      return 0
    sdvPump()
    gSaveDocument = loadSaveXml(saveXml)
    saveXml = ""            # free the 3.7 MB XML string; the DOM owns the state
    sdvLog("save parsed")
    sdvPump()
    sdvLog(("known recipes: " & $gSaveDocument.state.farmer.knownRecipes.len).cstring)
    sdvLog(("stats daysPlayed: " & $gSaveDocument.state.daysPlayed &
            " gameId: " & $gSaveDocument.state.uniqueIdForThisGame).cstring)
    sdvLog(("farm litter loaded: " &
            $gSaveDocument.state.farm.objects.len).cstring)
    sdvPump()
    gContent = loadContent(AssetRoot & "/data")
    sdvPump()
    gMachineRules = machine_content.loadMachineRuleSet(
      AssetRoot & "/data/machines.json")
    sdvLog("content parsed")
    sdvLog(("crafting recipes loaded: " & $gContent.craftingRecipes.len).cstring)
    sdvLog(("big craftables loaded: " & $gContent.bigCraftables.len).cstring)
    # Wave 2 social core: try loading real dialogue from dialogues.json first;
    # fall back to hand-authored placeholders when the asset dump has not been
    # run yet (or produced an empty table). Either way gDialogues ends up as
    # Table[string, Table[string, string]] keyed by NPC name, shaped like
    # vanilla's Characters/Dialogue/<Name> payload (NPC.cs:438-472).
    let loadedDialogues = loadDialogues(AssetRoot & "/data/dialogues.json")
    if loadedDialogues.len > 0:
      gDialogues = loadedDialogues
      sdvLog(("dialogues loaded: " & $loadedDialogues.len & " NPCs").cstring)
    else:
      # Hand-authored placeholders so Town still speaks before the dump runs.
      gDialogues["Lewis"] = {
        "$neutral": "Morning, @. The valley looks peaceful today.||Hi there, %farm!||Welcome to the valley!",
        "Town_Mon": "The museum could use a new donation.$h",
        "Town_Tue": "My back ${hurts^aches}$ something fierce.",
        "Town_16_10": "Mind watching where you step near my office?$u"
      }.toTable
      gDialogues["Pierre"] = {
        "$neutral": "Need any seeds today, @?||Our stock is fresh every morning.",
        "SeedShop_Mon": "Spring planting starts soon - parsnips are reliable."
      }.toTable
      gDialogues["Marnie"] = {
        "$neutral": "Hello dear. The animals send their regards.",
        "Town_Wed": "If you find a duck wandering loose, bring her home."
      }.toTable
      sdvLog("dialogues: using built-in placeholders")
    # Wave 3 weather seam: load the flat rainy payload. Optional like every
    # other dump artifact; an empty table disables the override entirely,
    # matching a missing Characters/Dialogue/rainy XNB in vanilla.
    gRainyLines = loadRainyDialogue(AssetRoot & "/data/rainy.json")
    sdvLog(("rainy dialogue loaded: " & $gRainyLines.len & " NPCs").cstring)
    # Wave 3 stochastic weather: Data/LocationContexts WeatherConditions table.
    # Optional like every other dump artifact; an empty table keeps the
    # anchor-only roll in sim/model.nim's applyWeatherForNewDay so a pre-dump
    # install still produces correct early-game skies. Once loaded, the
    # world's weatherReroll hook overrides that result with vanilla's
    # condition ladder (LocationWeather.cs:171-178).
    gLocationContexts = loadLocationContexts(AssetRoot & "/data/location_contexts.json")
    var condTotal = 0
    for _, lc in gLocationContexts:
      inc condTotal, lc.conditions.len
    sdvLog(("location contexts loaded: " & $gLocationContexts.len & " contexts, " &
            $condTotal & " conditions").cstring)
    # Wave 3 festivals + birthdays: the two tables feeding the short-circuits
    # that run BEFORE WeatherConditions in vanilla's daily roll
    # (LocationWeather.cs:158-170). Optional like every other dump artifact;
    # empty tables disable both gates without changing any other behavior,
    # which is why pre-dump installs still get correct early-game skies.
    gFestivals = loadFestivals(AssetRoot & "/data/festivals.json")
    gPassiveFestivals = loadPassiveFestivals(AssetRoot & "/data/passive_festivals.json")
    sdvLog(("festivals loaded: " & $gFestivals.len & " dates, " &
            $gPassiveFestivals.len & " passives").cstring)
    gFarmMap = loadMap(AssetRoot & "/maps/Farm.json")
    sdvLog("farm map parsed")
    gHouseMap = loadMap(AssetRoot & "/maps/FarmHouse.json")
    sdvLog("house map parsed")
    gBusMap = loadMap(AssetRoot & "/maps/BusStop.json")
    sdvLog("bus stop map parsed")
    gTownMap = loadMap(AssetRoot & "/maps/Town.json")
    sdvLog("town map parsed")
    gWarps[locationFarm] = warps.parseWarps(gFarmMap)
    gWarps[locationFarmHouse] = warps.parseWarps(gHouseMap)
    gWarps[locationBusStop] = warps.parseWarps(gBusMap)
    gWarps[locationTown] = warps.parseWarps(gTownMap)
    gClock = newGameClock()

    let debugStart = readTextFile("/app_home/debug_start.txt").strip
    sdvLog(("debug start " & debugStart).cstring)
    let debugShipping = debugStart == "shipping"
    let debugDoor = debugStart == "door"
    let debugTown = debugStart == "town"
    let debugTownBridge = debugStart == "townbridge"
    let debugTownWater = debugStart == "townwater"
    let debugTownPierre = debugStart == "townpierre"
    let debugSeedShop = debugStart == "seedshop"
    let debugBusStop = debugStart == "busstop"
    let debugFarmGate = debugStart == "farmgate"
    let debugBusGate = debugStart == "busgate"
    let debugCraftMenu = debugStart == "craftmenu"
    let forceFarm = debugStart == "farm" or debugShipping or debugDoor
    let savedLocation = locationFromName(
      gSaveDocument.summary.currentLocation)
    var startLocation = locationFarm
    if debugTown or debugTownBridge or debugTownWater or debugTownPierre:
      startLocation = locationTown
    elif debugSeedShop:
      startLocation = locationSeedShop
    elif debugBusStop:
      startLocation = locationBusStop
    elif debugFarmGate:
      startLocation = locationFarm
    elif debugBusGate:
      startLocation = locationBusStop
    elif not forceFarm and savedLocation.isSome:
      startLocation = savedLocation.get
    ensureLocationMap(startLocation)
    let startMap = mapFor(startLocation)
    let startX = int(gSaveDocument.state.farmer.positionX)
    let startY = int(gSaveDocument.state.farmer.positionY)
    let houseSpawnX =
      if gSaveDocument.state.farmer.lastSleepPointX > 0:
        gSaveDocument.state.farmer.lastSleepPointX * 64
      else: 9 * 64
    let houseSpawnY =
      if gSaveDocument.state.farmer.lastSleepPointY > 0:
        gSaveDocument.state.farmer.lastSleepPointY * 64
      else: 9 * 64
    let spawn =
      if debugTown:
        safeSpawn(startMap, 0, 54 * 64, 0, 54 * 64)
      elif debugTownPierre:
        safeSpawn(startMap, 43 * 64, 57 * 64, 43 * 64, 58 * 64)
      elif debugTownBridge:
        safeSpawn(startMap, 54 * 64, 99 * 64, 53 * 64, 99 * 64)
      elif debugTownWater:
        safeSpawn(startMap, 58 * 64, 99 * 64, 57 * 64, 99 * 64)
      elif debugBusStop:
        safeSpawn(startMap, 11 * 64, 23 * 64, 11 * 64, 23 * 64)
      elif debugFarmGate:
        safeSpawn(startMap, 79 * 64, 17 * 64, 78 * 64, 17 * 64)
      elif debugBusGate:
        safeSpawn(startMap, 43 * 64, 23 * 64, 42 * 64, 23 * 64)
      elif debugSeedShop:
        safeSpawn(startMap, 6 * 64, 29 * 64, 6 * 64, 28 * 64)
      elif debugShipping:
        safeSpawn(startMap, 71 * 64, 15 * 64, 70 * 64, 15 * 64)
      elif debugDoor:
        safeSpawn(startMap, 64 * 64, 15 * 64, 64 * 64, 16 * 64)
      elif forceFarm:
        safeSpawn(startMap, 64 * 64, 16 * 64, 64 * 64, 15 * 64)
      elif startLocation == locationFarmHouse:
        safeSpawn(startMap, houseSpawnX, houseSpawnY, 9 * 64, 9 * 64)
      elif startX > 0 or startY > 0:
        let fallback = defaultSpawn(startLocation)
        safeSpawn(startMap, startX, startY, fallback.x, fallback.y)
      else:
        defaultSpawn(startLocation)
    # B1: seed the world RNG from the save's uniqueIDForThisGame (root-level
    # <SaveGame> field, SaveGame.cs:110/:403). Two fresh saves now diverge;
    # reloads are deterministic because the ID is persisted and re-read by
    # loadSaveXml (lane S). The int32 fold matches how newFarmWorld consumes a
    # seed today; when sim/rng.nim exposes a full createDaySaveRandom path
    # (:205-211, mirroring Utility.CreateDaySaveRandom), swap this line for it.
    let uid = gSaveDocument.summary.uniqueIDForThisGame
    # Fold the two root IDs into one int32 deterministically. latestID is a
    # large signed value, so mask both sides to 32 bits before mixing. The
    # final reinterpretation uses a bit-level cast (not int32(...), which
    # raises RangeDefect above 0x7FFFFFFF) because newFarmWorld only needs a
    # stable non-zero seed, not a mathematically meaningful integer.
    let mixed = cast[uint32](uid) xor cast[uint32](gSaveDocument.summary.latestID)
    let rngSeed = if uid != 0:
        cast[int32](mixed)
      else:
        # Defensive fallback for legacy/unversioned test saves that lack the
        # root IDs: derive a stable non-zero seed from farmer name + date
        # instead of the old constant 12345.
        var h = 0'i32
        for ch in gSaveDocument.state.farmer.name:
          h = int32(h * 31 + ord(ch))
        int32(h) * 11'i32 + int32(gSaveDocument.state.date.day) *
            int32(gSaveDocument.state.date.year + 1)
    gWorld = newFarmWorld(startMap, gSaveDocument.state, gContent, rngSeed)
    # Day updates always run against the Farm location, even when the player
    # sleeps in the FarmHouse (interaction.sleep -> advanceToNextDay).
    gWorld.farmMap = gFarmMap
    installWeatherReroll()
    # Pass-out fee cap: LocationContexts.Default.MaxPassOutCost, now emitted by
    # the assetdump. A dump without it leaves none and passOut charges nothing.
    gWorld.maxPassOutCost = gLocationContexts.getOrDefault("Default").maxPassOutCost
    sdvLog("world built")
    # Vanilla ApplyWakeUpPosition (BedFurniture.cs): a FarmHouse resume places
    # the farmer on ShiftPositionForBed, not raw lastSleepPoint * 64. Reuse the
    # persisted bed and the same bedside predicate as sleep; a missing bed or
    # sleep point keeps the legacy spawn/fallback below.
    var finalX = spawn.x
    var finalY = spawn.y
    var finalFacing = -1
    if startLocation == locationFarmHouse:
      let wake = gWorld.wakePositionForLastSleep
      if wake.isSome:
        finalX = wake.get.x
        finalY = wake.get.y
        finalFacing = wake.get.facing
    # Wave 2: allocate the NPC registry and spawn every Town-home character
    # resolved for today's season. The characters JSON ships with the staged
    # assets (tools/assetdump writes data/characters.json); a missing file is
    # not fatal - npcSpawnCharacters returns 0 and the world runs without NPCs,
    # matching the pre-Wave-2 behavior exactly.
    gNpcHandle = npcCreate()
    let npcLive = npcSpawnCharacters(gNpcHandle,
      AssetRoot & "/data/characters.json",
      ord(gWorld.state.date.season))
    sdvLog(("npcs spawned: " & $npcLive).cstring)
    # Wave 2 NPC collision hook. movement.isTilePassable consults this
    # predicate before letting the player step onto a tile; it reads the
    # module-global gNpcHandle at call time rather than capturing a snapshot,
    # because NpcHandle is a distinct int copied by value - a captured copy
    # taken before npcCreate() would stay frozen at -1 forever and no NPC
    # would ever block. Closing over the global keeps the hook valid across
    # respawnForSeason too. The sim layer still never imports npc_facade (and
    # therefore never pulls std/json + std/tables transitively through
    # content/npc); an empty registry returns false for every tile, matching
    # pre-Wave-2 behavior exactly.
    gWorld.npcBlocker = proc(tx, ty: int): bool =
      npcBlocksTile(gNpcHandle, gWorld.map.name, tx, ty)
    gWorld.state.farmer.positionX = float32(finalX)
    gWorld.state.farmer.positionY = float32(finalY)
    if finalFacing >= 0:
      gWorld.state.farmer.facing = finalFacing
    elif debugShipping or debugDoor or debugTownPierre:
      gWorld.state.farmer.facing = 0
    if debugTownPierre:
      gClock.timeOfDay = 900
    useLocation(startLocation, finalX, finalY, initial = true)
    sdvLog("view built")
    if gIntroActive:
      # The intro owns the first frames; load its atlas into the spare slot and
      # upload just that one. A missing dump leaves the white splash only.
      gIntroShades = (gSaveDocument.summary.uniqueIDForThisGame and 1) == 1
      if bindIntroTexture(gView.bank, IntroSlot, AssetRoot & "/textures/"):
        gIntroBound = true
        uploadTextureSlot(gView.bank, IntroSlot)
        sdvLog("intro atlas bound")
    if gView.error.len > 0:
      gError = gView.error
      gErrorStage = 2
      return 0
    sdvLog("textures uploaded")
    var texBytes = 0
    var texCount = 0
    for texture in gView.bank:
      if texture.width > 0 and texture.height > 0:
        inc texCount
        texBytes += texture.width * texture.height * 4
    sdvLog(("textures: " & $texCount & " slots, " &
            $(texBytes div 1024) & " KiB").cstring)
    sdvLog("init complete")
    setStatus("Loaded " & locationName(startLocation))
    if debugCraftMenu:
      # RPCS3 smoke affordance: open the crafting page at boot so the recipe
      # list, ingredient detail and overlay draw path run without pad input.
      openCraftMenu()
      var readyCount = 0
      for ready in gCraftReady:
        if ready:
          inc readyCount
      sdvLog(("craft menu built: " & $gCraftRecipes.len & " recipes, " &
              $readyCount & " craftable").cstring)
    return 1
  except CatchableError as error:
    gError = "init: " & error.msg
    gErrorStage = 3
    return 0
  except Defect as error:
    ## OutOfMemoryDefect/IndexDefect abort the process when uncaught, which is
    ## exactly a black screen with no colour on hardware. Catch it so main.c
    ## can paint the stage instead.
    gError = "defect: " & error.msg
    gErrorStage = 4
    return 0

proc sdvTick*(up, down, left, right, use, prevSlot, nextSlot, saveIt,
              advanceDay, warp, openCraft, menu, craftTab, secondary,
              audioModifier: cint)
    {.exportc: "sdv_tick", cdecl.} =
  if gWorld.isNil:
    return
  if gIntroActive:
    # The splash runs on the fixed step; Cross or Start ends it early
    # (TitleMenu.cs skip is a mouse click in vanilla, pad skip is a port
    # addition). The press is consumed here and never reaches the world.
    if use != 0 or menu != 0:
      introSkip(gIntro)
    introStep(gIntro, int(FixedStepSeconds * 1000.0))
    if introDone(gIntro):
      gIntroActive = false
      gStageFillTicks = 90
      sdvLog("intro finished")
      if gIntroBound:
        # Release the CPU-side atlas; the RSX slot stays allocated but is not
        # referenced by anything after this point.
        gView.bank[IntroSlot] = default(Texture)
        gIntroBound = false
    return
  if gStageFillTicks > 0:
    dec gStageFillTicks
  if not gLoggedFirstWorldTick:
    gLoggedFirstWorldTick = true
    sdvLog("first world tick")
  if audioModifier != 0:
    gVolumeHudTicks = 180
    return
  if gFadeDirection != 0:
    advanceFade()
    return
  if warp != 0:
    switchLocation()
    advanceClockAndTickNpcs()
    return
  tick(up != 0, down != 0, left != 0, right != 0, use != 0,
       prevSlot != 0, nextSlot != 0, saveIt != 0, advanceDay != 0,
       openCraft != 0, menu != 0, craftTab != 0, secondary != 0)
  advanceClockAndTickNpcs()

proc sdvExitRequested*(): cint {.exportc: "sdv_exit_requested", cdecl.} =
  ## Polled by platform/ps3/main.c. The GameMenu's Exit tab sets this after a
  ## confirmation; Start no longer quits directly.
  (if gExitRequested: 1 else: 0)

proc emitQuad(commands: ptr Rsx2dCmd, index: int, quad: SceneQuad) =
  let table = cast[ptr UncheckedArray[Rsx2dCmd]](commands)
  var command = table[index]
  command.x = int32(quad.dstX)
  command.y = int32(quad.dstY)
  command.w = int32(quad.dstW)
  command.h = int32(quad.dstH)
  command.u0 = 0
  command.v0 = 0
  command.u1 = int32(Rsx2dUvScale)
  command.v1 = int32(Rsx2dUvScale)
  case quad.kind
  of quadFill:
    command.kind = Rsx2dFillRect
    command.color = quad.color and 0x00FFFFFF'u32
  of quadBlend:
    command.kind = Rsx2dBlendRect
    command.color = quad.color
  of quadSprite:
    command.kind = Rsx2dTexturedQuadAlpha or
      (uint32(quad.slot + 1) shl Rsx2dTextureSlotShift)
    command.color = (uint32(quad.alpha) shl 24) or
      (quad.color and 0x00FFFFFF'u32)
    # Point sampling must not touch the neighbouring atlas cell. render/uv maps
    # both ends to texel centers, instead of the old lower bound that truncated
    # below the cell and picked the previous row/column at the first pixel.
    let mapped = spriteUv(quad.srcX, quad.srcY, quad.srcW, quad.srcH,
                          quad.texW, quad.texH, Rsx2dUvScale, quad.flipX)
    command.u0 = mapped.u0
    command.v0 = mapped.v0
    command.u1 = mapped.u1
    command.v1 = mapped.v1
  table[index] = command

proc seasonTitle(date: GameDate): string =
  let season =
    case date.season
    of Spring: "Spring"
    of Summer: "Summer"
    of Fall: "Fall"
    of Winter: "Winter"
  season & " " & $date.day & ", Year " & $date.year

proc emitCursorSprite(commands: ptr Rsx2dCmd, index: var cint,
                       maxCommands: cint, slot, texW, texH: int,
                       dstX, dstY: int, src: SrcRect,
                       color: uint32, alpha: uint8) =
  ## Emit one Cursors-atlas sprite at 4x (the DayTimeMoneyBox scale) into the
  ## command buffer. Reuses emitQuad's texel-center UV mapping so the point
  ## sampler cannot bleed into the neighbouring cell.
  if index >= maxCommands:
    return
  emitQuad(commands, int(index), SceneQuad(
    kind: quadSprite, slot: slot,
    dstX: dstX, dstY: dstY,
    dstW: src.w * ClockScale, dstH: src.h * ClockScale,
    srcX: src.x, srcY: src.y, srcW: src.w, srcH: src.h,
    texW: texW, texH: texH, color: color, alpha: alpha))
  inc index

proc emitClockHud(commands: ptr Rsx2dCmd, maxCommands: cint): cint =
  ## Build the static clock/money command list starting at index 0. Both the
  ## per-frame cache and its rebuild feed this. Mirrors DayTimeMoneyBox.cs
  ## (337-518): face, date, season/weather icons, time and the money dial. The
  ## rotating clock hand needs quad rotation the renderer does not support yet,
  ## so it is omitted for now.
  result = 0
  let cursors = gView.bank[CursorsSlot]
  let texW = cursors.width
  let texH = cursors.height
  if texW <= 0 or texH <= 0:
    return
  let (clockX, clockY) = clockOrigin(gScreenWidth)
  # Clock face (DayTimeMoneyBox.cs:360, 4x).
  emitCursorSprite(commands, result, maxCommands, CursorsSlot, texW, texH,
                   clockX, clockY, ClockFaceSrc, 0xFFFFFF'u32, 255)

  # Date text, centred on the face anchors (DayTimeMoneyBox.cs:389-390).
  let dateText = formatDate(gWorld.state.date.day)
  let dateW = uiTextWidth(dateText.cstring, cint(2))
  let dateH = uiTextHeight(cint(2))
  let dateX = clockX + int(DateAnchorX) - int(dateW) div 2
  let dateY = clockY + int(DateAnchorY) - int(dateH) div 2
  result = uiText(commands, result, maxCommands,
                  cint(dateX + 3), cint(dateY + 3), dateText.cstring,
                  cint(2), TextShadowColor)
  result = uiText(commands, result, maxCommands, cint(dateX), cint(dateY),
                  dateText.cstring, cint(2), TextColor)

  # Season icon (DayTimeMoneyBox.cs:389) and weather icon (:397). The save
  # retains today's sky only as isRaining (applyWeatherForNewDay,
  # model.nim:168-181), so storm/snow/wedding variants collapse to rain/sun.
  emitCursorSprite(commands, result, maxCommands, CursorsSlot, texW, texH,
                   clockX + 212, clockY + 68,
                   seasonIconSrc(ord(gWorld.state.date.season)),
                   0xFFFFFF'u32, 255)
  emitCursorSprite(commands, result, maxCommands, CursorsSlot, texW, texH,
                   clockX + 116, clockY + 68,
                   weatherIconSrc(weatherIcon(gWorld.state.isRaining, false)),
                   0xFFFFFF'u32, 255)

  # Time text (DayTimeMoneyBox.cs:494-497); dimmed when time is paused.
  let timeText = formatClock(gClock.timeOfDay)
  let timeW = uiTextWidth(timeText.cstring, cint(2))
  let timeH = uiTextHeight(cint(2))
  let timeX = clockX + int(TimeAnchorX) - int(timeW) div 2
  let timeY = clockY + int(TimeAnchorY) - int(timeH) div 2
  let timeColor =
    if shouldTimePass(): TextColor
    else: dimmedTextColor(TextColor)
  result = uiText(commands, result, maxCommands,
                  cint(timeX + 3), cint(timeY + 3), timeText.cstring,
                  cint(2), TextShadowColor)
  result = uiText(commands, result, maxCommands, cint(timeX), cint(timeY),
                  timeText.cstring, cint(2), timeColor)

  # Money box and dial (DayTimeMoneyBox.cs:276-277; MoneyDial.cs:118-140).
  emitCursorSprite(commands, result, maxCommands, CursorsSlot, texW, texH,
                   clockX + 28, clockY + 172, MoneyBoxSrc,
                   0xFFFFFF'u32, 255)
  for digit in moneyDigits(gWorld.state.farmer.money):
    emitCursorSprite(commands, result, maxCommands, CursorsSlot, texW, texH,
                     clockX + 68 + digit.xOffset, clockY + 196,
                     moneyDigitSrc(digit.digit), 0x800000'u32, 255)

proc emitStaminaBar(commands: ptr Rsx2dCmd, count, maxCommands: cint): cint =
  ## Horizontal adaptation of Game1.drawHUD's stamina bar (Game1.cs:14497-14531)
  ## with the single-player red-to-green colour (Utility.cs:5113-5116) and the
  ## exhausted marker gated at stamina <= 0 (Farmer.cs:6861-6875). The 16px bar
  ## and 12px marker stay legible at 640x480.
  result = count
  let stamina = gWorld.state.farmer.stamina
  let maxStamina = gWorld.state.farmer.maxStamina
  if not staminaVisible(stamina, maxStamina):
    return
  let barW = min(360, max(160, gScreenWidth - 120))
  let barH = 16
  let barX = (gScreenWidth - barW) div 2
  # render/scene.drawHotbar puts 56px slots at screenH - 70 with a 10px outset;
  # leave 8px between that chrome and this bar.
  let barY = gScreenHeight - 70 - 10 - barH - 8
  let fraction = staminaFraction(stamina, maxStamina)
  let exhausted = staminaExhausted(stamina)
  let border = if exhausted: 0xFFFF4040'u32 else: 0xFFC8A060'u32
  result = uiBlend(commands, result, maxCommands, cint(barX), cint(barY),
                   cint(barW), cint(barH), 0xC0201810'u32)
  # 2px border so the bar survives a 640x480 output.
  result = uiFill(commands, result, maxCommands, cint(barX), cint(barY),
                  cint(barW), cint(2), border)
  result = uiFill(commands, result, maxCommands, cint(barX),
                  cint(barY + barH - 2), cint(barW), cint(2), border)
  result = uiFill(commands, result, maxCommands, cint(barX), cint(barY),
                  cint(2), cint(barH), border)
  result = uiFill(commands, result, maxCommands, cint(barX + barW - 2),
                  cint(barY), cint(2), cint(barH), border)
  let color = staminaColor(fraction)
  let fillW = max(if exhausted: 3 else: 0,
                  int(float(barW - 4) * fraction))
  if fillW > 0:
    result = uiBlend(commands, result, maxCommands, cint(barX + 2),
                     cint(barY + 2), cint(fillW), cint(barH - 4),
                     0xFF000000'u32 or (uint32(color.r) shl 16) or
                       (uint32(color.g) shl 8) or uint32(color.b))
  if exhausted:
    let label = "EXHAUSTED"
    let labelW = int(uiTextWidth(label.cstring, cint(1)))
    let labelX = barX + (barW - labelW) div 2
    let labelY = barY - 14
    result = uiText(commands, result, maxCommands, cint(labelX + 1),
                    cint(labelY + 1), label.cstring, cint(1),
                    0xC0000000'u32)
    result = uiText(commands, result, maxCommands, cint(labelX),
                    cint(labelY), label.cstring, cint(1), 0xFFFF6060'u32)

proc emitMachinePrompt(commands: ptr Rsx2dCmd, count,
                       maxCommands: cint): cint =
  ## Contextual machine line from the pure ux_machine flow. Drawn above the
  ## transient notice and the stamina bar; a confirmation/refusal uses the same
  ## line the flow returned, so the prompt can never disagree with the machine
  ## state the action will probe.
  result = count
  if gMachinePrompt.len == 0:
    return
  var scale = 2
  var width = int(uiTextWidth(gMachinePrompt.cstring, cint(scale)))
  if width > gScreenWidth - 48:
    scale = 1
    width = int(uiTextWidth(gMachinePrompt.cstring, cint(scale)))
  let x = (gScreenWidth - width) div 2
  let y = max(8, gScreenHeight - 210)
  let color =
    if gMachineUx.noticeTicks > 0: 0xFFFF8080'u32
    else: 0xFFFFFFC0'u32
  result = uiBlend(commands, result, maxCommands, cint(x - 12), cint(y - 6),
                   cint(width + 24), cint(30), 0xB0202010'u32)
  result = uiText(commands, result, maxCommands, cint(x + 1), cint(y + 1),
                  gMachinePrompt.cstring, cint(scale), 0xC0000000'u32)
  result = uiText(commands, result, maxCommands, cint(x), cint(y),
                  gMachinePrompt.cstring, cint(scale), color)

proc drawHud(commands: ptr Rsx2dCmd, count, maxCommands: cint): cint =
  result = count
  # Rebuild the cached clock only when one of its inputs changes, then replay
  # the cached commands. This removes the per-frame string building and
  # per-glyph blend emission from the hot path (the clock only visibly changes
  # on ten-minute ticks, day rollovers, purchases and season changes).
  let passing = shouldTimePass()
  let raining = gWorld.state.isRaining
  let season = ord(gWorld.state.date.season)
  if not gHudCacheValid or
     gHudKeyTime != gClock.timeOfDay or
     gHudKeyDay != gWorld.state.date.day or
     gHudKeyMoney != gWorld.state.farmer.money or
     gHudKeySeason != season or
     gHudKeyRaining != raining or
     gHudKeyPassing != passing:
    if gHudCache.len < MaxCommands:
      gHudCache.setLen(MaxCommands)
    if gHudCache.len > 0:
      gHudCacheLen = int(emitClockHud(
        cast[ptr Rsx2dCmd](addr gHudCache[0]), cint(gHudCache.len)))
    gHudKeyTime = gClock.timeOfDay
    gHudKeyDay = gWorld.state.date.day
    gHudKeyMoney = gWorld.state.farmer.money
    gHudKeySeason = season
    gHudKeyRaining = raining
    gHudKeyPassing = passing
    gHudCacheValid = true
  let table = cast[ptr UncheckedArray[Rsx2dCmd]](commands)
  for i in 0 ..< gHudCacheLen:
    if result >= maxCommands:
      break
    table[int(result)] = gHudCache[i]
    inc result

  if gVolumeHudTicks > 0:
    let master = int(float64(sdvAudioGetMasterVolume()) * 100.0 + 0.5)
    let music = int(float64(sdvAudioGetMusicVolume()) * 100.0 + 0.5)
    let sfx = int(float64(sdvAudioGetSfxVolume()) * 100.0 + 0.5)
    result = uiBlend(commands, result, maxCommands, 12, 92, 430, 142,
                     0xC0202010'u32)
    result = uiText(commands, result, maxCommands, 24, 102,
                    ("Master  " & $master & "%").cstring, 2,
                    0xFFFFFFFF'u32)
    result = uiText(commands, result, maxCommands, 24, 130,
                    ("Music   " & $music & "%").cstring, 2,
                    0xFFFFE0A0'u32)
    result = uiText(commands, result, maxCommands, 24, 158,
                    ("SFX     " & $sfx & "%").cstring, 2,
                    0xFFA0E0FF'u32)
    result = uiText(commands, result, maxCommands, 24, 194,
                    "Select/L2 + arrows, X/V".cstring, 1,
                    0xFFC0C0C0'u32)

  result = emitStaminaBar(commands, result, maxCommands)
  result = emitMachinePrompt(commands, result, maxCommands)

proc drawNotice(commands: ptr Rsx2dCmd, count, maxCommands: cint): cint =
  ## Transient status/world notice. Drawn by sdvFrame *after* the shop/craft/
  ## dialogue/sleep/shipping panels so an error ("Not enough gold", "Inventory
  ## full", craft failures) is not buried behind their opaque chrome; the fade
  ## still draws last. Text and lifetime are unchanged from the old drawHud
  ## block.
  result = count
  let notice =
    if gStatus.len > 0: gStatus
    elif gWorld.notice.len > 0: gWorld.notice
    else: ""
  if notice.len == 0:
    return
  # cint casts are load-bearing here too: the selective std/tables import
  # no longer guarantees implicit int->cint coercion at these call sites.
  let width = cint(uiTextWidth(notice.cstring, cint(2)))
  result = uiBlend(commands, result, maxCommands,
                   cint((gScreenWidth - int(width)) div 2 - 12),
                   cint(gScreenHeight - 170), width + cint(24), cint(30),
                   0xB0202010'u32)
  result = uiText(commands, result, maxCommands,
                  cint((gScreenWidth - int(width)) div 2),
                  cint(gScreenHeight - 164), notice.cstring, cint(2),
                  0xFFFFFFC0'u32)

proc sdvFrame*(commands: ptr Rsx2dCmd, maxCommands: cint): cint
    {.exportc: "sdv_frame", cdecl.} =
  if gWorld.isNil or commands.isNil or maxCommands <= 1:
    return 0
  if not gLoggedFirstFrame:
    gLoggedFirstFrame = true
    sdvLog("first frame")
  inc gFrameCount
  if gFrameCount == 60 or gFrameCount == 180 or gFrameCount == 600 or
     gFrameCount == 1200:
    sdvLog(("frame " & $gFrameCount).cstring)
  if gIntroActive:
    # The splash owns the whole screen until introDone: no world, HUD or modal
    # is drawn underneath it (TitleMenu is a full screen in vanilla, :1974).
    var introCount = 0
    let quads = buildIntroScene(gView.bank, IntroSlot, gIntro,
                                gScreenWidth, gScreenHeight,
                                shades = gIntroShades)
    for quad in quads:
      if introCount >= int(maxCommands):
        break
      emitIntroQuad(commands, introCount, quad)
      inc introCount
    return cint(introCount)
  if gStageFillTicks > 0:
    let stageTable = cast[ptr UncheckedArray[Rsx2dCmd]](commands)
    stageTable[0] = Rsx2dCmd(kind: Rsx2dFillRect, x: 0, y: 0,
                             w: int32(gScreenWidth), h: int32(gScreenHeight),
                             color: 0xFF2C6BD6'u32)
    return 1
  let table = cast[ptr UncheckedArray[Rsx2dCmd]](commands)
  var count = 0
  table[0] = Rsx2dCmd(kind: Rsx2dFillRect, x: 0, y: 0,
                      w: int32(gScreenWidth), h: int32(gScreenHeight),
                      color: 0xFF101418'u32)
  count = 1

  # Wave 2 NPC draw. Build the flat list once per frame from the facade's
  # primitive accessors; scene.nim never sees NpcEntity/Table/Option so the
  # explicit cint discipline stays intact. Filtered to the current location so
  # an NPC teleported off-map does not draw on the wrong screen.
  var npcList: seq[NpcDrawInfo] = @[]
  if int(gNpcHandle) != -1:
    let liveCount = npcCount(gNpcHandle)
    for i in 0 ..< liveCount:
      if npcLocationName(gNpcHandle, i) == locationName(gLocation):
        npcList.add NpcDrawInfo(
          positionX: npcPositionX(gNpcHandle, i),
          positionY: npcPositionY(gNpcHandle, i),
          facing: npcFacing(gNpcHandle, i),
          srcX: npcSrcX(gNpcHandle, i),
          srcY: npcSrcY(gNpcHandle, i))
  var machineList: seq[MachineDrawInfo] = @[]
  if gLocation == locationFarm:
    # Big craftables are placed only on the Farm in this slice. machineFrame
    # applies the vanilla base/next-index precedence; the saved showNextIndex is
    # authoritative (Object.cs:5505-5522), and scene.nim turns the final index
    # into the 16x32 sheet rect.
    for machine in gWorld.state.machines:
      let snapshot = machineSnapshotOf(machine)
      let flags = gMachineRules.machineFlags(machine.kind)
      let spriteData = MachineSpriteData(
        spriteIndex: some(machine.spriteIndex),
        showNextIndexWhileWorking: flags.showNextIndexWhileWorking,
        showNextIndexWhenReady: flags.showNextIndexWhenReady)
      # Object.cs:2606-2609 uses ShowNextIndexWhileWorking for a working
      # machine; the persisted flag is authoritative once ready
      # (Object.cs:4963). Forwarding some(false) while working would suppress
      # the Furnace's next frame, so only ready hands the saved flag through.
      let persisted =
        if snapshot.machinePhase == machineReady: some(machine.showNextIndex)
        else: none(bool)
      let frame = machineFrame(snapshot, machine.spriteIndex, spriteData,
                               showNextIndex = persisted)
      machineList.add MachineDrawInfo(
        tileX: machine.tileX, tileY: machine.tileY,
        spriteIndex: frame.spriteIndex, offset: frame.offset,
        flipX: machine.flipped)
  gView.buildFarmScene(gWorld, gScreenWidth, gScreenHeight,
                       showFarmFeatures = gLocation == locationFarm,
                       showBuildings = gLocation == locationFarm,
                       showFurniture = gLocation == locationFarmHouse,
                       npcs = npcList, machines = machineList,
                       farmerWalkFrame = WalkPhaseFrames[gWalkPhase])
  for quad in gView.quads:
    if count >= int(maxCommands):
      break
    emitQuad(commands, count, quad)
    inc count
  count = int(drawHud(commands, cint(count), maxCommands))
  if gShopOpen:
    count = int(drawShopMenu(commands, cint(count), maxCommands))
  if gCraftOpen:
    count = int(drawCraftMenu(commands, cint(count), maxCommands))
  if gDialogueNpcIndex >= 0:
    # The dialogue modal sits above the HUD/shop chrome but below the fade so a
    # day-end or warp transition still washes it out cleanly.
    count = int(drawDialogueBox(commands, cint(count), maxCommands))
  if gSleepConfirmOpen:
    count = int(drawSleepConfirm(commands, cint(count), maxCommands))
  if gShippingOpen.open:
    count = int(drawShippingSummary(commands, cint(count), maxCommands))
  count = int(drawNotice(commands, cint(count), maxCommands))
  if gGameMenu.open:
    # The GameMenu is the topmost opaque screen; draw it after the notice so a
    # stale world message cannot bleed through the cream panel.
    count = int(drawGameMenu(commands, cint(count), maxCommands))
  if gFade > 0:
    # Same explicit-cint discipline as drawHud/drawShopMenu: the selective
    # std/tables import no longer guarantees implicit int->cint coercion here.
    count = int(uiBlend(commands, cint(count), maxCommands, cint(0), cint(0),
                        cint(gScreenWidth), cint(gScreenHeight),
                        uint32(gFade) shl 24))
  cint(count)

proc sdvShutdown*() {.exportc: "sdv_shutdown", cdecl.} =
  sdvLog("shutdown requested")
  saveNow()
  gView = default(FarmView)
  gWorld = nil
  gSaveDocument = nil
