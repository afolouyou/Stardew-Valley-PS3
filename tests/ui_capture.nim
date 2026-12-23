## UI capture harness: render each real screen through the null backend, turn
## the recorded command list into pixels with bones_rhi's reference
## rasterizer, and write PPM files for visual review.
##
##   nimble uicap                 # capture every screen + a 2x4 contact sheet
##                                 # into build/ui-capture/
##   ui_capture --diff a.ppm b.ppm # compare any two PPMs (exit 1 on any diff)
##   ui_capture --sheet out.ppm a.ppm b.ppm ...
##   ui_capture --assets DIR --out DIR
##   ui_capture --size 1920x1080  # same screens at another resolution
##   ui_capture --measure        # print landmark rects for the proportion gate
##
## Screens: title, HUD over the Farm, GameMenu (Inventory tab), crafting
## overlay, shop page, dialogue box and shipping summary. Each capture is
## 1280x720 by default; --size WxH switches resolution and applies the host's
## Auto policy (ui/ui_scale: 100%, vanilla's default, at every height).
##
## The captures are the game's own command streams (drawTitle, drawHud,
## drawGameMenu, drawCraftMenu, drawShopPage) against the real staged atlases,
## so what you see is what the console would submit, minus the world layer that
## only exists on device. Text uses the real UiFont when the assets are
## present; a clean checkout without assets falls back to a fixture font and
## a checker texture so the gate still runs.
##
## Dialogue and shipping summary are not captured: their drawing still lives
## in ps3_main (drawDialogueBox / drawShippingSummary), which is the console
## entry point and cannot be imported by a host test. They need a view
## extraction before this harness can see them.

import std/[options, os, sets, strutils]

import bones_rhi
import text

import ref_raster as oracle

import stardew_ps3/content/[data, map]
import stardew_ps3/render/[craft_view, dialogue_view, font, hud_view,
                           menu_draw, menu_layout, menu_view, scene,
                           shipping_view, texture, title_view]
import stardew_ps3/sim/[equipment, items, model, world]
import stardew_ps3/ui/[game_menu, hud, shipping_summary, ui_scale, ux_hints]

## Capture size. Runtime values (not consts) so --size can switch resolution;
## the default is the 720p reference the UI is authored in.
var
  ScreenW = 1280
  ScreenH = 720
  Measure = false   ## --measure: print the scene landmarks after each capture

const
  Clear = 0xFF000000'u32
  DefaultAssetDir = "build/ps3/run/assets"
  DefaultOutDir = "build/ui-capture"
  TitleButtonsSlot = 12    ## world slots 0..10, font 11, title 12/13, splash 14
  CloudsSlot = 13
  OverlaySlot = 12         ## 12/13/14 overlay pool: menu chrome on 12

type
  Image = object
    width, height: int
    pixels: seq[uint32]   ## 0xAARRGGBB, matching the oracle's framebuffer

  Capture = object
    assetDir: string
    hasAssets: bool
    textures: array[RhiTextureSlots, oracle.Texture]

# --- PPM I/O ---------------------------------------------------------------

proc writePpm(image: Image, path: string) =
  var data = "P6\n" & $image.width & " " & $image.height & "\n255\n"
  let header = data.len
  data.setLen(header + image.width * image.height * 3)
  var cursor = header
  for pixel in image.pixels:
    data[cursor] = char((pixel shr 16) and 0xFF)
    data[cursor + 1] = char((pixel shr 8) and 0xFF)
    data[cursor + 2] = char(pixel and 0xFF)
    cursor += 3
  writeFile(path, data)

proc nextToken(data: string, i: var int): string =
  while i < data.len:
    if data[i] in {' ', '\t', '\r', '\n'}:
      inc i
    elif data[i] == '#':
      while i < data.len and data[i] != '\n': inc i
    else:
      break
  let start = i
  while i < data.len and data[i] notin {' ', '\t', '\r', '\n'}:
    inc i
  data[start ..< i]

proc readPpm(path: string): Image =
  let data = readFile(path)
  var i = 0
  doAssert nextToken(data, i) == "P6", path & ": not a binary PPM (P6)"
  let width = parseInt(nextToken(data, i))
  let height = parseInt(nextToken(data, i))
  doAssert parseInt(nextToken(data, i)) == 255, path & ": only 8-bit PPM"
  # Exactly one whitespace byte separates the header from the raster.
  if i < data.len and data[i] == '\r': inc i
  if i < data.len and data[i] == '\n': inc i
  doAssert data.len >= i + width * height * 3,
    path & ": truncated raster (" & $(data.len - i) & " of " &
    $(width * height * 3) & " bytes)"
  result = Image(width: width, height: height,
                 pixels: newSeq[uint32](width * height))
  var cursor = i
  for p in 0 ..< result.pixels.len:
    result.pixels[p] = 0xFF000000'u32 or
      (uint32(data[cursor]) shl 16) or (uint32(data[cursor + 1]) shl 8) or
      uint32(data[cursor + 2])
    cursor += 3

proc channel(color: uint32, shift: int): int =
  int((color shr shift) and 0xFF) 

proc channelDiff(a, b: uint32): int =
  for shift in [16, 8, 0]:
    result = max(result, abs(channel(a, shift) - channel(b, shift)))

proc diffMode(pathA, pathB: string): int =
  ## Compare any two PPMs. Prints the differing pixel count, the largest
  ## per-channel deviation and the first divergent pixel with both colours.
  let a = readPpm(pathA)
  let b = readPpm(pathB)
  if a.width != b.width or a.height != b.height:
    echo "ui_capture diff: size mismatch ", a.width, "x", a.height, " vs ",
      b.width, "x", b.height
    return 1
  var differing = 0
  var worst = 0
  var first = -1
  for i in 0 ..< a.pixels.len:
    if a.pixels[i] != b.pixels[i]:
      inc differing
      if first < 0:
        first = i
      worst = max(worst, channelDiff(a.pixels[i], b.pixels[i]))
  let total = a.pixels.len
  echo "ui_capture diff: ", a.width, "x", a.height, " (", pathA, " vs ",
    pathB, ")"
  echo "  differing pixels: ", differing, " of ", total,
    (if total > 0: " (" & formatFloat(100.0 * float(differing) / float(total),
                                     ffDecimal, 3) & "%)" else: "")
  echo "  max channel diff: ", worst
  if first >= 0:
    let x = first mod a.width
    let y = first div a.width
    # PPM carries no alpha; print the RGB triple only.
    echo "  first diff at (", x, ", ", y, "): 0x",
      toHex(a.pixels[first] and 0x00FFFFFF'u32, 6), " vs 0x",
      toHex(b.pixels[first] and 0x00FFFFFF'u32, 6),
      " (diff ", channelDiff(a.pixels[first], b.pixels[first]), ")"
  if differing > 0 or worst > 0:
    return 1

proc scaleNearest(src: Image, width, height: int): Image =
  result = Image(width: width, height: height,
                 pixels: newSeq[uint32](width * height))
  for y in 0 ..< height:
    let sy = min(src.height - 1, y * src.height div height)
    for x in 0 ..< width:
      let sx = min(src.width - 1, x * src.width div width)
      result.pixels[y * width + x] = src.pixels[sy * src.width + sx]

proc sheetMode(outPath: string, inputs: seq[string]): int =
  ## 2x4 contact sheet: two columns, four rows, each cell the same 640x360
  ## (half of the 1280x720 capture) so the whole UI fits in one glance.
  const Columns = 2
  const Rows = 4
  const CellW = 640
  const CellH = 360
  let sheetW = Columns * CellW
  let sheetH = Rows * CellH
  var sheet = Image(width: sheetW, height: sheetH,
                    pixels: newSeq[uint32](sheetW * sheetH))
  for p in 0 ..< sheet.pixels.len:
    sheet.pixels[p] = 0xFF202020'u32
  for index, path in inputs:
    if index >= Columns * Rows:
      echo "ui_capture sheet: ignoring ", path, " (sheet holds ",
        $Columns, "x", $Rows, ")"
      break
    let image = readPpm(path)
    let cell = scaleNearest(image, CellW, CellH)
    let cx = (index mod Columns) * CellW
    let cy = (index div Columns) * CellH
    for y in 0 ..< CellH:
      for x in 0 ..< CellW:
        sheet.pixels[(cy + y) * sheetW + cx + x] = cell.pixels[y * CellW + x]
  sheet.writePpm(outPath)
  echo "ui_capture sheet: ", inputs.len, " screens -> ", outPath, " (",
    sheetW, "x", sheetH, ")"
  0

# --- capture plumbing ------------------------------------------------------

proc toOracle(tex: texture.Texture): oracle.Texture =
  ## SDVTEX1 stores RGBA8 bytes; the oracle samples 0xAARRGGBB words, the same
  ## buffer shape the RSX and Vulkan backends upload.
  if tex.width <= 0 or tex.height <= 0:
    return
  var words = newSeq[uint32](tex.width * tex.height)
  for i in 0 ..< words.len:
    let o = i * 4
    words[i] = (uint32(tex.rgba[o + 3]) shl 24) or
               (uint32(tex.rgba[o]) shl 16) or
               (uint32(tex.rgba[o + 1]) shl 8) or
               uint32(tex.rgba[o + 2])
  oracle.initTexture(tex.width, tex.height, words)

proc checker(width, height: int): oracle.Texture =
  var words = newSeq[uint32](width * height)
  for y in 0 ..< height:
    for x in 0 ..< width:
      let even = ((x div 8) + (y div 8)) mod 2 == 0
      words[y * width + x] =
        if even: 0xFF505050'u32 else: 0xFFA0A0A0'u32
  oracle.initTexture(width, height, words)

proc loadSlot(cap: var Capture, slot: int, name: string) =
  if cap.hasAssets:
    let tex = loadTexture(cap.assetDir & "/textures/" & name & ".rgba")
    if tex.width > 0:
      cap.textures[slot] = toOracle(tex)
      return
  cap.textures[slot] = checker(256, 256)

proc slotWidth(cap: Capture, slot: int): int =
  cap.textures[slot].width

proc slotHeight(cap: Capture, slot: int): int =
  cap.textures[slot].height

proc absorbBank(cap: var Capture, bank: TextureBank) =
  ## The world views load their own atlas set; mirror every bound slot into
  ## the oracle so the recorded quads sample the same pixels.
  for slot in 0 ..< bank.len:
    if bank[slot].width > 0:
      cap.textures[slot] = toOracle(bank[slot])

proc installFonts(cap: var Capture) =
  ## Real UiFont when the assets are staged, fixture 8x10 glyphs otherwise.
  ## beginText uploads the same atlas to FontSlot, so the oracle needs it too.
  if cap.hasAssets and loadFonts(cap.assetDir & "/textures",
                                 cap.assetDir & "/fonts") == 2:
    let tex = loadTexture(cap.assetDir & "/textures/Fonts_UiFont.rgba")
    cap.textures[FontSlot] = toOracle(tex)
    return
  var fixture = RhiFont(atlasSlot: FontSlot, atlasWidth: 128,
                        atlasHeight: 400, atlasY: 0, lineHeight: 12,
                        ascent: 10)
  for cp in 32 .. 126:
    fixture.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * 10),
      w: 8, h: 10, xOffset: 0, yOffset: 2, xAdvance: 8)
  var words = newSeq[uint32](128 * 400)
  for i in 0 ..< words.len:
    words[i] = 0xFFFFFFFF'u32
  installFont(fontSmall, fixture, texture.Texture(
    width: 128, height: 400, rgba: newSeq[uint8](128 * 400 * 4)))
  installFont(fontSprite, fixture, texture.Texture(
    width: 128, height: 400, rgba: newSeq[uint8](128 * 400 * 4)))
  cap.textures[FontSlot] = oracle.initTexture(128, 400, words)

proc record(draw: proc(buffer: ptr RhiCmd, maxCommands: cint): cint
                     {.closure.}): seq[RhiCmd] =
  ## One scene per fresh backend, so the recorded list is exactly this draw.
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let count = int(draw(addr buffer[0], cint(buffer.len)))
  doAssert count > 0, "scene emitted no commands"
  doAssert count <= RhiMaxCommands, "scene over the 8192 command FIFO"
  doAssert rhiDraw(addr buffer[0], count) == count
  let stats = rhiStats()
  doAssert stats.submitted == stats.drawn + stats.dropped
  doAssert stats.dropped == 0
  rhiRecordedCommands()

proc reportLandmarks(name: string, cmds: seq[RhiCmd]) =
  ## One machine-readable line per scene so the 720p/1080p proportion gate can
  ## compare the same element at both resolutions without pixel guessing:
  ##   panel  - largest blend rect (modal panels win on modal screens)
  ##   hotbar - largest blend rect in the lower half (the toolbar backdrop)
  ##   tab    - the selected GameMenu tab highlight (0x50FFFFFF, menu_view)
  ## Rect is x,y,w,h. The heuristics are deliberately dumb and identical at
  ## both resolutions, so the ratio is meaningful even when a scene has no
  ## "real" panel.
  var panel = (area: 0, x: 0, y: 0, w: 0, h: 0)
  var hotbar = (area: 0, x: 0, y: 0, w: 0, h: 0)
  var tab = (x: -1, y: -1, w: 0, h: 0)
  var sign = (area: 0, x: 0, y: 0, w: 0, h: 0)
  var bands = ""
  for c in cmds:
    let area = int(c.w) * int(c.h)
    if rhiKind(c.kind) == RhiKindBlendRect:
      if area > panel.area:
        panel = (area, int(c.x), int(c.y), int(c.w), int(c.h))
      if int(c.y) >= ScreenH div 2 and area > hotbar.area:
        hotbar = (area, int(c.x), int(c.y), int(c.w), int(c.h))
      if c.color == 0x70000000'u32:
        # The dim bands around the GameMenu panel. Their inner edges are the
        # panel rect, which is what the proportion gate compares.
        if bands.len > 0: bands.add ";"
        bands.add $c.x & "," & $c.y & "," & $c.w & "," & $c.h
    if rhiKind(c.kind) in [RhiKindTexturedQuad, RhiKindTexturedQuadUi,
        RhiKindTexturedQuadAlpha] and rhiCmdSlot(c.kind) == TitleButtonsSlot and
        area > sign.area:
      # Largest TitleButtons sprite: the title sign.
      sign = (area, int(c.x), int(c.y), int(c.w), int(c.h))
    if tab.x < 0 and rhiKind(c.kind) in [RhiKindTexturedQuad,
        RhiKindTexturedQuadUi, RhiKindTexturedQuadAlpha] and
        rhiCmdSlot(c.kind) == CursorsSlot and int(c.y) < ScreenH div 4:
      # First Cursors sprite in the top band: the GameMenu tab icons (one per
      # tab, 64x64 at 720p) or the HUD clock. Ignore the toolbar cursor sprite
      # down at the bottom of the world layer.
      tab = (int(c.x), int(c.y), int(c.w), int(c.h))
  echo "landmark ", name, " screen=", ScreenW, "x", ScreenH,
    " panel=", panel.x, ",", panel.y, ",", panel.w, ",", panel.h,
    " hotbar=", hotbar.x, ",", hotbar.y, ",", hotbar.w, ",", hotbar.h,
    " tab=", tab.x, ",", tab.y, ",", tab.w, ",", tab.h,
    " sign=", sign.x, ",", sign.y, ",", sign.w, ",", sign.h,
    " bands=", (if bands.len > 0: bands else: "-")

proc save(cap: Capture, name: string, cmds: seq[RhiCmd], outDir: string) =
  let fb = oracle.rasterize(cmds, cap.textures, ScreenW, ScreenH, Clear)
  var image = Image(width: fb.width, height: fb.height, pixels: fb.pixels)
  var colours = initHashSet[uint32]()
  for p in image.pixels:
    colours.incl(p)
  let path = outDir / (name & ".ppm")
  image.writePpm(path)
  if Measure:
    reportLandmarks(name, cmds)
  echo name, ": ", cmds.len, " commands, ", colours.len, " colours -> ", path
  # The coordinator's gate is > 30 colours per screen. Without the staged
  # assets the world backdrop is a flat colour, so a modal can legitimately
  # stay near ten tints; the real asset run is the one that must clear 30.
  let floor = if cap.hasAssets: 30 else: 5
  doAssert colours.len > floor, name & ": capture looks empty (" &
    $colours.len & " colours, expected > " & $floor & ")"

# --- the screens -----------------------------------------------------------

proc captureTitle(cap: var Capture, outDir: string) =
  let view = TitleView(
    screenWidth: ScreenW, screenHeight: ScreenH, selected: 0,
    titleButtons: TitleAtlas(slot: TitleButtonsSlot,
                             width: cap.slotWidth(TitleButtonsSlot),
                             height: cap.slotHeight(TitleButtonsSlot)),
    clouds: TitleAtlas(slot: CloudsSlot, width: cap.slotWidth(CloudsSlot),
                       height: cap.slotHeight(CloudsSlot)),
    cursors: TitleAtlas(slot: CursorsSlot, width: cap.slotWidth(CursorsSlot),
                        height: cap.slotHeight(CursorsSlot)),
    viewportY: -1000, logoSwipe: 1.0, buttonsDX: 1.0, ready: true,
    whiteAlpha: 0, cloudPhaseMs: 5000)
  let cmds = record(proc(buffer: ptr RhiCmd, maxCommands: cint): cint =
    drawTitle(buffer, 0, maxCommands, view))
  cap.save("title", cmds, outDir)

proc hudState(): HudViewState =
  HudViewState(
    screenWidth: ScreenW, screenHeight: ScreenH,
    cursorsSlot: CursorsSlot,
    cursorsTexW: 704, cursorsTexH: 2256,
    timeOfDay: 610, day: 8, season: 0, money: 500,
    stamina: 180, maxStamina: 270, raining: false,
    timePassing: true, machinePrompt: "", machineNoticeTicks: 0,
    volumeHudTicks: 0)

# The Farm world is loaded once and reused as the backdrop of every screen:
# on device the modals always sit over the map, and reviewing them over a flat
# black panel hides contrast problems. Built lazily so --diff/--sheet and a
# checkout without assets never pay for it.
var gWorldBuilt = false
var gWorldGame: FarmWorld
var gWorldView: FarmView

proc ensureWorld(cap: var Capture) =
  if gWorldBuilt or not cap.hasAssets or
     not fileExists(cap.assetDir & "/maps/Farm.json"):
    return
  let farmMap = loadMap(cap.assetDir & "/maps/Farm.json")
  let content = loadContent(cap.assetDir & "/data")
  var state = initGameSave()
  state.farmer.positionX = 64 * 64
  state.farmer.positionY = 16 * 64
  state.farmer.inventory.slots[0] =
    some(initItemStack("Object", "24", stack = 5))
  gWorldGame = newFarmWorld(farmMap, state, content, 13)
  gWorldView = loadFarmView(cap.assetDir, farmMap, farmer = state.farmer,
                            season = "spring")
  cap.absorbBank(gWorldView.bank)
  gWorldBuilt = true

proc emitWorld(cap: var Capture, buffer: ptr RhiCmd,
               maxCommands: cint): int =
  ## Backdrop commands of the Farm scene; 0 when no assets are available.
  ensureWorld(cap)
  if not gWorldBuilt:
    return 0
  gWorldView.buildFarmScene(gWorldGame, ScreenW, ScreenH,
                            showFarmFeatures = true, showBuildings = true,
                            showFurniture = false)
  for quad in gWorldView.quads:
    if result >= int(maxCommands): break
    emitSceneQuad(buffer, result, quad)
    inc result

proc drawOverWorld(cap: var Capture, name: string, outDir: string,
                   modal: proc(buffer: ptr RhiCmd, count,
                               maxCommands: cint): cint {.closure.}) =
  ## World first, then the modal on the same command buffer, exactly like the
  ## console submission order (map, then the overlay, then the HUD/fade).
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  var n = emitWorld(cap, addr buffer[0], cint(buffer.len))
  n = int(modal(addr buffer[0], cint(n), cint(buffer.len)))
  var cmds = newSeq[RhiCmd](n)
  for i in 0 ..< n: cmds[i] = buffer[i]
  cap.save(name, cmds, outDir)

proc captureHudWorld(cap: var Capture, outDir: string) =
  ## The Farm behind the HUD: the world backdrop plus the HUD pass.
  if not cap.hasAssets:
    echo "hud-world: no assets, drawing the HUD over a flat backdrop"
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  var n = emitWorld(cap, addr buffer[0], cint(buffer.len))
  var cache = HudClockCache()
  n = int(drawHud(addr buffer[0], cint(n), cint(buffer.len), hudState(),
                  cache))
  var cmds = newSeq[RhiCmd](n)
  for i in 0 ..< n: cmds[i] = buffer[i]
  cap.save("hud-world", cmds, outDir)

proc captureGameMenu(cap: var Capture, outDir: string) =
  ensureWorld(cap)
  var inv = initInventory(36)
  inv.slots[0] = some(initItemStack("Object", "24", stack = 3))
  inv.slots[1] = some(initItemStack("Object", "16", stack = 12))
  var equipment = initEquipmentState()
  equipment.setEquipped(slotHat, some(initItemStack("Hat", "4", 1)))
  equipment.setEquipped(slotLeftRing,
                        some(initItemStack("Object", "527", 1)))
  equipment.setEquipped(slotBoots, some(initItemStack("Boots", "508", 1)))
  # The vanilla chrome box: MenuTiles in the overlay slot the game uses (12;
  # 13 is the shop portrait per RHI_CONTRACT §8.3 R2).
  cap.loadSlot(OverlaySlot, "Maps_MenuTiles")
  let view = GameMenuView(
    open: true, screenWidth: ScreenW, screenHeight: ScreenH,
    tab: gmInventory, selected: 0, notice: "", noticeTicks: 0,
    inventory: inv, equipment: equipment, held: none(ItemStack),
    objects: MenuIconTex(slot: ObjectsSlot, width: cap.slotWidth(ObjectsSlot),
                         height: cap.slotHeight(ObjectsSlot)),
    cursors: MenuIconTex(slot: CursorsSlot, width: cap.slotWidth(CursorsSlot),
                         height: cap.slotHeight(CursorsSlot)),
    menuTiles: MenuBoxAtlas(slot: OverlaySlot,
                            width: cap.slotWidth(OverlaySlot),
                            height: cap.slotHeight(OverlaySlot)),
    farmer: MenuIconTex(slot: 0, width: cap.slotWidth(0),
                        height: cap.slotHeight(0)),
    hasPants: gWorldView.hasPants, hasShirt: gWorldView.hasShirt,
    hasHair: gWorldView.hasHair,
    playerName: "Alex", farmName: "Test Farm", money: 500,
    totalEarnings: 1234567,
    dateText: "Summer 8, Year 1")
  cap.drawOverWorld("game-menu-inventory", outDir,
    proc(buffer: ptr RhiCmd, count, maxCommands: cint): cint =
      drawGameMenu(buffer, count, maxCommands, view))

proc craftView(): CraftMenuView =
  const RecipeNames = ["Torch", "Chest", "Wood Fence", "Stone Fence",
                       "Sprinkler", "Furnace", "Scarecrow", "Staircase",
                       "Tapper", "Keg", "Preserves Jar", "Crab Pot"]
  result = CraftMenuView(
    screenWidth: ScreenW, screenHeight: ScreenH,
    title: "Crafting  (" & $RecipeNames.len & " recipes)",
    cursor: 5, scroll: 3,
    detailTitle: "Ingredients: Furnace",
    footer: flowHintText(flowCrafting))
  for i, name in RecipeNames:
    result.rows.add CraftRowView(label: name, ready: i mod 3 == 0)
  result.detailLines = @[
    CraftIngredientView(label: "Copper Ore", owned: 12, count: 20),
    CraftIngredientView(label: "Stone", owned: 25, count: 25),
    CraftIngredientView(label: "Coal", owned: 1, count: 1)]

proc captureCrafting(cap: var Capture, outDir: string) =
  let view = craftView()
  cap.drawOverWorld("crafting", outDir,
    proc(buffer: ptr RhiCmd, count, maxCommands: cint): cint =
      drawCraftMenu(buffer, count, maxCommands, view))

proc shopView(cap: Capture, withPortrait = false,
              layoutHeight = ScreenH): ShopPageView =
  let objectsW = cap.slotWidth(ObjectsSlot)
  let objectsH = cap.slotHeight(ObjectsSlot)
  proc icon(index: int): MenuIcon =
    ## 16x16 cell of the 24-column objects sheet.
    MenuIcon(slot: ObjectsSlot, srcX: (index mod 24) * 16,
             srcY: (index div 24) * 16, srcW: 16, srcH: 16,
             texW: objectsW, texH: objectsH, alpha: 255)
  result = ShopPageView(
    layout: shopLayout(ScreenW, layoutHeight, withPortrait),
    focusInventory: false, focusedRow: 0, focusedSlot: -1,
    moneyText: "500", currencyText: "g",
    tooltip: some("Parsnip seeds. Plant in spring."),
    hintText: "L1 x5   R1 x25",
    hasPrev: true, hasNext: true, scrollRow: 1, totalRows: 9,
    ownerName: "Pierre", welcome: @["Hi, welcome to the shop!"],
    cursors: ShopTex(slot: CursorsSlot, width: cap.slotWidth(CursorsSlot),
                     height: cap.slotHeight(CursorsSlot)),
    # At 720p the portrait column never fits (ShopMenu.cs:1826), so the
    # with-portrait capture is expected to match the plain one pixel for pixel;
    # the sheet is only declared, never sampled.
    portrait: ShopTex(slot: 13, width: (if withPortrait: 128 else: 0),
                      height: (if withPortrait: 192 else: 0)))
  result.rows = @[
    ShopRowView(name: "Parsnip Seeds", priceText: "20g", stockText: "x48",
                icon: some(icon(24)), iconScale: 1.0, scale: 1.0),
    ShopRowView(name: "Potato Seeds", priceText: "50g", stockText: "x12",
                icon: some(icon(16)), iconScale: 1.0, scale: 1.0),
    ShopRowView(name: "Cauliflower Seeds", priceText: "80g",
                stockText: "x5", icon: some(icon(20)), iconScale: 1.0,
                scale: 1.0),
    ShopRowView(name: "Speed-Gro", priceText: "100g", stockText: "x3",
                icon: some(icon(108)), iconScale: 0.75, scale: 1.0)]
  for i in 0 ..< 12:
    result.slots.add ShopSlotView(
      icon: (if i mod 3 == 0: some(icon(24 + i)) else: none(MenuIcon)),
      count: (if i mod 3 == 0: i + 1 else: 0))

proc captureShop(cap: var Capture, outDir: string) =
  # The portrait capture uses a 480-line layout on purpose: at 720p the
  # `x - 320 > 0` guard always recentres (ShopMenu.cs:1826), so a 1280x720
  # with-portrait frame is pixel-identical to the plain one. This synthetic
  # viewport exercises the portrait and hover-text drawing for real.
  if cap.hasAssets:
    loadSlot(cap, 13, "Portraits_Pierre")
  for (name, withPortrait, layoutH) in [("shop", false, ScreenH),
                                       ("shop-portrait", true, 480)]:
    let view = shopView(cap, withPortrait, layoutH)
    cap.drawOverWorld(name, outDir,
      proc(buffer: ptr RhiCmd, count, maxCommands: cint): cint =
        drawShopPage(buffer, count, maxCommands, view))

proc captureDialogue(cap: var Capture, outDir: string) =
  ## Mid-page speech box: four wrapped lines fully revealed and a second page,
  ## so the advance hint shows the page counter.
  const Lines = ["Oh, hello! I was just thinking about", "the old mines north of town...", "Have you ever been inside them?", "They say it goes deep."]
  var pageChars = 0
  for line in Lines:
    pageChars += line.len + 1
  let view = dialogue_view.DialogueView(
    screenWidth: ScreenW, screenHeight: ScreenH, speaker: "Abigail",
    lines: @Lines, charsShown: pageChars, pageChars: pageChars,
    pageIndex: 0, pageCount: 2)
  cap.drawOverWorld("dialogue", outDir,
    proc(buffer: ptr RhiCmd, count, maxCommands: cint): cint =
      dialogue_view.drawDialogueBox(buffer, count, maxCommands, view))

proc captureShipping(cap: var Capture, outDir: string) =
  ## Second page of the overnight report: item lines, one category subtotal
  ## and the grand total, with the page indicator.
  let rows = @[
    ShippingRow(kind: shippingItemRow, label: "Parsnip", count: 5,
                value: 175),
    ShippingRow(kind: shippingItemRow, label: "Wood", count: 10, value: 20),
    ShippingRow(kind: shippingItemRow, label: "Tuna", count: 3, value: 300),
    ShippingRow(kind: shippingCategoryRow, label: "Farming", value: 175),
    ShippingRow(kind: shippingCategoryRow, label: "Fishing", value: 300),
    ShippingRow(kind: shippingTotalRow, label: "Total", value: 495)]
  let view = shipping_view.ShippingView(
    screenWidth: ScreenW, screenHeight: ScreenH, rows: rows,
    pageIndex: 1, pageCount: 2)
  cap.drawOverWorld("shipping-summary", outDir,
    proc(buffer: ptr RhiCmd, count, maxCommands: cint): cint =
      shipping_view.drawShippingSummary(buffer, count, maxCommands, view))

proc captureAll(assetDir, outDir: string) =
  createDir(outDir)
  var cap = Capture(assetDir: assetDir, hasAssets: dirExists(assetDir))
  if not cap.hasAssets:
    echo "ui_capture: assets not found at ", assetDir,
      "; using fixture fonts and checker textures"
  cap.installFonts()
  cap.loadSlot(CursorsSlot, "LooseSprites_Cursors")
  cap.loadSlot(ObjectsSlot, "Maps_springobjects")
  cap.loadSlot(TitleButtonsSlot, "Minigames_TitleButtons")
  cap.loadSlot(CloudsSlot, "Minigames_Clouds")

  captureTitle(cap, outDir)
  captureHudWorld(cap, outDir)
  captureGameMenu(cap, outDir)
  captureCrafting(cap, outDir)
  captureShop(cap, outDir)
  captureDialogue(cap, outDir)
  captureShipping(cap, outDir)

  var captured: seq[string] = @[]
  for name in ["title", "hud-world", "game-menu-inventory", "crafting",
               "shop", "dialogue", "shipping-summary"]:
    captured.add(outDir / (name & ".ppm"))
  discard sheetMode(outDir / "contact.ppm", captured)

proc usage() =
  stderr.writeLine "usage: ui_capture [--assets DIR] [--out DIR] [--size WxH] [--measure]"
  stderr.writeLine "       ui_capture --diff A.ppm B.ppm"
  stderr.writeLine "       ui_capture --sheet OUT.ppm A.ppm [B.ppm ...]"

when isMainModule:
  let args = commandLineParams()
  var assetDir = DefaultAssetDir
  var outDir = DefaultOutDir
  var mode = "capture"
  var rest: seq[string] = @[]
  var i = 0
  while i < args.len:
    case args[i]
    of "--assets":
      inc i
      if i >= args.len: usage(); quit 2
      assetDir = args[i]
    of "--out":
      inc i
      if i >= args.len: usage(); quit 2
      outDir = args[i]
    of "--size":
      inc i
      if i >= args.len: usage(); quit 2
      let parts = args[i].split('x')
      if parts.len != 2: usage(); quit 2
      try:
        ScreenW = parseInt(parts[0])
        ScreenH = parseInt(parts[1])
      except ValueError:
        usage(); quit 2
      if ScreenW <= 0 or ScreenH <= 0: usage(); quit 2
    of "--measure":
      Measure = true
    of "--diff", "--sheet":
      mode = args[i][2 .. ^1]
    of "-h", "--help":
      usage(); quit 0
    else:
      rest.add(args[i])
    inc i
  case mode
  of "capture":
    # Same policy as the hosts: the UI is authored at 720 lines and the whole
    # composition scales at 1080. Identity at the default 720p.
    setUiScaleForScreenHeight(ScreenH)
    echo "ui scale ", uiScaleNum * 100 div uiScaleDen, "% at ", ScreenW, "x",
      ScreenH
    captureAll(assetDir, outDir)
  of "diff":
    if rest.len != 2: usage(); quit 2
    quit diffMode(rest[0], rest[1])
  of "sheet":
    if rest.len < 2: usage(); quit 2
    quit sheetMode(rest[0], rest[1 .. ^1])
  else:
    usage(); quit 1
