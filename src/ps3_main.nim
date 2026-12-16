## PS3 host entry points. The C shim owns RSX, pad and sysutil; everything
## below is the same save/content/simulation/renderer core used by the host
## tools, driven at an exact 1/60 s step by the C frame loop.

import std/[math, options, sets, strformat, strutils, tables]
from std/private/oscommon import fileExists
import stardew_ps3/fileio
import stardew_ps3/host/[clock, dialogue, locations, services, session]
import stardew_ps3/save_xml
import stardew_ps3/content/[actions, data, map, warps]
import stardew_ps3/content/machines as machine_content
import stardew_ps3/render/[craft_view, dialogue_view, fishing_view, font,
                          hud_view, intro_view, menu_draw, menu_view, scene,
                          shipping_view, shop_view, slots, texture, title_view,
                          uv]
import bones_rhi
import stardew_ps3/sim/[calendar, collision, crafting, festival, items, machines, model, music_director, npc_facade, resources, rng, shop, weather, world]
from stardew_ps3/sim/movement import warpLookahead
import stardew_ps3/platform/ps3
import stardew_ps3/platform/services as platform_services
import stardew_ps3/platform/audio
import stardew_ps3/ui/[dialogue, game_menu, intro, machine_adapter, machine_ui,
                      shipping_summary, shop_helpers, shop_page, shop_session,
                      sleep_prompt, title, ui_scale, ux_hints, ux_machine]

type
  ShopMenuMode = enum
    shopBrowse   ## scrolling the stock list, choosing quantity
    shopSell     ## scrolling the player's inventory to sell

const
  MaxCommands = RhiMaxCommands   ## Owned by bones_rhi (RhiMaxCommands).




var gSession = newSession()

proc sdvError*(): cstring {.exportc: "sdv_error", cdecl.} =
  gSession.error.cstring

proc sdvErrorStage*(): cint {.exportc: "sdv_error_stage", cdecl.} =
  cint(gSession.errorStage)

proc sdvMusicRefresh*() {.exportc: "sdv_music_refresh", cdecl.} =
  if not gSession.world.isNil:
    gSession.refreshMusic()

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
  (if gSession.introActive: 1 else: 0)

const
  ## Vanilla walk animations advance every 200 ms scaled by intervalModifier
  ## (FarmerSprite.cs:1183-1211, Farmer.cs:8551). At run speed the modifier
  ## lands near 165 ms, i.e. ten 60 Hz ticks.
  ## The four-phase sprite cycle interleaves steps with the neutral frame.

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
    gSession.installRoot = resolveInstallRoot()
    gSession.assetRoot = gSession.installRoot & "/assets"
    locations.AssetRoot = gSession.assetRoot
    gSession.savePath = gSession.installRoot & "/save.xml"
    gSession.defaultSavePath = gSession.installRoot & "/save_default.xml"
    setPs3Paths(gSession.assetRoot, gSession.savePath)
    platformLog(("install root: " & gSession.installRoot).cstring)
    textureFailureHook = proc(path, reason: string) =
      platformLog(("tex fail: " & path & " " & reason).cstring)
    fontLogHook = proc(message: string) =
      platformLog(("[font] " & message).cstring)
    gSession.installLocationHooks()
    gSession.installHostCallbacks()
    if width > 0 and height > 0:
      gSession.screenWidth = int(width)
      gSession.screenHeight = int(height)
      # The UI is authored at 720p; 1080-line modes draw it at 150%. One call
      # sets the scale every ui_* coordinate goes through (ui/ui_scale.nim).
      setUiScaleForScreenHeight(gSession.screenHeight)
    platformLog("reading save")
    platformPump()
    platformLog("save read start")
    var saveXml = readTextFile(gSession.savePath)
    if saveXml.len == 0:
      # A packaged build has no writable save until the first launch. Adopt the
      # seed save shipped next to EBOOT.BIN so a fresh install boots instead of
      # exiting with "cannot read /app_home/save.xml"; later saves land in
      # gSession.savePath and the seed is never touched again.
      saveXml = readTextFile(gSession.defaultSavePath)
      if saveXml.len > 0:
        # Do not write here: the installed app home is not a save location on
        # hardware (writes can fail or block before the first frame). The seed
        # is adopted in memory; saving goes through the regular save action.
        platformLog("adopted save_default.xml in memory")
    if saveXml.len == 0:
      platformLog("save read end: 0 bytes")
      gSession.error = "cannot read " & gSession.savePath
      gSession.errorStage = 1
      return 0
    platformLog(("save read end: " & $saveXml.len & " bytes").cstring)
    platformPump()
    gSession.saveDocument = loadSaveXml(saveXml)
    saveXml = ""            # free the 3.7 MB XML string; the DOM owns the state
    platformLog("save parsed")
    platformPump()
    platformLog(("known recipes: " & $gSession.saveDocument.state.farmer.knownRecipes.len).cstring)
    platformLog(("stats daysPlayed: " & $gSession.saveDocument.state.daysPlayed &
            " gameId: " & $gSession.saveDocument.state.uniqueIdForThisGame).cstring)
    platformLog(("farm litter loaded: " &
            $gSession.saveDocument.state.farm.objects.len).cstring)
    platformPump()
    gSession.content = loadContent(gSession.assetRoot & "/data")
    platformPump()
    gSession.machineRules = machine_content.loadMachineRuleSet(
      gSession.assetRoot & "/data/machines.json")
    platformLog("content parsed")
    platformLog(("crafting recipes loaded: " & $gSession.content.craftingRecipes.len).cstring)
    platformLog(("big craftables loaded: " & $gSession.content.bigCraftables.len).cstring)
    # Wave 2 social core: try loading real dialogue from dialogues.json first;
    # fall back to hand-authored placeholders when the asset dump has not been
    # run yet (or produced an empty table). Either way gSession.dialogues ends up as
    # Table[string, Table[string, string]] keyed by NPC name, shaped like
    # vanilla's Characters/Dialogue/<Name> payload (NPC.cs:438-472).
    let loadedDialogues = loadDialogues(gSession.assetRoot & "/data/dialogues.json")
    if loadedDialogues.len > 0:
      gSession.dialogues = loadedDialogues
      platformLog(("dialogues loaded: " & $loadedDialogues.len & " NPCs").cstring)
    else:
      # Hand-authored placeholders so Town still speaks before the dump runs.
      gSession.dialogues["Lewis"] = {
        "$neutral": "Morning, @. The valley looks peaceful today.||Hi there, %farm!||Welcome to the valley!",
        "Town_Mon": "The museum could use a new donation.$h",
        "Town_Tue": "My back ${hurts^aches}$ something fierce.",
        "Town_16_10": "Mind watching where you step near my office?$u"
      }.toTable
      gSession.dialogues["Pierre"] = {
        "$neutral": "Need any seeds today, @?||Our stock is fresh every morning.",
        "SeedShop_Mon": "Spring planting starts soon - parsnips are reliable."
      }.toTable
      gSession.dialogues["Marnie"] = {
        "$neutral": "Hello dear. The animals send their regards.",
        "Town_Wed": "If you find a duck wandering loose, bring her home."
      }.toTable
      platformLog("dialogues: using built-in placeholders")
    # Wave 3 weather seam: load the flat rainy payload. Optional like every
    # other dump artifact; an empty table disables the override entirely,
    # matching a missing Characters/Dialogue/rainy XNB in vanilla.
    gSession.rainyLines = loadRainyDialogue(gSession.assetRoot & "/data/rainy.json")
    platformLog(("rainy dialogue loaded: " & $gSession.rainyLines.len & " NPCs").cstring)
    # Wave 3 stochastic weather: Data/LocationContexts WeatherConditions table.
    # Optional like every other dump artifact; an empty table keeps the
    # anchor-only roll in sim/model.nim's applyWeatherForNewDay so a pre-dump
    # install still produces correct early-game skies. Once loaded, the
    # world's weatherReroll hook overrides that result with vanilla's
    # condition ladder (LocationWeather.cs:171-178).
    gSession.locationContexts = loadLocationContexts(gSession.assetRoot & "/data/location_contexts.json")
    var condTotal = 0
    for _, lc in gSession.locationContexts:
      inc condTotal, lc.conditions.len
    platformLog(("location contexts loaded: " & $gSession.locationContexts.len & " contexts, " &
            $condTotal & " conditions").cstring)
    # Wave 3 festivals + birthdays: the two tables feeding the short-circuits
    # that run BEFORE WeatherConditions in vanilla's daily roll
    # (LocationWeather.cs:158-170). Optional like every other dump artifact;
    # empty tables disable both gates without changing any other behavior,
    # which is why pre-dump installs still get correct early-game skies.
    gSession.festivals = loadFestivals(gSession.assetRoot & "/data/festivals.json")
    gSession.passiveFestivals = loadPassiveFestivals(gSession.assetRoot & "/data/passive_festivals.json")
    platformLog(("festivals loaded: " & $gSession.festivals.len & " dates, " &
            $gSession.passiveFestivals.len & " passives").cstring)
    # One pass over the location table: a new location is a row in
    # content/locations_data, not a new load line here. Lazy rows (SeedShop,
    # see ensureLocationMap) stay unloaded until their first use.
    for def in LocationDefs:
      if def.lazyLoad:
        continue
      gMaps[def.id] = loadMap(gSession.assetRoot & "/maps/" & def.mapFile)
      gWarps[def.id] = warps.parseWarps(gMaps[def.id])
      platformLog(("map parsed: " & def.name).cstring)
    gClock = newGameClock()

    let debugStart = readTextFile(gSession.installRoot & "/debug_start.txt").strip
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
    # Generic debug entry: any row with debugStart accepts its debugKey
    # ("farmcave", "forest", ...) and spawns at its default spawn.
    let debugGeneric = locationForDebugName(debugStart)
    let debugCraftMenu = debugStart == "craftmenu"
    let forceFarm = debugStart == "farm" or debugShipping or debugDoor
    let savedLocation = locationFromName(
      gSession.saveDocument.summary.currentLocation)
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
    elif debugGeneric.isSome:
      startLocation = debugGeneric.get
    elif not forceFarm and savedLocation.isSome:
      startLocation = savedLocation.get
    ensureLocationMap(startLocation)
    let startMap = mapFor(startLocation)
    let startX = int(gSession.saveDocument.state.farmer.positionX)
    let startY = int(gSession.saveDocument.state.farmer.positionY)
    let houseSpawnX =
      if gSession.saveDocument.state.farmer.lastSleepPointX > 0:
        gSession.saveDocument.state.farmer.lastSleepPointX * 64
      else: 9 * 64
    let houseSpawnY =
      if gSession.saveDocument.state.farmer.lastSleepPointY > 0:
        gSession.saveDocument.state.farmer.lastSleepPointY * 64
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
      elif debugGeneric.isSome:
        let def = locationDef(debugGeneric.get)
        safeSpawn(startMap, def.spawnX, def.spawnY, def.spawnX, def.spawnY)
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
    let uid = gSession.saveDocument.summary.uniqueIDForThisGame
    # Fold the two root IDs into one int32 deterministically. latestID is a
    # large signed value, so mask both sides to 32 bits before mixing. The
    # final reinterpretation uses a bit-level cast (not int32(...), which
    # raises RangeDefect above 0x7FFFFFFF) because newFarmWorld only needs a
    # stable non-zero seed, not a mathematically meaningful integer.
    let mixed = cast[uint32](uid) xor cast[uint32](gSession.saveDocument.summary.latestID)
    let rngSeed = if uid != 0:
        cast[int32](mixed)
      else:
        # Defensive fallback for legacy/unversioned test saves that lack the
        # root IDs: derive a stable non-zero seed from farmer name + date
        # instead of the old constant 12345.
        var h = 0'i32
        for ch in gSession.saveDocument.state.farmer.name:
          h = int32(h * 31 + ord(ch))
        int32(h) * 11'i32 + int32(gSession.saveDocument.state.date.day) *
            int32(gSession.saveDocument.state.date.year + 1)
    gSession.world = newFarmWorld(startMap, gSession.saveDocument.state, gSession.content, rngSeed)
    # Day updates always run against the Farm location, even when the player
    # sleeps in the FarmHouse (interaction.sleep -> advanceToNextDay).
    gSession.world.farmMap = locations.mapFor(locationFarm)
    # Host clock layer: hand it the live world and the loaded data tables, and
    # wire the glue that stays in this file (save, music, status, the menus the
    # clock does not own). installWeatherReroll below uses clockEnv.
    clockEnv.world = gSession.world
    clockEnv.uniqueId = gSession.saveDocument.summary.uniqueIDForThisGame
    clockEnv.festivals = gSession.festivals
    clockEnv.passiveFestivals = gSession.passiveFestivals
    clockEnv.locationContexts = gSession.locationContexts
    clockEnv.npcTilePassable = proc(tx, ty: int): bool = gSession.npcTilePassable(tx, ty)
    clockEnv.npcTerrainBonus = proc(tx, ty: int): int = gSession.npcTerrainBonus(tx, ty)
    clockHooks.saveNow = proc() = gSession.saveNow()
    clockHooks.refreshMusic = proc() = gSession.refreshMusic()
    clockHooks.setStatus = proc(message: string) = gSession.setStatus(message)
    clockHooks.otherModalsOpen = proc(): bool =
      gSession.titleActive or gSession.shop.open or gSession.craftOpen or gSession.gameMenu.open or
        machineUxBlocksTime(gSession.machineUx)
    installWeatherReroll()
    # Pass-out fee cap: LocationContexts.Default.MaxPassOutCost, now emitted by
    # the assetdump. A dump without it leaves none and passOut charges nothing.
    gSession.world.maxPassOutCost = gSession.locationContexts.getOrDefault("Default").maxPassOutCost
    platformLog("world built")
    # Vanilla ApplyWakeUpPosition (BedFurniture.cs): a FarmHouse resume places
    # the farmer on ShiftPositionForBed, not raw lastSleepPoint * 64. Reuse the
    # persisted bed and the same bedside predicate as sleep; a missing bed or
    # sleep point keeps the legacy spawn/fallback below.
    var finalX = spawn.x
    var finalY = spawn.y
    var finalFacing = -1
    if startLocation == locationFarmHouse:
      let wake = gSession.world.wakePositionForLastSleep
      if wake.isSome:
        finalX = wake.get.x
        finalY = wake.get.y
        finalFacing = wake.get.facing
    # Wave 2: allocate the NPC registry and spawn every Town-home character
    # resolved for today's season. The characters JSON ships with the staged
    # assets (tools/assetdump writes data/characters.json); a missing file is
    # not fatal - npcSpawnCharacters returns 0 and the world runs without NPCs,
    # matching the pre-Wave-2 behavior exactly.
    gSession.npcHandle = npcCreate()
    let npcLive = npcSpawnCharacters(gSession.npcHandle,
      gSession.assetRoot & "/data/characters.json",
      ord(gSession.world.state.date.season))
    platformLog(("npcs spawned: " & $npcLive).cstring)
    # Host dialogue layer and the clock's NPC handle (created above).
    clockEnv.npcHandle = gSession.npcHandle
    dialogueEnv.world = gSession.world
    dialogueEnv.npcHandle = gSession.npcHandle
    dialogueEnv.dialogues = gSession.dialogues
    dialogueEnv.rainyLines = gSession.rainyLines
    dialogueEnv.festivals = gSession.festivals
    dialogueEnv.strings = gSession.content.strings
    dialogueEnv.uniqueId = gSession.saveDocument.summary.uniqueIDForThisGame
    dialogueHooks.notice = proc(message: string) = gSession.showActionNotice(message)
    # Wave 2 NPC collision hook. movement.isTilePassable consults this
    # predicate before letting the player step onto a tile; it reads the
    # module-global gSession.npcHandle at call time rather than capturing a snapshot,
    # because NpcHandle is a distinct int copied by value - a captured copy
    # taken before npcCreate() would stay frozen at -1 forever and no NPC
    # would ever block. Closing over the global keeps the hook valid across
    # respawnForSeason too. The sim layer still never imports npc_facade (and
    # therefore never pulls std/json + std/tables transitively through
    # content/npc); an empty registry returns false for every tile, matching
    # pre-Wave-2 behavior exactly.
    gSession.world.npcBlocker = proc(tx, ty: int): bool =
      npcBlocksTile(gSession.npcHandle, gSession.world.map.name, tx, ty)
    gSession.world.state.farmer.positionX = float32(finalX)
    gSession.world.state.farmer.positionY = float32(finalY)
    if finalFacing >= 0:
      gSession.world.state.farmer.facing = finalFacing
    elif debugShipping or debugDoor or debugTownPierre:
      gSession.world.state.farmer.facing = 0
    if debugTownPierre:
      gClock.timeOfDay = 900
    useLocation(gSession.world, startLocation, finalX, finalY, initial = true)
    platformLog("view built")
    if gSession.introActive:
      # The intro owns the first frames; load its atlas into the spare slot and
      # upload just that one. A missing dump leaves the white splash only.
      gSession.introShades = (gSession.saveDocument.summary.uniqueIDForThisGame and 1) == 1
      if bindIntroTexture(gView.bank, IntroSlot, gSession.assetRoot & "/textures/"):
        gSession.introBound = true
        gSession.uploadTextureSlot(gView.bank, IntroSlot)
        platformLog("intro atlas bound")
    if gView.error.len > 0:
      gSession.error = gView.error
      gSession.errorStage = 2
      return 0
    platformLog("textures uploaded")
    # SpriteFont metrics and atlas pixels. The atlas itself is uploaded to the
    # shared font slot on the first text pass (beginText).
    let fontCount = loadFonts(gSession.assetRoot & "/textures", gSession.assetRoot & "/fonts")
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
    gSession.setStatus("Loaded " & locationName(startLocation))
    if debugCraftMenu:
      # RPCS3 smoke affordance: open the crafting page at boot so the recipe
      # list, ingredient detail and overlay draw path run without pad input.
      gSession.openCraftMenu()
      var readyCount = 0
      for ready in gSession.craftReady:
        if ready:
          inc readyCount
      platformLog(("craft menu built: " & $gSession.craftRecipes.len & " recipes, " &
              $readyCount & " craftable").cstring)
    return 1
  except CatchableError as error:
    gSession.error = "init: " & error.msg
    gSession.errorStage = 3
    return 0
  except Defect as error:
    ## OutOfMemoryDefect/IndexDefect abort the process when uncaught, which is
    ## exactly a black screen with no colour on hardware. Catch it so main.c
    ## can paint the stage instead.
    gSession.error = "defect: " & error.msg
    gSession.errorStage = 4
    return 0

proc sdvTick*(up, down, left, right, use, useHeld, prevSlot, nextSlot,
              saveIt, advanceDay, warp, openCraft, menu, craftTab, secondary,
              audioModifier: cint)
    {.exportc: "sdv_tick", cdecl.} =
  if gSession.world.isNil:
    return
  if gSession.introActive:
    # The splash runs on the fixed step; Cross or Start ends it early
    # (TitleMenu.cs skip is a mouse click in vanilla, pad skip is a port
    # addition). L2+Cross pokes the logo instead (the vanilla easter egg).
    # The press is consumed here and never reaches the world.
    if use != 0:
      if audioModifier != 0:
        # Easter egg (TitleMenu.cs:912-945): L2+Cross pokes the logo instead of
        # skipping. The roll picks Duck, fishSlap or the 2% special.
        if not gSession.introRngReady:
          gSession.introRngReady = true
          gSession.introRng = initCompatRandom(int32(gSession.intro.elapsedMs * 7919 + 0x5D5A1))
        case gSession.intro.introPoke(gSession.introRng.nextDouble())
        of ipDuck:
          gSession.playSfx(sfxDuck)
        of ipFishSlap:
          gSession.playSfx(sfxFishSlap)
        of ipSpecial:
          gSession.playSfx(sfxMossCut)
        of ipNone:
          discard
      else:
        introSkip(gSession.intro)
    elif menu != 0:
      introSkip(gSession.intro)
    introStep(gSession.intro, int(FixedStepSeconds * 1000.0))
    # The logo ticks at 1.0/2.5/3.0 s; a skipped splash plays none of them.
    if gSession.intro.skipped:
      gSession.introClickIdx = 3
    while gSession.introClickIdx < 3 and
        gSession.intro.elapsedMs >= [1000, 2500, 3000][gSession.introClickIdx]:
      gSession.playSfx(sfxMouseClick)
      inc gSession.introClickIdx
    if introDone(gSession.intro):
      gSession.introActive = false
      platformLog("intro finished")
      if gSession.introBound:
        # Release the CPU-side atlas; the RSX slot stays allocated but is not
        # referenced by anything after this point.
        gView.bank[IntroSlot] = default(Texture)
        gSession.introBound = false
      # The title is the next screen; load its sheets now that the splash is
      # done and hand it the pad.
      if gSession.bindTitleAtlases():
        gSession.titleBound = true
        platformLog("title atlases bound")
      gSession.title.openTitle()
      gSession.titleActive = true
      gSession.titleMusicSwapped = false
      gSession.titleShownButtons = 0
      gSession.titleAmbient()
      platformLog("title screen")
    return
  inc gSession.tickCount
  if gSession.tickCount in [60, 120, 180, 240, 300, 360, 420, 480, 540, 600, 1200]:
    platformLog(("tick " & $gSession.tickCount).cstring)
  if not gSession.loggedFirstWorldTick:
    gSession.loggedFirstWorldTick = true
    platformLog("first world tick")
  if audioModifier != 0:
    gSession.volumeHudTicks = 180
    return
  if gFadeDirection != 0:
    advanceFade(gSession.world)
    return
  if warp != 0:
    switchLocation(gSession.world)
    advanceClockAndTickNpcs()
    return
  gSession.world.fishingLocation = gSession.fishingLocationName()
  gSession.world.timeOfDay = gClock.timeOfDay
  gSession.tick(up != 0, down != 0, left != 0, right != 0, use != 0, useHeld != 0,
       prevSlot != 0, nextSlot != 0, saveIt != 0, advanceDay != 0,
       openCraft != 0, menu != 0, craftTab != 0, secondary != 0)
  advanceClockAndTickNpcs()
  gSession.driveMusic()

proc sdvExitRequested*(): cint {.exportc: "sdv_exit_requested", cdecl.} =
  ## Polled by platform/ps3/main.c. The GameMenu's Exit tab sets this after a
  ## confirmation; Start no longer quits directly.
  (if gSession.exitRequested: 1 else: 0)

proc sdvFrame*(commands: ptr RhiCmd, maxCommands: cint): cint
    {.exportc: "sdv_frame", cdecl.} =
  if gSession.world.isNil or commands.isNil or maxCommands <= 1:
    return 0
  if not gSession.loggedFirstFrame:
    gSession.loggedFirstFrame = true
    platformLog("first frame")
  inc gSession.frameCount
  if gSession.frameCount in [60, 120, 180, 240, 300, 360, 420, 480, 540, 600, 1200]:
    platformLog(("frame " & $gSession.frameCount).cstring)
  if gSession.introActive:
    # The splash owns the whole screen until introDone: no world, HUD or modal
    # is drawn underneath it (TitleMenu is a full screen in vanilla, :1974).
    var introCount = 0
    let quads = buildIntroScene(gView.bank, IntroSlot, gSession.intro,
                                gSession.screenWidth, gSession.screenHeight,
                                shades = gSession.introShades,
                                surprisedMs = gSession.intro.surprisedMs,
                                special = gSession.intro.special,
                                leavesSlot = CursorsSlot)
    for quad in quads:
      if introCount >= int(maxCommands):
        break
      emitIntroQuad(commands, introCount, quad)
      inc introCount
    return cint(introCount)
  if gSession.titleActive:
    # The title is opaque (painted valley), so the world frame is not built at
    # all: fewer commands and the still-under-debug world path stays out.
    let titleView = TitleView(
      screenWidth: gSession.screenWidth,
      screenHeight: gSession.screenHeight,
      selected: gSession.title.cursor,
      titleButtons: TitleAtlas(slot: TitleSlot,
        width: gView.bank[TitleSlot].width,
        height: gView.bank[TitleSlot].height),
      clouds: TitleAtlas(slot: CloudsSlot,
        width: gView.bank[CloudsSlot].width,
        height: gView.bank[CloudsSlot].height),
      cursors: TitleAtlas(slot: CursorsSlot,
        width: gView.bank[CursorsSlot].width,
        height: gView.bank[CursorsSlot].height),
      viewportY: gSession.title.entranceViewportY(),
      logoSwipe: gSession.title.entranceLogoSwipe(),
      buttonsDX: gSession.title.entranceButtonsDX(),
      ready: gSession.title.titleReady(),
      whiteAlpha: gSession.title.entranceWhiteAlpha(),
      cloudPhaseMs: gSession.title.entranceCloudPhaseMs())
    var titleCount = int(drawTitle(commands, cint(0), maxCommands, titleView))
    titleCount = int(drawNotice(commands, cint(titleCount), maxCommands,
                                gSession.status, gSession.world.notice,
                                gSession.screenWidth, gSession.screenHeight))
    let titleShade = max(gFade, gSession.titleFade)
    if titleShade > 0:
      titleCount = int(uiBlend(commands,int(titleCount),int(maxCommands),
                               cint(0), cint(0), cint(gSession.screenWidth),
                               cint(gSession.screenHeight), uint32(titleShade) shl 24))
    return cint(titleCount)
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var count = 0
  table[0] = RhiCmd(kind: RhiKindFillRect, x: 0, y: 0,
                      w: int32(gSession.screenWidth), h: int32(gSession.screenHeight),
                      color: 0xFF101418'u32)
  count = 1

  # Wave 2 NPC draw. Build the flat list once per frame from the facade's
  # primitive accessors; scene.nim never sees NpcEntity/Table/Option so the
  # explicit cint discipline stays intact. Filtered to the current location so
  # an NPC teleported off-map does not draw on the wrong screen.
  var npcList: seq[NpcDrawInfo] = @[]
  if int(gSession.npcHandle) != -1:
    let liveCount = npcCount(gSession.npcHandle)
    for i in 0 ..< liveCount:
      if npcLocationName(gSession.npcHandle, i) == locationName(gLocation):
        npcList.add NpcDrawInfo(
          positionX: npcPositionX(gSession.npcHandle, i),
          positionY: npcPositionY(gSession.npcHandle, i),
          facing: npcFacing(gSession.npcHandle, i),
          srcX: npcSrcX(gSession.npcHandle, i),
          srcY: npcSrcY(gSession.npcHandle, i),
          sheet: npcAtlasSheet(gSession.npcHandle, i))
  var machineList: seq[MachineDrawInfo] = @[]
  if gLocation == locationFarm:
    # Big craftables are placed only on the Farm in this slice. machineFrame
    # applies the vanilla base/next-index precedence; the saved showNextIndex is
    # authoritative (Object.cs:5505-5522), and scene.nim turns the final index
    # into the 16x32 sheet rect.
    for machine in gSession.world.state.machines:
      let snapshot = machineSnapshotOf(machine)
      let flags = gSession.machineRules.machineFlags(machine.kind)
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
  gView.buildFarmScene(gSession.world, gSession.screenWidth, gSession.screenHeight,
                       showFarmFeatures = gLocation == locationFarm,
                       showBuildings = gLocation == locationFarm,
                       showFurniture = gLocation == locationFarmHouse,
                       npcs = npcList, machines = machineList,
                       farmerWalkFrame = WalkPhaseFrames[gSession.walkPhase])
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
  if gSession.volumeHudTicks > 0:
    masterPercent = int(float64(audioGetMasterVolume()) * 100.0 + 0.5)
    musicPercent = int(float64(audioGetMusicVolume()) * 100.0 + 0.5)
    sfxPercent = int(float64(audioGetSfxVolume()) * 100.0 + 0.5)
  let hudState = HudViewState(
    screenWidth: gSession.screenWidth, screenHeight: gSession.screenHeight,
    cursorsSlot: CursorsSlot,
    cursorsTexW: gView.bank[CursorsSlot].width,
    cursorsTexH: gView.bank[CursorsSlot].height,
    timeOfDay: gClock.timeOfDay,
    day: gSession.world.state.date.day,
    season: ord(gSession.world.state.date.season),
    money: gSession.world.state.farmer.money,
    stamina: gSession.world.state.farmer.stamina,
    maxStamina: gSession.world.state.farmer.maxStamina,
    raining: gSession.world.state.isRaining,
    timePassing: shouldTimePass(),
    machinePrompt: gSession.machinePrompt,
    machineNoticeTicks: gSession.machineUx.noticeTicks,
    volumeHudTicks: gSession.volumeHudTicks,
    volumeMasterPercent: masterPercent,
    volumeMusicPercent: musicPercent,
    volumeSfxPercent: sfxPercent)
  count = int(drawHud(commands, cint(count), maxCommands, hudState, gSession.hudCache))
  if gSession.world.fishing.phase == fpMinigame:
    let liveView = FishingViewState(
      screenWidth: gSession.screenWidth, screenHeight: gSession.screenHeight,
      cursorsSlot: CursorsSlot,
      cursorsTexW: gView.bank[CursorsSlot].width,
      cursorsTexH: gView.bank[CursorsSlot].height,
      # The world camera keeps the farmer centred (same anchor the HUD uses).
      playerX: gSession.screenWidth div 2, playerY: gSession.screenHeight div 2,
      facing: gSession.world.state.farmer.facing,
      bobberInWater: gSession.world.fishing.bobberX >= 0,
      bobberX: gSession.world.fishing.bobberX * 64,
      bobberY: gSession.world.fishing.bobberY * 64,
      bar: gSession.world.fishing.bar)
    count = int(drawFishingBar(commands, cint(count), maxCommands, liveView))
  gSession.syncMenuChrome(gSession.shop.open or gSession.gameMenu.open)
  if gSession.shop.open:
    count = int(gSession.drawShop(commands, cint(count), maxCommands))
  if gSession.craftOpen:
    count = int(gSession.drawCraftMenu(commands, cint(count), maxCommands))
  if gDialogueNpcIndex >= 0:
    # The dialogue modal sits above the HUD/shop chrome but below the fade so a
    # day-end or warp transition still washes it out cleanly.
    count = int(gSession.drawDialogueBox(commands, cint(count), maxCommands))
  if gSleepConfirmOpen:
    count = int(gSession.drawSleepConfirm(commands, cint(count), maxCommands))
  if gShippingOpen.open:
    count = int(gSession.drawShippingSummary(commands, cint(count), maxCommands))
  count = int(drawNotice(commands, cint(count), maxCommands,
                         gSession.status, gSession.world.notice, gSession.screenWidth, gSession.screenHeight))
  if gSession.gameMenu.open:
    # The GameMenu is the topmost opaque screen; draw it after the notice so a
    # stale world message cannot bleed through the cream panel.
    count = int(gSession.drawGameMenu(commands, cint(count), maxCommands))
  if gFade > 0:
    # Same explicit-cint discipline as drawHud/drawShop: the selective
    # std/tables import no longer guarantees implicit int->cint coercion here.
    count = int(uiBlend(commands,int(count),int(maxCommands), cint(0), cint(0),
                        cint(gSession.screenWidth), cint(gSession.screenHeight),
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
    gSession.saveNow()
  gView = default(FarmView)
  gSession.world = nil
  gSession.saveDocument = nil
