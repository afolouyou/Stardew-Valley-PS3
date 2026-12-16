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

import std/[options, sets, tables]
from std/private/oscommon import fileExists

import bones_rhi
import ../platform/[audio, services]
import ../save_xml
import ../content/[actions, data, map]
import ../host/[clock, dialogue, locations]
import ../render/[craft_view, dialogue_view, font, hud_view, intro_view,
                  menu_draw, menu_view, shipping_view, shop_view, slots,
                  texture, uv]
import ../sim/[calendar, collision, crafting, festival, items, machines,
               model, movement, music_director, npc_facade, rng, shop,
               weather,
               world]
import ../ui/[game_menu, intro, shipping_summary, shop_helpers, shop_page,
              shop_session, sleep_prompt, title, ux_hints, ux_machine]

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

# --- texture bank and title atlases -----------------------------------------

proc uploadTextureSlot*(s: Session, bank: var TextureBank, slot: int) =
  ## Uploads one slot and never fails silently: a real failure (art present but
  ## rejected) goes to the boot log with the slot, its dimensions and the RHI
  ## error. Unbound slots are normal and stay quiet.
  platformPump()
  if slot < 0 or slot >= bank.len:
    platformLog("texture slot " & $slot & " skipped: outside 0..14")
    return
  let texture = bank[slot]
  if texture.width <= 0 or texture.height <= 0:
    return
  let pixelCount = texture.width * texture.height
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
  elif slot == FontSlot or s.uploadedW[slot] != texture.width or
       s.uploadedH[slot] != texture.height:
    platformLog("texture slot " & $slot & " uploaded: " & $texture.width & "x" &
                $texture.height)
    s.uploadedW[slot] = texture.width
    s.uploadedH[slot] = texture.height

proc uploadTextureBank*(s: Session, bank: var TextureBank) =
  for slot in 0 ..< bank.len:
    s.uploadTextureSlot(bank, slot)


proc releaseTexturePixels*(s: Session, bank: var TextureBank) =
  ## RGBA pixels are only needed to upload. The renderer reads width/height
  ## from the bank afterwards, so dropping the CPU copy right after the upload
  ## returns ~12.7 MB at the peak of the boot on the 128 MiB PS3 heap.
  for slot in 0 ..< bank.len:
    if bank[slot].rgba.len > 0:
      bank[slot].rgba = @[]

proc syncMenuChrome*(s: Session, wanted: bool) =
  ## Binds Maps/MenuTiles on the overlay slot while the GameMenu or the shop
  ## is open and releases it afterwards (RHI_CONTRACT §8.3 R2/R5), so the
  ## title/splash never inherit stale art and the slot is free when they run.
  if wanted and not s.menuChromeBound:
    gView.bank[MenuChromeSlot] =
      loadTexture(s.assetRoot & "/textures/Maps_MenuTiles.rgba")
    if gView.bank[MenuChromeSlot].width > 0:
      s.uploadTextureSlot(gView.bank, MenuChromeSlot)
      s.menuChromeBound = true
  elif not wanted and s.menuChromeBound:
    rhiClearTextureSlot(MenuChromeSlot)
    gView.bank[MenuChromeSlot] = default(Texture)
    s.menuChromeBound = false

proc bindTitleAtlases*(s: Session): bool =
  ## Load the painted title sheets once the splash is over: TitleButtons (sign
  ## and the four buttons) into slot 13 and Clouds into slot 12. Deferring them
  ## keeps the boot heap peak low. Cursors (slot 9) is already resident from
  ## the farm view. Returns false and leaves the title on its flat sky when a
  ## sheet is missing.
  gView.bank[TitleSlot] =
    loadTexture(s.assetRoot & "/textures/Minigames_TitleButtons.rgba")
  gView.bank[CloudsSlot] =
    loadTexture(s.assetRoot & "/textures/Minigames_Clouds.rgba")
  if gView.bank[TitleSlot].width <= 0 or gView.bank[CloudsSlot].width <= 0:
    return false
  s.uploadTextureSlot(gView.bank, TitleSlot)
  s.uploadTextureSlot(gView.bank, CloudsSlot)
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
  # The mine lobby has no track yet; a non-outdoor place is silent, like the
  # farm cave, until the mine music is extracted and mapped.
  of locationMine: placeMine

proc musicInput*(s: Session): MusicInput =
  MusicInput(place: s.musicPlace(gLocation), season: s.world.state.date.season,
             timeOfDay: gClock.timeOfDay, raining: s.world.state.isRaining)

proc driveMusic*(s: Session) =
  ## One director update applied to the backend only where it changed: the
  ## cue on a track switch, the volume on each fade step. The L2/select volume
  ## chord keeps working because an idle director adopts the backend volume.
  if s.world.isNil:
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

# --- shop and crafting handlers ---------------------------------------------

proc playSfx*(s: Session, sfx: Sfx) =
  if sfx != sfxNone:
    audioPlayCue(sfx)

proc bindShopPortrait*(s: Session) =
  ## Portraits/<owner>.rgba into the shop portrait slot. The merchant column
  ## only draws when the panel anchor leaves room for it, but the slot is
  ## bound for as long as the shop is open and cleared when it closes (the
  ## title owns the same slot number and never draws with the shop).
  gView.bank[ShopPortraitSlot] = default(Texture)
  let owner = s.shop.ownerName
  if owner.len == 0:
    return
  gView.bank[ShopPortraitSlot] =
    loadTexture(s.assetRoot & "/textures/Portraits_" & owner & ".rgba")
  if gView.bank[ShopPortraitSlot].width > 0 and
     gView.bank[ShopPortraitSlot].height > 0:
    s.uploadTextureSlot(gView.bank, ShopPortraitSlot)

proc openShopMenu*(s: Session, shopId: string) =
  ## Utility.TryOpenShopMenu: resolve the Data/Shops row, rebuild stock from
  ## the current date/gold and take over input until the player backs out.
  if openShopSession(s.shop, shopId, s.world, s.content):
    s.bindShopPortrait()
    s.playSfx(sfxSelect)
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
    s.shopModifier)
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
  of seRefused:
    s.playSfx(sfxCancel)
    case event.outcome
    of purchaseNoMoney: s.setStatus("Not enough gold")
    of purchaseInventoryFull: s.setStatus("Inventory full")
    of purchaseOutOfStock: s.setStatus("Out of stock")
    of purchaseNotSellable: s.setStatus("Cannot buy this")
    of purchaseOk: s.setStatus("Nothing to sell")
  of seClosed:
    closeShopSession(s.shop)
    gView.bank[ShopPortraitSlot] = default(Texture)
  of seMoved, seCollected, seNone:
    discard

proc clampCraftCursor*(s: Session) =
  ## Same window arithmetic as the shop list; the pure helper works on any
  ## (entriesLen, cursor, scroll, visibleRows) tuple.
  let clamped = shop_helpers.clampShopCursor(
    s.craftRecipes.len, s.craftCursor, s.craftScroll, CraftVisibleRows)
  s.craftCursor = clamped.cursor
  s.craftScroll = clamped.scroll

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
                                   s.content.craftingRecipes[name], s.content)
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
                                    s.world.rng)
  case outcome
  of craftOk:
    s.playSfx(sfxCoin)
    s.setStatus("Crafted " & (if crafted.isSome: crafted.get.name else: recipeName))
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

proc tickCraftInput*(s: Session, up, down, use, prevSlot, nextSlot: bool) =
  ## D-pad moves the highlighted recipe, L1/R1 page by a window, Cross crafts.
  ## The clock keeps running underneath, matching an open vanilla CraftingPage.
  if up:
    dec s.craftCursor
    s.clampCraftCursor()
    s.playSfx(sfxSelect)
  elif down:
    inc s.craftCursor
    s.clampCraftCursor()
    s.playSfx(sfxSelect)
  if prevSlot:
    s.craftCursor -= CraftVisibleRows
    s.clampCraftCursor()
    s.playSfx(sfxSelect)
  elif nextSlot:
    s.craftCursor += CraftVisibleRows
    s.clampCraftCursor()
    s.playSfx(sfxSelect)
  if use:
    s.craftSelected()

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
    let load = loadIntoMachine(s.world.state.machines[index], held.get,
                               s.machineRules)
    if load.status == machineUseSuccess:
      s.consumeSelectedItems(event.itemCount)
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
                                         s.world.state.farmer.inventory)
    if collected.status != machineUseSuccess:
      result = machineStatusNotice(collected.status,
        machineName = s.world.state.machines[index].name)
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

proc tryMapAction*(s: Session, ): bool =
  ## GameLocation.checkAction resolves Buildings.Action on the tile in front
  ## of the farmer. Layer-tile properties take precedence over tilesheet
  ## properties, matching GameLocation's PickTile/doesTileHaveProperty path.
  let target = frontTile(int(s.world.state.farmer.positionX),
                         int(s.world.state.farmer.positionY),
                         movement.facing(s.world))
  let value = s.world.map.effectiveTileProperty("Buildings", target.x,
                                                target.y, "Action")
  let action = parseMapAction(value)
  case action.kind
  of mapActionNone:
    return false
  of mapActionWarp, mapActionLockedDoorWarp:
    if not action.isOpen(gClock.timeOfDay):
      s.showActionNotice("Closed: " & clockLabel(action.openTime) &
                       " - " & clockLabel(action.closeTime))
      return true
    let destination = locationFromName(action.targetName)
    if destination.isNone:
      s.showActionNotice("Unsupported destination: " & action.targetName)
      return true
    beginWarp(destination.get, action.targetX, action.targetY, sfxDoorClose)
    return true
  of mapActionOpenShop:
    # Utility.TryOpenShopMenu picks the Data/Shops row by location context; the
    # stock hint on the tile only distinguishes counters within one building.
    # HandleBuyAction first requires the customer side of the counter
    # (who.TilePoint.Y >= tileLocation.Y, GameLocation.cs:9905-9916): from
    # behind it does nothing.
    let standing = tileForStanding(int(s.world.state.farmer.positionX),
                                   int(s.world.state.farmer.positionY))
    if not shopActionAllowed(standing.y, target.y):
      return false
    s.openShopMenu(shopIdForLocation(ord(gLocation)))
    return true
  of mapActionUnsupported:
    s.showActionNotice("Unavailable: " & action.name)
    return true

proc tryTouchAction*(s: Session, ) =
  let standing = tileForStanding(int(s.world.state.farmer.positionX),
                                 int(s.world.state.farmer.positionY))
  if gLastTouchTileX < 0 or gLastTouchTileY < 0:
    gLastTouchTileX = standing.x
    gLastTouchTileY = standing.y
    let value = s.world.map.effectiveTileProperty("Back", standing.x,
                                                  standing.y, "TouchAction")
    let action = parseTouchAction(value)
    if action.kind == mapActionWarp:
      let destination = locationFromName(action.targetName)
      if destination.isSome:
        beginWarp(destination.get, action.targetX, action.targetY)
  elif gLastTouchTileX != standing.x or gLastTouchTileY != standing.y:
    gLastTouchTileX = -1
    gLastTouchTileY = -1

