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

proc setStatus(message: string) =
  gSession.status = message
  gSession.statusTicks = 180

proc playSfx(sfx: Sfx) =
  if sfx != sfxNone:
    audioPlayCue(sfx)

proc musicPlace(location: LocationKind): MusicPlace =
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

proc musicInput(): MusicInput =
  MusicInput(place: musicPlace(gLocation), season: gSession.world.state.date.season,
             timeOfDay: gClock.timeOfDay, raining: gSession.world.state.isRaining)

proc driveMusic() =
  ## One director update applied to the backend only where it changed: the
  ## cue on a track switch, the volume on each fade step. The L2/select volume
  ## chord keeps working because an idle director adopts the backend volume.
  if gSession.world.isNil:
    return
  let frame = updateMusicDirector(gSession.musicDirector, musicInput())
  if frame.track != gSession.musicPlaying:
    audioMusic(frame.track)
    gSession.musicPlaying = frame.track
  if gSession.musicDirector.phase == musicIdle and
     abs(audioGetMusicVolume() - gSession.musicBaseVolume) > 0.005:
    gSession.musicBaseVolume = audioGetMusicVolume()
  if gSession.musicDirector.level != gSession.musicAppliedLevel:
    audioSetMusicVolume(gSession.musicBaseVolume * frame.volume)
    gSession.musicAppliedLevel = gSession.musicDirector.level

proc refreshMusic() =
  if gSession.world.isNil:
    return
  if not gSession.musicStarted:
    gSession.musicStarted = true
    gSession.musicDirector = initMusicDirector(musicInput())
  driveMusic()

proc titleAmbient() =
  ## Opening loop while the valley rises. spring_day_ambient is the vanilla
  ## outdoor day loop; fall back to spring1 when the cue was not extracted.
  if fileExists(gSession.assetRoot & "/audio/music/spring_day_ambient.mp3"):
    audioMusic("spring_day_ambient")
  elif fileExists(gSession.assetRoot & "/audio/music/spring1.mp3"):
    audioMusic("spring1")

proc titleTheme() =
  ## The MainTheme takes over once the logo swipe ends (P1.4).
  if fileExists(gSession.assetRoot & "/audio/music/MainTheme.mp3"):
    audioMusic("MainTheme")

proc closeTitleToWorld() =
  ## P0.2: the title has faded to black; drop the atlases, resume the world at
  ## full black and let advanceFade fade it in.
  gSession.titleActive = false
  gSession.title.closeTitle()
  gView.bank[TitleSlot] = default(Texture)
  gView.bank[CloudsSlot] = default(Texture)
  gSession.titleBound = false
  gSession.titlePending = tpendNone
  gSession.titleFade = 0
  refreshMusic()
  gFade = 255
  gFadeDirection = -1

proc sdvMusicRefresh*() {.exportc: "sdv_music_refresh", cdecl.} =
  if not gSession.world.isNil:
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
  (if gSession.introActive: 1 else: 0)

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
    gSession.walkTicks = 0
    gSession.walkPhase = 1
    return
  inc gSession.walkTicks
  if gSession.walkTicks >= WalkFrameTicks:
    gSession.walkTicks = 0
    gSession.walkPhase = (gSession.walkPhase + 1) mod WalkPhaseFrames.len

proc updateFootsteps(oldX, oldY: float32) =
  ## Integrate actual movement instead of counting ticks.  The test harness
  ## sends repeated short arrow taps, so a tick-counted step would reset during
  ## each release gap even though the farmer is walking.
  gStepDistance += abs(gSession.world.state.farmer.positionX - oldX) +
                   abs(gSession.world.state.farmer.positionY - oldY)
  if gStepDistance >= 80.0'f32:
    gStepDistance = 0.0'f32
    # One completed walk step feeds Game1.stats.StepsTaken, the cumulative
    # component of tomorrow's weather seed (_newDayAfterFade, Game1.cs:7854).
    inc gSession.world.state.farmer.stepsTaken
    case gLocation
    of locationFarmHouse, locationSeedShop:
      playSfx(sfxWoodStep)
    of locationTown, locationFarmCave:
      playSfx(sfxStoneStep)
    else:
      playSfx(sfxGrassStep)


proc uploadTextureSlot(bank: var TextureBank, slot: int) =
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
    setStatus("texture slot " & $slot & " failed")
  elif slot == FontSlot or gSession.uploadedW[slot] != texture.width or
       gSession.uploadedH[slot] != texture.height:
    platformLog("texture slot " & $slot & " uploaded: " & $texture.width & "x" &
                $texture.height)
    gSession.uploadedW[slot] = texture.width
    gSession.uploadedH[slot] = texture.height

proc bindTitleAtlases(): bool =
  ## Load the painted title sheets once the splash is over: TitleButtons (sign
  ## and the four buttons) into slot 13 and Clouds into slot 12. Deferring them
  ## keeps the boot heap peak low. Cursors (slot 9) is already resident from
  ## the farm view. Returns false and leaves the title on its flat sky when a
  ## sheet is missing.
  gView.bank[TitleSlot] =
    loadTexture(gSession.assetRoot & "/textures/Minigames_TitleButtons.rgba")
  gView.bank[CloudsSlot] =
    loadTexture(gSession.assetRoot & "/textures/Minigames_Clouds.rgba")
  if gView.bank[TitleSlot].width <= 0 or gView.bank[CloudsSlot].width <= 0:
    return false
  uploadTextureSlot(gView.bank, TitleSlot)
  uploadTextureSlot(gView.bank, CloudsSlot)
  true

proc uploadTextureBank(bank: var TextureBank) =
  for slot in 0 ..< bank.len:
    bank.uploadTextureSlot(slot)


proc syncMenuChrome(wanted: bool) =
  ## Binds Maps/MenuTiles on the overlay slot while the GameMenu or the shop
  ## is open and releases it afterwards (RHI_CONTRACT §8.3 R2/R5), so the
  ## title/splash never inherit stale art and the slot is free when they run.
  if wanted and not gSession.menuChromeBound:
    gView.bank[MenuChromeSlot] =
      loadTexture(gSession.assetRoot & "/textures/Maps_MenuTiles.rgba")
    if gView.bank[MenuChromeSlot].width > 0:
      uploadTextureSlot(gView.bank, MenuChromeSlot)
      gSession.menuChromeBound = true
  elif not wanted and gSession.menuChromeBound:
    rhiClearTextureSlot(MenuChromeSlot)
    gView.bank[MenuChromeSlot] = default(Texture)
    gSession.menuChromeBound = false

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
  if gSession.saveDocument.isNil or gSession.world.isNil:
    return
  gSession.saveDocument.setGameState(gSession.world.state)
  # Hardware freeze probe: stamp the write so a suspend that invalidates the
  # app_home mount shows up as "saveNow start" with no matching end.
  platformLog("saveNow start")
  let xml = gSession.saveDocument.toXml()
  let saved = writeTextFile(gSession.savePath, xml)
  platformLog("saveNow end")
  if saved:
    # Bytes + path let the next session compare against the save on disk.
    platformLog("save ok: " & $xml.len & " bytes -> " & gSession.savePath)
    setStatus("Saved")
  else:
    # writeTextFile only returns a bool, so record the surrounding evidence:
    # the path, the expected size and what is left on disk.
    platformLog("save FAILED: " & gSession.savePath & " (" & $xml.len &
                " bytes expected; target " &
                (if pathExists(gSession.savePath): "exists" else: "missing") &
                ", temp file " &
                (if pathExists(gSession.savePath & ".tmp"): "left" else: "clean") & ")")
    setStatus("Save failed")

proc showActionNotice(message: string) =
  gSession.world.notice = message
  gSession.noticeTicks = 150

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

proc bindShopPortrait() =
  ## Portraits/<owner>.rgba into the shop portrait slot. The merchant column
  ## only draws when the panel anchor leaves room for it, but the slot is
  ## bound for as long as the shop is open and cleared when it closes (the
  ## title owns the same slot number and never draws with the shop).
  gView.bank[ShopPortraitSlot] = default(Texture)
  let owner = gSession.shop.ownerName
  if owner.len == 0:
    return
  gView.bank[ShopPortraitSlot] =
    loadTexture(gSession.assetRoot & "/textures/Portraits_" & owner & ".rgba")
  if gView.bank[ShopPortraitSlot].width > 0 and
     gView.bank[ShopPortraitSlot].height > 0:
    uploadTextureSlot(gView.bank, ShopPortraitSlot)

proc openShopMenu(shopId: string) =
  ## Utility.TryOpenShopMenu: resolve the Data/Shops row, rebuild stock from
  ## the current date/gold and take over input until the player backs out.
  if openShopSession(gSession.shop, shopId, gSession.world, gSession.content):
    bindShopPortrait()
    playSfx(sfxSelect)
  elif shopId.len == 0 or not gSession.content.shops.hasKey(shopId):
    showActionNotice("Unavailable: " & shopId)
  else:
    showActionNotice("Nothing in stock right now")

proc handleShopInput(up, down, left, right, use, prevSlot, nextSlot,
                     secondary, back: bool) =
  ## One shop tick through the shared page rules. prevSlot/nextSlot are the
  ## x5/x25 modifiers, secondary is Square (held stack), back is Circle.
  gSession.shopModifier = modifierFor(prevSlot, nextSlot)
  let event = tickShopSession(
    gSession.shop, gSession.world,
    ShopPageInput(up: up, down: down, left: left, right: right,
                  confirm: use, secondary: secondary, back: back),
    gSession.shopModifier)
  # The session owns the rules; the host owns the cue and the status line,
  # exactly like the manual overlay did before the unification.
  case event.kind
  of seBought:
    if event.isRecipe:
      playSfx(sfxSelect)
      setStatus("Learned recipe: " & event.itemName)
    else:
      playSfx(sfxCoin)
      setStatus("Bought " & $event.units & "x " & event.itemName)
  of seSold:
    playSfx(sfxCoin)
    setStatus("Sold " & $event.units & " item(s)")
  of seRefused:
    playSfx(sfxCancel)
    case event.outcome
    of purchaseNoMoney: setStatus("Not enough gold")
    of purchaseInventoryFull: setStatus("Inventory full")
    of purchaseOutOfStock: setStatus("Out of stock")
    of purchaseNotSellable: setStatus("Cannot buy this")
    of purchaseOk: setStatus("Nothing to sell")
  of seClosed:
    closeShopSession(gSession.shop)
    gView.bank[ShopPortraitSlot] = default(Texture)
  of seMoved, seCollected, seNone:
    discard

proc drawShop(commands: ptr RhiCmd, count, maxCommands: cint): cint =
  drawShopPage(commands, count, maxCommands,
               shopPageView(gSession.shop, gSession.world, gView.bank, gSession.shopModifier,
                            gSession.screenWidth, gSession.screenHeight))

const
  CraftVisibleRows = craft_view.CraftVisibleRows

proc clampCraftCursor() =
  ## Same window arithmetic as the shop list; the pure helper works on any
  ## (entriesLen, cursor, scroll, visibleRows) tuple.
  let clamped = shop_helpers.clampShopCursor(
    gSession.craftRecipes.len, gSession.craftCursor, gSession.craftScroll, CraftVisibleRows)
  gSession.craftCursor = clamped.cursor
  gSession.craftScroll = clamped.scroll

proc rebuildCraftList() =
  ## CraftingPage.GetRecipesToDisplay (CraftingPage.cs:110-123): walk
  ## Data/CraftingRecipes in data order and keep the keys present in
  ## Farmer.craftingRecipes. Readiness is cached per row because
  ## hasIngredients allocates a token table.
  gSession.craftRecipes.setLen(0)
  gSession.craftReady.setLen(0)
  for name in gSession.content.craftingRecipeOrder:
    if not gSession.world.state.farmer.knownRecipes.contains(name):
      continue
    if not gSession.content.craftingRecipes.hasKey(name):
      continue
    gSession.craftRecipes.add name
    gSession.craftReady.add hasIngredients(gSession.world.state.farmer.inventory,
                                   gSession.content.craftingRecipes[name], gSession.content)
  clampCraftCursor()

proc openCraftMenu() =
  rebuildCraftList()
  if gSession.craftRecipes.len == 0:
    showActionNotice("No crafting recipes learned")
    return
  gSession.craftOpen = true
  gSession.craftCursor = 0
  gSession.craftScroll = 0
  clampCraftCursor()
  playSfx(sfxSelect)

proc closeCraftMenu() =
  gSession.craftOpen = false
  playSfx(sfxCancel)

proc craftSelected() =
  ## CraftingPage.clickCraftingRecipe gamepad path (CraftingPage.cs:433-497):
  ## consume the ingredients, add the product straight to the inventory and
  ## play "coin". tryCraft stays atomic, so a full backpack refuses before
  ## anything is consumed (vanilla would hold the item on the cursor instead).
  let recipeName = gSession.craftRecipes[gSession.craftCursor]
  # Game1.random is the shared per-session stream on the PC (recreated each
  # morning, Game1.cs:7854-7865); the port's equivalent is the world stream.
  let (outcome, crafted) = tryCraft(gSession.world.state.farmer.inventory, recipeName,
                                    gSession.content.craftingRecipes, gSession.content,
                                    gSession.world.rng)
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
    dec gSession.craftCursor
    clampCraftCursor()
    playSfx(sfxSelect)
  elif down:
    inc gSession.craftCursor
    clampCraftCursor()
    playSfx(sfxSelect)
  if prevSlot:
    gSession.craftCursor -= CraftVisibleRows
    clampCraftCursor()
    playSfx(sfxSelect)
  elif nextSlot:
    gSession.craftCursor += CraftVisibleRows
    clampCraftCursor()
    playSfx(sfxSelect)
  if use:
    craftSelected()

proc drawCraftMenu(commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Host adapter: resolve the live crafting state into flat view values and
  ## let render/craft_view own the geometry and emission (same split as
  ## drawGameMenu -> menu_view). Readiness and ingredient ownership stay here
  ## because they are game rules, not presentation.
  var view = craft_view.CraftMenuView(
    screenWidth: gSession.screenWidth,
    screenHeight: gSession.screenHeight,
    title: "Crafting  (" & $gSession.craftRecipes.len & " recipes)",
    cursor: gSession.craftCursor,
    scroll: gSession.craftScroll,
    footer: flowHintText(flowCrafting))
  for i, name in gSession.craftRecipes:
    var label = name
    if gSession.content.craftingRecipes.hasKey(name) and
       gSession.content.craftingRecipes[name].outputs.len > 0:
      let produced = gSession.content.craftingRecipes[name].outputs[0].count
      if produced > 1:
        label.add "  x" & $produced
    view.rows.add craft_view.CraftRowView(label: label, ready: gSession.craftReady[i])
  if gSession.craftCursor >= 0 and gSession.craftCursor < gSession.craftRecipes.len:
    let name = gSession.craftRecipes[gSession.craftCursor]
    if gSession.content.craftingRecipes.hasKey(name):
      view.detailTitle = "Ingredients: " & name
      for ing in gSession.content.craftingRecipes[name].ingredients:
        view.detailLines.add craft_view.CraftIngredientView(
          label: ingredientLabel(ing.itemId, gSession.content),
          owned: countMatching(gSession.world.state.farmer.inventory, ing.itemId,
                               gSession.content),
          count: ing.count)
  craft_view.drawCraftMenu(commands, count, maxCommands, view)

proc drawGameMenu(commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Thin host adapter for the stage-3 refactor: hand the pure view the current
  ## menu state and the Objects atlas dimensions. All geometry and emission
  ## live in render/menu_view.
  let inv = gSession.world.state.farmer.inventory
  let objects = gView.bank[ObjectsSlot]
  menu_view.drawGameMenu(commands, count, maxCommands,
    menu_view.GameMenuView(
      open: gSession.gameMenu.open,
      screenWidth: gSession.screenWidth,
      screenHeight: gSession.screenHeight,
      tab: gSession.gameMenu.tab,
      selected: gSession.gameMenu.cursorClamp(inv),
      notice: gSession.gameMenu.notice,
      noticeTicks: gSession.gameMenu.noticeTicks,
      inventory: inv,
      held: gSession.gameMenu.held,
      objects: menu_view.MenuIconTex(slot: ObjectsSlot, width: objects.width,
                                     height: objects.height),
      # Tab icons plus the InventoryPage info column (InventoryPage.cs:864-872).
      cursors: menu_view.MenuIconTex(slot: CursorsSlot,
        width: gView.bank[CursorsSlot].width,
        height: gView.bank[CursorsSlot].height),
      menuTiles: menu_view.MenuBoxAtlas(slot: MenuChromeSlot,
        width: gView.bank[MenuChromeSlot].width,
        height: gView.bank[MenuChromeSlot].height),
      playerName: gSession.world.state.farmer.name,
      farmName: gSession.world.state.farmer.farmName,
      money: gSession.world.state.farmer.money,
      dateText: seasonName(gSession.world.state.date.season) & " " &
                $gSession.world.state.date.day & ", Year " & $gSession.world.state.date.year))

proc drawDialogueBox(commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Host adapter: resolve the live dialogue state into the flat view. The
  ## typewriter progress, page split and wrapping stay in host/dialogue;
  ## render/dialogue_view owns the box geometry and emission.
  var speaker = ""
  if int(gSession.npcHandle) != -1 and gDialogueNpcIndex >= 0:
    speaker = npcName(gSession.npcHandle, gDialogueNpcIndex)
  dialogue_view.drawDialogueBox(commands, count, maxCommands,
    dialogue_view.DialogueView(
      screenWidth: gSession.screenWidth, screenHeight: gSession.screenHeight,
      speaker: speaker, lines: gDialoguePageLines,
      charsShown: gDialogueCharsShown, pageChars: gDialoguePageChars,
      pageIndex: gDialoguePageIndex, pageCount: gDialoguePages.len))

proc drawSleepConfirm(commands: ptr RhiCmd, count, maxCommands: cint): cint =
  ## Minimal bed prompt. Vanilla routes the FarmHouse bed action through a
  ## QuestionDialogue with Yes/No responses (GameLocation.cs:3786); the port
  ## draws the same two choices over the map without the event/question engine.
  result = count
  let panelW = cint(460)
  let panelH = cint(190)
  let px = cint((gSession.screenWidth - int(panelW)) div 2)
  let py = cint((gSession.screenHeight - int(panelH)) div 2)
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
      screenWidth: gSession.screenWidth, screenHeight: gSession.screenHeight,
      rows: rows, pageIndex: pageIndex, pageCount: gShippingPages.len))

proc tryMapAction(): bool =
  ## GameLocation.checkAction resolves Buildings.Action on the tile in front
  ## of the farmer. Layer-tile properties take precedence over tilesheet
  ## properties, matching GameLocation's PickTile/doesTileHaveProperty path.
  let target = frontTile(int(gSession.world.state.farmer.positionX),
                         int(gSession.world.state.farmer.positionY),
                         gSession.world.facing)
  let value = gSession.world.map.effectiveTileProperty("Buildings", target.x,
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
    # HandleBuyAction first requires the customer side of the counter
    # (who.TilePoint.Y >= tileLocation.Y, GameLocation.cs:9905-9916): from
    # behind it does nothing.
    let standing = tileForStanding(int(gSession.world.state.farmer.positionX),
                                   int(gSession.world.state.farmer.positionY))
    if not shopActionAllowed(standing.y, target.y):
      return false
    openShopMenu(shopIdForLocation(ord(gLocation)))
    return true
  of mapActionUnsupported:
    showActionNotice("Unavailable: " & action.name)
    return true

proc tryTouchAction() =
  let standing = tileForStanding(int(gSession.world.state.farmer.positionX),
                                 int(gSession.world.state.farmer.positionY))
  if gLastTouchTileX < 0 or gLastTouchTileY < 0:
    gLastTouchTileX = standing.x
    gLastTouchTileY = standing.y
    let value = gSession.world.map.effectiveTileProperty("Back", standing.x,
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
  if not (tx >= 0 and ty >= 0 and tx < gSession.world.map.width and
          ty < gSession.world.map.height and
          gSession.world.map.tilePassableForNpcSchedule(tx, ty)):
    return false
  let warps = gWarps[gLocation]
  for warp in warps:
    if warp.sourceX == tx and warp.sourceY == ty:
      return false
  true

proc npcTerrainBonus(tx, ty: int): int =
  ## getPreferenceValueForTerrainType for the live map
  ## (PathFindController.cs:539-548): Stone -7, Wood -4, Dirt -2, Grass -1.
  gSession.world.map.scheduleTerrainBonus(tx, ty)

proc hydrateMachineHeld(index: int) =
  ## The sim's outputItem() intentionally carries only the local item id
  ## (sim/machines.outputItem); Data/Objects fields such as the name are applied
  ## by the caller, exactly like crops/shop/crafting do. Without this the
  ## prompt and the collected stack would show "(O)334" instead of "Copper Bar".
  if index < 0 or index >= gSession.world.state.machines.len:
    return
  if gSession.world.state.machines[index].heldObject.isNone:
    return
  var item = gSession.world.state.machines[index].heldObject.get
  if item.name.len > 0:
    return
  if gSession.content.objects.hasKey(item.itemId):
    item.applyObjectData(gSession.content.objects[item.itemId])
    gSession.world.state.machines[index].heldObject = some(item)

proc consumeSelectedItems(count: int) =
  if count <= 0:
    return
  let index = gSession.world.selectedSlot
  if index < 0 or index >= gSession.world.state.farmer.inventory.slots.len:
    return
  if gSession.world.state.farmer.inventory.slots[index].isNone:
    return
  var item = gSession.world.state.farmer.inventory.slots[index].get
  item.stack -= count
  if item.stack <= 0:
    gSession.world.state.farmer.inventory.slots[index] = none(ItemStack)
  else:
    gSession.world.state.farmer.inventory.slots[index] = some(item)

proc machineUxContext(index: int): MachineUxContext =
  hydrateMachineHeld(index)
  MachineUxContext(
    machine: gSession.world.state.machines[index],
    rules: gSession.machineRules,
    inventory: gSession.world.state.farmer.inventory,
    held: gSession.world.selectedItem,
    invalidMessage: "")

proc applyMachineUxEvent(index: int, event: MachineUxEvent): string =
  ## Apply a flow action to the sim. Returns a refusal notice from the
  ## canonical ui/ux_machine text mapping when a post-probe mutation fails
  ## (the flow already re-probed, so this is a stale-snapshot guard). ps3_main
  ## owns no machine strings; machineStatusNotice is the single source.
  result = ""
  if index < 0 or index >= gSession.world.state.machines.len:
    return
  case event.action
  of machineUxLoad:
    let held = gSession.world.selectedItem
    if held.isNone:
      return
    let load = loadIntoMachine(gSession.world.state.machines[index], held.get,
                               gSession.machineRules)
    if load.status == machineUseSuccess:
      consumeSelectedItems(event.itemCount)
    else:
      result = machineStatusNotice(load.status,
        requiredCount = event.itemCount,
        itemName = held.get.name,
        machineName = gSession.world.state.machines[index].name)
  of machineUxCollect:
    # Hydrate before moving the stack: collectMachineOutput copies heldObject
    # into the inventory verbatim.
    hydrateMachineHeld(index)
    let collected = collectMachineOutput(gSession.world.state.machines[index],
                                         gSession.world.state.farmer.inventory)
    if collected.status != machineUseSuccess:
      result = machineStatusNotice(collected.status,
        machineName = gSession.world.state.machines[index].name)
  of machineUxDismiss, machineUxNothing:
    discard

proc tickMachineInteraction(use, cancel: bool): bool =
  ## One sample of the pure ux_machine flow for the machine in front. Returns
  ## true when the press/modal was consumed and the caller must not fall
  ## through to tool use or the world. A passive prompt, processing timer and
  ## empty/no-held press return false so the tool path still runs.
  var index = -1
  if gLocation == locationFarm:
    let target = frontTile(int(gSession.world.state.farmer.positionX),
                           int(gSession.world.state.farmer.positionY), gSession.world.facing)
    index = gSession.world.state.machineIndexAt(target.x, target.y)
  if index != gSession.machineFocus:
    gSession.machineFocus = index
    machineUxDismiss(gSession.machineUx)
    if index >= 0:
      machineUxBegin(gSession.machineUx)
    gSession.machinePrompt = ""
  if index < 0:
    return false
  let confirmMode = gSession.machineUx.mode == machineUxConfirm
  let event = machineUxStep(gSession.machineUx, machineUxContext(index),
                            MachineUxInput(confirm: use,
                                           cancel: cancel and confirmMode))
  let actionNotice = applyMachineUxEvent(index, event)
  # The flow's notice and the stale-mutation fallback both come from
  # ui/ux_machine's machineStatusNotice; otherwise rebuild from the post-action
  # machine so a load/collect immediately shows the new state.
  gSession.machinePrompt =
    if actionNotice.len > 0: actionNotice
    elif event.notice.len > 0: event.notice
    else: machineUxPrompt(gSession.machineUx, machineUxContext(index))
  confirmMode or event.consumed

proc fishingLocationName(): string =
  ## Data/Locations name of the current map for the fish spot filter; empty
  ## indoors (no water there).
  case gLocation
  of locationFarm: "Farm"
  of locationTown: "Town"
  of locationBusStop: "BusStop"
  else: ""

proc tick(up, down, left, right, use, useHeld, prevSlot, nextSlot, saveIt,
          advanceDay, openCraft, menu, craftTab, secondary: bool) =
  # Menus navigate on press edges; the world keeps using the held state. The
  # previous state is updated before any early return so an open modal and the
  # world below it always see the same edge.
  let upPressed = up and not gSession.prevHeldUp
  let downPressed = down and not gSession.prevHeldDown
  let leftPressed = left and not gSession.prevHeldLeft
  let rightPressed = right and not gSession.prevHeldRight
  gSession.prevHeldUp = up
  gSession.prevHeldDown = down
  gSession.prevHeldLeft = left
  gSession.prevHeldRight = right

  if gSession.statusTicks > 0:
    dec gSession.statusTicks
    if gSession.statusTicks == 0:
      gSession.status = ""
  if gSession.noticeTicks > 0:
    dec gSession.noticeTicks
    if gSession.noticeTicks == 0:
      gSession.world.notice = ""
  if gSession.volumeHudTicks > 0:
    dec gSession.volumeHudTicks

  if gSession.titleActive:
    # Title screen owns the pad. The entrance runs on the fixed step (16 ms,
    # same truncation as the splash); Cross/Start during it skips to the
    # finished menu, exactly the vanilla click. Once ready, New/Co-op explain
    # that they are out of scope without closing; Load closes and hands the
    # frame to the world; Exit asks the C shim to quit through
    # sdv_exit_requested. Circle only skips the entrance; after that it is
    # consumed with no action (there is no previous screen). Time stays frozen
    # because shouldTimePass treats the title as an open modal.
    gSession.title.stepTitleEntrance(int(FixedStepSeconds * 1000.0))
    # P1.4: the ambient loop hands over to the MainTheme when the sign has
    # finished its swipe; the buttons are still popping at this point.
    if not gSession.titleMusicSwapped and gSession.title.entranceLogoSwipe() >= 1.0:
      gSession.titleMusicSwapped = true
      titleTheme()
    # Buttons pop one at a time; each new cell gets the vanilla gunshot.
    let shownButtons = int(gSession.title.entranceButtonsDX() * 4.0)
    if shownButtons > gSession.titleShownButtons:
      gSession.titleShownButtons = shownButtons
      playSfx(sfxGunshot)
    if not gSession.title.titleReady():
      # P1.1: Circle (craft/back) skips the entrance too; the press is eaten.
      if use or menu or openCraft:
        gSession.title.skipTitleEntrance()
      return
    if gSession.titlePending != tpendNone:
      # P0.2/P1.3: hold the pad while the screen darkens; act at full black.
      gSession.titleFade = min(255, gSession.titleFade +
        (if gSession.titlePending == tpendLoad: 17 else: 9))
      if gSession.titleFade >= 255:
        if gSession.titlePending == tpendLoad:
          closeTitleToWorld()
        else:
          gSession.exitRequested = true
      return
    let cursorBefore = gSession.title.cursor
    if upPressed or leftPressed:      # P1.2: L/R work like up/down.
      gSession.title.moveTitleCursor(-1)
    elif downPressed or rightPressed:
      gSession.title.moveTitleCursor(1)
    if gSession.title.cursor != cursorBefore:
      playSfx(sfxFootstep)
    if use or menu:
      case gSession.title.activate()
      of taNew, taCoop:
        gSession.world.notice = "Not available in this build"
        gSession.noticeTicks = 150
        playSfx(sfxCancel)
      of taLoad:
        gSession.titlePending = tpendLoad
        playSfx(sfxSelect)
      of taExit:
        playSfx(sfxBigSelect)
        gSession.titlePending = tpendExit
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

  if gSession.gameMenu.open:
    # The GameMenu owns the pad. Start (menu) and Circle both close it like
    # vanilla's B; Cross/face buttons stay inside the page.
    let menuInput = GameMenuInput(
      up: upPressed, down: downPressed, left: leftPressed, right: rightPressed,
      confirm: use, secondary: secondary,
      back: menu or openCraft,
      prevTab: prevSlot, nextTab: nextSlot)
    case gSession.gameMenu.handle(gSession.world.state.farmer.inventory, menuInput)
    of gmaClose:
      playSfx(sfxCancel)
    of gmaCloseBlocked:
      # The bag cannot take the held stack: say so inside the menu instead of
      # swallowing the press (vanilla keeps the page open with the item in
      # hand). The line lives in the menu state so drawGameMenu can show it.
      gSession.gameMenu.notice = MachineInventoryFullMessage
      gSession.gameMenu.noticeTicks = MachineNoticeTicks
      playSfx(sfxCancel)
    of gmaRequestExit:
      gSession.exitRequested = true
    of gmaChanged:
      playSfx(sfxToolSwap)
    of gmaNone:
      discard
    return

  if gSession.shop.open:
    # An open shop owns the pad. Triangle stays the debug hard-close; Circle is
    # the page's own back (drop the held stack, then close), so it goes through
    # the shared rules instead of closing blindly.
    if advanceDay:
      closeShopSession(gSession.shop)
      gView.bank[ShopPortraitSlot] = default(Texture)
      return
    handleShopInput(upPressed, downPressed, leftPressed, rightPressed, use,
                    prevSlot, nextSlot, saveIt, openCraft)
    advanceClockAndTickNpcs()
    return

  if gSession.craftOpen:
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
      gSession.world.state.clearShippingSummary()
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
      gSession.gameMenu.openMenu(gmInventory)
    playSfx(sfxSelect)
    return

  let oldSlot = gSession.world.selectedSlot
  if prevSlot:
    gSession.world.setSelectedSlot(gSession.world.selectedSlot - 1)
  if nextSlot:
    gSession.world.setSelectedSlot(gSession.world.selectedSlot + 1)
  if gSession.world.selectedSlot != oldSlot:
    playSfx(sfxToolSwap)

  if saveIt:
    saveNow()
  if advanceDay:
    let previousSeason = gSession.world.state.date.season
    # The weatherReroll hook installed at boot re-rolls tomorrow's forecast
    # through vanilla's declarative condition ladder inside advanceToNextDay
    # itself, consuming the same morning stream as Farm.DayUpdate
    # (Game1.cs:8359). Deterministic given (date, stepsTaken, uniqueID), so
    # saveNow below persists the corrected value and a reload mid-day reopens
    # under the same sky.
    # The debug path uses the live clock for the same
    # CalculateMinutesUntilMorning pass the normal sleep uses; it is coherent
    # because this button advances from whatever time the day is currently at.
    gSession.world.advanceToNextDay(calculateMinutesUntilMorning(gClock.timeOfDay))
    gClock.resetForNewDay()
    saveNow()
    setStatus("Advanced to " & seasonTitle(gSession.world.state.date))
    # B2: crossing a season without a warp must recompose the texture bank,
    # otherwise outdoor maps keep showing the old season's sheets until the
    # next door transition.
    if gSession.world.state.date.season != previousSeason and
       (gLocation == locationFarm or gLocation == locationBusStop or
        gLocation == locationTown):
      rebindSeasonalView(gSession.world, false)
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
    let dialogueTarget = frontTile(int(gSession.world.state.farmer.positionX),
                                   int(gSession.world.state.farmer.positionY),
                                   gSession.world.facing)
    let npcIndex = npcAtTile(gSession.npcHandle, gSession.world.map.name,
                             dialogueTarget.x, dialogueTarget.y)
    if npcIndex >= 0:
      # A gift for the villager in front owns the use button before the
      # conversation (NPC.tryToReceiveActiveObject, NPC.cs:2781-2786).
      # giveGiftToNpc returns false when there is nothing to give, so the
      # talk still happens for an empty hand or a refused reaction.
      if giveGiftToNpc(npcIndex):
        return
      talkToNpc(npcIndex)
      return
    # Nobody in front: clear the seam so a stale index from an earlier frame
    # cannot leak into the next tick's routing once DialogueBox lands.
    gDialogueNpcIndex = -1
    if tryMapAction():
      discard
    elif doorAhead(gSession.world):
      beginDoorWarp()
    elif gLocation == locationFarmHouse and gSession.world.canSleep():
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
      let previousNotice = gSession.world.notice
      action = gSession.world.step(PlayerInput(up: up, down: down, left: left,
                                       right: right, running: gSession.autoRun,
                                       use: true, useHeld: useHeld))
      if gSession.world.notice != previousNotice:
        gSession.noticeTicks = 150
    else:
      gSession.world.notice = "Nothing to use here"
      gSession.noticeTicks = 150
  else:
    let oldX = gSession.world.state.farmer.positionX
    let oldY = gSession.world.state.farmer.positionY
    action = gSession.world.step(PlayerInput(up: up, down: down, left: left,
                                     right: right, running: gSession.autoRun,
                                     useHeld: useHeld))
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
  of actionCast:
    playSfx(sfxWater)
  of actionBite:
    playSfx(sfxSelect)
  of actionHooked:
    playSfx(sfxBigSelect)
  of actionFishCaught:
    playSfx(sfxCoin)
  of actionFishEscaped:
    playSfx(sfxCancel)
  of actionBlocked, actionNone:
    discard

  # Map warps are edge- or tile-based. The player must release the direction
  # keys after a transition before the same edge can fire again.
  if not (up or down or left or right):
    gWarpArmed = true
  if gWarpArmed:
    tryTouchAction()
    discard tryMapWarp(gSession.world, PlayerInput(up: up, down: down, left: left,
                                          right: right, running: gSession.autoRun))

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
    installLocationHooks()
    installHostCallbacks()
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
    clockEnv.npcTilePassable = npcTilePassable
    clockEnv.npcTerrainBonus = npcTerrainBonus
    clockHooks.saveNow = proc() = saveNow()
    clockHooks.refreshMusic = proc() = refreshMusic()
    clockHooks.setStatus = proc(message: string) = setStatus(message)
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
    dialogueHooks.notice = proc(message: string) = showActionNotice(message)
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
        uploadTextureSlot(gView.bank, IntroSlot)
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
    setStatus("Loaded " & locationName(startLocation))
    if debugCraftMenu:
      # RPCS3 smoke affordance: open the crafting page at boot so the recipe
      # list, ingredient detail and overlay draw path run without pad input.
      openCraftMenu()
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
          playSfx(sfxDuck)
        of ipFishSlap:
          playSfx(sfxFishSlap)
        of ipSpecial:
          playSfx(sfxMossCut)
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
      playSfx(sfxMouseClick)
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
      if bindTitleAtlases():
        gSession.titleBound = true
        platformLog("title atlases bound")
      gSession.title.openTitle()
      gSession.titleActive = true
      gSession.titleMusicSwapped = false
      gSession.titleShownButtons = 0
      titleAmbient()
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
  gSession.world.fishingLocation = fishingLocationName()
  gSession.world.timeOfDay = gClock.timeOfDay
  tick(up != 0, down != 0, left != 0, right != 0, use != 0, useHeld != 0,
       prevSlot != 0, nextSlot != 0, saveIt != 0, advanceDay != 0,
       openCraft != 0, menu != 0, craftTab != 0, secondary != 0)
  advanceClockAndTickNpcs()
  driveMusic()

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
  syncMenuChrome(gSession.shop.open or gSession.gameMenu.open)
  if gSession.shop.open:
    count = int(drawShop(commands, cint(count), maxCommands))
  if gSession.craftOpen:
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
                         gSession.status, gSession.world.notice, gSession.screenWidth, gSession.screenHeight))
  if gSession.gameMenu.open:
    # The GameMenu is the topmost opaque screen; draw it after the notice so a
    # stale world message cannot bleed through the cream panel.
    count = int(drawGameMenu(commands, cint(count), maxCommands))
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
    saveNow()
  gView = default(FarmView)
  gSession.world = nil
  gSession.saveDocument = nil
