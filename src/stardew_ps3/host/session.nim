## The shared game session.
##
## Everything the game keeps between frames lives here as one explicit object
## instead of dozens of module-level globals in whichever host owns the entry
## point. The hosts (PS3, desktop) only resolve their platform roots, read
## input and call into the session; the session owns the world, the renderer
## bank, the save document, the clock and the screen state machines.
##
## This type is the seam of the host/session extraction: state moved here
## first (a pure rename), then the procs move in groups, so every commit is
## either a move or a rename, never both.
##
## Field names are the old globals without the `g` prefix. `newSession` keeps
## their original initial values so module-init time behaviour is unchanged.

import std/[algorithm, json, options, sets, strutils, tables]
from std/private/oscommon import fileExists

import bones_rhi
import ../fileio
import ../platform/[audio, services]
import ./services as host_services
import ./options_store
import ../save_store
import ../save_xml
import ../content/[actions, achievements_data, animal_atlas, animal_data,
                   building_data,
                   cc_data, cinema_data, cooking_data, data, dialogue_data,
                   events_data, festival_data,
                   fish_data, forge_data, island_data, map, monster_data,
                   museum_data, npc, quests_data, special_orders_data, tv_data,
                   warps, world_data, world_map_data]
import ../content/machines as machine_content
import ../host/[clock, dialogue, locations]
import ../render/[billboard_view, buff_view, carpenter_view, cinema_view, climate_view,
                  craft_view, cooking_view, credits_view, customize_view,
                  cutscene_view,
                  dialogue_view, event_overlay, fishing_view, font, forge_view,
                  hud_view, intro_view, item_grab_view, levelup_view,
                  loadgame_view, letter_view as letter_render, mastery_view,
                  mine_view,
                  menu_draw, menu_view, minigame_view, museum_view, pages_menu,
                  pond_query_view, quest_view, scene, seat_view, shipping_view,
                  shop_view, slots, texture, title_view, uv, volcano_view]
import ../sim/[animals, animal_shop, bathhouse, buffs, calendar, carpenter,
               casino, cinema,
               climate_visual,
               collision,
               husbandry, milk_shears, movement, panning, return_scepter, children,
               community_center, containers, cooking, crab_pot, crafting,
               crops,
               credits, cutscenes,
               enchantments, event_commands, fatigue,
               event_script, farmer_stats, festival, festival_days, fish_pond,
               fishing_flow, food,
               forage, forge, geode, grandpa, island, items, lighting, mines,
               mine_loot, machines, map_seat,
               mastery, minigames, marriage, model, movement, museum, music_director,
               minecart, quarry,
               night_market,
               npc_facade, perfection, pets, placement, professions,
               progression, quests, raccoon, rng, shop, skills, skull_cavern,
               slime_hutch, sound, tailoring, tools, trigger_actions, volcano,
               weather, world]
import ../sim/[achievements, special_orders, tv]
import ../sim/farm_day
import ../sim/minigames/cranegame
import ../ui/[billboard_ui, carpenter_ui, cinema_ui, cooking_ui, forge_ui, game_menu, intro,
              item_grab, levelup_ui, letter_view as letter_ui, load_game_ui,
              machine_adapter, machine_ui, mastery_ui, menu_data, museum_ui,
              new_game_ui, pages_map, pages_options, pages_social, perfection_ui,
              pond_query, question_ui, quest_log,
              shipping_bin, shipping_summary, shop_helpers, shop_page,
              shop_session,
              sleep_prompt, title, ui_scale, ux_hints, ux_machine]

const
  ## Shared overlay slot (RHI_CONTRACT §8.3 R2). The Map tab owns it while
  ## the GameMenu is open: title, shop portrait, festival NPCs and bobbers
  ## never draw at the same time as the menu.
  MapAtlasSlot = 13
  ## Farmer walk cycle: three atlas frames interleaved [A,N,B,N], ten ticks
  ## each. Presentation only; the sim owns the position.
  WalkFrameTicks* = 10
  WalkPhaseFrames* = [0, 1, 2, 1]

  ## HEN does not mount /app_home for a fake-package title (probe: ENOENT),
  ## while the installed content is readable by absolute path. Resolved once
  ## at boot so saves, assets and debug_start work on hardware.
  AppHomeRoot* = "/app_home"
  InstalledRoot* = "/dev_hdd0/game/SDVPS3000/USRDIR"
  DefaultScreenWidth* = 1280
  DefaultScreenHeight* = 720

type
  ## Title actions that wait for the black fade (P0.2 Load, P1.3 Exit).
  TitlePending* = enum
    tpendNone, tpendLoad, tpendExit

  FestivalNamedActor* = object
    ## A Set-Up tile resolved through Data/Characters. `name` is empty when
    ## the index has no character (the actor is then parsed but not drawn).
    actor*: FestivalActor
    name*: string

  Session* = ref object
    saveDocument*: SaveDocument
    world*: FarmWorld
    ## Music director state. The pure sim picks the cue and the fade level;
    ## the host only applies changes to bones_audio.
    musicDirector*: MusicDirector
    musicStarted*: bool
    musicPlaying*: string
    musicAppliedLevel*: int
    musicBaseVolume*: float
    ## Wave 2 NPC registry handle (opaque distinct int from sim/npc_facade).
    ## -1 means "no runtime allocated yet"; every accessor treats an invalid
    ## handle as empty, so early-return paths stay safe.
    npcHandle*: NpcHandle
    content*: ContentData
    ## Per-NPC dialogue tables keyed by character name (NPC.cs:438-472).
    dialogues*: Table[string, Table[string, string]]
    ## Flat Characters/Dialogue/rainy payload keyed by NPC name.
    rainyLines*: Table[string, string]
    ## Data/EngagementDialogue keyed "<Name><variant>" (NPC.cs:3845-3854).
    engagementDialogue*: Table[string, string]
    ## Portraits sheet currently uploaded for the open dialogue box and the
    ## slot holding it (-1 when none). Cleared when the box closes so the
    ## festival/title/shop owner of that slot is never left with stale art.
    dialoguePortraitAsset*: string
    dialoguePortraitSlot*: int
    ## Data/LocationContexts weather conditions (LocationWeather.cs:171-178).
    locationContexts*: Table[string, LocationContext]
    festivals*: seq[FestivalInfo]
    passiveFestivals*: Table[string, PassiveFestivalInfo]
    ## Structural Data/Festivals rows (set-up/mainEvent/secretSanta plus their
    ## _yN variants). festivalPlan is today's resolved day.
    festivalDataset*: FestivalDataset
    festivalPlan*: FestivalDayPlan
    ## True once the mainEvent script replaced the Set-Up script for today.
    festivalMainEventStarted*: bool
    ## Items thrown into the Luau pot and placed on the Fair grange display.
    ## Both menus live on the festival temporary maps; the rules that consume
    ## them are sim/festival_days.
    festivalSoup*: seq[SoupIngredient]
    festivalGrange*: array[9, GrangeEntry]
    festivalGrangeCount*: int
    error*: string
    ## Init failure stage for hardware diagnosis: 1 = save unreadable,
    ## 2 = asset/view error, 3 = exception, 4 = Defect.
    errorStage*: int
    installRoot*: string
    assetRoot*: string
    ## Map seats for the current map (sim/map_seat, MapSeat.cs). Rebuilt when
    ## the Buildings layer or tilesheet metadata changes; sittingSeat is -1
    ## when the farmer is not sitting. Occupancy is runtime-only, exactly like
    ## MapSeat.sittingFarmers ([XmlIgnore]).
    mapSeats*: seq[MapSeat]
    seatMapHash*: uint32
    seatHashValid*: bool
    sittingSeat*: int
    chairTiles*: Table[string, string]
    chairTilesLoaded*: bool
    ## Data/Locations, Data/WildTrees and Data/FloorsAndPaths typed tables
    ## loaded once from <assetRoot>/data (content/world_data).
    worldData*: WorldData
    ## Packed monster atlas index and whether slot 7 currently holds it.
    ## Bound only while a generated mine floor is live (render/slots.nim):
    ## the mine has no NPCs, so it shares slot 7 with NpcSlot safely.
    monsterAtlas*: MonsterAtlas
    monsterAtlasBound*: bool
    savePath*: string
    defaultSavePath*: string
    status*: string
    statusTicks*: int
    noticeTicks*: int
    ## Letter bodies read from the mailbox, oldest first. The text letter
    ## viewer is simulated: the HUD notice shows the first line and this log
    ## keeps the full body for tests and later UI.
    mailLog*: seq[string]
    ## Open mailbox letter viewer (ui/letter_view). Runtime only.
    letterView*: letter_ui.LetterViewState
    ## Town bulletin board: the calendar page or the "Help Wanted" page
    ## (ui/billboard_ui). Runtime only.
    billboard*: BillboardState
    presentationHz*: int
    screenWidth*: int
    screenHeight*: int
    ## D-pad edges for menu navigation: vanilla menus act on presses, never
    ## on a held direction (Game1.cs:4885).
    prevHeldUp*: bool
    prevHeldDown*: bool
    prevHeldLeft*: bool
    prevHeldRight*: bool
    ## Farmer walk cycle, presentation only (three atlas frames [A,N,B,N]).
    walkTicks*: int
    walkPhase*: int
    ## Auto-run is the vanilla option default (Options.cs:679).
    autoRun*: bool
    volumeHudTicks*: int
    shop*: ShopSession
    shopModifier*: ShopModifier
    craftOpen*: bool
    craftRecipes*: seq[string]
    craftReady*: seq[bool]
    craftCursor*: int
    craftScroll*: int
    ## Quest journal / Community Center / Joja panel (ui/quest_log).
    questLog*: QuestLogState
    ## Community Center area restore cutscene (CommunityCenter.cs:858-1032).
    ## Runtime only; the tiles it restores derive from areasComplete in the save.
    ccRestore*: RestoreAreaState
    ## Museum donation/reward/collection panel (ui/museum_ui), opened from the
    ## Town museum door. Runtime only; the donations live in the save.
    museumMenu*: MuseumMenuState
    ## MasteryTrackerMenu panel (ui/mastery_ui), opened by the Mastery Cave
    ## pedestals. Runtime only; claimed tracks live in the farmer stats.
    masteryMenu*: MasteryMenuState
    ## Movie theater panel (ui/cinema_ui) plus the pure visit state
    ## (sim/cinema). The visit is runtime only; lastSeenMovieWeek and
    ## theaterBuildDate are typed on the farmer and saved.
    cinemaData*: CinemaData
    cinemaMenu*: CinemaMenuState
    cinemaVisit*: CinemaVisit
    cinemaConcessionIds*: seq[string]
    cinemaNoticeTicks*: int
    ## Temporary Town-Theater map for the `cinema` debug start; false when the
    ## regular Town map is in use.
    cinemaVenueActive*: bool
    ## Auditorium playback (sim/cinema.ScreeningState). Playing while the
    ## MovieTheaterScreen map is active; the frame is drawn from
    ## LooseSprites/Movies.
    cinemaScreening*: ScreeningState
    ## Crane machine round in the lobby (sim/minigames/cranegame).
    craneGame*: CraneGame
    craneActive*: bool
    ## Data/Bundles definitions, keyed by bundle index. Empty when the dump
    ## has no bundles.json.
    bundles*: Table[int, BundleDef]
    ## Pure quest engine fed by Data/Quests and the journal in the save.
    questEngine*: QuestEngine
    ## Wave 6 progression: Data/SpecialOrders definitions and the board's
    ## current offer (asset keys). Accepted orders live in the save state.
    specialOrderDefs*: Table[string, SpecialOrderDef]
    specialOrderBoard*: seq[string]
    ## Data/TV programs for the current day and Data/Achievements rows.
    tvData*: TvData
    tvPrograms*: seq[TvProgram]
    achievementDefs*: seq[AchievementDef]
    ## Unlock notices waiting to be shown by the HUD.
    pendingAchievementNotices*: seq[string]
    ## Cooking / fridge page (stove and fridge interaction).
    cooking*: CookingData
    cookPage*: CookingPageState
    cookRows*: seq[CookRow]
    gameMenu*: GameMenuState
    ## End-of-night LevelUpMenu (LevelUpMenu.cs). At most one queued level is
    ## shown; a profession choice cannot be dismissed.
    levelUp*: LevelUpState
    ## Open Chest ItemGrabMenu. While open it owns the pad, like the shop.
    grab*: ItemGrabState
    ## What the grab menu edits besides a saved chest:
    ##   -1 = the Chest at grab.chestIndex (vanilla path)
    ##   >= 0 = world.state.crabPots[grabCrabPot].items
    ##   -2 = grabLoose (fishing treasure / loose rewards)
    grabCrabPot*: int
    grabLoose*: Inventory
    grabTitle*: string
    ## TileSheets/bobbers bound to BobbersSlot while a bobber is in the water.
    bobberBound*: bool
    ## Real save snapshot feeding the GameMenu pages, rebuilt while the menu
    ## is open (ui/menu_data).
    menuData*: MenuData
    ## Wave 4 carpenter/animal overlays. carpentry is the build/move/demolish
    ## menu, animalShop is Marnie's purchase flow and animalQuery the per-animal
    ## rename/move/sell page. At most one is open; the tick checks in that order.
    carpentry*: CarpenterUiState
    animalShop*: AnimalShopState
    ## Marnie's Supplies/Purchase/[Adopt]/Leave response list
    ## (GameLocation.cs:11059-11065). Sits in front of animalShop.
    animalShopMenu*: AnimalShopMenuState
    animalQuery*: AnimalQueryState
    ## Data/FarmAnimals loaded from the asset dump (lazy: an install without the
    ## file keeps both animal menus closed).
    farmAnimals*: Table[string, FarmAnimalData]
    farmAnimalsLoaded*: bool
    ## Index into state.buildings of the interior the farmer is standing in
    ## (-1 outside). Set by the human-door action; the Coop/Barn maps are
    ## shared, so the door is the only thing that identifies the house.
    animalBuilding*: int
    ## Whether the Animals atlas was bound into the interior's free slot.
    animalAtlasBound*: bool
    ## Animals-page atlas (portraits): parsed animal_atlas.json plus the
    ## overlay-slot binding, kept apart from the interior atlas above.
    animalPageAtlasData*: AnimalAtlasData
    animalPageAtlasDataLoaded*: bool
    animalPageAtlasBound*: bool
    ## Ore pan point for the current location and the TimesPanned stat used by
    ## Pan.getPanItems' RNG seed (Pan.cs:110). Runtime only: vanilla does not
    ## serialize orePanPoint, and TimesPanned lives in the player stats DOM
    ## the port does not type yet, so it restarts at 0.
    orePanPoint*: Option[tuple[x, y: int]]
    timesPanned*: int
    ## Night Market attractions (Submarine curtain/timer, Mermaid show and
    ## clam puzzle, free gift). Runtime only: vanilla keeps these on the
    ## location instances, not in the save.
    nightMarket*: NightMarketState
    ## Pending Yes/No tile action (Submarine, Night Market painter/warper/gift,
    ## club seller) while `question` is open. Cancelling clears it without
    ## charging.
    shopConfirm*: ShopConfirmKind
    ## Remaining limited shop stock for the current day, the runtime mirror of
    ## FarmerTeam.synchronizedShopStock (reset every morning).
    shopStockLedger*: ShopStockLedger
    ## Simon crystal cave state (IslandWestCave1.cs:101-124, :276-420). The
    ## pure rules are sim/island; this holds the round between tiles.
    crystalPuzzle*: CrystalPuzzle
    ## Gem-bird pedestals already filled, in ShrinePedestals order
    ## (IslandShrine.cs:55-58). Runtime only: the shrine puzzle state is not
    ## typed into the save yet.
    shrinePedestalsPlaced*: array[4, bool]
    ## Monotonic ids for animals and buildings created at runtime.
    nextAnimalSerial*: int
    nextBuildingSerial*: int
    ## Nim->C hand-off for the Exit tab's Quit row.
    exitRequested*: bool
    ## ConcernedApe splash: owns the screen until the timeline ends or the
    ## player skips it.
    intro*: IntroState
    introActive*: bool
    introBound*: bool
    introShades*: bool
    ## Title screen after the splash, before the world.
    title*: TitleState
    titleActive*: bool
    titleBound*: bool
    titlePending*: TitlePending
    titleFade*: int
    titleMusicSwapped*: bool
    titleShownButtons*: int
    ## New Game / Load Game pages opened from the title stack.
    customize*: NewGameState
    loadMenu*: LoadMenuState
    ## Numeric save slot backing savePath; 0 means the legacy single save.xml
    ## (migrated into a slot on the first save).
    saveSlot*: int
    ## True when a caller chose savePath explicitly (load/reload), so boot's
    ## "resume the active slot" rule must not override it.
    explicitSavePath*: bool
    introClickIdx*: int
    ## Splash easter egg roll, deliberately separate from the save/game RNG.
    introRng*: CompatRandom
    introRngReady*: bool
    ## Boot breadcrumbs: one log line per phase.
    loggedFirstFrame*: bool
    loggedFirstWorldTick*: bool
    frameCount*: int
    tickCount*: int
    ## Machine interaction session.
    machineUx*: MachineUxState
    machineFocus*: int
    machineRules*: MachineRuleSet
    machinePrompt*: string
    ## Fish Pond content (Data/FishPondData) keyed by fish id, injected by the
    ## host. Empty falls back to FishPond's price-derived spawn time.
    fishPondData*: Table[string, PondData]
    ## Open PondQueryMenu state and its rising-edge D-pad memory.
    pondQuery*: PondQueryModel
    pondNavUpPrev*, pondNavDownPrev*: bool
    ## Vanilla clock HUD cache (DayTimeMoneyBox).
    hudCache*: HudClockCache
    ## Persisted preferences loaded at boot but not yet pushed into the
    ## engine. The first fixed step applies them, after the PS3 audio
    ## backend has booted (platform/ps3/main.c calls sdv_audio_boot after
    ## sdv_init), so audioBoot's default volumes cannot overwrite them.
    bootOptionsPending*: bool
    ## Climate presentation state: weather particles, lightning flash and
    ## snow drift, plus the quads built from it every frame (reused so the
    ## draw path allocates nothing).
    climate*: ClimateState
    climateQuads*: seq[SceneQuad]
    ## Last successfully uploaded dimensions per texture slot.
    uploadedW*: array[15, int]
    uploadedH*: array[15, int]
    menuChromeBound*: bool
    ## Data/WorldMap snapshot for the Map tab (content/world_map_data). Empty
    ## when the asset is not staged; the page then keeps its list fallback.
    worldMap*: WorldMapData
    ## LooseSprites/map* bound to the shared overlay slot while the Map tab is
    ## open. mapAtlasKey identifies region+season so a tab/season change
    ## rebinds instead of showing stale art.
    mapAtlasBound*: bool
    mapAtlasKey*: string
    ## Portraits strip for the Social tab bound to slot 14 (SocialPortraitSlot)
    ## while the page is open. The key is the visible entry list, so paging or
    ## a friendship change recomposes it.
    socialPortraitBound*: bool
    socialPortraitKey*: string
    ## TileSheets/rain bound on the shared overlay slot for the climate pass.
    ## Released (logically) whenever a menu takes the slot over.
    rainAtlasBound*: bool
    ## TileSheets/BuffsIcons bound on the overlay slot for the buff HUD.
    ## Cleared whenever another overlay owner needs slot 12, so the HUD falls
    ## back to text instead of sampling stale art.
    buffIconAtlasBound*: bool
    ## Set when the atlas is not staged: the HUD keeps the text fallback and
    ## stops retrying the disk every frame.
    buffIconAtlasMissing*: bool
    ## TileSheets/ChairTiles bound on the overlay slot for the occupied-seat
    ## overlay (MapSeat.Draw). Released when the farmer stands up or another
    ## overlay owner needs the slot; render/seat_view.planSeatOverlaySlot owns
    ## the decision and slots.nim documents the ownership.
    seatOverlayBound*: bool
    seatOverlaySlot*: int
    seatOverlayAtlasMissing*: bool
    ## LooseSprites/Cursors_1_6 bound on IntroSlot (14) while the mastery
    ## panel is open (hat, plaques, reward icon, claim button). Released on
    ## close; no event or festival portrait runs while a menu owns the pad.
    masteryAtlasBound*: bool
    ## TileSheets/animations bound on an overlay-pool slot for event
    ## TemporaryAnimatedSprite row sprites (Event.cs:1264-1275). The slot is
    ## picked by render/slots.eventSpriteSlot and dropped logically at event
    ## end; another overlay owner may rebind it afterwards.
    eventAnimBound*: bool
    eventAnimSlot*: int
    eventAnimAtlasMissing*: bool
    ## Festival-day MVP (Feast of the Winter Star). The pure event state lives
    ## in world.festival; these are the host-side bits: the resolved actor
    ## roster, the cached temporary map and the exit confirmation.
    festivalActors*: seq[FestivalNamedActor]
    festivalMap*: GameMap
    festivalMapLoaded*: bool
    festivalPromptOpen*: bool
    festivalPromptYes*: bool
    festivalPromptUpPrev*: bool
    festivalPromptDownPrev*: bool
    ## Festival id already finished today, so returning to Town after the
    ## exit does not immediately re-open it. Cleared implicitly when the date's
    ## key changes (festivalKey).
    festivalLatch*: string
    ## Full event VM (sim/event_commands). It drives both the festival set-up
    ## and heart/local events; world.festival stays the host-facing summary the
    ## renderer reads (map mode, exit warp), while the script itself runs here.
    eventVm*: EventVm
    eventActive*: bool
    eventIsFestival*: bool
    ## A local event swapped maps (changeToTemporaryMap/changeLocation); the
    ## origin is restored when the event finishes.
    eventOriginLocation*: LocationKind
    eventOriginX*, eventOriginY*: int
    eventTempMapActive*: bool
    ## Current event dialogue line and question, drawn by drawEventDialogue.
    eventLine*: string
    eventChoices*: seq[string]
    eventChoice*: int
    ## `end newDay`: the event finished on the overnight cutscene, so the host
    ## warps to the bed and runs the normal sleep pass instead of restoring the
    ## pre-event origin (Event.endBehaviors, Event.cs:4511-4530).
    eventEndNewDay*: bool
    ## Track the running script asked for; driveMusic yields to it.
    eventMusic*: string
    ## Data/Events rows. Farmer.eventsSeen is the persistent id set; the
    ## per-visit set below mirrors Game1.eventsSeenSinceLastLocationChange
    ## (Game1.cs:663), cleared whenever the location changes (:6401).
    eventsData*: EventsData
    eventsSeenSinceLastLocationChange*: HashSet[string]
    eventSinceLocation*: LocationKind
    eventsLoaded*: bool
    ## Last location/time the trigger scan ran for, so idle ticks do not rescan
    ## the table every frame.
    eventScanLocation*: string
    eventScanTime*: int
    ## Farm-event Yes/No prompt (pregnancy/adoption). The day latch keeps the
    ## 5% roll to once per in-game day; the prompt owns the pad while open.
    question*: QuestionPrompt
    questionAskedDay*: int
    questionNavUpPrev*, questionNavDownPrev*: bool
    ## Minecart destination menu (Data/Minecarts). Owns the pad while open;
    ## drawn through the notice line (documented deviation from vanilla's
    ## PagedResponses dialogue).
    minecart*: MinecartMenu
    ## Slow counter for the simple child/pet wander (one step every ~2 s).
    familyWanderTicks*: int
    ## Minigame (IMinigame) currently owning the screen. Opened by the debug
    ## entry point today; the casino/fair map actions can reuse startMinigame.
    minigame*: MinigameSession
    ## Full-screen cutscene (Intro, GrandpaStory, BoatJourney). Like a
    ## minigame it owns the pad and freezes the world while it runs.
    cutscene*: CutsceneSession
    cutsceneArtBound*: bool
    ## `cutscene marucomet` / `cutscene greenTea` sheet currently bound in the
    ## overlay pool, "" when none (render/cutscene_view customEventArtFiles).
    customEventArt*: string
    ## Credits (AboutMenu) page state opened by the `credits` event end
    ## (Event.cs:4712-4718). The overlay freezes the world while it is open.
    credits*: CreditsState
    creditsOpen*: bool
    creditsArtBound*: bool
    ## New Game chains GrandpaStory into the bus Intro, as vanilla does
    ## (TitleMenu.cs:1334 then GrandpaStory.cs:110).
    cutsceneChainIntro*: bool
    ## BoatJourney opened from the repaired boat; warp to the island on end.
    cutsceneWarpIsland*: bool
    ## Forge / Geode / Dye / Tailoring station overlay (ui/forge_ui). At most
    ## one station is open. forgeData is loaded lazily from the asset dump and
    ## geodesCracked feeds the vanilla geode RNG seed (Utility.cs:6616); the
    ## save has no typed stats counter yet, so it lives for the session.
    forge*: ForgeUiState
    forgeData*: ForgeData
    forgeDataLoaded*: bool
    geodesCracked*: int
    forgeRng*: CompatRandom

proc newSession*(): Session =
  ## Same initial values the globals had at module init.
  Session(
    musicAppliedLevel: -1,
    musicBaseVolume: 0.55,          # same level audioBoot sets
    npcHandle: NpcHandle(-1),
    installRoot: AppHomeRoot,
    assetRoot: AppHomeRoot & "/assets",
    savePath: AppHomeRoot & "/save.xml",
    defaultSavePath: AppHomeRoot & "/save_default.xml",
    presentationHz: 60,
    screenWidth: DefaultScreenWidth,
    screenHeight: DefaultScreenHeight,
    sittingSeat: -1,
    seatOverlaySlot: -1,
    walkPhase: 1,
    autoRun: true,
    shopModifier: smOne,
    intro: initIntro(),
    introActive: true,
    title: initTitle(),
    customize: initNewGame(),
    loadMenu: initLoadMenu(),
    machineFocus: -1,
    grabCrabPot: -1,
    animalBuilding: -1,
    cooking: CookingData(recipes: initTable[string, CookingRecipeData]()))

# --- status line ------------------------------------------------------------

proc setStatus*(s: Session, message: string) =
  s.status = message
  s.statusTicks = 180

proc showActionNotice*(s: Session, message: string) =
  s.world.notice = message
  s.noticeTicks = 150

# --- draw layer -----------------------------------------------------------

proc drawShop*(s: Session, commands: ptr RhiCmd, count, maxCommands: cint): cint =
  drawShopPage(commands, count, maxCommands,
               shopPageView(s.shop, s.world, gView.bank, s.shopModifier,
                            s.screenWidth, s.screenHeight))

proc craftProductIcon(itemId: string, big: bool,
                      spriteIndex: int): craft_view.CraftIconView =
  ## Resolve a recipe product to an atlas cell. Big craftables live on
  ## TileSheets/craftables (Objects derive their cell from
  ## Object.getSourceRectForBigCraftable, Object.cs:1087-1090), which the
  ## scene binds only on the Farm; elsewhere the icon falls back to the
  ## springobjects cell of the same id (or a flat square when there is none).
  if big:
    let sheet = gView.bank[CraftablesSlot]
    if sheet.width >= BigCraftableCellWidth and sheet.height > 0:
      let (srcX, srcY) = machineSourceRect(
        MachineFrame(spriteIndex: spriteIndex), sheet.width)
      return craft_view.CraftIconView(
        slot: CraftablesSlot, srcX: srcX, srcY: srcY,
        srcW: BigCraftableCellWidth, srcH: BigCraftableCellHeight,
        texW: sheet.width, texH: sheet.height, alpha: 255)
  let objects = gView.bank[ObjectsSlot]
  if objects.width > 0:
    let src = objectSourceRect(unqualifyId(itemId))
    if src.isSome:
      let s = src.get
      return craft_view.CraftIconView(
        slot: ObjectsSlot, srcX: s.x, srcY: s.y, srcW: s.w, srcH: s.h,
        texW: objects.width, texH: objects.height, alpha: 255)
  craft_view.CraftIconView()

proc craftIngredientIcon(itemId: string): craft_view.CraftIconView =
  ## Category tokens (-4 fish, ...) have no single atlas cell; only concrete
  ## object ids resolve, matching ingredientLabel's fallback.
  if itemId.len == 0 or itemId[0] == '-':
    return craft_view.CraftIconView()
  craftProductIcon(itemId, big = false, spriteIndex = 0)

proc drawCraftMenu*(s: Session, commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Host adapter: resolve the live crafting state into flat view values and
  ## let render/craft_view own the geometry and emission (same split as
  ## drawGameMenu -> menu_view). Readiness and ingredient ownership stay here
  ## because they are game rules, not presentation.
  var view = craft_view.CraftMenuView(
    screenWidth: s.screenWidth,
    screenHeight: s.screenHeight,
    title: "Crafting  (" & $s.craftRecipes.len & " recipes)",
    cursor: s.craftCursor,
    scroll: s.craftScroll,
    footer: flowHintText(flowCrafting))
  for i, name in s.craftRecipes:
    var label = name
    var produced = 1
    var icon = craft_view.CraftIconView()
    if s.content.craftingRecipes.hasKey(name):
      let recipe = s.content.craftingRecipes[name]
      if recipe.outputs.len > 0:
        produced = recipe.outputs[0].count
        if produced > 1:
          label.add "  x" & $produced
        var spriteIndex = 0
        if recipe.isBigCraftable and
           s.content.bigCraftables.hasKey(unqualifyId(recipe.outputs[0].itemId)):
          spriteIndex = s.content.bigCraftables[
            unqualifyId(recipe.outputs[0].itemId)].spriteIndex
        icon = craftProductIcon(recipe.outputs[0].itemId,
                                recipe.isBigCraftable, spriteIndex)
    view.rows.add craft_view.CraftRowView(label: label, ready: s.craftReady[i],
                                         icon: icon, produced: produced)
  if s.craftCursor >= 0 and s.craftCursor < s.craftRecipes.len:
    let name = s.craftRecipes[s.craftCursor]
    if s.content.craftingRecipes.hasKey(name):
      view.detailTitle = "Ingredients: " & name
      for ing in effectiveIngredients(s.content.craftingRecipes[name],
                                   s.world.state.farmer.professions):
        view.detailLines.add craft_view.CraftIngredientView(
          label: ingredientLabel(ing.itemId, s.content),
          owned: countMatching(s.world.state.farmer.inventory, ing.itemId,
                               s.content),
          count: ing.count,
          icon: craftIngredientIcon(ing.itemId))
  craft_view.drawCraftMenu(commands, count, maxCommands, view)

proc drawCookingMenu*(s: Session, commands: ptr RhiCmd,
                      count, maxCommands: cint): cint =
  ## Host adapter for the cooking/fridge page: resolve rows and the selected
  ## recipe's ingredient ownership, then let render/cooking_view emit.
  var view = cooking_view.CookingMenuView(
    screenWidth: s.screenWidth,
    screenHeight: s.screenHeight,
    title: if s.cookPage.mode == cookingRecipes:
             "Cooking  (" & $s.cookRows.len & " recipes)"
           else:
             "Fridge  (" & $s.world.state.fridge.len & " stacks)",
    cursor: s.cookPage.cursor,
    scroll: s.cookPage.scroll,
    notice: s.cookPage.notice,
    footer: if s.cookPage.mode == cookingRecipes:
              "DPad select   Cross cook   Square put away   Circle close"
            else:
              "DPad select   Cross take   L1/R1 recipes   Circle close")
  if s.cookPage.mode == cookingRecipes:
    for row in s.cookRows:
      view.rows.add cooking_view.CookingRowView(
        label: row.name, known: row.known, ready: row.ready,
        count: max(1, row.produced))
    if s.cookPage.cursor >= 0 and s.cookPage.cursor < s.cookRows.len:
      let name = s.cookRows[s.cookPage.cursor].name
      if s.cooking.recipes.hasKey(name):
        let recipe = s.cooking.recipes[name]
        view.detailTitle = "Ingredients: " & name
        for ing in recipe.ingredients:
          view.detailLines.add cooking_view.CookingLineView(
            label: ingredientLabel(ing.itemId, s.content),
            owned: countIngredient(s.world.state.farmer.inventory,
                                   s.world.state.fridge, ing.itemId, s.content),
            count: ing.count)
  else:
    for item in s.world.state.fridge:
      view.rows.add cooking_view.CookingRowView(
        label: item.name & "  (" & item.itemId & ")",
        known: true, ready: true, count: item.stack)
    view.detailTitle = "Stored ingredients"
  if s.cookPage.held.isSome:
    let held = s.cookPage.held.get
    view.heldLabel = held.name & " x" & $held.stack &
      (if held.quality == 2: "  (gold)" else: "")
  cooking_view.drawCookingMenu(commands, count, maxCommands, view)

proc drawItemGrabMenu*(s: Session, commands: ptr RhiCmd, count,
                       maxCommands: cint): cint =
  ## Host adapter for the Chest/CrabPot/Shipping Bin ItemGrabMenu: the pure
  ## menu state and the source/bag inventories go to render/item_grab_view,
  ## which owns geometry. grabCrabPot selects the source: -2 loose treasure
  ## rewards, >=0 placed crab pot, -1 chest or (chestIndex < 0) shipping bin.
  if not s.grab.open:
    return count
  var chestTitle = s.grabTitle
  var chestItems: Inventory
  case s.grabCrabPot
  of -3:
    # FarmHouse fridge: a plain player Chest in vanilla, so the same
    # ItemGrabMenu edits it (FarmHouse.cs:26-33, :696-703).
    chestItems = fridgeToInventory(s.world.state.fridge)
    if chestTitle.len == 0:
      chestTitle = "Fridge"
  of -2:
    chestItems = s.grabLoose
    if chestTitle.len == 0:
      chestTitle = "Treasure"
  of -1:
    if s.grab.chestIndex < 0:
      chestItems = binToInventory(s.world.state.shippingBin)
      if chestTitle.len == 0:
        chestTitle = "Shipping Bin"
    else:
      if s.grab.chestIndex >= s.world.state.chests.len:
        return count
      let chest = s.world.state.chests[s.grab.chestIndex]
      chestItems = chest.items
      if chestTitle.len == 0:
        chestTitle = if chest.name.len > 0: chest.name else: "Chest"
  else:
    if s.grabCrabPot >= s.world.state.crabPots.len:
      return count
    chestItems = s.world.state.crabPots[s.grabCrabPot].items
    if chestTitle.len == 0:
      chestTitle = "Crab Pot"
  item_grab_view.drawItemGrab(commands, count, maxCommands,
    item_grab_view.ItemGrabView(
      screenWidth: s.screenWidth, screenHeight: s.screenHeight,
      chest: chestItems, player: s.world.state.farmer.inventory,
      focus: s.grab.focus, cursor: s.grab.cursor, held: s.grab.held,
      notice: s.grab.notice,
      objects: item_grab_view.GrabIconTex(slot: ObjectsSlot,
        width: gView.bank[ObjectsSlot].width,
        height: gView.bank[ObjectsSlot].height),
      menuTiles: menu_view.MenuBoxAtlas(slot: MenuChromeSlot,
        width: gView.bank[MenuChromeSlot].width,
        height: gView.bank[MenuChromeSlot].height),
      chestTitle: chestTitle))

proc drawGameMenu*(s: Session, commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Thin host adapter for the stage-3 refactor: hand the pure view the current
  ## menu state and the Objects atlas dimensions. All geometry and emission
  ## live in render/menu_view.
  let inv = s.world.state.farmer.inventory
  let objects = gView.bank[ObjectsSlot]
  menu_view.drawGameMenu(commands, count, maxCommands,
    menu_view.GameMenuView(
      open: s.gameMenu.open,
      screenWidth: s.screenWidth,
      screenHeight: s.screenHeight,
      tab: s.gameMenu.tab,
      selected: s.gameMenu.cursorClamp(inv),
      equipFocus: s.gameMenu.equipCursor + 1,
      notice: s.gameMenu.notice,
      noticeTicks: s.gameMenu.noticeTicks,
      inventory: inv,
      equipment: s.world.state.farmer.equipment,
      held: s.gameMenu.held,
      pages: s.gameMenu.pages,
      options: s.gameMenu.options,
      data: s.menuData,
      objects: menu_view.MenuIconTex(slot: ObjectsSlot, width: objects.width,
                                     height: objects.height),
      # Tab icons plus the InventoryPage info column (InventoryPage.cs:864-872).
      cursors: menu_view.MenuIconTex(slot: CursorsSlot,
        width: gView.bank[CursorsSlot].width,
        height: gView.bank[CursorsSlot].height),
      mapAtlas: pages_menu.MapAtlas(slot: MapAtlasSlot,
        width: gView.bank[MapAtlasSlot].width,
        height: gView.bank[MapAtlasSlot].height),
      socialPortrait: pages_menu.MapAtlas(slot: SocialPortraitSlot,
        width: gView.bank[SocialPortraitSlot].width,
        height: gView.bank[SocialPortraitSlot].height),
      animalAtlas: (if s.gameMenu.tab == gmAnimals:
        pages_menu.AnimalAtlas(slot: MapAtlasSlot,
          width: gView.bank[MapAtlasSlot].width,
          height: gView.bank[MapAtlasSlot].height,
          sprites: s.animalPageAtlasData.sprites)
        else: pages_menu.AnimalAtlas()),
      menuTiles: menu_view.MenuBoxAtlas(slot: MenuChromeSlot,
        width: gView.bank[MenuChromeSlot].width,
        height: gView.bank[MenuChromeSlot].height),
      farmer: menu_view.MenuIconTex(slot: gView.playerSlot,
        width: gView.bank[gView.playerSlot].width,
        height: gView.bank[gView.playerSlot].height),
      hasPants: gView.hasPants, hasShirt: gView.hasShirt,
      hasHair: gView.hasHair,
      trashCanLevel: s.world.state.farmer.trashCanLevel,
      playerName: s.world.state.farmer.name,
      farmName: s.world.state.farmer.farmName,
      money: s.world.state.farmer.money,
      totalEarnings: s.menuData.totalEarnings,
      dateText: seasonName(s.world.state.date.season) & " " &
                $s.world.state.date.day & ", Year " & $s.world.state.date.year))

proc bindDialoguePortrait*(s: Session)

proc drawDialogueBox*(s: Session, commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Host adapter: resolve the live dialogue state into the flat view. The
  ## typewriter progress, page split and wrapping stay in host/dialogue;
  ## render/dialogue_view owns the box geometry and emission.
  var speaker = ""
  if int(s.npcHandle) != -1 and gDialogueNpcIndex >= 0:
    speaker = npcName(s.npcHandle, gDialogueNpcIndex)
  s.bindDialoguePortrait()
  let portraitSlot = s.dialoguePortraitSlot
  let portraitW =
    if portraitSlot >= 0: gView.bank[portraitSlot].width else: 0
  let portraitH =
    if portraitSlot >= 0: gView.bank[portraitSlot].height else: 0
  dialogue_view.drawDialogueBox(commands, count, maxCommands,
    dialogue_view.DialogueView(
      screenWidth: s.screenWidth, screenHeight: s.screenHeight,
      speaker: speaker, lines: gDialoguePageLines,
      charsShown: gDialogueCharsShown, pageChars: gDialoguePageChars,
      pageIndex: gDialoguePageIndex, pageCount: gDialoguePages.len,
      responses: dialogueResponseLabels(),
      selectedResponse: gDialogueResponseIndex,
      responsesShown: gDialogueResponding,
      portraitSlot: portraitSlot,
      portraitTexW: portraitW, portraitTexH: portraitH,
      portraitIndex: gDialoguePortraitIndex,
      cursorsSlot: CursorsSlot,
      cursorsTexW: gView.bank[CursorsSlot].width,
      cursorsTexH: gView.bank[CursorsSlot].height,
      # Friendship jewel: hearts of the speaker, -1 when there is no NPC.
      friendshipHearts:
        (if speaker.len > 0:
           s.world.state.friendships.getOrDefault(speaker).points div 250
         else: -1),
      animMs: s.tickCount * 16))

proc drawSleepConfirm*(s: Session, commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Minimal bed prompt. Vanilla routes the FarmHouse bed action through a
  ## QuestionDialogue with Yes/No responses (GameLocation.cs:3786); the port
  ## draws the same two choices over the map without the event/question engine.
  result = count
  let panelW = cint(460)
  let panelH = cint(190)
  let px = cint((s.screenWidth - int(panelW)) div 2)
  let py = cint((s.screenHeight - int(panelH)) div 2)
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

proc drawQuestionPrompt*(s: Session, commands: ptr RhiCmd,
                          count, maxCommands: cint): cint =
  ## Yes/No farm-event prompt (QuestionEvent.cs:31-49). Same panel language
  ## as the bed prompt; the question line is wrapped by the caller's text
  ## into one line, so the panel is wide enough for the longest spouse line.
  result = count
  let panelW = cint(640)
  let panelH = cint(190)
  let px = cint((s.screenWidth - int(panelW)) div 2)
  let py = cint((s.screenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands, int(result), int(maxCommands),
                        px, py, panelW, panelH, 0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       px, py, panelW, cint(4), 0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       px, py + panelH - cint(4), panelW, cint(4),
                       0xFFC8A060'u32))
  discard beginText(fontSprite)
  # Vanilla's shop questions are full sentences ("I'm selling this painting
  # for 1200g..."); the normal 2x sprite font would overflow the panel, so
  # they use the small font at its native scale.
  let shopTitle = s.shopConfirm != sckNone
  let titleFont = if shopTitle: fontSmall else: fontSprite
  let promptSize =
    if shopTitle: vanillaScale(fontSmall, 1) else: vanillaScale(fontSprite, 2)
  result = textCmds(commands, result, maxCommands, titleFont,
                    px + cint(24), py + cint(20), s.question.title,
                    cint(promptSize), 0xFFFFFFFF'u32)
  let labels = questionLabels(s.question)
  let yesX = px + cint(140)
  let noX = px + cint(380)
  let choiceY = py + cint(100)
  let selectedX = if s.question.choice == qcYes: yesX else: noX
  result = cint(uiBlend(commands, int(result), int(maxCommands),
                        selectedX - cint(14), choiceY - cint(8),
                        cint(120), cint(44), 0x40FFFFFF'u32))
  result = textCmds(commands, result, maxCommands, fontSprite, yesX, choiceY,
                    labels.yes, cint(promptSize), 0xFFFFFFFF'u32)
  result = textCmds(commands, result, maxCommands, fontSprite, noX, choiceY,
                    labels.no, cint(promptSize), 0xFFFFFFFF'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(24), py + panelH - cint(34),
                    "Cross confirm   Circle cancel",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)

proc drawPondQuery*(s: Session, commands: ptr RhiCmd,
                    count, maxCommands: cint): cint =
  ## PondQueryMenu (PondQueryMenu.cs): the vanilla 384-wide box with the fish
  ## grid, status lines, needed/output items and the OK / Empty / Netting
  ## buttons, plus the centred Yes/No confirmation before emptying.
  var pond = PondState()
  var data = PondData()
  let index = s.pondQuery.pondIndex
  if index >= 0 and index < s.world.state.buildings.len:
    pond = s.world.state.buildings[index].toPondState()
    data = pondDataFor(s.fishPondData, pond.fishType)
  let fish = fishById(s.world.fishing.fishTable, pond.fishType)
  let fishName = if fish.isSome: fish.get.name else: pond.fishType
  let objectsW = gView.bank[ObjectsSlot].width
  let objectsH = gView.bank[ObjectsSlot].height
  proc iconFor(id: string): Option[PondIcon] =
    if id.len == 0 or objectsW <= 0 or objectsH <= 0:
      return none(PondIcon)
    let src = scene.itemIconSourceRect(
      items.resolveItemIcon(initItemStack("Object", id, 1)), objectsW, objectsH)
    if src.isNone:
      return none(PondIcon)
    some(PondIcon(srcX: src.get.x, srcY: src.get.y, srcW: src.get.w,
                  srcH: src.get.h))
  let view = PondQueryView(
    screenWidth: s.screenWidth, screenHeight: s.screenHeight,
    model: s.pondQuery,
    fishName: fishName, fishCount: pond.fishCount,
    maxOccupants: max(1, pond.maxOccupants),
    goldenCracker: pond.goldenAnimalCracker,
    neededItemId: pond.neededItemId, neededItemCount: pond.neededItemCount,
    outputItemId: pond.outputItemId, outputItemCount: pond.outputItemCount,
    daysSinceSpawn: pond.daysSinceSpawn,
    spawnTime: data.effectiveSpawnTime(0),
    statusLines: pondStatusLines(pond, data, fishName),
    confirmText: "Empty the pond? Every fish will be thrown out.",
    cursors: PondTex(slot: CursorsSlot, width: gView.bank[CursorsSlot].width,
                     height: gView.bank[CursorsSlot].height),
    objects: PondTex(slot: ObjectsSlot, width: objectsW, height: objectsH),
    fishIcon: iconFor(pond.fishType),
    neededIcon: iconFor(pond.neededItemId),
    outputIcon: iconFor(pond.outputItemId))
  discard beginText(fontSprite)
  pond_query_view.drawPondQuery(commands, count, maxCommands, view)

proc drawFestivalConfirm*(s: Session, commands: ptr RhiCmd,
                          count, maxCommands: cint): cint =
  ## Exit-festival prompt. Vanilla opens a ConfirmationDialog from
  ## TryStartEndFestivalDialogue (Event.cs:12793-12804); this is the same
  ## Yes/No pair drawn over the festival map, with no event engine.
  result = count
  let panelW = cint(460)
  let panelH = cint(190)
  let px = cint((s.screenWidth - int(panelW)) div 2)
  let py = cint((s.screenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands,int(result),int(maxCommands), px, py, panelW, panelH,
                   0xE0201810'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py, panelW, cint(4),
                  0xFFC8A060'u32))
  result = cint(uiFill(commands,int(result),int(maxCommands), px, py + panelH - cint(4),
                  panelW, cint(4), 0xFFC8A060'u32))
  discard beginText(fontSprite)
  let promptSize = vanillaScale(fontSprite, 2)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(24), py + cint(20), "Leave the festival?",
                    cint(promptSize), 0xFFFFFFFF'u32)
  let yesX = px + cint(90)
  let noX = px + cint(280)
  let choiceY = py + cint(100)
  if s.festivalPromptYes:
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

proc drawEventDialogue*(s: Session, commands: ptr RhiCmd,
                        count, maxCommands: cint): cint =
  ## Event speak/message/question window. Vanilla opens a DialogueBox for the
  ## event text (Event.cs:2275-2297); this is the same bottom panel, with an
  ## answer list when the command is a question (Event.cs:2950-2987).
  result = count
  let visibleChoices = min(s.eventChoices.len, 5)
  let panelW = cint(min(s.screenWidth - 80, 1000))
  let panelH = cint(if visibleChoices > 0: 150 + 30 * visibleChoices else: 150)
  let px = cint((s.screenWidth - int(panelW)) div 2)
  let py = cint(s.screenHeight - int(panelH) - 36)
  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py, panelW,
                        panelH, 0xE8182030'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py, panelW,
                       cint(4), 0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(4), panelW, cint(4), 0xFFC8A060'u32))
  discard beginText(fontSprite)
  let size = cint(vanillaScale(fontSprite, 2))
  let small = cint(vanillaScale(fontSmall, 1))
  let firstPage = s.eventLine.split('#')[0]
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(22), py + cint(18), firstPage, size,
                    0xFFFFFFFF'u32)
  var y = py + cint(58)
  for i in 0 ..< visibleChoices:
    let color = if i == s.eventChoice: 0xFFFFD060'u32 else: 0xFFE8E0D0'u32
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(42), y, s.eventChoices[i], size, color)
    if i == s.eventChoice:
      result = textCmds(commands, result, maxCommands, fontSprite,
                        px + cint(22), y, ">", size, color)
    y += cint(30)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(22), py + panelH - cint(30),
                    (if visibleChoices > 0: "Cross answer   D-pad choose"
                     else: "Cross continue"),
                    small, 0xFFB0A898'u32)

proc drawShippingSummary*(s: Session, commands: ptr RhiCmd, count,
                         maxCommands: cint): cint =
  ## Host adapter: pick the current page and hand its rows to the view. The
  ## report rows are already built by ui/shipping_summary; the money was
  ## credited in the day advance, so nothing here mutates the save.
  let pageIndex =
    if gShippingPages.len == 0: 0
    else: min(max(0, gShippingOpen.page), gShippingPages.len - 1)
  var rows: seq[ShippingRow] = @[]
  if gShippingPages.len > 0:
    rows = gShippingPages[pageIndex]
  shipping_view.drawShippingSummary(commands, count, maxCommands,
    shipping_view.ShippingView(
      screenWidth: s.screenWidth, screenHeight: s.screenHeight,
      rows: rows, pageIndex: pageIndex, pageCount: gShippingPages.len,
      objectsSlot: ObjectsSlot, objectsTexW: gView.bank[ObjectsSlot].width,
      objectsTexH: gView.bank[ObjectsSlot].height))

# --- texture bank and title atlases -----------------------------------------

proc uploadTextureValue*(s: Session, texture: var Texture, slot: int) =
  ## Uploads one already-loaded texture and releases its CPU RGBA copy right
  ## away. Uploading per slot while the view is still loading keeps the peak
  ## to one sheet (plus the temporary ARGB words) instead of every sheet of
  ## the location at once: Town needed ~17 MiB of raw RGBA plus the words copy
  ## and hit the PS3 VM ceiling (RPCS3 sys_mmapper ENOMEM with 100 KiB free).
  platformPump()
  if slot < 0 or slot >= RhiTextureSlots:
    platformLog("texture slot " & $slot & " skipped: outside 0..14")
    return
  if texture.width <= 0 or texture.height <= 0:
    return
  let pixelCount = texture.width * texture.height
  if texture.rgba.len == 0:
    return
  if texture.rgba.len < pixelCount * 4:
    platformLog("texture slot " & $slot & " skipped: " & $texture.rgba.len &
                " bytes for " & $texture.width & "x" & $texture.height)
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
    platformLog("texture slot " & $slot & " FAILED: " & $texture.width & "x" &
                $texture.height & ", err=" & $rhiLastError())
    s.setStatus("texture slot " & $slot & " failed")
  else:
    if slot == FontSlot or s.uploadedW[slot] != texture.width or
       s.uploadedH[slot] != texture.height:
      platformLog("texture slot " & $slot & " uploaded: " & $texture.width &
                  "x" & $texture.height)
      s.uploadedW[slot] = texture.width
      s.uploadedH[slot] = texture.height
    texture.rgba = @[]

proc uploadTextureSlot*(s: Session, bank: var TextureBank, slot: int) =
  ## Uploads one slot and never fails silently: a real failure (art present but
  ## rejected) goes to the boot log with the slot, its dimensions and the RHI
  ## error. Unbound slots are normal and stay quiet.
  if slot < 0 or slot >= bank.len:
    platformLog("texture slot " & $slot & " skipped: outside 0..14")
    return
  s.uploadTextureValue(bank[slot], slot)

proc uploadTextureBank*(s: Session, bank: var TextureBank) =
  for slot in 0 ..< bank.len:
    s.uploadTextureSlot(bank, slot)

proc ensureMineMonsterAtlas*(s: Session) =
  ## Binds the packed monster sheet to slot 7 the first frame of a mine floor.
  ## The index JSON is tiny; the RGBA sheet is uploaded once and its CPU copy
  ## released by uploadTextureSlot, so the PS3 heap cost is transient.
  ## Also used by the Volcano floors (same slot, no NPCs draw there). The
  ## dimension check re-binds when a map switch rebuilt the bank (e.g. the NPC
  ## atlas landed on slot 7) even though the bound flag was still set.
  if s.monsterAtlas.sprites.len == 0:
    s.monsterAtlas = loadMonsterAtlas(s.assetRoot & "/data/monster_atlas.json")
  if s.monsterAtlas.sprites.len == 0:
    return
  if s.monsterAtlasBound and
     gView.bank[MonsterSlot].width == s.monsterAtlas.width and
     gView.bank[MonsterSlot].height == s.monsterAtlas.height:
    return
  gView.bank[MonsterSlot] =
    loadTexture(s.assetRoot & "/textures/Monsters_atlas.rgba")
  if gView.bank[MonsterSlot].width > 0:
    s.uploadTextureSlot(gView.bank, MonsterSlot)
    s.monsterAtlasBound = true


proc releaseTexturePixels*(s: Session, bank: var TextureBank) =
  ## RGBA pixels are only needed to upload. The renderer reads width/height
  ## from the bank afterwards, so dropping the CPU copy right after the upload
  ## returns ~12.7 MB at the peak of the boot on the 128 MiB PS3 heap.
  for slot in 0 ..< bank.len:
    if bank[slot].rgba.len > 0:
      bank[slot].rgba = @[]

const RainOverlaySlot = 12
  ## Same shared overlay slot as MenuChromeSlot/CloudsSlot (RHI_CONTRACT §8.3):
  ## the world never needs the menu chrome or the title clouds at the same
  ## time as the rain particles, so TileSheets/rain borrows it while it rains
  ## outdoors and yields it to a menu.

proc syncRainAtlas*(s: Session, wanted: bool) =
  ## Bind TileSheets/rain on the overlay slot for the climate particle pass.
  ## Stays bound once loaded (it costs 8 KiB) unless a menu takes the slot;
  ## syncMenuChrome flips rainAtlasBound off in that case.
  if wanted and not s.rainAtlasBound and not s.menuChromeBound:
    gView.bank[RainOverlaySlot] =
      loadTexture(s.assetRoot & "/textures/TileSheets_rain.rgba")
    if gView.bank[RainOverlaySlot].width > 0 and
       gView.bank[RainOverlaySlot].height > 0:
      s.uploadTextureSlot(gView.bank, RainOverlaySlot)
      s.rainAtlasBound = true

proc syncMenuChrome*(s: Session, wanted: bool) =
  ## Binds Maps/MenuTiles on the overlay slot while the GameMenu or the shop
  ## is open and releases it afterwards (RHI_CONTRACT §8.3 R2/R5), so the
  ## title/splash never inherit stale art and the slot is free when they run.
  if wanted and not s.menuChromeBound:
    # One owner per slot: a menu taking the overlay slot displaces the rain
    # atlas; the climate pass re-binds it when the menu closes.
    s.rainAtlasBound = false
    gView.bank[MenuChromeSlot] =
      loadTexture(s.assetRoot & "/textures/Maps_MenuTiles.rgba")
    if gView.bank[MenuChromeSlot].width > 0:
      s.uploadTextureSlot(gView.bank, MenuChromeSlot)
      s.menuChromeBound = true
  elif not wanted and s.menuChromeBound:
    rhiClearTextureSlot(MenuChromeSlot)
    gView.bank[MenuChromeSlot] = default(Texture)
    s.menuChromeBound = false

proc syncMasteryAtlas*(s: Session, wanted: bool) =
  ## Binds LooseSprites/Cursors_1_6 on IntroSlot (14) only while the mastery
  ## panel is open and releases it afterwards (RHI_CONTRACT §8.3 R2/R5). Slot
  ## 14 is free during gameplay: the splash is over and event/cutscene art and
  ## the festival portrait never draw while a menu owns the pad. The spirit
  ## candles come from LooseSprites/Cursors (slot 9) and need no binding.
  if wanted and not s.masteryAtlasBound:
    gView.bank[IntroSlot] =
      loadTexture(s.assetRoot & "/textures/LooseSprites_Cursors_1_6.rgba")
    if gView.bank[IntroSlot].width > 0:
      s.uploadTextureSlot(gView.bank, IntroSlot)
      s.masteryAtlasBound = true
  elif not wanted and s.masteryAtlasBound:
    rhiClearTextureSlot(IntroSlot)
    gView.bank[IntroSlot] = default(Texture)
    s.masteryAtlasBound = false

proc syncFishingBobber*(s: Session, wanted: bool) =
  ## Binds TileSheets/bobbers on BobbersSlot only while a bobber is in the
  ## water and releases it afterwards (RHI_CONTRACT §8.3 R2/R5), so the title,
  ## shop and festival overlays that share slot 13 never inherit stale art.
  if wanted and not s.bobberBound:
    gView.bank[BobbersSlot] =
      loadTexture(s.assetRoot & "/textures/TileSheets_bobbers.rgba")
    if gView.bank[BobbersSlot].width > 0:
      s.uploadTextureSlot(gView.bank, BobbersSlot)
      s.bobberBound = true
  elif not wanted and s.bobberBound:
    rhiClearTextureSlot(BobbersSlot)
    gView.bank[BobbersSlot] = default(Texture)
    s.bobberBound = false

proc mapTextureName(s: Session, regionIndex: int): string =
  ## Region base texture: LooseSprites/map for the Valley (seasonal variants
  ## exist as separate sheets) and LooseSprites/map_island for Ginger Island.
  let region = s.worldMap.regionAt(regionIndex)
  if region.id == "GingerIsland":
    return "/textures/LooseSprites_map_island.rgba"
  let season = s.world.state.date.season
  if season == Spring: return "/textures/LooseSprites_map.rgba"
  if season == Summer: return "/textures/LooseSprites_map_summer.rgba"
  if season == Fall: return "/textures/LooseSprites_map_fall.rgba"
  "/textures/LooseSprites_map_winter.rgba"

proc syncMapAtlas*(s: Session, wanted: bool) =
  ## Binds the world-map sheet on the overlay slot only while the Map tab is
  ## open, and clears it on leave (R5). Rebinding when the selected region or
  ## the season changes keeps the artwork honest.
  if s.world.isNil:
    return
  if wanted and s.worldMap.regionCount > 0:
    let region = s.gameMenu.pages.map.region
    let key = $region & ":" & $s.world.state.date.season
    if s.mapAtlasBound and s.mapAtlasKey == key:
      return
    # One owner per slot: the bobber atlas yields while the map is open.
    s.bobberBound = false
    gView.bank[MapAtlasSlot] = default(Texture)
    rhiClearTextureSlot(MapAtlasSlot)
    gView.bank[MapAtlasSlot] =
      loadTexture(s.assetRoot & s.mapTextureName(region))
    if gView.bank[MapAtlasSlot].width > 0:
      s.uploadTextureSlot(gView.bank, MapAtlasSlot)
      s.mapAtlasBound = true
      s.mapAtlasKey = key
    else:
      s.mapAtlasBound = false
      s.mapAtlasKey = ""
  elif not wanted and s.mapAtlasBound:
    rhiClearTextureSlot(MapAtlasSlot)
    gView.bank[MapAtlasSlot] = default(Texture)
    s.mapAtlasBound = false
    s.mapAtlasKey = ""

proc syncAnimalPageAtlas*(s: Session, wanted: bool) =
  ## Animals_atlas on the GameMenu overlay slot, only while the Animals tab is
  ## open. Slot 13 is shared with the Map tab (syncMapAtlas); the two tabs are
  ## mutually exclusive, so this yields to a map bound in the same frame and
  ## never clears it.
  if s.world.isNil:
    return
  if wanted:
    if not s.animalPageAtlasDataLoaded:
      s.animalPageAtlasDataLoaded = true
      s.animalPageAtlasData =
        loadAnimalAtlas(s.assetRoot & "/data/animal_atlas.json")
    if s.animalPageAtlasBound:
      return
    if s.mapAtlasBound:
      rhiClearTextureSlot(MapAtlasSlot)
      gView.bank[MapAtlasSlot] = default(Texture)
      s.mapAtlasBound = false
      s.mapAtlasKey = ""
    gView.bank[MapAtlasSlot] = default(Texture)
    rhiClearTextureSlot(MapAtlasSlot)
    gView.bank[MapAtlasSlot] =
      loadTexture(s.assetRoot & "/textures/Animals_atlas.rgba")
    if gView.bank[MapAtlasSlot].width > 0:
      s.uploadTextureSlot(gView.bank, MapAtlasSlot)
      s.animalPageAtlasBound = true
  elif s.animalPageAtlasBound:
    s.animalPageAtlasBound = false
    if not s.mapAtlasBound:
      rhiClearTextureSlot(MapAtlasSlot)
      gView.bank[MapAtlasSlot] = default(Texture)


proc syncSocialPortraits*(s: Session, wanted: bool) =
  ## Composes the visible Social rows' portraits into one strip on slot 14
  ## (SocialPortraitSlot) while the Social tab is open, and clears it on leave
  ## (RHI_CONTRACT §8.3 R5). One slot cannot hold five different Portraits_*
  ## sheets, so the strip stacks the 64x64 neutral cell of each visible entry
  ## and the renderer samples row i from cell i. The mug-shot rect comes from
  ## Data/Characters (NPC.cs:5251-5254) and samples the CHARACTER sprite sheet
  ## (SocialPage.cs:393-394 uses entry.Character.Sprite.Texture), i.e. the
  ## 16x24 face cell at the NPC's atlas origin, drawn 4x into a 64x96 strip
  ## cell.
  if s.world.isNil:
    return
  let entries = s.menuData.social
  let vis =
    if entries.len == 0: (first: 0, count: 0)
    else: visibleEntries(s.gameMenu.pages.social, s.menuData)
  if not wanted or vis.count <= 0:
    if s.socialPortraitBound:
      rhiClearTextureSlot(SocialPortraitSlot)
      gView.bank[SocialPortraitSlot] = default(Texture)
      s.socialPortraitBound = false
      s.socialPortraitKey = ""
    return
  var key = $vis.first & ":"
  for i in 0 ..< vis.count:
    key.add entries[vis.first + i].name
    key.add ';'
  if s.socialPortraitBound and s.socialPortraitKey == key:
    return
  var strip = Texture(width: SocialPortraitCell,
                      height: SocialPortraitCellH * vis.count)
  strip.rgba = newSeq[uint8](strip.width * strip.height * 4)
  # One roster load per strip rebuild is cheap: the key only changes when the
  # visible page changes.
  let characters = loadCharactersFile(s.assetRoot & "/data/characters.json")
  var byName = initTable[string, int]()
  for i, character in characters:
    byName[character.name] = i
  let sheet = loadTexture(s.assetRoot & "/textures/Characters_NPCs_atlas.rgba")
  const Scale = 4
  for i in 0 ..< vis.count:
    let name = entries[vis.first + i].name
    if not byName.hasKey(name) or sheet.width <= 0:
      continue
    let index = byName[name]
    let character = characters[index]
    let origin = atlasOrigin(characters, index)
    let mugX = origin.x + character.mugShotX
    let mugY = origin.y + character.mugShotY
    if sheet.width < mugX + character.mugShotW or
       sheet.height < mugY + character.mugShotH:
      continue
    for row in 0 ..< SocialPortraitCellH:
      let srcRow = mugY + row div Scale
      for col in 0 ..< SocialPortraitCell:
        let srcCol = mugX + col div Scale
        let srcOffset = (srcRow * sheet.width + srcCol) * 4
        let dstOffset = ((i * SocialPortraitCellH + row) * strip.width +
                         col) * 4
        for k in 0 ..< 4:
          strip.rgba[dstOffset + k] = sheet.rgba[srcOffset + k]
  rhiClearTextureSlot(SocialPortraitSlot)
  gView.bank[SocialPortraitSlot] = strip
  s.uploadTextureSlot(gView.bank, SocialPortraitSlot)
  s.socialPortraitBound = true
  s.socialPortraitKey = key

proc bindTitleAtlases*(s: Session): bool =
  ## Load the painted title sheets once the splash is over: TitleButtons (sign
  ## and the four buttons) into slot 13 and Clouds into slot 12. Deferring them
  ## keeps the boot heap peak low. Cursors (slot 9) is already resident from
  ## the farm view. Returns false and leaves the title on its flat sky when a
  ## sheet is missing.
  # The title owns the shared overlay slot now; the climate pass will rebind
  # rain when it next needs it.
  s.rainAtlasBound = false
  gView.bank[TitleSlot] =
    loadTexture(s.assetRoot & "/textures/Minigames_TitleButtons.rgba")
  gView.bank[CloudsSlot] =
    loadTexture(s.assetRoot & "/textures/Minigames_Clouds.rgba")
  if gView.bank[TitleSlot].width <= 0 or gView.bank[CloudsSlot].width <= 0:
    return false
  s.uploadTextureSlot(gView.bank, TitleSlot)
  s.uploadTextureSlot(gView.bank, CloudsSlot)
  true

proc releaseCutsceneArt*(s: Session) =
  ## Give the borrowed overlay slots back. Called when the scene ends so the
  ## next owner (title, shop portrait, festival NPCs) starts clean
  ## (RHI_CONTRACT §8.3 R5).
  if not s.cutsceneArtBound:
    return
  for item in cutsceneArtFiles(s.cutscene.kind, s.cutscene.season):
    rhiClearTextureSlot(item.slot)
    gView.bank[item.slot] = default(Texture)
  s.cutsceneArtBound = false

proc bindCutsceneArt*(s: Session): bool =
  ## Load the scene sheets into the overlay-pool slots the cutscene borrows.
  ## No new fixed slot is introduced: CutsceneSlotA/B/C are the title and
  ## splash slots, free because a cutscene is a full-screen modal.
  s.releaseCutsceneArt()
  var bound = false
  for item in cutsceneArtFiles(s.cutscene.kind, s.cutscene.season):
    gView.bank[item.slot] =
      loadTexture(s.assetRoot & "/textures/" & item.name & ".rgba")
    if gView.bank[item.slot].width > 0:
      s.uploadTextureSlot(gView.bank, item.slot)
      bound = true
  s.cutsceneArtBound = bound
  bound

proc syncCustomEventArt*(s: Session) =
  ## Bind the sheet a `cutscene <id>` custom event script draws, and release it
  ## when the script ends. Same overlay-pool contract as bindCutsceneArt: no
  ## new fixed slot, and the slot is cleared on the way out (RHI_CONTRACT
  ## §8.3 R2/R5).
  let wanted = s.eventVm.customName
  if wanted == s.customEventArt:
    return
  if s.customEventArt.len > 0:
    for item in customEventArtFiles(s.customEventArt):
      rhiClearTextureSlot(item.slot)
      gView.bank[item.slot] = default(Texture)
  s.customEventArt = wanted
  if wanted.len > 0:
    for item in customEventArtFiles(wanted):
      gView.bank[item.slot] =
        loadTexture(s.assetRoot & "/textures/" & item.name & ".rgba")
      if gView.bank[item.slot].width > 0:
        s.uploadTextureSlot(gView.bank, item.slot)

proc loadCreditsLines(assetRoot: string): seq[string] =
  ## `Strings\credits` is a JSON array, which loadStrings deliberately skips
  ## (it only keeps string and dictionary entries), so the credits page reads
  ## it directly. A missing dump leaves the page empty.
  var stream: File
  try:
    stream = open(assetRoot & "/data/strings_all.json", fmRead)
  except IOError:
    return @[]
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject or not root.hasKey("Strings\\credits"):
    return @[]
  for node in root["Strings\\credits"]:
    if node.kind == JString:
      result.add node.getStr

proc openCredits*(s: Session) =
  ## Event.cs:4712-4718 switches to gameMode 10 and plays the wedding track;
  ## the credits page itself is AboutMenu over Strings\credits. The overlay
  ## reuses the shop/title slot 13 for the logo image while it owns the screen.
  s.credits = parseCredits(loadCreditsLines(s.assetRoot))
  s.creditsOpen = s.credits.blocks.len > 0
  s.creditsArtBound = false
  if s.creditsOpen:
    gView.bank[TitleSlot] = loadTexture(
      s.assetRoot & "/textures/LooseSprites_yellowLettersLogo.rgba")
    if gView.bank[TitleSlot].width > 0:
      s.uploadTextureSlot(gView.bank, TitleSlot)
      s.creditsArtBound = true

proc closeCredits*(s: Session) =
  s.creditsOpen = false
  if s.creditsArtBound:
    rhiClearTextureSlot(TitleSlot)
    gView.bank[TitleSlot] = default(Texture)
    s.creditsArtBound = false

proc openCutscene*(s: Session; kind: CutsceneKind; season = -1): bool =
  ## Open one cutscene with a deterministic seed, mirroring openMinigame.
  ## `season` < 0 takes the save's current season (BoatJourney picks its sheet
  ## from it).
  if s.world.isNil:
    return false
  let useSeason =
    if season >= 0: season
    else: int(s.world.state.date.season)
  let seed = createRandom(float64(s.world.state.daysPlayed),
                          float64(s.world.state.uniqueIdForThisGame div 2),
                          float64(s.tickCount))
  s.cutscene = startCutscene(kind, seed, useSeason,
                             playerMale = not s.world.state.farmer.female,
                             playerName = s.world.state.farmer.name,
                             farmName = s.world.state.farmer.farmName,
                             screenW = 480, screenH = 270)
  discard s.bindCutsceneArt()
  true

proc emitIntroQuad*(commands: ptr RhiCmd, index: int, quad: IntroQuad) =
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

proc titleAmbient*(s: Session) =
  ## Opening loop while the valley rises. spring_day_ambient is the vanilla
  ## outdoor day loop; fall back to spring1 when the cue was not extracted.
  if fileExists(s.assetRoot & "/audio/music/spring_day_ambient.mp3"):
    audioMusic("spring_day_ambient")
  elif fileExists(s.assetRoot & "/audio/music/spring1.mp3"):
    audioMusic("spring1")

proc titleTheme*(s: Session) =
  ## The MainTheme takes over once the logo swipe ends (P1.4).
  if fileExists(s.assetRoot & "/audio/music/MainTheme.mp3"):
    audioMusic("MainTheme")

# --- music ------------------------------------------------------------------

proc musicPlace*(s: Session, location: LocationKind): MusicPlace =
  ## Host Location -> the sim director's own enum (sim never imports host).
  case location
  of locationFarm: placeFarm
  of locationFarmHouse: placeFarmHouse
  of locationTown: placeTown
  of locationBusStop: placeBusStop
  of locationForest: placeForest
  of locationBackwoods: placeBackwoods
  of locationSeedShop: placeSeedShop
  of locationFarmCave: placeFarmCave
  # Mine shafts get their area ambience (MineShaft.cs:3290-3313); the lobby
  # (level 0) stays silent like the farm cave.
  of locationMine: placeMine
  of locationMountain: placeMountain
  of locationBeach: placeBeach
  of locationWoods: placeWoods
  of locationRailroad: placeRailroad
  of locationTunnel: placeTunnel
  # Calico Desert is outdoor; no desert track was extracted, so it uses the
  # generic outdoor ambience. The Skull Cave and altar are cave interiors and
  # stay silent like the FarmCave.
  of locationDesert: placeBusStop
  of locationSkullCave, locationSkullCaveAltar: placeInterior
  of locationIslandS, locationIslandEast, locationIslandWest,
     locationIslandNorth, locationIslandSouthEast, locationIslandShrine,
     locationIslandResort, locationIslandSecret, locationIslandBridgeBroken,
     locationIslandBridgeRepaired, locationIslandTrader:
    placeIsland
  # Town interiors share one silent indoor bucket until their tracks are
  # extracted and mapped (SeedShop and FarmCave are silent the same way).
  else: placeInterior

proc musicInput*(s: Session): MusicInput =
  MusicInput(place: s.musicPlace(gLocation), season: s.world.state.date.season,
             timeOfDay: gClock.timeOfDay, raining: s.world.state.isRaining,
             inIslandContext:
               isIslandMapFile(locationDef(gLocation).mapFile),
             mineLevel: (if gLocation == locationMine: gMineState.mineLevel
                         else: 0))

proc driveMusic*(s: Session) =
  ## One director update applied to the backend only where it changed: the
  ## cue on a track switch, the volume on each fade step. The L2/select volume
  ## chord keeps working because an idle director adopts the backend volume.
  if s.world.isNil:
    return
  # An event's playMusic command owns the track until the event ends
  # (Event.cs:1140-1180).
  if s.eventActive and s.eventMusic.len > 0:
    if s.musicPlaying != s.eventMusic:
      audioMusic(s.eventMusic)
      s.musicPlaying = s.eventMusic
    return
  let frame = updateMusicDirector(s.musicDirector, s.musicInput())
  if frame.track != s.musicPlaying:
    audioMusic(frame.track)
    s.musicPlaying = frame.track
  if s.musicDirector.phase == musicIdle and
     abs(audioGetMusicVolume() - s.musicBaseVolume) > 0.005:
    s.musicBaseVolume = audioGetMusicVolume()
  if s.musicDirector.level != s.musicAppliedLevel:
    audioSetMusicVolume(s.musicBaseVolume * frame.volume)
    s.musicAppliedLevel = s.musicDirector.level

proc refreshMusic*(s: Session) =
  if s.world.isNil:
    return
  if not s.musicStarted:
    s.musicStarted = true
    s.musicDirector = initMusicDirector(s.musicInput())
  s.driveMusic()

proc closeTitleToWorld*(s: Session) =
  ## P0.2: the title has faded to black; drop the atlases, resume the world at
  ## full black and let advanceFade fade it in.
  s.titleActive = false
  s.title.closeTitle()
  gView.bank[TitleSlot] = default(Texture)
  gView.bank[CloudsSlot] = default(Texture)
  s.titleBound = false
  s.titlePending = tpendNone
  s.titleFade = 0
  s.refreshMusic()
  gFade = 255
  gFadeDirection = -1

# Forward declarations for procs defined with the progression code further
# down: refreshMenuData fills the perfection tracker snapshot before them.
proc perfectionInputs(s: Session): PerfectionInputs
proc grandpaScoreNow*(s: Session): int

proc refreshMenuData*(s: Session) =
  ## Rebuilds the page snapshot once, when the menu opens. The pages only read
  ## it while open and nothing in the menu mutates skills/friendships/animals,
  ## so rebuilding every tick would just churn the heap.
  if s.world.isNil:
    return
  s.menuData = buildMenuData(s.world.state, s.content, s.world.map,
    seasonName(s.world.state.date.season) & " " &
    $s.world.state.date.day & ", Year " & $s.world.state.date.year,
    s.world.fishing.fishTable, s.cooking, s.achievementDefs,
    birthdayFor = proc(name: string): string =
      let index = npcIndexByName(s.npcHandle, name)
      if index < 0:
        return ""
      let birthday = npcBirthday(s.npcHandle, index)
      if birthday.day <= 0:
        return ""
      let seasonIdx = block:
        var found = -1
        for i in 0 .. 3:
          if seasonName(Season(i)).toLowerAscii == birthday.season.toLowerAscii:
            found = i
            break
        found
      if seasonIdx < 0:
        return ""
      seasonName(Season(seasonIdx)) & " " & $birthday.day)
  # Perfection tracker: the host owns the save/content gathering, the pure
  # page only formats it (ui/perfection_ui). grandpaScore is the stored candle
  # count's raw score companion, both from sim/grandpa.
  let inputs = s.perfectionInputs()
  s.menuData.perfectionPercent = percentGameComplete(inputs)
  s.menuData.perfectionRows = perfectionRows(inputs)
  s.menuData.grandpaScore = s.grandpaScoreNow()
  s.menuData.grandpaCandles = grandpaCandlesFromScore(s.menuData.grandpaScore)
  s.menuData.grandpaMaxScore = MaxGrandpaScore
  # Map page snapshot: the world-map data is static, the player position is
  # taken once because the world is frozen while the menu is open.
  s.gameMenu.pages.map.worldMap = s.worldMap
  s.gameMenu.pages.map.playerLocation = s.world.map.name
  s.gameMenu.pages.map.playerTileX =
    int(s.world.state.farmer.positionX) div TileSize
  s.gameMenu.pages.map.playerTileY =
    int(s.world.state.farmer.positionY) div TileSize
  s.gameMenu.pages.map.region = 0
  let playerMapPoint = s.worldMap.playerPoint(s.world.map.name,
    s.gameMenu.pages.map.playerTileX, s.gameMenu.pages.map.playerTileY)
  if playerMapPoint.isSome and playerMapPoint.get.region >= 0:
    s.gameMenu.pages.map.region = playerMapPoint.get.region
  # NPC markers: every NPC standing in the loaded location, resolved by the
  # map page through the same WorldMap positions as the player.
  s.gameMenu.pages.map.npcs = @[]
  if int(s.npcHandle) != -1:
    for i in 0 ..< npcCount(s.npcHandle):
      if npcLocationName(s.npcHandle, i) == s.world.map.name:
        s.gameMenu.pages.map.npcs.add MapNpcMarker(
          name: npcName(s.npcHandle, i),
          tileX: npcTileX(s.npcHandle, i),
          tileY: npcTileY(s.npcHandle, i))

proc applyUiScale*(s: Session) =
  ## Applies the Options page UI Scale choice. Auto is 100% (vanilla's
  ## default); 150% stays an explicit choice.
  case s.gameMenu.options.uiScaleMode
  of 1: setUiScale(1, 1)
  of 2: setUiScale(3, 2)
  else: setUiScaleForScreenHeight(s.screenHeight)
  # HUD geometry is cached per scale; a scale change must rebuild it.
  s.hudCache.valid = false

proc applyMenuOptions*(s: Session) =
  ## Pushes the GameMenu Options page into the engine. The page is pure state;
  ## this is the only place that touches bones_audio or ui_scale.
  let o = s.gameMenu.options
  audioSetMasterVolume(float(o.masterVolume) / 100.0)
  audioSetMusicVolume(float(o.musicVolume) / 100.0)
  audioSetSfxVolume(float(o.sfxVolume) / 100.0)
  s.musicBaseVolume = float(o.musicVolume) / 100.0
  s.musicAppliedLevel = -1
  s.applyUiScale()
  s.autoRun = o.autoRun
  # Any explicit apply (boot, --ui-scale, Options page) satisfies the
  # deferred boot apply, so a later override cannot be undone by the first
  # fixed step.
  s.bootOptionsPending = false

proc loadMenuOptions*(s: Session) =
  ## Boot hook: restore the persisted Options page state before the first
  ## frame. Applying is deferred to the first fixed step (bootOptionsPending)
  ## because the audio backend boots after sdv_init on the PS3.
  s.gameMenu.options = loadOptions(s.installRoot, s.gameMenu.options)
  s.bootOptionsPending = true

proc saveMenuOptions*(s: Session): bool =
  ## Persists the current Options page state. Small file, atomic write.
  saveOptions(s.installRoot, s.gameMenu.options)

proc returnToTitle*(s: Session): bool =
  ## ExitPage "Exit to Title": hand the pad back to the title screen. Refuses
  ## (and keeps the menu open) while a held stack cannot fit back in the bag,
  ## the same rule as closing the menu.
  if not s.gameMenu.returnHeld(s.world.state.farmer.inventory):
    s.gameMenu.notice = MachineInventoryFullMessage
    s.gameMenu.noticeTicks = MachineNoticeTicks
    return false
  s.gameMenu.open = false
  s.title = initTitle()
  s.title.openTitle()
  s.titleActive = true
  s.titlePending = tpendNone
  s.titleFade = 0
  s.titleShownButtons = 0
  s.titleMusicSwapped = false
  s.titleBound = s.bindTitleAtlases()
  s.titleAmbient()
  gFade = 255
  gFadeDirection = -1
  true

# --- shop and crafting handlers ---------------------------------------------

proc playSfx*(s: Session, sfx: Sfx) =
  if sfx != sfxNone:
    audioPlayCue(sfx)

proc minigameSfx(name: string): Sfx =
  ## Maps the vanilla cue names the pure minigame layer requests onto the
  ## small Sfx table the port has extracted. Unmapped cues are dropped, so a
  ## missing asset never blocks the game.
  case name
  of "bigSelect": sfxBigSelect
  of "bigDeSelect": sfxCancel
  of "smallSelect", "shiny4", "shwip", "SinWave", "cast", "whistle": sfxSelect
  of "Cowboy_gunshot": sfxGunshot
  of "coin", "money", "reward", "newArtifact", "moneyDial", "jackpot": sfxCoin
  of "breathout", "fishEscape", "slimedead": sfxCancel
  of "parrot", "yoba", "batScreech", "breakingGlass", "potterySmash",
     "slingshot", "FishHit": sfxPickup
  of "Cowboy_monsterDie", "cowboy_dead", "Cowboy_monsterhit",
     "cowboy_explosion", "cowboy_gunload", "cowboy_powerup", "cowboy_boss",
     "Cowboy_Secret", "Cowboy_undead", "cowboy_outlawsong", "Cowboy_OVERWORLD",
     "Cowboy_singing", "Cowboy_gopher", "Cowboy_Footstep",
     "Pickup_Coin15": sfxSelect
  else: sfxNone

proc openMinigame*(s: Session; kind: MinigameKind; coins = 500;
                   wager = 100; highStakes = false): bool =
  ## Opens one minigame with a deterministic seed derived from the save and
  ## the tick counter. `coins` seeds the runtime casino wallet until the save
  ## model grows a clubCoins field.
  if s.world.isNil:
    return false
  let seed = createRandom(float64(s.world.state.daysPlayed),
                          float64(s.world.state.uniqueIdForThisGame div 2),
                          float64(s.tickCount))
  s.minigame = startMinigame(
    kind, seed, coins, effectiveDailyLuck(s.world.state),
    s.world.state.farmer.luckLevel,
    timesPlayed = 1 + s.tickCount,
    daysPlayed = s.world.state.daysPlayed,
    uniqueId = int32(s.world.state.uniqueIdForThisGame and 0x7FFFFFFF'u64),
    wager = wager,
    highStakes = highStakes)
  # Restore the persisted casino wallet and Prairie King progress
  # (Farmer.clubCoins / <JOTPKProgress>). A zero wallet keeps the caller's
  # seed so the debug entry points stay playable.
  let farmer = s.world.state.farmer
  let wallet = if farmer.clubCoins > 0: farmer.clubCoins else: coins
  s.minigame.seedFromSave(wallet, farmer.jotpkProgress)
  true

proc playSfxAt*(s: Session, sfx: Sfx, tileX, tileY: float) =
  ## Positional variant: the distance factor comes from sim/sound.nim. The
  ## backend has no per-voice gain yet, so audioPlayCueAt only drops sounds
  ## whose volume is already zero (12 tiles or more).
  if s.world.isNil or sfx == sfxNone:
    return
  let farmer = s.world.state.farmer
  let distance = tileDistance(tileX, tileY,
                              float(farmer.positionX) / PixelsPerTile,
                              float(farmer.positionY) / PixelsPerTile)
  audioPlayCueAt(sfx, volumeForPosition(true, true, distance))

proc updateAmbient*(s: Session) =
  ## One GameLocation.Update ambience roll (GameLocation.cs:4228-4243), using
  ## the shared sim RNG so the sequence stays deterministic in tests.
  if s.world.isNil:
    return
  let music = s.musicInput()
  let input = AmbienceInput(
    outdoor: isOutdoor(music.place),
    playRandomAmbient: true,
    raining: music.raining,
    season: music.season,
    timeOfDay: music.timeOfDay,
    musicActiveButNotPlaying: s.musicDirector.target.len > 0 and
                              s.musicPlaying.len == 0,
    musicVolume: audioGetMusicVolume(),
    eventUp: false,
    isTown: gLocation == locationTown,
    # Beach guards the summer cricket roll (GameLocation.cs:4235); it used to
    # be hardcoded false, so crickets could play on the beach.
    isBeach: gLocation == locationBeach,
    temporaryLocation: false)
  case updateAmbience(input, s.world.rng)
  of ambientNone: discard
  of ambientBirds: s.playSfx(sfxBirds)
  of ambientCrickets: s.playSfx(sfxCrickets)
  of ambientRain: s.playSfx(sfxRainSound)

proc bindShopPortrait*(s: Session) =
  ## Portraits/<owner>.rgba into the shop portrait slot. The merchant column
  ## only draws when the panel anchor leaves room for it, but the slot is
  ## bound for as long as the shop is open and cleared when it closes (the
  ## title owns the same slot number and never draws with the shop).
  gView.bank[ShopPortraitSlot] = default(Texture)
  # Pseudo owners (Any/AnyOrNone/None) have no portrait asset; loading
  # Portraits_AnyOrNone.rgba was the old wrong-owner bug.
  if s.shop.ownerType != shopOwnerNamedNpc:
    return
  let owner = if s.shop.ownerPortrait.len > 0: s.shop.ownerPortrait
              else: s.shop.ownerName
  if owner.len == 0:
    return
  gView.bank[ShopPortraitSlot] =
    loadTexture(s.assetRoot & "/textures/Portraits_" & owner & ".rgba")
  if gView.bank[ShopPortraitSlot].width > 0 and
     gView.bank[ShopPortraitSlot].height > 0:
    s.uploadTextureSlot(gView.bank, ShopPortraitSlot)

proc releaseDialoguePortrait*(s: Session) =
  ## Drops the dialogue portrait sheet when the box closes (RHI_CONTRACT §8.3
  ## R5). Slot 13 may have been taken by a shop or the festival NPC atlas
  ## meanwhile, so only the portrait's own slot is cleared, and 13 only when
  ## no other owner holds it.
  if s.dialoguePortraitSlot >= 0:
    let slot = s.dialoguePortraitSlot
    let ownedByOther = slot == ShopPortraitSlot and
      (s.shop.open or s.world.festival.phase != fpInactive)
    if not ownedByOther:
      rhiClearTextureSlot(slot)
      gView.bank[slot] = default(Texture)
  s.dialoguePortraitSlot = -1
  s.dialoguePortraitAsset = ""

proc bindDialoguePortrait*(s: Session) =
  ## Uploads the speaker's Portraits sheet for the open dialogue box. The
  ## shared portrait overlay is slot 13 (render/slots.nim ShopPortraitSlot),
  ## but a festival map keeps its NPC atlas there (FestivalNpcSlot), so during
  ## a festival the portrait moves to the free DialogueFestivalPortraitSlot
  ## (14) and leaves the atlas alive. A shop keeps 13 for its merchant
  ## portrait; the dialogue then stays text-only rather than stealing it.
  if gDialogueNpcIndex < 0 or gDialoguePortraitAsset.len == 0 or
     s.shop.open:
    s.releaseDialoguePortrait()
    return
  let slot = dialoguePortraitSlot(s.world.festival.phase != fpInactive,
                                  s.shop.open)
  if s.dialoguePortraitSlot == slot and
     s.dialoguePortraitAsset == gDialoguePortraitAsset and
     gView.bank[slot].width > 0:
    return
  s.releaseDialoguePortrait()
  gView.bank[slot] =
    loadTexture(s.assetRoot & "/textures/" & gDialoguePortraitAsset & ".rgba")
  if gView.bank[slot].width > 0 and gView.bank[slot].height > 0:
    s.uploadTextureSlot(gView.bank, slot)
    s.dialoguePortraitSlot = slot
    s.dialoguePortraitAsset = gDialoguePortraitAsset

proc openShopMenu*(s: Session, shopId: string) =
  ## Utility.TryOpenShopMenu: resolve the Data/Shops row, rebuild stock from
  ## the current date/gold and take over input until the player backs out.
  ensureShops(s.content, s.assetRoot & "/data")
  s.shopStockLedger.resetShopStockLedger(s.world.state.daysPlayed)
  if openShopSession(s.shop, shopId, s.world, s.content,
                     ledger = addr s.shopStockLedger):
    # Qi Gems live on the farmer (Farmer.cs:854-855); seed the shop's runtime
    # wallet from the typed save value.
    s.shop.qiGems = s.world.state.farmer.qiGems
    s.bindShopPortrait()
    s.playSfx(sfxSelect)
  elif s.shop.closedMessage.len > 0:
    s.showActionNotice(s.shop.closedMessage)
  elif shopId.len == 0 or not s.content.shops.hasKey(shopId):
    s.showActionNotice("Unavailable: " & shopId)
  else:
    s.showActionNotice("Nothing in stock right now")

proc handleShopInput*(s: Session, up, down, left, right, use, prevSlot, nextSlot,
                     secondary, back: bool) =
  ## One shop tick through the shared page rules. prevSlot/nextSlot are the
  ## x5/x25 modifiers, secondary is Square (held stack), back is Circle.
  s.shopModifier = modifierFor(prevSlot, nextSlot)
  let event = tickShopSession(
    s.shop, s.world,
    ShopPageInput(up: up, down: down, left: left, right: right,
                  confirm: use, secondary: secondary, back: back),
    s.shopModifier, addr s.shopStockLedger)
  # The session owns the rules; the host owns the cue and the status line,
  # exactly like the manual overlay did before the unification.
  case event.kind
  of seBought:
    if event.isRecipe:
      s.playSfx(sfxSelect)
      s.setStatus("Learned recipe: " & event.itemName)
    else:
      s.playSfx(sfxCoin)
      s.setStatus("Bought " & $event.units & "x " & event.itemName)
  of seSold:
    s.playSfx(sfxCoin)
    s.setStatus("Sold " & $event.units & " item(s)")
  of seCollected:
    s.playSfx(sfxSelect)
    s.setStatus("Item collected")
  of seDiscarded:
    s.playSfx(sfxCancel)
    s.setStatus("Item discarded")
  of seRefused:
    s.playSfx(sfxCancel)
    case event.outcome
    of purchaseNoMoney: s.setStatus("Not enough funds")
    of purchaseInventoryFull: s.setStatus("Inventory full")
    of purchaseOutOfStock: s.setStatus("Out of stock")
    of purchaseNotSellable: s.setStatus("Cannot buy this")
    of purchaseOk: s.setStatus("Nothing to sell")
  of seClosed:
    closeShopSession(s.shop)
    gView.bank[ShopPortraitSlot] = default(Texture)
  of seMoved, seNone:
    discard
  # Keep the persisted Qi Gem balance in step with the shop wallet
  # (Farmer.cs:854-855); saveNow serializes it from world.state.
  s.world.state.farmer.qiGems = s.shop.qiGems
  if event.kind == seBought and event.actions.len > 0:
    # ActionsOnPurchase (ShopMenu.cs:1406-1416). The pure interpreter owns the
    # rules; the host keeps the cues and any overflow stack.
    let results = runTriggerActions(s.world.state, s.content, event.actions)
    for entry in results:
      if entry.outcome != toOk:
        s.setStatus(s.status & "  [" & entry.action & ": " &
                    (if entry.message.len > 0: entry.message
                     else: $entry.outcome) & "]")
      for item in entry.pendingItems:
        if s.shop.page.held.isNone:
          s.shop.page.held = some(item)
        else:
          let leftover = s.shop.page.mergeHeld(item)
          if leftover.isSome:
            s.setStatus("No room for " & leftover.get.name)

proc clampCraftCursor*(s: Session) =
  ## Page grid (CraftingPage.cs:16-20): 40 cells per page, so the window top
  ## is always the page start and the cursor stays inside that page.
  if s.craftRecipes.len == 0:
    s.craftCursor = 0
    s.craftScroll = 0
    return
  s.craftCursor = max(0, min(s.craftCursor, s.craftRecipes.len - 1))
  s.craftScroll = craft_view.craftPageStart(s.craftCursor)

proc rebuildCraftList*(s: Session) =
  ## CraftingPage.GetRecipesToDisplay (CraftingPage.cs:110-123): walk
  ## Data/CraftingRecipes in data order and keep the keys present in
  ## Farmer.craftingRecipes. Readiness is cached per row because
  ## hasIngredients allocates a token table.
  s.craftRecipes.setLen(0)
  s.craftReady.setLen(0)
  for name in s.content.craftingRecipeOrder:
    if not s.world.state.farmer.knownRecipes.contains(name):
      continue
    if not s.content.craftingRecipes.hasKey(name):
      continue
    s.craftRecipes.add name
    s.craftReady.add hasIngredients(s.world.state.farmer.inventory,
                                   s.content.craftingRecipes[name], s.content,
                                   s.world.state.farmer.professions)
  s.clampCraftCursor()

proc openCraftMenu*(s: Session) =
  s.rebuildCraftList()
  if s.craftRecipes.len == 0:
    s.showActionNotice("No crafting recipes learned")
    return
  s.craftOpen = true
  s.craftCursor = 0
  s.craftScroll = 0
  s.clampCraftCursor()
  s.playSfx(sfxSelect)

proc closeCraftMenu*(s: Session) =
  s.craftOpen = false
  s.playSfx(sfxCancel)

proc progressQuests(s: Session, event: QuestEvent)

proc craftSelected*(s: Session) =
  ## CraftingPage.clickCraftingRecipe gamepad path (CraftingPage.cs:433-497):
  ## consume the ingredients, add the product straight to the inventory and
  ## play "coin". tryCraft stays atomic, so a full backpack refuses before
  ## anything is consumed (vanilla would hold the item on the cursor instead).
  let recipeName = s.craftRecipes[s.craftCursor]
  # Game1.random is the shared per-session stream on the PC (recreated each
  # morning, Game1.cs:7854-7865); the port's equivalent is the world stream.
  let (outcome, crafted) = tryCraft(s.world.state.farmer.inventory, recipeName,
                                    s.content.craftingRecipes, s.content,
                                    s.world.rng,
                                    s.world.state.farmer.professions)
  case outcome
  of craftOk:
    s.playSfx(sfxCoin)
    s.setStatus("Crafted " & (if crafted.isSome: crafted.get.name else: recipeName))
    if crafted.isSome:
      s.progressQuests(QuestEvent(kind: qeCrafted,
        itemId: crafted.get.itemId, category: crafted.get.category,
        count: crafted.get.stack))
  of craftMissingIngredients:
    s.playSfx(sfxCancel)
    s.setStatus("Missing ingredients")
  of craftInventoryFull:
    s.playSfx(sfxCancel)
    s.setStatus("Inventory full")
  of craftUnknownRecipe:
    s.playSfx(sfxCancel)
    s.setStatus("Recipe unavailable")
  s.rebuildCraftList()

proc tickCraftInput*(s: Session, up, down, use, prevSlot, nextSlot: bool,
                     left = false, right = false) =
  ## Grid navigation (CraftingPage.cs:16-20, 10x4 cells per page): the D-pad
  ## moves one cell, so left/right change the index by one and up/down by a
  ## row (10). L1/R1 flip a whole page (40). Cross crafts the highlighted
  ## recipe. The clock keeps running underneath, matching an open vanilla
  ## CraftingPage.
  if up:
    s.craftCursor -= craft_view.CraftColumns
    s.clampCraftCursor()
    s.playSfx(sfxSelect)
  elif down:
    s.craftCursor += craft_view.CraftColumns
    s.clampCraftCursor()
    s.playSfx(sfxSelect)
  if left:
    dec s.craftCursor
    s.clampCraftCursor()
    s.playSfx(sfxSelect)
  elif right:
    inc s.craftCursor
    s.clampCraftCursor()
    s.playSfx(sfxSelect)
  if prevSlot:
    s.craftCursor -= craft_view.CraftPageRecipes
    s.clampCraftCursor()
    s.playSfx(sfxSelect)
  elif nextSlot:
    s.craftCursor += craft_view.CraftPageRecipes
    s.clampCraftCursor()
    s.playSfx(sfxSelect)
  if use:
    s.craftSelected()

# --- cooking and fridge -----------------------------------------------------

proc rebuildCookRows*(s: Session) =
  ## Menu rows come from the loaded Data/CookingRecipes plus the farmer's
  ## learned set; readiness is cached because hasIngredients allocates.
  s.cookRows = buildCookRows(s.cooking,
                             s.world.state.farmer.knownCookingRecipes,
                             s.world.state.farmer.inventory, s.content,
                             s.world.state.fridge)
  s.cookPage.clampCursor(s.cookRows.len, 0)

proc openCookingMenu*(s: Session, mode = cookingRecipes) =
  ## Stove/Kitchen action opens the cooking page. The fridge tile opens its
  ## own ItemGrabMenu instead (FarmHouse.cs:696-703); the recipes here still
  ## see the fridge's ingredients as material containers.
  if mode == cookingRecipes and s.cooking.recipes.len == 0:
    s.showActionNotice("No cooking recipes loaded")
    return
  s.cookPage.open = true
  s.cookPage.mode = mode
  s.cookPage.cursor = 0
  s.cookPage.scroll = 0
  s.rebuildCookRows()
  s.playSfx(sfxSelect)

proc closeCookingMenu*(s: Session) =
  if not s.cookPage.returnHeld(s.world.state.farmer.inventory):
    s.cookPage.setNotice("Inventory full")
    s.playSfx(sfxCancel)
    return
  s.cookPage.open = false
  s.cookPage.notice = ""
  s.playSfx(sfxCancel)

proc cookSelected*(s: Session) =
  if s.cookRows.len == 0:
    return
  let row = s.cookRows[s.cookPage.cursor]
  if not row.known:
    s.cookPage.setNotice("Recipe not learned")
    s.playSfx(sfxCancel)
    return
  let (outcome, seasoningUsed) = cookRecipe(
    s.world.state.farmer.inventory, s.cookPage.held, row.name, s.cooking,
    s.world.state.farmer.knownCookingRecipes, s.content, s.world.rng,
    s.world.state.fridge)
  case outcome
  of cookOk:
    s.playSfx(sfxCoin)
    if seasoningUsed:
      s.cookPage.setNotice("Used seasoning: gold quality")
    else:
      s.cookPage.setNotice("Cooked " & row.name)
  of cookMissingIngredients:
    s.playSfx(sfxCancel)
    s.cookPage.setNotice("Missing ingredients")
  of cookHeldFull:
    s.playSfx(sfxCancel)
    s.cookPage.setNotice("Hands full")
  of cookNotKnown:
    s.playSfx(sfxCancel)
    s.cookPage.setNotice("Recipe not learned")
  of cookUnknownRecipe:
    s.playSfx(sfxCancel)
    s.cookPage.setNotice("Recipe unavailable")
  s.rebuildCookRows()

proc fridgeSelected*(s: Session) =
  if fridgeTake(s.world.state.fridge, s.world.state.farmer.inventory,
                s.cookPage.cursor):
    s.playSfx(sfxPickup)
    s.cookPage.setNotice("Took from fridge")
  else:
    s.playSfx(sfxCancel)
    s.cookPage.setNotice("Inventory full")
  s.rebuildCookRows()

proc putAwayHeld*(s: Session) =
  ## Gamepad crafting page returns the held dish to the bag automatically
  ## (CraftingPage.cs:499-503); Square is the explicit button here.
  if s.cookPage.held.isNone:
    return
  if s.world.state.farmer.inventory.add(s.cookPage.held.get) == 0:
    s.cookPage.held = none(ItemStack)
    s.playSfx(sfxCoin)
  else:
    s.cookPage.setNotice("Inventory full")
    s.playSfx(sfxCancel)

proc tickCookingInput*(s: Session, up, down, use, secondary,
                       prevSlot, nextSlot, cancel: bool) =
  ## One input sample for the cooking page. Circle closes (returning the held
  ## dish), Cross cooks and Square puts the held dish away. The fridge is its
  ## own ItemGrabMenu now, so L1/R1 no longer switch pages here.
  s.cookPage.tickNotice()
  if cancel:
    s.closeCookingMenu()
    return
  if up:
    s.cookPage.moveCursor(-1, s.cookRows.len, 0)
    s.playSfx(sfxSelect)
  elif down:
    s.cookPage.moveCursor(1, s.cookRows.len, 0)
    s.playSfx(sfxSelect)
  if use:
    s.cookSelected()
  elif secondary:
    s.putAwayHeld()

# --- machine interaction ----------------------------------------------------

proc hydrateMachineHeld*(s: Session, index: int) =
  ## The sim's outputItem() intentionally carries only the local item id
  ## (sim/machines.outputItem); Data/Objects fields such as the name are applied
  ## by the caller, exactly like crops/shop/crafting do. Without this the
  ## prompt and the collected stack would show "(O)334" instead of "Copper Bar".
  if index < 0 or index >= s.world.state.machines.len:
    return
  if s.world.state.machines[index].heldObject.isNone:
    return
  var item = s.world.state.machines[index].heldObject.get
  if item.name.len > 0:
    return
  if s.content.objects.hasKey(item.itemId):
    item.applyObjectData(s.content.objects[item.itemId])
    s.world.state.machines[index].heldObject = some(item)

proc consumeSelectedItems*(s: Session, count: int) =
  if count <= 0:
    return
  let index = s.world.selectedSlot
  if index < 0 or index >= s.world.state.farmer.inventory.slots.len:
    return
  if s.world.state.farmer.inventory.slots[index].isNone:
    return
  var item = s.world.state.farmer.inventory.slots[index].get
  item.stack -= count
  if item.stack <= 0:
    s.world.state.farmer.inventory.slots[index] = none(ItemStack)
  else:
    s.world.state.farmer.inventory.slots[index] = some(item)

proc tryEatSelected*(s: Session): bool =
  ## The use button on a held edible item. Vanilla resolves map actions first
  ## and then opens the Eat question dialogue (Game1.cs:11456-11474); the port
  ## eats immediately because it has no modal question for this yet. Returns
  ## true when the press was consumed (eaten or refused), false when the item
  ## is not edible and the normal tool/harvest path must run.
  let selected = s.world.selectedItem
  if selected.isNone:
    return false
  var item = selected.get
  var isDrink = false
  var foodBuffs: seq[FoodBuffData] = @[]
  if s.content.objects.hasKey(item.itemId):
    let data = s.content.objects[item.itemId]
    isDrink = data.isDrink
    foodBuffs = data.buffs
    if item.name.len == 0:
      item.applyObjectData(data)
  # Data/Buffs seeds named buffs (tipsy, oil of garlic, squid ink ravioli).
  # durationRoll keeps its 0 default: only the slimed debuff has a duration
  # range and it comes from slime contact, never from a consumable.
  let outcome = eatFood(item, s.world.state.farmer, foodBuffs, isDrink,
                        s.content.buffs)
  case outcome.status
  of eatOk:
    s.consumeSelectedItems(1)
    s.playSfx(sfxSelect)
    # Data/Buffs ActionsOnApply (e.g. Statue of Blessings' IncrementStat). The
    # pure trigger_actions module runs the verbs it owns and reports the rest.
    if outcome.appliedActions.len > 0:
      for entry in runTriggerActions(s.world.state, s.content,
                                     outcome.appliedActions):
        if entry.outcome != toOk:
          platformLog(("unhandled buff action: " & entry.action & ": " &
                       entry.message).cstring)
    let verb = if isDrink: "Drank " else: "Ate "
    s.setStatus(verb & item.name)
    true
  of eatFull:
    s.setStatus("You are full")
    s.playSfx(sfxCancel)
    true
  of eatQuenched:
    s.setStatus("You are quenched")
    s.playSfx(sfxCancel)
    true
  of eatNotEdible:
    false

proc machineContext*(s: Session): MachineContext =
  ## The world facts sim/machines resolves outputs against. The tables come
  ## from the loaded Data assets; features the session does not model keep the
  ## neutral default (no nearby flower, no trees, no geode table, ...).
  var harvestToSeed = initTable[string, string]()
  for seedId, crop in s.content.crops:
    if crop.harvestItemId.len > 0 and
       not harvestToSeed.hasKey(crop.harvestItemId):
      harvestToSeed[crop.harvestItemId] = seedId
  var objectNames = initTable[string, string]()
  var objectPrices = initTable[string, int]()
  for id, data in s.content.objects:
    objectNames[id] = data.name
    objectPrices[id] = data.price
  MachineContext(
    rng: s.world.rng,
    timeOfDay: gClock.timeOfDay,
    harvestToSeed: harvestToSeed,
    isRaining: s.world.state.isRaining,
    inventory: s.world.state.farmer.inventory,
    objectNames: objectNames,
    objectPrices: objectPrices)

proc machineUxContext*(s: Session, index: int): MachineUxContext =
  s.hydrateMachineHeld(index)
  MachineUxContext(
    machine: s.world.state.machines[index],
    rules: s.machineRules,
    inventory: s.world.state.farmer.inventory,
    held: s.world.selectedItem,
    invalidMessage: "")

proc applyMachineUxEvent*(s: Session, index: int, event: MachineUxEvent): string =
  ## Apply a flow action to the sim. Returns a refusal notice from the
  ## canonical ui/ux_machine text mapping when a post-probe mutation fails
  ## (the flow already re-probed, so this is a stale-snapshot guard). ps3_main
  ## owns no machine strings; machineStatusNotice is the single source.
  result = ""
  if index < 0 or index >= s.world.state.machines.len:
    return
  case event.action
  of machineUxLoad:
    let held = s.world.selectedItem
    if held.isNone:
      return
    var context = s.machineContext()
    let load = loadIntoMachine(s.world.state.machines[index], held.get,
                               s.machineRules, context)
    s.world.rng = context.rng
    if load.status == machineUseSuccess:
      s.consumeSelectedItems(event.itemCount)
      # PlaceInMachine reduces AdditionalConsumedItems (:2496-2502) and
      # MachineDataUtility.UpdateStats increments the load stats (:295-312).
      consumeAdditionalItems(s.world.state.farmer.inventory,
                             s.machineRules.machineFlags(
                               s.world.state.machines[index].kind))
      for stat in load.stats:
        s.world.state.farmer.playerStats[stat] =
          s.world.state.farmer.playerStats.getOrDefault(stat) + 1
    else:
      result = machineStatusNotice(load.status,
        requiredCount = event.itemCount,
        itemName = held.get.name,
        machineName = s.world.state.machines[index].name)
  of machineUxCollect:
    # Hydrate before moving the stack: collectMachineOutput copies heldObject
    # into the inventory verbatim.
    s.hydrateMachineHeld(index)
    let collected = collectMachineOutput(s.world.state.machines[index],
                                         s.world.state.farmer.inventory,
                                         s.machineRules.machineFlags(
                                           s.world.state.machines[index].kind))
    if collected.status != machineUseSuccess:
      result = machineStatusNotice(collected.status,
        machineName = s.world.state.machines[index].name)
    else:
      for stat in collected.stats:
        s.world.state.farmer.playerStats[stat] =
          s.world.state.farmer.playerStats.getOrDefault(stat) +
          collected.item.get.stack
  of machineUxDismiss, machineUxNothing:
    discard

proc tickMachineInteraction*(s: Session, use, cancel: bool): bool =
  ## One sample of the pure ux_machine flow for the machine in front. Returns
  ## true when the press/modal was consumed and the caller must not fall
  ## through to tool use or the world. A passive prompt, processing timer and
  ## empty/no-held press return false so the tool path still runs.
  var index = -1
  if gLocation == locationFarm:
    let target = frontTile(int(s.world.state.farmer.positionX),
                           int(s.world.state.farmer.positionY), movement.facing(s.world))
    index = s.world.state.machineIndexAt(target.x, target.y)
  if index != s.machineFocus:
    s.machineFocus = index
    machineUxDismiss(s.machineUx)
    if index >= 0:
      machineUxBegin(s.machineUx)
    s.machinePrompt = ""
  if index < 0:
    return false
  let confirmMode = s.machineUx.mode == machineUxConfirm
  let event = machineUxStep(s.machineUx, s.machineUxContext(index),
                            MachineUxInput(confirm: use,
                                           cancel: cancel and confirmMode))
  let actionNotice = s.applyMachineUxEvent(index, event)
  # The flow's notice and the stale-mutation fallback both come from
  # ui/ux_machine's machineStatusNotice; otherwise rebuild from the post-action
  # machine so a load/collect immediately shows the new state.
  s.machinePrompt =
    if actionNotice.len > 0: actionNotice
    elif event.notice.len > 0: event.notice
    else: machineUxPrompt(s.machineUx, s.machineUxContext(index))
  confirmMode or event.consumed

# --- map actions, warps and NPC collision -----------------------------------

proc npcTilePassable*(s: Session, tx, ty: int): bool =
  ## Passability predicate handed to the NPC pathfinder. Mirrors vanilla's
  ## isPositionImpassableForNPCSchedule (PathFindController.cs:513-536)
  ## through map.tilePassableForNpcSchedule, then blocks the location's warp
  ## source tiles the same way vanilla walks loc.warps (:531-534). The
  ## NPC-vs-NPC test stays out: two characters sharing a tile is tolerated
  ## here because schedules are authored so Town NPCs never collide, and
  ## blocking each other would deadlock routes that only exist for one frame.
  if not (tx >= 0 and ty >= 0 and tx < s.world.map.width and
          ty < s.world.map.height and
          s.world.map.tilePassableForNpcSchedule(tx, ty)):
    return false
  let warps = gWarps[gLocation]
  for warp in warps:
    if warp.sourceX == tx and warp.sourceY == ty:
      return false
  true

proc npcTerrainBonus*(s: Session, tx, ty: int): int =
  ## getPreferenceValueForTerrainType for the live map
  ## (PathFindController.cs:539-548): Stone -7, Wood -4, Dirt -2, Grass -1.
  s.world.map.scheduleTerrainBonus(tx, ty)

proc tryBuildingDoor*(s: Session, targetX, targetY: int): bool =
  ## Building.checkAction human door (Building.cs:947-963): standing on the
  ## door tile enters the interior at its first warp minus one row. The port
  ## stores building doors relative-to-tile in BuildingState from saves but
  ## absolute when placed; the BuildingData relative point + tile is correct
  ## for both, so it is read from the blueprint.
  for buildingIndex, building in s.world.state.buildings:
    if building.daysOfConstructionLeft > 0:
      continue
    if not s.content.buildings.hasKey(building.buildingType):
      continue
    let data = s.content.buildings[building.buildingType]
    if data.humanDoorX < 0:
      continue
    let doorX = building.tileX + data.humanDoorX
    let doorY = building.tileY + data.humanDoorY
    if targetX != doorX or targetY != doorY:
      continue
    let indoorsName =
      if building.indoorsName.len > 0: building.indoorsName
      else: data.indoorMap
    # GreenhouseBuilding.OnUseHumanDoor (GreenhouseBuilding.cs:42-51): the
    # ruined greenhouse only opens after the Community Center pantry.
    if building.buildingType == "Greenhouse" and
       not s.world.greenhouseUnlocked():
      let message = resolveLocalizedText(
        "[LocalizedText Strings\\Locations:Farm_GreenhouseRuins]",
        s.content.strings)
      s.showActionNotice(
        if message.startsWith("[LocalizedText"): "The greenhouse is in ruins."
        else: message)
      return true
    let destination = locationFromName(indoorsName)
    if destination.isNone:
      hostLog("building door: interior not ported: " & indoorsName)
      return true
    ensureLocationMap(destination.get)
    let arrival = warps.interiorDoorArrival(gMaps[destination.get])
    if arrival.isNone:
      return true
    gInteriorDoorX = doorX
    gInteriorDoorY = doorY + 1
    s.animalBuilding = buildingIndex
    s.animalAtlasBound = false
    # AnimalHouse.resetSharedState -> resetPositionsOfAllAnimals
    # (AnimalHouse.cs:181-187) when the interior is entered. The shared
    # Coop/Barn map is the one just resolved; the RNG is the port's own
    # entry-time stream because setRandomPosition's body is not in the dump.
    let interiorMap = gMaps[destination.get]
    var positionRng = createRandom(float(s.world.state.daysPlayed),
                                   float(buildingIndex))
    s.world.state.buildings[buildingIndex].resetPositionsOfAllAnimals(
      positionRng,
      proc(tx, ty: int): bool =
        interiorMap.isTileOnMap(tx, ty) and interiorMap.isTilePassable(tx, ty),
      interiorMap.width, interiorMap.height)
    beginWarp(destination.get, arrival.get.x, arrival.get.y, sfxDoorOpen)
    return true
  false

proc openAnimalQueryMenu*(s: Session, buildingIndex, animalIndex: int)
proc setMessage*(s: Session, message: string)
proc loadFarmAnimals(s: Session)
proc consumeSelectedItem(s: Session): Option[ItemStack]

proc consumeHayItem(s: Session): bool =
  ## Takes one (O)178 from the selected slot, the ActiveObject branch of
  ## AnimalHouse.checkAction (AnimalHouse.cs:64-82).
  let index = s.world.selectedSlot
  if index < 0 or index >= s.world.state.farmer.inventory.slots.len:
    return false
  let slot = s.world.state.farmer.inventory.slots[index]
  if slot.isNone or slot.get.itemId != "178":
    return false
  var item = slot.get
  dec item.stack
  if item.stack <= 0:
    s.world.state.farmer.inventory.slots[index] = none(ItemStack)
  else:
    s.world.state.farmer.inventory.slots[index] = some(item)
  true

proc giveAnimalProduce(s: Session, itemId: string, quality: int): bool =
  if itemId.len == 0:
    return false
  let leftover = s.world.state.farmer.inventory.add(
    initItemStack("Object", itemId, 1, quality))
  leftover == 0

proc tryHusbandryAction*(s: Session, tileX, tileY: int): bool =
  ## In a Coop/Barn interior: hay on a Trough, the animal door, produce and
  ## petting. Only the building whose human door was used is touched; the
  ## shared Coop/Barn map does not identify the house by itself.
  if not locationDef(gLocation).buildingInterior:
    return false
  if s.animalBuilding < 0 or s.animalBuilding >= s.world.state.buildings.len:
    return false
  s.loadFarmAnimals()
  var building = addr s.world.state.buildings[s.animalBuilding]
  if s.world.map.properties.hasKey("AutoFeed"):
    building[].autoFeed = true
  # Milk Pail / Shears (MilkPail.cs:51-140, Shears.cs:78-117): a held harvest
  # tool acts on the animal in the 64x64 tool rect before petting or produce
  # collection. HarvestTool and DaysToMature come from Data/FarmAnimals.
  let held = s.world.selectedItem
  if held.isSome and (held.get.itemType == "MilkPail" or
                      held.get.itemId.endsWith("MilkPail") or
                      held.get.itemType == "Shears" or
                      held.get.itemId.endsWith("Shears")):
    let toolName =
      if held.get.itemType == "MilkPail" or held.get.itemId.endsWith("MilkPail"):
        MilkPailName
      else:
        ShearsName
    var harvestTools = initTable[AnimalKind, string]()
    var daysToMature = initTable[AnimalKind, int]()
    for kind in AnimalKind:
      let row = s.farmAnimals.getOrDefault(kind.typeName)
      harvestTools[kind] = row.harvestTool
      daysToMature[kind] = row.daysToMature
    let animalIndex = building[].bestHarvestableAnimal(
      tileX, tileY, toolName, harvestTools, daysToMature)
    if animalIndex < 0:
      return false
    let animal = building[].animals[animalIndex]
    let canAccept = s.world.state.farmer.inventory.canAddAll(
      [initItemStack("Object", animal.currentProduce, 1, animal.produceQuality)])
    let harvest = building[].useAnimalTool(tileX, tileY, toolName, harvestTools,
                                       daysToMature, canAccept)
    s.world.state.farmer.stamina =
      max(0, s.world.state.farmer.stamina - harvest.staminaCost)
    case harvest.kind
    of atoHarvested:
      let leftover = s.world.state.farmer.inventory.add(
        initItemStack("Object", harvest.itemId, harvest.stack, harvest.quality))
      if leftover == 0:
        s.setMessage("Collected " & harvest.itemId)
        # beginUsing plays the tool cue before DoFunction's coin: "Milking"
        # for the pail (MilkPail.cs:46), "scissors" for the shears
        # (Shears.cs:51).
        s.playSfx(if toolName == MilkPailName: sfxMilking else: sfxScissors)
        s.playSfx(sfxCoin)
      else:
        s.setMessage("Inventory full")
    of atoInventoryFull:
      s.setMessage("Inventory full")
    of atoWrongTool, atoBaby, atoNoProduce:
      s.setMessage(harvest.message)
    of atoNothing:
      return false
    return true
  let trough = s.world.map.effectiveTileProperty(
    "Back", tileX, tileY, "Trough").len > 0
  let animalDoor = s.world.map.effectiveTileProperty(
    "Back", tileX, tileY, "AnimalDoor").len > 0 or
    s.world.map.effectiveTileProperty(
      "Buildings", tileX, tileY, "AnimalDoor").len > 0
  if trough:
    let held = s.world.selectedItem
    let holdingHay = held.isSome and held.get.itemId == "178"
    if building[].placeHayAt(onTrough = true,
                             holdingHay = holdingHay).kind == hkHay:
      discard s.consumeHayItem()
      s.setMessage("Hay placed in the trough")
      return true
  if animalDoor:
    discard building[].toggleAnimalDoor()
    s.setMessage(if building[].animalDoorOpen: "Animal door open"
                 else: "Animal door closed")
    return true
  let collected = building[].collectAt(tileX, tileY)
  if collected.kind in {hkCollect, hkFloor}:
    if s.giveAnimalProduce(collected.itemId, collected.quality):
      s.setMessage("Collected " & collected.itemId)
    else:
      s.setMessage("Inventory full")
    return true
  let animalIndex = building[].animalAt(tileX, tileY)
  let drain =
    if animalIndex >= 0:
      s.farmAnimals.getOrDefault(
        building[].animals[animalIndex].kind.typeName).happinessDrain
    else: 0
  let petted = building[].petAt(tileX, tileY, gClock.timeOfDay, drain,
                                s.world.state.farmer.professions)
  case petted.kind
  of hkPet:
    s.setMessage("Friendship +" & $petted.friendshipGain)
    return true
  of hkPetAsleep:
    s.setMessage("The animal is trying to sleep")
    return true
  of hkInfo:
    s.openAnimalQueryMenu(s.animalBuilding, petted.animalIndex)
    return true
  else:
    return false

proc pondAtTile(s: Session, tileX, tileY: int): int =
  ## Index of the Fish Pond occupying a tile, -1 otherwise.
  for i, building in s.world.state.buildings:
    if "Fish Pond" notin building.buildingType and
       "FishPond" notin building.buildingType:
      continue
    if tileX >= building.tileX and
       tileX < building.tileX + building.tilesWide and
       tileY >= building.tileY and
       tileY < building.tileY + building.tilesHigh:
      return i
  -1

proc pondContext(s: Session, building: BuildingState): PondContext =
  PondContext(daysPlayed: uint32(s.world.state.daysPlayed),
              uniqueIdForThisGame: s.world.state.uniqueIdForThisGame,
              tileX: building.tileX, tileY: building.tileY)

proc tryFishPondAction*(s: Session, tileX, tileY: int): bool =
  ## FishPond.doAction (FishPond.cs:288-400): harvest produce, deliver the
  ## requested item, add a fish, or open PondQueryMenu. Signs, the golden
  ## cracker animation and the throw animation are presentation and not
  ## handled here.
  let index = s.pondAtTile(tileX, tileY)
  if index < 0:
    return false
  var building = s.world.state.buildings[index]
  if building.daysOfConstructionLeft > 0:
    return false
  var pond = building.toPondState()
  let data = pondDataFor(s.fishPondData, pond.fishType)
  if pond.fishCount > 0 and pond.maxOccupants == 0:
    pond.updateMaximumOccupancy(data)
  # Harvested output goes to the inventory, with vanilla's fishing XP
  # (FishPond.cs:307-325).
  if pond.outputItemId.len > 0:
    let item = initItemStack("Object", pond.outputItemId,
                             max(1, pond.outputItemCount))
    let leftover = s.world.state.farmer.inventory.add(item)
    if leftover > 0:
      s.setMessage("Inventory full")
      return true
    discard s.world.state.farmer.gainExperience(skFishing,
                                                harvestExperience(0))
    pond.outputItemId = ""
    pond.outputItemCount = 0
    building.applyPondState(pond)
    s.world.state.buildings[index] = building
    s.playSfx(sfxCoin)
    s.setMessage("Collected " & item.itemId)
    return true
  let ctx = s.pondContext(building)
  let held = s.world.selectedItem
  # Deliver the needed item (FishPond.cs:326-372).
  if held.isSome and pond.hasUnresolvedNeeds(data, ctx):
    let feed = pond.feedNeededItem(data, ctx, held.get.itemId,
                                  seed = s.tickCount)
    if feed != pfrNone:
      discard s.consumeSelectedItem()
      if feed == pfrResolved:
        s.playSfx(sfxSelect)
        s.setMessage("Pond request complete")
      else:
        s.setMessage("Pond still needs " & $max(1, pond.neededItemCount))
      building.applyPondState(pond)
      s.world.state.buildings[index] = building
      return true
  # Add a fish (FishPond.cs:373-400). Category -4 is fish; 393/397 are the
  # coral/seaweed special cases the decompilation accepts.
  if held.isSome and (held.get.category == -4 or
                      held.get.itemId in ["393", "397"]):
    if pond.fishType.len > 0 and held.get.itemId != pond.fishType:
      s.setMessage("That is not the pond's fish type")
      return true
    if pond.fishCount >= pond.maxOccupants and pond.fishCount > 0:
      s.setMessage("The pond is full")
      return true
    if pond.fishCount == 0 and
       not isLegalFishForPonds(s.fishPondData, held.get.itemId):
      # Without the extracted Data/FishPondData table every fish is legal;
      # with it, context-tag matching is the content gate.
      if s.fishPondData.len > 0:
        s.setMessage("That fish cannot live in a pond")
        return true
    let item = held.get
    discard s.consumeSelectedItem()
    discard pond.addFish(item.itemId, data)
    building.applyPondState(pond)
    s.world.state.buildings[index] = building
    s.setMessage("Added " & item.itemId & " to the pond")
    return true
  # Otherwise right-click opens the query menu (FishPond.cs:390-398).
  if pond.fishType.len > 0:
    s.pondQuery = openPondQuery(index, pond.nettingStyle)
    s.playSfx(sfxSelect)
  else:
    s.setMessage("The pond has no fish")
  true

proc trySlimeHutchAction*(s: Session, tileX, tileY: int): bool =
  ## Slime Hutch interior interactions (SlimeHutch.cs:151-158,
  ## Object.cs:4273-4316). The hutch is not an AnimalHouse, so it has its own
  ## path: a watering can fills the trough column (16, 6..9), and a slime ball
  ## on the tile breaks into Slime/Petrified Slime.
  if gLocation != locationSlimeHutch:
    return false
  if s.animalBuilding < 0 or s.animalBuilding >= s.world.state.buildings.len:
    return false
  var building = addr s.world.state.buildings[s.animalBuilding]
  let held = s.world.selectedItem
  if held.isSome and held.get.itemType == "WateringCan":
    var hutch = hutchFromBuilding(building[])
    if hutch.waterWithCan(tileX, tileY):
      hutch.writeBack(building[])
      s.setMessage("Filled the water trough")
      s.playSfx(sfxWater)
      return true
  if collectSlimeBall(building[].slimeBalls, tileX, tileY):
    let harvest = harvestSlimeBall(s.world.state.daysPlayed,
      int64(s.world.state.uniqueIdForThisGame), tileX, tileY)
    if harvest.slimeCount > 0:
      discard s.world.state.farmer.inventory.add(
        initItemStack("Object", "766", harvest.slimeCount))
    for _ in 0 ..< harvest.petrifiedSlimeCount:
      discard s.world.state.farmer.inventory.add(
        initItemStack("Object", "557", 1))
    s.setMessage("Collected slime")
    s.playSfx(sfxSlimeDead)
    return true
  false

proc tryIslandInteraction*(s: Session, tx, ty: int): bool =
  ## Ginger Island tiles resolved by location code rather than the generic
  ## Action parser.
  let mapFile = locationDef(gLocation).mapFile
  if not isIslandMapFile(mapFile):
    return false
  # IslandLocation.checkForBuriedItem/diggable override (IslandLocation.cs:
  # 66-73, :298-307): a buried-nut tile drops (O)73, and Farmer.receiveItem
  # turns that into foundWalnut (Farmer.cs:4938-4942). The port requires the
  # hoe and collects the walnut directly.
  if buriedNutAt(mapFile, tx, ty):
    let item = s.world.selectedItem
    if item.isSome and item.get.itemType == "Hoe":
      let key = buriedNutKey(mapFile, tx, ty)
      if key.len > 0 and key notin s.world.state.island.foundBuriedNuts:
        s.world.state.island.foundBuriedNuts.incl key
        discard s.world.state.island.markCollectedNut("Buried_" & key)
        if s.world.state.island.addWalnuts(1):
          s.showActionNotice("Golden walnut! " &
            $s.world.state.island.goldenWalnutsFound & "/130")
          s.playSfx(sfxCoin)
        return true
  # Gem-bird pedestals (IslandShrine.cs:48-143). The pedestal wants the gem of
  # the bird assigned to its location; four matches finish the shrine.
  if gLocation == locationIslandShrine:
    for index, pedestal in ShrinePedestals:
      if tx != pedestal.x or ty != pedestal.y:
        continue
      if s.shrinePedestalsPlaced[index]:
        s.showActionNotice("This pedestal already holds its gem.")
        return true
      let held = s.world.selectedItem
      if held.isNone:
        s.showActionNotice("The pedestal waits for a gem.")
        return true
      let expected = shrinePedestalItem(pedestal.location,
                                        s.world.state.uniqueIdForThisGame)
      if held.get.itemId != expected and
         held.get.itemId != "(O)" & expected:
        s.showActionNotice("The gem does not fit this pedestal.")
        return true
      s.consumeSelectedItems(1)
      s.shrinePedestalsPlaced[index] = true
      var placed = 0
      for value in s.shrinePedestalsPlaced:
        if value: inc placed
      if placed >= 4:
        let reward = s.world.state.islandProgress.solveShrine(
          s.world.state.island, placed)
        s.showActionNotice("The shrine awakens! +" & $reward & " walnuts")
        s.playSfx(sfxCoin)
      else:
        s.showActionNotice("The gem settles into the pedestal (" &
                           $placed & "/4).")
      return true
  false

proc tryReturnScepter*(s: Session): bool =
  ## Wand.DoFunction (Wand.cs:26-84): the Return Scepter warps to the Farm's
  ## FarmHouse front-door spot after its fade. The port starts the same black
  ## fade through the location layer. Guarded by bathing clothes / bridge
  ## (Wand.cs:35); the port has neither state yet, so both are false.
  let held = s.world.selectedItem
  if held.isNone:
    return false
  let item = held.get
  if not (item.itemType == "Wand" or item.itemId.endsWith("ReturnScepter")):
    return false
  if not canUseWand(bathingClothes = false, onBridge = false):
    return false
  let destination = wandDestination(s.world)
  if destination.isNone:
    return false
  beginWarp(locationFarm, destination.get.x, destination.get.y, sfxBigSelect)
  true

proc tryPanAction*(s: Session, tileX, tileY: int): bool =
  ## Pan.DoFunction (Pan.cs:64-100): a held Pan over the ore pan point yields
  ## loot, clears the point and may spawn the next one. The port keeps the
  ## point in Session because GameLocation.orePanPoint is runtime state.
  let held = s.world.selectedItem
  if held.isNone or not (held.get.itemType == "Pan" or
                         held.get.itemId.endsWith("Pan")):
    return false
  if s.orePanPoint.isNone:
    return false
  let spot = s.orePanPoint.get
  if not panSpotInReach(spot.x, spot.y, tileX, tileY):
    return false
  inc s.timesPanned
  # Pan.cs:145 increments the saved stat before seeding the loot RNG with it
  # (:146). syncStats rewrites only keys already in <stats><Values>, so a save
  # that never panned keeps its DOM untouched.
  s.world.state.farmer.playerStats["TimesPanned"] = s.timesPanned
  var rng = createRandom(1.0)
  let loot = panLoot(spot.x, spot.y, s.world.state.daysPlayed, s.timesPanned,
                     s.world.state.farmer.luckLevel, effectiveDailyLuck(s.world.state),
                     upgradeLevel = 1, rng = rng)
  for item in loot.items:
    discard s.world.state.farmer.inventory.add(item)
  if loot.miningXp > 0:
    discard s.world.state.farmer.gainExperience(skMining, loot.miningXp)
  if loot.foragingXp > 0:
    discard s.world.state.farmer.gainExperience(skForaging, loot.foragingXp)
  s.orePanPoint = none(tuple[x, y: int])
  s.setMessage("Panned " & $loot.items.len & " item(s)")
  s.playSfx(sfxCoin)
  true

# The station glue lives with the Forge/Tailoring overlay further down; the
# map-action dispatch above it needs these two entry points.
proc loadForgeData(s: Session)
proc openAnimalShopMenu*(s: Session)
proc openAnimalShopCounter*(s: Session, counterX = -1, counterY = -1)
proc openForgeStation*(s: Session, kind: ForgeStationKind)
proc refreshSpecialOrderBoard(s: Session)
# Forward declarations: the Caldera tile hook (tryMapAction) opens the forge
# and grants items, both implemented further down with the menu/ inventory code.
proc addItemToInventory(s: Session, item: ItemStack): bool
proc grandpaCandlesNow*(s: Session): int
proc cinemaTodayMovieId(s: Session): string
proc cinemaTheaterBuilt(s: Session): GameDate
proc cinemaMovieTitle(s: Session, id: string): string
# Wave 15 map actions (minecarts, raccoon stump) use the inventory helpers that
# live with the menu code further down.
proc countItemId(inventory: Inventory, itemId: string): int
proc consumeItemId(inventory: var Inventory, itemId: string,
                   count: int): int

proc openCraneGame*(s: Session) =
  ## CraneGame entry (MovieTheater.cs:1897-1925): 500g, then the minigame.
  if s.craneActive:
    return
  if not canPlay(s.world.state.farmer.money):
    s.cinemaMenu.openCinemaMenu()
    s.cinemaMenu.setNotice("The crane costs " & $CraneCostGc & "g.")
    return
  s.world.state.farmer.money -= CraneCostGc
  let movie = s.cinemaData.movieData(s.cinemaVisit.movieId)
  s.craneGame = initCraneGame(
    createRandom(float(s.world.state.uniqueIdForThisGame),
                 float(cinemaTotalDays(s.world.state.date)), 7.0),
    movie, s.cinemaVisit.movieId)
  s.craneActive = true
  s.cinemaMenu.openCinemaMenu()

proc craneTick(s: Session, left, right, use, back: bool): bool =
  ## Pad handling for the crane round. Kept in the panel: it is a modal
  ## overlay like the museum, not a world location.
  if not s.craneActive:
    return false
  if back:
    s.craneActive = false
    s.cinemaMenu.closeCinemaMenu()
    return true
  if left:
    moveClaw(s.craneGame, -1)
  elif right:
    moveClaw(s.craneGame, 1)
  if use:
    if s.craneGame.phase == cpIdle:
      dropClaw(s.craneGame)
    else:
      tickCrane(s.craneGame)
  elif s.craneGame.phase notin {cpIdle, cpDone}:
    tickCrane(s.craneGame)
  if s.craneGame.isDone():
    for itemId in s.craneGame.wonItemIds():
      discard s.world.state.farmer.inventory.add(
        ItemStack(itemId: itemId, stack: 1))
    s.craneGame.phase = cpIdle
    s.craneGame.won.setLen(0)
  true
proc grandpaNoteBody(): string =
  ## Strings\Locations:Farm_GrandpaNote is not in the dumped string table, so
  ## this is a short fallback with the same @ player-name token the letter
  ## viewer already substitutes. The shrine flow around it is faithful.
  "My dear @...^It's been many years since you came to the valley.^" &
  "I left you this old farm, and I hope it has treated you well.^" &
  "When you are ready, come to my shrine. I would like to see how you have grown.^" &
  "-- Grandpa"

proc hasPerfectionStatue(s: Session): bool =
  ## Utility.doesItemExistAnywhere("(BC)160") reduced to the farmer's
  ## inventory (chest/building storage is not searched yet).
  let farmer = s.world.state.farmer
  if "grandpaPerfect" in farmer.mail.received:
    return true
  for slot in farmer.inventory.slots:
    if slot.isSome and slot.get.itemId == "160":
      return true

proc tryGrandpaShrine*(s: Session, tx, ty: int): bool =
  ## Farm.checkAction's shrine branch (Farm.cs:948-1001). Runs before the
  ## ordinary Buildings.Action lookup, like the vanilla override.
  if s.world.map.name != "Farm":
    return false
  let shrine = parseGrandpaShrinePosition(
    s.world.map.properties.getOrDefault("GrandpaShrineLocation", ""))
  if not isGrandpaShrineTile(tx, ty, shrine.x, shrine.y):
    return false
  if not s.world.state.farm.hasSeenGrandpaNote:
    if "hasSeenGrandpaNote" notin s.world.state.farmer.mail.received:
      s.world.state.farmer.mail.received.add "hasSeenGrandpaNote"
    s.world.state.farm.hasSeenGrandpaNote = true
    s.letterView.openLetter("Farm_GrandpaNote", grandpaNoteBody(),
                            s.world.state.farmer.name)
    return true
  let year = s.world.state.date.year
  if year >= 3 and s.world.state.farm.grandpaScore > 0 and
     s.world.state.farm.grandpaScore < 4:
    let selected = s.world.selectedItem()
    let holdingDiamond = selected.isSome and selected.get.itemType == "Object" and
                         selected.get.itemId == "72"
    if holdingDiamond:
      discard s.consumeSelectedItem()
      s.playSfx(sfxStoneStep)
      # requestGrandpaReevaluation (Farm.cs:906-914) queues the replay through
      # the two event ids; the event system may also run them.
      s.world.state.farmer.eventsSeen.excl "558292"
      s.world.state.farmer.eventsSeen.incl "321777"
      let candles = s.grandpaCandlesNow()
      s.world.state.farm.grandpaScore = candles
      s.showActionNotice("You place the diamond on the shrine. " &
        $candles & " candle" & (if candles == 1: "" else: "s") & " light up.")
      return true
    s.showActionNotice(
      "There is a diamond-shaped slot in the shrine.")
    return true
  if s.world.state.farm.grandpaScore >= 4 and not s.hasPerfectionStatue():
    if s.addItemToInventory(initItemStack("BigCraftable", "160", 1)):
      s.world.state.farmer.mail.received.add "grandpaPerfect"
      s.showActionNotice("You received the Statue Of Perfection.")
    else:
      s.showActionNotice("Your inventory is full.")
    return true
  if s.world.state.farm.grandpaScore == 0 and year >= 3:
    s.world.state.farmer.eventsSeen.excl "558292"
    s.world.state.farmer.eventsSeen.incl "321777"
    let candles = s.grandpaCandlesNow()
    s.world.state.farm.grandpaScore = candles
    s.showActionNotice("Grandpa's spirit stirs. " & $candles &
      " candle" & (if candles == 1: "" else: "s") & " light up.")
    return true
  false

proc tileOnSheet(map: GameMap, layer: string, x, y: int,
                 sheetId: string): TileRef =
  ## The tile at (x,y) on `layer`, but only when it comes from the named
  ## tilesheet. Vanilla's getTileIndexAt(tile, layer, sheet) matches on sheet
  ## id, so a bare tile index is not enough.
  let tile = map.tileAt(layer, x, y)
  if not tile.present or tile.sheet < 0 or tile.sheet >= map.tileSheets.len:
    return TileRef()
  if map.tileSheets[tile.sheet].id != sheetId:
    return TileRef()
  tile

proc openShopConfirm(s: Session, kind: ShopConfirmKind, key, fallback: string)

proc tryNightMarketTileAction*(s: Session, x, y: int): bool =
  ## Tile-index interactions of the Night Market content that are not Action
  ## properties: the Submarine's controls (Submarine.cs:88-108), the mermaid's
  ## five clams (MermaidHouse.cs:95-115) and the Beach Night Market stalls
  ## (BeachNightMarket.cs:55-108).
  let farmer = s.world.state.farmer
  case gLocation
  of locationSubmarine:
    let tile = tileOnSheet(s.world.map, "Buildings", x, y, "submarine tiles")
    if not tile.present or tile.index != 217:
      return false
    if s.nightMarket.submarine.doneUntilReset:
      s.showActionNotice("There is nothing left to see here today.")
    elif s.nightMarket.submarine.submerged:
      if canAscendSubmarine(s.nightMarket.submarine):
        s.openShopConfirm(sckAscend, "Submarine_AscendQuestion",
                          "Shall I take us back up?")
      else:
        s.showActionNotice("The submarine is still underwater.")
    else:
      # Submarine.cs:105: the prompt appears even when the player cannot pay;
      # the Yes branch is what checks the 1000g.
      s.openShopConfirm(sckSubmerge, "Submarine_SubmergeQuestion",
                        "Want to take the deep-sea fishing tour? It'll cost ya 1,000g.")
    return true
  of locationMermaidHouse:
    let tile = tileOnSheet(s.world.map, "Buildings", x, y, "mermaid_tiles")
    if not tile.present or tile.index < 56 or tile.index > 60:
      return false
    let which = tile.index - 56
    if not s.nightMarket.mermaid.canPlayClams():
      s.showActionNotice("The mermaid is still preparing her show.")
      return true
    if s.nightMarket.mermaid.playClam(which,
        alreadyHasPearl = MermaidPearlMail in farmer.mail.received):
      discard s.addItemToInventory(initItemStack("Object", MermaidPearlItemId,
                                                 1))
      s.world.state.farmer.mail.received.add MermaidPearlMail
      s.playSfx(sfxCoin)
      s.showActionNotice("The mermaid gave you a pearl!")
    else:
      s.playSfx(sfxSelect)
    return true
  of locationBeachNightMarket:
    let tile = tileOnSheet(s.world.map, "Buildings", x, y, "night market")
    if not tile.present:
      return false
    let day = max(1, nightMarketDayOf(s.passiveFestivals,
                                     s.world.state.date))
    case tile.index
    of 595:
      s.openShopMenu("Festival_NightMarket_DecorationBoat")
      s.playSfx(sfxSelect)
      return true
    of 69, 877:
      if not nightMarketShopOpen(gClock.timeOfDay):
        s.showActionNotice("The gift giver is closed until 5 pm.")
      elif not s.nightMarket.freeGiftTaken:
        # BeachNightMarket.cs:75-82: the gift is a Yes/No question.
        s.openShopConfirm(sckGiftGiver, "BeachNightMarket_GiftGiverQuestion",
                          "Hello there! Care for a cup of coffee?")
      else:
        s.showActionNotice("You already received a gift today.")
      return true
    of 653:
      if s.nightMarket.submarine.submerged:
        s.showActionNotice("The submarine is in use.")
        return true
      return false
    of 399:
      s.openShopMenu("Traveler")
      s.playSfx(sfxSelect)
      return true
    of 70:
      s.openShopMenu(magicBoatShopId(day))
      s.playSfx(sfxSelect)
      return true
    of 68:
      if not nightMarketShopOpen(gClock.timeOfDay):
        s.showActionNotice("The painter is closed until 5 pm.")
      else:
        let mailKey = paintingMailKey(s.world.state.date.year, day)
        if mailKey in farmer.mail.received:
          s.showActionNotice("The painter has already sold this year's painting.")
        else:
          # BeachNightMarket.cs:101: ask before charging 1200g.
          s.openShopConfirm(sckPainter, "BeachNightMarket_PainterQuestion",
                            "I'm selling this painting for 1200g. What do you say?")
      return true
    of 1285:
      # BeachNightMarket.cs:137-148: ask before charging 250g.
      s.openShopConfirm(sckWarper, "BeachNightMarket_WarperQuestion",
                        "I can send you home for 250g.")
      return true
    else:
      discard
  else:
    discard
  false

proc shopPromptText(s: Session, key, fallback: string): string =
  ## Strings/Locations:<key> through the shared localized-text resolver. The
  ## fallback keeps the prompt readable on installs without the string dump.
  let resolved = resolveLocalizedText(
    "[LocalizedText Strings\\Locations:" & key & "]", s.content.strings)
  if resolved.len == 0 or resolved.startsWith("[LocalizedText"):
    fallback
  else:
    resolved

proc openShopConfirm(s: Session, kind: ShopConfirmKind, key, fallback: string) =
  ## createQuestionDialogue with a Yes/No response pair. The pending action
  ## lives on the session so the shared question prompt can draw it.
  s.shopConfirm = kind
  s.question = openQuestion(qkShopConfirm, s.shopPromptText(key, fallback))
  s.questionNavUpPrev = true
  s.questionNavDownPrev = true
  s.playSfx(sfxSelect)

proc answerShopConfirm(s: Session) =
  ## Run the pending Yes branch. Every check is repeated here because money,
  ## mail and the gift flag can change while the prompt is open, exactly like
  ## the vanilla answerDialogueAction branches.
  let kind = s.shopConfirm
  s.shopConfirm = sckNone
  case kind
  of sckNone:
    discard
  of sckSubmerge:
    var money = s.world.state.farmer.money
    case boardSubmarine(s.nightMarket.submarine, money)
    of sbBoarded:
      s.world.state.farmer.money = money
      s.playSfx(sfxCoin)
      s.showActionNotice("The submarine dives... (" & $SubmarineTicketPrice &
                         "g)")
    of sbNoMoney:
      s.showActionNotice(s.shopPromptText("BusStop_NotEnoughMoneyForTicket",
        "You don't have enough money for a ticket."))
    of sbDone:
      s.showActionNotice("There is nothing left to see here today.")
    of sbAlreadySubmerged:
      s.showActionNotice("The submarine is still underwater.")
  of sckAscend:
    if ascendSubmarine(s.nightMarket.submarine):
      s.playSfx(sfxSelect)
      s.showActionNotice("The submarine begins to ascend.")
    else:
      s.showActionNotice("The submarine is still underwater.")
  of sckPainter:
    let day = max(1, nightMarketDayOf(s.passiveFestivals,
                                     s.world.state.date))
    let mailKey = paintingMailKey(s.world.state.date.year, day)
    if mailKey in s.world.state.farmer.mail.received:
      s.showActionNotice("The painter has already sold this year's painting.")
    elif s.world.state.farmer.money < int64(NightMarketPaintingPrice):
      s.showActionNotice(s.shopPromptText("BusStop_NotEnoughMoneyForTicket",
        "You don't have enough money for a ticket."))
    else:
      var money = s.world.state.farmer.money
      discard buyPainting(money)
      s.world.state.farmer.money = money
      discard s.addItemToInventory(initItemStack("Furniture",
        paintingFurnitureItemId(s.world.state.date.year, day), 1))
      s.world.state.farmer.mail.received.add mailKey
      s.playSfx(sfxCoin)
      s.showActionNotice("You bought a painting.")
  of sckWarper:
    if s.world.state.farmer.money < int64(NightMarketWarperPrice):
      s.showActionNotice(s.shopPromptText("BusStop_NotEnoughMoneyForTicket",
        "You don't have enough money for a ticket."))
    else:
      var money = s.world.state.farmer.money
      discard buyWarperWarp(money)
      s.world.state.farmer.money = money
      discard s.addItemToInventory(initItemStack("Object",
                                                NightMarketWarperItemId, 1))
      s.playSfx(sfxCoin)
      s.showActionNotice("The warper hands you a totem.")
  of sckGiftGiver:
    if s.nightMarket.freeGiftTaken:
      s.showActionNotice("You already received a gift today.")
    elif s.addItemToInventory(initItemStack("Object",
                                           NightMarketGiftItemId, 1)):
      s.nightMarket.freeGiftTaken = true
      s.playSfx(sfxCoin)
      s.showActionNotice("You received a free gift.")
  of sckClubSeller:
    if clubSellerPurchase(s.world.state, s.content):
      s.playSfx(sfxCoin)
      s.showActionNotice("Bought the Statue Of Endless Fortune for 1,000,000g.")
    elif s.world.state.farmer.money < int64(ClubSellerPrice):
      s.showActionNotice("You need 1,000,000g for this item.")
    else:
      s.showActionNotice("Your inventory is full.")
proc minecartDestinationLabel(s: Session,
                              destination: MinecartDestination): string =
  let resolved = resolveLocalizedText(destination.displayName,
                                      s.content.strings)
  if resolved.len > 0 and not resolved.startsWith("["):
    return resolved
  if destination.id.len > 0:
    return destination.id
  destination.targetLocation

proc refreshMinecartNotice(s: Session) =
  if not s.minecart.open:
    return
  var text = "Minecart:"
  for i, destination in s.minecart.options:
    text.add(if i == s.minecart.cursor: "  > " else: "    ")
    text.add(s.minecartDestinationLabel(destination))
  text.add("   (D-pad, Cross ride, Circle back)")
  s.showActionNotice(text)

proc openMinecartAt*(s: Session, networkId, excludeId: string): bool =
  ## Mountain/BusStop/Town tile-index checks and the Mine map's
  ## MinecartTransport action all land here (GameLocation.cs:10240-10281).
  let attempt = openMinecartMenu(networkId, excludeId, s.content.minecarts,
                                s.world.state.farmer.mail.received)
  if attempt.locked:
    let network = s.content.minecarts.getOrDefault(networkId)
    let message = resolveLocalizedText(network.lockedMessage,
                                       s.content.strings)
    s.showActionNotice(
      if message.len > 0 and not message.startsWith("["): message
      else: "The minecart is out of order.")
    return true
  if not attempt.opened:
    s.showActionNotice("The minecart has nowhere to go.")
    return true
  s.minecart = attempt.menu
  s.refreshMinecartNotice()
  s.playSfx(sfxSelect)
  true

proc fixRaccoonStumpAction(s: Session): bool =
  ## Forest.performAction "FixRaccoonStump" (Forest.cs:878-900) plus the Yes
  ## branch (:900-928). The port skips the Yes/No dialogue and repairs on the
  ## press, like its other question tiles; it also grants raccoonMovedIn at
  ## once instead of tomorrow so the repaired stump survives a reload.
  let mail = s.world.state.farmer.mail.received
  let seeds = countItemId(s.world.state.farmer.inventory, RaccoonSeedItemId)
  case raccoonStumpAction(mail, seeds)
  of rsaUnavailable:
    return false
  of rsaAlreadyFixed:
    s.showActionNotice("The raccoon family already lives here.")
  of rsaHint:
    s.showActionNotice("The stump could be repaired with " &
                       $RaccoonSeedCost & " seeds.")
    if shouldAddStumpQuest(mail):
      s.world.state.farmer.mail.received.add RaccoonCheckedStumpMail
      discard s.questEngine.accept(s.world.state.farmer.questLog,
                                   RaccoonStumpQuestId)
  of rsaCanFix:
    discard consumeItemId(s.world.state.farmer.inventory, RaccoonSeedItemId,
                          RaccoonSeedCost)
    for i in countdown(s.world.state.farmer.questLog.len - 1, 0):
      if s.world.state.farmer.questLog[i].id == RaccoonStumpQuestId:
        s.world.state.farmer.questLog.delete(i)
    s.world.state.farmer.mail.received.add RaccoonMovedInMail
    applyForestRaccoonOverride(s.world, inPlace = true)
    s.showActionNotice("The raccoon stump is repaired.")
    s.playSfx(sfxBigSelect)
  true

proc breakQuarryAt(s: Session, x, y: int): bool =
  ## Pickaxe on a quarry stone/ore, axe on a quarry tree (Mountain.cs:238-321
  ## places ordinary Objects and Trees, so the normal tool rules apply).
  if gLocation != locationMountain:
    return false
  let index = s.world.quarry.quarryIndexAt(x, y)
  if index < 0 or index >= s.world.quarry.spawns.len:
    return false
  let spawn = s.world.quarry.spawns[index]
  let held = s.world.selectedItem()
  if held.isNone:
    return false
  let tool = held.get.itemType
  var cost = 0
  if spawn.kind == qsTree:
    if tool != "Axe":
      return false
    # Axe.cs:68-71: 2 * power - ForagingLevel * 0.1, power 1.
    cost = max(0, int(float(AxeBaseCost) -
                     float(s.world.state.farmer.foragingLevel) *
                     SkillDiscountPerLevel))
  else:
    if tool != "Pickaxe":
      return false
    # Pickaxe.cs:88-91: 2 * (power + 1) - MiningLevel * 0.1, power 0.
    cost = max(0, int(float(PickaxeBaseCost) -
                     float(s.world.state.farmer.miningLevel) *
                     SkillDiscountPerLevel))
  spendStamina(s.world.state.farmer.stamina, cost)
  let loot = quarryLoot(spawn)
  if not s.addItemToInventory(initItemStack("Object", loot.itemId,
                                           loot.count)):
    s.showActionNotice("Your inventory is full.")
    return true
  discard s.world.quarry.takeQuarrySpawn(x, y)
  s.playSfx(sfxHoe)
  s.showActionNotice(if spawn.kind == qsTree: "Chopped" else: "Mined")
  true

# --- Wave 16: Town bulletin board (Billboard.cs) --------------------------
#
# The board is two vanilla menus behind one tile action
# (GameLocation.cs:9810-9811): "Billboard 1" is the month calendar
# (Billboard.cs:156-337) and "Billboard 3" the "Help Wanted" page
# (Billboard.cs:440-500). The pure state machine lives in ui/billboard_ui and
# the painter in render/billboard_view; this block only resolves real data
# (birthdays, festival dates, weddings, the quest of the day) and routes the
# pad.

const
  DailyQuestIdPrefix = "DailyQuest-"

proc bbTemplate(tpl: string, args: openArray[string]): string =
  ## Substitutes {0}, {1}, ... the way DescriptionElement does.
  result = tpl
  for index, arg in args:
    result = result.replace("{" & $index & "}", arg)

proc bbString(s: Session, key, fallback: string): string =
  ## Strings\<asset>:<key> through the merged string table; the English
  ## fallback keeps the board readable on an install without the dump.
  localizedString(s.content.strings, key).get(fallback)

proc bbItemName(s: Session, itemId: string): string =
  var key = itemId
  if key.startsWith("(O)"):
    key = key[3 .. ^1]
  let data = s.content.objects.getOrDefault(key)
  if data.name.len > 0: data.name else: itemId

proc bbItemPrice(s: Session, itemId: string): int =
  var key = itemId
  if key.startsWith("(O)"):
    key = key[3 .. ^1]
  s.content.objects.getOrDefault(key).price

proc fillBillboardCalendar(s: Session) =
  ## Collects the events Billboard.GetEventsForDay resolves:
  ## birthdays (:262-265), festivals (:213-217), fishing derbies (:231-241),
  ## bookseller days (:243-247) and weddings (:280-327).
  let date = s.world.state.date
  let seasonKey = seasonName(date.season)
  let characters = loadCharactersFile(s.assetRoot & "/data/characters.json")
  # Birthdays: every villager whose Birthday_Season is this month. The
  # CalendarBehavior hidden checks (:186-193) are not in the character dump,
  # so every dumped character is treated as Visible (the default).
  for character in characters:
    if character.birthdaySeason.toLowerAscii == seasonKey:
      s.billboard.addEvent(character.birthdayDay,
                           birthdayEvent(displayNameFor(character)))
  # Festivals: Data/Festivals/FestivalDates keyed "<season><day>".
  for festival in s.festivals:
    if not festival.id.startsWith(seasonKey):
      continue
    var day = 0
    try:
      day = parseInt(festival.id[seasonKey.len .. ^1])
    except ValueError:
      continue
    if day >= 1 and day <= CalendarDays:
      s.billboard.addEvent(day, festivalEvent(
        if festival.displayName.len > 0: festival.displayName
        else: festival.id))
  # Fishing derbies: summer 20-21 and winter 12-13 (:231-241).
  if date.season == Summer:
    let label = s.bbString("Strings\\1_6_Strings:TroutDerby", "Trout Derby")
    for day in [20, 21]:
      s.billboard.addEvent(day, fishingDerbyEvent(label))
  elif date.season == Winter:
    let label = s.bbString("Strings\\1_6_Strings:SquidFest", "SquidFest")
    for day in [12, 13]:
      s.billboard.addEvent(day, fishingDerbyEvent(label))
  # Bookseller days: Utility.getDaysOfBooksellerThisSeason (:243-247).
  for day in booksellerDaysThisSeason(date, s.world.state.uniqueIdForThisGame):
    s.billboard.addEvent(day, booksellerEvent(
      s.bbString("Strings\\1_6_Strings:Bookseller", "Bookseller")))
  # Weddings: a friendship <WeddingDate> on this day. A past date is pushed
  # to tomorrow (:320-324) and only shown when it still falls this season.
  let today = marriage.totalDays(date)
  for npcName, friendship in s.world.state.friendships:
    if friendship.weddingDate.isNone:
      continue
    var wedding = friendship.weddingDate.get
    var weddingTotal = marriage.totalDays(wedding)
    if weddingTotal < today:
      wedding = date
      advanceDay(wedding)
      weddingTotal = today + 1
    if weddingTotal < today or wedding.season != date.season:
      continue
    var partner = s.world.state.farmer.spouse
    if partner.len == 0:
      partner = npcName
    for character in characters:
      if character.name == partner:
        partner = displayNameFor(character)
        break
    s.billboard.addEvent(wedding.day,
                         weddingEvent(s.world.state.farmer.name, partner))

proc dailyQuestAccepted(s: Session): bool =
  let id = DailyQuestIdPrefix & $s.world.state.daysPlayed
  for quest in s.world.state.farmer.questLog:
    if quest.id == id and quest.accepted and not quest.completed:
      return true
  false

proc hasSocializeQuest(s: Session): bool =
  ## Utility.getQuestOfTheDay checks the journal for an existing
  ## SocializeQuest before posting another (Utility.cs:3222-3240).
  for quest in s.world.state.farmer.questLog:
    if quest.questType == questTypeId(qoSocial) or
       quest.xsiType == "SocializeQuest":
      return true
  false

proc generateResourceCollection(s: Session,
                                rng: var CompatRandom): DailyQuest =
  ## ResourceCollectionQuest.loadQuestInfo (ResourceCollectionQuest.cs:63-171).
  result.kind = dqkResourceCollection
  result.title = s.bbString(
    "Strings\\StringsFromCSFiles:ResourceCollectionQuest.cs.13640", "Gathering")
  let kindIndex = int(rng.nextInt(6)) * 2
  for _ in 0 ..< int(rng.nextInt(1, 100)):
    discard rng.nextInt()
  let mining = s.world.state.farmer.miningLevel
  let foraging = s.world.state.farmer.foragingLevel
  var target = "Clint"
  case kindIndex
  of 0:
    result.itemId = "(O)378"
    result.required = 20 + mining * 2 + int(rng.nextInt(-2, 4)) * 2
    result.reward = result.required * 10
    result.required -= result.required mod 5
  of 2:
    result.itemId = "(O)380"
    result.required = 15 + mining + int(rng.nextInt(-1, 3)) * 2
    result.reward = result.required * 15
    result.required = int(float(result.required) * 0.75)
    result.required -= result.required mod 5
  of 4:
    result.itemId = "(O)382"
    result.required = 10 + mining + int(rng.nextInt(-1, 3)) * 2
    result.reward = result.required * 25
    result.required = int(float(result.required) * 0.75)
    result.required -= result.required mod 5
  of 6:
    result.itemId = if s.world.state.deepestMineLevel > 40: "(O)384" else: "(O)378"
    result.required = 8 + mining div 2 + int(rng.nextInt(-1, 1)) * 2
    result.reward = result.required * 30
    result.required = int(float(result.required) * 0.75)
    result.required -= result.required mod 2
  of 8:
    target = "Robin"
    result.itemId = "(O)388"
    result.required = 25 + foraging + int(rng.nextInt(-3, 3)) * 2
    result.required -= result.required mod 5
    result.reward = result.required * 8
  else:
    target = "Robin"
    result.itemId = "(O)390"
    result.required = 25 + mining + int(rng.nextInt(-3, 3)) * 2
    result.required -= result.required mod 5
    result.reward = result.required * 8
  result.targetNpc = target
  let item = s.bbItemName(result.itemId)
  if result.itemId in ["(O)388", "(O)390"]:
    result.description = bbTemplate(s.bbString(
      "Strings\\StringsFromCSFiles:ResourceCollectionQuest.cs.13674",
      "Hello! It's Robin. Could someone bring me {0} pieces of {1}? Thanks!"),
      [$result.required, item])
  else:
    let suffix = s.bbString(
      "Strings\\StringsFromCSFiles:ResourceCollectionQuest.cs." &
        ["13649", "13650", "13651", "13652"][int(rng.nextInt(4))], "")
    result.description = bbTemplate(s.bbString(
      "Strings\\StringsFromCSFiles:ResourceCollectionQuest.cs.13647",
      "I am looking for someone to bring me {0} {1}s{2}    -Clint"),
      [$result.required, item, suffix])
  result.objective = bbTemplate(s.bbString(
    "Strings\\StringsFromCSFiles:ResourceCollectionQuest.cs.13691",
    "{0}/{1} {2} collected"), ["0", $result.required, item])

proc generateSlayMonster(s: Session, rng: var CompatRandom): DailyQuest =
  ## SlayMonsterQuest.loadQuestInfo (SlayMonsterQuest.cs:63-232).
  result.kind = dqkSlayMonster
  result.title = s.bbString(
    "Strings\\StringsFromCSFiles:SlayMonsterQuest.cs.13696", "Slay Monsters")
  for _ in 0 ..< int(rng.nextInt(1, 100)):
    discard rng.nextInt()
  let deepest = s.world.state.deepestMineLevel
  var monsters: seq[string]
  if deepest < 39:
    monsters.add "Green Slime"
    if deepest > 10: monsters.add "Rock Crab"
    if deepest > 30: monsters.add "Duggy"
  elif deepest < 79:
    monsters.add "Frost Jelly"
    if deepest > 70: monsters.add "Skeleton"
    monsters.add "Dust Spirit"
  else:
    monsters.add "Sludge"
    monsters.add "Ghost"
    monsters.add "Lava Crab"
    monsters.add "Squid Kid"
  let monster = rng.choose(monsters)
  result.monsterName = monster
  result.targetNpc = "Lewis"
  case monster
  of "Green Slime":
    result.required = int(rng.nextInt(4, 11)); result.required -= result.required mod 2
    result.reward = result.required * 60
  of "Rock Crab":
    result.required = int(rng.nextInt(2, 6)); result.reward = result.required * 75
  of "Duggy":
    result.required = int(rng.nextInt(2, 4)); result.reward = result.required * 150
  of "Frost Jelly":
    result.required = int(rng.nextInt(4, 11)); result.required -= result.required mod 2
    result.reward = result.required * 85
  of "Ghost":
    result.required = int(rng.nextInt(2, 4)); result.reward = result.required * 250
  of "Sludge":
    result.required = int(rng.nextInt(4, 11)); result.required -= result.required mod 2
    result.reward = result.required * 125
  of "Lava Crab":
    result.required = int(rng.nextInt(2, 6)); result.reward = result.required * 180
  of "Squid Kid":
    result.required = int(rng.nextInt(1, 3)); result.reward = result.required * 350
  of "Skeleton":
    result.required = int(rng.nextInt(6, 12)); result.reward = result.required * 100
  of "Dust Spirit":
    result.required = int(rng.nextInt(10, 21)); result.reward = result.required * 60
  else:
    result.required = int(rng.nextInt(3, 7)); result.reward = result.required * 120
  if monster in ["Rock Crab", "Lava Crab"]:
    result.targetNpc = "Demetrius"
  elif monster notin ["Green Slime", "Frost Jelly", "Sludge"]:
    result.targetNpc = "Wizard"
  result.description = "Slay " & $result.required & " " & monster &
    " for " & result.targetNpc & "."
  result.objective = bbTemplate(s.bbString(
    "Strings\\StringsFromCSFiles:SlayMonsterQuest.cs.13770",
    "{0}/{1} {2} defeated"), ["0", $result.required, monster])

proc generateFishing(s: Session, rng: var CompatRandom): DailyQuest =
  ## FishingQuest.loadQuestInfo (FishingQuest.cs:78-146).
  result.kind = dqkFishing
  result.title = s.bbString(
    "Strings\\StringsFromCSFiles:FishingQuest.cs.13227", "Fishing")
  let season = s.world.state.date.season
  var itemId: string
  if rng.nextBool():
    # Trout-taco style request, delivered to Demetrius.
    let items = case season
      of Spring: @["(O)129", "(O)131", "(O)136", "(O)137", "(O)142", "(O)143", "(O)145", "(O)147"]
      of Summer: @["(O)130", "(O)136", "(O)138", "(O)142", "(O)144", "(O)145", "(O)146", "(O)149", "(O)150"]
      of Fall: @["(O)129", "(O)131", "(O)136", "(O)137", "(O)139", "(O)142", "(O)143", "(O)150"]
      of Winter: @["(O)130", "(O)131", "(O)136", "(O)141", "(O)144", "(O)146", "(O)147", "(O)150", "(O)151"]
    itemId = rng.choose(items)
    result.targetNpc = "Demetrius"
  else:
    let items = case season
      of Spring: @["(O)129", "(O)131", "(O)136", "(O)137", "(O)142", "(O)143", "(O)145", "(O)147", "(O)702"]
      of Summer: @["(O)128", "(O)130", "(O)136", "(O)138", "(O)142", "(O)144", "(O)145", "(O)146", "(O)149", "(O)150", "(O)702"]
      of Fall: @["(O)129", "(O)131", "(O)136", "(O)137", "(O)139", "(O)142", "(O)143", "(O)150", "(O)699", "(O)702", "(O)705"]
      of Winter: @["(O)130", "(O)131", "(O)136", "(O)141", "(O)143", "(O)144", "(O)146", "(O)147", "(O)151", "(O)699", "(O)702", "(O)705"]
    itemId = rng.choose(items)
    result.targetNpc = "Willy"
  result.itemId = itemId
  let price = max(1, s.bbItemPrice(itemId))
  # Math.Ceiling(90 / price) + FishingLevel / 5.
  result.required = (90 + price - 1) div price +
    s.world.state.farmer.fishingLevel div 5
  result.reward = result.required * price
  let item = s.bbItemName(itemId)
  result.description = "Catch " & $result.required & " " & item &
    " for " & result.targetNpc & "."
  result.objective = bbTemplate(s.bbString(
    "Strings\\StringsFromCSFiles:FishingQuest.cs.13244",
    "{0}/{1} {2} caught"), ["0", $result.required, item])

proc generateItemDelivery(s: Session, rng: var CompatRandom): DailyQuest =
  ## ItemDeliveryQuest.loadQuestInfo (ItemDeliveryQuest.cs:108-...). The
  ## target draw is the same random.Next(validTargetList.Count); the item uses
  ## Utility.getRandomItemFromSeason's own seed with the base+season list
  ## (recipe-derived additions and mine/mail gates are not modelled).
  result.kind = dqkItemDelivery
  result.title = s.bbString(
    "Strings\\StringsFromCSFiles:ItemDeliveryQuest.cs.13285", "Delivery")
  let characters = loadCharactersFile(s.assetRoot & "/data/characters.json")
  var targets: seq[string]
  var labels: seq[string]
  for character in characters:
    if character.age == "child":
      continue
    if character.name == s.world.state.farmer.spouse:
      continue
    if not s.world.state.friendships.hasKey(character.name):
      continue
    targets.add character.name
    labels.add displayNameFor(character)
  if targets.len == 0:
    return DailyQuest(kind: dqkNone)
  let targetIndex = int(rng.nextInt(int32(targets.len)))
  result.targetNpc = targets[targetIndex]
  result.targetLabel = labels[targetIndex]
  var itemRng = createRandom(float64(s.world.state.uniqueIdForThisGame),
                             float64(s.world.state.daysPlayed), 1000.0)
  var items = @["68", "66", "78", "80", "86", "152", "167", "153", "420"]
  items.add case s.world.state.date.season
    of Spring: @["16", "18", "20", "22", "129", "131", "132", "136", "137", "142", "143", "145", "147", "148", "152", "167", "267"]
    of Summer: @["128", "130", "132", "136", "138", "142", "144", "145", "146", "149", "150", "155", "396", "398", "402", "267"]
    of Fall: @["404", "406", "408", "410", "129", "131", "132", "136", "137", "139", "140", "142", "143", "148", "150", "154", "155", "269"]
    of Winter: @["412", "414", "416", "418", "130", "131", "132", "136", "140", "141", "144", "146", "147", "150", "151", "154", "269"]
  result.itemId = "(O)" & itemRng.choose(items)
  result.required = 1
  let price = s.bbItemPrice(result.itemId)
  result.reward = if price > 0: price * 3 else: 50
  let item = s.bbItemName(result.itemId)
  result.description = "Looking for a " & item & ". Could a local farmer " &
    "deliver one to me?\n  - " & result.targetLabel & "\n\n- " &
    $result.reward & "g on delivery."
  result.objective = "Bring 1 " & item & " to " & result.targetLabel & "."

proc generateSocialize(s: Session): DailyQuest =
  ## SocializeQuest.loadQuestInfo (SocializeQuest.cs:36-63).
  result.kind = dqkSocialize
  result.title = s.bbString(
    "Strings\\StringsFromCSFiles:SocializeQuest.cs.13785", "Saying 'Hello'")
  let characters = loadCharactersFile(s.assetRoot & "/data/characters.json")
  var total = 0
  for character in characters:
    # HomeRegion == "Town" (or IntroductionsQuest) is the vanilla gate; the
    # dump keeps HomeRegion in homeLocation.
    if character.homeLocation.toLowerAscii == "town":
      inc total
  result.required = total
  result.description = "Say hello to everyone in town today."
  result.objective = bbTemplate(s.bbString(
    "Strings\\StringsFromCSFiles:SocializeQuest.cs.13802",
    "{0}/{1} people greeted"), ["0", $total])

proc generateDailyQuest*(s: Session): DailyQuest =
  ## Utility.getQuestOfTheDay (Utility.cs:3195-3246) for the type roll, then
  ## the per-type initialization of the matching Quest subclass. The roll is
  ## exact; the generated content uses the same RNG stream and real content
  ## data, with the description text rebuilt from the vanilla strings.
  let date = s.world.state.date
  let daysPlayed = s.world.state.daysPlayed
  # RefreshQuestOfTheDay posts nothing on a festival day or the day before
  # (Game1.cs:2119-2121).
  var tomorrow = date
  advanceDay(tomorrow)
  if festivalOn(s.festivals, date).isSome or
     festivalOn(s.festivals, tomorrow).isSome:
    return DailyQuest(kind: dqkNone)
  let kind = dailyQuestKind(daysPlayed, s.world.state.uniqueIdForThisGame,
                            s.world.state.deepestMineLevel, date.day,
                            s.hasSocializeQuest())
  var rng = createRandom(float64(s.world.state.uniqueIdForThisGame),
                         float64(daysPlayed))
  case kind
  of dqkNone:
    DailyQuest(kind: dqkNone)
  of dqkResourceCollection:
    s.generateResourceCollection(rng)
  of dqkSlayMonster:
    s.generateSlayMonster(rng)
  of dqkFishing:
    s.generateFishing(rng)
  of dqkSocialize:
    s.generateSocialize()
  of dqkItemDelivery:
    s.generateItemDelivery(rng)

proc openBillboard*(s: Session, argument: string) =
  ## "Billboard 3" is the daily-quest board; every other argument is the
  ## calendar (GameLocation.cs:9810-9811).
  let date = s.world.state.date
  if argument == "3":
    let accepted = s.dailyQuestAccepted()
    s.billboard.openDailyQuest(s.generateDailyQuest(), accepted)
  else:
    s.billboard.openCalendar(date.season, date.year, date.day)
    s.fillBillboardCalendar()
  # Billboard's constructor plays "bigSelect" (Billboard.cs:197).
  s.playSfx(sfxBigSelect)

proc acceptDailyQuest(s: Session) =
  ## Billboard.receiveLeftClick's accept branch (Billboard.cs:363-374): mark
  ## the quest daily, accepted, cancellable, two days left and add it to the
  ## journal. The synthetic Data/Quests row lets sim/quests track progress.
  let quest = s.billboard.daily
  if quest.kind == dqkNone or s.billboard.dailyAccepted:
    return
  let id = DailyQuestIdPrefix & $s.world.state.daysPlayed
  var definition = QuestDefinition(
    id: id, title: quest.title, description: quest.description,
    objective: quest.objective, moneyReward: quest.reward,
    canBeCancelled: true)
  var conditions = ""
  case quest.kind
  of dqkItemDelivery:
    definition.questType = "ItemDelivery"
    conditions = quest.targetNpc & " " & quest.itemId & " " & $quest.required
  of dqkSlayMonster:
    definition.questType = "Monster"
    # parseObjective splits on whitespace and turns '_' back into a space, so
    # a multi-word monster name must be stored underscored.
    conditions = quest.monsterName.replace(' ', '_') & " " & $quest.required
  of dqkFishing:
    definition.questType = "Fishing"
    conditions = quest.itemId & " " & $quest.required
  of dqkResourceCollection:
    definition.questType = "ItemHarvest"
    conditions = quest.itemId & " " & $quest.required
  of dqkSocialize:
    definition.questType = "Social"
  of dqkNone:
    return
  definition.raw = @[definition.questType, quest.title, quest.description,
                     quest.objective, conditions, "", $quest.reward, "", "true"]
  s.questEngine.definitions[id] = definition
  if s.questEngine.accept(s.world.state.farmer.questLog, id):
    let index = findQuest(s.world.state.farmer.questLog, id)
    if index >= 0:
      s.world.state.farmer.questLog[index].dailyQuest = true
      s.world.state.farmer.questLog[index].daysLeft = 2
    s.billboard.dailyAccepted = true
    s.setStatus("Quest accepted: " & quest.title)
  s.playSfx(sfxSelect)

proc billboardView(s: Session): billboard_view.BillboardView =
  result.screenWidth = s.screenWidth
  result.screenHeight = s.screenHeight
  result.mode = s.billboard.mode
  result.seasonLabel = seasonTitle(s.billboard.season)
  result.year = s.billboard.year
  result.dayOfMonth = s.billboard.dayOfMonth
  result.days = s.billboard.days
  result.cursor = s.billboard.cursor
  result.daily = s.billboard.daily
  result.dailyAccepted = s.billboard.dailyAccepted
  if s.billboard.mode == bmCalendar:
    let text = hoverText(s.billboard, s.billboard.cursor + 1)
    if text.len > 0:
      result.detail = text.splitLines()

proc tryMapActionAt*(s: Session,
                     target: tuple[x, y: int]): bool =
  ## GameLocation.checkAction resolves Buildings.Action on one tile. Layer-tile
  ## properties take precedence over tilesheet properties, matching
  ## GameLocation's PickTile/doesTileHaveProperty path. tryMapAction uses the
  ## tile in front of the farmer; event `doAction x y` passes the script tile.
  # A farm building's human door owns the tile before any Buildings.Action
  # lookup (Building.checkAction, Building.cs:947-963).
  if s.tryBuildingDoor(target.x, target.y):
    return true
  # Fish Pond (FishPond.doAction): the whole footprint is interactive.
  if s.tryFishPondAction(target.x, target.y):
    return true
  # Coop/Barn interior: hay, animal door, produce and petting on the tile in
  # front of the farmer (AnimalHouse.checkAction / FarmAnimal.pet).
  if s.tryHusbandryAction(target.x, target.y):
    return true
  # Slime Hutch: trough watering and slime-ball collection.
  if s.trySlimeHutchAction(target.x, target.y):
    return true
  # Farm's shrine override runs before the generic Buildings.Action lookup
  # (Farm.cs:948-1001), so hook it at the same point.
  if s.tryGrandpaShrine(target.x, target.y):
    return true
  # FarmHouse kitchen: the stove (Kitchen action) opens cooking and the fridge
  # tile opens the same page on its storage side (FarmHouse.cs:694-704,
  # GameLocation.cs:9001-9004). Checked before the generic Action parser,
  # which does not know "Kitchen".
  case kitchenSpotAt(s.world.map, target.x, target.y)
  of kitchenStove:
    s.openCookingMenu(cookingRecipes)
    return true
  of kitchenFridge:
    # The fridge is an ordinary player Chest in vanilla; the tile calls
    # fridge.checkForAction, which opens the ItemGrabMenu (FarmHouse.cs:696-
    # 703, Chest.cs:765-790). -3 tells the grab menu to edit <fridge><items>.
    s.grabCrabPot = -3
    s.grabTitle = "Fridge"
    s.grab.openGrab(0)
    s.playSfx(sfxDoorOpen)
    return true
  of kitchenNone:
    discard
  let value = s.world.map.effectiveTileProperty("Buildings", target.x,
                                                target.y, "Action")
  let action = parseMapAction(value)
  # AnimalShop counter (GameLocation.cs:9890-9893 -> animalShop(tileLocation),
  # :11040): the response list opens first (Supplies/Purchase/[Adopt]/Leave).
  if action.name == "AnimalShop":
    s.openAnimalShopCounter(target.x, target.y)
    return true
  # Movie theater tiles. The Town-Theater exterior (Buildings layer) has the
  # entrance/box office/posters; the MovieTheater interior has the doors, the
  # concession stand, the crane and the exit.
  #   GameLocation.cs:10100-10147  Theater_Entrance / Theater_BoxOffice
  #   MovieTheater.cs:1836-1908     Theater_Doors / Concessions / CraneGame
  case action.name
  of "Theater_Entrance":
    # One movie per week, 9:00-21:00 (GameLocation.cs:10100-10113). The
    # ticket check lives in the lobby panel ("Watch the movie").
    if hasSeenMovieThisWeek(s.world.state.farmer.lastSeenMovieWeek,
                            cinemaTotalWeeks(s.world.state.date)):
      s.showActionNotice("You've already seen a movie this week.")
    elif not theaterOpen(gClock.timeOfDay):
      s.showActionNotice("The theater is closed (9:00 - 21:00).")
    else:
      beginWarp(locationMovieTheater, 10 * 64, 5 * 64, sfxDoorOpen)
    s.playSfx(sfxSelect)
    return true
  of "Theater_BoxOffice":
    s.cinemaMenu.openCinemaMenu()
    s.playSfx(sfxSelect)
    return true
  of "Theater_Doors":
    # The lobby/menus; the screening is started from the panel.
    s.cinemaMenu.openCinemaMenu()
    s.playSfx(sfxSelect)
    return true
  of "Concessions":
    s.cinemaMenu.openCinemaMenu()
    s.cinemaMenu.page = cipConcessions
    s.playSfx(sfxSelect)
    return true
  of "CraneGame":
    s.openCraneGame()
    s.playSfx(sfxSelect)
    return true
  of "Theater_Poster", "Theater_PosterComingSoon":
    let movieId =
      if action.name == "Theater_Poster": s.cinemaTodayMovieId()
      else: upcomingMovieForDate(s.cinemaData, s.world.state.date,
                                 s.cinemaTheaterBuilt(),
                                 int(s.world.state.uniqueIdForThisGame and 0x7FFFFFFF))
    s.showActionNotice("Now showing: " & s.cinemaMovieTitle(movieId))
    s.playSfx(sfxSelect)
    return true
  else:
    discard
  # Parrot perches are vanilla entities, not Action tiles: facing the perch
  # tile and pressing use buys the next unbought upgrade
  # (ParrotUpgradePerch.cs:627-637, :801-807). Several perches share a tile, so
  # the first still-unbought one wins (mailbox before house on IslandWest).
  for index in perchIndicesAt(locationDef(gLocation).mapFile,
                              target.x, target.y):
    if perchPurchased(s.world.state.island, s.world.state.farmer.mail,
                      index):
      continue
    let perch = ParrotPerches[index]
    if s.world.state.island.buyPerch(s.world.state.farmer.mail, index):
      s.showActionNotice("Parrot upgrade: " & perch.key)
      s.playSfx(sfxCoin)
    else:
      s.showActionNotice(
        if perch.cost < 0:
          "The golden parrot is waiting for all 130 walnuts."
        else:
          "You need " & $perch.cost & " golden walnuts.")
    return true
  case action.kind
  of mapActionNone:
    # Submarine controls, mermaid clams and Night Market stalls are keyed by
    # tile index, not by an Action property (Submarine.cs:88, MermaidHouse.cs:95,
    # BeachNightMarket.cs:55).
    if s.tryNightMarketTileAction(target.x, target.y):
      return true
    if gLocation == locationBusStop:
      # BusStop.checkAction (BusStop.cs:69-104): Buildings tile 1057 is the
      # bus door. Vanilla asks to buy a 500g ticket and animates the ride; the
      # port charges and fades straight to the Desert arrival tile
      # (busLeftToDesert warps to Desert 16,24, BusStop.cs:302-306).
      let tile = s.world.map.tileAt("Buildings", target.x, target.y)
      if tile.present and tile.index == 1057:
        if "ccVault" notin s.world.state.farmer.mail.received:
          s.showActionNotice("The bus is out of service.")
        elif s.world.state.farmer.money < 500:
          s.showActionNotice("You need 500g for a ticket to the desert.")
        else:
          s.world.state.farmer.money -= 500
          s.playSfx(sfxCoin)
          beginWarp(locationDesert, 16, 24)
        return true
      # BusStop.checkAction (BusStop.cs:73-77): the minecart tiles open the
      # Default network without the Bus destination.
      if tile.present and tile.index in [958, 1080, 1081]:
        return s.openMinecartAt("Default", "Bus")
    if gLocation == locationMountain:
      # Mountain.checkAction (Mountain.cs:80-84): same three tile indices,
      # excluding the Quarry destination the cart already stands at.
      let tile = s.world.map.tileAt("Buildings", target.x, target.y)
      if tile.present and tile.index in [958, 1080, 1081]:
        return s.openMinecartAt("Default", "Quarry")
    if gLocation == locationTown:
      # Town.checkAction (Town.cs:318-331): the Town cart is a Landscape
      # tile, and it does not open during a festival.
      let tile = s.world.map.tileAt("Landscape", target.x, target.y)
      if tile.present and (tile.index == 958 or
                           tile.index in [1080, 1081]) and
         s.world.festival.phase == fpInactive:
        return s.openMinecartAt("Default", "Town")
    # Caldera (Caldera.cs:160-171): forge tiles, the CA mask and the chest are
    # tile-index interactions, not Action properties.
    if gLocation == locationCaldera:
      let tile = s.world.map.tileAt("Buildings", target.x, target.y)
      let tileIndex = if tile.present: tile.index else: -1
      case calderaTileAction(tileIndex, (x: target.x, y: target.y),
                             s.world.state.farmer.mail)
      of caForge:
        s.openForgeStation(fskForge)
        return true
      of caMask:
        discard s.addItemToInventory(initItemStack("Hat", "92", 1))
        s.world.state.farmer.mail.received.add MailGotCAMask
        s.playSfx(sfxSelect)
        return true
      of caChest:
        discard s.addItemToInventory(initItemStack("Object", "74", 1))
        s.world.state.farmer.mail.received.add MailCalderaTreasure
        s.playSfx(sfxCoin)
        return true
      of caNone:
        discard
    # Mr. Qi's walnut room door is a Buildings tile-index check, not an
    # Action property (IslandWest.cs:330-344): tile 1470 on the island
    # buildings sheet opens after 100 golden walnuts (IslandWest.cs:385-389).
    if gLocation == locationIslandWest:
      let tile = s.world.map.tileAt("Buildings", target.x, target.y)
      if tile.present and tile.index == 1470:
        if s.world.state.island.qiDoorUnlocked:
          beginWarp(locationQiNutRoom, 7, 8, sfxDoorClose)
        else:
          s.showActionNotice("The walnut door is sealed (" &
            $s.world.state.island.qiDoorFoundCount & "/" & $QiDoorWalnuts &
            " golden walnuts).")
        return true
    # Location-specific shop tiles that are not Action properties.
    if gLocation == locationForest:
      let tile = s.world.map.tileAt("Buildings", target.x, target.y)
      # Forest.checkAction (Forest.cs:671-681): Buildings tile index 1972 is
      # the hat mouse, but only once the player has an achievement.
      if tile.present and tile.index == 1972:
        if s.world.state.farmer.achievements.len > 0:
          s.openShopMenu("HatMouse")
        else:
          let message = resolveLocalizedText(
            "[LocalizedText Strings\\Locations:Forest_HatMouseStore_Abandoned]",
            s.content.strings)
          s.showActionNotice(
            if message.startsWith("[LocalizedText"):
              "The hat mouse's shop is abandoned."
            else:
              message)
        return true
      # Forest.checkAction (Forest.cs:682-693): the traveling cart opens
      # from the tile just right of the cart, before 8pm, on merchant days.
      if travelingMerchantDay(s.world.state.date.day) and
         gClock.timeOfDay < 2000:
        var cartX = 23
        var cartY = 10
        let cart = s.world.map.splitMapProperty("TravelingCartPosition")
        if cart.len >= 2:
          try:
            cartX = parseInt(cart[0])
            cartY = parseInt(cart[1])
          except ValueError:
            discard
        if target.x == cartX + 4 and target.y == cartY + 1:
          s.openShopMenu("Traveler")
          return true
    if gLocation in {locationCommunityCenterRuins,
                     locationCommunityCenterRefurbished,
                     locationCommunityCenterJoja}:
      # CommunityCenter.checkAction (CommunityCenter.cs:367-400): the plaque
      # tile opens the Bulletin Board note after three complete bundles, and a
      # Junimo note tile opens its area. The port matches the note's tile
      # position instead of the animated tile index the runtime would install.
      let plaque = s.world.map.tileAt("Buildings", target.x, target.y)
      if plaque.present and plaque.index == 1799:
        if s.world.state.communityCenter.completeBundles > 2:
          s.questLog.openQuestLog(qlpCommunity, 5)
          s.playSfx(sfxSelect)
        return true
      let area = areaFromTile(target.x, target.y)
      if area >= 0:
        let note = notePosition(area)
        var seenEvents: seq[string]
        for id in s.world.state.farmer.eventsSeen:
          seenEvents.add id
        if target.x == note.x and target.y == note.y and
           s.world.state.communityCenter.shouldNoteAppearInArea(s.bundles,
                                                               area,
                                                               seenEvents):
          s.questLog.openQuestLog(qlpCommunity, area)
          s.playSfx(sfxSelect)
          return true
    return false
  of mapActionWarp, mapActionLockedDoorWarp, mapActionMagicWarp:
    if action.kind == mapActionMagicWarp and action.mailRequired.len > 0 and
       action.mailRequired notin s.world.state.farmer.mail.received:
      return false
    if not action.isOpen(gClock.timeOfDay):
      s.showActionNotice("Closed: " & clockLabel(action.openTime) &
                       " - " & clockLabel(action.closeTime))
      return true
    # The Town museum door is a LockedDoorWarp to ArchaeologyHouse (Town map
    # tile 11671). The interior is now a ported LocationDef, so the door uses
    # its real warp and Gunther's desk tile opens the museum panel inside.
    let destination = locationFromName(action.targetName)
    if destination.isNone:
      s.showActionNotice("Unsupported destination: " & action.targetName)
      return true
    beginWarp(destination.get, action.targetX, action.targetY, sfxDoorClose)
    return true
  of mapActionWarpMensLocker, mapActionWarpWomensLocker:
    # GameLocation.cs:9514-9565: the locker door warps unless the farmer is
    # the wrong gender, in which case vanilla only shows a line and stops.
    let wantsMale = action.kind == mapActionWarpMensLocker
    let isMale = not s.world.state.farmer.female
    if isMale != wantsMale:
      s.showActionNotice(
        if wantsMale: "The men's locker room is not for you."
        else: "The women's locker room is not for you.")
      return true
    let destination = locationFromName(action.targetName)
    if destination.isSome:
      beginWarp(destination.get, action.targetX, action.targetY, sfxDoorClose)
    return true
  of mapActionMasteryRoom:
    # GameLocation.cs:8801-8815: one mastery per skill (level/10) is needed,
    # five in total, and the door warps to MasteryCave (7,11).
    let farmer = s.world.state.farmer
    let masteries = farmer.farmingLevel div 10 + farmer.fishingLevel div 10 +
      farmer.foragingLevel div 10 + farmer.miningLevel div 10 +
      farmer.combatLevel div 10
    if masteries >= 5:
      beginWarp(locationMasteryCave, 7, 11, sfxDoorClose)
    else:
      s.showActionNotice("The mastery cave door is sealed (" &
                         $masteries & "/5 masteries).")
    return true
  of mapActionClubSlots:
    # GameLocation.cs:9929-9931: Slots() with the real Qi-coin wallet.
    if s.openMinigame(mgkSlots, coins = s.world.state.farmer.clubCoins):
      s.playSfx(sfxSelect)
    return true
  of mapActionClubShop:
    # GameLocation.cs:9932-9934: Utility.TryOpenShopMenu("Casino"). The shop's
    # Currency 2 is the club-coin wallet the shop session already resolves.
    s.openShopMenu("Casino")
    s.playSfx(sfxSelect)
    return true
  of mapActionClubCards:
    # GameLocation.cs:9935-9954 / :12468-12487: normal table needs 100 Qi
    # coins, the "ClubCards 1000" high-stakes table needs 1000.
    let high = action.targetName == "1000"
    let farmer = s.world.state.farmer
    if canPlayCalico(farmer.clubCoins, high):
      discard s.openMinigame(mgkCalicoJack, coins = farmer.clubCoins,
                             highStakes = high)
      s.playSfx(sfxSelect)
    else:
      s.showActionNotice("You need " & $calicoStake(high) &
                         " Qi coins to play" &
                         (if high: " the high-stakes table." else: "."))
    return true
  of mapActionBuyQiCoins:
    # GameLocation.cs:9303-9305 / :12267-12278: 100 Qi coins for 1000g.
    var money = s.world.state.farmer.money
    var coins = s.world.state.farmer.clubCoins
    if buyClubCoins(money, coins):
      s.world.state.farmer.money = money
      s.world.state.farmer.clubCoins = coins
      s.playSfx(sfxCoin)
      s.showActionNotice("Bought 100 Qi coins (" &
                         $s.world.state.farmer.clubCoins & " total).")
    else:
      s.showActionNotice("You need 1000g for 100 Qi coins.")
    return true
  of mapActionQiCoins:
    # GameLocation.cs:9955-9964: balance line, or the 10-coin starter for
    # 1000g when the wallet is empty (:12488-12498).
    if s.world.state.farmer.clubCoins > 0:
      s.showActionNotice(clubCoinLine(s.world.state.farmer.clubCoins))
    else:
      var money = s.world.state.farmer.money
      var coins = s.world.state.farmer.clubCoins
      if buyClubCoins(money, coins, StarterCoinCount, StarterCoinPrice):
        s.world.state.farmer.money = money
        s.world.state.farmer.clubCoins = coins
        s.playSfx(sfxCoin)
        s.showActionNotice("Bought " & $StarterCoinCount & " Qi coins.")
      else:
        s.showActionNotice("You need 1000g for the starter Qi coins.")
    return true
  of mapActionClubSeller:
    # GameLocation.cs:9969-9975 / :12254-12266: the club seller asks first.
    # The Yes branch charges 1,000,000g and hands over (BC)127; cancelling
    # charges nothing. Vanilla has no single-purchase flag.
    s.openShopConfirm(sckClubSeller, "Club_ClubSeller",
                      "Psst... I have a 'Statue of Endless Fortune' for sale... only 1,000,000g. What do you say?")
    return true
  of mapActionClubComputer:
    # GameLocation.cs:9965-9968: FarmerFile page.
    let farmer = s.world.state.farmer
    s.showActionNotice(farmer.name & " - " & $farmer.money & "g, " &
                       $farmer.clubCoins & " Qi coins, day " &
                       $s.world.state.daysPlayed)
    return true
  of mapActionMessage:
    # Message "key": Strings/Locations line. The full Locations table is not
    # staged, so the key is shown verbatim instead of inventing prose.
    if action.targetName.len > 0:
      s.showActionNotice(action.targetName.replace("_", " "))
    return true
  of mapActionPoolEntrance, mapActionChangeIntoSwimsuit,
     mapActionChangeOutOfSwimsuit, mapActionMensLocker, mapActionWomensLocker:
    # TouchAction-only tiles; a Buildings.Action never produces these.
    return false
  of mapActionMasteryPedestal:
    # GameLocation.cs:8769-8773: the centre stone opens the overview menu.
    s.masteryMenu.openMasteryMenu()
    s.playSfx(sfxSelect)
    return true
  of mapActionMasteryTrack:
    # GameLocation.cs:8774-8798: each pedestal opens its track's menu behind
    # `stats.Get(StatKeys.Mastery(skill)) >= 0`, which a save always satisfies
    # because the stat defaults to 0.
    let skill = masterySkillFromName(action.targetName)
    if s.world.state.farmer.playerStats.getOrDefault(masteryStatKey(skill), 0) >= 0:
      s.masteryMenu.openMasteryMenu(ord(skill))
      s.playSfx(sfxSelect)
    return true
  of mapActionSkullDoor:
    # GameLocation.cs:9388-9408. hasSkullKey is mail "HasSkullKey"
    # (Farmer.cs:1404); the Desert Festival bypass is not modelled.
    if "HasSkullKey" notin s.world.state.farmer.mail.received:
      s.showActionNotice("The door is sealed by a skull. A key is needed.")
      return true
    if "HasUnlockedSkullDoor" notin s.world.state.farmer.mail.received:
      s.world.state.farmer.mail.received.add("HasUnlockedSkullDoor")
      s.showActionNotice("The skull door unlocked.")
      s.playSfx(sfxBigSelect)
      return true
    # Entering the Skull Cavern is a warp to UndergroundMine121 (the shaft
    # lives in the Mine location in the port).
    useLocation(s.world, locationMine, 6 * 64, 6 * 64)
    enterMineLevel(s.world, SkullCavernFirstLevel)
    s.playSfx(sfxDoorClose)
    return true
  of mapActionDesertBus:
    # Desert.cs:410-427 is a TouchAction; the answer dialogue is skipped.
    beginWarp(locationBusStop, 22, 10, sfxDoorClose)
    return true
  of mapActionCommunityCenter:
    # GameLocation.cs:9484-9494: the door only opens after ccDoorUnlock or a
    # Joja membership; the map variant follows CommunityCenter.updateMap.
    let mail = s.world.state.farmer.mail
    if "ccDoorUnlock" notin mail.received and
       not jojaMember(mail):
      s.showActionNotice("The Community Center door is locked.")
      return true
    let center =
      case communityCenterMap(s.world.state.communityCenter, mail)
      of ccmJoja: locationCommunityCenterJoja
      of ccmRefurbished: locationCommunityCenterRefurbished
      of ccmRuins: locationCommunityCenterRuins
    beginWarp(center, 32, 23, sfxDoorClose)
    return true
  of mapActionEnterSewer:
    # GameLocation.cs:10029-10044.
    let mail = s.world.state.farmer.mail
    if "OpenedSewer" in mail.received:
      beginWarp(locationSewer, 16, 11, sfxDoorClose)
    elif "HasRustyKey" in mail.received:
      s.world.state.farmer.mail.received.add("OpenedSewer")
      s.showActionNotice("The sewer grate is now unlocked.")
    else:
      s.showActionNotice("The sewer grate is locked.")
    return true
  of mapActionWizardHatch:
    # GameLocation.cs:10014-10027: 1000 friendship points with the Wizard.
    let wizard = s.world.state.friendships.getOrDefault("Wizard")
    if wizard.points >= 1000:
      beginWarp(locationWizardHouseBasement, 4, 4, sfxDoorClose)
    else:
      s.showActionNotice("The Wizard's hatch is sealed.")
    return true
  of mapActionJoinJoja:
    # JojaMart.checkAction's Morris dialogue tree (JojaMart.cs:57-176).
    var seenEvents: seq[string]
    for id in s.world.state.farmer.eventsSeen:
      seenEvents.add id
    let morris = morrisAction(s.world.state.farmer.mail, seenEvents,
                              s.world.state.daysPlayed,
                              s.world.state.date.day,
                              not s.world.state.farmer.female, true)
    case morris
    of maViewCd:
      s.questLog.openQuestLog(qlpJoja)
      s.playSfx(sfxSelect)
    of maBuyMovieTheater:
      s.showActionNotice("The movie theater costs " &
                         $JojaMovieTheaterPrice & "g. (Not available yet)")
    of maComeBackLater, maStillProcessing:
      s.showActionNotice("Your Joja order is still being processed.")
    of maNoMoreCd:
      s.showActionNotice("The Community Development form is complete.")
    of maCommunityCenterComplete:
      s.showActionNotice("The Community Center is restored. Joja has nothing to say.")
    of maSecondPlayer:
      s.showActionNotice("Only the main player can join Joja.")
    of maGreeting, maWeekendGreeting, maFirstGreeting:
      s.showActionNotice("Morris: Welcome to JojaMart!")
    of maSignUp:
      # JojaMart.cs:40-53: pay JojaMembershipPrice, queue JojaMember and
      # remove quest 26 (Farmer.removeQuest, Farmer.cs:8016-8019).
      var money = s.world.state.farmer.money
      let purchase = signUpForJoja(s.world.state.communityCenter,
                                   s.world.state.farmer.mail, money)
      s.world.state.farmer.money = money
      if purchase.ok:
        for i in countdown(s.world.state.farmer.questLog.len - 1, 0):
          if s.world.state.farmer.questLog[i].id == purchase.removeQuestId:
            s.world.state.farmer.questLog.delete(i)
        s.showActionNotice("Welcome to Joja! Membership: " &
                           $purchase.price & "g")
        s.playSfx(sfxCoin)
      else:
        s.showActionNotice("Joja membership costs " &
                           $JojaMembershipPrice & "g.")
    of maNone:
      discard
    return true
  of mapActionJojaShop:
    # GameLocation.cs:9251-9253 opens Data/Shops "Joja".
    s.openShopMenu("Joja")
    return true
  of mapActionDoor:
    # Vanilla toggles the door sprite; walkability already comes from the
    # map's Doors property, so the port only acknowledges the press.
    s.playSfx(sfxDoorOpen)
    return true
  of mapActionTailoring:
    # GameLocation.cs:9194-9202: the sewing machine only works after Emily's
    # event 992559; otherwise it shows the hint line.
    if "992559" in s.world.state.farmer.eventsSeen:
      s.openForgeStation(fskTailor)
    else:
      s.showActionNotice("The sewing machine needs Emily's help first.")
    return true
  of mapActionDyePot:
    # GameLocation.cs:9204-9219: event gate, then DyeMenu.IsWearingDyeable.
    # The port checks the equipped shirt/pants types (CanBeDyed lives in
    # content/equipment_data, which the host does not load here).
    if "992559" notin s.world.state.farmer.eventsSeen:
      s.showActionNotice("The dye pots need Emily's help first.")
      return true
    let farmer = s.world.state.farmer
    let wearingDyeable =
      (farmer.equipment.shirt.isSome and farmer.equipment.shirt.get.isClothing) or
      (farmer.equipment.pants.isSome and farmer.equipment.pants.get.isClothing)
    if wearingDyeable:
      s.openForgeStation(fskDye)
    else:
      s.showActionNotice("Wear dyeable clothing first.")
    return true
  of mapActionForge:
    # GameLocation.cs:9006-9009 / Caldera.cs:133-136 / Object.cs:3958-3965.
    # The Caldera map has no LocationKind in this build, so the Action and
    # object hooks are the reachable path.
    s.openForgeStation(fskForge)
    return true
  of mapActionBlacksmith:
    # GameLocation.cs:9896-9898 needs the player below the counter. The port
    # cannot yet draw Clint's Shop/Upgrade/Process question, so a held geode
    # goes straight to the Geode anvil and everything else opens his shop.
    let standing = tileForStanding(int(s.world.state.farmer.positionX),
                                   int(s.world.state.farmer.positionY))
    if standing.y <= target.y:
      return false
    s.loadForgeData()
    let held = s.world.selectedItem
    if held.isSome and isGeode(held.get, s.forgeData.geodes):
      s.openForgeStation(fskGeode)
    else:
      s.openShopMenu("Blacksmith")
    return true
  of mapActionGunther:
    # LibraryMuseum.cs:238-252: Gunther's desk opens the donation/reward
    # panel. The panel already owns both sides (donate held item, claim
    # rewards), so the host only routes the tile.
    s.museumMenu.openMuseumMenu()
    s.playSfx(sfxSelect)
    return true
  of mapActionSpecialOrders:
    # GameLocation.cs:9044-9052. The port's board lives in the progression
    # panel's Special Orders page.
    s.refreshSpecialOrderBoard()
    s.questLog.openQuestLog(qlpSpecialOrders)
    s.playSfx(sfxSelect)
    return true
  of mapActionOpenShop:
    # Buy/OpenShop/location actions. HandleBuyAction first requires the
    # customer side of the counter (who.TilePoint.Y >= tileLocation.Y,
    # GameLocation.cs:9905-9916); OpenShop can add a facing gate and a time
    # window (GameLocation.cs:9086-9134).
    let standing = tileForStanding(int(s.world.state.farmer.positionX),
                                   int(s.world.state.farmer.positionY))
    if not shopActionAllowed(standing.y, target.y):
      return false
    if not shopDirectionAllowed(standing.x, standing.y, target.x, target.y,
                                action.direction):
      return false
    if not action.isOpen(gClock.timeOfDay):
      return false
    if action.name == "Bookseller":
      # GameLocation.cs:8751-8768: the bookseller only visits on two days of
      # the season (Utility.cs:4893-4918). Off-day tiles do nothing.
      let days = booksellerDaysThisSeason(s.world.state.date,
                                          s.world.state.uniqueIdForThisGame)
      if s.world.state.date.day notin days:
        return false
    let shopId = shopIdForAction(gLocation, action)
    if shopId.len == 0:
      return false
    s.openShopMenu(shopId)
    return true
  of mapActionLeaveIsland:
    # Only reachable through parseTouchAction; kept explicit because Nim
    # requires every enum case in this dispatch.
    beginWarp(locationFishShop, 5, 9, sfxDoorClose)
    return true
  of mapActionBoatTunnel:
    # FishShop's Willy boat tile. BoatTunnel is not staged, so the repaired
    # boat sails straight to the island dock (Island_S); its LeaveIsland tile
    # returns to the shop. Repair mails are BoatTunnel.cs:267-275.
    let mail = s.world.state.farmer.mail
    if "willyBoatTicketMachine" in mail.received and
       "willyBoatHull" in mail.received and
       "willyBoatAnchor" in mail.received:
      # Play the BoatJourney scene, then warp when it fades out.
      if s.openCutscene(ckBoatJourney):
        s.cutsceneWarpIsland = true
      else:
        beginWarp(locationIslandS, 20, 42, sfxDoorClose)
    else:
      s.showActionNotice("The boat is still being repaired.")
    return true
  of mapActionParrot:
    # IslandHut parrot hint (IslandHut.cs:61-280): the per-category summary
    # from sim/island, gated by the same mail flags as vanilla.
    s.showActionNotice(parrotHintText(s.world.state.island,
                                      s.world.state.farmer.mail))
    return true
  of mapActionResortSign:
    # IslandSouth.cs:738-745 opens a yes/no dialogue that flips
    # shouldToggleResort; the port does not persist that location state yet.
    let restored = "Island_Resort" in s.world.state.farmer.mail.received
    s.showActionNotice(if restored:
                         "Resort sign: the open/close toggle is not available yet."
                       else: "The resort is not restored yet.")
    return true
  of mapActionFarmObelisk:
    # Island_W_Obelisk's FarmObelisk tile teleports back to the farmhouse
    # porch (IslandWest.cs:436-444 applies the override).
    beginWarp(locationFarm, 64, 16, sfxDoorClose)
    return true
  of mapActionBananaShrine:
    # IslandEast.cs:287-300 / IslandSecret.cs:145-175: a held banana (O)91 is
    # consumed, then the shrine's gorilla awards its nuts on DayUpdate. The
    # port grants the three walnuts immediately (completeBananaShrine) instead
    # of modelling the day-later debris spawn.
    let heldBanana = s.world.selectedItem
    if s.world.state.islandProgress.bananaShrineDone:
      s.showActionNotice("The banana shrine is satisfied.")
    elif heldBanana.isSome and heldBanana.get.itemId in ["91", "(O)91"]:
      s.consumeSelectedItems(1)
      let reward = s.world.state.islandProgress.completeBananaShrine(
        s.world.state.island)
      s.showActionNotice("The gorilla accepts the banana! +" & $reward &
                         " walnuts (" &
                         $s.world.state.island.goldenWalnutsFound & "/" &
                         $TotalWalnuts & ")")
      s.playSfx(sfxCoin)
    else:
      s.showActionNotice("The shrine hungers for bananas.")
    return true
  of mapActionGourmand:
    s.showActionNotice("The Gourmand wants island crops.")
    return true
  of mapActionFieldOfficeSurvey:
    s.showActionNotice("Professor Snail's survey desk.")
    return true
  of mapActionFieldOfficeDesk:
    s.showActionNotice("Professor Snail's fossil collection.")
    return true
  of mapActionCrystal:
    # IslandWestCave1.cs:212-243: "Crystal <id>" is a repeat input while the
    # sequence plays back. The pure state machine lives in sim/island.
    if s.crystalPuzzle.completed:
      s.showActionNotice("The crystals are quiet now.")
    else:
      var which = 0
      try:
        which = parseInt(action.targetName)
      except ValueError:
        which = 0
      case s.crystalPuzzle.crystalEnter(s.world.state.islandProgress,
                                        s.world.state.island, s.world.rng,
                                        which)
      of crystalWrong:
        s.showActionNotice("The crystals flicker and reset.")
      of crystalProgress:
        s.showActionNotice("The crystal answers.")
      of crystalRoundDone:
        s.showActionNotice("A longer sequence begins...")
      of crystalSolved:
        s.showActionNotice("The cave lights up! Walnuts: " &
          $s.world.state.island.goldenWalnutsFound & "/" & $TotalWalnuts)
        s.playSfx(sfxCoin)
      of crystalInvalid:
        s.showActionNotice("A crystal hums at " & action.targetName & ".")
    return true
  of mapActionCrystalActivate:
    if s.crystalPuzzle.completed:
      s.showActionNotice("The crystal cave is already solved.")
    elif s.crystalPuzzle.sequence.len == 0:
      # IslandWestCave1.cs:219-227: activate once, then the sequence plays.
      s.crystalPuzzle.crystalStart(s.world.rng)
      s.showActionNotice("The crystals begin to glow. Repeat the sequence!")
    else:
      s.showActionNotice("The crystals are still waiting for your answer.")
    return true
  of mapActionMailbox:
    # GameLocation.mailbox: consume one queued letter and show its Data/Mail
    # body (GameLocation.cs:10570-10614). The full viewer is simulated: the
    # notice carries the first line while mailLog keeps the whole letter.
    let letter = readMailbox(s.world.state.farmer.mail, s.content.mail)
    if not letter.consumed:
      s.showActionNotice("The mailbox is empty.")
    elif letter.text.len > 0:
      s.mailLog.add letter.text
      # LetterViewerMenu(mail, mailTitle): the full body opens in the viewer
      # instead of only the first line in the HUD notice.
      s.letterView.openLetter(letter.id, letter.text,
                              s.world.state.farmer.name)
    else:
      s.mailLog.add letter.id
      s.showActionNotice("Letter: " & letter.id)
    return true
  of mapActionMinecart:
    # MinecartTransport <network> [exclude] (GameLocation.cs:10240-10321).
    return s.openMinecartAt(
      if action.targetName.len > 0: action.targetName else: "Default",
      action.excludeDestination)
  of mapActionFixRaccoonStump:
    return s.fixRaccoonStumpAction()
  of mapActionBillboard:
    # GameLocation.cs:9810-9811: "Billboard 3" is the daily board, anything
    # else the calendar.
    s.openBillboard(action.targetName)
    return true
  of mapActionUnsupported:
    s.showActionNotice("Unavailable: " & action.name)
    return true

proc tryMapAction*(s: Session): bool =
  ## The ordinary use-button path: act on the tile in front of the farmer.
  s.tryMapActionAt(frontTile(int(s.world.state.farmer.positionX),
                             int(s.world.state.farmer.positionY),
                             movement.facing(s.world)))

proc tryTouchAction*(s: Session, ) =
  let standing = tileForStanding(int(s.world.state.farmer.positionX),
                                 int(s.world.state.farmer.positionY))
  if gLastTouchTileX < 0 or gLastTouchTileY < 0:
    gLastTouchTileX = standing.x
    gLastTouchTileY = standing.y
    let value = s.world.map.effectiveTileProperty("Back", standing.x,
                                                  standing.y, "TouchAction")
    if value.startsWith("Theater_Exit"):
      # MovieTheater map Back tiles 381/382 carry "Theater_Exit 95 51": step
      # out to the Town theater door. In the cinema debug venue the exterior
      # is the temporary Town-Theater map, so reload that instead of dropping
      # into the regular Town.
      if s.cinemaVenueActive:
        let venuePath = s.assetRoot & "/maps/Town-Theater.json"
        if fileExists(venuePath):
          useFestivalMap(s.world, loadMap(venuePath), 95 * 64, 52 * 64)
      else:
        beginWarp(locationTown, 95, 51, sfxDoorClose)
      return
    let action = parseTouchAction(value)
    if action.kind == mapActionLeaveIsland:
      # IslandSouth dock (IslandSouth.cs:749-760): the departure event returns
      # the farmer to Willy's shop. The yes/no prompt is not modelled.
      beginWarp(locationFishShop, 5, 9, sfxDoorClose)
      return
    if action.kind == mapActionDesertBus:
      # Desert.cs:410-427: ride back to the valley. busLeftToValley warps to
      # BusStop 22,10 (Desert.cs:452-457); the prompt is skipped.
      beginWarp(locationBusStop, 22, 10, sfxDoorClose)
      return
    if action.kind == mapActionPoolEntrance:
      # GameLocation.cs:3817-3843: dive in / climb out of the pool. The touch
      # tile owns the toggle; swimming then allows water tiles and runs the
      # idle stamina/health recovery (Farmer.cs:7844-7888).
      let swimming = toggleSwimming(s.world.swimming, s.world.swimTimerMs)
      s.world.state.farmer.positionY += (if swimming: 16.0'f32 else: 0.0'f32)
      s.playSfx(sfxWater)
      s.showActionNotice(if swimming: "You slip into the warm water."
                         else: "You climb out of the pool.")
      return
    if action.kind == mapActionChangeIntoSwimsuit:
      # GameLocation.cs:4010-4015 -> Farmer.changeIntoSwimsuit (:4226-4232).
      s.world.bathingClothes = true
      s.world.swimming = false
      s.playSfx(sfxSelect)
      s.showActionNotice("You change into a swimsuit.")
      return
    if action.kind == mapActionChangeOutOfSwimsuit:
      # GameLocation.cs:4016-4021 -> Farmer.changeOutOfSwimSuit (:4234-4244).
      s.world.bathingClothes = false
      s.world.swimming = false
      s.playSfx(sfxSelect)
      s.showActionNotice("You change back into your clothes.")
      return
    if action.kind == mapActionMensLocker or action.kind == mapActionWomensLocker:
      # GameLocation.cs:3806-3816 / :4002-4009: the wrong-gender tile shoves
      # the farmer back and shows a line; the right one is silent.
      let wantsMale = action.kind == mapActionMensLocker
      if (not s.world.state.farmer.female) != wantsMale:
        s.world.state.farmer.positionY += 4.0'f32
        s.showActionNotice(if wantsMale:
                             "This is the men's locker room."
                           else: "This is the women's locker room.")
      return
    if action.kind == mapActionWarp or action.kind == mapActionMagicWarp:
      if action.kind == mapActionMagicWarp and action.mailRequired.len > 0 and
         action.mailRequired notin s.world.state.farmer.mail.received:
        return
      let destination = locationFromName(action.targetName)
      if destination.isSome:
        beginWarp(destination.get, action.targetX, action.targetY)
  elif gLastTouchTileX != standing.x or gLastTouchTileY != standing.y:
    gLastTouchTileX = -1
    gLastTouchTileY = -1

# --- host glue: hooks, save and walk presentation ---------------------------

proc advanceWalkAnimation*(s: Session, up, down, left, right: bool) =
  ## Presentation-only walk cycle. A held direction keeps animating even when
  ## a wall blocks the step, mirroring Farmer.updateMovementAnimation, which
  ## keys off movementDirections rather than a successful MovePositionImpl.
  if not (up or down or left or right):
    s.walkTicks = 0
    s.walkPhase = 1
    return
  inc s.walkTicks
  if s.walkTicks >= WalkFrameTicks:
    s.walkTicks = 0
    s.walkPhase = (s.walkPhase + 1) mod WalkPhaseFrames.len

proc footstepSfx(s: Session): Sfx =
  ## The step cue for the farmer's current tile. FarmerSprite.cs:905-925 reads
  ## the Buildings layer's Type first and the Back layer as a fallback, and
  ## treats mines/caves as terrain-aware even though they are interiors.
  ## Winter grass is snowyStep (FarmerSprite.cs:916) and water without a Type
  ## property is waterSlosh (GameLocation.cs:7598-7601).
  let farmer = s.world.state.farmer
  let tileX = int(farmer.positionX) div 64
  let tileY = int(farmer.positionY) div 64
  var terrain = s.world.map.effectiveTileProperty("Buildings", tileX, tileY,
                                                  "Type")
  if terrain.len == 0:
    terrain = s.world.map.effectiveTileProperty("Back", tileX, tileY, "Type")
  let terrainAware = isOutdoor(s.musicPlace(gLocation)) or
                     gLocation == locationMine or gLocation == locationFarmCave
  case footstepSurface(terrain, terrainAware,
                       s.world.state.date.season == Winter, false)
  of fsThud: sfxThudStep
  of fsSandy: sfxSandyStep
  of fsStone: sfxStoneStep
  of fsGrass: sfxGrassStep
  of fsSnow: sfxSnowStep
  of fsWood: sfxWoodStep
  of fsWaterSlosh: sfxWaterSlosh

proc updateFootsteps*(s: Session, oldX, oldY: float32) =
  ## Integrate actual movement instead of counting ticks.  The test harness
  ## sends repeated short arrow taps, so a tick-counted step would reset during
  ## each release gap even though the farmer is walking.
  gStepDistance += abs(s.world.state.farmer.positionX - oldX) +
                   abs(s.world.state.farmer.positionY - oldY)
  if gStepDistance >= 80.0'f32:
    gStepDistance = 0.0'f32
    # One completed walk step feeds Game1.stats.StepsTaken, the cumulative
    # component of tomorrow's weather seed (_newDayAfterFade, Game1.cs:7854).
    inc s.world.state.farmer.stepsTaken
    s.playSfx(s.footstepSfx())


proc presentLocationView*(s: Session, view: var FarmView) =
  s.uploadTextureBank(view.bank)
  s.releaseTexturePixels(view.bank)

proc installLocationHooks*(s: Session, ) =
  locationHooks = LocationHooks(
    setStatus: proc(message: string) = s.setStatus(message),
    playSfx: proc(sfx: Sfx) = s.playSfx(sfx),
    refreshMusic: proc() = s.refreshMusic(),
    presentView: proc(view: var FarmView) = s.presentLocationView(view),
    uploadSlot: proc(slot: int, tex: var Texture) =
      s.uploadTextureValue(tex, slot))

proc installHostCallbacks*(s: Session, ) =
  ## Adapters from the platform ABI into host/services, so host/* keeps zero
  ## ps3_api imports. Sfx cues cross as ints (Sfx is declared in locations).
  host_services.installHostServices(host_services.HostServices(
    log: proc(message: string) = platformLog(message),
    pump: platformPump,
    playSfx: proc(cue: int) = s.playSfx(Sfx(cue)),
    textWidth: proc(text: string, scale: int): int =
      textWidth(fontSprite, text, vanillaScale(fontSprite, scale))))

proc currentSaveMeta(s: Session): SaveSlotMeta

proc saveNow*(s: Session, ) =
  if s.saveDocument.isNil or s.world.isNil:
    return
  if s.minigame.open:
    # A mid-game save keeps the wallet and the progress vanilla's SaveGame
    # would have written (AbigailGame.cs:1714-1748).
    s.world.state.farmer.clubCoins = s.minigame.captureClubCoins()
    if s.minigame.kind == mgkPrairieKing:
      s.world.state.farmer.jotpkProgress = s.minigame.captureJotpk()
  storeMineProgress(s.world.state)
  # The XML tree is dropped between saves (releaseDom) to keep ~37 MB of
  # parsed nodes off the PS3 heap while playing; setGameState needs it back.
  if s.saveDocument.root.isNil:
    discard s.saveDocument.ensureDom()
  s.saveDocument.setGameState(s.world.state)
  # A legacy single save.xml is adopted into the first free slot on the first
  # save (rename, not a 3.7 MB copy), so the saves folder becomes the source
  # of truth without writing at boot - the installed app home may not be
  # writable before the first frame.
  if s.saveSlot == 0:
    let free = findFreeSlot(s.installRoot)
    if free > 0:
      let summary = s.saveDocument.summary
      let moved = migrateLegacySave(s.installRoot, s.savePath, SaveSlotMeta(
        slot: free, farmerName: summary.farmerName,
        farmName: s.world.state.farmer.farmName, season: summary.season,
        day: summary.dayOfMonth, year: summary.year, money: summary.money,
        gameVersion: PortGameVersion, uniqueId: summary.uniqueIDForThisGame))
      if moved > 0:
        s.saveSlot = moved
        s.savePath = slotSavePath(s.installRoot, moved)
    if s.saveSlot == 0:
      # No legacy file (for example the packaged seed was adopted in memory):
      # still adopt a slot so the next save lands in the folder layout.
      let fallback = findFreeSlot(s.installRoot)
      if fallback > 0 and ensureSlotDir(s.installRoot, fallback):
        s.saveSlot = fallback
        s.savePath = slotSavePath(s.installRoot, fallback)
  # Hardware freeze probe: stamp the write so a suspend that invalidates the
  # app_home mount shows up as "saveNow start" with no matching end.
  platformLog("saveNow start")
  let xml = s.saveDocument.toXml()
  # Keep the previous document as save.xml_old (vanilla's BackupNameSuffix)
  # before replacing it, so a bad write can never lose the last good save.
  let saved = writeWithBackup(s.savePath, xml)
  platformLog("saveNow end")
  if saved:
    # Bytes + path let the next session compare against the save on disk.
    platformLog("save ok: " & $xml.len & " bytes -> " & s.savePath)
    if s.saveSlot > 0:
      discard writeSlotMeta(s.installRoot, s.saveSlot, s.currentSaveMeta())
      discard writeActiveSlot(s.installRoot, s.saveSlot)
    # The tree was only needed to serialize this save; drop it again so the
    # steady-state heap stays low until the next save rebuilds it.
    discard s.saveDocument.releaseDom()
    s.setStatus("Saved")
  else:
    # writeTextFile only returns a bool, so record the surrounding evidence:
    # the path, the expected size and what is left on disk.
    platformLog("save FAILED: " & s.savePath & " (" & $xml.len &
                " bytes expected; target " &
                (if pathExists(s.savePath): "exists" else: "missing") &
                ", temp file " &
                (if pathExists(s.savePath & ".tmp"): "left" else: "clean") & ")")
    s.setStatus("Save failed")

# --- social core ---------------------------------------------------------------
#
# NPC.checkAction's first-conversation-of-the-day grant lives in
# sim/dialogue.conversationFriendship (grantConversationFriendship,
# NPC.cs:2923-2937; Farmer.changeFriendship clamps the total, Farmer.cs:5589).
# talkToNpc below applies it and then opens the modal, so a repeat conversation
# the same day still shows the line but awards no extra points.


#
# Shop overlay: ui/shop_session owns the state and the rules (the same session
# the Linux host drives) and render/shop_view + drawShopPage draw it. One
# implementation for both hosts, so the two screens cannot drift apart.

proc fishingLocationNameFor*(kind: LocationKind): string =
  ## Data/Locations name of a map for the fish spot filter. Vanilla keys the
  ## fish data by GameLocation.Name (GameLocation.cs:13974-14042), so every
  ## registered location maps to its Data/Locations row; the splash point and
  ## cast target already require water, so interiors without water simply
  ## never fish. The old three-case version silently disabled splash points
  ## and location fish in Mountain/Forest/Beach/Sewer.
  locationDef(kind).name

proc fishingLocationName*(s: Session, ): string =
  ## Data/Locations name of the current map for the fish spot filter.
  fishingLocationNameFor(gLocation)

# --- the game tick -----------------------------------------------------------

# --- festival day (Feast of the Winter Star MVP) ------------------------------

proc festivalToday(s: Session): Option[FestivalInfo] =
  festivalOn(s.festivals, s.world.state.date)

proc festivalLatchKey(s: Session): string =
  festivalKey(s.world.state.date)

proc startFestivalSequence(s: Session, key: string): bool
  ## Forward declaration: applyEventEffects runs before the definition.

# --- event VM hosting -------------------------------------------------------

const
  ## Farmer.mostRecentBed default written by the save (save_xml.nim:4329-4330).
  ## `end bed` puts the player one tile below it (Event.cs:4508-4510).
  EventBedPixelX = 576
  EventBedPixelY = 576

proc eventActorLayer(s: Session): seq[EventActor] =
  ## Bridge the resolved Set-Up roster into VM actors. FestivalNamedActor.name
  ## is the Data/Characters internal name, which is exactly the name event
  ## scripts use in move/faceDirection/speak commands.
  for named in s.festivalActors:
    if named.name.len == 0:
      continue
    result.add EventActor(name: named.name, kind: akNpc,
                          px: float32(named.actor.tileX * PixelsPerTile),
                          py: float32(named.actor.tileY * PixelsPerTile),
                          facing: named.actor.direction, speed: 2,
                          visible: true)

proc scriptHeaderFarmer(script: string): tuple[tileX, tileY, facing: int] =
  ## setUpCharacters' farmer group (Event.cs:5832-5890).
  let header = parseFestivalScript(script)
  let farmer = parseCharactersHeader(header.characters)
  if farmer.isSome:
    (farmer.get.tileX, farmer.get.tileY, farmer.get.facing)
  else:
    (0, 0, 2)

proc scriptMapName(script: string): string =
  for command in parseFestivalScript(script).commands:
    if command.kind == ecChangeToTemporaryMap and command.args.len > 1:
      return command.args[1]

proc eventDayOfWeek(s: Session): string =
  ## Spring 1 year 1 is Monday; the cycle is 7 days over 112-day years.
  const names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
  let d = s.world.state.date
  let total = (d.year - 1) * 112 + ord(d.season) * 28 + (d.day - 1)
  names[((total mod 7) + 7) mod 7]

proc buildEventContext(s: Session): EventContext =
  ## Fill the pure evaluator from the live world. Sets are copied because the
  ## evaluator must not mutate gameplay state.
  result.locationName = locationName(gLocation)
  result.season = seasonName(s.world.state.date.season)
  result.day = s.world.state.date.day
  result.year = s.world.state.date.year
  result.daysPlayed = (s.world.state.date.year - 1) * 112 +
    ord(s.world.state.date.season) * 28 + s.world.state.date.day - 1
  result.timeOfDay = gClock.timeOfDay
  result.dayOfWeek = s.eventDayOfWeek()
  result.isRaining = s.world.state.isRaining
  result.weather = if s.world.state.isRaining: "Rain" else: "Sun"
  result.isFestivalDay = s.festivalToday().isSome
  result.money = s.world.state.farmer.money
  result.female = s.world.state.farmer.female
  for name, state in s.world.state.friendships:
    result.friendship[name] = state.points
    if state.status == friendMarried:
      result.spouseName = name
    elif state.status == friendDated or state.status == friendEngaged:
      result.datingNpcs.incl name
  # The typed Farmer.spouse is the authoritative partner (Farmer.cs:802); the
  # friendship loop above still runs so a pre-existing save keeps its map.
  if s.world.state.farmer.spouse.len > 0:
    result.spouseName = s.world.state.farmer.spouse
  result.hasPet = s.world.state.farmer.pet.isSome
  result.farmhouseUpgradeLevel = s.world.state.farmer.houseUpgradeLevel
  for mail in s.world.state.farmer.mail.received:
    result.mailReceived.incl mail
  for mail in s.world.state.farmer.mail.forTomorrow:
    result.mailForTomorrow.incl mail
  for eventId in s.world.state.farmer.eventsSeen:
    result.eventsSeen.incl eventId
  for eventId in s.eventsSeenSinceLastLocationChange:
    result.eventsSeenSinceLastLocationChange.incl eventId
  for slot in s.world.state.farmer.inventory.slots:
    if slot.isSome:
      let item = slot.get
      result.items[item.itemId] = result.items.getOrDefault(item.itemId) + item.stack
  var free = 0
  for slot in s.world.state.farmer.inventory.slots:
    if slot.isNone:
      inc free
  result.freeInventorySlots = free
  result.tileX = int(s.world.state.farmer.positionX) div PixelsPerTile
  result.tileY = int(s.world.state.farmer.positionY) div PixelsPerTile

proc syncFestivalActorsFromVm(s: Session) =
  ## The renderer still draws festivalActors, so mirror the VM's moved actors
  ## back into the roster after every step.
  if not s.eventIsFestival:
    return
  for i in 0 ..< s.festivalActors.len:
    let index = s.eventVm.findActor(s.festivalActors[i].name)
    if index < 0:
      continue
    let actor = s.eventVm.actors[index]
    s.festivalActors[i].actor.tileX = actorTileX(actor)
    s.festivalActors[i].actor.tileY = actorTileY(actor)
    s.festivalActors[i].actor.direction = actor.facing

proc eventDialogueUp(s: Session): bool =
  s.eventLine.len > 0

proc eventSfx(name: string): Sfx =
  ## Map a vanilla sound cue name (the string passed to Game1.playSound by
  ## event commands) onto the staged Sfx table. Only cues the port has audio
  ## for resolve; everything else stays sfxNone and is silent, not wrong.
  case name.toLowerAscii
  of "coin": sfxCoin
  of "smallselect": sfxSelect
  of "bigselect", "bigdeslect": sfxBigSelect
  of "cancel": sfxCancel
  of "harvest": sfxHarvest
  of "hoehit": sfxHoe
  of "wateringcan": sfxWater
  of "seeds": sfxSeeds
  of "pickupitem": sfxPickup
  of "dooropen": sfxDoorOpen
  of "doorclose": sfxDoorClose
  of "busdooropen": sfxBusDoor
  of "toolswap": sfxToolSwap
  of "ship": sfxShip
  of "cowboy_footstep": sfxFootstep
  of "grassystep": sfxGrassStep
  of "woodystep": sfxWoodStep
  of "stonestep": sfxStoneStep
  of "sandystep": sfxSandyStep
  of "thudstep": sfxThudStep
  of "cowboy_gunshot": sfxGunshot
  of "mouseclick": sfxMouseClick
  of "duck": sfxDuck
  of "fishslap": sfxFishSlap
  of "moss_cut": sfxMossCut
  of "springbirds": sfxBirds
  of "crickets": sfxCrickets
  of "rainsound": sfxRainSound
  # Wave 9: the rest of the wave8 bank. Event scripts name these directly
  # (`playSound thunder`, `hammer`, `waterSlosh`, combat cues).
  of "snowystep": sfxSnowStep
  of "waterslosh": sfxWaterSlosh
  of "axchop": sfxAxe
  of "hammer": sfxHammer
  of "thunder": sfxThunder
  of "thunder_small": sfxThunderSmall
  of "swordswipe": sfxSwordSwipe
  of "daggerswipe": sfxDaggerSwipe
  of "clubswipe": sfxClubSwipe
  of "hitenemy": sfxHitEnemy
  of "monsterdead": sfxMonsterDead
  of "slimehit": sfxSlimeHit
  of "slimedead": sfxSlimeDead
  of "shadowhit": sfxShadowHit
  of "shadowdie": sfxShadowDie
  of "skeletonhit": sfxSkeletonHit
  of "skeletondie": sfxSkeletonDie
  of "serpenthit": sfxSerpentHit
  of "serpentdie": sfxSerpentDie
  of "magma_sprite_hit": sfxMagmaHit
  of "magma_sprite_die": sfxMagmaDie
  of "rockgolemhit": sfxRockGolemHit
  of "rockgolemdie": sfxRockGolemDie
  of "clubhit": sfxClubHit
  of "dirtyhit": sfxDirtyHit
  of "cowboy_monsterhit": sfxCowboyHit
  of "cowboy_monsterdie": sfxCowboyDie
  # Wave 17 animal-tool cues (MilkPail.cs:46, Shears.cs:51).
  of "milking": sfxMilking
  of "scissors": sfxScissors
  else: sfxNone

proc resolveEventScript(s: Session, key: string): Option[string] =
  ## Fork/SwitchEvent lookup (Event.cs:1836-1901): a festival field first when
  ## the event is a festival, then a Data/Events row by id.
  if s.eventIsFestival and s.eventVm.festivalId.len > 0:
    let row = s.festivalDataset.festivalData(s.eventVm.festivalId)
    if row.isSome:
      let script = scriptForYear(row.get, key, s.world.state.date.year)
      if script.isSome:
        return script
  let row = s.eventsData.anyRowById(key)
  if row.isSome:
    return some(row.get.script)
  none(string)

proc setViewportBoundsForEvent*(s: Session) =
  ## Hand the VM the real map and screen size so `viewport` can compute
  ## vanilla's centred/clamped camera origin (Event.cs:3552-3595).
  s.eventVm.setViewportBounds(s.world.map.width * PixelsPerTile,
                              s.world.map.height * PixelsPerTile,
                              s.screenWidth, s.screenHeight)

proc rememberEventOrigin(s: Session) =
  if s.eventTempMapActive:
    return
  s.eventOriginLocation = gLocation
  s.eventOriginX = int(s.world.state.farmer.positionX)
  s.eventOriginY = int(s.world.state.farmer.positionY)
  s.eventTempMapActive = true

proc applyEventEffects(s: Session, effects: seq[EventEffect]) =
  ## Host side of the pure VM: map effects onto world, inventory, audio and the
  ## event dialogue overlay. Anything the port cannot present is dropped with
  ## the command already advanced, so a real script keeps running.
  for effect in effects:
    case effect.kind
    of efMusic:
      s.eventMusic = effect.text
      audioMusic(effect.text)
      s.musicPlaying = effect.text
    of efStopMusic:
      s.eventMusic = ""
    of efWarp:
      if effect.text == "farmer":
        s.world.state.farmer.positionX = float32(effect.x * PixelsPerTile)
        s.world.state.farmer.positionY = float32(effect.y * PixelsPerTile)
        if effect.facing >= 0:
          s.world.state.farmer.facing = effect.facing
    of efDialogue:
      s.eventLine = effect.text
    of efQuestion:
      s.eventLine = effect.text
      s.eventChoices = effect.choices
      s.eventChoice = 0
    of efPlayerControl:
      if s.eventIsFestival:
        s.world.festival.playerControl = true
        s.world.festival.phase = fpRunning
    of efEnd:
      ## Event.endBehaviors world changes (Event.cs:4480-4742). The VM already
      ## applied the actor-visible parts; here the host moves the farmer or
      ## schedules the overnight pass.
      let endArgs = effect.text.splitWhitespace()
      let endKind = if endArgs.len > 0: endArgs[0].toLowerAscii else: ""
      case endKind
      of "bed":
        s.world.state.farmer.positionX = float32(EventBedPixelX)
        s.world.state.farmer.positionY = float32(EventBedPixelY + 64)
        s.world.state.farmer.facing = 2
      of "newday":
        s.eventEndNewDay = true
      of "begingame":
        ## Event.cs:4700-4710: gameMode 3, exit to FarmHouse 9 9, NewDay.
        ## The port reuses the overnight path (performSleep) for the day
        ## transition; the FarmHouse 9 9 tile is where performSleep lands.
        s.eventEndNewDay = true
      of "wedding":
        ## Event.cs:4630-4668: exit to the home porch on the Farm. The spouse
        ## warp/schedule reset is not modelled (no marriage NPC controller).
        s.eventTempMapActive = false
        useLocation(s.world, locationFarm,
                    marriage.WeddingExitTileX * PixelsPerTile,
                    marriage.WeddingExitTileY * PixelsPerTile)
        s.world.state.farmer.positionX =
          float32(marriage.WeddingExitTileX * PixelsPerTile)
        s.world.state.farmer.positionY =
          float32(marriage.WeddingExitTileY * PixelsPerTile)
        s.world.state.farmer.facing = 2
      of "islanddepart":
        ## Event.cs:4712-4740: Beach -> Town (54,109); Town -> BusStop
        ## (43,23); otherwise BoatTunnel (6,9), which the port has no map for.
        s.eventTempMapActive = false
        if gLocation == locationBeach:
          useLocation(s.world, locationTown, 54 * PixelsPerTile,
                      109 * PixelsPerTile)
          s.world.state.farmer.positionX = float32(54 * PixelsPerTile)
          s.world.state.farmer.positionY = float32(109 * PixelsPerTile)
        elif gLocation == locationTown:
          useLocation(s.world, locationBusStop, 43 * PixelsPerTile,
                      23 * PixelsPerTile)
          s.world.state.farmer.positionX = float32(43 * PixelsPerTile)
          s.world.state.farmer.positionY = float32(23 * PixelsPerTile)
        else:
          s.setStatus("islandDepart: BoatTunnel not available")
      of "maru1":
        ## Event.cs:4622-4628: warp out after the fade.
        if not s.eventIsFestival:
          s.eventTempMapActive = false
          useLocation(s.world, locationFarm,
                      marriage.WeddingExitTileX * PixelsPerTile,
                      marriage.WeddingExitTileY * PixelsPerTile)
      of "leo":
        ## Event.cs:4496-4504: queue the move mail (the multiplayer request
        ## has no team to fire at in single player).
        if "leoMoved" notin s.world.state.farmer.mail.received:
          s.world.state.farmer.mail.received.add "leoMoved"
      of "credits":
        ## Event.cs:4712-4718: credits switch gameMode to 10 and play the
        ## wedding track. Open the AboutMenu-style page over Strings\credits;
        ## it freezes the world until the player pages back out.
        s.openCredits()
        s.setStatus("Credits")
      else:
        discard
      if s.eventIsFestival:
        s.world.festival.phase = fpDone
        s.world.festival.timeOfDayAfterFade = s.eventVm.timeOfDayAfterFade
        if s.world.festival.timeOfDayAfterFade == 0:
          s.world.festival.timeOfDayAfterFade =
            festivalTimeAfterFade(s.world.festival.festivalId)
        s.world.festival.exitLocation = s.eventVm.exitLocation
        s.world.festival.exitTileX = s.eventVm.exitTileX
        s.world.festival.exitTileY = s.eventVm.exitTileY
        s.world.festival.exitFreezeMs = s.eventVm.exitFreezeMs
    of efAddItem:
      discard add(s.world.state.farmer.inventory,
                  ItemStack(itemType: "Object", itemId: effect.text,
                            stack: max(1, effect.durationMs)))
    of efRemoveItem:
      var left = max(1, effect.durationMs)
      var inv = s.world.state.farmer.inventory
      for i in 0 ..< inv.slots.len:
        if left <= 0:
          break
        if inv.slots[i].isSome and inv.slots[i].get.itemId == effect.text:
          var item = inv.slots[i].get
          let take = min(left, item.stack)
          item.stack -= take
          left -= take
          inv.slots[i] = if item.stack <= 0: none(ItemStack) else: some(item)
      s.world.state.farmer.inventory = inv
    of efMoney:
      s.world.state.farmer.money += int64(effect.durationMs)
    of efFriendship:
      var state = s.world.state.friendships.getOrDefault(effect.text)
      state.points += effect.durationMs
      s.world.state.friendships[effect.text] = state
    of efSound:
      let sfx = eventSfx(effect.text)
      if sfx != sfxNone:
        s.playSfx(sfx)
    of efMail:
      if effect.text.len > 0 and effect.text notin s.world.state.farmer.mail.received:
        s.world.state.farmer.mail.received.add effect.text
    of efMailReceived:
      if effect.text.len > 0:
        if effect.flipped:
          var kept: seq[string] = @[]
          for mail in s.world.state.farmer.mail.received:
            if mail != effect.text:
              kept.add mail
          s.world.state.farmer.mail.received = kept
        elif effect.text notin s.world.state.farmer.mail.received:
          s.world.state.farmer.mail.received.add effect.text
    of efHostMail, efMailToday:
      if effect.text.len > 0:
        if effect.kind == efMailToday:
          if effect.text notin s.world.state.farmer.mail.forTomorrow:
            s.world.state.farmer.mail.forTomorrow.add effect.text
        elif effect.text notin s.world.state.farmer.mail.received:
          s.world.state.farmer.mail.received.add effect.text
    of efQuest:
      if effect.flipped:
        var index = -1
        for i, quest in s.world.state.farmer.questLog:
          if quest.id == effect.text:
            index = i
            break
        if index >= 0:
          s.world.state.farmer.questLog.delete(index)
        s.setStatus("Quest removed: " & effect.text)
      else:
        if s.questEngine.accept(s.world.state.farmer.questLog, effect.text):
          s.setStatus("Quest: " & effect.text)
        else:
          s.setStatus("Quest already active: " & effect.text)
    of efDoAction:
      ## DefaultCommands.DoAction (Event.cs:757-780): run the map action on the
      ## script tile exactly like the player pressing use there.
      discard s.tryMapActionAt((x: effect.x, y: effect.y))
    of efEventSeen:
      ## EventSeen toggles Farmer.eventsSeen (Event.cs:3684-3689); flipped
      ## means the optional bool argument was false.
      if effect.text.len > 0:
        if effect.flipped:
          s.world.state.farmer.eventsSeen.excl effect.text
        else:
          s.world.state.farmer.eventsSeen.incl effect.text
    of efFestivalSequenceEnd:
      # Event.festivalUpdate swaps the minigame script for afterEggHunt /
      # afterIceFishing when the timer expires (Event.cs:11100-11216). Keep
      # the score visible even when the row has no after script.
      s.setStatus("Festival score: " & $s.eventVm.festivalScore)
      if not s.startFestivalSequence(effect.text):
        # No after script in this year's row: hand control back so the
        # festival stays open until the player leaves through the border,
        # instead of ending the whole day when the timer expires.
        s.eventVm.phase = epPlayerControl
        s.eventVm.playerControl = true
    of efChangeLocation:
      let target = locationFromName(effect.text)
      if target.isSome:
        s.rememberEventOrigin()
        useLocation(s.world, target.get,
                    int(s.world.state.farmer.positionX),
                    int(s.world.state.farmer.positionY))
        s.eventVm.confirmLocationChange()
      else:
        s.eventVm.declineScriptRequest("changeLocation: unknown location '" &
                                       effect.text & "'")
    of efChangeMap:
      ## changeToTemporaryMap (Event.cs:2885-2910). A festival map is already
      ## swapped by startFestival; a local event either names a known location
      ## or a map file the asset dump staged.
      if not s.eventIsFestival:
        let asLocation = locationFromName(effect.text)
        if asLocation.isSome:
          s.rememberEventOrigin()
          useLocation(s.world, asLocation.get,
                      int(s.world.state.farmer.positionX),
                      int(s.world.state.farmer.positionY))
        else:
          let path = s.assetRoot & "/maps/" & effect.text & ".json"
          if fileExists(path):
            s.rememberEventOrigin()
            let map = loadMap(path)
            useFestivalMap(s.world, map,
                           int(s.world.state.farmer.positionX),
                           int(s.world.state.farmer.positionY))
          else:
            s.setStatus("Event map not available: " & effect.text)
    of efScriptRequest:
      let script = s.resolveEventScript(effect.text)
      if script.isSome:
        s.eventVm.supplyScript(script.get)
      else:
        s.eventVm.declineScriptRequest("can't load event script '" &
                                       effect.text & "'")
    of efStartEvent:
      ## $v <eventId> from a dialogue page (Dialogue.cs:939-960). Vanilla calls
      ## Game1.PlayEvent after the dialogue closes; starting the script in
      ## place is the port's equivalent. Preconditions are not rechecked here.
      let script = s.resolveEventScript(effect.text)
      if script.isSome:
        s.eventVm.supplyScript(script.get)
      else:
        s.setStatus("Event not available: " & effect.text)
    of efWarpOut:
      ## `end warpOut` sends the farmer home (Event.cs:4750-4770). Festivals
      ## already have their own exit warp in endFestival; a local wedding
      ## walks out of the FarmHouse onto the Farm porch spot.
      if not s.eventIsFestival:
        useLocation(s.world, locationFarm,
                    marriage.WeddingExitTileX * PixelsPerTile,
                    marriage.WeddingExitTileY * PixelsPerTile)
        s.world.state.farmer.positionX =
          float32(marriage.WeddingExitTileX * PixelsPerTile)
        s.world.state.farmer.positionY =
          float32(marriage.WeddingExitTileY * PixelsPerTile)
        s.world.state.farmer.facing = 2
    of efChangePortrait:
      ## Event `changePortrait` handoff (Event.cs:2666-2689). The event VM
      ## already stores the suffix on the actor; mirror it into the
      ## DialogueBox resolver's override so a box opened while the override is
      ## live asks for Portraits\<name>_<suffix>. armSpeakerContext still
      ## clears it for ordinary conversations, which is DIALOGUE's policy.
      gDialoguePortraitOverride =
        if effect.choices.len > 0: effect.choices[0] else: ""
    of efPositionOffset, efMakeInvisible, efMakeVisible, efEmote,
       efTemporarySprite, efRemoveTemporarySprites, efFade, efGlobalFade,
       efGlobalFadeToClear, efGlobalFadeViewport, efViewport, efSetRunning,
       efSkip, efNone, efStopSound,
       efTextAboveHead, efItemAboveHead, efAction, efAddObject, efRemoveObject,
       efAddProp, efRemoveTile, efChangeMapTile, efGlow, efStopGlowing, efShake,
       efAmbientLight, efBgColor, efScreenFlash, efJump, efWorldState,
       efQuestionAnswered, efGainSkill, efAddCookingRecipe,
       efAddCraftingRecipe, efSpecialOrder, efAwardFestivalPrize, efCutscene,
       efCave, efUpdateMinigame, efStartJittering, efStopJittering,
       efAddLantern, efRustyKey, efSwimming, efStopSwimming, efTutorialMenu,
       efAnimalNaming, efCatQuestion, efElliottBookTalk, efRequestMovieEnd,
       efRestoreStashedItem, efAttachCharacterToTempSprite, efWaitForTempSprite,
       efSpecificTemporarySprite, efTossConcession, efPlayPetSound, efMineDeath,
       efHospitalDeath, efShowItemsLost, efBeginSimultaneous,
       efEndSimultaneous, efResetVariable, efBroadcastEvent,
       efAddConversationTopic, efDump, efChangeName, efChangeSprite,
       efExtendSourceRect, efDrawOffset, efHideShadow,
       efAnimateHeight, efFarmerEat, efStopRunning, efEyes, efShowKissFrame,
       efPlayFramesAhead:
      discard
  s.syncFestivalActorsFromVm()

proc stepEventVm(s: Session, dtMs = 16): bool =
  ## Step the event VM once and apply its effects. True while an event owns
  ## the pad (the VM is not done and has not handed control back).
  if not s.eventActive:
    return false
  # Seed fork's flag sets from the save once per VM, mirroring the
  # Game1.player.mailReceived/dialogueQuestionsAnswered lookups
  # (Event.cs:1811-1827). questionsAnswered has no typed save field yet, so
  # only mail is seeded; the command still tracks answers made this event.
  if not s.eventVm.playerFlagsKnown:
    var mail: seq[string] = @[]
    for flag in s.world.state.farmer.mail.received:
      mail.add flag
    s.eventVm.seedPlayerFlags(mail)
  let effects = s.eventVm.stepEvent(dtMs)
  s.applyEventEffects(effects)
  s.syncCustomEventArt()
  ## The event owns the screen fade while it runs: globalFade/globalFadeToClear
  ## animate vm.fadeLevel and drawFrame paints gFade as a full-screen blend, so
  ## the fade is real and gradual instead of an instant jump.
  gFade = s.eventVm.fadeAlpha()
  s.eventActive = s.eventVm.phase notin {epDone} 
  s.eventActive

proc startFestival(s: Session): bool =
  ## Entering the festival location inside the window starts the event, like
  ## GameLocation.checkForEvents calling Event.tryToLoadFestival
  ## (GameLocation.cs:15651-15665). One festival per day: after the player
  ## confirms the exit the latch keeps Town from re-opening it.
  if s.world.festival.phase != fpInactive:
    return false
  let info = s.festivalToday()
  if info.isNone:
    return false
  let fest = info.get
  if fest.setUp.len == 0 or fest.locationName.len == 0:
    return false
  if s.festivalLatch == s.festivalLatchKey:
    return false
  if locationName(gLocation) != fest.locationName:
    return false
  if not festivalOpenAt(fest, gClock.timeOfDay):
    return false
  # Structural Data/Festivals row: the Set-Up and mainEvent scripts cycle
  # through their _yN variants (Event.TryGetFestivalDataForYear,
  # Event.cs:4417-4443), so year 2+ can differ from the bare key.
  let year = s.world.state.date.year
  var row = FestivalDataRow(id: fest.id,
                            structural: initTable[string, string](),
                            dialogueRows: initTable[string, string]())
  if s.festivalDataset.rows.hasKey(fest.id):
    row = s.festivalDataset.rows[fest.id]
  var setUpScript = fest.setUp
  if row.setUpForYear(year).isSome:
    setUpScript = row.setUpForYear(year).get
  if setUpScript.len == 0:
    return false
  var mainEventScript = ""
  if row.mainEventForYear(year).isSome:
    mainEventScript = row.mainEventForYear(year).get
  let script = parseFestivalScript(setUpScript)
  var mapName = scriptMapName(setUpScript)
  if row.temporaryMapForYear(year).isSome:
    mapName = row.temporaryMapForYear(year).get
  # A festival's temporary map is a separate ARQF asset (Town-EggFestival,
  # Beach-Luau, ...). Only Town-Christmas is staged in this checkout, so when
  # the map is missing the festival runs on the location's own map instead
  # (documented fallback: Town/Forest/Beach already exist as playable maps).
  var map: GameMap
  var usedFestivalMap = false
  if mapName.len > 0:
    if s.festivalMapLoaded and s.festivalMap.name == mapName:
      map = s.festivalMap
      usedFestivalMap = true
    else:
      let path = s.assetRoot & "/maps/" & mapName & ".json"
      if fileExists(path):
        map = loadMap(path)
        s.festivalMap = map
        s.festivalMapLoaded = true
        usedFestivalMap = true
  if not usedFestivalMap:
    map = s.world.map
    mapName = map.name
  let layer = actorLayer(map, "Set-Up")
  let originX = int(s.world.state.farmer.positionX)
  let originY = int(s.world.state.farmer.positionY)
  let originFacing = int(s.world.state.farmer.facing)
  s.festivalActors.setLen(0)
  if layer.isSome:
    for actor in parseActorLayer(layer.get):
      s.festivalActors.add FestivalNamedActor(
        actor: actor,
        name: npcFestivalActorName(s.npcHandle, actor.actorIndex))
  let farmer = scriptHeaderFarmer(setUpScript)
  let spawnX = max(0, min(map.width - 1, farmer.tileX))
  let spawnY = max(0, min(map.height - 1, farmer.tileY))
  if usedFestivalMap:
    useFestivalMap(s.world, map, spawnX * 64, spawnY * 64)
  else:
    # Same map, new festival spot: no texture rebind and no location swap.
    s.world.state.farmer.positionX = float32(spawnX * 64)
    s.world.state.farmer.positionY = float32(spawnY * 64)
  s.world.state.farmer.facing = farmer.facing
  # The legacy FestivalEventState stays the renderer-facing summary, but the
  # commands now run in the real VM (sim/event_commands) instead of the
  # hardcoded MVP applyFestivalCommand path.
  s.world.festival = FestivalEventState(
    phase: fpRunning, music: script.music, camera: script.camera,
    mapName: mapName, farmerTileX: spawnX, farmerTileY: spawnY,
    farmerFacing: farmer.facing, originLocation: locationName(gLocation),
    originX: originX, originY: originY, originFacing: originFacing,
    festivalId: fest.id)
  s.festivalPlan = planFor(fest.id, fest.displayName, fest.locationName,
                           fest.startTime, fest.endTime, setUpScript,
                           mainEventScript, year)
  s.festivalMainEventStarted = false
  s.festivalSoup.setLen(0)
  s.festivalGrange = default(array[9, GrangeEntry])
  s.festivalGrangeCount = 0
  s.eventVm = initEventVm(setUpScript, spawnX, spawnY,
                          farmer.facing, isFestival = true,
                          festivalId = fest.id,
                          actorLayer = s.eventActorLayer())
  s.setViewportBoundsForEvent()
  s.eventActive = true
  s.eventIsFestival = true
  s.eventMusic = ""
  s.eventLine = ""
  s.eventChoices = @[]
  discard s.stepEventVm(0)
  s.world.festival.playerControl = s.eventVm.playerControl
  s.playSfx(sfxSelect)
  s.setStatus("Festival: " & fest.displayName)
  true

proc endFestival(s: Session) =
  ## "Yes" on the exit confirmation: endBehaviors + exitEvent. Vanilla jumps
  ## the clock to timeOfDayAfterFade (2200, or 2400 for summer28/fall27) and
  ## warps the player to the Farm farmhouse entry (Event.cs:4775-4781,
  ## Farm.cs:1527-1543). The origin is only a fallback for a script that never
  ## reached an `end` command.
  let state = s.world.festival
  var target = locationFarm
  let entry = festivalExitTile()
  var tileX = entry.x
  var tileY = entry.y
  var exitTime = state.timeOfDayAfterFade
  if state.exitLocation.len > 0:
    let found = locationFromName(state.exitLocation)
    if found.isSome:
      target = found.get
    tileX = state.exitTileX
    tileY = state.exitTileY
  elif state.festivalId.len > 0:
    # Exiting early through the border prompt still runs exitEvent
    # (Event.cs:4775-4781): same time jump and farmhouse warp.
    if exitTime <= 0:
      exitTime = festivalTimeAfterFade(state.festivalId)
  else:
    let found = locationFromName(state.originLocation)
    if found.isSome:
      target = found.get
    tileX = state.originX div 64
    tileY = state.originY div 64
  if exitTime > 0:
    gClock.timeOfDay = exitTime
  useLocation(s.world, target, tileX * 64, tileY * 64)
  s.world.state.farmer.positionX = float32(tileX * 64)
  s.world.state.farmer.positionY = float32(tileY * 64)
  s.world.state.farmer.facing = 2
  s.festivalLatch = s.festivalLatchKey
  s.festivalActors.setLen(0)
  s.festivalPromptOpen = false
  s.world.festival = FestivalEventState(phase: fpInactive)
  s.eventActive = false
  s.eventIsFestival = false
  s.eventTempMapActive = false
  s.eventAnimBound = false
  s.eventAnimSlot = -1
  s.eventMusic = ""
  s.eventLine = ""
  s.eventChoices = @[]
  gFade = 0
  s.playSfx(sfxBigSelect)
  s.setStatus("Left the festival")

proc ensureScriptActors(s: Session, vm: var EventVm, script: string) =
  ## When the festival temporary map is not staged there is no Set-Up layer,
  ## so a mainEvent that moves an actor would stall on a missing name
  ## (Event.executeCommand's move is synchronous in this VM). Create the
  ## addressed actors at the farmer's tile so the script keeps running; they
  ## are VM-only and never drawn.
  let spawnX = int(s.world.state.farmer.positionX) div PixelsPerTile
  let spawnY = int(s.world.state.farmer.positionY) div PixelsPerTile
  const actorVerbs = ["move", "moveto", "warp", "facedirection", "speed",
                      "animate", "showframe", "positionoffset", "emote",
                      "jump"]
  for part in script.split('/'):
    let tokens = part.splitWhitespace()
    if tokens.len < 2 or tokens[0].toLowerAscii notin actorVerbs:
      continue
    var names: seq[string] = @[]
    if tokens[0].toLowerAscii == "move":
      var i = 1
      while i < tokens.len:
        names.add tokens[i]
        i += 4
    else:
      names.add tokens[1]
    for name in names:
      if name.len == 0 or name == "farmer" or name == "otherFarmers":
        continue
      if name.allCharsInSet({'0' .. '9', '-'}):
        continue
      if vm.findActor(name) < 0:
        vm.actors.add EventActor(name: name, kind: akNpc,
                                 px: float32(spawnX * PixelsPerTile),
                                 py: float32(spawnY * PixelsPerTile),
                                 facing: 2, speed: 2, visible: true)

proc startFestivalSequence(s: Session, key: string): bool =
  ## Load a follow-up festival script (afterEggHunt/afterIceFishing) for this
  ## year. False when the row has no such variant, leaving the current VM to
  ## continue with the commands that follow the minigame.
  if not s.festivalDataset.rows.hasKey(s.festivalPlan.id):
    return false
  let year = s.world.state.date.year
  let script = s.festivalDataset.rows[s.festivalPlan.id].scriptForYear(key, year)
  if script.isNone or script.get.len == 0:
    return false
  let farmer = s.world.state.farmer
  let tx = int(farmer.positionX) div PixelsPerTile
  let ty = int(farmer.positionY) div PixelsPerTile
  s.eventVm = initEventVm(script.get, tx, ty, int(farmer.facing),
                          isFestival = true, festivalId = s.festivalPlan.id,
                          actorLayer = s.eventActorLayer())
  s.ensureScriptActors(s.eventVm, script.get)
  s.eventActive = true
  discard s.stepEventVm(0)
  true

proc startFestivalMainEvent(s: Session): bool =
  ## Event.tryToLoadFestival's mainEvent: the ceremony script that runs after
  ## the player talks to the festival host in the Set-Up phase. Replaces the
  ## Set-Up VM, exactly like eventCommands being swapped for the main event.
  if s.festivalMainEventStarted:
    return false
  if not s.festivalPlan.hasMainEvent:
    return false
  if not s.festivalDataset.rows.hasKey(s.festivalPlan.id):
    return false
  let year = s.world.state.date.year
  let script = s.festivalDataset.rows[s.festivalPlan.id].mainEventForYear(year)
  if script.isNone or script.get.len == 0:
    return false
  let farmer = s.world.state.farmer
  let tx = int(farmer.positionX) div PixelsPerTile
  let ty = int(farmer.positionY) div PixelsPerTile
  s.syncFestivalActorsFromVm()
  s.eventVm = initEventVm(script.get, tx, ty, int(farmer.facing),
                          isFestival = true, festivalId = s.festivalPlan.id,
                          actorLayer = s.eventActorLayer())
  s.ensureScriptActors(s.eventVm, script.get)
  s.festivalMainEventStarted = true
  s.eventActive = true
  s.eventLine = ""
  s.eventChoices = @[]
  discard s.stepEventVm(0)
  true

proc consumeSelectedItem(s: Session): Option[ItemStack] =
  ## Take one unit from the selected hotbar slot, leaving the rest of the
  ## stack in place (Event.addItemToLuauSoup, Event.cs:13365-13378).
  let index = s.world.selectedSlot
  var inventory = s.world.state.farmer.inventory
  if index < 0 or index >= inventory.slots.len or inventory.slots[index].isNone:
    return none(ItemStack)
  result = inventory.slots[index]
  var item = result.get
  dec item.stack
  inventory.slots[index] = if item.stack <= 0: none(ItemStack) else: some(item)
  s.world.state.farmer.inventory = inventory

proc isMayorShorts(item: ItemStack): bool =
  ## Event.IsItemMayorShorts (Event.cs:13328-13336): (O)789 or (O)71.
  item.itemId == "789" or item.itemId == "71"

proc festivalIngredient(s: Session, item: ItemStack): SoupIngredient =
  let data = s.content.objects.getOrDefault(item.itemId)
  SoupIngredient(
    quality: item.quality,
    price: (if item.price > 0: item.price else: data.price),
    edibility: data.edibility,
    mayorShorts: isMayorShorts(item))

proc festivalGrangeEntry(s: Session, item: ItemStack): GrangeEntry =
  let data = s.content.objects.getOrDefault(item.itemId)
  GrangeEntry(present: true, quality: item.quality,
              sellPrice: (if item.price > 0: item.price else: data.price),
              category: data.category,
              mayorShorts: isMayorShorts(item))

proc tryFestivalTileAction(s: Session, tx, ty: int): bool =
  ## Festival-map actions that the generic Action parser does not know.
  ## Their names come from the temporary maps (Luau pot, Fair grange slots,
  ## egg props); on the location fallback map they never match. Returns false
  ## so an ordinary tile keeps its normal behaviour.
  if s.festivalPlan.id == "fall16":
    # Event.checkAction's Fair booth switch (Event.cs:12220-12325) keys the
    # booths by Buildings tile index, not by an Action property.
    let tile = s.world.map.tileAt("Buildings", tx, ty)
    if tile.present:
      case tile.index
      of 308, 309:
        # Wheel booth: vanilla asks Orange/Green/I then a number. The port has
        # no NumberSelectionMenu, so it bets min(100, wallet) with the normal
        # (not flipped) payout half.
        let wager = min(100, s.eventVm.festivalScore)
        if wager <= 0:
          s.showActionNotice("You need star tokens to spin the wheel.")
        elif s.openMinigame(mgkWheelSpin, wager = wager):
          s.minigame.tokens = s.eventVm.festivalScore
        return true
      of 501, 502:
        # Fishing contest: 50g entry (Event.cs:12857-12865).
        if s.world.state.farmer.money < 50:
          s.showActionNotice("You need 50g to enter the fishing contest.")
        else:
          s.world.state.farmer.money -= 50
          if s.openMinigame(mgkFairFishing):
            s.minigame.tokens = s.eventVm.festivalScore
        return true
      of 540:
        # Strength test (Event.cs:12305-12320).
        if s.openMinigame(mgkStrength):
          s.minigame.tokens = s.eventVm.festivalScore
        return true
      else:
        discard
  let raw = s.world.map.effectiveTileProperty("Buildings", tx, ty, "Action")
  if raw.len == 0:
    return false
  let verb = raw.splitWhitespace()[0].toLowerAscii
  case verb
  of "luausoup", "soup":
    # Mayor's shorts are put back in the inventory instead of consumed
    # (Event.cs:13358-13368).
    let peek = s.world.selectedItem()
    if peek.isSome and isMayorShorts(peek.get):
      s.festivalSoup.add s.festivalIngredient(peek.get)
    else:
      let item = s.consumeSelectedItem()
      if item.isNone:
        return true
      s.festivalSoup.add s.festivalIngredient(item.get)
    let verdict = soupVerdict(s.festivalSoup)
    s.setStatus("Luau soup: reaction " & $verdict.tier)
    true
  of "grangedisplay", "grange":
    if s.festivalGrangeCount >= s.festivalGrange.len:
      return true
    let item = s.consumeSelectedItem()
    if item.isNone:
      return true
    s.festivalGrange[s.festivalGrangeCount] = s.festivalGrangeEntry(item.get)
    inc s.festivalGrangeCount
    s.setStatus("Grange display: " & $s.festivalGrangeCount & "/9")
    true
  of "egg", "festivalegg":
    # Event.checkAction's egg-prop collision (Event.cs:12684-12693) adds one
    # point per egg. The prop itself is not modelled, so the tile stays.
    s.eventVm.addFestivalScore(1)
    s.setStatus("Eggs found: " & $s.eventVm.festivalScore)
    true
  of "shop", "openshop":
    # Festival shops (Event.checkAction "Shop"/"OpenShop", Event.cs:12378-12431).
    # The Town festival maps use the legacy literal "Shop shop", resolved from
    # the active festival id; the other maps name their Data/Shops row already.
    let shopId = festivalShopForAction(raw, s.festivalPlan.id)
    if shopId.len == 0:
      return false
    s.openShopMenu(shopId)
    true
  else:
    false

proc tickFestival(s: Session, up, down, left, right, use, useHeld,
                  openCraft, menu: bool): bool =
  ## Restricted gameplay while the festival owns the map: walk, talk to the
  ## Set-Up actors and leave through an edge. Tools, menus, warps, shipping
  ## and the bed are all suppressed (the MVP has no shops or minigames).
  if s.festivalPromptOpen:
    let navUp = up or left
    let navDown = down or right
    if navUp and not s.festivalPromptUpPrev:
      s.festivalPromptYes = true
      s.playSfx(sfxSelect)
    elif navDown and not s.festivalPromptDownPrev:
      s.festivalPromptYes = false
      s.playSfx(sfxSelect)
    s.festivalPromptUpPrev = navUp
    s.festivalPromptDownPrev = navDown
    if use:
      s.festivalPromptOpen = false
      if s.world.festival.answerFestivalExit(confirm = s.festivalPromptYes):
        s.endFestival()
      return true
    if openCraft or menu:
      s.festivalPromptOpen = false
      discard s.world.festival.answerFestivalExit(confirm = false)
      s.playSfx(sfxCancel)
    return true

  # Event dialogue/question owns the pad while the VM waits on it
  # (Event.cs:2275-2297, 2950-2987).
  if s.eventLine.len > 0:
    if s.eventChoices.len > 0:
      let navUp = up or left
      let navDown = down or right
      if navUp and not s.festivalPromptUpPrev:
        s.eventChoice = max(0, s.eventChoice - 1)
        s.playSfx(sfxSelect)
      elif navDown and not s.festivalPromptDownPrev:
        s.eventChoice = min(s.eventChoices.len - 1, s.eventChoice + 1)
        s.playSfx(sfxSelect)
      s.festivalPromptUpPrev = navUp
      s.festivalPromptDownPrev = navDown
      if use:
        s.eventVm.answerQuestion(s.eventChoice)
        s.eventLine = ""
        s.eventChoices = @[]
    elif use:
      s.eventVm.closeDialogue()
      s.eventLine = ""
    return true

  # One fixed step of the real script. It keeps running while the player has
  # control (the VM simply idles in its playerControl phase).
  discard s.stepEventVm(16)
  if s.eventVm.phase in {epAwaitingEnd, epDone}:
    s.endFestival()
    return true
  if s.eventLine.len > 0:
    return true
  if not s.eventVm.playerControl:
    return true

  if use:
    let target = frontTile(int(s.world.state.farmer.positionX),
                           int(s.world.state.farmer.positionY),
                           movement.facing(s.world))
    if s.tryFestivalTileAction(target.x, target.y):
      return true
    var talkedToHost = false
    for named in s.festivalActors:
      if named.actor.tileX == target.x and named.actor.tileY == target.y and
         named.name.len > 0:
        if not s.festivalMainEventStarted and
           s.festivalPlan.host.len > 0 and named.name == s.festivalPlan.host:
          talkedToHost = true
          discard s.startFestivalMainEvent()
        else:
          let npcIndex = npcIndexByName(s.npcHandle, named.name)
          if npcIndex >= 0:
            talkToNpc(npcIndex)
        return true
    # No Set-Up actor layer (festival temporary map not staged, so the
    # location map has no Set-Up tiles): Cross starts the ceremony directly so
    # the real mainEvent script is still reachable. Documented fallback.
    if not talkedToHost and s.festivalActors.len == 0 and
       not s.festivalMainEventStarted:
      discard s.startFestivalMainEvent()
    return true

  discard s.world.step(PlayerInput(up: up, down: down, left: left, right: right,
                                   running: s.autoRun, useHeld: useHeld))
  let deltaX = (if right: 1 else: 0) - (if left: 1 else: 0)
  let deltaY = (if down: 1 else: 0) - (if up: 1 else: 0)
  if festivalExitAtEdge(int(s.world.state.farmer.positionX) div 64,
                        int(s.world.state.farmer.positionY) div 64,
                        s.world.map.width, s.world.map.height,
                        deltaX, deltaY):
    if s.world.festival.requestFestivalExit():
      s.festivalPromptOpen = true
      s.festivalPromptYes = true
      s.festivalPromptUpPrev = up
      s.festivalPromptDownPrev = down
      s.playSfx(sfxSelect)
  true

# --- heart / local events ----------------------------------------------------

proc beginEventScript(s: Session, script, eventId: string): bool =
  ## Shared Event VM start for auto-triggered Data/Events rows and $v
  ## (Dialogue.cs:939-960). Seeds the actor layer from the live NPC registry
  ## and leaves the seen-set bookkeeping to finishLocalEvent.
  let tileX = int(s.world.state.farmer.positionX) div PixelsPerTile
  let tileY = int(s.world.state.farmer.positionY) div PixelsPerTile
  var actorLayer: seq[EventActor] = @[]
  let setup = actorLayer(s.world.map, "Set-Up")
  if setup.isSome:
    for actor in parseActorLayer(setup.get):
      let name = npcFestivalActorName(s.npcHandle, actor.actorIndex)
      if name.len == 0:
        continue
      actorLayer.add EventActor(name: name, kind: akNpc,
                                px: float32(actor.tileX * PixelsPerTile),
                                py: float32(actor.tileY * PixelsPerTile),
                                facing: actor.direction, speed: 2,
                                visible: true)
  # Event.setUpCharacters attaches the location's existing NPCs by name when
  # the header uses x == -1, and move/speak address them directly
  # (Event.cs:5846-5856). The VM has no character database, so seed the actor
  # layer with where those NPCs actually stand right now.
  if int(s.npcHandle) != -1:
    for i in 0 ..< npcCount(s.npcHandle):
      if npcLocationName(s.npcHandle, i) != s.world.map.name:
        continue
      let name = npcName(s.npcHandle, i)
      if name.len == 0:
        continue
      var present = false
      for actor in actorLayer:
        if actor.name == name:
          present = true
          break
      if present:
        continue
      actorLayer.add EventActor(name: name, kind: akNpc,
                                px: float32(npcTileX(s.npcHandle, i) * PixelsPerTile),
                                py: float32(npcTileY(s.npcHandle, i) * PixelsPerTile),
                                facing: 2, speed: 2, visible: true)
  s.eventVm = initEventVm(script, tileX, tileY,
                          int(s.world.state.farmer.facing),
                          actorLayer = actorLayer)
  s.setViewportBoundsForEvent()
  s.eventActive = true
  s.eventIsFestival = false
  s.eventEndNewDay = false
  s.eventMusic = ""
  s.eventLine = ""
  s.eventChoices = @[]
  s.eventTempMapActive = false
  ## Event ids are recorded when the event ends, not when it starts:
  ## Event.exitEvent (Event.cs:4746-4754) adds to Farmer.eventsSeen only when
  ## markEventSeen is still true, and always to the per-visit set. Keeping the
  ## id here lets finishLocalEvent do exactly that.
  s.eventVm.eventId = eventId
  s.setStatus("Event: " & eventId)
  true

proc playDialogueEvent(s: Session, eventId: string,
                       checkPreconditions, checkSeen: bool): bool =
  ## $v <id> [checkPreconditions] [checkSeen] (Dialogue.cs:939-960). The
  ## preconditions flag maps to GameLocation.checkEventPrecondition and the
  ## seen flag to its check_seen argument; forking off the seen check removes
  ## the id from a COPY of the context so preconditionsMet's own seen gate
  ## stays intact.
  if s.eventActive or s.world.festival.phase != fpInactive:
    return false
  if not s.eventsLoaded:
    return false
  let row = s.eventsData.anyRowById(eventId)
  if row.isNone:
    return false
  var ctx = s.buildEventContext()
  if not checkSeen:
    ctx.eventsSeen.excl eventId
    ctx.eventsSeenSinceLastLocationChange.excl eventId
  if checkPreconditions and not preconditionsMet(row.get, ctx):
    return false
  result = s.beginEventScript(row.get.script, row.get.eventId)
  if result:
    # The dialogue closes as the event takes over; its portrait sheet must not
    # outlive the box (Dialogue.cs:939-960 calls exitCurrentDialogue).
    s.releaseDialoguePortrait()

proc runDialogueAction(s: Session, action: string): bool =
  ## TriggerActionManager.TryRunAction for the $action commands dialogue
  ## actually uses (Dialogue.cs:625-655). The full registry belongs to the
  ## content pipeline, so this supports the state-changing subset the port can
  ## honour today and logs the rest instead of pretending to run it.
  ## Supported: mail <flag>, friendship <npc> <points>, money <amount>.
  let parts = action.splitWhitespace
  if parts.len == 0:
    return false
  case parts[0]
  of "mail":
    if parts.len >= 2:
      if parts[1] notin s.world.state.farmer.mail.received:
        s.world.state.farmer.mail.received.add parts[1]
      return true
  of "friendship":
    if parts.len >= 3:
      let npcName = parts[1]
      var points = 0
      try: points = parseInt(parts[2])
      except ValueError: points = 0
      let index = npcIndexByName(s.npcHandle, npcName)
      var friendship = s.world.state.friendships.getOrDefault(npcName)
      discard applyFriendshipChange(
        friendship, points,
        index >= 0 and npcDatable(s.npcHandle, index),
        marriage.isMarried(friendship.status), false)
      s.world.state.friendships[npcName] = friendship
      return true
  of "money":
    if parts.len >= 2:
      try: s.world.state.farmer.money += int64(parseInt(parts[1]))
      except ValueError: discard
      return true
  else:
    # Everything else is the same TriggerActionManager registry the event
    # engine and shop ActionsOnPurchase already use (sim/trigger_actions,
    # TriggerActionManager.cs:20-380). Dialogue's $action calls
    # TriggerActionManager.TryRunAction (Dialogue.cs:625-655), so sharing one
    # registry keeps the two paths from drifting.
    let results = runTriggerActions(s.world.state, s.content, @[action])
    for entry in results:
      for item in entry.pendingItems:
        let leftover = s.world.state.farmer.inventory.add(item)
        if leftover > 0:
          s.setStatus("No room for " & item.name)
      if entry.outcome == toOk:
        return true
      s.setStatus("Dialogue action unavailable: " & action &
                  (if entry.message.len > 0: " (" & entry.message & ")" else: ""))
      return false
  s.setStatus("Dialogue action unavailable: " & action)
  false

proc startLocalEvent(s: Session): bool =
  ## GameLocation.checkForEvents scans Data/Events/<location> and starts the
  ## first row whose preconditions pass (GameLocation.cs:16480-16504,
  ## 15651-15665). Runs only while the world is idle.
  if s.eventActive or s.world.festival.phase != fpInactive:
    return false
  if s.gameMenu.open or s.shop.open or s.carpentry.open or
     s.animalShopMenu.open or s.animalShop.open or s.animalQuery.open or
     s.forge.open or s.masteryMenu.open or s.craftOpen or s.cookPage.open or
     s.world.fishing.phase notin {fpIdle, fpDone}:
    return false
  if gMineFloorActive:  # generated mine floors have no scripted events
    return false
  # Wedding morning: Data/Weddings is not staged, so run the reduced ceremony
  # from sim/marriage. The key latches it once per spouse and wedding day.
  let weddingKey = marriage.weddingCeremonyKey(s.world.state)
  if weddingKey.len > 0 and weddingKey notin s.world.state.farmer.eventsSeen and
     marriage.weddingCeremonyDue(s.world.state):
    s.world.state.farmer.eventsSeen.incl weddingKey
    let script = marriage.weddingCeremonyScript(s.world.state.farmer.spouse)
    let tileX = int(s.world.state.farmer.positionX) div PixelsPerTile
    let tileY = int(s.world.state.farmer.positionY) div PixelsPerTile
    s.eventVm = initEventVm(script, tileX, tileY,
                            int(s.world.state.farmer.facing))
    s.ensureScriptActors(s.eventVm, script)
    s.setViewportBoundsForEvent()
    s.eventActive = true
    s.eventIsFestival = false
    s.eventMusic = ""
    s.eventLine = ""
    s.eventChoices = @[]
    s.eventTempMapActive = false
    s.setStatus("Wedding")
    discard s.stepEventVm(0)
    return true
  if not s.eventsLoaded:
    return false
  let loc = locationName(gLocation)
  if s.eventScanLocation == loc and s.eventScanTime == gClock.timeOfDay:
    return false
  s.eventScanLocation = loc
  s.eventScanTime = gClock.timeOfDay
  let found = firstMatchingEvent(s.eventsData, loc, s.buildEventContext())
  if found.isNone:
    return false
  let row = found.get
  # Map swaps, location changes and actor-layer loading now have VM and host
  # support (changeToTemporaryMap/changeLocation/loadActors); no command is
  # skipped up front any more.
  s.beginEventScript(row.script, row.eventId)

proc finishLocalEvent(s: Session) =
  ## Event.exitEvent (Event.cs:4744-4754): a valid id goes into the saved
  ## eventsSeen set unless the script cleared markEventSeen (eventSeen command,
  ## Event.cs:3684-3689), and always into the per-visit set.
  let eventId = s.eventVm.eventId
  if eventId.len > 0 and eventId != "-1":
    if s.eventVm.markEventSeen:
      s.world.state.farmer.eventsSeen.incl eventId
    s.eventsSeenSinceLastLocationChange.incl eventId
  let newDay = s.eventEndNewDay
  s.eventEndNewDay = false
  s.eventActive = false
  s.eventMusic = ""
  s.eventAnimBound = false
  s.eventAnimSlot = -1
  s.eventLine = ""
  s.eventChoices = @[]
  s.eventScanLocation = ""
  s.eventScanTime = -1
  gFade = 0
  if newDay:
    ## `end newDay`: Event.endBehaviors warps to the player's home bed and
    ## calls Game1.NewDay (Event.cs:4511-4530). The pre-event origin is
    ## deliberately not restored.
    s.eventTempMapActive = false
    useLocation(s.world, locationFarmHouse,
                EventBedPixelX, EventBedPixelY)
    s.world.state.farmer.positionX = float32(EventBedPixelX)
    s.world.state.farmer.positionY = float32(EventBedPixelY)
    s.world.state.farmer.facing = 2
    performSleep()
    return
  if s.eventTempMapActive:
    useLocation(s.world, s.eventOriginLocation, s.eventOriginX, s.eventOriginY)
    s.eventTempMapActive = false

proc tickLocalEvent(s: Session, up, down, left, right, use, useHeld: bool): bool =
  ## Same dialogue overlay rules as tickFestival, minus the festival map.
  if not s.eventActive or s.eventIsFestival:
    return false
  if s.eventLine.len > 0:
    if s.eventChoices.len > 0:
      let navUp = up or left
      let navDown = down or right
      if navUp and not s.festivalPromptUpPrev:
        s.eventChoice = max(0, s.eventChoice - 1)
      elif navDown and not s.festivalPromptDownPrev:
        s.eventChoice = min(s.eventChoices.len - 1, s.eventChoice + 1)
      s.festivalPromptUpPrev = navUp
      s.festivalPromptDownPrev = navDown
      if use:
        s.eventVm.answerQuestion(s.eventChoice)
        s.eventLine = ""
        s.eventChoices = @[]
    elif use:
      s.eventVm.closeDialogue()
      s.eventLine = ""
    return true
  discard s.stepEventVm(16)
  if s.eventVm.phase in {epAwaitingEnd, epDone}:
    s.finishLocalEvent()
    return true
  if s.eventLine.len > 0:
    return true
  if s.eventVm.playerControl:
    # getMovementSpeed's event branch (Farmer.cs:8070-8089) reads eventUp,
    # playerControlSequence and farmerAddedSpeed (set by the `speed` command).
    discard s.world.step(PlayerInput(up: up, down: down, left: left,
                                     right: right, running: s.autoRun,
                                     useHeld: useHeld),
                         event = MovementContext(
                           eventActive: true, eventUp: true,
                           eventPlayerControlSequence:
                             s.eventVm.playerControlSequence.len > 0,
                           eventFarmerAddedSpeed:
                             s.eventVm.farmerAddedSpeed))
  true

proc progressQuests(s: Session, event: QuestEvent) =
  ## Feeds one gameplay event to the pure quest engine and applies the
  ## completion side effects (money, next quests) without touching the DOM;
  ## the next save syncs the typed journal fields.
  let updates = s.questEngine.applyEvent(s.world.state.farmer.questLog, event)
  for update in updates:
    if not update.completed:
      continue
    let reward = s.questEngine.claimReward(s.world.state.farmer.questLog,
                                          update.questId)
    s.world.state.farmer.money += reward.money
    for next in reward.nextQuests:
      discard s.questEngine.accept(s.world.state.farmer.questLog, next)
    s.setStatus("Quest complete: " & update.questId)

proc attackMineMonstersWithQuests(s: Session, x, y: int): bool =
  ## Wraps the melee hit and turns the monsters that disappeared into
  ## qeMonsterSlain events. locations.nim owns the kill; diffing the roster
  ## here avoids a second kill path and keeps the combat module untouched.
  var before: seq[string]
  for monster in gMineMonsters:
    before.add monster.dataName
  result = attackMineMonsters(s.world, x, y)
  if not result:
    return
  # A landed melee hit plays the struck monster family's hit cue, falling back
  # to hitEnemy (Farmer.cs:1048-1074); each monster that left the roster gets
  # its family death cue. The family comes from Data/Monsters name via
  # MonsterState.dataName (host/locations.monsterDeathSfx).
  for monster in gMineMonsters:
    let index = before.find(monster.dataName)
    if index >= 0:
      before.delete(index)
  s.playSfx(if before.len > 0: monsterHitSfx(before[0]) else: sfxHitEnemy)
  for name in before:
    s.playSfx(monsterDeathSfx(name))
    s.progressQuests(QuestEvent(kind: qeMonsterSlain, monsterName: name,
                                count: 1))

proc sortedBundleIndices(s: Session): seq[int] =
  ## Bundle rows in panel order, honouring the Community Center area filter a
  ## Junimo note sets. Both the painter and the Cross handler use this list so
  ## the cursor can never point at different rows in the two.
  for index in s.bundles.keys:
    if s.questLog.areaFilter >= 0 and
       s.bundles[index].area != s.questLog.areaFilter:
      continue
    result.add index
  result.sort()

proc jojaAreaLabels(): array[5, string] =
  ["Vault", "Boiler Room", "Crafts Room", "Pantry", "Fish Tank"]

proc bundleRewardStack(s: Session, reward: BundleReward): ItemStack =
  ## Materializes a parsed Data/Bundles reward. Only the content-backed types
  ## get their Data/Objects or Data/BigCraftables fields; the rest stay as the
  ## ItemRegistry would build them (id + stack).
  if not reward.parsed or reward.itemId.len == 0:
    return
  result = initItemStack(reward.itemType, reward.itemId, max(1, reward.stack))
  case reward.itemType
  of "Object":
    let data = s.content.objectById(reward.itemId)
    if data.isSome:
      result.applyObjectData(data.get)
  of "BigCraftable":
    if s.content.bigCraftables.hasKey(reward.itemId):
      result.applyBigCraftableData(s.content.bigCraftables[reward.itemId])
  else:
    discard

proc orderItemTags(item: ItemStack): seq[string] =
  ## Context tags for a held item: the Data/Objects tags plus the derived
  ## quality/id forms the special-order objectives use.
  result = item.contextTags
  case item.quality
  of 1: result.add "quality_silver"
  of 2: result.add "quality_gold"
  of 4: result.add "quality_iridium"
  else: discard
  if item.itemId.len > 0:
    result.add "id_o_" & item.itemId

proc refreshSpecialOrderBoard(s: Session) =
  ## Board rows: available Data/SpecialOrders entries, sorted by key so a
  ## hash-table iteration order never changes the cursor target.
  var defs: seq[SpecialOrderDef]
  for def in s.specialOrderDefs.values:
    defs.add def
  defs.sort(proc(a, b: SpecialOrderDef): int = cmp(a.key, b.key))
  s.specialOrderBoard = @[]
  for def in availableOrders(defs, s.world.state.daysPlayed,
                             s.world.state.specialOrders,
                             s.world.state.date.season.seasonName):
    s.specialOrderBoard.add def.key

proc refreshTv(s: Session) =
  ## TV.checkForAction's channel list for today, flattened into program rows.
  s.tvPrograms = @[]
  let days = s.world.state.daysPlayed
  let dow = ((days mod 7) + 7) mod 7
  let farmer = s.world.state.farmer
  for channel in channelsFor(dow, days, farmer.mail.hasOrWillReceiveMail("pamNewChannel")):
    case channel
    of tvcWeather:
      s.tvPrograms.add weatherProgram(
        if s.world.state.isRaining: "rainy" else: "clear",
        s.world.state.weatherForTomorrow,
        s.world.state.date.season.seasonName, s.world.state.date.day)
    of tvcFortune:
      s.tvPrograms.add fortuneProgram(effectiveDailyLuck(s.world.state), not farmer.female)
    of tvcCooking:
      var known: seq[string]
      for recipe in farmer.knownCookingRecipes:
        known.add recipe
      let program = cookingProgram(s.tvData, days, known)
      if program.isSome:
        s.tvPrograms.add program.get
    of tvcTip:
      let program = tipProgram(s.tvData, days)
      if program.isSome:
        s.tvPrograms.add program.get
    of tvcFishing:
      s.tvPrograms.add fishingProgram(farmer.lastSleepLocation)

# --- museum --------------------------------------------------------------

proc refreshAchievements(s: Session): seq[int]

proc museumItemTags(s: Session): Table[string, seq[string]] =
  museumItemTags(s.content.objects)

proc museumTotalArtifacts(s: Session): int =
  ## LibraryMuseum.totalArtifacts (LibraryMuseum.cs:22-37).
  museumTotalArtifacts(s.content.objects)

proc museumItemName(s: Session, itemId: string): string =
  let data = s.content.objectById(itemId)
  if data.isSome:
    result = data.get.displayName
    if result.len == 0:
      result = data.get.name
    result = resolveLocalizedText(result, s.content.strings)
  if result.len == 0:
    result = "Item " & itemId

proc museumPending(s: Session): seq[MuseumRewardDef] =
  pendingRewards(defaultMuseumRewards(), s.world.state.museum,
                 s.museumItemTags(), s.world.state.farmer.mail.received,
                 s.museumTotalArtifacts())

proc museumRewardLabel(s: Session, def: MuseumRewardDef): string =
  if def.rewardItemId.len == 0:
    return def.id & " (mail/event)"
  let count = max(1, def.rewardItemCount)
  result = def.id & ": "
  if def.rewardItemId.startsWith("(O)"):
    result.add s.museumItemName(def.rewardItemId[3 .. ^1])
  elif def.rewardItemId.startsWith("(BC)"):
    let data = s.content.bigCraftables.getOrDefault(def.rewardItemId[4 .. ^1])
    result.add(if data.name.len > 0: data.name else: def.rewardItemId)
  else:
    result.add def.rewardItemId
  if count > 1:
    result.add " x" & $count
  if def.rewardItemIsRecipe:
    result.add " (recipe)"

proc museumRewardStack(s: Session, def: MuseumRewardDef): ItemStack =
  ## Materializes a Data/MuseumRewards item id like ItemRegistry.Create.
  let count = max(1, def.rewardItemCount)
  if def.rewardItemId.startsWith("(O)"):
    let id = def.rewardItemId[3 .. ^1]
    result = initItemStack("Object", id, count)
    let data = s.content.objectById(id)
    if data.isSome:
      result.applyObjectData(data.get)
  elif def.rewardItemId.startsWith("(BC)"):
    let id = def.rewardItemId[4 .. ^1]
    result = initItemStack("BigCraftable", id, count)
    if s.content.bigCraftables.hasKey(id):
      result.applyBigCraftableData(s.content.bigCraftables[id])
  elif def.rewardItemId.startsWith("(F)"):
    result = initItemStack("Furniture", def.rewardItemId[3 .. ^1], count)
  else:
    result = initItemStack("Object", def.rewardItemId, count)

proc museumKind(s: Session, item: ItemStack): string =
  if item.objType.len > 0:
    return item.objType
  let data = s.content.objectById(item.itemId)
  if data.isSome:
    return data.get.kind

proc museumDonate(s: Session): bool =
  ## One MuseumMenu donation of the selected hotbar item. The piece lands on
  ## the first free grid tile (LibraryMuseum.getFreeDonationSpot,
  ## LibraryMuseum.cs:557-570); the menu's grid cursor is a later lane.
  let selected = s.world.selectedItem
  if selected.isNone:
    s.museumMenu.notice = "Hold an item to donate"
    s.museumMenu.noticeTicks = 120
    s.playSfx(sfxCancel)
    return false
  var item = selected.get
  let outcome = donate(s.world.state.museum, item.itemId,
                       s.museumKind(item), item.contextTags)
  if not outcome.accepted:
    s.museumMenu.notice = "That item cannot be donated"
    s.museumMenu.noticeTicks = 120
    s.playSfx(sfxCancel)
    return false
  let slot = s.world.selectedSlot
  if slot >= 0 and slot < s.world.state.farmer.inventory.slots.len:
    if item.stack <= 1:
      s.world.state.farmer.inventory.slots[slot] = none(ItemStack)
    else:
      dec item.stack
      s.world.state.farmer.inventory.slots[slot] = some(item)
  s.museumMenu.notice = "Donated " & s.museumItemName(item.itemId) &
    " (" & $outcome.totalDonated & " pieces)"
  s.museumMenu.noticeTicks = 180
  s.playSfx(sfxCoin)
  discard s.refreshAchievements()
  true

proc museumClaim(s: Session): bool =
  ## Collect the reward under the cursor. Item rewards go to the inventory
  ## and are marked in mailReceived with LibraryMuseum.getRewardItemKey
  ## (LibraryMuseum.cs:424-441); flag rewards add their data id.
  let rewards = s.museumPending()
  if s.museumMenu.cursor < 0 or s.museumMenu.cursor >= rewards.len:
    return false
  let def = rewards[s.museumMenu.cursor]
  if def.rewardItemId.len > 0:
    let key = rewardItemKey(def.rewardItemId, def.rewardItemCount)
    let stack = s.museumRewardStack(def)
    if s.world.state.farmer.inventory.add(stack) != 0:
      s.museumMenu.notice = "Inventory full"
      s.museumMenu.noticeTicks = 120
      s.playSfx(sfxCancel)
      return false
    if not hasMail(s.world.state.farmer.mail.received, key):
      s.world.state.farmer.mail.received.add key
  if def.flagOnCompletion and
     not hasMail(s.world.state.farmer.mail.received, def.id):
    s.world.state.farmer.mail.received.add def.id
  for rewardAction in def.rewardActions:
    let parts = rewardAction.splitWhitespace()
    if parts.len >= 3 and parts[0] == "MarkEventSeen":
      s.world.state.farmer.eventsSeen.incl parts[^1]
  s.museumMenu.notice = "Collected: " & s.museumRewardLabel(def)
  s.museumMenu.noticeTicks = 180
  s.playSfx(sfxCoin)
  s.museumMenu.clampCursor(s.museumPending().len)
  true

proc museumDonatedRows(s: Session): seq[string] =
  for piece in sortedPieces(s.world.state.museum):
    result.add "(" & $piece.x & "," & $piece.y & ")  " &
      s.museumItemName(piece.itemId)

proc museumCollectionRows(s: Session): seq[string] =
  ## Collections-tab data: every donatable artifact/mineral and whether it is
  ## on display. Sorted by name so the list is stable across saves.
  var rows: seq[string]
  let donated = donatedItems(s.world.state.museum)
  for itemId, data in s.content.objects:
    if not isDonatable(itemId, data.kind, data.contextTags, false):
      continue
    rows.add (if itemId in donated: "[x] " else: "[ ] ") &
      s.museumItemName(itemId)
  rows.sort()
  rows

proc museumTick(s: Session, up, down, left, right, use, prevSlot, nextSlot,
                back: bool): bool =
  ## One tick of the museum panel. Returns true while it owns the pad.
  if not s.museumMenu.open:
    return false
  let action = s.museumMenu.handle(
    MuseumMenuInput(up: up, down: down, left: left, right: right,
                    confirm: use, back: back,
                    prevPage: prevSlot, nextPage: nextSlot),
    s.museumDonatedRows().len, s.museumPending().len,
    s.museumCollectionRows().len)
  case action
  of mmaClose:
    s.playSfx(sfxCancel)
  of mmaChanged:
    s.playSfx(sfxSelect)
  of mmaDonate:
    discard s.museumDonate()
  of mmaClaim:
    discard s.museumClaim()
  of mmaNone:
    discard
  s.museumMenu.tickNotice()
  true

proc museumObjectStates*(s: Session): seq[MapObjectState] =
  ## Donated pieces sit on their museum tiles in the world
  ## (LibraryMuseum.museumPieces stores tile -> item id, LibraryMuseum.cs:47-50);
  ## the scene draws them from the Objects atlas like any object.
  for piece in sortedPieces(s.world.state.museum):
    result.add MapObjectState(tileX: piece.x, tileY: piece.y,
                              itemId: piece.itemId,
                              spriteIndex: piece.itemId,
                              name: piece.itemId, category: -999)

proc museumView(s: Session): museum_view.MuseumView =
  result.screenWidth = s.screenWidth
  result.screenHeight = s.screenHeight
  result.page = s.museumMenu.page
  result.selected = s.museumMenu.cursor - s.museumMenu.scroll
  result.notice = s.museumMenu.notice
  case s.museumMenu.page
  of mpDonate:
    result.title = "Museum"
    # Graphical donation grid: the saved pieces at their tiles plus the next
    # free spot and the held item that would go there (LibraryMuseum.cs:552-555).
    for tile, itemId in s.world.state.museum.pieces:
      result.gridPieces.add (x: tile[0], y: tile[1], itemId: itemId)
    let spot = freeDonationSpot(s.world.state.museum)
    if spot.x >= 0:
      result.freeSpot = some(spot)
    if s.world.selectedItem.isSome:
      result.heldItemId = s.world.selectedItem.get.itemId
    result.subtitle = "Donations: " & $s.world.state.museum.pieces.len &
      " / " & $s.museumTotalArtifacts()
    result.rows = s.museumDonatedRows()
    result.footer = "Cross: donate selected item   L1/R1: page   Circle: leave"
  of mpRewards:
    result.title = "Museum Rewards"
    result.subtitle = "Collectable rewards: " & $s.museumPending().len
    for def in s.museumPending():
      result.rows.add s.museumRewardLabel(def)
      let src = scene.objectSourceRect(def.rewardItemId)
      result.rewardIcons.add(if src.isSome:
        some((x: src.get.x, y: src.get.y, w: src.get.w, h: src.get.h))
        else: none(tuple[x, y, w, h: int]))
    result.footer = "Cross: collect   L1/R1: page   Circle: leave"
  of mpCollection:
    let rows = s.museumCollectionRows()
    var count = 0
    for row in rows:
      if row.startsWith("[x]"):
        inc count
    result.title = "Museum Collection"
    result.subtitle = "Artifacts and minerals: " & $count & " / " & $rows.len
    result.rows = rows
    result.footer = "L1/R1: page   Circle: leave"
  # Every page can draw item icons (the donation grid and the reward rows).
  result.objects = museum_view.MuseumTex(slot: ObjectsSlot,
    width: gView.bank[ObjectsSlot].width,
    height: gView.bank[ObjectsSlot].height)
  let first = max(0, min(s.museumMenu.scroll, max(0, result.rows.len - 1)))
  let last = min(result.rows.len, first + MuseumVisibleRows)
  if first < last:
    result.rows = result.rows[first ..< last]
    if result.rewardIcons.len > first:
      result.rewardIcons =
        result.rewardIcons[first ..< min(result.rewardIcons.len, last)]

# --- mastery menu ---------------------------------------------------------

proc masteryData(s: Session): MasteryMenuData =
  masteryMenuData(s.world.state.farmer.playerStats)

proc masteryRewardItem(id: string): ItemStack =
  ## ItemRegistry.Create for the ids the reward table uses: "(W)66" is a
  ## melee weapon, "(T)AdvancedIridiumRod" a fishing rod, everything else an
  ## object/big craftable that itemFromId already splits.
  if id.startsWith("(W)"):
    initItemStack("MeleeWeapon", id[3 .. ^1], 1)
  elif id.startsWith("(T)"):
    initItemStack("FishingRod", id[3 .. ^1], 1)
  else:
    itemFromId(id)

proc masteryClaim(s: Session): bool =
  ## MasteryTrackerMenu.claimReward (MasteryTrackerMenu.cs:251-309) without
  ## the plaques and candles: the caller grants the items and recipes. Vanilla
  ## drops leftovers as debris; the port refuses the claim when the whole
  ## reward does not fit so nothing is lost.
  let data = s.masteryData()
  let track = s.masteryMenu.track
  if not canClaimTrack(data, track):
    s.masteryMenu.notice =
      if track in data.state.claimed: masterySkillName(track) & " is already claimed"
      else: "No mastery level available"
    s.masteryMenu.noticeTicks = 120
    s.playSfx(sfxCancel)
    return false
  var stacks: seq[ItemStack]
  for reward in masteryRewards(track):
    if reward.kind == mrItem:
      stacks.add masteryRewardItem(reward.id)
  if not s.world.state.farmer.inventory.canAddAll(stacks):
    s.masteryMenu.notice = "Inventory full"
    s.masteryMenu.noticeTicks = 120
    s.playSfx(sfxCancel)
    return false
  let claim = claimMastery(s.world.state.farmer.playerStats, track)
  if not claim.ok:
    return false
  for reward in claim.rewards:
    case reward.kind
    of mrItem:
      discard s.world.state.farmer.inventory.add(masteryRewardItem(reward.id))
    of mrCraftingRecipe:
      # Game1.player.craftingRecipes.TryAdd(hoverText, 0) (:258).
      s.world.state.farmer.knownRecipes.incl reward.id
    of mrPerk:
      discard
  s.masteryMenu.notice = "Claimed " & masterySkillName(track) & " mastery"
  s.masteryMenu.noticeTicks = 180
  s.masteryMenu.claimElapsedMs = 0
  s.playSfx(sfxBigSelect)
  true

proc masteryTick(s: Session, up, down, left, right, use, back: bool): bool =
  ## One tick of the mastery panel. Returns true while it owns the pad.
  if not s.masteryMenu.open:
    return false
  let action = s.masteryMenu.handle(
    MasteryMenuInput(up: up, down: down, left: left, right: right,
                     confirm: use, back: back),
    s.masteryData())
  case action
  of mmaClose:
    s.playSfx(sfxCancel)
  of mmaChanged, mmaOpenTrack:
    s.playSfx(sfxSelect)
  of mmaClaim:
    discard s.masteryClaim()
  of mmaNone:
    discard
  s.masteryMenu.tickNotice()
  s.masteryMenu.tickClaimAnimation()
  true

proc masteryView(s: Session): mastery_view.MasteryView =
  let data = s.masteryData()
  result.screenWidth = s.screenWidth
  result.screenHeight = s.screenHeight
  result.page = s.masteryMenu.page
  result.track = s.masteryMenu.track
  result.cursor = s.masteryMenu.cursor
  result.exp = data.state.exp
  result.levelsSpent = data.state.levelsSpent
  result.available = data.available
  result.currentLevel = currentMasteryLevel(data.state.exp)
  result.claimed = data.state.claimed
  result.notice = s.masteryMenu.notice
  result.claimElapsedMs = s.masteryMenu.claimElapsedMs
  # Candles live on LooseSprites/Cursors (slot 9, bound by the world scene);
  # the hat/plaques/reward icon on Cursors_1_6 (slot 14 while the panel is
  # open). Unbound sheets leave width 0 and the view falls back to shapes.
  result.cursorsSlot = CursorsSlot
  result.cursorsWidth = gView.bank[CursorsSlot].width
  result.cursorsHeight = gView.bank[CursorsSlot].height
  result.sheetSlot = IntroSlot
  if s.masteryAtlasBound:
    result.sheetWidth = gView.bank[IntroSlot].width
    result.sheetHeight = gView.bank[IntroSlot].height

proc drawMasteryPanel(s: Session, commands: ptr RhiCmd, count,
                      maxCommands: cint): cint =
  mastery_view.drawMasteryPanel(commands, count, maxCommands, s.masteryView())

proc cinemaMovieTitle(s: Session, id: string): string =
  let movie = s.cinemaData.movieData(id)
  if movie.isSome:
    let resolved = resolveLocalizedText(movie.get.title, s.content.strings)
    # The string table may not carry the title key; show the movie id instead
    # of the raw "[LocalizedText ...]" token.
    if resolved.len > 0 and not resolved.startsWith("[LocalizedText"):
      return resolved
  id

proc cinemaTheaterBuilt(s: Session): GameDate =
  ## theaterBuildDate is WorldDate.TotalDays (Farmer.cs:1494-1503 proxies the
  ## team field, FarmerTeam.cs:210). Only the year matters to the movie
  ## rotation, so derive it from the 112-day year. -1 (unbuilt) keeps year 1.
  let total = s.world.state.farmer.theaterBuildDate
  if total <= 0:
    initGameDate(1, Spring, 1)
  else:
    initGameDate((total - 1) div (DaysPerSeason * 4) + 1, Spring, 1)

proc cinemaTodayMovieId(s: Session): string =
  movieForDate(s.cinemaData, s.world.state.date, s.cinemaTheaterBuilt(),
               int(s.world.state.uniqueIdForThisGame and 0x7FFFFFFF))

proc cinemaGuestNames(s: Session): seq[string] =
  for name in s.world.state.friendships.keys:
    result.add name
  result.sort()

proc cinemaRows(s: Session): seq[string] =
  if s.craneActive:
    result.add "Crane machine - " & $CraneCostGc & "g paid"
    result.add "Claw column: " & $(s.craneGame.clawCell + 1) & "/" &
      $CraneArenaCells
    result.add "State: " & $s.craneGame.phase
    if s.craneGame.held.isSome:
      result.add "Holding: " & s.craneGame.held.get.itemId
    for prize in s.craneGame.won:
      result.add "Won: " & prize.itemId
    result.add "Left/Right: move, Use: drop, Back: leave"
    return
  case s.cinemaMenu.page
  of cipLobby:
    result.add "Buy a movie ticket (" & $MovieTicketPrice & "g)"
    result.add "Invite a guest" & (if s.cinemaVisit.guest.len > 0:
      ": " & s.cinemaVisit.guest else: "")
    result.add "Buy a concession"
    result.add "Watch the movie: " & s.cinemaMovieTitle(s.cinemaTodayMovieId())
    result.add "Crane game"
    result.add "Leave"
  of cipGuest:
    for name in s.cinemaGuestNames():
      let points = s.world.state.friendships.getOrDefault(name).points
      result.add name & " (" & $(points div 100) & " hearts)"
  of cipConcessions:
    for id in s.cinemaConcessionIds:
      let concession = s.cinemaData.concessionData(id)
      if concession.isNone:
        continue
      let taste = concessionTasteFor(s.cinemaData, s.cinemaVisit.guest,
                                     concession.get)
      result.add concession.get.name & " - " & $concession.get.price & "g (" &
        taste & ")"
  of cipScreening:
    let movie = s.cinemaData.movieData(s.cinemaVisit.movieId)
    if movie.isSome:
      for scene in movie.get.scenes:
        let text = resolveLocalizedText(scene.text, s.content.strings)
        result.add(if text.len > 0: text else: "(The screen is silent.)")
    if result.len == 0:
      result.add "(The screen is dark.)"
  of cipAfter:
    for plan in s.cinemaVisit.plans:
      result.add plan.npcName & ": " & plan.response & " (+" &
        $plan.movieFriendship & " friendship)"
      if plan.concessionId.len > 0:
        result.add "  concession: " & plan.concessionTaste & " (+" &
          $plan.concessionFriendship & ")"

proc cinemaView(s: Session): cinema_view.CinemaView =
  result.screenWidth = s.screenWidth
  result.screenHeight = s.screenHeight
  result.title = "Movie Theater"
  result.subtitle = seasonName(s.world.state.date.season) & " " &
    $s.world.state.date.day & " - " & s.cinemaMovieTitle(s.cinemaTodayMovieId())
  result.rows = s.cinemaRows()
  # Concession rows carry the item icon in front of the label; the Objects
  # atlas is resident in the world.
  result.objectsSlot = ObjectsSlot
  result.objectsTexW = gView.bank[ObjectsSlot].width
  result.objectsTexH = gView.bank[ObjectsSlot].height
  if s.cinemaMenu.page == cipConcessions and not s.craneActive:
    for id in s.cinemaConcessionIds:
      if s.cinemaData.concessionData(id).isNone:
        continue
      let src = scene.objectSourceRect(id)
      result.rowIcons.add(if src.isSome:
        some((x: src.get.x, y: src.get.y, w: src.get.w, h: src.get.h))
        else: none(tuple[x, y, w, h: int]))
  else:
    for _ in result.rows:
      result.rowIcons.add none(tuple[x, y, w, h: int])
  # Poster art: LooseSprites/Movies is bound in the theater lobby, and
  # MovieTheater.GetSourceRectForPoster is the 13x19 cell of the current film
  # (sim/cinema.posterSourceRect, MovieTheater.cs:685-688).
  result.moviesSlot = MoviesSlot
  result.moviesTexW = gView.bank[MoviesSlot].width
  result.moviesTexH = gView.bank[MoviesSlot].height
  let posterMovie = s.cinemaData.movieData(s.cinemaTodayMovieId())
  if posterMovie.isSome:
    result.poster = some(posterSourceRect(posterMovie.get))
  result.selected = s.cinemaMenu.cursor - s.cinemaMenu.scroll
  result.notice = s.cinemaMenu.notice
  case s.cinemaMenu.page
  of cipLobby:
    result.footer = "Cross: choose   Circle: leave"
  of cipGuest, cipConcessions:
    result.footer = "Cross: confirm   Circle: back"
  of cipScreening:
    result.showScreen = true
    let movie = s.cinemaData.movieData(s.cinemaVisit.movieId)
    if movie.isSome and s.cinemaMenu.cursor < movie.get.scenes.len:
      result.screenLine = movieText(movie.get.scenes[s.cinemaMenu.cursor].text)
    result.footer = "Cross: next scene   Circle: skip"
  of cipAfter:
    result.footer = "Cross: finish   Circle: leave"
  let first = max(0, min(s.cinemaMenu.scroll, max(0, result.rows.len - 1)))
  let last = min(result.rows.len, first + CinemaVisibleRows)
  if first < last:
    result.rows = result.rows[first ..< last]
    if result.rowIcons.len > first:
      result.rowIcons = result.rowIcons[first ..< min(result.rowIcons.len, last)]

proc cinemaTick(s: Session, up, down, left, right, use, prevSlot,
                nextSlot, back: bool): bool =
  ## One tick of the movie theater panel. Returns true while it owns the pad.
  if not s.cinemaMenu.open:
    return false
  if s.craneActive:
    return s.craneTick(left, right, use, back)
  if s.cinemaMenu.page == cipConcessions and
     s.cinemaConcessionIds.len == 0 and s.cinemaVisit.guest.len > 0:
    # Same deterministic day seed the vanilla shop uses; the guest's list is
    # 1 love + 2 like + 1 dislike + filler, shuffled
    # (MovieTheater.cs:1721-1803).
    var rng = createRandom(float(s.world.state.uniqueIdForThisGame),
                           float(cinemaTotalDays(s.world.state.date)), 23.0)
    s.cinemaConcessionIds =
      concessionsForGuest(s.cinemaData, s.cinemaVisit.guest, rng)
  let action = s.cinemaMenu.handle(
    CinemaMenuInput(up: up, down: down, left: left, right: right,
                    confirm: use, back: back),
    s.cinemaGuestNames().len, s.cinemaConcessionIds.len,
    s.cinemaRows().len, s.cinemaVisit.plans.len)
  case action
  of cmaNone:
    discard
  of cmaChanged:
    s.playSfx(sfxSelect)
  of cmaClose:
    s.playSfx(sfxCancel)
  of cmaBuyTicket:
    if s.cinemaVisit.ticketBought:
      s.cinemaMenu.setNotice("You already have a ticket.")
    elif s.world.state.farmer.money < MovieTicketPrice:
      s.cinemaMenu.setNotice("You need " & $MovieTicketPrice & "g.")
    else:
      s.world.state.farmer.money -= MovieTicketPrice
      s.cinemaVisit.ticketBought = true
      s.playSfx(sfxCoin)
      s.cinemaMenu.setNotice("Ticket bought (O)809.")
  of cmaInvite:
    let names = s.cinemaGuestNames()
    if s.cinemaMenu.cursor < names.len:
      s.cinemaVisit.guest = names[s.cinemaMenu.cursor]
      s.cinemaConcessionIds = @[]
      s.cinemaMenu.page = cipLobby
      s.cinemaMenu.cursor = 0
      s.cinemaMenu.scroll = 0
      s.playSfx(sfxSelect)
  of cmaBuyConcession:
    if s.cinemaVisit.guest.len == 0:
      s.cinemaMenu.setNotice("Invite a guest first.")
    elif s.cinemaMenu.cursor < s.cinemaConcessionIds.len:
      let id = s.cinemaConcessionIds[s.cinemaMenu.cursor]
      let concession = s.cinemaData.concessionData(id)
      if concession.isSome:
        if s.cinemaVisit.concessions.hasKey(s.cinemaVisit.guest):
          s.cinemaMenu.setNotice("Your guest already has a concession.")
        elif s.world.state.farmer.money < concession.get.price:
          s.cinemaMenu.setNotice("You need " & $concession.get.price & "g.")
        else:
          s.world.state.farmer.money -= concession.get.price
          s.cinemaVisit.concessions[s.cinemaVisit.guest] = id
          s.playSfx(sfxCoin)
          s.cinemaMenu.setNotice("Bought " & concession.get.name & ".")
  of cmaWatch:
    if not theaterOpen(gClock.timeOfDay):
      s.cinemaMenu.setNotice("The theater is closed (9:00 - 21:00).")
    elif not s.cinemaVisit.ticketBought:
      s.cinemaMenu.setNotice("You need a movie ticket.")
    else:
      s.cinemaVisit.ticketBought = false
      s.cinemaVisit.movieId = s.cinemaTodayMovieId()
      s.cinemaVisit.patrons = @[]
      if s.cinemaVisit.guest.len > 0:
        s.cinemaVisit.patrons.add s.cinemaVisit.guest
      var guests: seq[string]
      if s.cinemaVisit.guest.len > 0:
        guests.add s.cinemaVisit.guest
      s.cinemaVisit.plans = planScreening(
        s.cinemaData, s.cinemaData.movieData(s.cinemaVisit.movieId).get(
          MovieDef()), guests, s.cinemaVisit.patrons,
        s.cinemaVisit.concessions)
      # The friendship is granted when the screening starts; the event
      # script grants it scene by scene (MovieTheaterScreeningEvent.cs:754-
      # 851), but the panel has no cutscene VM.
      for plan in s.cinemaVisit.plans:
        var state = s.world.state.friendships.getOrDefault(plan.npcName)
        state.points = min(2500, state.points + plan.movieFriendship +
                           plan.concessionFriendship)
        s.world.state.friendships[plan.npcName] = state
      s.cinemaVisit.sceneIndex = 0
      # Switch to the auditorium map and play the movie's scenes there
      # (MovieTheaterScreeningEvent.cs:100 changeToTemporaryMap). The panel
      # closes; the screening owns the pad on MovieTheaterScreen.
      startScreening(s.cinemaScreening, s.cinemaVisit.movieId)
      s.cinemaMenu.closeCinemaMenu()
      # Row 6 is the open aisle directly in front of the screen, so the fixed
      # world-space frame at (268,92) stays in the camera view (the vanilla
      # event moves the camera; the port has no camera override).
      beginWarp(locationMovieTheaterScreen, 7 * 64, 6 * 64)
      s.playSfx(sfxSelect)
  of cmaAdvance:
    s.playSfx(sfxSelect)
  of cmaCrane:
    s.openCraneGame()
  s.cinemaMenu.tickNotice()
  true

proc cinemaScreenTick(s: Session, use, back: bool): bool =
  ## Pad handling while the screening plays on MovieTheaterScreen. Returns
  ## true while it owns the pad. The vanilla screening is an Event; here each
  ## scene shows its frame and waits for the action button.
  if gLocation != locationMovieTheaterScreen:
    # Walking out through the screen map's own warp abandons the session;
    # otherwise a stale spPlaying would keep hiding the HUD in the lobby.
    s.cinemaScreening.phase = spIdle
    return false
  if s.cinemaScreening.phase == spIdle:
    return false
  if s.cinemaScreening.phase == spPlaying and (use or back):
    if use:
      advanceScene(s.cinemaScreening, s.cinemaData)
    else:
      s.cinemaScreening.phase = spFinished
    s.playSfx(sfxSelect)
  if s.cinemaScreening.phase == spFinished:
    # FarmerTeam.cs:936 records the week when the movie ends; then back to
    # the lobby (the screen map warp target is MovieTheater 10 4).
    s.world.state.farmer.lastSeenMovieWeek =
      cinemaTotalWeeks(s.world.state.date)
    s.cinemaScreening.phase = spIdle
    beginWarp(locationMovieTheater, 10 * 64, 5 * 64)
  true

proc drawCinemaPanel(s: Session, commands: ptr RhiCmd, count,
                     maxCommands: cint): cint =
  cinema_view.drawCinemaMenu(commands, count, maxCommands, s.cinemaView())

proc achievementStats(s: Session): AchievementStats =
  ## Snapshot of the counters the achievement checks can read.
  let farmer = s.world.state.farmer
  result.totalMoneyEarned = max(farmer.money,
    int64(farmer.playerStats.getOrDefault("totalMoneyEarned", 0)))
  for friendship in s.world.state.friendships.values:
    let hearts = friendship.points div 250
    result.maxFriendshipHearts = max(result.maxFriendshipHearts, hearts)
    if hearts >= 5: inc result.friendsAtFiveHearts
    if hearts >= 10: inc result.friendsAtTenHearts
  result.cookingRecipes = farmer.knownCookingRecipes.len
  result.craftingRecipes = farmer.knownRecipes.len
  result.distinctFishCaught = farmer.fishCaught.len
  for fish in farmer.fishCaught:
    result.totalFishCaught += fish.count
  # Stats.checkForArchaeologyAchievements reads MuseumPieces.Length, not a
  # player stat (Stats.cs:1127-1139), so count the typed donations.
  result.museumDonations = s.world.state.museum.pieces.len
  result.museumTotal = s.museumTotalArtifacts()
  result.helpWantedCompleted =
    farmer.playerStats.getOrDefault("completedHelpWanted", 0)
  result.houseUpgradeLevel = farmer.houseUpgradeLevel
  result.deepestMineLevel = s.world.state.deepestMineLevel

proc stardropSources(s: Session): set[StardropSource] =
  ## Utility.numStardropsFound's seven sources (Utility.cs:6065-6104). The
  ## mines stardrop counts when either CF_Mines was received or the level-100
  ## treasure chest was opened (chestConsumedMineLevels[100]).
  let mail = s.world.state.farmer.mail
  if mail.hasOrWillReceiveMail("CF_Fair"): result.incl ssFair
  if mail.hasOrWillReceiveMail("CF_Fish"): result.incl ssFish
  if minesStardrop(mail.hasOrWillReceiveMail("CF_Mines"),
                   s.world.state.chestConsumedMineLevels.getOrDefault(
                     100, false)):
    result.incl ssMines
  if mail.hasOrWillReceiveMail("CF_Sewer"): result.incl ssSewer
  if mail.hasOrWillReceiveMail("museumComplete"): result.incl ssMuseum
  if mail.hasOrWillReceiveMail("CF_Spouse"): result.incl ssSpouse
  if mail.hasOrWillReceiveMail("CF_Statue"): result.incl ssStatue

proc grandpaInputs(s: Session): GrandpaInputs =
  ## Gathers Utility.getGrandpaScore's inputs from the live world.
  let farmer = s.world.state.farmer
  result.totalMoneyEarned = max(farmer.money,
    int64(farmer.playerStats.getOrDefault("totalMoneyEarned", 0)))
  result.achievements = farmer.achievements
  result.hasSkullKey = "HasSkullKey" in farmer.mail.received
  result.communityCenterAccessible = "191393" in farmer.eventsSeen
  result.completedCommunityCenter =
    hasCompletedCommunityCenter(farmer.mail)
  result.marriedOrRoommates = farmer.spouse.len > 0
  result.homeUpgradeLevel = farmer.houseUpgradeLevel
  result.hasRustyKey = "HasRustyKey" in farmer.mail.received
  for friendship in s.world.state.friendships.values:
    if friendship.points >= 1975 and friendship.points <= 999999:
      inc result.friendsAt1975Plus
  result.farmerLevel = farmerLevel(farmer.farmingLevel, farmer.fishingLevel,
    farmer.foragingLevel, farmer.combatLevel, farmer.miningLevel,
    farmer.luckLevel)
  result.petLoveMessage = "petLoveMessage" in farmer.mail.received

proc perfectionInputs(s: Session): PerfectionInputs =
  ## Gathers Utility.percentGameComplete's inputs. Every denominator comes
  ## from the loaded content tables, so a dump with fewer rows simply lowers
  ## the denominator instead of hard-coding a count.
  let farmer = s.world.state.farmer
  var potentialShipped: seq[string] = @[]
  var fishIds = initHashSet[string]()
  for id, obj in s.content.objects:
    if isPotentialBasicShipped(id, obj.category, obj.kind,
                               obj.excludeFromShippingCollection):
      potentialShipped.add id
    if obj.kind == "Fish" and not obj.excludeFromShippingCollection:
      fishIds.incl id
  result.shippedPercent = shippedPercent(farmer.basicShipped, potentialShipped)

  var water, earth, desert, island, goldClock = false
  for building in s.world.state.buildings:
    case building.buildingType
    of "Water Obelisk": water = true
    of "Earth Obelisk": earth = true
    of "Desert Obelisk": desert = true
    of "Island Obelisk": island = true
    of "Gold Clock": goldClock = true
    else: discard
  result.obeliskTypesBuilt = obeliskTypesBuilt(water, earth, desert, island)
  result.hasGoldClock = goldClock
  result.completedAllMonsterSlayerQuests =
    farmer.hasCompletedAllMonsterSlayerQuests

  let characters = loadCharactersFile(s.assetRoot & "/data/characters.json")
  var counted, maxed = 0
  for character in characters:
    if not character.perfectionScore or not character.canSocialize:
      continue
    inc counted
    let friendship =
      s.world.state.friendships.getOrDefault(character.name)
    let needed = (if character.canBeRomanced: 8 else: 10) * 250
    if friendship.points >= needed:
      inc maxed
  result.maxedFriendshipPercent = maxedFriendshipPercent(maxed, counted)

  result.farmerLevel = farmerLevel(farmer.farmingLevel, farmer.fishingLevel,
    farmer.foragingLevel, farmer.combatLevel, farmer.miningLevel,
    farmer.luckLevel)
  let sources = s.stardropSources()
  result.foundAllStardrops =
    foundAllStardrops(sources, "gotMaxStamina" in farmer.mail.received)

  var cooked = 0
  for name, recipe in s.cooking.recipes:
    if name in farmer.knownCookingRecipes and recipe.outputs.len > 0 and
       recipe.outputs[0].itemId in farmer.recipesCooked:
      inc cooked
  result.cookedRecipesPercent = recipePercent(cooked, s.cooking.recipes.len)

  var crafted = 0
  for name in s.content.craftingRecipes.keys:
    if name != "Wedding Ring" and name in farmer.craftedRecipes:
      inc crafted
  result.craftedRecipesPercent =
    recipePercent(crafted, max(0, s.content.craftingRecipes.len - 1))

  var fishCaught = 0
  for fish in farmer.fishCaught:
    if unqualifiedObjectId(fish.itemId) in fishIds:
      inc fishCaught
  result.fishCaughtPercent = fishCaughtPercent(fishCaught, fishIds.len)
  result.goldenWalnutsFound = s.world.state.island.goldenWalnutsFound

proc grandpaScoreNow*(s: Session): int =
  ## Raw 0..21 Utility.getGrandpaScore for the shrine.
  grandpaScore(s.grandpaInputs())

proc grandpaCandlesNow*(s: Session): int =
  ## The candle count the shrine stores in Farm.grandpaScore.
  grandpaCandlesFromScore(s.grandpaScoreNow())

proc perfectionPercentNow*(s: Session): float =
  ## Utility.percentGameComplete for this save, 0..1.
  percentGameComplete(s.perfectionInputs())

proc refreshAchievements(s: Session): seq[int] =
  ## Unlocks every achievement whose condition and prerequisite are met.
  ## Returns the new indices and queues their names for the HUD.
  let stats = s.achievementStats()
  result = evaluate(s.achievementDefs, s.world.state.farmer.achievements,
                    stats)
  for index in result:
    s.world.state.farmer.achievements.incl index
    var name = "Achievement " & $index
    for def in s.achievementDefs:
      if def.index == index:
        name = def.name
        break
    s.pendingAchievementNotices.add name

proc questLogRows(s: Session): int =
  case s.questLog.page
  of qlpQuests: s.world.state.farmer.questLog.len
  of qlpCommunity: s.sortedBundleIndices().len
  of qlpJoja: JojaCdPrices.len
  of qlpSpecialOrders: s.specialOrderBoard.len + s.world.state.specialOrders.len
  of qlpTv: s.tvPrograms.len
  of qlpAchievements: s.achievementDefs.len

proc questLogTick(s: Session, up, down, left, right, use, prevSlot, nextSlot,
                  back: bool): bool =
  ## One tick of the progression panel. Returns true while it owns the pad.
  if not s.questLog.open:
    return false
  let rows = s.questLogRows()
  let action = s.questLog.handle(
    QuestLogInput(up: up, down: down, left: left, right: right,
                  confirm: use, back: back,
                  prevPage: prevSlot, nextPage: nextSlot),
    s.world.state.farmer.questLog.len, s.sortedBundleIndices().len,
    JojaCdPrices.len,
    s.specialOrderBoard.len + s.world.state.specialOrders.len,
    s.tvPrograms.len, s.achievementDefs.len)
  case action
  of qlaClose:
    s.playSfx(sfxCancel)
  of qlaChanged:
    s.playSfx(sfxSelect)
  of qlaConfirm:
    case s.questLog.page
    of qlpQuests:
      if s.questLog.cursor < s.world.state.farmer.questLog.len:
        let id = s.world.state.farmer.questLog[s.questLog.cursor].id
        if s.questEngine.accept(s.world.state.farmer.questLog, id):
          s.questLog.notice = "Quest accepted: " & id
          s.questLog.noticeTicks = 180
          s.playSfx(sfxSelect)
        else:
          s.questLog.notice = "Quest already active"
          s.questLog.noticeTicks = 120
          s.playSfx(sfxCancel)
    of qlpCommunity:
      let indices = s.sortedBundleIndices()
      if s.questLog.cursor < indices.len:
        let bundleIndex = indices[s.questLog.cursor]
        let definition = s.bundles.getOrDefault(bundleIndex)
        # A completed bundle with a pending reward: Cross is the note's
        # present button (JunimoNoteMenu.openRewardsMenu, JunimoNoteMenu.cs:
        # 1047-1054) and hands the parsed reward string over once.
        if s.world.state.communityCenter.bundleComplete(bundleIndex) and
           s.world.state.communityCenter.bundleRewards.getOrDefault(bundleIndex):
          let reward = parseBundleReward(definition.reward)
          let item = s.bundleRewardStack(reward)
          if reward.parsed and
             s.world.state.farmer.inventory.add(item) != 0:
            s.questLog.notice = "Inventory full"
            s.questLog.noticeTicks = 120
            s.playSfx(sfxCancel)
          else:
            discard collectBundleReward(s.world.state.communityCenter,
                                        s.bundles, bundleIndex)
            s.questLog.notice =
              if definition.reward.len > 0: "Reward: " & definition.reward
              else: "Bundle reward collected"
            s.questLog.noticeTicks = 180
            s.playSfx(sfxCoin)
        # Vault rows are money, not items: the note's purchase button charges
        # the last ingredient's stack (JunimoNoteMenu.cs:516-560).
        elif definition.isMoneyBundle:
          var money = s.world.state.farmer.money
          let outcome = purchaseBundle(s.world.state.communityCenter,
                                       s.bundles, bundleIndex, money)
          s.world.state.farmer.money = money
          if outcome.accepted:
            if outcome.areaCompleted:
              discard grantAreaCompleteReward(
                s.world.state.farmer.mail, definition.area)
              s.questLog.notice =
                "Area complete: " & outcome.areaRewardMail
              s.ccRestore = startRestoreArea(definition.area)
              s.questLog.closeQuestLog()
              s.setStatus(s.questLog.notice)
            else:
              s.questLog.notice = "Paid " & $outcome.price & "g"
            s.questLog.noticeTicks = 180
            s.playSfx(sfxCoin)
          elif outcome.noMoney:
            s.questLog.notice = "Not enough gold (" & $outcome.price & "g)"
            s.questLog.noticeTicks = 120
            s.playSfx(sfxCancel)
          else:
            s.questLog.notice = "Bundle already complete"
            s.questLog.noticeTicks = 120
            s.playSfx(sfxCancel)
        else:
          let selected = s.world.selectedItem
          if selected.isNone:
            s.questLog.notice = "Hold an item to donate"
            s.questLog.noticeTicks = 120
            s.playSfx(sfxCancel)
          else:
            var item = selected.get
            let outcome = deposit(s.world.state.communityCenter, s.bundles,
                                  bundleIndex, item)
            if outcome.accepted:
              let slot = s.world.selectedSlot
              if item.stack <= 0:
                s.world.state.farmer.inventory.slots[slot] = none(ItemStack)
              else:
                s.world.state.farmer.inventory.slots[slot] = some(item)
              if outcome.areaCompleted:
                discard grantAreaCompleteReward(
                  s.world.state.farmer.mail, definition.area)
                s.ccRestore = startRestoreArea(definition.area)
                s.questLog.closeQuestLog()
                s.setStatus("Area complete: " & outcome.areaRewardMail)
              s.questLog.notice =
                if outcome.areaCompleted: "Area complete: " & outcome.areaRewardMail
                elif outcome.bundleCompleted: "Bundle complete!"
                else: "Donated"
              s.questLog.noticeTicks = 180
              s.playSfx(sfxCoin)
            else:
              s.questLog.notice = "The bundle does not accept that item"
              s.questLog.noticeTicks = 120
              s.playSfx(sfxCancel)
    of qlpJoja:
      if not jojaMember(s.world.state.farmer.mail):
        s.questLog.notice = "Join Joja at the JojaMart counter first"
        s.questLog.noticeTicks = 150
        s.playSfx(sfxCancel)
      else:
        var money = s.world.state.farmer.money
        let purchase = buyJojaCd(s.world.state.communityCenter,
                                 s.world.state.farmer.mail, money,
                                 s.questLog.cursor)
        s.world.state.farmer.money = money
        if purchase.ok:
          s.questLog.notice = "Purchased for " & $purchase.price & "g"
          if jojaDevelopmentComplete(s.world.state.farmer.mail):
            # All five packages queued: the Joja equivalent of a fully
            # restored Community Center (JojaCDMenu.cs:98-149).
            s.questLog.notice = "Joja Community Development complete!"
          s.questLog.noticeTicks = 180
          s.playSfx(sfxCoin)
        elif purchase.alreadyOwned:
          s.questLog.notice = "Already purchased"
          s.questLog.noticeTicks = 120
          s.playSfx(sfxCancel)
        else:
          s.questLog.notice = "Not enough gold"
          s.questLog.noticeTicks = 120
          s.playSfx(sfxCancel)
    of qlpSpecialOrders:
      if s.questLog.cursor < s.specialOrderBoard.len:
        let key = s.specialOrderBoard[s.questLog.cursor]
        if s.specialOrderDefs.hasKey(key):
          s.world.state.specialOrders.add initActiveOrder(
            s.specialOrderDefs[key], s.world.state.daysPlayed)
          s.refreshSpecialOrderBoard()
          s.questLog.notice = "Accepted: " & s.specialOrderDefs[key].name
          s.questLog.noticeTicks = 180
          s.playSfx(sfxSelect)
      else:
        let index = s.questLog.cursor - s.specialOrderBoard.len
        if index >= 0 and index < s.world.state.specialOrders.len:
          let selected = s.world.selectedItem
          if selected.isNone:
            s.questLog.notice = "Hold an item to donate"
            s.questLog.noticeTicks = 120
            s.playSfx(sfxCancel)
          else:
            let tags = orderItemTags(selected.get)
            var order = s.world.state.specialOrders[index]
            let outcome = order.donateHeld(tags, selected.get.stack)
            s.world.state.specialOrders[index] = order
            s.questLog.notice = outcome.message
            s.questLog.noticeTicks = 180
            s.playSfx(if outcome.accepted: sfxCoin else: sfxCancel)
            if order.status == osComplete:
              # Grant the typed rewards and retire the order, like
              # SpecialOrder.MarkCompleted + the reward list.
              if order.rewardMoney > 0:
                s.world.state.farmer.money += order.rewardMoney
              for mail in order.rewardMail:
                discard s.world.state.farmer.mail.addMailForTomorrow(mail)
              s.questLog.notice = "Order complete: " & order.name
              s.questLog.noticeTicks = 240
              s.world.state.specialOrders.delete(index)
              s.refreshSpecialOrderBoard()
    of qlpTv:
      if s.questLog.cursor < s.tvPrograms.len:
        let program = s.tvPrograms[s.questLog.cursor]
        if program.channel == tvcCooking and program.recipeName.len > 0:
          if s.world.state.farmer.knownCookingRecipes.contains(program.recipeName):
            s.questLog.notice = "Recipe already known: " & program.recipeName
            s.questLog.noticeTicks = 150
            s.playSfx(sfxCancel)
          else:
            s.world.state.farmer.knownCookingRecipes.incl program.recipeName
            s.questLog.notice = "Learned recipe: " & program.recipeName
            s.questLog.noticeTicks = 180
            s.playSfx(sfxCoin)
        else:
          s.questLog.notice = program.title & ": " &
            (if programLines(program).len > 0: programLines(program)[0] else: "")
          s.questLog.noticeTicks = 180
          s.playSfx(sfxSelect)
    of qlpAchievements:
      let unlocked = s.refreshAchievements()
      if unlocked.len > 0:
        var name = $unlocked[0]
        for def in s.achievementDefs:
          if def.index == unlocked[0]:
            name = def.name
            break
        s.questLog.notice = "Achievement unlocked: " & name
        s.questLog.noticeTicks = 220
        s.playSfx(sfxCoin)
      elif s.questLog.cursor < s.achievementDefs.len:
        let def = s.achievementDefs[s.questLog.cursor]
        let earned = def.index in s.world.state.farmer.achievements
        s.questLog.notice = def.name & ": " & def.description &
          (if earned: " [unlocked]" else: " [locked]")
        s.questLog.noticeTicks = 200
        s.playSfx(sfxSelect)
  of qlaNone:
    discard
  true

proc questLogView(s: Session): quest_view.QuestLogView =
  result.screenWidth = s.screenWidth
  result.screenHeight = s.screenHeight
  result.page = s.questLog.page
  result.selected = s.questLog.cursor
  result.notice = s.questLog.notice
  case s.questLog.page
  of qlpQuests:
    result.title = "Journal"
    result.subtitle = $s.world.state.farmer.questLog.len & " quest(s)"
    for entry in s.world.state.farmer.questLog:
      let title = if entry.title.len > 0: entry.title else: "Quest " & entry.id
      let status =
        if entry.completed: " [done]"
        elif entry.accepted: " [active]"
        else: " [new]"
      result.rows.add title & status
  of qlpCommunity:
    result.title = "Community Center"
    if s.questLog.areaFilter >= 0:
      result.title = community_center.areaName(s.questLog.areaFilter)
    var complete = 0
    for index in s.sortedBundleIndices():
      let bundle = s.bundles[index]
      let slots = s.world.state.communityCenter.bundles.getOrDefault(index)
      var filled = 0
      for slot in slots:
        if slot: inc filled
      let done = s.world.state.communityCenter.bundleComplete(index)
      if done: inc complete
      let price = bundlePrice(bundle)
      let progress =
        if price > 0 and not done: $price & "g"
        else: $filled & "/" & $max(1, bundle.ingredients.len)
      let pending = s.world.state.communityCenter.bundleRewards.getOrDefault(index)
      result.rows.add community_center.areaName(bundle.area) & " - " &
        (if bundle.displayName.len > 0: bundle.displayName else: bundle.name) &
        " " & progress &
        (if done: " [complete]" else: "") &
        (if pending: " [reward ready]" else: "")
    result.stars = s.world.state.communityCenter.stars
    result.subtitle = $complete & " bundle(s) complete, " &
      $s.world.state.communityCenter.stars & " star(s)"
  of qlpJoja:
    result.title = "Joja Community Development"
    let labels = jojaAreaLabels()
    for button, label in labels:
      let owned = jojaCdOwned(s.world.state.farmer.mail, button)
      result.rows.add label & "  " & $JojaCdPrices[button] & "g" &
        (if owned: " [owned]" else: "")
    result.subtitle = "Membership: " &
      (if jojaMember(s.world.state.farmer.mail): "active" else: "not joined") &
      "   Gold: " & $s.world.state.farmer.money & "g"
  of qlpSpecialOrders:
    result.title = "Special Orders"
    result.subtitle = $s.specialOrderBoard.len & " on the board, " &
      $s.world.state.specialOrders.len & " accepted"
    for key in s.specialOrderBoard:
      if s.specialOrderDefs.hasKey(key):
        let def = s.specialOrderDefs[key]
        result.rows.add "[board] " & def.name & " - " & def.requester
    for order in s.world.state.specialOrders:
      result.rows.add order.orderLine(s.world.state.daysPlayed)
  of qlpTv:
    result.title = "Television"
    result.subtitle = "Programs for today"
    for program in s.tvPrograms:
      let lines = programLines(program)
      result.rows.add program.title & ": " &
        (if lines.len > 0: lines[0] else: "")
  of qlpAchievements:
    result.title = "Achievements"
    result.subtitle = $countUnlocked(s.achievementDefs,
      s.world.state.farmer.achievements) & "/" & $s.achievementDefs.len &
      " unlocked"
    for entry in progressList(s.achievementDefs,
                              s.world.state.farmer.achievements):
      result.rows.add (if entry.unlocked: "[x] " else: "[ ] ") &
        entry.name & " - " & entry.description
  result.footer = "L1/R1 page   D-pad select   Cross confirm   Circle close"

proc drawQuestLogPanel(s: Session, commands: ptr RhiCmd, count,
                       maxCommands: cint): cint =
  quest_view.drawQuestLog(commands, count, maxCommands, s.questLogView())

proc drawMuseumPanel(s: Session, commands: ptr RhiCmd, count,
                     maxCommands: cint): cint =
  museum_view.drawMuseumMenu(commands, count, maxCommands, s.museumView())


proc addMineLoot(s: Session, loot: seq[MineLoot]) =
  ## Converts rolled mine loot into inventory items/money. Object ids resolve
  ## through Data/Objects exactly like Object's constructor (Object.cs:886-
  ## 900); weapons keep their Data/Weapons name. A full inventory drops the
  ## remainder silently, which is the MVP's known limitation (vanilla turns it
  ## into Debris on the ground).
  for entry in loot:
    case entry.kind
    of mlkMoney:
      s.world.state.farmer.money += int64(entry.count)
      s.playSfx(sfxCoin)
    of mlkWeapon:
      var item = initItemStack("MeleeWeapon", entry.itemId, max(1, entry.count))
      if s.world.content.weapons.hasKey(entry.itemId):
        item.name = s.world.content.weapons[entry.itemId].name
      discard s.world.state.farmer.inventory.add(item)
      s.playSfx(sfxPickup)
    of mlkObject:
      var item = initItemStack("Object", entry.itemId, max(1, entry.count))
      let data = s.world.content.objectById(entry.itemId)
      if data.isSome:
        item.applyObjectData(data.get)
      discard s.world.state.farmer.inventory.add(item)
      s.playSfx(sfxPickup)

proc breakMineAndLoot(s: Session, x, y: int): bool =
  ## Pickaxe on a mine tile: a stone uses the normal ladder path, a barrel
  ## yields BreakableContainer loot. Returns true only when something broke so
  ## the caller can fall through to map actions otherwise.
  let broken = breakMineStoneAt(s.world, x, y)
  if broken.broke:
    s.playSfx(sfxStoneStep)
    # Stone/ore drops and the mining experience breakStone awards
    # (GameLocation.cs:14884-15114, MineShaft.cs:3614-3689).
    if broken.loot.len > 0:
      s.addMineLoot(broken.loot)
    if broken.xp > 0:
      discard s.world.state.farmer.gainExperience(skMining, broken.xp)
    return true
  if broken.containerBroken:
    s.playSfx(sfxStoneStep)
    if broken.loot.len > 0:
      s.addMineLoot(broken.loot)
      s.setStatus("Found something in the barrel")
    else:
      s.setStatus("The barrel cracked")
    return true
  false

proc breakVolcanoAndLoot(s: Session, x, y: int): bool =
  ## Pickaxe/axe on a generated Volcano node or barrel. The rules (stone ids,
  ## container loot, sentry spawn) live in sim/volcano + sim/mine_loot; this is
  ## the same host glue as the mine's breakMineAndLoot.
  if not gVolcanoActive:
    return false
  var hasObject = false
  for obj in gVolcanoFloor.entities.objects:
    if obj.x == x and obj.y == y:
      hasObject = true
      break
  if not hasObject:
    return false
  let slot = s.world.state.farmer.currentToolIndex
  if slot < 0 or slot >= s.world.state.farmer.inventory.slots.len:
    return false
  if s.world.state.farmer.inventory.slots[slot].isNone:
    return false
  let toolId = s.world.state.farmer.inventory.slots[slot].get.itemId.toLowerAscii
  if toolId != "pickaxe" and toolId != "axe":
    return false
  var professions: seq[int]
  for profession in s.world.state.farmer.professions:
    professions.add profession
  var rng = createDaySaveRandom(uint32(s.world.state.daysPlayed),
    s.world.state.uniqueIdForThisGame, float64(x * 1000), float64(y),
    float64(gVolcanoLevel))
  let farmer = s.world.state.farmer
  let broken = breakVolcanoObject(
    gVolcanoFloor, x, y, rng,
    daysPlayed = int(s.world.state.daysPlayed),
    miningLevel = farmer.miningLevel, luckLevel = farmer.luckLevel,
    dailyLuck = s.world.state.dailyLuck, professions = professions)
  if not broken.broke:
    return false
  gVolcanoBrokenObjects.incl (x: x, y: y)
  s.playSfx(sfxStoneStep)
  if broken.loot.len > 0:
    s.addMineLoot(broken.loot)
  if broken.xp > 0:
    discard s.world.state.farmer.gainExperience(skMining, broken.xp)
  if broken.special851Quality2:
    # BreakableContainer.cs:562-566: the well barrel's 851 is quality 2 (gold).
    var item = initItemStack("Object", "851", 1, quality = 2)
    let data = s.world.content.objectById("851")
    if data.isSome:
      item.applyObjectData(data.get)
    discard s.addItemToInventory(item)
    s.setStatus("A polished cinder shard")
  elif broken.spawnDwarvishSentry:
    spawnVolcanoSentry(s.world, x, y)
    s.setStatus("A Dwarvish Sentry appears!")
  elif broken.requestLimitedNuts:
    # BreakableContainer.cs:557 -> FarmerTeam.RequestLimitedNutDrops; the pool
    # drops a golden walnut up to five times (FarmerTeam.cs:853-887).
    let drop = s.world.state.island.requestLimitedNutDrops("VolcanoBarrel", 5)
    if drop.dropped and s.world.state.island.addWalnuts(drop.amount):
      s.setStatus("Golden walnut! " &
        $s.world.state.island.goldenWalnutsFound & "/130")
      s.playSfx(sfxCoin)
    else:
      s.setStatus("Something rattled loose")
  true

proc volcanoLootItem(qualifiedId: string): ItemStack =
  ## Volcano chest loot uses vanilla's qualified spellings ("(O)848",
  ## "(B)854", "(W)57", "(H)76"); split the type letter off.
  if qualifiedId.len > 3 and qualifiedId[0] == '(':
    let kind = qualifiedId[1]
    let id = qualifiedId[3 .. ^1]
    case kind
    of 'B': initItemStack("BigCraftable", id, 1)
    of 'W': initItemStack("MeleeWeapon", id, 1)
    of 'H': initItemStack("Hat", id, 1)
    else: initItemStack("Object", id, 1)
  else:
    initItemStack("Object", qualifiedId, 1)

proc tryVolcanoAction(s: Session, x, y: int): bool =
  ## Use-button actions on a generated Volcano floor: open a chest, press a
  ## dwarf-gate switch, or use the level-5 shop counter. Mirrors the mine's
  ## host glue; the rules (loot tables, gate state, shop gate) are sim/volcano.
  if not gVolcanoActive:
    return false
  let chestIndex = volcanoChestAt(x, y)
  if chestIndex >= 0:
    for qualified in gVolcanoFloor.chests[chestIndex].items:
      discard s.addItemToInventory(volcanoLootItem(qualified))
    gVolcanoOpenedChests.incl (x: x, y: y)
    s.playSfx(sfxPickup)
    s.setStatus("Found something in the chest")
    return true
  let shop = volcanoShopForTile(buildingTileIndexAt(x, y),
    "HasDwarvishTranslationGuide" in s.world.state.farmer.mail.received)
  if shop.isSome:
    s.openShopMenu(shop.get)
    return true
  for gate in gVolcanoFloor.gates.mitems:
    if gate.pressDwarfSwitch((x: x, y: y)):
      s.playSfx(sfxSelect)
      s.setStatus(if gate.opened: "The gate opened" else: "A switch clicked")
      if gate.opened and gVolcanoMap.layerIndex.hasKey("Buildings"):
        # DwarfGate.ApplyTiles (:225-235): the opened gate removes the
        # Buildings tile the player walks through.
        let layerIndex = gVolcanoMap.layerIndex["Buildings"]
        let tileX = gate.position.x
        let tileY = gate.position.y + 1
        if tileX >= 0 and tileY >= 0 and tileX < VolcanoCell and
           tileY < VolcanoCell:
          gVolcanoMap.layers[layerIndex].tiles[tileY * VolcanoCell + tileX] =
            EmptyTileCode
      return true
  false

proc chestIndexAt*(s: Session, x, y: int): int =
  ## Index in GameSave.chests of the Chest on this tile of the current
  ## location, or -1. Chests live in the location's <objects> dictionary, so
  ## the location name is part of the identity.
  let location = locationName(gLocation)
  for i, chest in s.world.state.chests:
    if chest.location == location and chest.tileX == x and chest.tileY == y:
      return i
  -1

proc crabPotIndexAt*(s: Session, x, y: int): int =
  ## Index in GameSave.crabPots of the pot on this tile of the current
  ## location, or -1 (the <objects> dictionary is location-keyed).
  let location = locationName(gLocation)
  for i, pot in s.world.state.crabPots:
    if pot.location == location and pot.tileX == x and pot.tileY == y:
      return i
  -1

proc furnitureIndexAt*(s: Session, x, y: int): int =
  ## Index of a FarmHouse Furniture whose bounding box covers the tile, or -1.
  ## Furniture has no location field: the loader only types FarmHouse entries.
  if gLocation != locationFarmHouse:
    return -1
  for i, furniture in s.world.state.furniture:
    if x * 64 + 32 >= furniture.boxX and x * 64 + 32 < furniture.boxX + furniture.boxW and
       y * 64 + 32 >= furniture.boxY and y * 64 + 32 < furniture.boxY + furniture.boxH:
      return i
  -1

proc dropHeldOne*(s: Session) =
  ## Consume one unit of the selected stack (placement uses one item).
  let slot = s.world.selectedSlot
  if slot < 0 or slot >= s.world.state.farmer.inventory.slots.len:
    return
  if s.world.state.farmer.inventory.slots[slot].isSome:
    var item = s.world.state.farmer.inventory.slots[slot].get
    dec item.stack
    if item.stack <= 0:
      s.world.state.farmer.inventory.slots[slot] = none(ItemStack)
    else:
      s.world.state.farmer.inventory.slots[slot] = some(item)

proc tileOccupied*(s: Session, x, y: int): bool =
  ## A tile already holding a chest or furniture cannot receive another one.
  if s.chestIndexAt(x, y) >= 0:
    return true
  s.furnitureIndexAt(x, y) >= 0

proc tryPlaceHeldObject*(s: Session, x, y: int): bool =
  ## Big craftables and decoration items go down on the faced empty tile, the
  ## object-placement half of GameLocation.checkAction. Chests become typed
  ## ChestState, furniture a FurnitureState, wallpaper/flooring applied
  ## patterns. Tools, seeds and ordinary objects fall through (they belong to
  ## the tool path).
  let held = s.world.selectedItem
  if held.isNone:
    return false
  let item = held.get
  if item.itemId == CrabPotItemId or item.name == "Crab Pot":
    # CrabPot.placementAction (CrabPot.cs:167-191): the tile must be open
    # water with water on one axis and nothing already placed there.
    if s.crabPotIndexAt(x, y) >= 0 or s.chestIndexAt(x, y) >= 0 or
       s.world.state.machineIndexAt(x, y) >= 0:
      s.showActionNotice("Something is already there")
      return true
    if not isValidCrabPotLocationTile(s.world.map, x, y):
      s.showActionNotice("The crab pot needs water")
      return true
    var pot = initCrabPot(locationName(gLocation), x, y)
    pot.updateOffset(s.world.map)
    s.world.state.crabPots.add pot
    s.dropHeldOne()
    s.playSfx(sfxWater)
    return true
  if item.itemType == "BigCraftable" and
     (item.itemId == "130" or item.name == "Chest"):
    if s.tileOccupied(x, y) or not movement.isTilePassable(s.world, x, y):
      s.showActionNotice("Can't place the chest here")
      return true
    s.world.state.chests.add ChestState(location: locationName(gLocation),
      tileX: x, tileY: y, itemId: item.itemId, name: item.name,
      special: csNone, items: initChestItems())
    s.dropHeldOne()
    s.playSfx(sfxShip)
    return true
  if item.itemType == "Furniture":
    if gLocation != locationFarmHouse:
      return false
    if s.tileOccupied(x, y):
      s.showActionNotice("Something is already there")
      return true
    # Furniture source cells come from the furniture sheet (512 px = 32
    # columns of 16 px). Default 1x2 footprint; rotation swaps the box.
    const SheetColumns = 32
    let index = max(0, if item.spriteIndex >= 0: item.spriteIndex
                      else: parseIntOrZero(item.itemId))
    let sourceX = (index mod SheetColumns) * 16
    let sourceY = (index div SheetColumns) * 32
    let rotation = 0
    let boxW = if rotation mod 2 == 0: 64 else: 128
    let boxH = if rotation mod 2 == 0: 128 else: 64
    s.world.state.furniture.add FurnitureState(
      name: item.name, itemId: item.itemId,
      tileX: x, tileY: y, sourceX: sourceX, sourceY: sourceY,
      sourceW: 16, sourceH: 32,
      boxX: x * 64, boxY: y * 64, boxW: boxW, boxH: boxH,
      furnitureType: 0, rotations: 4, currentRotation: rotation)
    s.dropHeldOne()
    s.playSfx(sfxShip)
    return true
  if item.itemType in ["Wallpaper", "Flooring"]:
    if gLocation != locationFarmHouse:
      return false
    let wallId = s.world.map.effectiveTileProperty("Back", x, y, "WallID")
    let floorId = s.world.map.effectiveTileProperty("Back", x, y, "FloorID")
    if item.itemType == "Wallpaper" and wallId.len > 0:
      s.world.state.appliedWallpaper[wallId] = item.itemId
      s.dropHeldOne()
      s.playSfx(sfxSelect)
      return true
    if item.itemType == "Flooring" and floorId.len > 0:
      s.world.state.appliedFloor[floorId] = item.itemId
      s.dropHeldOne()
      s.playSfx(sfxSelect)
      return true
    s.showActionNotice("Stand facing the wall or floor")
    return true
  # Sprinklers, torches, fences, gates and machines are Object dictionary
  # entries too (Object.placementAction, Object.cs:6194-7065).
  var placeable = item
  let placement = placeAt(s.world, placeable, x, y)
  if placement.handled:
    if placement.placed:
      s.dropHeldOne()
      s.playSfx(sfxShip)
    s.showActionNotice(placement.message)
    return true
  false

proc tryObjectAction*(s: Session, x, y: int): bool =
  ## Crab pots, placed decor (gates/torches), shipping bin and chests in front
  ## of the farmer, before the map Action lookup (GameLocation.checkAction
  ## checks objects first).
  let heldItem = s.world.selectedItem
  let holdingTool = heldItem.isSome and
                    heldItem.get.itemType in ["Axe", "Pickaxe"]
  if not holdingTool:
    # Gate and big-torch action (Fence.checkForAction, Fence.cs:348-380;
    # Torch.checkForAction, Torch.cs:78-116). A held axe/pickaxe falls through
    # to the tool path so it can remove them.
    let gate = s.world.toggleGateAt(x, y)
    if gate.handled:
      s.showActionNotice(gate.message)
      s.playSfx(sfxSelect)
      return true
    let torch = s.world.toggleTorchAt(x, y)
    if torch.handled:
      s.showActionNotice(torch.message)
      s.playSfx(sfxSelect)
      return true
  if s.world.shippingBinAt(x, y):
    # The shipping bin is an ItemGrabMenu in vanilla; a negative index tells
    # the grab menu to edit GameSave.shippingBin instead of a Chest.
    s.grab.openGrab(-1)
    s.playSfx(sfxSelect)
    return true
  let crabPot = s.crabPotIndexAt(x, y)
  if crabPot >= 0:
    # CrabPot.checkForAction (CrabPot.cs:243-343): bait goes in first, a ready
    # pot opens its contents, an empty unbaited pot is picked back up.
    let hasLuremaster = LuremasterProfession in s.world.state.farmer.professions
    let held = s.world.selectedItem
    if held.isSome and s.world.state.crabPots[crabPot].baitCrabPot(
        held.get, hasLuremaster):
      s.dropHeldOne()
      s.playSfx(sfxShip)
      return true
    if not s.world.state.crabPots[crabPot].items.isEmpty:
      s.grabCrabPot = crabPot
      s.grabTitle = "Crab Pot"
      s.grab.openGrab(0)
      s.playSfx(sfxSelect)
      return true
    if s.world.state.crabPots[crabPot].baitId.len == 0:
      let item = pickUpCrabPot(s.world.state.crabPots[crabPot])
      if s.world.state.farmer.inventory.add(item) > 0:
        s.showActionNotice("No room for the crab pot")
      else:
        s.world.state.crabPots.delete(crabPot)
        s.playSfx(sfxPickup)
      return true
    s.showActionNotice("Nothing yet")
    return true
  let chest = s.chestIndexAt(x, y)
  if chest >= 0:
    let held = s.world.selectedItem
    if held.isSome and held.get.itemType in ["Axe", "Pickaxe"]:
      if not s.world.state.chests[chest].items.isEmpty:
        s.showActionNotice("Empty the chest first")
        return true
      let chestState = s.world.state.chests[chest]
      var item = initItemStack("BigCraftable",
                               if chestState.itemId.len > 0: chestState.itemId
                               else: "130", 1)
      item.name = if chestState.name.len > 0: chestState.name else: "Chest"
      if s.world.state.farmer.inventory.add(item) > 0:
        s.showActionNotice("No room for the chest")
        return true
      s.world.state.chests.delete(chest)
      s.playSfx(sfxPickup)
      return true
    s.grab.openGrab(chest)
    s.playSfx(sfxSelect)
    return true
  let furniture = s.furnitureIndexAt(x, y)
  if furniture >= 0:
    let held = s.world.selectedItem
    if not (held.isSome and held.get.itemType in ["Axe", "Pickaxe"]) and
       isTvFurniture(s.world.state.furniture[furniture].itemId):
      # TV.checkForAction opens the channel menu (TV.cs:46-84); the port's
      # existing Television page is that menu.
      s.questLog.openQuestLog(qlpTv)
      s.playSfx(sfxSelect)
      return true
    if held.isSome and held.get.itemType in ["Axe", "Pickaxe"]:
      let f = s.world.state.furniture[furniture]
      var item = initItemStack("Furniture", f.itemId, 1)
      item.name = f.name
      item.spriteIndex = (f.sourceY div 32) * 32 + (f.sourceX div 16)
      if s.world.state.farmer.inventory.add(item) > 0:
        s.showActionNotice("No room for the furniture")
        return true
      s.world.state.furniture.delete(furniture)
      s.playSfx(sfxPickup)
      return true
    return false
  s.tryPlaceHeldObject(x, y)

proc tryRotateFurniture*(s: Session, x, y: int): bool =
  ## Rotate the faced furniture when it supports more than one orientation
  ## (Furniture.rotate, Furniture.cs:1150-1165). Odd rotations swap the
  ## bounding box and source cell width/height.
  let index = s.furnitureIndexAt(x, y)
  if index < 0:
    return false
  var furniture = s.world.state.furniture[index]
  if furniture.rotations <= 1:
    return false
  furniture.currentRotation =
    (furniture.currentRotation + 1) mod max(1, furniture.rotations)
  if furniture.currentRotation mod 2 == 1:
    swap(furniture.boxW, furniture.boxH)
    swap(furniture.sourceW, furniture.sourceH)
  s.world.state.furniture[index] = furniture
  s.playSfx(sfxSelect)
  true

proc openMineChest(s: Session, x, y: int): bool =
  ## Basic treasure chest: one open per chest, contents rolled from the mine
  ## table on first use (MineShaft.getSpecialItemForThisMineLevel subset).
  if not gMineFloorActive:
    return false
  let index = gMineFloor.containerAt(x, y)
  if index < 0 or gMineFloor.containers[index].kind != mcChest:
    return false
  let loot = gMineFloor.openChestAt(x, y, int(s.world.state.daysPlayed))
  # Treasure-room specials (MineShaft.getTreasureRoomItem, :2213-2215): the
  # level-100 chest holds a Stardrop and is consumed once.
  let special = specialChestLoot(gMineState.mineLevel,
                                 gMineState.chestConsumedLevels)
  if special.consume:
    gMineState.chestConsumedLevels[100] = true
    s.world.state.chestConsumedMineLevels[100] = true
    discard s.addItemToInventory(initItemStack("Object", special.itemId, 1))
    s.setStatus("You found a Stardrop!")
    s.playSfx(sfxBigSelect)
    return true
  s.addMineLoot(loot)
  s.setStatus("Opened the chest")
  s.playSfx(sfxPickup)
  true
# --- carpenter and animal overlays -----------------------------------------
# The pure rules live in sim/carpenter, ui/carpenter_ui and sim/animals; this
# block is only the host glue between them, the save and the pad.

proc farmMapFor(s: Session): GameMap =
  ## Building construction always targets the Farm, even when the player is
  ## standing in the FarmHouse (CarpenterMenu targets Game1.getFarm()).
  if s.world.farmMap.width > 0: s.world.farmMap else: s.world.map

proc setMessage*(s: Session, message: string) =
  ## Carpenter notice line; the view shows it until messageTicks runs out.
  s.carpentry.message = message
  s.carpentry.messageTicks = 180

proc carpenterTile(s: Session): tuple[x, y: int] =
  standingTile(movement.playerBox(s.world))

proc loadFarmAnimals(s: Session) =
  if s.farmAnimalsLoaded:
    return
  s.farmAnimalsLoaded = true
  s.farmAnimals = loadFarmAnimalData(s.assetRoot & "/data/farm_animals.json")

proc upgradeBlueprintFor(s: Session, buildingType: string): string =
  for id, data in s.content.buildings:
    if data.buildingToUpgrade == buildingType:
      return id

proc buildingDataFor(s: Session, building: BuildingState): BuildingData =
  if s.content.buildings.hasKey(building.buildingType):
    s.content.buildings[building.buildingType]
  else:
    BuildingData(id: building.buildingType,
                 sizeX: building.tilesWide, sizeY: building.tilesHigh,
                 maxOccupants: building.maxOccupants)

proc refreshCarpenterEntries(s: Session) =
  var entries: seq[CarpenterEntry]
  for id in blueprintsFor(s.content.buildings, s.world.state):
    let data = s.content.buildings[id]
    let check = canAfford(s.world.state, data)
    var detail = $data.buildCost & "g"
    for line in materialLines(data):
      detail &= "  " & line
    entries.add CarpenterEntry(
      kind: (if data.buildingToUpgrade.len > 0: cekUpgrade else: cekBlueprint),
      id: id, label: id & "  (" & $data.sizeX & "x" & $data.sizeY & ")",
      detail: detail, enabled: check.ok)
  for i, building in s.world.state.buildings:
    entries.add CarpenterEntry(kind: cekMove, id: "move:" & $i,
      label: "Move: " & building.buildingType,
      detail: "(" & $building.tileX & "," & $building.tileY & ")", enabled: true)
    let upgrade = s.upgradeBlueprintFor(building.buildingType)
    if upgrade.len > 0:
      let data = s.content.buildings[upgrade]
      let check = canAfford(s.world.state, data)
      entries.add CarpenterEntry(kind: cekUpgrade,
        id: "upgrade:" & $i & ":" & upgrade,
        label: "Upgrade: " & building.buildingType & " -> " & upgrade,
        detail: $data.buildCost & "g  " & $data.buildMaterials.len & " materials",
        enabled: check.ok)
    entries.add CarpenterEntry(kind: cekDemolish, id: "demolish:" & $i,
      label: "Demolish: " & building.buildingType,
      detail: "(" & $building.tileX & "," & $building.tileY & ")", enabled: true)
  s.carpentry.setCarpenterEntries(entries)

proc openCarpenterMenu*(s: Session) =
  s.loadFarmAnimals()
  let tile = s.carpenterTile()
  s.carpentry.openCarpenterUi(@[], tile.x, tile.y)
  s.refreshCarpenterEntries()

proc applyCarpenterSelection*(s: Session) =
  let entry = s.carpentry.selectedEntry()
  if entry.isNone:
    return
  let e = entry.get
  if not e.enabled:
    s.setMessage(if e.detail.len > 0: e.detail else: "Not available yet")
    s.playSfx(sfxCancel)
    return
  case e.kind
  of cekBlueprint:
    let tile = s.carpenterTile()
    s.carpentry.beginPlacement(e.id, tile.x, tile.y)
    s.playSfx(sfxSelect)
  of cekMove:
    let index = parseInt(e.id["move:".len .. ^1])
    if index >= 0 and index < s.world.state.buildings.len:
      let building = s.world.state.buildings[index]
      s.carpentry.beginPlacement("", building.tileX, building.tileY, index)
      s.playSfx(sfxSelect)
  of cekUpgrade:
    let parts = e.id.split(':')
    if parts.len == 3:
      let index = parseInt(parts[1])
      let data = s.content.buildings.getOrDefault(parts[2])
      if s.world.state.upgradeBuilding(index, data):
        s.setMessage("Upgrade started: " & parts[2])
        s.playSfx(sfxSelect)
      else:
        s.setMessage("Cannot upgrade that building")
        s.playSfx(sfxCancel)
      s.refreshCarpenterEntries()
  of cekDemolish:
    let index = parseInt(e.id["demolish:".len .. ^1])
    if s.world.state.demolishBuilding(index):
      s.setMessage("Building demolished")
      s.playSfx(sfxHoe)
      s.refreshCarpenterEntries()
    else:
      s.playSfx(sfxCancel)

proc newBuildingId(s: Session): string =
  inc s.nextBuildingSerial
  var hex = ""
  var value = s.nextBuildingSerial
  while value > 0:
    hex = "0123456789abcdef"[value and 0xF] & hex
    value = value shr 4
  while hex.len < 12:
    hex = "0" & hex
  "00000000-0000-0000-0000-" & hex

proc carpenterBlocked(s: Session): proc(tileX, tileY: int): bool =
  ## Objects and machines under the footprint make it unbuildable, the way
  ## GameLocation.isBuildable's CanItemBePlacedHere check rejects them
  ## (GameLocation.cs:17131-17152).
  result = proc(tileX, tileY: int): bool =
    for obj in s.world.state.farm.objects:
      if obj.tileX == tileX and obj.tileY == tileY:
        return true
    for machine in s.world.state.machines:
      if machine.tileX == tileX and machine.tileY == tileY:
        return true

proc applyCarpenterPlacement*(s: Session) =
  let map = s.farmMapFor()
  let box = movement.playerBox(s.world)
  if s.carpentry.targetBuilding >= 0:
    let check = s.world.state.moveBuilding(map, box,
      s.carpentry.targetBuilding, s.carpentry.placeX, s.carpentry.placeY,
      s.carpenterBlocked())
    if check.ok:
      s.setMessage("Building moved")
      s.playSfx(sfxSelect)
    else:
      s.setMessage(check.reason)
      s.playSfx(sfxCancel)
    s.carpentry.cancelPlacement()
    s.refreshCarpenterEntries()
    return
  if s.carpentry.pendingId.len == 0:
    s.carpentry.cancelPlacement()
    return
  let data = s.content.buildings.getOrDefault(s.carpentry.pendingId)
  let check = s.world.state.placeBuilding(map, box, data,
    s.carpentry.placeX, s.carpentry.placeY, s.newBuildingId(),
    s.carpenterBlocked())
  if check.ok:
    s.setMessage(data.id & " construction started")
    s.playSfx(sfxSelect)
    s.carpentry.cancelPlacement()
    s.refreshCarpenterEntries()
  else:
    s.setMessage(check.reason)
    s.playSfx(sfxCancel)

proc animalBuildingTargets(s: Session, house: string,
                           exclude = -1): tuple[labels: seq[string],
                                                valid: seq[bool]] =
  ## One row per constructed building, in save order. Valid means the building
  ## accepts this animal house and has room (AnimalHouse.isFull).
  for i, building in s.world.state.buildings:
    if i == exclude:
      continue
    let data = s.buildingDataFor(building)
    let capacity = if building.maxOccupants > 0: building.maxOccupants
                   else: data.maxOccupants
    let room = capacity <= 0 or building.animals.len < capacity
    let accepts = data.validOccupantTypes.len == 0 or
                  data.validOccupantTypes.contains(house)
    let valid = accepts and room and building.daysOfConstructionLeft == 0
    result.labels.add building.buildingType & " (" & $building.tileX & "," &
                      $building.tileY & ") " & $building.animals.len & "/" &
                      $capacity
    result.valid.add valid

proc canAdoptPetFromMarnie*(s: Session): bool =
  ## GameLocation.cs:11063: year 2+ with no pet, or either Marnie adoption
  ## mail flag. The pet itself lives in <characters> (Farmer.pet).
  canAdoptPet(s.world.state.date.year,
              alreadyHasPet = s.world.state.farmer.pet.isSome,
              marnieMail = "MarniePetAdoption" in s.world.state.farmer.mail.received or
                           "MarniePetRejectedAdoption" in s.world.state.farmer.mail.received)

proc marnieCounterBehavior*(s: Session, counterX, counterY: int):
    AnimalShopCounter =
  ## GameLocation.animalShop's world state (GameLocation.cs:11040-11105):
  ## Marnie's presence and tile, the catalogue, her island trip and Tuesday.
  var present = false
  var atCounter = false
  var islandToday = false
  if int(s.npcHandle) != -1:
    for i in 0 ..< npcCount(s.npcHandle):
      if npcName(s.npcHandle, i) != "Marnie":
        continue
      let loc = npcLocationName(s.npcHandle, i)
      if loc == s.world.map.name:
        present = true
        let tx = npcTileX(s.npcHandle, i)
        let ty = npcTileY(s.npcHandle, i)
        # The counter tile is the one in front: Marnie stands one row above,
        # on it or one column left (GameLocation.cs:11047-11050).
        atCounter = (ty == counterY - 1) and
                    (tx == counterX or tx == counterX - 1)
      elif loc.startsWith("Island"):
        islandToday = true
  let catalogue = s.world.state.farmer.playerStats.getOrDefault(
    "Book_AnimalCatalogue") != 0
  counterBehavior(present, atCounter, islandToday, catalogue,
                  s.eventDayOfWeek() == "Tue")

proc openAnimalShopCounter*(s: Session, counterX = -1, counterY = -1) =
  ## The AnimalShop counter's response list (GameLocation.cs:11059-11065).
  case s.marnieCounterBehavior(counterX, counterY)
  of accShopMenu:
    s.animalShopMenu.openAnimalShopMenu(s.canAdoptPetFromMarnie)
    s.playSfx(sfxSelect)
  of accMoneyBox:
    # Marnie is on the island: her money box line, then the shop
    # (GameLocation.cs:11072-11078).
    s.showActionNotice("Marnie's money box. The shop opens.")
    s.openShopMenu("AnimalShop")
  of accAbsent:
    s.showActionNotice("Marnie is away on Tuesdays.")
  of accNothing:
    s.showActionNotice("Nobody is minding the counter.")

proc openAnimalShopMenu*(s: Session) =
  s.loadFarmAnimals()
  var entries: seq[AnimalShopEntry]
  for id, data in s.farmAnimals:
    if data.house.len == 0:
      continue
    let price = data.purchasePrice
    entries.add AnimalShopEntry(animalId: id, label: id,
      house: data.house, price: price,
      available: price >= 0 and s.world.state.farmer.money >= price,
      detail: (if price >= 0: $price & "g" else: "Not for sale"))
  s.animalShop.openAnimalShop(entries, @[], @[])
  s.animalShop.cursor = 0

proc refreshAnimalShopBuildings*(s: Session) =
  let entry = s.animalShop.chosenEntry()
  let house = if entry.isSome: s.farmAnimals.getOrDefault(entry.get.animalId).house
              else: ""
  let targets = s.animalBuildingTargets(house)
  s.animalShop.setAnimalShopBuildings(targets.labels, targets.valid)

proc newAnimalId(s: Session): int =
  var highest = 0
  for building in s.world.state.buildings:
    for animal in building.animals:
      highest = max(highest, animal.id)
  inc s.nextAnimalSerial
  highest + s.nextAnimalSerial

proc applyAnimalPurchase*(s: Session) =
  let shop = s.animalShop
  let kind = animalKindFor(shop.chosen)
  if kind.isNone or shop.buildingIndex < 0 or
     shop.buildingIndex >= s.world.state.buildings.len:
    return
  let data = s.farmAnimals.getOrDefault(shop.chosen)
  let capacity = block:
    let building = s.world.state.buildings[shop.buildingIndex]
    let blueprint = s.buildingDataFor(building)
    if building.maxOccupants > 0: building.maxOccupants
    else: blueprint.maxOccupants
  let animal = AnimalState(kind: kind.get, id: s.newAnimalId(),
    name: shop.name, age: 0, daysOwned: 0, health: 3,
    happiness: 0, fullness: 0, allowReproduction: true,
    ownerId: 0)
  if addAnimal(s.world.state.buildings[shop.buildingIndex].animals,
               animal, capacity):
    if data.purchasePrice > 0:
      s.world.state.farmer.money -= data.purchasePrice
    s.setMessage(shop.name & " joined the " &
                 s.world.state.buildings[shop.buildingIndex].buildingType)
    s.playSfx(sfxSelect)
    s.openAnimalQueryMenu(shop.buildingIndex,
      s.world.state.buildings[shop.buildingIndex].animals.len - 1)
  else:
    s.setMessage("That building is full")
    s.playSfx(sfxCancel)

proc openAnimalQueryMenu*(s: Session, buildingIndex, animalIndex: int) =
  if buildingIndex < 0 or buildingIndex >= s.world.state.buildings.len:
    return
  let animals = s.world.state.buildings[buildingIndex].animals
  if animalIndex < 0 or animalIndex >= animals.len:
    return
  s.animalQuery.openAnimalQuery(buildingIndex, animalIndex,
                                animals[animalIndex].name)
  let animal = animals[animalIndex]
  let data = s.farmAnimals.getOrDefault(animal.kind.typeName)
  let targets = s.animalBuildingTargets(data.house, exclude = buildingIndex)
  s.animalQuery.moveLabels = targets.labels
  s.animalQuery.moveValid = targets.valid

proc applyAnimalQuery*(s: Session, event: AnimalQueryEvent) =
  let q = s.animalQuery
  if q.buildingIndex < 0 or q.buildingIndex >= s.world.state.buildings.len:
    return
  case event
  of aqeRename:
    if renameAnimal(s.world.state.buildings[q.buildingIndex].animals,
                    q.animalIndex, q.name):
      s.setMessage("Renamed to " & q.name)
      s.playSfx(sfxSelect)
  of aqeSell:
    if q.animalIndex >= 0 and
       q.animalIndex < s.world.state.buildings[q.buildingIndex].animals.len:
      let animal = s.world.state.buildings[q.buildingIndex].animals[q.animalIndex]
      let data = s.farmAnimals.getOrDefault(animal.kind.typeName)
      discard sellAnimal(s.world.state.buildings[q.buildingIndex].animals,
                         q.animalIndex, data.sellPrice)
      if data.sellPrice > 0:
        s.world.state.farmer.money += data.sellPrice
      s.setMessage(animal.name & " sold")
      s.playSfx(sfxCoin)
      s.animalQuery.open = false
  of aqeMove:
    if q.moveTarget >= 0 and q.moveTarget < q.moveValid.len and
       q.moveValid[q.moveTarget]:
      # moveLabels skipped this building, so map the row back to a real index.
      var real = -1
      var seen = 0
      for i in 0 ..< s.world.state.buildings.len:
        if i == q.buildingIndex:
          continue
        if seen == q.moveTarget:
          real = i
          break
        inc seen
      if real >= 0:
        let capacity = s.world.state.buildings[real].maxOccupants
        if moveAnimal(s.world.state.buildings[q.buildingIndex].animals,
                      s.world.state.buildings[real].animals,
                      q.animalIndex, capacity):
          s.setMessage("Animal moved")
          s.playSfx(sfxSelect)
          s.animalQuery.open = false
  else:
    discard

proc tickCarpenterMenus*(s: Session, up, down, left, right, use,
                         cancel: bool): bool =
  ## Returns true when one of the overlays owns the pad.
  let input = CarpenterInput(up: up, down: down, left: left, right: right,
                             confirm: use, cancel: cancel)
  if s.carpentry.open:
    s.carpentry.tickCarpenterUi()
    case s.carpentry.handleCarpenterInput(input)
    of cueSelect: s.applyCarpenterSelection()
    of cuePlaceConfirm: s.applyCarpenterPlacement()
    of cuePlaceCancel: s.playSfx(sfxCancel)
    of cueClose: s.playSfx(sfxCancel)
    of cueChanged, cueNone: discard
    return true
  if s.animalShopMenu.open:
    let event = s.animalShopMenu.handleAnimalShopMenuInput(
      up, down, use, cancel)
    case event
    of asmeSupplies: s.openShopMenu("AnimalShop")
    of asmePurchase: s.openAnimalShopMenu()
    of asmeAdopt: s.openShopMenu("PetAdoption")
    of asmeClose: s.playSfx(sfxCancel)
    of asmeChanged, asmeNone: discard
    return true
  if s.animalShop.open:
    let before = s.animalShop.phase
    let event = s.animalShop.handleAnimalShopInput(input)
    if event == aseChanged and s.animalShop.phase == aspPlace and
       before != aspPlace:
      s.refreshAnimalShopBuildings()
    case event
    of aseNameConfirmed: s.applyAnimalPurchase()
    of aseClose: s.playSfx(sfxCancel)
    of aseNoRoom: s.playSfx(sfxCancel)
    of aseChanged, aseNone: discard
    return true
  if s.animalQuery.open:
    let event = s.animalQuery.handleAnimalQueryInput(input)
    s.applyAnimalQuery(event)
    if event == aqeChanged:
      s.playSfx(sfxToolSwap)
    elif event == aqeClose:
      s.playSfx(sfxCancel)
    return true
  false

proc carpenterMenuTiles(): MenuBoxAtlas =
  MenuBoxAtlas(slot: MenuChromeSlot, width: gView.bank[MenuChromeSlot].width,
               height: gView.bank[MenuChromeSlot].height)

proc drawCarpenterOverlay*(s: Session, commands: ptr RhiCmd,
                           count, maxCommands: cint): cint =
  result = count
  if s.carpentry.open:
    var view = CarpenterPanelView(
      screenWidth: s.screenWidth, screenHeight: s.screenHeight,
      title: "Carpenter", moneyText: $s.world.state.farmer.money & "g",
      cursor: s.carpentry.cursor, message: s.carpentry.message,
      menuTiles: carpenterMenuTiles(),
      footer: (if s.carpentry.placing:
                 "D-pad move  X place  O cancel"
               else: "X select  O close"))
    for entry in s.carpentry.entries:
      view.rows.add CarpenterRowView(label: entry.label, detail: entry.detail,
                                     enabled: entry.enabled)
    let selected = s.carpentry.selectedEntry()
    if selected.isSome:
      view.detailLines.add selected.get.label
      if selected.get.detail.len > 0:
        view.detailLines.add selected.get.detail
    if s.carpentry.placing:
      var data = BuildingData(id: "", sizeX: 1, sizeY: 1)
      var ignore = -1
      if s.carpentry.pendingId.len > 0:
        data = s.content.buildings.getOrDefault(s.carpentry.pendingId)
      elif s.carpentry.targetBuilding >= 0 and
           s.carpentry.targetBuilding < s.world.state.buildings.len:
        let building = s.world.state.buildings[s.carpentry.targetBuilding]
        data = BuildingData(id: building.buildingType,
          sizeX: building.tilesWide, sizeY: building.tilesHigh,
          humanDoorX: building.humanDoorX - building.tileX,
          humanDoorY: building.humanDoorY - building.tileY)
        ignore = s.carpentry.targetBuilding
      let placement = canPlace(s.farmMapFor(), s.world.state.buildings,
                               movement.playerBox(s.world), data,
                               s.carpentry.placeX, s.carpentry.placeY, ignore,
                               s.carpenterBlocked())
      view.detailLines.add "Placing at " & $s.carpentry.placeX & "," &
                           $s.carpentry.placeY
      if not placement.ok and placement.reason.len > 0:
        view.detailLines.add placement.reason
      result = drawPlacementGhost(commands, result, maxCommands,
        PlacementGhostView(cameraX: gView.cameraX, cameraY: gView.cameraY,
          tileX: s.carpentry.placeX, tileY: s.carpentry.placeY,
          tilesWide: data.sizeX, tilesHigh: data.sizeY,
          valid: placement.ok, ticks: s.carpentry.placeTicks),
        s.screenWidth, s.screenHeight)
    result = drawCarpenterPanel(commands, result, maxCommands, view)
  elif s.animalShopMenu.open:
    var view = CarpenterPanelView(
      screenWidth: s.screenWidth, screenHeight: s.screenHeight,
      title: "Marnie's Animal Shop",
      moneyText: $s.world.state.farmer.money & "g",
      cursor: s.animalShopMenu.cursor,
      message: s.animalShopMenu.message, menuTiles: carpenterMenuTiles(),
      footer: "X confirm  O leave")
    for choice in s.animalShopMenu.choices:
      view.rows.add CarpenterRowView(label: choice.choiceLabel, enabled: true)
    result = drawCarpenterPanel(commands, result, maxCommands, view)
  elif s.animalShop.open:
    var view = CarpenterPanelView(
      screenWidth: s.screenWidth, screenHeight: s.screenHeight,
      title: (case s.animalShop.phase
              of aspChoose: "Purchase Animals"
              of aspPlace: "Choose a building"
              of aspName: "Name your animal"),
      moneyText: $s.world.state.farmer.money & "g",
      cursor: (if s.animalShop.phase == aspChoose: s.animalShop.cursor
               elif s.animalShop.phase == aspPlace: s.animalShop.buildingIndex
               else: s.animalShop.nameCursor),
      message: s.animalShop.message, menuTiles: carpenterMenuTiles(),
      footer: "X confirm  O back")
    case s.animalShop.phase
    of aspChoose:
      for entry in s.animalShop.entries:
        view.rows.add CarpenterRowView(label: entry.label,
          detail: (if entry.price >= 0: $entry.price & "g" else: "-"),
          enabled: entry.available)
      let chosen = s.animalShop.chosenEntry()
      if chosen.isSome:
        view.detailLines.add chosen.get.label & "  (" & chosen.get.house & ")"
        if chosen.get.detail.len > 0:
          view.detailLines.add chosen.get.detail
    of aspPlace:
      for i, label in s.animalShop.buildingLabels:
        view.rows.add CarpenterRowView(label: label,
          detail: (if s.animalShop.buildingValid[i]: "OK" else: "No room"),
          enabled: s.animalShop.buildingValid[i])
      if s.animalShop.buildingLabels.len == 0:
        view.detailLines.add "You have no Coop or Barn yet."
    of aspName:
      view.rows.add CarpenterRowView(label: s.animalShop.name,
                                     detail: "< >", enabled: true)
      view.detailLines.add "Pick a name with the D-pad."
    result = drawCarpenterPanel(commands, result, maxCommands, view)
  elif s.animalQuery.open:
    let q = s.animalQuery
    var animal = AnimalState()
    if q.buildingIndex >= 0 and q.buildingIndex < s.world.state.buildings.len and
       q.animalIndex >= 0 and
       q.animalIndex < s.world.state.buildings[q.buildingIndex].animals.len:
      animal = s.world.state.buildings[q.buildingIndex].animals[q.animalIndex]
    var view = CarpenterPanelView(
      screenWidth: s.screenWidth, screenHeight: s.screenHeight,
      title: if animal.name.len > 0: animal.name else: animal.kind.typeName,
      cursor: q.cursor, message: q.message, menuTiles: carpenterMenuTiles(),
      footer: "X confirm  O close")
    view.rows.add CarpenterRowView(label: "Rename: " & q.name, enabled: true)
    view.rows.add CarpenterRowView(
      label: "Move -> " & (if q.moveTarget < q.moveLabels.len:
                            q.moveLabels[q.moveTarget] else: "no building"),
      enabled: q.moveTarget < q.moveValid.len and q.moveValid[q.moveTarget])
    view.rows.add CarpenterRowView(label: "Sell", enabled: true)
    view.rows.add CarpenterRowView(label: "Back", enabled: true)
    view.detailLines.add animal.kind.typeName & "  age " & $animal.age &
                       "  friendship " & $animal.friendship & "/1000"
    result = drawCarpenterPanel(commands, result, maxCommands, view)

# --- forge / geode / dye / tailoring station overlays -----------------------
# The pure rules live in sim/forge, sim/geode, sim/tailoring and ui/forge_ui;
# this block is only the host glue between them, the save, the pad and the
# shared parchment renderer.

proc loadForgeData(s: Session) =
  if s.forgeDataLoaded:
    return
  s.forgeDataLoaded = true
  s.forgeData = loadForgeData(s.assetRoot & "/data")

proc forgeStationTitle(kind: ForgeStationKind): string =
  case kind
  of fskForge: "The Forge"
  of fskGeode: "Geode Crusher"
  of fskDye: "Dye Pots"
  of fskTailor: "Sewing Machine"

proc countItemId(inventory: Inventory, itemId: string): int =
  for slot in inventory.slots:
    if slot.isSome and slot.get.itemId == itemId:
      result += slot.get.stack

proc consumeItemId(inventory: var Inventory, itemId: string,
                   count: int): int =
  ## Removes up to `count` from matching stacks; returns how many it removed.
  var left = count
  for slot in inventory.slots.mitems:
    if left <= 0:
      break
    if slot.isSome and slot.get.itemId == itemId:
      let taken = min(left, slot.get.stack)
      var item = slot.get
      item.stack -= taken
      left -= taken
      inc result, taken
      if item.stack <= 0:
        slot = none(ItemStack)
      else:
        slot = some(item)

proc addItemToInventory(s: Session, item: ItemStack): bool =
  ## Adds a produced item; a full bag parks it in forge.result so the next
  ## Cross can retry instead of silently losing it.
  let remainder = s.world.state.farmer.inventory.add(item)
  if remainder > 0:
    var leftover = item
    leftover.stack = remainder
    s.forge.result = some(leftover)
    s.forge.setForgeMessage("Inventory full")
    return false
  true

proc openForgeStation*(s: Session, kind: ForgeStationKind) =
  s.loadForgeData()
  s.forge.openForgeUi(kind)
  s.forgeRng = initCompatRandom(int32(
    (s.world.state.uniqueIdForThisGame and 0x3FFFFFFF) xor
    uint64((ord(kind) + 1) * 7919)))

proc seedForgeDebug(s: Session, kind: ForgeStationKind) =
  ## Debug starts need usable ingredients, exactly like the carpenter debug
  ## start needs a constructed building. Only runs from debug_start.
  template grant(itemType, id: string, stack = 1, extraTags: seq[string] = @[]) =
    var item = initItemStack(itemType, id, stack)
    if s.content.objects.hasKey(id):
      item.applyObjectData(s.content.objects[id])
    item.contextTags.add extraTags
    discard s.world.state.farmer.inventory.add(item)
  case kind
  of fskForge:
    grant("MeleeWeapon", "1")
    grant("Object", "527")
    grant("Object", "530")
    for gem in ["60", "62", "64", "66", "68", "70", "72", "74", "852", "896"]:
      grant("Object", gem)
    grant("Object", "848", 60)
  of fskGeode:
    for geodeId in ["535", "536", "749"]:
      grant("Object", geodeId, 5)
    grant("Object", "275", 2)
    s.world.state.farmer.money += 500
  of fskDye:
    for i, group in DyePotGroups:
      grant("Object", "390", 1, @[group[0]])
    grant("Shirt", "1000")
    grant("Pants", "1001")
    if s.world.state.farmer.equipment.shirt.isNone:
      s.world.state.farmer.equipment.shirt = some(initItemStack("Shirt", "1000", 1))
    if s.world.state.farmer.equipment.pants.isNone:
      s.world.state.farmer.equipment.pants = some(initItemStack("Pants", "1001", 1))
  of fskTailor:
    grant("Object", "338", 5)          # cloth
    grant("Object", "400", 3, @["color_red"])
    grant("Object", "402", 3, @["color_blue"])
    grant("Boots", "504")
    grant("Boots", "505")
    grant("Shirt", "1000")

proc sameWeaponType(s: Session, a, b: ItemStack): bool =
  ## MeleeWeapon.CanForge compares the Data/Weapons type
  ## (MeleeWeapon.cs:1560-1564).
  if not s.content.weapons.hasKey(a.itemId) or
     not s.content.weapons.hasKey(b.itemId):
    return false
  s.content.weapons[a.itemId].kind == s.content.weapons[b.itemId].kind

proc leftWeaponLevel(s: Session, left: ItemStack): int =
  if left.itemType == "MeleeWeapon" and s.content.weapons.hasKey(left.itemId):
    return weaponItemLevel(s.content.weapons[left.itemId])
  -1

proc geodeContext(s: Session): GeodeContext =
  result.season = s.world.state.date.season
  result.deepestMineLevel = s.world.state.deepestMineLevel
  result.geodesCracked = s.geodesCracked
  result.uniqueGameId = int(s.world.state.uniqueIdForThisGame and 0x7FFFFFFF)
  result.multiplayerId = 0
  for _, crop in s.content.crops:
    if result.season in crop.seasons and crop.harvestItemId.len > 0:
      result.lowGradeCrops.add crop.harvestItemId

proc applyForgeAction(s: Session) =
  ## One station action. Each branch cites the vanilla method it mirrors; the
  #  inventory bookkeeping is the host's.
  if s.forge.result.isSome:
    let pending = s.forge.result.get
    if s.addItemToInventory(pending):
      s.forge.result = none(ItemStack)
      s.forge.setForgeMessage("Stored " & pending.name)
      s.playSfx(sfxSelect)
    return
  case s.forge.kind
  of fskForge:
    let left = s.forge.slots[0]
    let right = s.forge.slots[1]
    if left.isNone or right.isNone:
      s.forge.setForgeMessage("Put an item in each slot.")
      return
    let sameType = s.sameWeaponType(left.get, right.get)
    if not canForge(left.get, right.get, sameType,
                    s.leftWeaponLevel(left.get)):
      s.forge.setForgeMessage("That won't work here.")
      s.playSfx(sfxCancel)
      return
    let cost = forgeCost(left.get, right.get)
    if countItemId(s.world.state.farmer.inventory, CinderShardId) < cost:
      s.forge.setForgeMessage("Need " & $cost & " cinder shards.")
      s.playSfx(sfxCancel)
      return
    let outcome = craft(left.get, right.get, s.forgeRng, sameType,
                        s.leftWeaponLevel(left.get))
    if outcome.kind != fokCrafted:
      s.forge.setForgeMessage(outcome.message)
      s.playSfx(sfxCancel)
      return
    discard consumeItemId(s.world.state.farmer.inventory, CinderShardId,
                          outcome.shards)
    var rightLeft = right.get
    dec rightLeft.stack
    s.forge.slots[1] = if rightLeft.stack > 0: some(rightLeft) else: none(ItemStack)
    s.forge.slots[0] = none(ItemStack)
    if outcome.result.isSome:
      discard s.addItemToInventory(outcome.result.get)
    s.forge.setForgeMessage("Forged!")
    s.playSfx(sfxSelect)
  of fskGeode:
    let geodeItem = s.forge.slots[0]
    if geodeItem.isNone:
      s.forge.setForgeMessage("Put a geode on the anvil.")
      return
    if not isGeode(geodeItem.get, s.forgeData.geodes):
      s.forge.setForgeMessage("That is not a geode.")
      s.playSfx(sfxCancel)
      return
    if s.world.state.farmer.money < GeodeCost:
      s.forge.setForgeMessage("Need " & $GeodeCost & "g.")
      s.playSfx(sfxCancel)
      return
    let ctx = s.geodeContext()
    var rng = geodeRandom(geodeItem.get, ctx)
    let info = geodeInfo(s.forgeData.geodes, geodeItem.get.itemId)
    let treasure = crackGeode(geodeItem.get, info, ctx, rng)
    if treasure.isNone:
      s.forge.setForgeMessage("No geode drop table staged.")
      return
    s.world.state.farmer.money -= GeodeCost
    inc s.geodesCracked
    var left = geodeItem.get
    dec left.stack
    s.forge.slots[0] = if left.stack > 0: some(left) else: none(ItemStack)
    discard s.addItemToInventory(treasure.get)
    s.forge.setForgeMessage("Found " & treasure.get.name & "!")
    s.playSfx(sfxSelect)
  of fskDye:
    if not canDyePots(s.forge.slots[0 ..< 6]):
      s.forge.setForgeMessage("Fill all six dye pots.")
      return
    let chosen = DyePotGroups[s.forge.colorIndex]
    let color = colorFromTags([chosen[0]])
    if color.isNone:
      s.forge.setForgeMessage("Unknown dye colour.")
      return
    var dyed: seq[string]
    if s.world.state.farmer.equipment.shirt.isSome and
       s.world.state.farmer.equipment.shirt.get.isClothing:
      var shirt = s.world.state.farmer.equipment.shirt.get
      shirt.setClothesColor(color.get)
      s.world.state.farmer.equipment.shirt = some(shirt)
      dyed.add "shirt"
    if s.world.state.farmer.equipment.pants.isSome and
       s.world.state.farmer.equipment.pants.get.isClothing:
      var pants = s.world.state.farmer.equipment.pants.get
      pants.setClothesColor(color.get)
      s.world.state.farmer.equipment.pants = some(pants)
      dyed.add "pants"
    if dyed.len == 0:
      s.forge.setForgeMessage("No dyeable clothes equipped.")
      return
    for i in 0 ..< 6:
      var pot = s.forge.slots[i].get
      dec pot.stack
      s.forge.slots[i] = if pot.stack > 0: some(pot) else: none(ItemStack)
    s.forge.setForgeMessage("Dyed " & dyed.join(" and ") & ".")
    s.playSfx(sfxSelect)
  of fskTailor:
    let left = s.forge.slots[0]
    let right = s.forge.slots[1]
    if left.isNone or right.isNone:
      s.forge.setForgeMessage("Put cloth and a second item in the slots.")
      return
    if not isValidCraft(left.get, right.get, s.forgeData.tailorRecipes):
      s.forge.setForgeMessage("That doesn't make anything.")
      s.playSfx(sfxCancel)
      return
    let made = craftItem(left.get, right.get, s.forgeData.tailorRecipes,
                         int(s.forgeRng.nextInt(4)))
    if made.kind == trkNone or made.item.isNone:
      s.forge.setForgeMessage(made.message)
      s.playSfx(sfxCancel)
      return
    var rightLeft = right.get
    dec rightLeft.stack
    s.forge.slots[1] = if rightLeft.stack > 0: some(rightLeft) else: none(ItemStack)
    s.forge.slots[0] = none(ItemStack)
    discard s.addItemToInventory(made.item.get)
    s.forge.setForgeMessage("Tailored " & made.item.get.name & ".")
    s.playSfx(sfxSelect)

proc applyUnforge(s: Session) =
  let left = s.forge.slots[0]
  if left.isNone:
    s.forge.setForgeMessage("Put a forged item in the left slot.")
    return
  if not unforgeValid(left.get, s.forge.slots[1].isSome):
    s.forge.setForgeMessage("Nothing to unforge.")
    s.playSfx(sfxCancel)
    return
  let outcome = unforge(left.get)
  if outcome.kind != fokUnforged:
    s.forge.setForgeMessage(outcome.message)
    return
  s.forge.slots[0] = none(ItemStack)
  if outcome.result.isSome:
    discard s.addItemToInventory(outcome.result.get)
  for item in outcome.refunded:
    discard s.addItemToInventory(item)
  var shards = initItemStack("Object", CinderShardId, max(1, outcome.shards))
  if s.content.objects.hasKey(CinderShardId):
    shards.applyObjectData(s.content.objects[CinderShardId])
  discard s.addItemToInventory(shards)
  s.forge.setForgeMessage("Unforged: " & $outcome.shards & " shards back.")
  s.playSfx(sfxSelect)

proc returnForgeSlots(s: Session) =
  for i in 0 ..< s.forge.slotCount:
    if s.forge.slots[i].isNone:
      continue
    let item = s.forge.slots[i].get
    let remainder = s.world.state.farmer.inventory.add(item)
    if remainder <= 0:
      s.forge.slots[i] = none(ItemStack)
    else:
      var left = item
      left.stack = remainder
      s.forge.slots[i] = some(left)
      s.forge.setForgeMessage("Inventory full")
      return

proc tickForgeStation*(s: Session, up, down, left, right, use, cancel,
                       action, prev, next: bool): bool =
  ## Returns true while a station owns the pad.
  if not s.forge.open:
    return false
  s.forge.tickForgeUi()
  let input = ForgeInput(up: up, down: down, left: left, right: right,
                         confirm: use, cancel: cancel, action: action,
                         prev: prev, next: next)
  let event = s.forge.handleForgeInput(input, s.world.state.farmer.inventory)
  case event.kind
  of fekPlace:
    if event.inventoryIndex >= 0 and
       event.inventoryIndex < s.world.state.farmer.inventory.slots.len:
      s.world.state.farmer.inventory.slots[event.inventoryIndex] = none(ItemStack)
    s.playSfx(sfxToolSwap)
  of fekReturnAll:
    s.returnForgeSlots()
    s.playSfx(sfxCancel)
  of fekClose:
    s.playSfx(sfxCancel)
  of fekAction:
    s.applyForgeAction()
  of fekUnforge:
    s.applyUnforge()
  of fekChanged:
    s.playSfx(sfxToolSwap)
  of fekNone:
    discard
  true

proc drawForgeOverlay*(s: Session, commands: ptr RhiCmd,
                       count, maxCommands: cint): cint =
  if not s.forge.open:
    return count
  var view = ForgePanelView(
    screenWidth: s.screenWidth, screenHeight: s.screenHeight,
    title: forgeStationTitle(s.forge.kind),
    moneyText: $s.world.state.farmer.money & "g",
    footer: "D-pad select  X place  Square act  Circle back",
    message: s.forge.message,
    menuTiles: carpenterMenuTiles())
  proc itemLabel(item: ItemStack): string =
    let name = if item.name.len > 0: item.name else: item.itemId
    name & (if item.stack > 1: " x" & $item.stack else: "")
  case s.forge.kind
  of fskDye:
    for i in 0 ..< 6:
      let family = DyePotGroups[i][0].replace("color_", "")
      let filled = s.forge.slots[i]
      view.slotLines.add "Pot " & $(i + 1) & " (" & family & "): " &
        (if filled.isSome: itemLabel(filled.get) else: "empty")
      view.slotSwatches.add dyePotSwatch(i)
    view.actionLabel = "Dye with " & DyePotGroups[s.forge.colorIndex][0].replace(
      "color_", "") & "  (L1/R1 change)"
    view.actionEnabled = canDyePots(s.forge.slots[0 ..< 6])
  of fskForge:
    for i in 0 ..< 2:
      let slot = s.forge.slots[i]
      view.slotLines.add (if i == 0: "Left: " else: "Right: ") &
        (if slot.isSome: itemLabel(slot.get) else: "empty")
    let ready = s.forge.slots[0].isSome and s.forge.slots[1].isSome and
      canForge(s.forge.slots[0].get, s.forge.slots[1].get,
               s.sameWeaponType(s.forge.slots[0].get, s.forge.slots[1].get),
               s.leftWeaponLevel(s.forge.slots[0].get))
    view.actionLabel = "Forge  (L1/R1 unforge)"
    view.actionEnabled = ready
    if s.forge.slots[0].isSome and s.forge.slots[1].isSome:
      view.detailLines.add "Cinder shards: " & $forgeCost(
        s.forge.slots[0].get, s.forge.slots[1].get)
    if s.forge.slots[0].isSome:
      view.detailLines.add "Forge levels: " &
        $s.forge.slots[0].get.totalForgeLevels()
  of fskGeode:
    let slot = s.forge.slots[0]
    view.slotLines.add (if slot.isSome: itemLabel(slot.get) else: "Anvil empty")
    view.actionLabel = "Crack (" & $GeodeCost & "g)"
    view.actionEnabled = slot.isSome and
      isGeode(slot.get, s.forgeData.geodes) and
      s.world.state.farmer.money >= GeodeCost
    view.detailLines.add "Clint charges " & $GeodeCost & "g per geode."
  of fskTailor:
    for i in 0 ..< 2:
      let slot = s.forge.slots[i]
      view.slotLines.add (if i == 0: "Left: " else: "Right: ") &
        (if slot.isSome: itemLabel(slot.get) else: "empty")
    view.actionLabel = "Tailor"
    view.actionEnabled = s.forge.slots[0].isSome and s.forge.slots[1].isSome and
      isValidCraft(s.forge.slots[0].get, s.forge.slots[1].get,
                   s.forgeData.tailorRecipes)
    if not s.forgeData.tailoringLoaded:
      view.detailLines.add "Data/TailoringRecipes not staged: only dye/merge."
  if s.forge.result.isSome:
    view.resultText = "Result: " & itemLabel(s.forge.result.get) &
      "  (X to store)"
  drawForgePanel(commands, count, maxCommands, view)

proc learnUnlockableRecipes*(s: Session) =
  ## Farmer learns every recipe whose Data unlock condition is now met
  ## ("s Fishing 3" for the Crab Pot, "p <id>" for profession recipes). The
  ## LevelUpMenu shows the learned recipes in vanilla; the port just adds
  ## them to the known sets the crafting/cooking pages read.
  for name in s.content.craftingRecipeOrder:
    if s.world.state.farmer.knownRecipes.contains(name):
      continue
    if unlockConditionMet(s.content.craftingRecipes[name].unlockCondition,
                          s.world.state.farmer):
      s.world.state.farmer.knownRecipes.incl name
  for name in s.cooking.order:
    if s.world.state.farmer.knownCookingRecipes.contains(name):
      continue
    if s.cooking.recipes.hasKey(name) and
       unlockConditionMet(s.cooking.recipes[name].unlockCondition,
                          s.world.state.farmer):
      s.world.state.farmer.knownCookingRecipes.incl name

proc startNextLevelUp*(s: Session) =
  ## Opens the next queued Farmer.newLevels entry, if any (Game1.cs:9126-9132).
  if s.levelUp.open:
    return
  if not s.world.state.farmer.hasLevelUp:
    return
  s.learnUnlockableRecipes()
  let entry = s.world.state.farmer.takePendingLevelUp()
  s.levelUp = beginLevelUp(s.world.state.farmer, entry.skill, entry.level)

proc buildLevelUpView(s: Session): LevelUpView =
  result.screenWidth = s.screenWidth
  result.screenHeight = s.screenHeight
  result.title = s.levelUp.skillLabel()
  result.hasChoice = s.levelUp.hasChoice
  result.cursor = s.levelUp.cursor
  let kind = skillFromIndex(s.levelUp.skill)
  result.xpText = $s.world.state.farmer.xpOf(kind) & " XP"
  if s.levelUp.hasChoice:
    let left = s.levelUp.choiceInfo(false)
    let right = s.levelUp.choiceInfo(true)
    if left.isSome:
      result.leftName = left.get.name
      result.leftDesc = left.get.description
    if right.isSome:
      result.rightName = right.get.name
      result.rightDesc = right.get.description

proc tickLevelUp(s: Session, upPressed, downPressed, leftPressed,
                 rightPressed, use, secondary, menu, openCraft: bool): bool =
  ## LevelUpMenu owns the pad while it is open. Returns true when the caller
  ## must stop processing this frame.
  if not s.levelUp.open:
    return false
  let input = GameMenuInput(
    up: upPressed, down: downPressed, left: leftPressed, right: rightPressed,
    confirm: use, secondary: secondary, back: menu or openCraft)
  case s.levelUp.handleLevelUp(input)
  of luaChoose:
    discard chooseProfession(s.world.state.farmer,
                             s.levelUp.selectedProfession())
    s.levelUp.open = false
    s.playSfx(sfxSelect)
    s.startNextLevelUp()
  of luaClose:
    s.levelUp.open = false
    s.playSfx(sfxSelect)
    s.startNextLevelUp()
  of luaNone:
    discard
  true

# --- title submenus: New Game and Load Game ---------------------------------
#
# The pure pages live in ui/new_game_ui and ui/load_game_ui; this is the pad
# routing plus the filesystem hand-off (save_store). CharacterCustomization.cs
# and LoadGameMenu.cs are the vanilla references, TitleMenu.cs:1204-1230 the
# entry points.

proc slotInfo(installRoot: string, slot: int): SaveSlotInfo =
  ## Listing row from info.txt, cross-checked against the save file itself:
  ## a missing/unreadable/binary save is marked invalid, and a save without
  ## info.txt still gets its version from the XML tail so the too-new gate
  ## works (LoadGameMenu.cs:154-171 refuses those rows).
  let meta = readSlotMeta(installRoot, slot)
  let path = slotSavePath(installRoot, slot)
  let probe = probeSaveFile(path)
  let version = if meta.gameVersion.len > 0: meta.gameVersion else: probe.version
  SaveSlotInfo(slot: slot, path: path,
               farmerName: meta.farmerName, farmName: meta.farmName,
               season: meta.season, day: meta.day, year: meta.year,
               money: meta.money, gameVersion: version,
               valid: probe.exists and probe.readable and probe.validHeader,
               tooNew: isNewerVersion(version, PortGameVersion))

proc collectSaveSlots*(s: Session): seq[SaveSlotInfo] =
  ## Every occupied slot, plus the un-migrated legacy save.xml as slot 0.
  for slot in listSaveSlots(s.installRoot):
    result.add slotInfo(s.installRoot, slot)
  let legacyPath = s.installRoot & "/save.xml"
  if pathExists(legacyPath) and legacyPath != s.savePath:
    # Un-migrated pre-multi-save file. Its metadata would need a full parse,
    # so the row is a placeholder; loading it parses it for real.
    let probe = probeSaveFile(legacyPath)
    result.insert(SaveSlotInfo(slot: 0, path: legacyPath,
      valid: probe.exists and probe.readable and probe.validHeader,
      gameVersion: probe.version,
      tooNew: isNewerVersion(probe.version, PortGameVersion),
      farmerName: "Legacy save"), 0)
  elif s.saveSlot == 0 and pathExists(legacyPath) and not s.saveDocument.isNil:
    let summary = s.saveDocument.summary
    result.insert(SaveSlotInfo(slot: 0, path: legacyPath, valid: true,
      farmerName: summary.farmerName,
      farmName: s.saveDocument.state.farmer.farmName, season: summary.season,
      day: summary.dayOfMonth, year: summary.year, money: summary.money,
      gameVersion: summary.gameVersion), 0)

proc currentSaveMeta(s: Session): SaveSlotMeta =
  ## Listing metadata for the live document. Called after setGameState so the
  ## summary already reflects the world's state.
  let summary = s.saveDocument.summary
  SaveSlotMeta(slot: s.saveSlot, farmerName: summary.farmerName,
               farmName: s.world.state.farmer.farmName,
               season: summary.season, day: summary.dayOfMonth,
               year: summary.year, money: summary.money,
               gameVersion: PortGameVersion,
               uniqueId: summary.uniqueIDForThisGame)

proc deleteSelectedSave*(s: Session) =
  ## Square + Yes on the Load page. Slot folders go through save_store, the
  ## legacy single file through fileio; the in-memory world is untouched.
  let info = s.loadMenu.selected()
  if info.slot >= 1:
    if deleteSaveSlot(s.installRoot, info.slot):
      s.loadMenu.removeSelected()
      if s.saveSlot == info.slot:
        s.saveSlot = 0
      s.setStatus("Save deleted")
    else:
      s.loadMenu.notice = "Could not delete save"
  else:
    if removeFilePath(info.path):
      s.loadMenu.removeSelected()
      s.setStatus("Save deleted")
    else:
      s.loadMenu.notice = "Could not delete save"

# Implemented after initSession (they need it); declared here because tick
# drives them.
proc loadSaveFromPath*(s: Session, path: string): bool
proc startNewGame*(s: Session): bool

proc releaseTitleAtlases*(s: Session) =
  ## CPU-side title sheets; the RSX slots are reused by the world upload.
  gView.bank[TitleSlot] = default(Texture)
  gView.bank[CloudsSlot] = default(Texture)
  s.titleBound = false

proc tickTitleSubmenu(s: Session, up, down, left, right, use, menu,
                      secondary: bool): bool =
  ## One input sample while a title submenu is open. Returns true when the
  ## submenu consumed the pad (the caller returns either way).
  if s.title.mode == tmCustomize:
    if s.customize.mode == ngmForm:
      if up: s.customize.moveRow(-1)
      elif down: s.customize.moveRow(1)
      elif left: s.customize.adjustValue(-1)
      elif right: s.customize.adjustValue(1)
    else:
      if up: s.customize.moveKey(-1, 0)
      elif down: s.customize.moveKey(1, 0)
      elif left: s.customize.moveKey(0, -1)
      elif right: s.customize.moveKey(0, 1)
    if use:
      if s.customize.mode == ngmKeyboard:
        s.customize.pressKey()
        s.playSfx(sfxSelect)
      else:
        case s.customize.confirm()
        of ngActStart:
          if not s.startNewGame():
            s.customize.notice = "Could not create the save"
          else:
            s.playSfx(sfxBigSelect)
        of ngActNone:
          if s.customize.mode == ngmKeyboard:
            s.playSfx(sfxSelect)
          else:
            s.playSfx(sfxSelect)
        of ngActBack:
          discard
    elif menu:
      if s.customize.cancel() == ngActBack:
        s.title.titleBackToMain()
        s.playSfx(sfxCancel)
    return true
  if s.title.mode == tmLoad:
    if s.loadMenu.confirmDelete:
      if left or right or up or down:
        s.loadMenu.toggleConfirm()
    else:
      if up: s.loadMenu.moveCursor(-1)
      elif down: s.loadMenu.moveCursor(1)
    if use:
      case s.loadMenu.activate()
      of laPlay:
        let info = s.loadMenu.selected()
        s.saveSlot = info.slot
        if s.loadSaveFromPath(info.path):
          s.loadMenu.closeLoadMenu()
          s.title.closeTitle()
          s.titleActive = false
          s.titlePending = tpendNone
          s.titleFade = 0
          s.refreshMusic()
          gFade = 255
          gFadeDirection = -1
          s.setStatus("Loaded " & info.farmerName)
          s.playSfx(sfxBigSelect)
        else:
          s.loadMenu.notice = "Could not load save"
          s.playSfx(sfxCancel)
      of laDelete:
        s.deleteSelectedSave()
        s.playSfx(sfxBigSelect)
      of laBack:
        s.title.titleBackToMain()
      of laNone:
        if s.loadMenu.notice.len > 0:
          s.playSfx(sfxCancel)
      return true
    elif secondary:
      s.loadMenu.requestDelete()
      s.playSfx(sfxSelect)
    elif menu:
      if s.loadMenu.cancel() == laBack:
        s.title.titleBackToMain()
      s.playSfx(sfxCancel)
    return true
  false


proc stepNightMarket(s: Session, dtMs: int) =
  ## Per-visit timers for the Night Market attractions. Vanilla resets them in
  ## resetLocalState when the location changes, so the location name is the
  ## reset key (Submarine.cs:172-184, MermaidHouse.cs:59-93).
  let key = locationName(gLocation)
  if s.nightMarket.locationKey != key:
    s.nightMarket = initNightMarketState()
    s.nightMarket.locationKey = key
  case gLocation
  of locationSubmarine:
    stepSubmarine(s.nightMarket.submarine, dtMs)
  of locationMermaidHouse:
    stepMermaid(s.nightMarket.mermaid, dtMs)
  else:
    discard

proc seatMapFingerprint(s: Session): uint32 =
  ## Everything UpdateMapSeats reads: the Buildings layer tiles and the
  ## tilesheet image/sheet width used to form the ChairTiles key.
  var h = 2166136261'u32
  template mix(value: uint32) =
    h = (h xor value) * 16777619'u32
  for c in s.world.map.name:
    mix(uint32(ord(c)))
  for sheet in s.world.map.tileSheets:
    for c in sheet.image:
      mix(uint32(ord(c)))
    mix(uint32(sheet.sheetWidth))
  let layerIndex = s.world.map.findLayer("Buildings")
  if layerIndex >= 0:
    let layer = s.world.map.layers[layerIndex]
    mix(uint32(layer.width))
    mix(uint32(layer.height))
    for code in layer.tiles:
      mix(cast[uint32](code))
  h

proc ensureMapSeats*(s: Session) =
  ## Lazy GameLocation.UpdateMapSeats: Data/ChairTiles is read once, seats are
  ## rebuilt only when the Buildings layer or tilesheet metadata changes.
  if not s.chairTilesLoaded:
    s.chairTilesLoaded = true
    let path = s.assetRoot & "/data/chair_tiles.json"
    if fileExists(path):
      try:
        s.chairTiles = parseChairTiles(readFile(path))
      except CatchableError:
        discard
  let fingerprint = s.seatMapFingerprint
  if s.seatHashValid and s.seatMapHash == fingerprint:
    return
  s.seatMapHash = fingerprint
  s.seatHashValid = true
  s.mapSeats = buildMapSeats(s.world.map, s.chairTiles)
  s.sittingSeat = -1

const LocalFarmerId* = 1'i64

proc facingDirection(value: int): Direction =
  case value
  of 0: Up
  of 1: Right
  of 2: Down
  else: Left

proc trySitDown*(s: Session, tileX, tileY: int): bool =
  ## GameLocation.checkAction's map-seat loop (GameLocation.cs:7917-7924):
  ## a seat occupying the front tile and not blocked starts sitting.
  s.ensureMapSeats()
  let index = s.mapSeats.seatAtIndex(tileX, tileY)
  if index < 0:
    return false
  # IsBlocked's NPC bounding-box test approximated by the seat box tiles: an
  # NPC standing on a seat tile blocks it.
  let bounds = s.mapSeats[index].getSeatBounds
  for y in bounds.y ..< bounds.bottom:
    for x in bounds.x ..< bounds.right:
      if npcAtTile(s.npcHandle, s.world.map.name, x, y) >= 0:
        return false
  let standingX = float64(s.world.state.farmer.positionX) + 32.0
  let standingY = float64(s.world.state.farmer.positionY) + 16.0
  let position = s.mapSeats[index].addSittingFarmer(
    LocalFarmerId, int(s.world.state.farmer.facing), standingX, standingY)
  if position.isNone:
    return false
  s.sittingSeat = index
  s.world.state.farmer.positionX = position.get.x * 64
  s.world.state.farmer.positionY = position.get.y * 64
  movement.setFacing(s.world,
    facingDirection(s.mapSeats[index].getSittingDirection))
  true

proc standUp*(s: Session) =
  ## Farmer.StopSitting (Farmer.cs:4565-4660): release the seat, then take the
  ## first passable exit tile (front first, then the sorted neighbours).
  if s.sittingSeat < 0 or s.sittingSeat >= s.mapSeats.len:
    s.sittingSeat = -1
    return
  let index = s.sittingSeat
  let direction = s.mapSeats[index].getSittingDirection
  let targetX = float32(s.world.state.farmer.positionX) / 64.0
  let targetY = float32(s.world.state.farmer.positionY) / 64.0
  let candidates = s.mapSeats[index].exitCandidates(direction, targetX, targetY)
  s.mapSeats[index].removeSittingFarmer(LocalFarmerId)
  s.sittingSeat = -1
  for candidate in candidates:
    if movement.isTilePassable(s.world, candidate.x, candidate.y):
      s.world.state.farmer.positionX = float32(candidate.x * 64)
      s.world.state.farmer.positionY = float32(candidate.y * 64)
      break

proc tick*(s: Session, up, down, left, right, use, useHeld, prevSlot, nextSlot, saveIt,
          advanceDay, openCraft, menu, craftTab, secondary: bool) =
  # Menus navigate on press edges; the world keeps using the held state. The
  # previous state is updated before any early return so an open modal and the
  # world below it always see the same edge.
  let upPressed = up and not s.prevHeldUp
  let downPressed = down and not s.prevHeldDown
  let leftPressed = left and not s.prevHeldLeft
  let rightPressed = right and not s.prevHeldRight
  s.prevHeldUp = up
  s.prevHeldDown = down
  s.prevHeldLeft = left
  s.prevHeldRight = right

  # Game1.OnLocationChanged clears the per-visit event set on every warp
  # (Game1.cs:6401). Comparing against the location seen last tick catches
  # leaving and returning to the same place, which a name change alone would
  # miss.
  if s.eventSinceLocation != gLocation:
    s.eventsSeenSinceLastLocationChange.clear()
    s.eventSinceLocation = gLocation

  if s.statusTicks > 0:
    dec s.statusTicks
    if s.statusTicks == 0:
      s.status = ""
  if s.noticeTicks > 0:
    dec s.noticeTicks
    if s.noticeTicks == 0:
      s.world.notice = ""
  if s.volumeHudTicks > 0:
    dec s.volumeHudTicks

  # Simple family movement: once every 120 fixed steps a crawler/toddler child
  # or the pet takes one bounded wander step. Child.cs:348-356 walks to a
  # random open house tile; the full Pet AI is deliberately not reproduced
  # (sim/pets.nim). The RNG is local so gameplay draws are untouched.
  if not s.titleActive and gLocation == locationFarmHouse and
     not s.eventActive and not s.question.open and not gSleepConfirmOpen and
     s.world.festival.phase == fpInactive:
    inc s.familyWanderTicks
    if s.familyWanderTicks mod 120 == 0:
      let maxX = max(0, s.world.map.width - 1)
      let maxY = max(0, s.world.map.height - 1)
      let passable = proc(tx, ty: int): bool =
        movement.isTilePassable(s.world, tx, ty)
      for i in 0 ..< s.world.state.farmer.children.len:
        var rng = initCompatRandom(int32(
          (s.world.state.daysPlayed * 131 + s.familyWanderTicks + i) and 0x7fffffff))
        discard wanderChild(s.world.state.farmer.children[i], rng, passable,
                            1, maxX, 1, maxY)
      if s.world.state.farmer.pet.isSome:
        var pet = s.world.state.farmer.pet.get
        var rng = initCompatRandom(int32(
          (s.world.state.daysPlayed * 137 + s.familyWanderTicks) and 0x7fffffff))
        discard pets.wander(pet, rng, passable, 1, maxX, 1, maxY)
        s.world.state.farmer.pet = some(pet)

  # Night Market attraction timers run on the fixed step while the world is
  # live (UpdateWhenCurrentLocation only advances when time passes).
  if not s.titleActive and not s.eventActive and not s.question.open:
    s.stepNightMarket(int(FixedStepSeconds * 1000.0))

  if s.titleActive:
    # Title screen owns the pad. The entrance runs on the fixed step (16 ms,
    # same truncation as the splash); Cross/Start during it skips to the
    # finished menu, exactly the vanilla click. Once ready, New/Co-op explain
    # that they are out of scope without closing; Load closes and hands the
    # frame to the world; Exit asks the C shim to quit through
    # sdv_exit_requested. Circle only skips the entrance; after that it is
    # consumed with no action (there is no previous screen). Time stays frozen
    # because shouldTimePass treats the title as an open modal.
    s.title.stepTitleEntrance(int(FixedStepSeconds * 1000.0))
    # P1.4: the ambient loop hands over to the MainTheme when the sign has
    # finished its swipe; the buttons are still popping at this point.
    if not s.titleMusicSwapped and s.title.entranceLogoSwipe() >= 1.0:
      s.titleMusicSwapped = true
      s.titleTheme()
    # Buttons pop one at a time; each new cell gets the vanilla gunshot.
    let shownButtons = int(s.title.entranceButtonsDX() * 4.0)
    if shownButtons > s.titleShownButtons:
      s.titleShownButtons = shownButtons
      s.playSfx(sfxGunshot)
    if not s.title.titleReady():
      # P1.1: Circle (craft/back) skips the entrance too; the press is eaten.
      if use or menu or openCraft:
        s.title.skipTitleEntrance()
      return
    if s.title.mode != tmMain:
      # CharacterCustomization / LoadGameMenu own the pad until they close.
      discard s.tickTitleSubmenu(upPressed, downPressed, leftPressed,
                                 rightPressed, use, menu, secondary)
      return
    if s.titlePending != tpendNone:
      # P0.2/P1.3: hold the pad while the screen darkens; act at full black.
      s.titleFade = min(255, s.titleFade +
        (if s.titlePending == tpendLoad: 17 else: 9))
      if s.titleFade >= 255:
        if s.titlePending == tpendLoad:
          s.closeTitleToWorld()
        else:
          s.exitRequested = true
      return
    let cursorBefore = s.title.cursor
    if upPressed or leftPressed:      # P1.2: L/R work like up/down.
      s.title.moveTitleCursor(-1)
    elif downPressed or rightPressed:
      s.title.moveTitleCursor(1)
    if s.title.cursor != cursorBefore:
      s.playSfx(sfxFootstep)
    if use or menu:
      case s.title.activate()
      of taNew:
        # CharacterCustomization first (TitleMenu.cs:1204-1230); it builds the
        # save and then chains GrandpaStory into the bus Intro
        # (TitleMenu.cs:1334, GrandpaStory.cs:110).
        s.customize.openNewGame()
        s.title.openTitleMode(tmCustomize)
        s.playSfx(sfxSelect)
      of taCoop:
        s.world.notice = "Not available in this build"
        s.noticeTicks = 150
        s.playSfx(sfxCancel)
      of taLoad:
        s.loadMenu.openLoadMenu(s.collectSaveSlots())
        s.title.openTitleMode(tmLoad)
        s.playSfx(sfxSelect)
      of taExit:
        s.playSfx(sfxBigSelect)
        s.titlePending = tpendExit
      of taNone:
        discard
    return

  if s.cutscene.open:
    # A cutscene owns the pad and freezes the world, exactly like a minigame.
    let input = CutsceneInput(confirm: use,
                              cancel: menu or openCraft,
                              confirmHeld: useHeld)
    let events = tickCutscene(s.cutscene, input,
                              int(FixedStepSeconds * 1000.0))
    for sound in events.sounds:
      s.playSfx(minigameSfx(sound.name))
    if events.music.len > 0:
      audioMusic(events.music)
    if cutsceneFinished(s.cutscene):
      let kind = s.cutscene.kind
      s.releaseCutsceneArt()
      closeCutscene(s.cutscene)
      if kind == ckGrandpaStory and s.cutsceneChainIntro:
        s.cutsceneChainIntro = false
        discard s.openCutscene(ckIntro)
      elif s.cutsceneWarpIsland:
        s.cutsceneWarpIsland = false
        beginWarp(locationIslandS, 20, 42, sfxDoorClose)
      else:
        s.cutsceneChainIntro = false
    return

  if s.minigame.open:
    # IMinigame owns the pad and freezes the world while it runs (vanilla
    # currentMinigame is a full-screen modal). The pure layer returns the
    # cues; the host only plays them.
    let input = MinigameInput(
      up: upPressed, down: downPressed, left: leftPressed, right: rightPressed,
      confirm: use, cancel: menu or openCraft, secondary: secondary,
      confirmHeld: useHeld,
      heldUp: up, heldDown: down, heldLeft: left, heldRight: right)
    let events = tickMinigame(s.minigame, input,
                              int(FixedStepSeconds * 1000.0))
    for sound in events.sounds:
      s.playSfx(minigameSfx(sound.name))
    if s.minigame.kind in {mgkWheelSpin, mgkStrength, mgkFairFishing} and
       events.tokensDelta != 0:
      # The fair games pay in festival star tokens (Game1.player.festivalScore).
      s.eventVm.addFestivalScore(events.tokensDelta)
    if not s.minigame.open:
      # Returning to the world: write the casino wallet and Prairie King
      # progress back into the typed farmer state (vanilla keeps clubCoins on
      # the Farmer and jotpkProgress in the player's NetFields).
      s.world.state.farmer.clubCoins = s.minigame.captureClubCoins()
      if s.minigame.kind == mgkPrairieKing:
        s.world.state.farmer.jotpkProgress = s.minigame.captureJotpk()
    return

  if gDialogueNpcIndex >= 0:
    # The dialogue modal owns the pad. Only Cross advances or dismisses it;
    # movement, tool-use and slot switching never leak through underneath.
    # Start still quits at the C shim, so Triangle (advanceDay) doubles as a
    # hard close for debugging without waiting for the typewriter to finish.
    if advanceDay:
      closeDialogue()
      s.releaseDialoguePortrait()
      return
    tickDialogueInput(use, upPressed, downPressed)
    # The typewriter path closes the box internally on the last page.
    if gDialogueNpcIndex < 0:
      s.releaseDialoguePortrait()
    advanceClockAndTickNpcs()
    return

  # Festival day: entering Town inside the window starts the event; while it
  # runs the restricted tick above owns the pad (walk, talk, exit).
  if s.world.festival.phase == fpInactive:
    discard s.startFestival()
  if s.world.festival.phase != fpInactive and not s.shop.open:
    discard s.tickFestival(up, down, left, right, use, useHeld, openCraft, menu)
    return

  # Heart/local events from Data/Events. They run on the normal map and yield
  # to every menu, so the check sits before the menu branches only when idle.
  if not s.eventActive:
    discard s.startLocalEvent()
  if s.eventActive and not s.eventIsFestival:
    discard s.tickLocalEvent(up, down, left, right, use, useHeld)
    return

  if s.tickLevelUp(upPressed, downPressed, leftPressed, rightPressed, use,
                   secondary, menu, openCraft):
    advanceClockAndTickNpcs()
    return

  if s.forge.open:
    # The Forge/Geode/Dye/Tailoring overlay owns the pad while it is open.
    discard s.tickForgeStation(upPressed, downPressed, leftPressed,
                               rightPressed, use, openCraft or menu,
                               secondary, prevSlot, nextSlot)
    advanceClockAndTickNpcs()
    return

  if s.carpentry.open or s.animalShopMenu.open or s.animalShop.open or
     s.animalQuery.open:
    # The carpenter/animal overlay owns the pad while it is open.
    discard s.tickCarpenterMenus(upPressed, downPressed, leftPressed,
                                 rightPressed, use, openCraft or menu)
    advanceClockAndTickNpcs()
    return

  if s.gameMenu.open:
    # The GameMenu owns the pad. Start (menu) and Circle both close it like
    # vanilla's B; Cross/face buttons stay inside the page.
    let menuInput = GameMenuInput(
      up: upPressed, down: downPressed, left: leftPressed, right: rightPressed,
      confirm: use, secondary: secondary,
      back: menu or openCraft,
      prevTab: prevSlot, nextTab: nextSlot)
    case s.gameMenu.handle(s.world.state.farmer, menuInput, s.menuData)
    of gmaClose:
      s.playSfx(sfxCancel)
    of gmaCloseBlocked:
      # The bag cannot take the held stack: say so inside the menu instead of
      # swallowing the press (vanilla keeps the page open with the item in
      # hand). The line lives in the menu state so drawGameMenu can show it.
      s.gameMenu.notice = MachineInventoryFullMessage
      s.gameMenu.noticeTicks = MachineNoticeTicks
      s.playSfx(sfxCancel)
    of gmaOptionChanged:
      s.applyMenuOptions()
      # Persist immediately: the page is the only writer and a user who
      # changes a slider then powers off must keep it next boot. The file is
      # a few dozen bytes, written atomically by fileio.
      discard s.saveMenuOptions()
      s.playSfx(sfxToolSwap)
    of gmaRequestExit:
      s.exitRequested = true
    of gmaRequestTitle:
      if not s.returnToTitle():
        s.playSfx(sfxCancel)
    of gmaChanged:
      s.playSfx(sfxToolSwap)
    of gmaNone:
      discard
    return

  if s.grab.open:
    # The ItemGrabMenu owns the pad. Cross moves a stack, the secondary button
    # one item, Square takes everything, Triangle sorts, L1/R1 switch grids
    # and Circle/Start closes after returning the held stack.
    var isBin = false
    var chestItems: Inventory
    case s.grabCrabPot
    of -3:
      chestItems = fridgeToInventory(s.world.state.fridge)
    of -2:
      chestItems = s.grabLoose
    of -1:
      if s.grab.chestIndex < 0:
        isBin = true
        chestItems = binToInventory(s.world.state.shippingBin)
      else:
        if s.grab.chestIndex >= s.world.state.chests.len:
          s.grab.closeGrab()
          return
        chestItems = s.world.state.chests[s.grab.chestIndex].items
    else:
      if s.grabCrabPot >= s.world.state.crabPots.len:
        s.grab.closeGrab()
        return
      chestItems = s.world.state.crabPots[s.grabCrabPot].items
    var playerItems = s.world.state.farmer.inventory
    let action = handleGrab(s.grab, chestItems, playerItems, ItemGrabInput(
      up: upPressed, down: downPressed, left: leftPressed, right: rightPressed,
      confirm: use, secondary: secondary, organize: advanceDay,
      takeAll: saveIt, fillStacks: saveIt and prevSlot,
      trash: advanceDay and secondary,
      back: menu or openCraft,
      prevPage: prevSlot, nextPage: nextSlot))
    case s.grabCrabPot
    of -3:
      s.world.state.fridge = inventoryToFridge(chestItems)
    of -2:
      s.grabLoose = chestItems
      if action == gaClose and not s.grabLoose.isEmpty:
        # Loose rewards must not vanish: sweep what is left into the bag and
        # keep the menu open with a notice when it does not fit.
        discard transferAll(s.grabLoose, playerItems)
        if not s.grabLoose.isEmpty:
          s.grab.open = true
          s.grab.notice = "No room for the reward"
    of -1:
      if isBin:
        s.world.state.shippingBin = inventoryToBin(chestItems)
      else:
        s.world.state.chests[s.grab.chestIndex].items = chestItems
    else:
      s.world.state.crabPots[s.grabCrabPot].items = chestItems
      if s.world.state.crabPots[s.grabCrabPot].items.isEmpty:
        s.world.state.crabPots[s.grabCrabPot].readyForHarvest = false
    s.world.state.farmer.inventory = playerItems
    case action
    of gaChanged: s.playSfx(sfxSelect)
    of gaOrganized, gaTookAll, gaFilled: s.playSfx(sfxShip)
    of gaTrashed: s.playSfx(sfxCancel)
    of gaClose:
      s.playSfx(sfxCancel)
      if not s.grab.open:
        s.grabCrabPot = -1
        s.grabTitle = ""
    of gaNone: discard
    advanceClockAndTickNpcs()
    return

  if s.shop.open:
    # An open shop owns the pad. Triangle stays the debug hard-close; Circle is
    # the page's own back (drop the held stack, then close), so it goes through
    # the shared rules instead of closing blindly.
    if advanceDay:
      closeShopSession(s.shop)
      gView.bank[ShopPortraitSlot] = default(Texture)
      return
    s.handleShopInput(upPressed, downPressed, leftPressed, rightPressed, use,
                    prevSlot, nextSlot, saveIt, openCraft)
    advanceClockAndTickNpcs()
    return

  if s.craftOpen:
    # An open crafting page owns the pad. Circle or the debug Triangle close
    # it; the rest navigates or crafts.
    if advanceDay or openCraft:
      s.closeCraftMenu()
      return
    s.tickCraftInput(upPressed, downPressed, use, prevSlot, nextSlot,
                     leftPressed, rightPressed)
    advanceClockAndTickNpcs()
    return

  if s.cookPage.open:
    # Cooking/fridge page owns the pad. Circle or the debug Triangle closes;
    # L1/R1 switch sides, Cross cooks/takes and Square puts the held dish away.
    s.tickCookingInput(upPressed, downPressed, use, secondary, prevSlot,
                       nextSlot, advanceDay or openCraft)
    advanceClockAndTickNpcs()
    return

  if gMineState.elevatorOpen:
    # MineElevatorMenu owns the pad: D-pad moves the floor cursor, Cross
    # rides, Circle/Start closes (MineElevatorMenu.cs:80-96).
    discard tickMineElevator(s.world, upPressed, downPressed, use,
                             menu or openCraft)
    advanceClockAndTickNpcs()
    return

  if s.minecart.open:
    # Minecart destination picker owns the pad. Up/Down moves, Cross rides,
    # Circle/Start backs out (vanilla uses a PagedResponses dialogue).
    if upPressed:
      s.minecart.moveMinecartCursor(-1)
      s.refreshMinecartNotice()
      s.playSfx(sfxSelect)
    elif downPressed:
      s.minecart.moveMinecartCursor(1)
      s.refreshMinecartNotice()
      s.playSfx(sfxSelect)
    if use:
      let index = s.minecart.selectedDestination()
      if index >= 0:
        let destination = s.minecart.options[index]
        s.minecart.closeMinecartMenu()
        s.world.notice = ""
        let target = locationFromName(destination.targetLocation)
        if target.isSome:
          beginWarp(target.get, destination.targetX, destination.targetY,
                    sfxDoorClose)
        else:
          s.showActionNotice("Unsupported minecart destination: " &
                             destination.targetLocation)
    elif advanceDay or openCraft or menu:
      s.minecart.closeMinecartMenu()
      s.world.notice = ""
      s.playSfx(sfxCancel)
    if s.minecart.open:
      s.refreshMinecartNotice()
    advanceClockAndTickNpcs()
    return

  # Farm-event question (QuestionEvent.cs:31-49): once per in-game day at
  # home, when the spouse can have a child, the 5% roll opens the Yes/No
  # prompt. The roll uses its own day-seeded stream so the world RNG sequence
  # is untouched.
  if not s.question.open and not gSleepConfirmOpen and
     gLocation == locationFarmHouse and
     s.questionAskedDay != s.world.state.daysPlayed and
     s.world.state.farmer.spouse.len > 0 and
     not s.eventActive and s.world.festival.phase == fpInactive:
    s.questionAskedDay = s.world.state.daysPlayed
    let spouse = s.world.state.farmer.spouse
    let friendship = s.world.state.friendships.getOrDefault(spouse)
    let hearts = min(10, friendship.points div marriage.PointsPerHeart)
    var questionRng = createDailyRandom(
      s.world.state.uniqueIdForThisGame, uint32(s.world.state.daysPlayed),
      s.world.state.farmer.stepsTaken, s.world.state.date.day)
    if children.questionRoll(s.world.state, questionRng, inHome = true,
                             spouseHearts = hearts):
      # SpouseAdopts / same-gender adoption needs NPC gender data the port
      # does not dump yet (NPC.isAdoptionSpouse, NPC.cs:6306-6320), so the
      # pregnancy branch is the default. The adoption kind and text already
      # exist for when that data lands.
      let adoption = children.isAdoptionSpouse(false, false)
      s.question = openQuestion(
        if adoption: qkChildAdoption else: qkChildBirth,
        children.childQuestionText(spouse, adoption))
      s.questionNavUpPrev = up or left
      s.questionNavDownPrev = down or right
      s.playSfx(sfxSelect)

  if s.pondQuery.open:
    # PondQueryMenu owns the pad: D-pad moves between its buttons, Cross
    # activates and Circle backs out (PondQueryMenu.cs receiveKeyPress).
    let navUp = up or left
    let navDown = down or right
    let delta = questionNavDelta(navUp, navDown,
                                 s.pondNavUpPrev, s.pondNavDownPrev)
    s.pondNavUpPrev = navUp
    s.pondNavDownPrev = navDown
    if delta != 0:
      s.pondQuery.pondQueryMove(delta)
      s.playSfx(sfxSelect)
    let action = s.pondQuery.pondQueryActivate(
      confirm = use, cancel = advanceDay or openCraft)
    case action
    of pqaEmpty:
      let index = s.pondQuery.pondIndex
      if index >= 0 and index < s.world.state.buildings.len:
        var building = s.world.state.buildings[index]
        var pond = building.toPondState()
        pond.clearPond(s.tickCount)
        building.applyPondState(pond)
        s.world.state.buildings[index] = building
      s.playSfx(sfxCancel)
    of pqaCycleNetting:
      let index = s.pondQuery.pondIndex
      if index >= 0 and index < s.world.state.buildings.len:
        s.world.state.buildings[index].pondNettingStyle =
          s.pondQuery.nettingStyle
      s.playSfx(sfxSelect)
    of pqaClose, pqaCancelEmpty:
      s.playSfx(sfxCancel)
    of pqaNone:
      discard
    advanceClockAndTickNpcs()
    return

  if s.question.open:
    # The Yes/No prompt owns the pad. D-pad toggles, Cross confirms, Circle
    # cancels; the clock keeps running underneath like any open dialogue.
    let navUp = up or left
    let navDown = down or right
    let delta = questionNavDelta(navUp, navDown,
                                 s.questionNavUpPrev, s.questionNavDownPrev)
    s.questionNavUpPrev = navUp
    s.questionNavDownPrev = navDown
    if delta != 0:
      s.question.choice = toggleQuestionChoice(s.question.choice)
      s.playSfx(sfxSelect)
    case questionAction(s.question, confirm = use,
                        cancel = advanceDay or openCraft)
    of qaAccept:
      if s.shopConfirm != sckNone:
        s.answerShopConfirm()
      elif s.question.kind in {qkChildBirth, qkChildAdoption}:
        discard children.answerChildQuestion(s.world.state, true,
                                             s.world.state.date)
        s.setStatus("A child is on the way")
      s.question.open = false
    of qaDecline:
      # Cancelling a shop prompt charges nothing.
      s.shopConfirm = sckNone
      s.question.open = false
      s.playSfx(sfxCancel)
    of qaNone:
      discard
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
      let spouseBefore = s.world.state.farmer.spouse
      let kidsBefore = s.world.state.farmer.children.len
      performSleep()
      # Vanilla pushes LevelUpMenu entries during the end-of-night pass
      # (Game1.cs:9126-9132); show them now that the day rolled over.
      s.startNextLevelUp()
      # Family milestones happen inside the day pass (interaction.
      # advanceToNextDay). Surface them after the generic "Slept" status so the
      # player sees the wedding/birth instead of silently waking up different.
      if s.world.state.farmer.spouse.len > 0 and
         s.world.state.farmer.spouse != spouseBefore:
        s.setStatus("Married " & s.world.state.farmer.spouse)
      elif s.world.state.farmer.children.len > kidsBefore:
        s.setStatus("A child was born")
      return
    of sleepConfirmCancel:
      gSleepConfirmOpen = false
      s.playSfx(sfxCancel)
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
        s.playSfx(sfxSelect)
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
      s.world.state.clearShippingSummary()
      s.playSfx(sfxCancel)
      return
    if prevSlot or nextSlot:
      let delta = if nextSlot: 1 else: -1
      advanceShippingPage(gShippingOpen, gShippingPages.len, delta)
      s.playSfx(sfxSelect)
    advanceClockAndTickNpcs()
    return

  # Buff timers run on the fixed step while the world is live; the menus
  # above freeze time exactly like Game1.shouldTimePass (Buff.cs:224-226).
  discard s.world.state.farmer.buffs.updateBuffs(int(FixedStepSeconds * 1000.0))
  if s.tickMachineInteraction(use, openCraft):
    # A machine action, refusal, notice or open confirmation owns the press;
    # processing/empty/no-held returns false and lets the tool path run.
    return

  # Mailbox letter viewer: opened from the mailbox action, owns the pad while
  # open. The clock keeps running underneath like every other menu.
  if s.letterView.open:
    let action = letter_ui.handleLetter(s.letterView, letter_ui.LetterViewInput(
      up: upPressed, down: downPressed, left: leftPressed, right: rightPressed,
      confirm: use, back: menu or openCraft))
    case action
    of lvaClose: s.playSfx(sfxCancel)
    of lvaChanged: s.playSfx(sfxSelect)
    of lvaNone: discard
    advanceClockAndTickNpcs()
    return

  # Town bulletin board (Billboard.cs): the calendar page or the daily
  # "Help Wanted" page. Owns the pad while open like the letter viewer.
  if s.billboard.open:
    let action = billboard_ui.handle(s.billboard, BillboardInput(
      up: upPressed, down: downPressed, left: leftPressed, right: rightPressed,
      confirm: use, back: menu or openCraft))
    case action
    of bbaClose: s.playSfx(sfxBigSelect)
    of bbaChanged: s.playSfx(sfxSelect)
    of bbaAccept: s.acceptDailyQuest()
    of bbaNone: discard
    advanceClockAndTickNpcs()
    return

  # Community Center area restore (CommunityCenter.cs:889-1032). It freezes
  # controls for its duration and, at the end, swaps to the map variant the
  # restored state selects.
  if s.ccRestore.active:
    let events = updateRestoreArea(s.ccRestore,
                                   int(FixedStepSeconds * 1000.0))
    if reAreaLoaded in events:
      s.setStatus("Area restored")
    if reFinished in events:
      # CommunityCenter.checkForMissedRewards (CommunityCenter.cs:572-603)
      # fills the missed-rewards chest when an area completed with ungrabbed
      # bundle rewards. The port has no chest UI on this path, so the same
      # items are handed to the inventory; a full bag leaves them pending for
      # the panel's present button.
      var delivered = 0
      for index in missedBundleRewards(s.world.state.communityCenter,
                                       s.bundles):
        let definition = s.bundles.getOrDefault(index)
        let item = s.bundleRewardStack(parseBundleReward(definition.reward))
        if item.itemId.len > 0 and
           s.world.state.farmer.inventory.add(item) == 0:
          discard collectBundleReward(s.world.state.communityCenter,
                                      s.bundles, index)
          inc delivered
      if delivered > 0:
        s.setStatus("Missed bundle rewards delivered")
      let target =
        case communityCenterMap(s.world.state.communityCenter,
                                s.world.state.farmer.mail)
        of ccmJoja: locationCommunityCenterJoja
        of ccmRefurbished: locationCommunityCenterRefurbished
        of ccmRuins: locationCommunityCenterRuins
      if target != gLocation:
        beginWarp(target, 32, 23, sfxDoorClose)
    advanceClockAndTickNpcs()
    return

  # Screening on the auditorium map owns the pad while it plays.
  if s.cinemaScreenTick(use, menu or openCraft):
    advanceClockAndTickNpcs()
    return
  # Movie theater panel opened from the Town-Theater tile actions. It owns the
  # pad while open, like the museum panel below.
  if s.cinemaTick(upPressed, downPressed, leftPressed, rightPressed,
                  use, prevSlot, nextSlot, menu or openCraft):
    advanceClockAndTickNpcs()
    return

  # Mastery panel opened from a Mastery Cave pedestal. It owns the pad while
  # open; shouldTimePass() freezes the clock under it like vanilla.
  if s.masteryTick(upPressed, downPressed, leftPressed, rightPressed,
                   use, menu or openCraft):
    advanceClockAndTickNpcs()
    return

  # Museum panel opened from the Town museum door. It owns the pad while open,
  # like the progression panel below.
  if s.museumTick(upPressed, downPressed, leftPressed, rightPressed,
                  use, prevSlot, nextSlot, menu or openCraft):
    advanceClockAndTickNpcs()
    return

  # Progression panel: Square (secondary) opens it from the world; while open
  # it owns the pad and the clock keeps running underneath like a vanilla menu.
  if s.questLogTick(upPressed, downPressed, leftPressed, rightPressed,
                    use, prevSlot, nextSlot, menu or openCraft):
    advanceClockAndTickNpcs()
    return
  if secondary:
    let rotateTarget = frontTile(int(s.world.state.farmer.positionX),
                                 int(s.world.state.farmer.positionY),
                                 movement.facing(s.world))
    if s.tryRotateFurniture(rotateTarget.x, rotateTarget.y):
      return
    s.questLog.openQuestLog()
    s.refreshSpecialOrderBoard()
    s.refreshTv()
    discard s.refreshAchievements()
    s.playSfx(sfxSelect)
    return

  if menu or openCraft or craftTab:
    # Start and Circle open the GameMenu (vanilla Start / B, Game1.cs:13384-
    # 13399). Triangle is vanilla's crafting shortcut (Game1.cs:13402-13408),
    # but the crafting tab is still a placeholder, so it keeps opening the
    # legacy crafting overlay until that page exists.
    if craftTab:
      s.openCraftMenu()
    else:
      s.gameMenu.openMenu(gmInventory)
      s.refreshMenuData()
    s.playSfx(sfxSelect)
    return

  # Mine monsters tick on the fixed step; menus/festivals above already
  # returned, so an open modal freezes them exactly like vanilla.
  if gMineFloorActive:
    updateMineMonsters(s.world, int(FixedStepSeconds * 1000.0))
  if gVolcanoActive:
    updateVolcanoMonsters(s.world, int(FixedStepSeconds * 1000.0))

  let oldSlot = s.world.selectedSlot
  if prevSlot:
    s.world.setSelectedSlot(s.world.selectedSlot - 1)
  if nextSlot:
    s.world.setSelectedSlot(s.world.selectedSlot + 1)
  if s.world.selectedSlot != oldSlot:
    s.playSfx(sfxToolSwap)

  if saveIt:
    s.saveNow()
  if advanceDay:
    if s.sittingSeat >= 0:
      s.standUp()
    let previousSeason = s.world.state.date.season
    # The weatherReroll hook installed at boot re-rolls tomorrow's forecast
    # through vanilla's declarative condition ladder inside advanceToNextDay
    # itself, consuming the same morning stream as Farm.DayUpdate
    # (Game1.cs:8359). Deterministic given (date, stepsTaken, uniqueID), so
    # saveNow below persists the corrected value and a reload mid-day reopens
    # under the same sky.
    # The debug path uses the live clock for the same
    # CalculateMinutesUntilMorning pass the normal sleep uses; it is coherent
    # because this button advances from whatever time the day is currently at.
    s.world.advanceToNextDay(calculateMinutesUntilMorning(gClock.timeOfDay))
    calderaDayUpdate(s.world.state.farmer.mail, gCalderaVisited)
    updateQuarryDay(s.world)
    gCalderaVisited = false
    gClock.resetForNewDay()
    s.saveNow()
    s.startNextLevelUp()
    s.setStatus("Advanced to " & seasonTitle(s.world.state.date))
    # B2: crossing a season without a warp must recompose the texture bank,
    # otherwise outdoor maps keep showing the old season's sheets until the
    # next door transition.
    if s.world.state.date.season != previousSeason and
       (gLocation == locationFarm or gLocation == locationBusStop or
        gLocation == locationTown):
      rebindSeasonalView(s.world, false)
    else:
      s.refreshMusic()

  # Farmer.IsSitting (Farmer.cs:7563-7582) clears every movement direction,
  # and GameLocation.checkAction (:7677-7681) turns the next use press into
  # standing up instead of any world action.
  if s.sittingSeat >= 0:
    if use:
      s.standUp()
    return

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
    let dialogueTarget = frontTile(int(s.world.state.farmer.positionX),
                                   int(s.world.state.farmer.positionY),
                                   movement.facing(s.world))
    let npcIndex = npcAtTile(s.npcHandle, s.world.map.name,
                             dialogueTarget.x, dialogueTarget.y)
    if npcIndex >= 0:
      # Krobus (Sewer) and the Dwarf (Mine) open their shop instead of talking
      # (NPC.cs:2848-2858). The counter-less ShadowShop would otherwise be
      # unreachable; the check runs before gifts/dialogue exactly like vanilla.
      let speakerName = npcInternalName(s.npcHandle, npcIndex)
      let talkShopId = npcTalkShopId(
        speakerName, s.world.map.name,
        "HasDwarvishTranslationGuide" in s.world.state.farmer.mail.received)
      if talkShopId.len > 0:
        s.openShopMenu(talkShopId)
        return
      # Marnie's animal shop has no counter tile on the port's MarnieBarn
      # map, so the customer side (farmer directly below, facing up) is the
      # counter: it opens the Supplies/Purchase/[Adopt]/Leave response list
      # (GameLocation.cs:11040-11065), exactly like the AnimalShop tile.
      if npcTalkOpensAnimalPage(speakerName, s.world.map.name):
        let standing = tileForStanding(int(s.world.state.farmer.positionX),
                                       int(s.world.state.farmer.positionY))
        if standing.x == dialogueTarget.x and
           standing.y == dialogueTarget.y + 1:
          s.openAnimalShopCounter()
          return
      # A gift for the villager in front owns the use button before the
      # conversation (NPC.tryToReceiveActiveObject, NPC.cs:2781-2786).
      # giveGiftToNpc returns false when there is nothing to give, so the
      # talk still happens for an empty hand or a refused reaction.
      let giftSlot = s.world.state.farmer.currentToolIndex
      let giftItem =
        if giftSlot >= 0 and giftSlot < s.world.state.farmer.inventory.slots.len:
          s.world.state.farmer.inventory.slots[giftSlot]
        else:
          none(ItemStack)
      if giveGiftToNpc(npcIndex):
        if giftItem.isSome:
          s.progressQuests(QuestEvent(kind: qeItemDelivered,
            itemId: giftItem.get.itemId, category: giftItem.get.category,
            count: 1, npcName: npcInternalName(s.npcHandle, npcIndex)))
        return
      talkToNpc(npcIndex)
      s.progressQuests(QuestEvent(kind: qeNpcSpoke,
        npcName: npcInternalName(s.npcHandle, npcIndex)))
      return
    # Nobody in front: clear the seam so a stale index from an earlier frame
    # cannot leak into the next tick's routing once DialogueBox lands.
    gDialogueNpcIndex = -1
    if gLocation == locationMine and gMineFloorActive and
       s.attackMineMonstersWithQuests(dialogueTarget.x, dialogueTarget.y):
      # Positional: the swing lands on the monster's tile, not on the farmer.
      s.playSfxAt(sfxHoe, float(dialogueTarget.x), float(dialogueTarget.y))
    elif gLocation == locationMine and
       handleMineAction(s.world, dialogueTarget.x, dialogueTarget.y):
      discard
    elif gLocation == locationMine and gMineFloorActive and
         s.openMineChest(dialogueTarget.x, dialogueTarget.y):
      discard
    elif gLocation == locationMine and
         s.breakMineAndLoot(dialogueTarget.x, dialogueTarget.y):
      discard
    elif s.tryPanAction(dialogueTarget.x, dialogueTarget.y):
      discard
    elif s.tryReturnScepter():
      discard
    elif gLocation == locationMountain and
         s.breakQuarryAt(dialogueTarget.x, dialogueTarget.y):
      discard
    elif s.tryMapAction():
      discard
    elif s.trySitDown(dialogueTarget.x, dialogueTarget.y):
      discard
    elif doorAhead(s.world):
      beginDoorWarp(s.world)
    elif s.tryObjectAction(dialogueTarget.x, dialogueTarget.y):
      discard
    elif s.tryIslandInteraction(dialogueTarget.x, dialogueTarget.y):
      discard
    elif gVolcanoActive and
         attackVolcanoMonsters(s.world, dialogueTarget.x, dialogueTarget.y):
      s.playSfxAt(sfxHoe, float(dialogueTarget.x), float(dialogueTarget.y))
    elif gVolcanoActive and s.tryVolcanoAction(dialogueTarget.x, dialogueTarget.y):
      discard
    elif gVolcanoActive and
         s.breakVolcanoAndLoot(dialogueTarget.x, dialogueTarget.y):
      discard
    elif gVolcanoActive and
         volcanoToolAction(s.world, dialogueTarget.x, dialogueTarget.y):
      discard
    elif gLocation == locationFarmHouse and s.world.canSleep():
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
      s.playSfx(sfxSelect)
      return
    elif s.tryEatSelected():
      discard
    elif gLocation == locationFarm or gLocation == locationFarmHouse:
      let previousNotice = s.world.notice
      action = s.world.step(PlayerInput(up: up, down: down, left: left,
                                       right: right, running: s.autoRun,
                                       use: true, useHeld: useHeld))
      if s.world.notice != previousNotice:
        s.noticeTicks = 150
    else:
      s.world.notice = "Nothing to use here"
      s.noticeTicks = 150
  else:
    let oldX = s.world.state.farmer.positionX
    let oldY = s.world.state.farmer.positionY
    action = s.world.step(PlayerInput(up: up, down: down, left: left,
                                     right: right, running: s.autoRun,
                                     useHeld: useHeld))
    s.updateFootsteps(oldX, oldY)
    if s.world.swimming:
      # Farmer.cs:7844-7888: idle in the pool restores 1 stamina and 1 health
      # per 100 ms; moving resets the timer to 800 ms with no recovery.
      let moved = s.world.state.farmer.positionX != oldX or
                  s.world.state.farmer.positionY != oldY
      let gains = tickSwimming(s.world.state.farmer.stamina,
                               s.world.state.farmer.health,
                               s.world.state.farmer.maxStamina,
                               s.world.state.farmer.maxHealth,
                               s.world.swimTimerMs, moved,
                               int(FixedStepSeconds * 1000.0))
      if gains.staminaGain > 0 or gains.healthGain > 0:
        s.noticeTicks = 60

  s.advanceWalkAnimation(up, down, left, right)

  case action.kind
  of actionHoed:
    s.playSfx(sfxHoe)
  of actionWatered, actionRefilled:
    s.playSfx(sfxWater)
  of actionPlanted:
    s.playSfx(sfxSeeds)
  of actionHarvested:
    s.playSfx(sfxHarvest)
    # Crop harvest and forage pickup both land in the inventory here, which
    # is exactly ItemHarvestQuest.OnItemReceived (ItemHarvestQuest.cs:32-46).
    for item in action.items:
      s.progressQuests(QuestEvent(kind: qeItemReceived, itemId: item.itemId,
                                  category: item.category, count: item.stack))
  of actionChopped:
    # Axe on a twig/fence: Object.cs:1185 playNearbySoundAll("axchop").
    s.playSfx(sfxAxe)
  of actionMined:
    # Pickaxe on a stone: Pickaxe.cs:135 location.playSound("hammer").
    s.playSfx(sfxHammer)
  of actionShipped:
    s.playSfx(sfxShip)
    # Vanilla has no shipping quest type; expose the event without advancing
    # a harvest objective (the item was already counted when it was gained).
    for item in action.items:
      s.progressQuests(QuestEvent(kind: qeItemShipped, itemId: item.itemId,
                                  category: item.category, count: item.stack))
  of actionCast:
    s.playSfx(sfxWater)
  of actionBite:
    s.playSfx(sfxSelect)
  of actionHooked:
    s.playSfx(sfxBigSelect)
  of actionFishCaught:
    s.playSfx(sfxCoin)
    if s.world.fishing.treasureLoot.len > 0:
      # The chest's loot opens in an ItemGrabMenu (FishingRod.cs:2524-2531).
      s.grabLoose = Inventory(slots: newSeq[Option[ItemStack]](12))
      for item in s.world.fishing.treasureLoot:
        discard s.grabLoose.add(item)
      s.world.fishing.treasureLoot = @[]
      s.grabCrabPot = -2
      s.grabTitle = "Treasure"
      s.grab.openGrab(0)
    if s.world.state.farmer.fishCaught.len > 0:
      s.progressQuests(QuestEvent(kind: qeFishCaught,
        itemId: s.world.state.farmer.fishCaught[^1].itemId, count: 1))
  of actionFishEscaped:
    s.playSfx(sfxCancel)
  of actionBlocked, actionNone:
    discard

  # Map warps are edge- or tile-based. The player must release the direction
  # keys after a transition before the same edge can fire again.
  if not (up or down or left or right):
    gWarpArmed = true
  if gWarpArmed:
    s.tryTouchAction()
    let fest = s.festivalToday()
    discard tryMapWarp(s.world, PlayerInput(up: up, down: down, left: left,
                                          right: right, running: s.autoRun),
                       festivalLocationName = (if fest.isSome: fest.get.locationName
                                              else: ""),
                       festivalStart = (if fest.isSome: fest.get.startTime else: 0),
                       festivalEnd = (if fest.isSome: fest.get.endTime else: 0),
                       timeOfDay = gClock.timeOfDay,
                       nightMarketActive = mapReplacementFor(
                         s.passiveFestivals, s.world.state.date,
                         locationName(locationBeach)).isSome)

# --- the frame -----------------------------------------------------------------

proc trackerTargets(s: Session): seq[tuple[x, y: int]] =
  ## What the Tracker profession points at (Game1.cs:14569-14645): spawned
  ## forage objects and the ore pan point. The port types forage in the Farm
  ## state and the pan point on the session.
  for f in s.world.state.farm.forage:
    result.add (x: f.tileX, y: f.tileY)
  if s.orePanPoint.isSome:
    result.add s.orePanPoint.get

proc drawFrame*(s: Session, commands: ptr RhiCmd, maxCommands: cint): cint =
  if s.world.isNil or commands.isNil or maxCommands <= 1:
    return 0
  if not s.loggedFirstFrame:
    s.loggedFirstFrame = true
    platformLog("first frame")
  inc s.frameCount
  if s.frameCount in [60, 120, 180, 240, 300, 360, 420, 480, 540, 600, 1200]:
    platformLog(("frame " & $s.frameCount).cstring)
  if s.introActive:
    # The splash owns the whole screen until introDone: no world, HUD or modal
    # is drawn underneath it (TitleMenu is a full screen in vanilla, :1974).
    var introCount = 0
    let quads = buildIntroScene(gView.bank, IntroSlot, s.intro,
                                s.screenWidth, s.screenHeight,
                                shades = s.introShades,
                                surprisedMs = s.intro.surprisedMs,
                                special = s.intro.special,
                                leavesSlot = CursorsSlot)
    for quad in quads:
      if introCount >= int(maxCommands):
        break
      emitIntroQuad(commands, introCount, quad)
      inc introCount
    return cint(introCount)
  if s.titleActive:
    # The title is opaque (painted valley), so the world frame is not built at
    # all: fewer commands and the still-under-debug world path stays out.
    let titleView = TitleView(
      screenWidth: s.screenWidth,
      screenHeight: s.screenHeight,
      selected: s.title.cursor,
      titleButtons: TitleAtlas(slot: TitleSlot,
        width: gView.bank[TitleSlot].width,
        height: gView.bank[TitleSlot].height),
      clouds: TitleAtlas(slot: CloudsSlot,
        width: gView.bank[CloudsSlot].width,
        height: gView.bank[CloudsSlot].height),
      cursors: TitleAtlas(slot: CursorsSlot,
        width: gView.bank[CursorsSlot].width,
        height: gView.bank[CursorsSlot].height),
      viewportY: s.title.entranceViewportY(),
      logoSwipe: s.title.entranceLogoSwipe(),
      buttonsDX: s.title.entranceButtonsDX(),
      ready: s.title.titleReady(),
      whiteAlpha: s.title.entranceWhiteAlpha(),
      cloudPhaseMs: s.title.entranceCloudPhaseMs())
    var titleCount = int(drawTitle(commands, cint(0), maxCommands, titleView))
    if s.title.mode == tmCustomize:
      titleCount = int(drawCustomize(commands, cint(titleCount), maxCommands,
        CustomizeView(screenWidth: s.screenWidth,
                      screenHeight: s.screenHeight,
                      state: s.customize)))
    elif s.title.mode == tmLoad:
      titleCount = int(drawLoadGame(commands, cint(titleCount), maxCommands,
        LoadGameView(screenWidth: s.screenWidth,
                     screenHeight: s.screenHeight,
                     state: s.loadMenu)))
    titleCount = int(drawNotice(commands, cint(titleCount), maxCommands,
                                s.status, s.world.notice,
                                s.screenWidth, s.screenHeight))
    let titleShade = max(gFade, s.titleFade)
    if titleShade > 0:
      titleCount = int(uiBlend(commands,int(titleCount),int(maxCommands),
                               cint(0), cint(0), cint(s.screenWidth),
                               cint(s.screenHeight), uint32(titleShade) shl 24))
    return cint(titleCount)
  if s.cutscene.open:
    # A cutscene is an opaque full screen: no world, HUD or other modal is
    # built underneath it.
    var csCount = int(drawCutscene(commands, cint(0), maxCommands,
                                   s.cutscene, gView.bank,
                                   s.screenWidth, s.screenHeight))
    if gFade > 0:
      csCount = int(uiBlend(commands, csCount, int(maxCommands), cint(0),
                            cint(0), cint(s.screenWidth),
                            cint(s.screenHeight), uint32(gFade) shl 24))
    return cint(csCount)
  if s.minigame.open:
    # An active minigame is an opaque full screen (IMinigame.draw): no world,
    # HUD or other modal is built underneath it.
    var mgCount = int(drawMinigame(commands, cint(0), maxCommands, s.minigame,
                                   s.screenWidth, s.screenHeight))
    mgCount = int(drawNotice(commands, cint(mgCount), maxCommands,
                             s.status, s.minigame.message,
                             s.screenWidth, s.screenHeight))
    if gFade > 0:
      mgCount = int(uiBlend(commands, mgCount, int(maxCommands), cint(0),
                            cint(0), cint(s.screenWidth),
                            cint(s.screenHeight), uint32(gFade) shl 24))
    return cint(mgCount)
  if s.eventActive and s.eventVm.customName in ["marucomet", "greentea"]:
    # `cutscene marucomet` / `cutscene greenTea` own the screen in vanilla
    # (currentMinigame.draw replaces the world frame), so nothing is built
    # underneath them either.
    var customCount =
      if s.eventVm.customName == "marucomet":
        int(drawMaruComet(commands, cint(0), maxCommands, s.eventVm.maruComet,
                          gView.bank, s.screenWidth, s.screenHeight))
      else:
        int(drawGreenTea(commands, cint(0), maxCommands, s.eventVm.greenTea,
                         gView.bank, s.screenWidth, s.screenHeight))
    if gFade > 0:
      customCount = int(uiBlend(commands, customCount, int(maxCommands),
                                cint(0), cint(0), cint(s.screenWidth),
                                cint(s.screenHeight), uint32(gFade) shl 24))
    return cint(customCount)
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var count = 0
  table[0] = RhiCmd(kind: RhiKindFillRect, x: 0, y: 0,
                      w: int32(s.screenWidth), h: int32(s.screenHeight),
                      color: 0xFF101418'u32)
  count = 1

  # Wave 2 NPC draw. Build the flat list once per frame from the facade's
  # primitive accessors; scene.nim never sees NpcEntity/Table/Option so the
  # explicit cint discipline stays intact. Filtered to the current location so
  # an NPC teleported off-map does not draw on the wrong screen.
  var npcList: seq[NpcDrawInfo] = @[]
  if s.world.festival.phase != fpInactive:
    # Festival actors stand where the Set-Up layer put them, not at their
    # schedule positions. The entity only lends its sprite (srcX/srcY); the
    # runtime state is never mutated.
    for named in s.festivalActors:
      if named.name.len == 0:
        continue
      if s.eventActive:
        let vmIndex = s.eventVm.findActor(named.name)
        if vmIndex >= 0 and not s.eventVm.actors[vmIndex].visible:
          continue
      let i = npcIndexByName(s.npcHandle, named.name)
      if i < 0:
        continue
      npcList.add NpcDrawInfo(
        positionX: float32(named.actor.tileX * 64),
        positionY: float32(named.actor.tileY * 64),
        facing: named.actor.direction,
        srcX: npcSrcX(s.npcHandle, i),
        srcY: npcSrcY(s.npcHandle, i),
        sheet: npcAtlasSheet(s.npcHandle, i))
  elif int(s.npcHandle) != -1:
    let liveCount = npcCount(s.npcHandle)
    for i in 0 ..< liveCount:
      if npcLocationName(s.npcHandle, i) == locationName(gLocation):
        if s.eventActive:
          let vmIndex = s.eventVm.findActor(npcName(s.npcHandle, i))
          if vmIndex >= 0 and not s.eventVm.actors[vmIndex].visible:
            continue
        npcList.add NpcDrawInfo(
          positionX: npcPositionX(s.npcHandle, i),
          positionY: npcPositionY(s.npcHandle, i),
          facing: npcFacing(s.npcHandle, i),
          srcX: npcSrcX(s.npcHandle, i),
          srcY: npcSrcY(s.npcHandle, i),
          sheet: npcAtlasSheet(s.npcHandle, i))
  var machineList: seq[MachineDrawInfo] = @[]
  if gLocation == locationFarm:
    # Big craftables are placed only on the Farm in this slice. machineFrame
    # applies the vanilla base/next-index precedence; the saved showNextIndex is
    # authoritative (Object.cs:5505-5522), and scene.nim turns the final index
    # into the 16x32 sheet rect.
    for machine in s.world.state.machines:
      let snapshot = machineSnapshotOf(machine)
      let flags = s.machineRules.machineFlags(machine.kind)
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
  var chestList: seq[ChestDrawInfo] = @[]
  let currentLocation = locationName(gLocation)
  for chest in s.world.state.chests:
    if chest.location == currentLocation:
      chestList.add ChestDrawInfo(tileX: chest.tileX, tileY: chest.tileY,
                                  itemId: chest.itemId)
  if gVolcanoActive:
    # Generated Volcano floor: the same map-slot draw path as the mine, with
    # lava blob tiles on Buildings and real monster sprites from the packed
    # Monsters atlas (slot 7; volcano floors have no NPCs, so it is free).
    s.ensureMineMonsterAtlas()
    gView.buildVolcanoScene(gVolcanoMap, gVolcanoFloor, s.world.state.farmer,
                            s.screenWidth, s.screenHeight,
                            monsters = gVolcanoMonsters,
                            monsterAtlas = s.monsterAtlas,
                            projectiles = gVolcanoProjectiles,
                            playerProjectiles = gVolcanoPlayerProjectiles)
  elif gMineFloorActive:
    # Generated mina floor: the mine map layers plus stones/ores/ladder and
    # real monster sprites. Slot 7 is re-bound to the packed monster atlas
    # here (the floor has no NPCs); useLocation restores the NPC atlas when
    # the player leaves the shaft.
    s.ensureMineMonsterAtlas()
    gView.buildMineScene(gMineMap, gMineFloor, s.world.state.farmer,
                         gMineMonsters, s.monsterAtlas,
                         s.screenWidth, s.screenHeight,
                         projectiles = gMineProjectiles,
                         playerProjectiles = gMinePlayerProjectiles)
    # Dark levels dim everything but a square around the farmer
    # (MineShaft.cs:718-727, isDarkArea :2601-2609).
    if isMineLightingDark(gMineState.mineLevel,
                          mineAreaForLevel(gMineState.mineLevel)):
      gView.addMineDarkness(int(s.world.state.farmer.positionX),
                            int(s.world.state.farmer.positionY))
  else:
    s.monsterAtlasBound = false
    # Farm animals inside a Coop/Barn. Slot 7 is free there (no furniture is
    # bound on a building interior) and holds the packed Animals atlas. The
    # atlas is bound lazily once per visit; a missing file leaves the slot
    # empty and the draw pass emits no animal quads.
    var animalList: seq[AnimalDrawInfo] = @[]
    if locationDef(gLocation).buildingInterior and
       s.animalBuilding >= 0 and
       s.animalBuilding < s.world.state.buildings.len:
      let building = s.world.state.buildings[s.animalBuilding]
      if building.animals.len > 0:
        s.loadFarmAnimals()
        gView.animalSlot = FurnitureSlot
        if not s.animalAtlasBound:
          s.animalAtlasBound = true
          gView.bank[FurnitureSlot] = loadTexture(
            s.assetRoot & "/textures/Animals_atlas.rgba")
          if gView.bank[FurnitureSlot].width > 0 and
             locationHooks.uploadSlot != nil:
            locationHooks.uploadSlot(FurnitureSlot, gView.bank[FurnitureSlot])
        for animal in building.animals:
          var rowY = 0
          var srcW = 0
          var srcH = 0
          for kind in AnimalKind.low .. AnimalKind.high:
            let row = s.farmAnimals.getOrDefault(kind.typeName)
            if kind == animal.kind:
              srcW = row.spriteWidth
              srcH = row.spriteHeight
              break
            rowY += max(0, row.spriteHeight)
          if srcW > 0 and srcH > 0:
            animalList.add AnimalDrawInfo(
              tileX: animal.tileX, tileY: animal.tileY,
              srcX: 0, srcY: rowY, srcW: srcW, srcH: srcH)
    # Children and the pet are FarmHouse characters. The real Kids/Pets art
    # is not staged, so scene draws its documented silhouette fallback; the
    # positions come from the typed save state.
    var childList: seq[ChildDrawInfo] = @[]
    for child in s.world.state.farmer.children:
      childList.add ChildDrawInfo(
        tileX: int(child.positionX / 64.0),
        tileY: int(child.positionY / 64.0),
        color: (if child.darkSkinned: 0xFF8B5A3C'u32 else: 0xFFE8B98A'u32))
    var petList: seq[PetDrawInfo] = @[]
    if s.world.state.farmer.pet.isSome:
      let pet = s.world.state.farmer.pet.get
      petList.add PetDrawInfo(
        tileX: pet.tileX, tileY: pet.tileY,
        color: (if pet.petType == pets.PetTypeCat: 0xFFB08040'u32
                else: 0xFF8B5A2B'u32),
        flipX: pet.facing == 3)
    # Occupied-seat overlay (MapSeat.Draw). The quads join the scene's depth
    # sort below, so the ChairTiles atlas must be bound before the scene is
    # built. The slot is borrowed from the overlay pool only while a farmer is
    # seated and no other owner is active (render/seat_view.planSeatOverlaySlot,
    # RHI_CONTRACT §8.3). Released here when the farmer stands up so the next
    # owner of slot 12 never inherits stale chair art.
    var seatList: seq[SeatOverlay] = @[]
    let seatMenuOpen = s.gameMenu.open or s.shop.open or s.carpentry.open or
      s.animalShopMenu.open or s.animalShop.open or s.masteryMenu.open or
      s.craftOpen or s.cookPage.open or s.questLog.open or s.forge.open
    let seatRainPass = s.world.state.isRaining or s.world.state.isLightning or
      s.world.state.isSnowing or s.world.state.isDebrisWeather or
      isGreenRainDay(s.world.state.date.day, s.world.state.date.season,
                     s.world.state.date.year,
                     s.world.state.uniqueIdForThisGame)
    var seatPlan = seat_view.planSeatOverlaySlot(
      seatedFarmer = s.sittingSeat >= 0,
      menuOpen = seatMenuOpen,
      shopOpen = s.shop.open,
      festival = s.world.festival.phase != fpInactive,
      titleScreen = false,
      rainPass = seatRainPass,
      buffIcons = buffHudEntries(s.world.state.farmer.buffs).len > 0,
      cinemaOpen = s.cinemaMenu.open or s.cinemaScreening.phase != spIdle,
      eventOpen = s.eventActive,
      dialogueOpen = gDialogueNpcIndex >= 0)
    # A map can claim slot 12 with one of its own sheets (loadFarmView assigns
    # mapSlotStart + i); never bind the seat overlay over a map sheet.
    for mapSlot in gView.mapSlots:
      if mapSlot == seatPlan:
        seatPlan = -1
    if seatPlan < 0:
      # Drop ownership but leave the pixels in the slot: another overlay owner
      # may already have rebound it this frame, and every owner binds its own
      # texture before drawing, so stale chair art is never sampled.
      s.seatOverlayBound = false
      s.seatOverlaySlot = -1
    else:
      if s.seatOverlayBound and s.seatOverlaySlot != seatPlan:
        s.seatOverlayBound = false
        s.seatOverlaySlot = -1
      if not s.seatOverlayBound and not s.seatOverlayAtlasMissing:
        var tex = loadTexture(
          s.assetRoot & "/textures/TileSheets_ChairTiles.rgba")
        if tex.width > 0 and tex.height > 0:
          gView.bank[seatPlan] = tex
          s.uploadTextureSlot(gView.bank, seatPlan)
          s.seatOverlayBound = true
          s.seatOverlaySlot = seatPlan
        else:
          s.seatOverlayAtlasMissing = true
      if s.seatOverlayBound and s.seatOverlaySlot == seatPlan:
        let sheetWidth = gView.bank[seatPlan].width
        let sheetHeight = gView.bank[seatPlan].height
        let seasonIdx = ord(s.world.state.date.season)
        for seat in s.mapSeats:
          let overlay = buildSeatOverlay(seat, seasonIdx, seatPlan)
          if seatOverlayUsesChairSheet(seat) and
             seatOverlayInBounds(overlay, sheetWidth, sheetHeight):
            seatList.add overlay
    gView.buildFarmScene(s.world, s.screenWidth, s.screenHeight,
                         showFarmFeatures = gLocation == locationFarm,
                         showBuildings = gLocation == locationFarm,
                         showFurniture = gLocation == locationFarmHouse,
                         npcs = npcList, machines = machineList,
                         chests = chestList, animals = animalList,
                         children = childList, pets = petList,
                         extraObjects = (if gLocation == locationMountain:
                                           s.world.quarry.quarryObjectStates()
                                         elif gLocation ==
                                              locationArchaeologyHouse:
                                           s.museumObjectStates()
                                         else: @[]),
                         extraTrees = (if gLocation == locationMountain:
                           s.world.quarry.quarryTrees()
                         else: @[]),
                         seats = seatList,
                         farmerWalkFrame = WalkPhaseFrames[s.walkPhase],
                         showHud = false)
    # Movie frame over the auditorium screen. Same world-space rect the
    # screening event uses (Event.cs:7937-7948): (268, 92) at 4x, 90x61 cell.
    if gLocation == locationMovieTheaterScreen and
       s.cinemaScreening.phase != spIdle:
      let movie = s.cinemaData.movieData(s.cinemaScreening.movieId)
      let image = s.cinemaScreening.currentImage(s.cinemaData)
      if movie.isSome and image >= 0:
        let src = screenSourceRect(movie.get, image)
        gView.addSprite(MoviesSlot,
                        MovieScreenX - gView.cameraX,
                        MovieScreenY - gView.cameraY,
                        MovieScreenCellW * MovieScreenScale,
                        MovieScreenCellH * MovieScreenScale,
                        src.x, src.y, src.w, src.h)
  let sceneShake =
    if s.eventActive: s.eventVm.sceneShakeOffset()
    else: (x: 0, y: 0)
  for quad in gView.quads:
    if count >= int(maxCommands):
      break
    var shaken = quad
    shaken.dstX += sceneShake.x
    shaken.dstY += sceneShake.y
    emitSceneQuad(commands, count, shaken)
    inc count
  if s.eventActive and s.eventVm.tempSprites.len > 0:
    ## TemporaryAnimatedSprite records from the event VM. Row sprites index
    ## TileSheets/animations, bound on an overlay-pool slot chosen by
    ## render/slots.eventSpriteSlot; the binding is dropped at event end.
    let eventRainPass = s.world.state.isRaining or s.world.state.isLightning or
      s.world.state.isSnowing or s.world.state.isDebrisWeather or
      isGreenRainDay(s.world.state.date.day, s.world.state.date.season,
                     s.world.state.date.year,
                     s.world.state.uniqueIdForThisGame)
    let eventBuffIcons = buffHudEntries(s.world.state.farmer.buffs).len > 0
    let eventMenuOpen = s.gameMenu.open or s.shop.open or s.carpentry.open or
      s.animalShopMenu.open or s.animalShop.open or s.masteryMenu.open or
      s.craftOpen or s.cookPage.open or s.questLog.open or s.forge.open
    let animSlot = eventSpriteSlot(
      cutsceneOpen = s.cutscene.open,
      festival = s.world.festival.phase != fpInactive,
      menuOpen = eventMenuOpen, rainPass = eventRainPass,
      buffIcons = eventBuffIcons, dialoguePortraitSlot = s.dialoguePortraitSlot)
    if s.eventAnimBound and s.eventAnimSlot != animSlot:
      s.eventAnimBound = false
      s.eventAnimSlot = -1
    if animSlot >= 0 and not s.eventAnimBound and not s.eventAnimAtlasMissing:
      var tex = loadTexture(
        s.assetRoot & "/textures/TileSheets_animations.rgba")
      if tex.width > 0 and tex.height > 0:
        gView.bank[animSlot] = tex
        s.uploadTextureSlot(gView.bank, animSlot)
        s.eventAnimBound = true
        s.eventAnimSlot = animSlot
      else:
        s.eventAnimAtlasMissing = true
    var tempTextures: seq[event_overlay.TempSpriteTexture] = @[]
    if s.eventAnimBound and s.eventAnimSlot >= 0:
      tempTextures.add event_overlay.TempSpriteTexture(
        name: event_overlay.DefaultTempSheet, slot: s.eventAnimSlot,
        width: gView.bank[s.eventAnimSlot].width,
        height: gView.bank[s.eventAnimSlot].height)
    if gView.bank[CursorsSlot].width > 0:
      tempTextures.add event_overlay.TempSpriteTexture(
        name: "LooseSprites/Cursors", slot: CursorsSlot,
        width: gView.bank[CursorsSlot].width,
        height: gView.bank[CursorsSlot].height)
    if gView.bank[ObjectsSlot].width > 0:
      tempTextures.add event_overlay.TempSpriteTexture(
        name: "Maps/springobjects", slot: ObjectsSlot,
        width: gView.bank[ObjectsSlot].width,
        height: gView.bank[ObjectsSlot].height)
    let spriteQuads = event_overlay.tempSpriteQuads(
      event_overlay.EventOverlayView(tempSprites: s.eventVm.tempSprites,
        tempTextures: tempTextures, tempCellWidth: 64, tempCellHeight: 64),
      gView.cameraX, gView.cameraY)
    for quad in spriteQuads:
      if count >= int(maxCommands):
        break
      emitSceneQuad(commands, count, quad)
      inc count
  # Placed crab pots are Objects in the world layer, above the map and below
  # the climate wash (CrabPot.draw, CrabPot.cs:459-466).
  block crabPotPass:
    var pots: seq[CrabPotState]
    let here = locationName(gLocation)
    for pot in s.world.state.crabPots:
      if pot.location == here:
        pots.add pot
    if pots.len > 0:
      count = int(drawCrabPots(commands, cint(count), maxCommands, pots,
                               gView.cameraX, gView.cameraY, ObjectsSlot,
                               gView.bank[ObjectsSlot].width,
                               gView.bank[ObjectsSlot].height))
  # Wave 5 climate pass: the day/night light wash and weather particles go
  # over the world and under the HUD, matching vanilla's DrawLightmapOnScreen
  # (Game1.cs:14217-14233) then drawWeather (:14310-14394).
  block climatePass:
    let outdoors = outdoorsHere()
    let previousSky = s.climate.sky
    let sky = currentSky()
    var camDX = 0
    var camDY = 0
    if s.climate.initialized:
      camDX = gView.cameraX - s.climate.lastCameraX
      camDY = gView.cameraY - s.climate.lastCameraY
    s.climate.updateClimate(sky, s.world.state.date.season,
                            s.screenWidth, s.screenHeight,
                            1000 div max(1, s.presentationHz), camDX, camDY)
    s.climate.lastCameraX = gView.cameraX
    s.climate.lastCameraY = gView.cameraY
    if s.climate.lastStrikeTime != gClock.timeOfDay:
      # Utility.performLightningUpdate runs once per ten-minute step
      # (Game1.cs:5897); the roll is visual-only here.
      s.climate.lastStrikeTime = gClock.timeOfDay
      # Utility.performLightningUpdate runs whenever Game1.isLightning is set
      # and it is before 24:00 (Game1.cs:5897), even if the player is indoors:
      # only the flash/thunder part checks the current location
      # (Farm.cs:1605-1619). The Farm rod/crop branch always runs.
      if sky == skyStorm and gClock.timeOfDay < 2400:
        var targets = LightningFarmTargets(
          terrainCount: s.world.state.farm.terrainCount)
        for machine in s.world.state.machines:
          if machine.kind == machineLightningRod:
            targets.rodTiles.add (machine.tileX, machine.tileY)
            targets.rodAvailable.add machine.heldObject.isNone
        # Big flash -> "thunder" now; small flash -> the state queues
        # "thunder_small" 0.5-1.5 s later (Farm.cs:1605-1619), drained below.
        let strike = rollLightningStrike(
          s.climate, s.world.state.uniqueIdForThisGame,
          s.world.state.daysPlayed, gClock.timeOfDay,
          effectiveDailyLuck(s.world.state),
          farm = targets, globalRng = addr s.world.rng)
        if strike == lsBig and outdoors:
          s.playSfx(sfxThunder)
        # Charge the rod the roll picked (Utility.cs:3444-3455): a battery
        # pack ready in the morning, plus the 1000 ms shake.
        if s.climate.struckRodSet:
          for machine in s.world.state.machines.mitems:
            if machine.kind == machineLightningRod and
               machine.tileX == s.climate.struckRodX and
               machine.tileY == s.climate.struckRodY and
               machine.heldObject.isNone:
              machine.heldObject = some(initItemStack("Object", "787", 1))
              machine.minutesUntilReady =
                calculateMinutesUntilMorning(gClock.timeOfDay)
              machine.shakeTimer = 1000
              break
        # HoeDirt.performToolAction(null, 50, tile) kills the crop
        # (HoeDirt.cs:768-778; Crop.Kill Crop.cs:824-828). A struck FruitTree
        # gets the 4-day countdown instead (Utility.cs:3463-3474,
        # FruitTree.cs:537-543); the day pass in crops.updateDay runs it down.
        let terrainIndex = s.climate.struckTerrainIndex
        var killedCropTile = (-1, -1)
        var struckFruitTreeTile = (-1, -1)
        if terrainIndex >= 0:
          let pick = s.world.state.farm.terrainPick(terrainIndex)
          case pick.kind
          of tkDirt:
            if pick.index >= 0 and pick.index < s.world.state.farm.terrain.len:
              var dirt = s.world.state.farm.terrain[pick.index]
              if dirt.crop.isSome and not dirt.crop.get.dead:
                var crop = dirt.crop.get
                crop.dead = true
                crop.raisedSeeds = false
                dirt.crop = some(crop)
                s.world.state.farm.terrain[pick.index] = dirt
                killedCropTile = (dirt.tileX, dirt.tileY)
          of tkFruitTree:
            if pick.index >= 0 and
               pick.index < s.world.state.farm.fruitTrees.len:
              var tree = s.world.state.farm.fruitTrees[pick.index]
              tree.struckByLightningCountdown = FruitTreeLightningCountdown
              s.world.state.farm.fruitTrees[pick.index] = tree
              struckFruitTreeTile = (tree.tileX, tree.tileY)
          else:
            discard
        # The bolt sprite only exists on the Farm (Farm.cs:1621). A charged rod
        # wins over the terrain pick because the roll returns right after it.
        if gLocation == locationFarm:
          if s.climate.struckRodSet:
            let p = lightningBoltPosition(ltRod, s.climate.struckRodX,
                                          s.climate.struckRodY)
            spawnLightningBolt(s.climate, p.x, p.y)
          elif killedCropTile[0] >= 0:
            let p = lightningBoltPosition(ltCrop, killedCropTile[0],
                                          killedCropTile[1])
            spawnLightningBolt(s.climate, p.x, p.y)
          elif struckFruitTreeTile[0] >= 0:
            let p = lightningBoltPosition(ltFruitTree, struckFruitTreeTile[0],
                                          struckFruitTreeTile[1])
            spawnLightningBolt(s.climate, p.x, p.y)
    case climateSoundEvent(previousSky, sky, outdoors)
    of csRainStart:
      # One immediate rainsound hint on the rain transition; the recurring
      # one-shots come from updateAmbient (GameLocation.cs:4238-4242). The
      # backend has no loop handle, so this is not a looping ambience.
      s.playSfx(sfxRainSound)
    of csRainStop:
      # No-op by design: rainsound is a one-shot and bones_audio exposes no
      # per-voice stop or gain (only global volume setters). Not re-requesting
      # it is the whole stop; the rain music track fades out through the music
      # director. docs/AUDIO.md records the proposed ba_loop/ba_stop API.
      discard
    of csThunder, csThunderSmall, csNone:
      discard
    # DelayedAction cues fired by updateClimate (small flash's thunder).
    while true:
      let cue = s.climate.popSound()
      if cue == csNone:
        break
      case cue
      of csThunderSmall: s.playSfx(sfxThunderSmall)
      of csThunder: s.playSfx(sfxThunder)
      else: discard
    # Real TileSheets/rain sprites when the shared overlay slot is free; the
    # streak approximation remains the fallback while a menu owns the slot.
    s.syncRainAtlas(outdoors and not gMineFloorActive and
                    sky in {skyRain, skyStorm, skyGreenRain})
    # GameLocation.lightLevel and the map's AmbientLight overrides feed the
    # indoor dusk blend (GameLocation.cs:6162-6181, :7186). Both are looked up
    # once per frame; the defaults keep a map without overrides unchanged.
    let mapLight = ambientLightColors(s.world.map.properties)
    let locationLight = s.world.state.locationLightLevels.getOrDefault(
      locationName(gLocation), 0.0)
    buildClimateQuads(s.climate, s.climateQuads, s.screenWidth,
                      s.screenHeight,
                      currentLight(locationLight, mapLight.day, mapLight.night),
                      outdoors,
                      s.world.state.isRaining, gMineFloorActive,
                      CursorsSlot, gView.bank[CursorsSlot].width,
                      gView.bank[CursorsSlot].height,
                      (if s.rainAtlasBound: RainOverlaySlot else: -1),
                      gView.bank[RainOverlaySlot].width,
                      gView.bank[RainOverlaySlot].height,
                      gView.cameraX, gView.cameraY)
    for quad in s.climateQuads:
      if count >= int(maxCommands):
        break
      emitSceneQuad(commands, count, quad)
      inc count
  # World bobber and fishing line (FishingRod.cs:1420-1569). The view is
  # authored in 720p reference pixels, so world pixels are mapped through the
  # same ui_scale ratio the rest of the UI uses. The bobbers atlas shares
  # slot 13 with the title/shop/festival overlays and is bound only here.
  block fishingWorldPass:
    let bobberInWater = s.world.fishing.bobberX >= 0
    let canBind = bobberInWater and not s.titleActive and not s.shop.open and
      s.world.festival.phase == fpInactive
    s.syncFishingBobber(canBind)
    if bobberInWater:
      # World space is real screen pixels, like the scene pass.
      let farmerScreenX = int(s.world.state.farmer.positionX) - gView.cameraX
      let farmerScreenY = int(s.world.state.farmer.positionY) - gView.cameraY
      let bobberScreenX = s.world.fishing.bobberX * 64 + 32 - gView.cameraX
      let bobberScreenY = s.world.fishing.bobberY * 64 + 32 - gView.cameraY
      let bobberView = FishingViewState(
        screenWidth: s.screenWidth, screenHeight: s.screenHeight,
        playerX: farmerScreenX, playerY: farmerScreenY,
        facing: s.world.state.farmer.facing,
        bobberInWater: true,
        bobberX: bobberScreenX, bobberY: bobberScreenY,
        bobbersSlot: if s.bobberBound: BobbersSlot else: -1,
        bobbersTexW: gView.bank[BobbersSlot].width,
        bobbersTexH: gView.bank[BobbersSlot].height,
        bobberStyle: 0)   # Farmer.bobberStyle is not in the save model yet
      count = int(drawBobber(commands, cint(count), maxCommands, bobberView))

  # Fish splash point ripple (GameLocation.updateFishSplashAnimation,
  # GameLocation.cs:1507-1517). Drawn whether or not a line is in the water.
  block fishSplashPass:
    let splash = s.world.fishing.splashPoints.getOrDefault(
      s.fishingLocationName())
    if splash.active:
      let splashView = FishingViewState(
        splashActive: true,
        splashX: splash.x * 64 - gView.cameraX,
        splashY: splash.y * 64 - gView.cameraY,
        splashFrenzy: splash.frenzyFish.len > 0,
        splashMs: s.tickCount * 16)
      count = int(drawFishSplash(commands, cint(count), maxCommands,
                                 splashView))

  # The toolbar is HUD, not world: vanilla draws it in DrawHUD after the
  # lighting wash (Game1.cs:14217-14233 then the HUD), so the night shade
  # must not darken it. buildFarmScene skipped it above (showHud = false) and
  # it is emitted here, after the climate pass and the fishing line, at the
  # same cost as before (the same quads, just later).
  if s.world.festival.phase == fpInactive:
    let firstHotbarQuad = gView.quads.len
    gView.drawHotbar(s.world.state, s.screenWidth, s.screenHeight,
                     s.gameMenu.options.pinToolbar)
    for i in firstHotbarQuad ..< gView.quads.len:
      if count >= int(maxCommands):
        break
      emitSceneQuad(commands, count, gView.quads[i])
      inc count

  # Audio percentages are only sampled while the volume overlay is visible,
  # matching the old drawHud, which read them inside its volume branch.
  var masterPercent = 0
  var musicPercent = 0
  var sfxPercent = 0
  if s.volumeHudTicks > 0:
    masterPercent = int(float64(audioGetMasterVolume()) * 100.0 + 0.5)
    musicPercent = int(float64(audioGetMusicVolume()) * 100.0 + 0.5)
    sfxPercent = int(float64(audioGetSfxVolume()) * 100.0 + 0.5)
  let hudState = HudViewState(
    screenWidth: s.screenWidth, screenHeight: s.screenHeight,
    cursorsSlot: CursorsSlot,
    cursorsTexW: gView.bank[CursorsSlot].width,
    cursorsTexH: gView.bank[CursorsSlot].height,
    timeOfDay: gClock.timeOfDay,
    day: s.world.state.date.day,
    season: ord(s.world.state.date.season),
    money: s.world.state.farmer.money,
    stamina: s.world.state.farmer.stamina,
    # Farmer.MaxStamina includes the active buff/equipment bonus (Farmer.cs:1842);
    # the bar must use the same cap the food code clamps to.
    maxStamina: s.world.state.farmer.effectiveMaxStamina(),
    health: s.world.state.farmer.health,
    maxHealth: s.world.state.farmer.maxHealth,
    inMine: gMineFloorActive,
    raining: s.world.state.isRaining,
    # updateWeatherIcon inputs (Game1.cs:9068-9099). Winter rain counts as
    # snow (skyFlagsFor does the same conversion), a wedding has no state in
    # this port yet, and a festival day is date-based like Utility.isFestivalDay.
    snowing: s.world.state.isSnowing or
      (s.world.state.date.season == Winter and s.world.state.isRaining),
    lightning: s.world.state.isLightning,
    debris: s.world.state.isDebrisWeather,
    greenRain: isGreenRainDay(s.world.state.date.day,
      s.world.state.date.season, s.world.state.date.year,
      s.world.state.uniqueIdForThisGame),
    wedding: false,
    festival: festivalOn(s.festivals, s.world.state.date).isSome,
    timePassing: shouldTimePass(),
    machinePrompt: s.machinePrompt,
    machineNoticeTicks: s.machineUx.noticeTicks,
    volumeHudTicks: s.volumeHudTicks,
    volumeMasterPercent: masterPercent,
    volumeMusicPercent: musicPercent,
    volumeSfxPercent: sfxPercent,
    cameraX: gView.cameraX, cameraY: gView.cameraY,
    trackerTargets: (if TrackerProfession in s.world.state.farmer.professions and
                        not locationDef(gLocation).interior:
      s.trackerTargets() else: @[]))
  # The festival screen has no HUD or hotbar (the map sheets occupy the slots
  # the item atlas would use). The exit confirmation below is the only chrome.
  # The cinema panel is a modal overlay too: its 820-wide panel would sit under
  # the clock/money column, so the HUD is skipped while it is open.
  # The screening hides the HUD like the vanilla event (Event.cs fade/viewport
  # commands), and the cinema panel is modal, so both suppress the clock row.
  if s.world.festival.phase == fpInactive and not s.cinemaMenu.open and
     s.cinemaScreening.phase == spIdle:
    count = int(drawHud(commands, cint(count), maxCommands, hudState, s.hudCache))
    let buffEntries = buffHudEntries(s.world.state.farmer.buffs)
    # BuffsIcons borrows overlay slot 12 only while no other owner needs it.
    # Rain/climate is the non-obvious one: it binds the same slot later in the
    # frame, so a raining HUD keeps the text fallback.
    let rainPass = s.world.state.isRaining or s.world.state.isLightning or
      s.world.state.isSnowing or s.world.state.isDebrisWeather or
      isGreenRainDay(s.world.state.date.day, s.world.state.date.season,
                     s.world.state.date.year,
                     s.world.state.uniqueIdForThisGame)
    let buffPlan = planBuffIconSlot(
      menuOpen = s.gameMenu.open or s.shop.open or s.carpentry.open or
        s.animalShopMenu.open or s.animalShop.open or s.masteryMenu.open or
        s.craftOpen or s.cookPage.open or s.questLog.open or s.forge.open,
      shopOpen = s.shop.open,
      festival = s.world.festival.phase != fpInactive,
      titleScreen = false,
      rainPass = rainPass,
      cinemaOpen = s.cinemaMenu.open or s.cinemaScreening.phase != spIdle,
      slot = BuffIconsSlot,
      eventOpen = s.eventActive,
      dialogueOpen = gDialogueNpcIndex >= 0,
      seatOverlay = s.seatOverlayBound)
    var buffIconSlot = -1
    if buffPlan.useIcons and not s.buffIconAtlasMissing:
      if not s.buffIconAtlasBound:
        var tex = loadTexture(
          s.assetRoot & "/textures/TileSheets_BuffsIcons.rgba")
        if tex.width > 0 and tex.height > 0:
          gView.bank[BuffIconsSlot] = tex
          s.uploadTextureSlot(gView.bank, BuffIconsSlot)
          s.buffIconAtlasBound = true
        else:
          s.buffIconAtlasMissing = true
      if s.buffIconAtlasBound:
        buffIconSlot = BuffIconsSlot
    else:
      s.buffIconAtlasBound = false
    count = int(drawBuffHud(commands, cint(count), maxCommands,
      buffEntries, s.screenWidth, s.screenHeight,
      iconSlot = buffIconSlot,
      iconSheetWidth = (if buffIconSlot >= 0: gView.bank[buffIconSlot].width
                        else: 0),
      iconSheetHeight = (if buffIconSlot >= 0: gView.bank[buffIconSlot].height
                         else: 0)))
    count = int(drawMasteryHud(commands, cint(count), maxCommands,
      masteryState(s.world.state.farmer.playerStats), buffEntries.len,
      s.screenWidth, s.screenHeight))
  if gMineState.elevatorOpen:
    count = int(drawMineElevator(commands, cint(count), maxCommands,
                                 gMineState, s.screenWidth, s.screenHeight))
  if s.world.fishing.phase == fpMinigame:
    let uiW = uiScreenWidth(s.screenWidth)
    let uiH = uiScreenHeight(s.screenHeight)
    let liveView = FishingViewState(
      screenWidth: uiW, screenHeight: uiH,
      cursorsSlot: CursorsSlot,
      cursorsTexW: gView.bank[CursorsSlot].width,
      cursorsTexH: gView.bank[CursorsSlot].height,
      # The world camera keeps the farmer centred (same anchor the HUD uses).
      playerX: uiW div 2, playerY: uiH div 2,
      facing: s.world.state.farmer.facing,
      bobberInWater: s.world.fishing.bobberX >= 0,
      bobberX: s.world.fishing.bobberX * 64,
      bobberY: s.world.fishing.bobberY * 64,
      bar: s.world.fishing.bar)
    count = int(drawFishingBar(commands, cint(count), maxCommands, liveView))
  s.syncMenuChrome(s.shop.open or s.gameMenu.open or s.carpentry.open or
                   s.animalShopMenu.open or s.animalShop.open or
                   s.animalQuery.open or s.forge.open or s.grab.open)
  s.syncMapAtlas(s.gameMenu.open and s.gameMenu.tab == gmMap)
  s.syncSocialPortraits(s.gameMenu.open and s.gameMenu.tab == gmSocial)
  s.syncAnimalPageAtlas(s.gameMenu.open and s.gameMenu.tab == gmAnimals)
  s.syncMasteryAtlas(s.masteryMenu.open)
  if s.grab.open:
    count = int(s.drawItemGrabMenu(commands, cint(count), maxCommands))
  if s.shop.open:
    count = int(s.drawShop(commands, cint(count), maxCommands))
  if s.craftOpen:
    count = int(s.drawCraftMenu(commands, cint(count), maxCommands))
  if s.cookPage.open:
    count = int(s.drawCookingMenu(commands, cint(count), maxCommands))
  if gDialogueNpcIndex >= 0:
    # The dialogue modal sits above the HUD/shop chrome but below the fade so a
    # day-end or warp transition still washes it out cleanly.
    count = int(s.drawDialogueBox(commands, cint(count), maxCommands))
  if gSleepConfirmOpen:
    count = int(s.drawSleepConfirm(commands, cint(count), maxCommands))
  if s.question.open:
    count = int(s.drawQuestionPrompt(commands, cint(count), maxCommands))
  if s.pondQuery.open:
    count = int(s.drawPondQuery(commands, cint(count), maxCommands))
  if s.festivalPromptOpen:
    count = int(s.drawFestivalConfirm(commands, cint(count), maxCommands))
  if s.eventActive and s.eventVm.hasActiveOverlay():
    # Text above head / emote bubbles sit over the world but under the
    # dialogue box, the same layer order as Character.draw.
    var actorName = s.eventVm.textAboveHeadActor
    if actorName.len == 0:
      actorName = s.eventVm.emoteActor
    var actorX = int(s.world.state.farmer.positionX) - gView.cameraX
    var actorY = int(s.world.state.farmer.positionY) - gView.cameraY
    let actorIndex = s.eventVm.findActor(actorName)
    if actorIndex >= 0:
      actorX = int(s.eventVm.actors[actorIndex].px) - gView.cameraX
      actorY = int(s.eventVm.actors[actorIndex].py) - gView.cameraY
    let shake = s.eventVm.shakeOffset()
    count = int(eventOverlayCmds(commands, cint(count), maxCommands,
      EventOverlayView(actorX: actorX, actorY: actorY,
                       textAboveHead: s.eventVm.textAboveHeadText,
                       emoteId: s.eventVm.emoteId,
                       shakeX: shake.x, shakeY: shake.y)))
  if s.eventLine.len > 0:
    count = int(s.drawEventDialogue(commands, cint(count), maxCommands))
  if gShippingOpen.open:
    count = int(s.drawShippingSummary(commands, cint(count), maxCommands))
  count = int(drawNotice(commands, cint(count), maxCommands,
                         s.status, s.world.notice, s.screenWidth, s.screenHeight))
  if s.levelUp.open:
    count = int(drawLevelUp(commands, cint(count), maxCommands,
                            s.buildLevelUpView()))
  if s.gameMenu.open:
    # The GameMenu is the topmost opaque screen; draw it after the notice so a
    # stale world message cannot bleed through the cream panel.
    count = int(s.drawGameMenu(commands, cint(count), maxCommands))
  if s.questLog.open:
    # Same topmost layer as the GameMenu; the two never open together.
    count = int(s.drawQuestLogPanel(commands, cint(count), maxCommands))
  if s.cinemaMenu.open:
    count = int(s.drawCinemaPanel(commands, cint(count), maxCommands))
  if s.museumMenu.open:
    count = int(s.drawMuseumPanel(commands, cint(count), maxCommands))
  if s.masteryMenu.open:
    count = int(s.drawMasteryPanel(commands, cint(count), maxCommands))
  if s.letterView.open:
    # Mailbox letter viewer, above the journal like LetterViewerMenu.
    count = int(letter_render.drawLetterView(commands, cint(count), maxCommands,
      letter_render.LetterView(
        screenWidth: s.screenWidth, screenHeight: s.screenHeight,
        title: s.letterView.title,
        lines: letter_ui.currentPage(s.letterView),
        page: s.letterView.page, pageCount: s.letterView.pageCount,
        cursorsSlot: CursorsSlot,
        cursorsTexW: gView.bank[CursorsSlot].width,
        cursorsTexH: gView.bank[CursorsSlot].height)))
  if s.billboard.open:
    # Town bulletin board, above the world like the other panels.
    count = int(billboard_view.drawBillboard(commands, cint(count),
      maxCommands, s.billboardView()))
  if s.carpentry.open or s.animalShopMenu.open or s.animalShop.open or
     s.animalQuery.open:
    count = int(s.drawCarpenterOverlay(commands, cint(count), maxCommands))
  if s.forge.open:
    count = int(s.drawForgeOverlay(commands, cint(count), maxCommands))
  if s.creditsOpen:
    ## AboutMenu: dark backdrop, parchment panel, paged blocks. Text is laid
    ## out in 720p UI space, so the view gets UI-space screen dimensions and
    ## maps its fills/quads through ui_scale itself.
    var creditTextures: seq[CreditsTexture] = @[]
    if s.creditsArtBound and gView.bank[TitleSlot].width > 0:
      creditTextures.add CreditsTexture(
        name: "LooseSprites/yellowLettersLogo", slot: TitleSlot,
        width: gView.bank[TitleSlot].width,
        height: gView.bank[TitleSlot].height)
    if gView.bank[CursorsSlot].width > 0:
      creditTextures.add CreditsTexture(
        name: "LooseSprites/Cursors", slot: CursorsSlot,
        width: gView.bank[CursorsSlot].width,
        height: gView.bank[CursorsSlot].height)
    count = int(drawCredits(commands, cint(count), maxCommands,
      CreditsView(screenWidth: uiScreenWidth(s.screenWidth),
                  screenHeight: uiScreenHeight(s.screenHeight),
                  state: s.credits, textures: creditTextures,
                  version: "v1.6.15")))
  if gFade > 0:
    # Same explicit-cint discipline as drawHud/drawShop: the selective
    # std/tables import no longer guarantees implicit int->cint coercion here.
    count = int(uiBlend(commands,int(count),int(maxCommands), cint(0), cint(0),
                        cint(s.screenWidth), cint(s.screenHeight),
                        uint32(gFade) shl 24))
  cint(count)

# --- game boot ---------------------------------------------------------------

proc debugStartSkipsIntro*(debugStart: string): bool =
  ## A debug start that lands in the world (a location, a menu, a minigame or
  ## a cutscene) owns the pad from the first frame, so the splash/title must not
  ## run. The four title-submenu keys are the exception: they deliberately open
  ## TitleMenu's own menus instead.
  debugStart.len > 0 and
    debugStart notin ["customize", "newgameui", "loadgame", "loadmenu"]

proc initSession*(s: Session): bool =
  ## The game-boot half of sdv_init: save, content, maps, world, view, fonts.
  ## The host has already set the paths, the screen size and the platform
  ## services. Kept as one proc so both hosts boot through the same code.
  try:
    # Player preferences (UI scale, volumes, auto-run) live in the install
    # root next to the save. Load them before the first frame; a missing or
    # corrupt file keeps the compiled defaults.
    s.loadMenuOptions()
    platformLog("reading save")
    platformPump()
    # Multi-save layout: resume the last active slot when one exists. The
    # host still sets savePath to <root>/save.xml, which stays the legacy
    # fallback for installs that never migrated.
    if s.saveSlot == 0 and not s.explicitSavePath:
      let slots = listSaveSlots(s.installRoot)
      if slots.len > 0:
        let active = readActiveSlot(s.installRoot)
        s.saveSlot = if active in slots: active else: slots[0]
        s.savePath = slotSavePath(s.installRoot, s.saveSlot)
    platformLog("save read start")
    var saveXml = readTextFile(s.savePath)
    if saveXml.len == 0:
      # A packaged build has no writable save until the first launch. Adopt the
      # seed save shipped next to EBOOT.BIN so a fresh install boots instead of
      # exiting with "cannot read /app_home/save.xml"; later saves land in
      # s.savePath and the seed is never touched again.
      saveXml = readTextFile(s.defaultSavePath)
      if saveXml.len > 0:
        # Do not write here: the installed app home is not a save location on
        # hardware (writes can fail or block before the first frame). The seed
        # is adopted in memory; saving goes through the regular save action.
        platformLog("adopted save_default.xml in memory")
    if saveXml.len == 0:
      platformLog("save read end: 0 bytes")
      s.error = "cannot read " & s.savePath
      s.errorStage = 1
      return false
    platformLog(("save read end: " & $saveXml.len & " bytes").cstring)
    platformPump()
    s.saveDocument = loadSaveXml(saveXml)
    saveXml = ""            # free the 3.7 MB XML string; the DOM owns the state
    platformLog("save parsed")
    platformPump()
    platformLog(("known recipes: " & $s.saveDocument.state.farmer.knownRecipes.len).cstring)
    platformLog(("stats daysPlayed: " & $s.saveDocument.state.daysPlayed &
            " gameId: " & $s.saveDocument.state.uniqueIdForThisGame).cstring)
    platformLog(("farm litter loaded: " &
            $s.saveDocument.state.farm.objects.len).cstring)
    platformPump()
    # Data/Shops is deferred (10 MB of parsed tables on the PS3) and filled
    # by ensureShops the first time a shop menu opens.
    s.content = loadContent(s.assetRoot & "/data", lazyShops = true)
    # strings.json is only the curated subset (shop lines); strings_all.json
    # is the full dump (every asset's string table, e.g. Strings\Movies). Merge
    # them so [LocalizedText Asset\Path:Key] tokens from any data asset resolve
    # instead of leaking raw, with the curated subset winning on duplicates.
    # ~8.3k entries parsed from 580 KB; the table lives for the whole session.
    for key, value in loadStrings(s.assetRoot & "/data/strings_all.json"):
      if not s.content.strings.hasKey(key):
        s.content.strings[key] = value
    s.cooking = loadCookingData(s.assetRoot & "/data/cooking_recipes.json")
    # Data/WorldMap for the Map tab; optional, the page keeps its list
    # fallback when the dump is missing.
    s.worldMap = loadWorldMap(s.assetRoot & "/data/world_map.json",
                              s.content.strings)
    platformPump()
    # Progression content: optional Data/Bundles and Data/Quests dumps. Empty
    # tables simply disable the panel rows; nothing loads at boot that is not
    # already needed by the session (both files are tiny string tables).
    s.bundles = loadBundles(s.assetRoot & "/data/bundles.json")
    s.questEngine = initQuestEngine(
      loadQuestDefinitions(s.assetRoot & "/data/quests.json"))
    # Wave 6 progression content: special orders, TV listings and the
    # achievement definitions. All three are optional JSON dumps; a missing
    # file simply leaves its panel page empty.
    s.specialOrderDefs =
      loadSpecialOrders(s.assetRoot & "/data/special_orders.json")
    s.tvData = loadTvData(s.assetRoot & "/data/tv.json")
    s.achievementDefs =
      loadAchievementDefs(s.assetRoot & "/data/achievements.json")
    platformLog(("special orders loaded: " & $s.specialOrderDefs.len &
            ", tv channels: " & $(s.tvData.cooking.len + s.tvData.tips.len) &
            ", achievements: " & $s.achievementDefs.len).cstring)
    platformLog(("bundles loaded: " & $s.bundles.len & ", quests loaded: " &
            $s.questEngine.definitions.len).cstring)
    s.machineRules = machine_content.loadMachineRuleSet(
      s.assetRoot & "/data/machines.json")
    platformLog("content parsed")
    platformLog(("crafting recipes loaded: " & $s.content.craftingRecipes.len).cstring)
    platformLog(("cooking recipes loaded: " & $s.cooking.recipes.len).cstring)
    platformLog(("big craftables loaded: " & $s.content.bigCraftables.len).cstring)
    # Wave 2 social core: try loading real dialogue from dialogues.json first;
    # fall back to hand-authored placeholders when the asset dump has not been
    # run yet (or produced an empty table). Either way s.dialogues ends up as
    # Table[string, Table[string, string]] keyed by NPC name, shaped like
    # vanilla's Characters/Dialogue/<Name> payload (NPC.cs:438-472).
    let loadedDialogues = loadDialogues(s.assetRoot & "/data/dialogues.json")
    if loadedDialogues.len > 0:
      s.dialogues = loadedDialogues
      platformLog(("dialogues loaded: " & $loadedDialogues.len & " NPCs").cstring)
    else:
      # Hand-authored placeholders so Town still speaks before the dump runs.
      s.dialogues["Lewis"] = {
        "$neutral": "Morning, @. The valley looks peaceful today.||Hi there, %farm!||Welcome to the valley!",
        "Town_Mon": "The museum could use a new donation.$h",
        "Town_Tue": "My back ${hurts^aches}$ something fierce.",
        "Town_16_10": "Mind watching where you step near my office?$u"
      }.toTable
      s.dialogues["Pierre"] = {
        "$neutral": "Need any seeds today, @?||Our stock is fresh every morning.",
        "SeedShop_Mon": "Spring planting starts soon - parsnips are reliable."
      }.toTable
      s.dialogues["Marnie"] = {
        "$neutral": "Hello dear. The animals send their regards.",
        "Town_Wed": "If you find a duck wandering loose, bring her home."
      }.toTable
      platformLog("dialogues: using built-in placeholders")
    # Wave 3 weather seam: load the flat rainy payload. Optional like every
    # other dump artifact; an empty table disables the override entirely,
    # matching a missing Characters/Dialogue/rainy XNB in vanilla.
    s.rainyLines = loadRainyDialogue(s.assetRoot & "/data/rainy.json")
    platformLog(("rainy dialogue loaded: " & $s.rainyLines.len & " NPCs").cstring)
    s.engagementDialogue =
      dialogue_data.loadEngagementDialogue(s.assetRoot & "/data/engagement_dialogue.json")
    platformLog(("engagement dialogue loaded: " &
                 $s.engagementDialogue.len & " lines").cstring)
    # Wave 3 stochastic weather: Data/LocationContexts WeatherConditions table.
    # Optional like every other dump artifact; an empty table keeps the
    # anchor-only roll in sim/model.nim's applyWeatherForNewDay so a pre-dump
    # install still produces correct early-game skies. Once loaded, the
    # world's weatherReroll hook overrides that result with vanilla's
    # condition ladder (LocationWeather.cs:171-178).
    s.locationContexts = loadLocationContexts(s.assetRoot & "/data/location_contexts.json")
    var condTotal = 0
    for _, lc in s.locationContexts:
      inc condTotal, lc.conditions.len
    platformLog(("location contexts loaded: " & $s.locationContexts.len & " contexts, " &
            $condTotal & " conditions").cstring)
    # Wave 3 festivals + birthdays: the two tables feeding the short-circuits
    # that run BEFORE WeatherConditions in vanilla's daily roll
    # (LocationWeather.cs:158-170). Optional like every other dump artifact;
    # empty tables disable both gates without changing any other behavior,
    # which is why pre-dump installs still get correct early-game skies.
    s.festivals = loadFestivals(s.assetRoot & "/data/festivals.json")
    s.festivalDataset = loadFestivalData(s.assetRoot & "/data/festivals.json")
    # Movie theater tables (Data/Movies, Concessions, ConcessionTastes,
    # MoviesReactions). Optional like every dump artifact.
    s.cinemaData = loadCinemaData(s.assetRoot & "/data")
    platformLog(("cinema loaded: " & $s.cinemaData.movies.len & " movies, " &
            $s.cinemaData.concessions.len & " concessions").cstring)
    s.passiveFestivals = loadPassiveFestivals(s.assetRoot & "/data/passive_festivals.json")
    s.eventsData = loadEventsData(s.assetRoot & "/data/events.json")
    s.eventsLoaded = true
    platformLog(("festivals loaded: " & $s.festivals.len & " dates, " &
            $s.passiveFestivals.len & " passives, " &
            $s.eventsData.order.len & " event locations").cstring)
    gClock = newGameClock()

    let debugStart = readTextFile(s.installRoot & "/debug_start.txt").strip
    platformLog(("debug start " & debugStart).cstring)
    let debugShipping = debugStart == "shipping"
    let debugDoor = debugStart == "door"
    let debugTown = debugStart == "town"
    # Jump straight into the Feast of the Winter Star without waiting for the
    # calendar: Winter 25, 9:00, Town entrance. The festival then starts on the
    # first tick through the same path a normal festival day uses.
    let debugFestival = debugStart == "festival"
    let debugTownBridge = debugStart == "townbridge"
    let debugTownWater = debugStart == "townwater"
    let debugTownPierre = debugStart == "townpierre"
    let debugSeedShop = debugStart == "seedshop"
    let debugBusStop = debugStart == "busstop"
    let debugFarmGate = debugStart == "farmgate"
    let debugBusGate = debugStart == "busgate"
    let debugFarmHouse1 = debugStart == "farmhouse1"
    let debugFarmHouse2 = debugStart == "farmhouse2"
    # Generic debug entry: any row with debugStart accepts its debugKey
    # ("farmcave", "forest", ...) and spawns at its default spawn.
    let debugGeneric = locationForDebugName(debugStart)
    let debugCraftMenu = debugStart == "craftmenu"
    let debugCookingMenu = debugStart == "cooking"
    ## Movie theater smoke start: Town-Theater map + the cinema panel.
    let debugCinema = debugStart == "cinema"
    let forceFarm = debugStart == "farm" or debugShipping or debugDoor
    # Any debug start that lands in the world (a location, a menu, a minigame
    # or a cutscene) owns the pad from the first frame: skip the splash/title.
    # The four title-submenu keys are the exception because they deliberately
    # open TitleMenu's own menus below.
    if debugStartSkipsIntro(debugStart):
      s.introActive = false
    let savedLocation = locationFromName(
      s.saveDocument.summary.currentLocation)
    var startLocation = locationFarm
    if debugTown or debugTownBridge or debugTownWater or debugTownPierre or
       debugFestival or debugCinema:
      startLocation = locationTown
    elif debugSeedShop:
      startLocation = locationSeedShop
    elif debugBusStop:
      startLocation = locationBusStop
    elif debugFarmGate:
      startLocation = locationFarm
    elif debugBusGate:
      startLocation = locationBusStop
    elif debugFarmHouse1 or debugFarmHouse2:
      # FarmHouse.mapPath is "Maps\FarmHouse" plus the upgrade level
      # (FarmHouse.cs:1804). The house stays one logical location; the map
      # follows houseUpgradeLevel, so the debug keys only pick a level.
      startLocation = locationFarmHouse
      s.saveDocument.state.farmer.houseUpgradeLevel =
        if debugFarmHouse1: 1 else: 2
    elif debugGeneric.isSome:
      startLocation = debugGeneric.get
    elif not forceFarm and savedLocation.isSome:
      startLocation = savedLocation.get
    # Only the two maps the first frame needs are parsed at boot: the start
    # location and the Farm (day updates and farmMap always run against it).
    # ensureLocationMap loads every other row on first use instead of keeping
    # all ~22 maps resident from startup.
    ensureLocationMap(locationFarm)
    ensureLocationMap(startLocation,
      if startLocation == locationFarmHouse:
        s.saveDocument.state.farmer.houseUpgradeLevel
      else: -1)
    let startMap = mapFor(startLocation)
    let startX = int(s.saveDocument.state.farmer.positionX)
    let startY = int(s.saveDocument.state.farmer.positionY)
    let houseSpawnX =
      if s.saveDocument.state.farmer.lastSleepPointX > 0:
        s.saveDocument.state.farmer.lastSleepPointX * 64
      else: 9 * 64
    let houseSpawnY =
      if s.saveDocument.state.farmer.lastSleepPointY > 0:
        s.saveDocument.state.farmer.lastSleepPointY * 64
      else: 9 * 64
    let spawn =
      if debugFestival:
        # The set-up header puts the farmer at 12,54; spawn near the Town entry
        # so the temporary-map switch is the only teleport.
        safeSpawn(startMap, 12 * 64, 54 * 64, 0, 54 * 64)
      elif debugTown:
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
      elif debugFarmHouse1 or debugFarmHouse2:
        let entry = houseEntrySpawn(
          s.saveDocument.state.farmer.houseUpgradeLevel)
        safeSpawn(startMap, entry.x, entry.y, entry.x, entry.y)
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
    let uid = s.saveDocument.summary.uniqueIDForThisGame
    # Fold the two root IDs into one int32 deterministically. latestID is a
    # large signed value, so mask both sides to 32 bits before mixing. The
    # final reinterpretation uses a bit-level cast (not int32(...), which
    # raises RangeDefect above 0x7FFFFFFF) because newFarmWorld only needs a
    # stable non-zero seed, not a mathematically meaningful integer.
    let mixed = cast[uint32](uid) xor cast[uint32](s.saveDocument.summary.latestID)
    let rngSeed = if uid != 0:
        cast[int32](mixed)
      else:
        # Defensive fallback for legacy/unversioned test saves that lack the
        # root IDs: derive a stable non-zero seed from farmer name + date
        # instead of the old constant 12345.
        var h = 0'i32
        for ch in s.saveDocument.state.farmer.name:
          h = int32(h * 31 + ord(ch))
        int32(h) * 11'i32 + int32(s.saveDocument.state.date.day) *
            int32(s.saveDocument.state.date.year + 1)
    s.world = newFarmWorld(startMap, s.saveDocument.state, s.content, rngSeed)
    # Pan.getPanItems seeds its RNG with the saved TimesPanned stat
    # (Pan.cs:145-146). The stat lives in the generic <stats> table the port
    # already loads into playerStats; absent means a save that never panned.
    s.timesPanned =
      s.world.state.farmer.playerStats.getOrDefault("TimesPanned", 0)
    # Data/Fish: the full extracted table replaces the built-in MvpFish subset.
    s.world.fishing.fishTable = loadFishData(s.assetRoot & "/data")
    # Data/Locations, Data/WildTrees and Data/FloorsAndPaths: typed tables for
    # the fish/forage spawns, tree rules and floor/path metadata.
    s.worldData = loadWorldData(s.assetRoot & "/data")
    s.world.state.farm.wildTrees = s.worldData.wildTrees
    let farmRow = s.worldData.locations.locationDataFor("Farm_Standard")
    s.world.state.farm.forageSettings = LocationForageSettings(
      rules: s.worldData.locations.forageSpawnsFor("Farm_Standard"),
      maxSpawnedAtOnce: farmRow.maxSpawnedForageAtOnce,
      minDaily: farmRow.minDailyForageSpawn,
      maxDaily: farmRow.maxDailyForageSpawn)
    s.world.fishing.locationFish =
      fishSpawnsFor(s.worldData.locations, s.fishingLocationName())
    # Building.dayUpdate runs on every new day: construction and upgrade
    # countdowns, skipping festival/green-rain nights (Building.cs:1580-1598).
    # The weather flags are not resolved yet at this seam, so the handler
    # passes false; the countdown is still correct for ordinary nights.
    s.world.registerDayStartHandler(proc(world: FarmWorld) =
      let finished = world.state.advanceConstruction(
        false, false, world.state.date.year, s.content.buildings)
      if finished.len > 0:
        s.setStatus(finished.join(", ")))
    # AnimalHouse.DayUpdate (AnimalHouse.cs:186-193): every animal in every
    # Coop/Barn runs FarmAnimal.dayUpdate with its own CreateRandom stream
    # (FarmAnimal.cs:1009), then AutoFeed tops the troughs up from the silo.
    s.world.registerDayStartHandler(proc(world: FarmWorld) =
      s.loadFarmAnimals()
      var rows = initTable[string, AnimalData]()
      for id, row in s.farmAnimals:
        rows[id] = AnimalData(
          daysToMature: row.daysToMature, daysToProduce: row.daysToProduce,
          happinessDrain: row.happinessDrain,
          friendshipForFasterProduce: row.friendshipForFasterProduce,
          harvestType: (if row.harvestType == 1: htDropOvernight
                        else: htCollect),
          produceItemIds: row.produceItemIds,
          deluxeProduceItemIds: row.deluxeProduceItemIds,
          deluxeProduceMinimumFriendship: row.deluxeProduceMinimumFriendship,
          eggItemIds: row.eggItemIds, incubationTime: row.incubationTime)
      var siloHay = world.state.piecesOfHay
      for building in world.state.buildings.mitems:
        if building.animals.len == 0:
          continue
        discard building.dayUpdate(rows, world.state.daysPlayed, siloHay,
                                    professions =
                                      world.state.farmer.professions)
      world.state.piecesOfHay = siloHay)
    # FishPond.dayUpdate (FishPond.cs:613-664): produce, days-since-spawn,
    # population gates and water color, once per pond per day.
    s.world.registerDayStartHandler(proc(world: FarmWorld) =
      for building in world.state.buildings.mitems:
        if "Fish Pond" notin building.buildingType and
           "FishPond" notin building.buildingType:
          continue
        var pond = building.toPondState()
        if pond.fishCount <= 0:
          continue
        let data = pondDataFor(s.fishPondData, pond.fishType)
        if pond.maxOccupants == 0:
          pond.updateMaximumOccupancy(data)
        let ctx = PondContext(daysPlayed: uint32(world.state.daysPlayed),
                              uniqueIdForThisGame:
                                world.state.uniqueIdForThisGame,
                              tileX: building.tileX, tileY: building.tileY)
        discard pond.dayUpdate(data, ctx, fishPrice = 0)
        building.applyPondState(pond))
    # SlimeHutch.DayUpdate (SlimeHutch.cs:65-128): water drain, sprinkler
    # refill, slime balls, mating and next day's allowance. The interior map
    # supplies getRandomTile bounds/passability; Game1.random is world.rng.
    s.world.registerDayStartHandler(proc(world: FarmWorld) =
      var anyHutch = false
      for building in world.state.buildings:
        if building.indoorsName == "SlimeHutch" or
           building.buildingType.contains("Slime Hutch"):
          anyHutch = true
          break
      if not anyHutch:
        return
      ensureLocationMap(locationSlimeHutch)
      let interior = gMaps[locationSlimeHutch]
      var rng = world.rng
      for building in world.state.buildings.mitems:
        if building.indoorsName != "SlimeHutch" and
           not building.buildingType.contains("Slime Hutch"):
          continue
        var hutch = hutchFromBuilding(building)
        let pass = hutch.dayUpdate(rng, interior.width, interior.height,
          proc(x, y: int): bool =
            interior.isTileOnMap(x, y) and interior.isTilePassable(x, y) and
              y < 12,
          capacity = (if building.maxOccupants > 0: building.maxOccupants
                      else: 0))
        hutch.writeBack(building)
        for ball in hutch.slimeBalls:
          # GameLocation.objects is tile-keyed: a ball already on that tile
          # (loaded from the save) can never be duplicated.
          var occupied = false
          for existing in building.slimeBalls:
            if existing.x == ball.x and existing.y == ball.y:
              occupied = true
              break
          if not occupied:
            building.slimeBalls.add SlimeBall(x: ball.x, y: ball.y)
        hutch.slimeBalls.setLen(0)
        discard pass
      world.rng = rng)
    # Object.DayUpdate machine pass (Object.cs:1757-1771): DayUpdate-triggered
    # rules (Solar Panel, Statue Of Endless Fortune/Perfection, Bee House,
    # Mushroom Log, Coffee Maker) produce on a new day, consuming the shared
    # world stream exactly like the ten-minute pass.
    s.world.registerDayStartHandler(proc(world: FarmWorld) =
      var context = s.machineContext()
      context.rng = world.rng
      dayUpdateMachines(world.state.machines, s.machineRules, context)
      world.rng = context.rng)
    # Fence.minutesElapsed runs from GameLocation.passTimeForObjects every ten
    # minutes (GameLocation.cs:13661-13676): fences decay by minutes/1440 and
    # the Gold Clock stops it (Fence.cs:516-532).
    s.world.registerTenMinuteHandler(proc(world: FarmWorld) =
      discard world.state.farm.fenceMinutesElapsed(
        10, hasGoldenClock(world.state.buildings), gClock.timeOfDay)
      # Simple wandering while the farmer stands in a Coop/Barn interior. One
      # cardinal step per animal per ten minutes at most; the port has no path
      # animation, it only keeps the house from looking frozen.
      if not locationDef(gLocation).buildingInterior or
         s.animalBuilding < 0 or
         s.animalBuilding >= world.state.buildings.len:
        return
      var rng = createRandom(float(gClock.timeOfDay),
                             float(world.state.daysPlayed))
      discard world.state.buildings[s.animalBuilding].wanderAnimals(
        world.map.width, world.map.height,
        proc(tileX, tileY: int): bool = isTilePassable(world.map, tileX, tileY),
        rng, chance = 0.25))
    # GameLocation.performTenMinuteUpdate (GameLocation.cs:13661-13728):
    # the fish-splash block runs first on a per-tick Random
    # (Utility.CreateDaySaveRandom(timeOfDay, map width)), then the ore-pan
    # update reuses the SAME stream. GameLocation.performOrePanTenMinuteUpdate
    # (:13766-13793) rolls a pan point on open water next to land once the
    # Fish Tank bundle is done, and an existing point fades with 10% chance.
    s.world.registerTenMinuteHandler(proc(world: FarmWorld) =
      if locationDef(gLocation).interior:
        return
      var mapRng = createDaySaveRandom(uint32(world.state.daysPlayed),
        world.state.uniqueIdForThisGame, float(gClock.timeOfDay),
        float(world.map.width))
      # Fish splash point / fish frenzy (:13686-13728).
      let splashLocation = s.fishingLocationName()
      let splashResult = world.updateFishSplashPoint(mapRng,
        FishSplashContext(
          location: splashLocation,
          outdoors: true,
          isFarm: splashLocation == "Farm",
          farmType: ord(s.customize.farmType),
          festivalDay: festivalOn(s.festivals, world.state.date).isSome,
          fishCaughtCount: world.state.farmer.fishCaught.len,
          fishingLevel: world.state.farmer.fishingLevel,
          season: world.state.date.season,
          raining: world.state.isRaining))
      if splashResult.spawned:
        s.playSfx(sfxWater)
      let hasFishTank = world.state.farmer.mail.hasOrWillReceiveMail(
        "ccFishTank")
      let isOpenWater = proc(x, y: int): bool =
        world.map.isTileOnMap(x, y) and
        world.map.hasTileProperty("Back", x, y, "Water") and
        not world.map.hasTileProperty("Buildings", x, y, "Bridge")
      let distanceToLand = proc(x, y: int): int =
        for radius in 1 .. 4:
          for dx in -radius .. radius:
            for dy in -radius .. radius:
              if max(abs(dx), abs(dy)) != radius:
                continue
              let nx = x + dx
              let ny = y + dy
              if world.map.isTileOnMap(nx, ny) and
                 not world.map.hasTileProperty("Back", nx, ny, "Water"):
                return radius
        5
      let hasBuildings = proc(x, y: int): bool =
        world.map.hasTileProperty("Buildings", x, y, "Action")
      let rolled = performOrePanTenMinuteUpdate(
        hasFishTank, isBeach = false, current = s.orePanPoint,
        mapWidth = world.map.width, mapHeight = world.map.height,
        isOpenWater = isOpenWater, distanceToLand = distanceToLand,
        hasBuildings = hasBuildings, playerOnMap = true, rng = mapRng)
      if rolled.changed:
        s.orePanPoint = rolled.point
        if rolled.playSlosh:
          s.playSfx(sfxWater))
    # Mine progress lives in the save (lowest level, per-level MineInfo); the
    # host floor state is seeded from it here and written back in saveNow.
    loadMineProgress(s.world.state)
    # Day updates always run against the Farm location, even when the player
    # sleeps in the FarmHouse (interaction.sleep -> advanceToNextDay).
    s.world.farmMap = locations.mapFor(locationFarm)
    if debugFestival:
      # Winter 25 year 1 at the festival start time. The year stays 1 so the
      # base set-up (Town-Christmas) runs; the _y2 map is not staged.
      s.world.state.date = initGameDate(25, Winter, 1)
      gClock.timeOfDay = 900
    # Host clock layer: hand it the live world and the loaded data tables, and
    # wire the glue that stays in this file (save, music, status, the menus the
    # clock does not own). installWeatherReroll below uses clockEnv.
    clockEnv.world = s.world
    clockEnv.uniqueId = s.saveDocument.summary.uniqueIDForThisGame
    clockEnv.festivals = s.festivals
    clockEnv.passiveFestivals = s.passiveFestivals
    clockEnv.locationContexts = s.locationContexts
    clockEnv.npcTilePassable = proc(tx, ty: int): bool = s.npcTilePassable(tx, ty)
    clockEnv.npcTerrainBonus = proc(tx, ty: int): int = s.npcTerrainBonus(tx, ty)
    clockHooks.saveNow = proc() = s.saveNow()
    clockHooks.refreshMusic = proc() = s.refreshMusic()
    clockHooks.setStatus = proc(message: string) = s.setStatus(message)
    clockHooks.otherModalsOpen = proc(): bool =
      s.titleActive or s.shop.open or s.craftOpen or s.cookPage.open or
        s.gameMenu.open or s.minigame.open or s.forge.open or
        s.masteryMenu.open or machineUxBlocksTime(s.machineUx)
    installWeatherReroll()
    # Pass-out fee cap: LocationContexts.Default.MaxPassOutCost, now emitted by
    # the assetdump. A dump without it leaves none and passOut charges nothing.
    s.world.maxPassOutCost = s.locationContexts.getOrDefault("Default").maxPassOutCost
    platformLog("world built")
    # Vanilla ApplyWakeUpPosition (BedFurniture.cs): a FarmHouse resume places
    # the farmer on ShiftPositionForBed, not raw lastSleepPoint * 64. Reuse the
    # persisted bed and the same bedside predicate as sleep; a missing bed or
    # sleep point keeps the legacy spawn/fallback below.
    var finalX = spawn.x
    var finalY = spawn.y
    var finalFacing = -1
    if startLocation == locationFarmHouse:
      let wake = s.world.wakePositionForLastSleep
      if wake.isSome:
        finalX = wake.get.x
        finalY = wake.get.y
        finalFacing = wake.get.facing
    # Wave 2: allocate the NPC registry and spawn every Town-home character
    # resolved for today's season. The characters JSON ships with the staged
    # assets (tools/assetdump writes data/characters.json); a missing file is
    # not fatal - npcSpawnCharacters returns 0 and the world runs without NPCs,
    # matching the pre-Wave-2 behavior exactly.
    s.npcHandle = npcCreate()
    let ccMap =
      case communityCenterMap(s.world.state.communityCenter,
                              s.world.state.farmer.mail)
      of ccmJoja: "CommunityCenter_Joja"
      of ccmRefurbished: "CommunityCenter_Refurbished"
      of ccmRuins: "CommunityCenter_Ruins"
    npcSetCommunityCenterLocation(s.npcHandle, ccMap)
    # Day context BEFORE the first spawn: date/weather/location, mail, hearts
    # and the married set decide TryLoadSchedule's key and the Home row
    # (NPC.cs:5754-5920, :851-866). The clock refreshes it on every
    # ten-minute step afterwards.
    syncNpcContext(s.world, s.npcHandle, locationName(startLocation),
                   s.saveDocument.summary.uniqueIDForThisGame)
    let npcLive = npcSpawnCharacters(s.npcHandle,
      s.assetRoot & "/data/characters.json",
      ord(s.world.state.date.season))
    platformLog(("npcs spawned: " & $npcLive).cstring)
    # Host dialogue layer and the clock's NPC handle (created above).
    clockEnv.npcHandle = s.npcHandle
    dialogueEnv.world = s.world
    dialogueEnv.npcHandle = s.npcHandle
    dialogueEnv.dialogues = s.dialogues
    dialogueEnv.rainyLines = s.rainyLines
    dialogueEnv.engagement = s.engagementDialogue
    dialogueEnv.festivals = s.festivals
    dialogueEnv.strings = s.content.strings
    dialogueEnv.uniqueId = s.saveDocument.summary.uniqueIDForThisGame
    dialogueHooks.notice = proc(message: string) = s.showActionNotice(message)
    dialogueHooks.action = proc(action: string) =
      discard s.runDialogueAction(action)
    dialogueHooks.playEvent = proc(eventId: string; checkPreconditions,
                                   checkSeen: bool): bool =
      s.playDialogueEvent(eventId, checkPreconditions, checkSeen)
    # Portraits are only promised when the sheet is actually staged: the
    # wrapping width reserves the portrait column from this answer alone.
    dialogueHooks.portraitAsset = proc(candidates: seq[string]): string =
      ## First staged sheet wins: sim/dialogue.portraitCandidates puts
      ## `_Beach` before the plain portrait for island attire and an explicit
      ## event suffix alone otherwise (NPC.cs:1013-1040, Event.cs:2666-2689).
      for candidate in candidates:
        let stem = "Portraits_" & candidate
        if fileExists(s.assetRoot & "/textures/" & stem & ".rgba"):
          return stem
      ""
    # Wave 2 NPC collision hook. movement.isTilePassable consults this
    # predicate before letting the player step onto a tile; it reads the
    # module-global s.npcHandle at call time rather than capturing a snapshot,
    # because NpcHandle is a distinct int copied by value - a captured copy
    # taken before npcCreate() would stay frozen at -1 forever and no NPC
    # would ever block. Closing over the global keeps the hook valid across
    # respawnForSeason too. The sim layer still never imports npc_facade (and
    # therefore never pulls std/json + std/tables transitively through
    # content/npc); an empty registry returns false for every tile, matching
    # pre-Wave-2 behavior exactly.
    s.world.npcBlocker = proc(tx, ty: int): bool =
      npcBlocksTile(s.npcHandle, s.world.map.name, tx, ty)
    s.world.state.farmer.positionX = float32(finalX)
    s.world.state.farmer.positionY = float32(finalY)
    if finalFacing >= 0:
      s.world.state.farmer.facing = finalFacing
    elif debugShipping or debugDoor or debugTownPierre:
      s.world.state.farmer.facing = 0
    if debugTownPierre:
      gClock.timeOfDay = 900
    useLocation(s.world, startLocation, finalX, finalY, initial = true)
    if debugCinema:
      # Town-Theater is the Town variant with the theater built (same map
      # family as Town.json). It is loaded as a temporary map exactly like a
      # festival map, so gLocation stays Town and every Town system keeps
      # working. Spawn at the theater door (the Theater_Exit target is 95 51)
      # facing up; pressing use enters the real MovieTheater interior.
      let venuePath = s.assetRoot & "/maps/Town-Theater.json"
      if fileExists(venuePath):
        let venue = loadMap(venuePath)
        let spawn = safeSpawn(venue, 95 * 64, 52 * 64,
                              defaultSpawn(locationTown).x,
                              defaultSpawn(locationTown).y)
        useFestivalMap(s.world, venue, spawn.x, spawn.y)
        s.world.state.farmer.facing = 0
        s.cinemaVenueActive = true
        platformLog("cinema venue: Town-Theater")
      else:
        platformLog("cinema venue: Town-Theater map missing")
    platformLog("view built")
    if s.introActive:
      # The intro owns the first frames; load its atlas into the spare slot and
      # upload just that one. A missing dump leaves the white splash only.
      s.introShades = (s.saveDocument.summary.uniqueIDForThisGame and 1) == 1
      if bindIntroTexture(gView.bank, IntroSlot, s.assetRoot & "/textures/"):
        s.introBound = true
        s.uploadTextureSlot(gView.bank, IntroSlot)
        platformLog("intro atlas bound")
    if gView.error.len > 0:
      s.error = gView.error
      s.errorStage = 2
      return false
    platformLog("textures uploaded")
    # SpriteFont metrics and atlas pixels. The atlas itself is uploaded to the
    # shared font slot on the first text pass (beginText).
    let fontCount = loadFonts(s.assetRoot & "/textures", s.assetRoot & "/fonts")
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
    s.setStatus("Loaded " & locationName(startLocation))
    if debugCraftMenu:
      # RPCS3 smoke affordance: open the crafting page at boot so the recipe
      # list, ingredient detail and overlay draw path run without pad input.
      s.openCraftMenu()
      var readyCount = 0
      for ready in s.craftReady:
        if ready:
          inc readyCount
      platformLog(("craft menu built: " & $s.craftRecipes.len & " recipes, " &
              $readyCount & " craftable").cstring)
    if debugCookingMenu:
      # RPCS3 smoke affordance mirroring craftmenu: learn every loaded recipe
      # so the cooking list is usable before the kitchen map is staged, then
      # open the page at boot.
      for name in s.cooking.order:
        s.world.state.farmer.knownCookingRecipes.incl name
      s.openCookingMenu()
      platformLog(("cooking menu built: " & $s.cooking.recipes.len &
              " recipes").cstring)
    if debugStart in ["carpenter", "animalshop", "animalquery", "forge",
                      "geode", "dye", "tailor"]:
      # These overlays are pad-driven: skip the splash/title so the debug start
      # lands directly in the world with the menu open.
      s.introActive = false
    if debugStart == "carpenter":
      s.openCarpenterMenu()
      platformLog(("carpenter menu: " & $s.carpentry.entries.len &
              " entries").cstring)
    elif debugStart in ["forge", "geode", "dye", "tailor"]:
      let station = case debugStart
        of "forge": fskForge
        of "geode": fskGeode
        of "dye": fskDye
        else: fskTailor
      s.seedForgeDebug(station)
      s.openForgeStation(station)
      platformLog(("forge station: " & debugStart).cstring)
    elif debugStart == "animalshop":
      s.openAnimalShopMenu()
      platformLog(("animal shop: " & $s.animalShop.entries.len &
              " species").cstring)
    elif debugStart == "animalquery":
      for bi, building in s.world.state.buildings:
        if building.animals.len > 0:
          s.openAnimalQueryMenu(bi, 0)
          break
    if debugStart in ["slots", "calicojack", "darts", "target", "targetgame", "minecart", "prairiek", "wheelspin", "strength", "fairfishing"]:
      # Pad-driven full-screen games: skip the splash/title and open directly.
      s.introActive = false
      s.titleActive = false
      let kind = case debugStart
        of "slots": mgkSlots
        of "calicojack": mgkCalicoJack
        of "darts": mgkDarts
        of "minecart": mgkMineCart
        of "prairiek": mgkPrairieKing
        of "wheelspin": mgkWheelSpin
        of "strength": mgkStrength
        of "fairfishing": mgkFairFishing
        else: mgkTargetGame
      discard s.openMinigame(kind, 500)
      if kind in {mgkWheelSpin, mgkStrength, mgkFairFishing}:
        # The fair games pay in festival star tokens; seed both wallets so a
        # debug start is playable and the wheel can be bet on.
        s.minigame.tokens = 500
        s.eventVm.festivalScore = 500
      platformLog(("minigame: " & $kind).cstring)
    if debugStart in ["customize", "newgameui", "loadgame", "loadmenu"]:
      # Title submenu smoke affordance: skip splash/title entrance and open
      # CharacterCustomization or LoadGameMenu with the pad already live.
      s.introActive = false
      s.title.openTitle()
      s.title.skipTitleEntrance()
      s.titleActive = true
      s.titleBound = s.bindTitleAtlases()
      if debugStart in ["customize", "newgameui"]:
        s.customize.openNewGame()
        s.title.openTitleMode(tmCustomize)
      else:
        s.loadMenu.openLoadMenu(s.collectSaveSlots())
        s.title.openTitleMode(tmLoad)
      s.titleAmbient()
      platformLog("debug title submenu")
    if debugStart in ["introcutscene", "busintro", "grandpastory", "grandpa",
                      "boatjourney", "boattrip", "boat", "boatspring",
                      "boatsummer", "boatfall", "boatwinter"]:
      # Full-screen cutscenes: skip the splash/title and open directly. The
      # boat keys force a season so all four sheets can be exercised.
      s.introActive = false
      s.titleActive = false
      var kind = ckIntro
      var season = -1
      case debugStart
      of "grandpastory", "grandpa":
        kind = ckGrandpaStory
      of "boatjourney", "boattrip", "boat":
        kind = ckBoatJourney
      of "boatspring":
        kind = ckBoatJourney; season = 0
      of "boatsummer":
        kind = ckBoatJourney; season = 1
      of "boatfall":
        kind = ckBoatJourney; season = 2
      of "boatwinter":
        kind = ckBoatJourney; season = 3
      else:
        kind = ckIntro
      discard s.openCutscene(kind, season)
      platformLog(("cutscene: " & $kind).cstring)
    if debugStart in ["marucomet", "greentea"]:
      ## Event-driven scenes: start a one-command event so the custom script
      ## (MaruComet / GreenTea) runs through the normal event VM. The farm is
      ## already loaded by the generic debug entry above.
      let script =
        if debugStart == "marucomet":
          "none/0/farmer 5 5 2/cutscene marucomet/end"
        else:
          "none/0/farmer 5 5 2/cutscene greenTea/end"
      discard s.beginEventScript(script, "debug_" & debugStart)
      platformLog(("custom event: " & debugStart).cstring)
    # Everything the running game reads now lives in the typed state: drop
    # the parsed XML tree (tens of MB on a real 1.6 save) until the next save
    # rebuilds it. Small fixtures stay resident, so node-level tests are not
    # affected.
    discard s.saveDocument.releaseDom()
    return true
    true
  except CatchableError as error:
    s.error = "init: " & error.msg
    s.errorStage = 3
    false
  except Defect as error:
    ## OutOfMemoryDefect/IndexDefect abort the process when uncaught, which is
    ## exactly a black screen with no colour on hardware. Catch it so main.c
    ## can paint the stage instead.
    s.error = "defect: " & error.msg
    s.errorStage = 4
    false

# --- loading a save at runtime ----------------------------------------------
#
# initSession is the one boot path for both hosts; a Load Game or a newly
# created save reuses it instead of duplicating the world construction. The
# old runtime is dropped first so its document/world can be collected before
# the new one is built (peak memory stays close to one session).

proc resetTransientState(s: Session) =
  ## Drop per-save UI/event state before a different document is loaded.
  ## Without this, a new game started after playing another save kept the
  ## previous run's festival latch, event VM, held grab inventory and cached
  ## HUD/climate values. Everything reset here is rebuilt from the new save
  ## and its world on the next tick.
  s.eventActive = false
  s.eventIsFestival = false
  s.eventLine = ""
  s.eventChoices = @[]
  s.eventChoice = 0
  s.eventMusic = ""
  s.eventTempMapActive = false
  s.eventVm = default(EventVm)
  s.eventScanLocation = ""
  s.eventScanTime = 0
  s.eventsSeenSinceLastLocationChange.clear()
  s.festivalActors = @[]
  s.festivalMapLoaded = false
  s.festivalPromptOpen = false
  s.festivalPromptYes = false
  s.festivalLatch = ""
  s.animalBuilding = -1
  s.animalAtlasBound = false
  s.bobberBound = false
  s.mapAtlasBound = false
  s.mapAtlasKey = ""
  s.socialPortraitBound = false
  s.socialPortraitKey = ""
  s.animalPageAtlasBound = false
  s.rainAtlasBound = false
  s.menuChromeBound = false
  s.pendingAchievementNotices = @[]
  s.timesPanned = 0
  s.orePanPoint = none(tuple[x, y: int])
  s.grab = default(ItemGrabState)
  s.grabCrabPot = -1
  s.grabTitle = ""
  s.grabLoose = default(Inventory)
  s.levelUp = default(LevelUpState)
  s.machineUx = default(MachineUxState)
  s.machineFocus = -1
  s.machinePrompt = ""
  s.hudCache = default(HudClockCache)
  s.climate = default(ClimateState)
  s.climateQuads.setLen(0)
  s.familyWanderTicks = 0

proc loadSaveFromPath*(s: Session, path: string): bool =
  if path.len == 0 or not pathExists(path):
    return false
  s.resetTransientState()
  if int(s.npcHandle) != -1:
    npcDestroy(s.npcHandle)
    s.npcHandle = NpcHandle(-1)
  if s.cutscene.open:
    s.releaseCutsceneArt()
    closeCutscene(s.cutscene)
  s.gameMenu.open = false
  s.shop.open = false
  s.craftOpen = false
  s.cookPage.open = false
  s.forge.open = false
  s.minigame.open = false
  s.question.open = false
  s.shopConfirm = sckNone
  # Title sheets sit in the slots the world uploads next; drop them before
  # initSession rebinds the texture bank.
  s.releaseTitleAtlases()
  s.world = nil
  s.saveDocument = nil
  s.savePath = path
  s.explicitSavePath = true
  if s.saveSlot > 0:
    discard writeActiveSlot(s.installRoot, s.saveSlot)
  s.introActive = false
  s.titleActive = false
  s.titlePending = tpendNone
  s.titleFade = 0
  s.musicStarted = false
  s.initSession()

proc startNewGame*(s: Session): bool =
  ## CharacterCustomization -> a fresh slot -> GrandpaStory/Intro. Returns
  ## false (with a notice kept by the caller) when the slot or the write
  ## failed, so the form stays open instead of dropping the player into the
  ## seed world.
  # Preserve a pre-multi-save file as its own slot before the new game claims
  # one, so New Game never overwrites the only existing save.
  if s.saveSlot == 0 and pathExists(s.savePath) and not s.saveDocument.isNil:
    let summary = s.saveDocument.summary
    discard migrateLegacySave(s.installRoot, s.savePath, SaveSlotMeta(
      slot: 1, farmerName: summary.farmerName,
      farmName: s.world.state.farmer.farmName, season: summary.season,
      day: summary.dayOfMonth, year: summary.year, money: summary.money,
      gameVersion: PortGameVersion, uniqueId: summary.uniqueIDForThisGame))
  let slot = findFreeSlot(s.installRoot)
  if slot == 0:
    return false
  var templateXml = readTextFile(s.defaultSavePath)
  if templateXml.len == 0 and not s.saveDocument.isNil:
    templateXml = s.saveDocument.originalXml
  if templateXml.len == 0:
    return false
  var seed = s.customize.seedValue()
  if seed == 0:
    # AdvancedGameOptions.cs:201-224 allows an empty seed (vanilla rolls a
    # random one). The port derives it from the names instead so a host test
    # and a repeat of the same choices reproduce the save exactly.
    var h = 1'u64
    for ch in s.customize.name & "|" & s.customize.farmName:
      h = h * 131'u64 + uint64(ord(ch))
    seed = h
  let profile = NewGameProfile(
    farmerName: s.customize.name,
    farmName: s.customize.farmName,
    favoriteThing: s.customize.favorite,
    gender: (if s.customize.gender == 0: "Male" else: "Female"),
    farmType: ord(s.customize.farmType),
    petType: $s.customize.pet,
    petBreed: 0,
    difficultyModifier: s.customize.difficultyModifier(),
    seed: seed,
    skin: s.customize.skin,
    hair: s.customize.hair,
    shirt: -1,
    pants: -1)
  let xml = applyNewGameProfile(templateXml, profile)
  if not ensureSlotDir(s.installRoot, slot):
    return false
  let path = slotSavePath(s.installRoot, slot)
  if not writeTextFile(path, xml):
    return false
  s.saveSlot = slot
  discard writeSlotMeta(s.installRoot, slot, SaveSlotMeta(
    slot: slot, farmerName: profile.farmerName, farmName: profile.farmName,
    season: "spring", day: 1, year: 1, money: NewGameMoney,
    gameVersion: PortGameVersion, uniqueId: seed))
  discard writeActiveSlot(s.installRoot, slot)
  if not s.loadSaveFromPath(path):
    return false
  s.title.closeTitle()
  s.titleActive = false
  gFade = 255
  gFadeDirection = -1
  s.cutsceneChainIntro = true
  if not s.openCutscene(ckGrandpaStory):
    s.cutsceneChainIntro = false
  s.refreshMusic()
  true

# --- the tick routing ---------------------------------------------------------

proc tickSession*(s: Session, up, down, left, right, use, useHeld, prevSlot,
                   nextSlot, saveIt, advanceDay, warp, openCraft, menu,
                   craftTab, secondary, audioModifier: cint) =
  if s.world.isNil:
    return
  if s.bootOptionsPending:
    # First fixed step: the audio backend is up on both hosts now, so the
    # restored volumes survive audioBoot's defaults. The scale was already
    # loaded, this re-applies it together with the rest in one place.
    s.applyMenuOptions()
  if s.introActive:
    # The splash runs on the fixed step; Cross or Start ends it early
    # (TitleMenu.cs skip is a mouse click in vanilla, pad skip is a port
    # addition). L2+Cross pokes the logo instead (the vanilla easter egg).
    # The press is consumed here and never reaches the world.
    if use != 0:
      if audioModifier != 0:
        # Easter egg (TitleMenu.cs:912-945): L2+Cross pokes the logo instead of
        # skipping. The roll picks Duck, fishSlap or the 2% special.
        if not s.introRngReady:
          s.introRngReady = true
          s.introRng = initCompatRandom(int32(s.intro.elapsedMs * 7919 + 0x5D5A1))
        case s.intro.introPoke(s.introRng.nextDouble())
        of ipDuck:
          s.playSfx(sfxDuck)
        of ipFishSlap:
          s.playSfx(sfxFishSlap)
        of ipSpecial:
          s.playSfx(sfxMossCut)
        of ipNone:
          discard
      else:
        introSkip(s.intro)
    elif menu != 0:
      introSkip(s.intro)
    introStep(s.intro, int(FixedStepSeconds * 1000.0))
    # The logo ticks at 1.0/2.5/3.0 s; a skipped splash plays none of them.
    if s.intro.skipped:
      s.introClickIdx = 3
    while s.introClickIdx < 3 and
        s.intro.elapsedMs >= [1000, 2500, 3000][s.introClickIdx]:
      s.playSfx(sfxMouseClick)
      inc s.introClickIdx
    if introDone(s.intro):
      s.introActive = false
      platformLog("intro finished")
      if s.introBound:
        # Release the CPU-side atlas; the RSX slot stays allocated but is not
        # referenced by anything after this point.
        gView.bank[IntroSlot] = default(Texture)
        s.introBound = false
      # The title is the next screen; load its sheets now that the splash is
      # done and hand it the pad.
      if s.bindTitleAtlases():
        s.titleBound = true
        platformLog("title atlases bound")
      s.title.openTitle()
      s.titleActive = true
      s.titleMusicSwapped = false
      s.titleShownButtons = 0
      s.titleAmbient()
      platformLog("title screen")
    return
  inc s.tickCount
  if s.tickCount in [60, 120, 180, 240, 300, 360, 420, 480, 540, 600, 1200]:
    platformLog(("tick " & $s.tickCount).cstring)
  if not s.loggedFirstWorldTick:
    s.loggedFirstWorldTick = true
    platformLog("first world tick")
  if audioModifier != 0:
    s.volumeHudTicks = 180
    return
  if gFadeDirection != 0:
    advanceFade(s.world)
    return
  if warp != 0:
    if s.sittingSeat >= 0:
      s.standUp()
    switchLocation(s.world)
    advanceClockAndTickNpcs()
    return
  if s.creditsOpen:
    ## AboutMenu owns the pad while it is up: up/down page, cross or start
    ## closes (:128-198). The world is frozen underneath.
    if up != 0:
      discard moveCredits(s.credits, -1)
    elif down != 0:
      discard moveCredits(s.credits, 1)
    if menu != 0 or use != 0:
      s.closeCredits()
    return
  let fishingLocation = s.fishingLocationName()
  if s.world.fishingLocation != fishingLocation:
    s.world.fishingLocation = fishingLocation
    s.world.fishing.locationFish =
      fishSpawnsFor(s.worldData.locations, fishingLocation)
  s.world.timeOfDay = gClock.timeOfDay
  s.tick(up != 0, down != 0, left != 0, right != 0, use != 0, useHeld != 0,
       prevSlot != 0, nextSlot != 0, saveIt != 0, advanceDay != 0,
       openCraft != 0, menu != 0, craftTab != 0, secondary != 0)
  advanceClockAndTickNpcs()
  s.driveMusic()
  s.updateAmbient()
