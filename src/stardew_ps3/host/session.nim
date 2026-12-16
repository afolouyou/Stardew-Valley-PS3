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

import bones_rhi
import ../save_xml
import ../content/[actions, data]
import ../host/[clock, dialogue, locations]
import ../render/[craft_view, dialogue_view, font, hud_view, menu_draw,
                  menu_view, shipping_view, shop_view, slots]
import ../sim/[calendar, crafting, festival, machines, music_director,
               npc_facade, rng, shop, weather, world]
import ../ui/[game_menu, intro, shipping_summary, shop_page, shop_session,
              sleep_prompt, title, ux_hints, ux_machine]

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

# --- draw layer -----------------------------------------------------------

proc drawShop*(s: Session, commands: ptr RhiCmd, count, maxCommands: cint): cint =
  drawShopPage(commands, count, maxCommands,
               shopPageView(s.shop, s.world, gView.bank, s.shopModifier,
                            s.screenWidth, s.screenHeight))

const
  CraftVisibleRows = craft_view.CraftVisibleRows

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
    if s.content.craftingRecipes.hasKey(name) and
       s.content.craftingRecipes[name].outputs.len > 0:
      let produced = s.content.craftingRecipes[name].outputs[0].count
      if produced > 1:
        label.add "  x" & $produced
    view.rows.add craft_view.CraftRowView(label: label, ready: s.craftReady[i])
  if s.craftCursor >= 0 and s.craftCursor < s.craftRecipes.len:
    let name = s.craftRecipes[s.craftCursor]
    if s.content.craftingRecipes.hasKey(name):
      view.detailTitle = "Ingredients: " & name
      for ing in s.content.craftingRecipes[name].ingredients:
        view.detailLines.add craft_view.CraftIngredientView(
          label: ingredientLabel(ing.itemId, s.content),
          owned: countMatching(s.world.state.farmer.inventory, ing.itemId,
                               s.content),
          count: ing.count)
  craft_view.drawCraftMenu(commands, count, maxCommands, view)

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
      notice: s.gameMenu.notice,
      noticeTicks: s.gameMenu.noticeTicks,
      inventory: inv,
      held: s.gameMenu.held,
      objects: menu_view.MenuIconTex(slot: ObjectsSlot, width: objects.width,
                                     height: objects.height),
      # Tab icons plus the InventoryPage info column (InventoryPage.cs:864-872).
      cursors: menu_view.MenuIconTex(slot: CursorsSlot,
        width: gView.bank[CursorsSlot].width,
        height: gView.bank[CursorsSlot].height),
      menuTiles: menu_view.MenuBoxAtlas(slot: MenuChromeSlot,
        width: gView.bank[MenuChromeSlot].width,
        height: gView.bank[MenuChromeSlot].height),
      playerName: s.world.state.farmer.name,
      farmName: s.world.state.farmer.farmName,
      money: s.world.state.farmer.money,
      dateText: seasonName(s.world.state.date.season) & " " &
                $s.world.state.date.day & ", Year " & $s.world.state.date.year))

proc drawDialogueBox*(s: Session, commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Host adapter: resolve the live dialogue state into the flat view. The
  ## typewriter progress, page split and wrapping stay in host/dialogue;
  ## render/dialogue_view owns the box geometry and emission.
  var speaker = ""
  if int(s.npcHandle) != -1 and gDialogueNpcIndex >= 0:
    speaker = npcName(s.npcHandle, gDialogueNpcIndex)
  dialogue_view.drawDialogueBox(commands, count, maxCommands,
    dialogue_view.DialogueView(
      screenWidth: s.screenWidth, screenHeight: s.screenHeight,
      speaker: speaker, lines: gDialoguePageLines,
      charsShown: gDialogueCharsShown, pageChars: gDialoguePageChars,
      pageIndex: gDialoguePageIndex, pageCount: gDialoguePages.len))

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
      rows: rows, pageIndex: pageIndex, pageCount: gShippingPages.len))

