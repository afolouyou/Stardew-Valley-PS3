## PS3 host entry points. The C shim owns RSX, pad and sysutil; everything
## below is the same save/content/simulation/renderer core used by the host
## tools, driven at an exact 1/60 s step by the C frame loop.

import std/[options, sets, strformat, strutils, tables]
from std/private/oscommon import fileExists
import stardew_ps3/fileio
import stardew_ps3/host/[clock, dialogue, locations, services]
import stardew_ps3/save_xml
import stardew_ps3/content/[actions, data, map, warps]
import stardew_ps3/content/machines as machine_content
import stardew_ps3/render/[font, hud_view, intro_view, menu_view, scene, texture, title_view, uv]
import bones_rhi
import stardew_ps3/sim/[calendar, collision, crafting, festival, items, machines, model, npc_facade, resources, rng, shop, weather, world]
from stardew_ps3/sim/movement import warpLookahead
import stardew_ps3/platform/ps3
import stardew_ps3/platform/services as platform_services
import stardew_ps3/platform/audio
import stardew_ps3/ui/[dialogue, game_menu, intro, machine_adapter, machine_ui, shipping_summary, shop_helpers, sleep_prompt, title, ux_hints, ux_machine]

type
  ShopMenuMode = enum
    shopBrowse   ## scrolling the stock list, choosing quantity
    shopSell     ## scrolling the player's inventory to sell

const
  ## Spare texture-bank slot that holds the splash atlas while the intro runs
  ## (TextureBank has 15 slots; the farm uses 0..10 and the menu none extra).
  IntroSlot = 14
  ## Title screen atlases, loaded only after the splash so the boot heap peak
  ## stays low (hardware is fragile there). 11..13 are free: the world uses
  ## 0..10 and the intro atlas sits in 14.
  TitleSlot = 13
  CloudsSlot = 12
  ## HEN does not mount /app_home for a fake-package title (probe: ENOENT),
  ## while the installed content is readable by absolute path. Resolve the
  ## roots once in sdvInit so saves, assets and debug_start work on hardware.
  AppHomeRoot = "/app_home"
  InstalledRoot = "/dev_hdd0/game/SDVPS3000/USRDIR"
  DefaultScreenWidth = 1280
  DefaultScreenHeight = 720
  MaxCommands = 8192

type
  ## Title actions that wait for the black fade (P0.2 Load, P1.3 Exit).
  TitlePending = enum
    tpendNone, tpendLoad, tpendExit

var
  gSaveDocument: SaveDocument
  gWorld: FarmWorld
  ## Wave 2 NPC registry handle (opaque distinct int from sim/npc_facade).
  ## -1 means "no runtime allocated yet"; every accessor in the facade treats
  ## an invalid handle as empty, so early-return paths stay safe.
  gNpcHandle = NpcHandle(-1)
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
  gError = ""
  ## Init failure stage for hardware diagnosis: 1 = save unreadable,
  ## 2 = asset/view error, 3 = exception, 4 = Defect. main.c paints the colour.
  gErrorStage = 0
  ## Roots resolved in sdvInit. /app_home is not mounted for a fake-package
  ## title on this HEN, while the installed USRDIR is readable by absolute
  ## path, so both save and assets hang off the resolved root.
  gInstallRoot = AppHomeRoot
  AssetRoot = AppHomeRoot & "/assets"
  SavePath = AppHomeRoot & "/save.xml"
  DefaultSavePath = AppHomeRoot & "/save_default.xml"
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
  gVolumeHudTicks = 0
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
  # Title screen (after the splash, before the world). render/title_view paints
  # the opaque valley and the four buttons; this is only the selection and
  # whether the title currently owns the pad.
  gTitle = initTitle()
  gTitleActive = false
  gTitleBound = false
  # Title P0.2/P1.3: Load and Exit darken the screen before acting. Input is
  # frozen while gTitlePending is set; the action runs at full black.
  gTitlePending: TitlePending
  gTitleFade = 0
  gTitleMusicSwapped = false
  # Title UI audio: one gunshot per button that pops, one footstep per cursor
  # move, and the splash's three logo clicks (elapsed 1.0/2.5/3.0 s).
  gTitleShownButtons = 0
  gIntroClickIdx = 0
  # Splash easter egg roll. A private generator seeded lazily from the poke
  # time, deliberately separate from the save/game RNG so a poke never shifts
  # world outcomes and every session does not open on the same 2% special.
  gIntroRng: CompatRandom
  gIntroRngReady = false
  ## Boot breadcrumbs written to /app_home/boot.log (sdv_log) so a hardware
  ## launch that dies before the first visible frame still shows how far it
  ## got. Each flag keeps the log to one line per phase.
  gLoggedFirstFrame = false
  gLoggedFirstWorldTick = false
  gFrameCount = 0
  gTickCount = 0
  # Machine interaction session. The pure ux_machine flow owns the mode,
  # pending confirmation and notice lifetime; ps3_main only tracks which
  # placed machine is currently faced and caches the line to draw.
  gMachineUx: MachineUxState
  gMachineFocus = -1
  gMachineRules: MachineRuleSet
  gMachinePrompt = ""
  # Vanilla clock HUD cache (DayTimeMoneyBox). The face, date, time, money dial
  # and season/weather icons are static between clock ticks / day rollovers /
  # purchases / season changes, so the command list is rebuilt only when one of
  # those inputs changes and copied verbatim into the frame buffer otherwise.
  # The transient overlays (volume, status notice) still draw every frame.
  # Vanilla clock HUD cache (DayTimeMoneyBox). The drawing state lives in
  # render/hud_view; this is only the live cache instance.
  gHudCache: HudClockCache

proc sdvError*(): cstring {.exportc: "sdv_error", cdecl.} =
  gError.cstring

proc sdvErrorStage*(): cint {.exportc: "sdv_error_stage", cdecl.} =
  cint(gErrorStage)

proc setStatus(message: string) =
  gStatus = message
  gStatusTicks = 180

proc playSfx(sfx: Sfx) =
  if sfx != sfxNone:
    audioPlayCue(sfx)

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
  audioMusic(track)

proc titleAmbient() =
  ## Opening loop while the valley rises. spring_day_ambient is the vanilla
  ## outdoor day loop; fall back to spring1 when the cue was not extracted.
  if fileExists(AssetRoot & "/audio/music/spring_day_ambient.mp3"):
    audioMusic("spring_day_ambient")
  elif fileExists(AssetRoot & "/audio/music/spring1.mp3"):
    audioMusic("spring1")

proc titleTheme() =
  ## The MainTheme takes over once the logo swipe ends (P1.4).
  if fileExists(AssetRoot & "/audio/music/MainTheme.mp3"):
    audioMusic("MainTheme")

proc closeTitleToWorld() =
  ## P0.2: the title has faded to black; drop the atlases, resume the world at
  ## full black and let advanceFade fade it in.
  gTitleActive = false
  gTitle.closeTitle()
  gView.bank[TitleSlot] = default(Texture)
  gView.bank[CloudsSlot] = default(Texture)
  gTitleBound = false
  gTitlePending = tpendNone
  gTitleFade = 0
  refreshMusic()
  gFade = 255
  gFadeDirection = -1

proc sdvMusicRefresh*() {.exportc: "sdv_music_refresh", cdecl.} =
  if not gWorld.isNil:
    refreshMusic()

proc sdvAudioBoot*(root: cstring): cint {.exportc: "sdv_audio_boot", cdecl.} =
  ## Called by platform/ps3/main.c once the runtime asset root is known. Starts
  ## bones_audio and registers the cue table generated from the manifest.
  ## Returns 1 on success; the game keeps running silently otherwise.
  if audioBoot($root): 1 else: 0

proc sdvCueSelect*(): cint {.exportc: "sdv_cue_select", cdecl.} =
  ## The C volume chord needs the select cue id without duplicating the Sfx
  ## enum in main.c.
  cint(audioCueIndex(sfxSelect))

proc sdvIntroActive*(): cint {.exportc: "sdv_intro_active", cdecl.} =
  ## Lets the pad shim keep L2+Cross for the splash poke instead of treating
  ## it as the audio volume chord.
  (if gIntroActive: 1 else: 0)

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
  platformPump()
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
  if not rhiSetTextureSlot(slot, texture.width, texture.height,
                           addr words[0]):
    setStatus("texture slot " & $slot & " failed")

proc bindTitleAtlases(): bool =
  ## Load the painted title sheets once the splash is over: TitleButtons (sign
  ## and the four buttons) into slot 13 and Clouds into slot 12. Deferring them
  ## keeps the boot heap peak low. Cursors (slot 9) is already resident from
  ## the farm view. Returns false and leaves the title on its flat sky when a
  ## sheet is missing.
  gView.bank[TitleSlot] =
    loadTexture(AssetRoot & "/textures/Minigames_TitleButtons.rgba")
  gView.bank[CloudsSlot] =
    loadTexture(AssetRoot & "/textures/Minigames_Clouds.rgba")
  if gView.bank[TitleSlot].width <= 0 or gView.bank[CloudsSlot].width <= 0:
    return false
  uploadTextureSlot(gView.bank, TitleSlot)
  uploadTextureSlot(gView.bank, CloudsSlot)
  true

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

proc presentLocationView(view: var FarmView) =
  uploadTextureBank(view.bank)
  releaseTexturePixels(view.bank)

proc installLocationHooks() =
  locationHooks = LocationHooks(
    setStatus: setStatus,
    playSfx: playSfx,
    refreshMusic: refreshMusic,
    presentView: presentLocationView)

proc installHostCallbacks() =
  ## Adapters from the platform ABI into host/services, so host/* keeps zero
  ## ps3_api imports. Sfx cues cross as ints (Sfx is declared in locations).
  services.installHostServices(HostServices(
    log: proc(message: string) = platformLog(message),
    pump: platformPump,
    playSfx: proc(cue: int) = playSfx(Sfx(cue)),
    textWidth: proc(text: string, scale: int): int =
      textWidth(fontSprite, text, vanillaScale(fontSprite, scale))))

proc saveNow() =
  if gSaveDocument.isNil or gWorld.isNil:
    return
  gSaveDocument.setGameState(gWorld.state)
  # Hardware freeze probe: stamp the write so a suspend that invalidates the
  # app_home mount shows up as "saveNow start" with no matching end.
  platformLog("saveNow start")
  let saved = writeTextFile(SavePath, gSaveDocument.toXml())
  platformLog("saveNow end")
  if saved:
    setStatus("Saved")
  else:
    setStatus("Save failed")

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

proc drawShopMenu(commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Geometry locals are cint so they bind directly to the ps3_rsx2d_ui ABI
  ## without relying on implicit int->cint coercion, which std/tables' selective
  ## import no longer guarantees once hasKey enters scope.
  result = count
  # Centered panel sized for eight rows plus header/footer chrome.
  let panelW = cint(760)
  let panelH = cint(460)
  let px = cint((gScreenWidth - int(panelW)) div 2)
  let py = cint((gScreenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands,int(result),int(maxCommands), px, py, panelW, panelH,
                   0xE0201810'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py, panelW, cint(4),
                  0xFFC8A050'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A050'u32))
  # Panel chrome is UI text (SpriteFont1); the dense stock rows are details
  # (SmallFont) because the 40 px row pitch is tighter than SpriteFont1's
  # 42 px line. Both fonts share the uploaded atlas.
  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  let rowSize = vanillaScale(fontSmall, 2)
  let title =
    if gShopMode == shopBrowse: "Pierre's General Store - Buy"
    else: "Pierre's General Store - Sell"
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(24), py + cint(16), title, cint(titleSize),
                    0xFFFFE0A0'u32)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + panelW - cint(300), py + cint(16),
                    "$" & $gWorld.state.farmer.money, cint(titleSize),
                    0xFFFFFFFF'u32)
  if gShopMode == shopBrowse:
    let last = min(gShopScroll + ShopVisibleRows, gShopEntries.len)
    for i in gShopScroll ..< last:
      let entry = gShopEntries[i]
      let y = py + cint(56 + (i - gShopScroll) * 40)
      let highlighted = i == gShopCursor
      if highlighted:
        result = cint(uiBlend(commands,int(result),int(maxCommands), px + cint(12), y - cint(4),
                         panelW - cint(24), cint(36), 0x40FFFFFF'u32))
      var label = entry.item.name
      if entry.stock != HighValueStock:
        label.add "  [" & $entry.stock & "]"
      if entry.outOfSeason:
        label.add "  (out of season)"
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + cint(24), y, label, cint(rowSize),
                        if highlighted: 0xFFFFFFFF'u32 else: 0xFFD0C0A8'u32)
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + panelW - cint(190), y, $entry.price & "g",
                        cint(rowSize), 0xFF80E080'u32)
    let sel = selectedEntry()
    let qtyLine = "Qty x" & $gShopQuantity & "   Total " &
      $(sel.price * gShopQuantity) & "g"
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(24), py + panelH - cint(60), qtyLine,
                      cint(titleSize), 0xFFFFE0A0'u32)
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
        result = cint(uiBlend(commands,int(result),int(maxCommands), px + cint(12), y - cint(4),
                         panelW - cint(24), cint(36), 0x40FFFFFF'u32))
      var label = "(empty)"
      var price = 0
      if slots[i].isSome:
        label = slots[i].get.name & " x" & $slots[i].get.stack
        price = sellUnitPrice(slots[i].get)
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + cint(24), y, label, cint(rowSize),
                        if highlighted: 0xFFFFFFFF'u32 else: 0xFFD0C0A8'u32)
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + panelW - cint(190), y, $price & "g",
                        cint(rowSize), 0xFF80E080'u32)
    let qtyLine = "Qty x" & $gShopQuantity
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(24), py + panelH - cint(60), qtyLine,
                      cint(titleSize), 0xFFFFE0A0'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(24), py + panelH - cint(32),
                    flowHintText(if gShopMode == shopSell: flowShopSell
                                 else: flowShopBuy),
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)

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

proc drawCraftMenu(commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Text-only recipe list until the object/portrait atlases carry icons, so
  ## each row is the recipe name plus a Ready/Missing marker and the panel
  ## footer expands the highlighted recipe's ingredient counts.
  result = count
  let panelW = cint(CraftPanelW)
  let panelH = cint(CraftPanelH)
  let px = cint((gScreenWidth - int(panelW)) div 2)
  let py = cint((gScreenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands,int(result),int(maxCommands), px, py, panelW, panelH,
                   0xE0201810'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py, panelW, cint(4),
                  0xFFC8A050'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A050'u32))
  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  let rowSize = vanillaScale(fontSmall, 2)
  let title = "Crafting  (" & $gCraftRecipes.len & " recipes)"
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(24), py + cint(16), title, cint(titleSize),
                    0xFFFFE0A0'u32)
  let last = min(gCraftScroll + CraftVisibleRows, gCraftRecipes.len)
  for i in gCraftScroll ..< last:
    let name = gCraftRecipes[i]
    let y = py + cint(56 + (i - gCraftScroll) * CraftRowH)
    let highlighted = i == gCraftCursor
    if highlighted:
      result = cint(uiBlend(commands,int(result),int(maxCommands), px + cint(12), y - cint(4),
                       panelW - cint(24), cint(36), 0x40FFFFFF'u32))
    var label = name
    if gContent.craftingRecipes.hasKey(name) and
       gContent.craftingRecipes[name].outputs.len > 0:
      let produced = gContent.craftingRecipes[name].outputs[0].count
      if produced > 1:
        label.add "  x" & $produced
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(24), y, label, cint(rowSize),
                      if highlighted: 0xFFFFFFFF'u32 else: 0xFFD0C0A8'u32)
    let ready = gCraftReady[i]
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + panelW - cint(140), y,
                      if ready: "Ready" else: "Missing", cint(rowSize),
                      if ready: 0xFF80E080'u32 else: 0xFFE08080'u32)
  # Divider between the list and the selected recipe's ingredient detail.
  result = cint(uiFill(commands,int(result),int(maxCommands), px + cint(16),
                  py + cint(330), panelW - cint(32), cint(2),
                  0x60C8A050'u32))
  if gCraftCursor >= 0 and gCraftCursor < gCraftRecipes.len:
    let name = gCraftRecipes[gCraftCursor]
    if gContent.craftingRecipes.hasKey(name):
      result = textCmds(commands, result, maxCommands, fontSprite,
                        px + cint(24), py + cint(340), "Ingredients: " & name,
                        cint(titleSize), 0xFFFFE0A0'u32)
      let recipe = gContent.craftingRecipes[name]
      let ingStep = lineHeight(fontSmall, rowSize)
      # Start below the "Ingredients" line box: SpriteFont1 is 42 px tall, so
      # the old fixed 368 put the first ingredient row on top of the title.
      var lineY = py + cint(340) + cint(lineHeight(fontSprite, titleSize)) +
                  cint(2)
      for ing in recipe.ingredients:
        let owned = countMatching(gWorld.state.farmer.inventory, ing.itemId,
                                  gContent)
        let line = ingredientLabel(ing.itemId, gContent) & "   " &
          $owned & "/" & $ing.count
        result = textCmds(commands, result, maxCommands, fontSmall,
                          px + cint(32), lineY, line, cint(rowSize),
                          if owned >= ing.count: 0xFF80E080'u32
                          else: 0xFFE08080'u32)
        lineY += cint(ingStep)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(24), py + panelH - cint(32),
                    flowHintText(flowCrafting),
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)

proc drawGameMenu(commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Thin host adapter for the stage-3 refactor: hand the pure view the current
  ## menu state and the Objects atlas dimensions. All geometry and emission
  ## live in render/menu_view.
  let inv = gWorld.state.farmer.inventory
  let objects = gView.bank[ObjectsSlot]
  menu_view.drawGameMenu(commands, count, maxCommands,
    menu_view.GameMenuView(
      open: gGameMenu.open,
      screenWidth: gScreenWidth,
      screenHeight: gScreenHeight,
      tab: gGameMenu.tab,
      selected: gGameMenu.cursorClamp(inv),
      notice: gGameMenu.notice,
      noticeTicks: gGameMenu.noticeTicks,
      inventory: inv,
      held: gGameMenu.held,
      objects: menu_view.MenuIconTex(slot: ObjectsSlot, width: objects.width,
                                     height: objects.height)))

proc drawDialogueBox(commands: ptr RhiCmd, count, maxCommands: cint): cint =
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
  # Dialogue is vanilla's dialogueFont (SpriteFont1), so the line step is the
  # font's own line height instead of the old 34 px baked cell: SpriteFont1 is
  # a 42 px line and the box has to grow with it or lines would overlap.
  discard beginText(fontSprite)
  let bodySize = vanillaScale(fontSprite, 2)
  let bodyStep = lineHeight(fontSprite, bodySize)
  let neededH = DialogueHeaderH +
                gDialoguePageLines.len * bodyStep + DialogueHintH
  let panelH = cint(clamp(neededH, DialoguePanelMinH, DialoguePanelMaxH))
  let px = cint((gScreenWidth - int(panelW)) div 2)
  let py = cint(max(8, gScreenHeight - int(panelH) - DialoguePanelBottom))
  # Panel body + gold border strips, matching the shop chrome palette.
  result = cint(uiBlend(commands,int(result),int(maxCommands), px, py, panelW, panelH,
                   0xE0201810'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py, panelW, cint(4),
                  0xFFC8A050'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A050'u32))
  # Speaker name header. npcName returns "" for dead indices; fall back to a
  # blank string rather than crashing on .cstring of a missing entry.
  var speaker = ""
  if int(gNpcHandle) != -1 and gDialogueNpcIndex >= 0:
    speaker = npcName(gNpcHandle, gDialogueNpcIndex)
  if speaker.len > 0:
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(DialoguePadX), py + cint(10), speaker,
                      cint(bodySize), 0xFFFFE0A0'u32)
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
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(DialoguePadX), y, text, cint(bodySize),
                      0xFFFFFFFF'u32)
    remaining -= line.len + 1
    y += cint(bodyStep)
  # Advance hint appears once every glyph is on screen; show the page counter
  # when the line split into more than one page.
  if gDialogueCharsShown >= gDialoguePageChars:
    let hint =
      if gDialoguePages.len > 1:
        $(gDialoguePageIndex + 1) & "/" & $gDialoguePages.len & "  Cross >>"
      else:
        "Cross >>"
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + panelW - cint(160), py + panelH - cint(32), hint,
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)

proc drawSleepConfirm(commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Minimal bed prompt. Vanilla routes the FarmHouse bed action through a
  ## QuestionDialogue with Yes/No responses (GameLocation.cs:3786); the port
  ## draws the same two choices over the map without the event/question engine.
  result = count
  let panelW = cint(460)
  let panelH = cint(190)
  let px = cint((gScreenWidth - int(panelW)) div 2)
  let py = cint((gScreenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands,int(result),int(maxCommands), px, py, panelW, panelH,
                   0xE0201810'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py, panelW, cint(4),
                  0xFFC8A060'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A060'u32))
  discard beginText(fontSprite)
  let promptSize = vanillaScale(fontSprite, 2)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(24), py + cint(20), "Go to sleep?",
                    cint(promptSize), 0xFFFFFFFF'u32)
  let yesX = px + cint(90)
  let noX = px + cint(280)
  let choiceY = py + cint(100)
  if gSleepChoice == sleepYes:
    result = cint(uiBlend(commands,int(result),int(maxCommands), yesX - cint(14),
                     choiceY - cint(8), cint(120), cint(44), 0x40FFFFFF'u32))
  else:
    result = cint(uiBlend(commands,int(result),int(maxCommands), noX - cint(14),
                     choiceY - cint(8), cint(120), cint(44), 0x40FFFFFF'u32))
  result = textCmds(commands, result, maxCommands, fontSprite, yesX, choiceY,
                    "Yes", cint(promptSize), 0xFFFFFFFF'u32)
  result = textCmds(commands, result, maxCommands, fontSprite, noX, choiceY,
                    "No", cint(promptSize), 0xFFFFFFFF'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(24), py + panelH - cint(34),
                    "Cross confirm   Circle cancel",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)

proc drawShippingSummary(commands: ptr RhiCmd, count,
                         maxCommands: cint): cint =
  ## Informational overnight shipping panel. The chrome intentionally mirrors
  ## drawSleepConfirm; the money was already credited, so this only reports the
  ## shipped lines, non-zero category totals and the grand total.
  result = count
  let panelW = cint(640)
  let panelH = cint(480)
  let px = cint((gScreenWidth - int(panelW)) div 2)
  let py = cint((gScreenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands,int(result),int(maxCommands), px, py, panelW, panelH,
                   0xE0201810'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py, panelW, cint(4),
                  0xFFC8A060'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A060'u32))
  discard beginText(fontSprite)
  let shipTitleSize = vanillaScale(fontSprite, 2)
  let shipRowSize = vanillaScale(fontSmall, 2)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(24), py + cint(16), "Shipping",
                    cint(shipTitleSize), 0xFFFFE0A0'u32)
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
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(28), y, label, cint(shipRowSize), color)
    if row.kind == shippingItemRow:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + cint(370), y, "x" & $row.count,
                        cint(shipRowSize), color)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(480), y, formatMoney(row.value) & "g",
                      cint(shipRowSize), color)
    y += cint(30)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(24), py + panelH - cint(34),
                    "L1/R1 page   Cross/Circle close",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
  if gShippingPages.len > 1:
    let pageText = $(pageIndex + 1) & "/" & $gShippingPages.len
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + panelW -
                        cint(24 + textWidth(fontSmall, pageText,
                                            vanillaScale(fontSmall, 1))),
                      py + panelH - cint(34), pageText,
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)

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

proc emitIntroQuad(commands: ptr RhiCmd, index: int, quad: IntroQuad) =
  ## One splash quad, same command encoding as emitQuad. The white background
  ## is an opaque fill; the two logo sprites use the alpha-cutout textured kind
  ## with their own alpha byte and point-sampled texel-centre UVs.
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[index]
  command.x = int32(quad.dstX)
  command.y = int32(quad.dstY)
  command.w = int32(quad.dstW)
  command.h = int32(quad.dstH)
  command.u0 = 0
  command.v0 = 0
  command.u1 = int32(RhiUvScale)
  command.v1 = int32(RhiUvScale)
  case quad.kind
  of introFill:
    command.kind = RhiKindFillRect
    command.color = quad.color and 0x00FFFFFF'u32
  of introSprite:
    command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, quad.slot)
    command.color = (uint32(quad.alpha) shl 24) or
      (quad.color and 0x00FFFFFF'u32)
    let mapped = spriteUv(quad.srcX, quad.srcY, quad.srcW, quad.srcH,
                          quad.texW, quad.texH, RhiUvScale, false)
    command.u0 = mapped.u0
    command.v0 = mapped.v0
    command.u1 = mapped.u1
    command.v1 = mapped.v1
  table[index] = command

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

  if gTitleActive:
    # Title screen owns the pad. The entrance runs on the fixed step (16 ms,
    # same truncation as the splash); Cross/Start during it skips to the
    # finished menu, exactly the vanilla click. Once ready, New/Co-op explain
    # that they are out of scope without closing; Load closes and hands the
    # frame to the world; Exit asks the C shim to quit through
    # sdv_exit_requested. Circle only skips the entrance; after that it is
    # consumed with no action (there is no previous screen). Time stays frozen
    # because shouldTimePass treats the title as an open modal.
    gTitle.stepTitleEntrance(int(FixedStepSeconds * 1000.0))
    # P1.4: the ambient loop hands over to the MainTheme when the sign has
    # finished its swipe; the buttons are still popping at this point.
    if not gTitleMusicSwapped and gTitle.entranceLogoSwipe() >= 1.0:
      gTitleMusicSwapped = true
      titleTheme()
    # Buttons pop one at a time; each new cell gets the vanilla gunshot.
    let shownButtons = int(gTitle.entranceButtonsDX() * 4.0)
    if shownButtons > gTitleShownButtons:
      gTitleShownButtons = shownButtons
      playSfx(sfxGunshot)
    if not gTitle.titleReady():
      # P1.1: Circle (craft/back) skips the entrance too; the press is eaten.
      if use or menu or openCraft:
        gTitle.skipTitleEntrance()
      return
    if gTitlePending != tpendNone:
      # P0.2/P1.3: hold the pad while the screen darkens; act at full black.
      gTitleFade = min(255, gTitleFade +
        (if gTitlePending == tpendLoad: 17 else: 9))
      if gTitleFade >= 255:
        if gTitlePending == tpendLoad:
          closeTitleToWorld()
        else:
          gExitRequested = true
      return
    let cursorBefore = gTitle.cursor
    if upPressed or leftPressed:      # P1.2: L/R work like up/down.
      gTitle.moveTitleCursor(-1)
    elif downPressed or rightPressed:
      gTitle.moveTitleCursor(1)
    if gTitle.cursor != cursorBefore:
      playSfx(sfxFootstep)
    if use or menu:
      case gTitle.activate()
      of taNew, taCoop:
        gWorld.notice = "Not available in this build"
        gNoticeTicks = 150
        playSfx(sfxCancel)
      of taLoad:
        gTitlePending = tpendLoad
        playSfx(sfxSelect)
      of taExit:
        playSfx(sfxBigSelect)
        gTitlePending = tpendExit
      of taNone:
        discard
    return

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
      rebindSeasonalView(gWorld, false)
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
    elif doorAhead(gWorld):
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
    discard tryMapWarp(gWorld, PlayerInput(up: up, down: down, left: left,
                                          right: right, running: gAutoRun))

proc resolveInstallRoot(): string =
  if pathExists(AppHomeRoot & "/assets/data/shops.json"):
    return AppHomeRoot
  if pathExists(InstalledRoot & "/assets/data/shops.json"):
    return InstalledRoot
  AppHomeRoot

proc sdvInit*(width, height: cint): cint {.exportc: "sdv_init", cdecl.} =
  try:
    installPs3PlatformServices()
    platformLog("sdv_init begin")
    gInstallRoot = resolveInstallRoot()
    AssetRoot = gInstallRoot & "/assets"
    locations.AssetRoot = AssetRoot
    SavePath = gInstallRoot & "/save.xml"
    DefaultSavePath = gInstallRoot & "/save_default.xml"
    setPs3Paths(AssetRoot, SavePath)
    platformLog(("install root: " & gInstallRoot).cstring)
    textureFailureHook = proc(path, reason: string) =
      platformLog(("tex fail: " & path & " " & reason).cstring)
    fontLogHook = proc(message: string) =
      platformLog(("[font] " & message).cstring)
    installLocationHooks()
    installHostCallbacks()
    if width > 0 and height > 0:
      gScreenWidth = int(width)
      gScreenHeight = int(height)
    platformLog("reading save")
    platformPump()
    platformLog("save read start")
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
        platformLog("adopted save_default.xml in memory")
    if saveXml.len == 0:
      platformLog("save read end: 0 bytes")
      gError = "cannot read " & SavePath
      gErrorStage = 1
      return 0
    platformLog(("save read end: " & $saveXml.len & " bytes").cstring)
    platformPump()
    gSaveDocument = loadSaveXml(saveXml)
    saveXml = ""            # free the 3.7 MB XML string; the DOM owns the state
    platformLog("save parsed")
    platformPump()
    platformLog(("known recipes: " & $gSaveDocument.state.farmer.knownRecipes.len).cstring)
    platformLog(("stats daysPlayed: " & $gSaveDocument.state.daysPlayed &
            " gameId: " & $gSaveDocument.state.uniqueIdForThisGame).cstring)
    platformLog(("farm litter loaded: " &
            $gSaveDocument.state.farm.objects.len).cstring)
    platformPump()
    gContent = loadContent(AssetRoot & "/data")
    platformPump()
    gMachineRules = machine_content.loadMachineRuleSet(
      AssetRoot & "/data/machines.json")
    platformLog("content parsed")
    platformLog(("crafting recipes loaded: " & $gContent.craftingRecipes.len).cstring)
    platformLog(("big craftables loaded: " & $gContent.bigCraftables.len).cstring)
    # Wave 2 social core: try loading real dialogue from dialogues.json first;
    # fall back to hand-authored placeholders when the asset dump has not been
    # run yet (or produced an empty table). Either way gDialogues ends up as
    # Table[string, Table[string, string]] keyed by NPC name, shaped like
    # vanilla's Characters/Dialogue/<Name> payload (NPC.cs:438-472).
    let loadedDialogues = loadDialogues(AssetRoot & "/data/dialogues.json")
    if loadedDialogues.len > 0:
      gDialogues = loadedDialogues
      platformLog(("dialogues loaded: " & $loadedDialogues.len & " NPCs").cstring)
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
      platformLog("dialogues: using built-in placeholders")
    # Wave 3 weather seam: load the flat rainy payload. Optional like every
    # other dump artifact; an empty table disables the override entirely,
    # matching a missing Characters/Dialogue/rainy XNB in vanilla.
    gRainyLines = loadRainyDialogue(AssetRoot & "/data/rainy.json")
    platformLog(("rainy dialogue loaded: " & $gRainyLines.len & " NPCs").cstring)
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
    platformLog(("location contexts loaded: " & $gLocationContexts.len & " contexts, " &
            $condTotal & " conditions").cstring)
    # Wave 3 festivals + birthdays: the two tables feeding the short-circuits
    # that run BEFORE WeatherConditions in vanilla's daily roll
    # (LocationWeather.cs:158-170). Optional like every other dump artifact;
    # empty tables disable both gates without changing any other behavior,
    # which is why pre-dump installs still get correct early-game skies.
    gFestivals = loadFestivals(AssetRoot & "/data/festivals.json")
    gPassiveFestivals = loadPassiveFestivals(AssetRoot & "/data/passive_festivals.json")
    platformLog(("festivals loaded: " & $gFestivals.len & " dates, " &
            $gPassiveFestivals.len & " passives").cstring)
    gFarmMap = loadMap(AssetRoot & "/maps/Farm.json")
    platformLog("farm map parsed")
    gHouseMap = loadMap(AssetRoot & "/maps/FarmHouse.json")
    platformLog("house map parsed")
    gBusMap = loadMap(AssetRoot & "/maps/BusStop.json")
    platformLog("bus stop map parsed")
    gTownMap = loadMap(AssetRoot & "/maps/Town.json")
    platformLog("town map parsed")
    gWarps[locationFarm] = warps.parseWarps(gFarmMap)
    gWarps[locationFarmHouse] = warps.parseWarps(gHouseMap)
    gWarps[locationBusStop] = warps.parseWarps(gBusMap)
    gWarps[locationTown] = warps.parseWarps(gTownMap)
    gClock = newGameClock()

    let debugStart = readTextFile(gInstallRoot & "/debug_start.txt").strip
    platformLog(("debug start " & debugStart).cstring)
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
    # Host clock layer: hand it the live world and the loaded data tables, and
    # wire the glue that stays in this file (save, music, status, the menus the
    # clock does not own). installWeatherReroll below uses clockEnv.
    clockEnv.world = gWorld
    clockEnv.uniqueId = gSaveDocument.summary.uniqueIDForThisGame
    clockEnv.festivals = gFestivals
    clockEnv.passiveFestivals = gPassiveFestivals
    clockEnv.locationContexts = gLocationContexts
    clockEnv.npcTilePassable = npcTilePassable
    clockEnv.npcTerrainBonus = npcTerrainBonus
    clockHooks.saveNow = proc() = saveNow()
    clockHooks.refreshMusic = proc() = refreshMusic()
    clockHooks.setStatus = proc(message: string) = setStatus(message)
    clockHooks.otherModalsOpen = proc(): bool =
      gTitleActive or gShopOpen or gCraftOpen or gGameMenu.open or
        machineUxBlocksTime(gMachineUx)
    installWeatherReroll()
    # Pass-out fee cap: LocationContexts.Default.MaxPassOutCost, now emitted by
    # the assetdump. A dump without it leaves none and passOut charges nothing.
    gWorld.maxPassOutCost = gLocationContexts.getOrDefault("Default").maxPassOutCost
    platformLog("world built")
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
    platformLog(("npcs spawned: " & $npcLive).cstring)
    # Host dialogue layer and the clock's NPC handle (created above).
    clockEnv.npcHandle = gNpcHandle
    dialogueEnv.world = gWorld
    dialogueEnv.npcHandle = gNpcHandle
    dialogueEnv.dialogues = gDialogues
    dialogueEnv.rainyLines = gRainyLines
    dialogueEnv.festivals = gFestivals
    dialogueEnv.uniqueId = gSaveDocument.summary.uniqueIDForThisGame
    dialogueHooks.notice = proc(message: string) = showActionNotice(message)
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
    useLocation(gWorld, startLocation, finalX, finalY, initial = true)
    platformLog("view built")
    if gIntroActive:
      # The intro owns the first frames; load its atlas into the spare slot and
      # upload just that one. A missing dump leaves the white splash only.
      gIntroShades = (gSaveDocument.summary.uniqueIDForThisGame and 1) == 1
      if bindIntroTexture(gView.bank, IntroSlot, AssetRoot & "/textures/"):
        gIntroBound = true
        uploadTextureSlot(gView.bank, IntroSlot)
        platformLog("intro atlas bound")
    if gView.error.len > 0:
      gError = gView.error
      gErrorStage = 2
      return 0
    platformLog("textures uploaded")
    # SpriteFont metrics and atlas pixels. The atlas itself is uploaded to the
    # shared font slot on the first text pass (beginText).
    let fontCount = loadFonts(AssetRoot & "/textures", AssetRoot & "/fonts")
    platformLog(("fonts loaded: " & $fontCount).cstring)
    var texBytes = 0
    var texCount = 0
    for texture in gView.bank:
      if texture.width > 0 and texture.height > 0:
        inc texCount
        texBytes += texture.width * texture.height * 4
    platformLog(("textures: " & $texCount & " slots, " &
            $(texBytes div 1024) & " KiB").cstring)
    platformLog("init complete")
    setStatus("Loaded " & locationName(startLocation))
    if debugCraftMenu:
      # RPCS3 smoke affordance: open the crafting page at boot so the recipe
      # list, ingredient detail and overlay draw path run without pad input.
      openCraftMenu()
      var readyCount = 0
      for ready in gCraftReady:
        if ready:
          inc readyCount
      platformLog(("craft menu built: " & $gCraftRecipes.len & " recipes, " &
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
    # addition). L2+Cross pokes the logo instead (the vanilla easter egg).
    # The press is consumed here and never reaches the world.
    if use != 0:
      if audioModifier != 0:
        # Easter egg (TitleMenu.cs:912-945): L2+Cross pokes the logo instead of
        # skipping. The roll picks Duck, fishSlap or the 2% special.
        if not gIntroRngReady:
          gIntroRngReady = true
          gIntroRng = initCompatRandom(int32(gIntro.elapsedMs * 7919 + 0x5D5A1))
        case gIntro.introPoke(gIntroRng.nextDouble())
        of ipDuck:
          playSfx(sfxDuck)
        of ipFishSlap:
          playSfx(sfxFishSlap)
        of ipSpecial:
          playSfx(sfxMossCut)
        of ipNone:
          discard
      else:
        introSkip(gIntro)
    elif menu != 0:
      introSkip(gIntro)
    introStep(gIntro, int(FixedStepSeconds * 1000.0))
    # The logo ticks at 1.0/2.5/3.0 s; a skipped splash plays none of them.
    if gIntro.skipped:
      gIntroClickIdx = 3
    while gIntroClickIdx < 3 and
        gIntro.elapsedMs >= [1000, 2500, 3000][gIntroClickIdx]:
      playSfx(sfxMouseClick)
      inc gIntroClickIdx
    if introDone(gIntro):
      gIntroActive = false
      platformLog("intro finished")
      if gIntroBound:
        # Release the CPU-side atlas; the RSX slot stays allocated but is not
        # referenced by anything after this point.
        gView.bank[IntroSlot] = default(Texture)
        gIntroBound = false
      # The title is the next screen; load its sheets now that the splash is
      # done and hand it the pad.
      if bindTitleAtlases():
        gTitleBound = true
        platformLog("title atlases bound")
      gTitle.openTitle()
      gTitleActive = true
      gTitleMusicSwapped = false
      gTitleShownButtons = 0
      titleAmbient()
      platformLog("title screen")
    return
  inc gTickCount
  if gTickCount in [60, 120, 180, 240, 300, 360, 420, 480, 540, 600, 1200]:
    platformLog(("tick " & $gTickCount).cstring)
  if not gLoggedFirstWorldTick:
    gLoggedFirstWorldTick = true
    platformLog("first world tick")
  if audioModifier != 0:
    gVolumeHudTicks = 180
    return
  if gFadeDirection != 0:
    advanceFade(gWorld)
    return
  if warp != 0:
    switchLocation(gWorld)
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

proc sdvFrame*(commands: ptr RhiCmd, maxCommands: cint): cint
    {.exportc: "sdv_frame", cdecl.} =
  if gWorld.isNil or commands.isNil or maxCommands <= 1:
    return 0
  if not gLoggedFirstFrame:
    gLoggedFirstFrame = true
    platformLog("first frame")
  inc gFrameCount
  if gFrameCount in [60, 120, 180, 240, 300, 360, 420, 480, 540, 600, 1200]:
    platformLog(("frame " & $gFrameCount).cstring)
  if gIntroActive:
    # The splash owns the whole screen until introDone: no world, HUD or modal
    # is drawn underneath it (TitleMenu is a full screen in vanilla, :1974).
    var introCount = 0
    let quads = buildIntroScene(gView.bank, IntroSlot, gIntro,
                                gScreenWidth, gScreenHeight,
                                shades = gIntroShades,
                                surprisedMs = gIntro.surprisedMs,
                                special = gIntro.special,
                                leavesSlot = CursorsSlot)
    for quad in quads:
      if introCount >= int(maxCommands):
        break
      emitIntroQuad(commands, introCount, quad)
      inc introCount
    return cint(introCount)
  if gTitleActive:
    # The title is opaque (painted valley), so the world frame is not built at
    # all: fewer commands and the still-under-debug world path stays out.
    let titleView = TitleView(
      screenWidth: gScreenWidth,
      screenHeight: gScreenHeight,
      selected: gTitle.cursor,
      titleButtons: TitleAtlas(slot: TitleSlot,
        width: gView.bank[TitleSlot].width,
        height: gView.bank[TitleSlot].height),
      clouds: TitleAtlas(slot: CloudsSlot,
        width: gView.bank[CloudsSlot].width,
        height: gView.bank[CloudsSlot].height),
      cursors: TitleAtlas(slot: CursorsSlot,
        width: gView.bank[CursorsSlot].width,
        height: gView.bank[CursorsSlot].height),
      viewportY: gTitle.entranceViewportY(),
      logoSwipe: gTitle.entranceLogoSwipe(),
      buttonsDX: gTitle.entranceButtonsDX(),
      ready: gTitle.titleReady(),
      whiteAlpha: gTitle.entranceWhiteAlpha(),
      cloudPhaseMs: gTitle.entranceCloudPhaseMs())
    var titleCount = int(drawTitle(commands, cint(0), maxCommands, titleView))
    titleCount = int(drawNotice(commands, cint(titleCount), maxCommands,
                                gStatus, gWorld.notice,
                                gScreenWidth, gScreenHeight))
    let titleShade = max(gFade, gTitleFade)
    if titleShade > 0:
      titleCount = int(uiBlend(commands,int(titleCount),int(maxCommands),
                               cint(0), cint(0), cint(gScreenWidth),
                               cint(gScreenHeight), uint32(titleShade) shl 24))
    return cint(titleCount)
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var count = 0
  table[0] = RhiCmd(kind: RhiKindFillRect, x: 0, y: 0,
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
          srcY: npcSrcY(gNpcHandle, i),
          sheet: npcAtlasSheet(gNpcHandle, i))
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
    emitSceneQuad(commands, count, quad)
    inc count
  # Audio percentages are only sampled while the volume overlay is visible,
  # matching the old drawHud, which read them inside its volume branch.
  var masterPercent = 0
  var musicPercent = 0
  var sfxPercent = 0
  if gVolumeHudTicks > 0:
    masterPercent = int(float64(audioGetMasterVolume()) * 100.0 + 0.5)
    musicPercent = int(float64(audioGetMusicVolume()) * 100.0 + 0.5)
    sfxPercent = int(float64(audioGetSfxVolume()) * 100.0 + 0.5)
  let hudState = HudViewState(
    screenWidth: gScreenWidth, screenHeight: gScreenHeight,
    cursorsSlot: CursorsSlot,
    cursorsTexW: gView.bank[CursorsSlot].width,
    cursorsTexH: gView.bank[CursorsSlot].height,
    timeOfDay: gClock.timeOfDay,
    day: gWorld.state.date.day,
    season: ord(gWorld.state.date.season),
    money: gWorld.state.farmer.money,
    stamina: gWorld.state.farmer.stamina,
    maxStamina: gWorld.state.farmer.maxStamina,
    raining: gWorld.state.isRaining,
    timePassing: shouldTimePass(),
    machinePrompt: gMachinePrompt,
    machineNoticeTicks: gMachineUx.noticeTicks,
    volumeHudTicks: gVolumeHudTicks,
    volumeMasterPercent: masterPercent,
    volumeMusicPercent: musicPercent,
    volumeSfxPercent: sfxPercent)
  count = int(drawHud(commands, cint(count), maxCommands, hudState, gHudCache))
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
  count = int(drawNotice(commands, cint(count), maxCommands,
                         gStatus, gWorld.notice, gScreenWidth, gScreenHeight))
  if gGameMenu.open:
    # The GameMenu is the topmost opaque screen; draw it after the notice so a
    # stale world message cannot bleed through the cream panel.
    count = int(drawGameMenu(commands, cint(count), maxCommands))
  if gFade > 0:
    # Same explicit-cint discipline as drawHud/drawShopMenu: the selective
    # std/tables import no longer guarantees implicit int->cint coercion here.
    count = int(uiBlend(commands,int(count),int(maxCommands), cint(0), cint(0),
                        cint(gScreenWidth), cint(gScreenHeight),
                        uint32(gFade) shl 24))
  cint(count)

proc sdvShutdown*() {.exportc: "sdv_shutdown", cdecl.} =
  platformLog("shutdown requested")
  # Kill switch for gates (same pattern as sdv-noaudio): a file at
  # /dev_hdd0/tmp/sdv-nosave keeps the runtime from overwriting the packaged
  # baseline save with the test session.
  if fileExists("/dev_hdd0/tmp/sdv-nosave"):
    platformLog("save skipped by sdv-nosave")
  else:
    saveNow()
  gView = default(FarmView)
  gWorld = nil
  gSaveDocument = nil
