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

import std/tables

import ../save_xml
import ../content/data
import ../render/hud_view
import ../sim/[festival, machines, music_director, npc_facade, rng, weather,
               world]
import ../ui/[game_menu, intro, shop_page, shop_session, title, ux_machine]

const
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
    ## Data/LocationContexts weather conditions (LocationWeather.cs:171-178).
    locationContexts*: Table[string, LocationContext]
    festivals*: seq[FestivalInfo]
    passiveFestivals*: Table[string, PassiveFestivalInfo]
    error*: string
    ## Init failure stage for hardware diagnosis: 1 = save unreadable,
    ## 2 = asset/view error, 3 = exception, 4 = Defect.
    errorStage*: int
    installRoot*: string
    assetRoot*: string
    savePath*: string
    defaultSavePath*: string
    status*: string
    statusTicks*: int
    noticeTicks*: int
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
    gameMenu*: GameMenuState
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
    ## Vanilla clock HUD cache (DayTimeMoneyBox).
    hudCache*: HudClockCache
    ## Last successfully uploaded dimensions per texture slot.
    uploadedW*: array[15, int]
    uploadedH*: array[15, int]
    menuChromeBound*: bool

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
    walkPhase: 1,
    autoRun: true,
    shopModifier: smOne,
    intro: initIntro(),
    introActive: true,
    title: initTitle(),
    machineFocus: -1)
