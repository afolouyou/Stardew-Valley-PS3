## Golden command-list tests for the pure views against bones_rhi's headless
## backend (-d:bonesRhiNull). The null backend records every submitted command,
## so each scene can be pinned exactly: count, order, kinds, texture slots and
## UVs. Never part of the device lane; `nimble test` and `nimble testfast` run
## it after the host suite.
##
## The views import bones_rhi directly, so the recorded list is the view's real
## output against the same RhiCmd type the RSX backend consumes, not a stub.

import std/[options, sequtils, unittest]
import bones_rhi
import text
from stardew_ps3/render/uv import RhiUvScale
import stardew_ps3/render/[font, hud_view, menu_view, title_view, texture]
from stardew_ps3/render/menu_box import MenuBoxAtlas
from stardew_ps3/render/menu_draw import ShopPageView, ShopTex, drawShopPage
from stardew_ps3/render/menu_layout import shopLayout
import stardew_ps3/sim/items
import stardew_ps3/ui/[game_menu, hud, ui_scale]

const
  ScreenW = 1280
  ScreenH = 720
  CursorsSlot = 9
  ObjectsSlot = 7
  TitleButtonsSlot = 12
  CloudsSlot = 13
  MenuChromeSlot = 12
  ShopPortraitSlot = 13

proc fixtureFont(atlasY: int): RhiFont =
  ## Every printable ASCII codepoint in an 8x10 cell with an 8 px advance.
  ## A deterministic stand-in for the real SmallFont/SpriteFont1 metrics: the
  ## golden counts then depend on layout, not on the extracted font data.
  ## atlasY mirrors the combined atlas blocks (SpriteFont1 top, SmallFont below).
  result = RhiFont(atlasSlot: FontSlot, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: 12, ascent: 10)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * 10),
      w: 8, h: 10, xOffset: 0, yOffset: 2, xAdvance: 8)

proc installFixtureFonts() =
  ## The views bind a font before a text pass; give both kinds a valid atlas
  ## so beginText succeeds and every ASCII glyph maps to one command.
  let atlas = Texture(width: 128, height: 400,
                      rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272), atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0), atlas)

installFixtureFonts()

proc newSceneBuffer(maxCommands = RhiMaxCommands): seq[RhiCmd] =
  ## Fresh backend per scene so rhiStats() and the recorded list describe
  ## exactly one draw call.
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  newSeq[RhiCmd](maxCommands)

proc recordScene(buffer: seq[RhiCmd], count: int): seq[RhiCmd] =
  ## Submit one view's output and return what the null backend recorded. The
  ## view must stay inside the caller's bound and the backend must accept
  ## every submitted command.
  check count <= buffer.len
  check rhiDraw(addr buffer[0], count) == count
  let stats = rhiStats()
  check stats.submitted == int32(count)
  check stats.drawn == int32(count)
  check stats.dropped == 0
  result = rhiRecordedCommands()
  check result.len == count

proc titleAtRest(): TitleView =
  ## Entrance finished, no fade, cursor on the first button: the steady state
  ## a player sees before pressing anything.
  TitleView(
    screenWidth: ScreenW, screenHeight: ScreenH, selected: 0,
    # Generous fixture sheets: the title samples source rows past 1700, so
    # the dimensions only need to contain every source rect for the UV
    # bounds invariant below to be meaningful.
    titleButtons: TitleAtlas(slot: TitleButtonsSlot, width: 512, height: 512),
    clouds: TitleAtlas(slot: CloudsSlot, width: 1024, height: 1024),
    cursors: TitleAtlas(slot: CursorsSlot, width: 4096, height: 4096),
    viewportY: -1000, logoSwipe: 1.0, buttonsDX: 1.0, ready: true,
    whiteAlpha: 0, cloudPhaseMs: 5000)

proc drawTitleScene(maxCommands = RhiMaxCommands): seq[RhiCmd] =
  let view = titleAtRest()
  var buffer = newSceneBuffer(maxCommands)
  let count = int(drawTitle(addr buffer[0], 0, cint(maxCommands), view))
  recordScene(buffer, count)

proc hudState(timePassing = true): HudViewState =
  HudViewState(
    screenWidth: ScreenW, screenHeight: ScreenH,
    cursorsSlot: CursorsSlot, cursorsTexW: 640, cursorsTexH: 640,
    timeOfDay: 600, day: 1, season: 0, money: 500,
    stamina: 270, maxStamina: 270, raining: false,
    timePassing: timePassing, machinePrompt: "", machineNoticeTicks: 0,
    volumeHudTicks: 0)

proc drawHudScene(state: HudViewState,
                  cache: var HudClockCache): seq[RhiCmd] =
  var buffer = newSceneBuffer()
  let count = int(drawHud(addr buffer[0], 0, cint(buffer.len), state, cache))
  recordScene(buffer, count)

proc menuView(): GameMenuView =
  var inv = initInventory(36)
  inv.slots[0] = some(initItemStack("Object", "24", stack = 3))
  GameMenuView(
    open: true, screenWidth: ScreenW, screenHeight: ScreenH,
    tab: gmInventory, selected: 0, notice: "", noticeTicks: 0,
    inventory: inv, held: none(ItemStack),
    objects: MenuIconTex(slot: ObjectsSlot, width: 384, height: 624),
    cursors: MenuIconTex(slot: CursorsSlot, width: 704, height: 2320),
    playerName: "Alex", farmName: "Test Farm", money: 500,
    dateText: "Summer 8, Year 1")

proc drawMenuScene(view: GameMenuView): seq[RhiCmd] =
  var buffer = newSceneBuffer()
  let count = int(drawGameMenu(addr buffer[0], 0, cint(buffer.len), view))
  recordScene(buffer, count)

proc fontQuads(cmds: seq[RhiCmd]): int =
  ## Commands that sample the SpriteFont atlas: one per glyph of every label.
  for c in cmds:
    if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
       rhiCmdSlot(c.kind) == FontSlot:
      inc result

proc bakedTextRects(cmds: seq[RhiCmd], tints: openArray[uint32]): int =
  ## Text drawn by the backend's baked font shows up as solid blend rects in a
  ## text tint. After the migration this must stay at zero.
  for c in cmds:
    if rhiKind(c.kind) == RhiKindBlendRect and c.color in tints:
      inc result

suite "rhi golden: no baked text path":
  test "title hint is laid out by the SpriteFont":
    let cmds = drawTitleScene(RhiMaxCommands)
    let hint = titleHint()
    # Shadow pass plus lit pass, one quad per glyph.
    check fontQuads(cmds) == 2 * hint.len
    check bakedTextRects(cmds, [HintColor]) == 0

  test "hud clock text is laid out by the SpriteFont":
    var cache = HudClockCache()
    let state = hudState()
    let cmds = drawHudScene(state, cache)
    let glyphs = formatDate(state.day).len + formatClock(state.timeOfDay).len
    check fontQuads(cmds) == 2 * glyphs
    check bakedTextRects(cmds, [TextColor, TextShadowColor,
                                dimmedTextColor(TextColor)]) == 0

  test "game menu labels are laid out by the SpriteFont":
    let cmds = drawMenuScene(menuView())
    # Tabs, page title, stack label and footer: all text, all quads.
    check fontQuads(cmds) > 40
    check bakedTextRects(cmds, [0xFF3A2410'u32, 0xFF6A4A28'u32,
                                0xFF8A2A1A'u32, 0xFFFFFFFF'u32]) == 0

suite "rhi golden: title at rest":
  test "command count and layer order":
    let cmds = drawTitleScene(RhiMaxCommands)
    check cmds.len == 91
    check cmds.len < RhiMaxCommands
    # 1. Backdrop: the opaque sky fill is always first (TitleMenu.cs:1833).
    check rhiKind(cmds[0].kind) == RhiKindFillRect
    check cmds[0].color == 0x004088F8'u32
    check (cmds[0].x, cmds[0].y, cmds[0].w, cmds[0].h) ==
      (0'i32, 0'i32, 1280'i32, 720'i32)
    # ...then the gradient strip, hills and clouds, all textured.
    check rhiKind(cmds[1].kind) == RhiKindTexturedQuadAlpha
    check rhiCmdSlot(cmds[1].kind) == CursorsSlot
    # 2. The sign is the first TitleButtons sprite (TitleMenu.cs:1911).
    check rhiCmdSlot(cmds[28].kind) == TitleButtonsSlot
    check (cmds[28].x, cmds[28].y, cmds[28].w, cmds[28].h) ==
      (240'i32, 67'i32, 800'i32, 374'i32)
    # 3. The four buttons follow at the vanilla 246 px pitch (:484).
    check (cmds[29].x, cmds[30].x, cmds[31].x, cmds[32].x) ==
      (160'i32, 406'i32, 652'i32, 898'i32)
    # 4. Footer hint closes the scene: a shadow pass, then the lit pass, both
    #    as SpriteFont glyph quads.
    check rhiKind(cmds[63].kind) == RhiKindTexturedQuadAlpha
    check cmds[63].color == 0xFFC0C0C0'u32
    check cmds[^1].color == 0xFFC0C0C0'u32

  test "slots and UVs stay inside the bound atlases":
    let cmds = drawTitleScene(RhiMaxCommands)
    var textured = 0
    for i, c in cmds:
      checkpoint("command " & $i)
      let kind = rhiKind(c.kind)
      check kind in [RhiKindFillRect, RhiKindBlendRect,
                     RhiKindTexturedQuadAlpha]
      if kind == RhiKindTexturedQuadAlpha:
        inc textured
        check rhiCmdSlot(c.kind) in [CursorsSlot, CloudsSlot,
                                     TitleButtonsSlot, FontSlot]
        # Non-decreasing: a 1 px-wide source (the gradient strip) maps both
        # ends to the same texel centre, so equality is legitimate.
        check c.u0 >= 0 and c.u1 <= RhiUvScale and c.u0 <= c.u1
        check c.v0 >= 0 and c.v1 <= RhiUvScale and c.v0 <= c.v1
    # 34 backdrop/sign/button cells plus the hint's two passes of 28 glyphs.
    check textured == 34 + 2 * 28

  test "a cramped budget truncates instead of overflowing":
    let cmds = drawTitleScene(64)
    check cmds.len == 64
    check rhiStats().dropped == 0

suite "rhi golden: hud clock and stamina":
  test "command count and clock-first order":
    var cache = HudClockCache()
    let cmds = drawHudScene(hudState(), cache)
    # 39 before the vertical stamina gauge: the three frame cells, the fill
    # and its darker top edge replace the old four-fill horizontal chrome.
    check cmds.len == 38
    check cmds.len < RhiMaxCommands
    # Clock face first (DayTimeMoneyBox.cs:360), at the vanilla top-right pin.
    check rhiCmdSlot(cmds[0].kind) == CursorsSlot
    check (cmds[0].x, cmds[0].y, cmds[0].w, cmds[0].h) ==
      (980'i32, 8'i32, 284'i32, 172'i32)
    check (cmds[0].u0, cmds[0].v0, cmds[0].u1, cmds[0].v1) ==
      (34150'i32, 44185'i32, 41318'i32, 48486'i32)
    # Money dial closes the clock: box then the 5-0-0 digits (:276-277).
    check rhiCmdSlot(cmds[29].kind) == CursorsSlot
    for i in 30 .. 32:
      check rhiCmdSlot(cmds[i].kind) == CursorsSlot
      check cmds[i].color == 0xFF800000'u32
    # Vertical stamina gauge (Game1.cs:14501-14528) closes the scene: three
    # Cursors frame cells then the fill and its darker 4 px top edge, at the
    # right edge with MaxStamina 270 -> origin (1224,480).
    for i in 33 .. 35:
      check rhiCmdSlot(cmds[i].kind) == CursorsSlot
    check (cmds[33].x, cmds[33].y, cmds[33].w, cmds[33].h) ==
      (1224'i32, 480'i32, 48'i32, 64'i32)
    check (cmds[34].x, cmds[34].y, cmds[34].w, cmds[34].h) ==
      (1224'i32, 544'i32, 48'i32, 104'i32)
    check (cmds[35].x, cmds[35].y, cmds[35].w, cmds[35].h) ==
      (1224'i32, 640'i32, 48'i32, 64'i32)
    check rhiKind(cmds[36].kind) == RhiKindBlendRect
    check cmds[36].color == 0xFF00FF00'u32
    check (cmds[36].x, cmds[36].y, cmds[36].w, cmds[36].h) ==
      (1236'i32, 528'i32, 24'i32, 167'i32)
    check cmds[37].color == 0xFF00CD00'u32
    check (cmds[37].x, cmds[37].y, cmds[37].w, cmds[37].h) ==
      (1236'i32, 528'i32, 24'i32, 4'i32)

  test "at 1080 the volume panel contains its text":
    # Regression: lineY started at uiPx(VolumeTextY) and then added unscaled
    # line heights, so textCmds scaled an already-scaled origin.
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    var state = hudState()
    state.screenWidth = 1920
    state.screenHeight = 1080
    state.volumeHudTicks = 60
    var cache = HudClockCache()
    var buffer = newSceneBuffer()
    let count = int(drawHud(addr buffer[0], 0, cint(buffer.len), state, cache))
    let cmds = recordScene(buffer, count)
    # The volume panel is the only 0xC0202010 blend in the HUD stream.
    let panelIdx = cmds.findIt(rhiKind(it.kind) == RhiKindBlendRect and
                               it.color == 0xC0202010'u32)
    check panelIdx >= 0
    let panel = cmds[panelIdx]
    # Its four lines are the contiguous run of glyph quads that follows.
    var lines = 0
    for i in panelIdx + 1 ..< cmds.len:
      let c = cmds[i]
      if rhiKind(c.kind) != RhiKindTexturedQuadAlpha or
         rhiCmdSlot(c.kind) != FontSlot:
        break
      inc lines
      check c.x >= panel.x and c.x + c.w <= panel.x + panel.w
      check c.y >= panel.y and c.y + c.h <= panel.y + panel.h
    check lines > 0

  test "at 1080 the notice text stays inside its box":
    # Regression: the box was laid out with the real screen size while the
    # glyphs were mapped again by textCmds, so at 150% the text left the box
    # and the bottom of the screen (the box looked empty on device).
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    var buffer = newSceneBuffer()
    let count = int(drawNotice(addr buffer[0], 0, cint(buffer.len),
                               "Saved", "", 1920, 1080))
    let cmds = recordScene(buffer, count)
    let box = cmds[0]
    check rhiKind(box.kind) == RhiKindBlendRect
    var glyphs = 0
    for c in cmds:
      if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(c.kind) == FontSlot:
        inc glyphs
        check c.x >= box.x and c.x + c.w <= box.x + box.w
        check c.y >= box.y and c.y + c.h <= box.y + box.h
    check glyphs == "Saved".len

  test "the clock text dims while time is paused":
    var running = HudClockCache()
    let passCmds = drawHudScene(hudState(timePassing = true), running)
    var paused = HudClockCache()
    let pauseCmds = drawHudScene(hudState(timePassing = false), paused)
    check passCmds[22].color == TextColor
    check pauseCmds[22].color == dimmedTextColor(TextColor)

  test "an unchanged state replays the cached clock":
    var cache = HudClockCache()
    let first = drawHudScene(hudState(), cache)
    check cache.valid
    let cachedLen = cache.length
    let second = drawHudScene(hudState(), cache)
    check cache.length == cachedLen
    check second == first

suite "rhi golden: game menu inventory":
  test "shell bands, ten tabs and the first item cell":
    let cmds = drawMenuScene(menuView())
    # 186 -> 221: the InventoryPage draws the full vanilla furniture:
    # 36 grid cells, 12 hotbar labels, the partition, the seven equipment
    # icons, the portrait column, the five info lines, the trash can and the
    # close button. The Inventory page has no page title (the tab strip is
    # the header, InventoryPage.cs:764), so nine glyph commands fewer than
    # the old titled layout.
    # 221 -> 233: the shared cursor tooltip over the focused parsnip cell
    # (render/tooltip.nim: backdrop, top rule and the title/stack/type text),
    # drawn last like IClickableMenu.drawHoverText. 233 -> 234: the organize
    # button cell (InventoryPage.cs:103). Still far below RhiMaxCommands.
    check cmds.len == 234
    check cmds.len < RhiMaxCommands
    # The four dim bands around the opaque panel, in draw order:
    # top, bottom, left, right (GameMenu.cs:489 equivalent).
    check (cmds[0].x, cmds[0].y, cmds[0].w, cmds[0].h) ==
      (0'i32, 0'i32, 1280'i32, 20'i32)
    check (cmds[1].y, cmds[1].h) == (700'i32, 20'i32)
    check (cmds[2].x, cmds[2].w) == (0'i32, 200'i32)
    check (cmds[3].x, cmds[3].w) == (1080'i32, 200'i32)
    check cmds[4].color == 0xFFF3E6C8'u32
    # Ten tab icons from Cursors; the active one is shifted 8 px down
    # (GameMenu.cs:530-538). No highlight rect and no label text.
    check rhiCmdSlot(cmds[9].kind) == CursorsSlot
    check (cmds[9].x, cmds[9].y, cmds[9].w, cmds[9].h) ==
      (264'i32, 44'i32, 64'i32, 64'i32)
    check rhiCmdSlot(cmds[10].kind) == CursorsSlot
    check (cmds[10].x, cmds[10].y) == (328'i32, 36'i32)
    # First item icon: objects atlas, 24-column grid cell for parsnip (24).
    # 19/20 are the cell blend and the selection highlight, 21 the icon.
    check rhiCmdSlot(cmds[21].kind) == ObjectsSlot
    check (cmds[21].x, cmds[21].y, cmds[21].w, cmds[21].h) ==
      (256'i32, 156'i32, 64'i32, 64'i32)
    check (cmds[21].u0, cmds[21].v0, cmds[21].u1, cmds[21].v1) ==
      (85'i32, 1732'i32, 2645'i32, 3308'i32)
    # Stack count rides the same cell in white.
    check cmds[22].color == 0xFFFFFFFF'u32

  test "the map tab widens the shell to 1008 keeping x":
    var view = menuView()
    view.tab = gmMap
    let cmds = drawMenuScene(view)
    # GameMenu.cs:422-431: width += 128, top-left unchanged.
    check cmds.anyIt(rhiKind(it.kind) == RhiKindBlendRect and
                     it.color == 0xFFF3E6C8'u32 and
                     it.x == 200 and it.w == 1008)

  test "a closed menu emits nothing":
    var view = menuView()
    view.open = false
    check drawMenuScene(view).len == 0

suite "rhi golden: shop hover box":
  test "the hover text draws the MenuTiles 9-slice, not a flat blend":
    # The merchant column only fits when x - 320 > 0 (ShopMenu.cs:1826), so
    # the hover exists only on a wide viewport; at 720p it never draws.
    let l = shopLayout(1600, 720, hasPortrait = true)
    check l.portrait.w > 0
    let view = ShopPageView(
      layout: l,
      ownerName: "Pierre",
      # Three rendered lines (owner + two) so the box is 52 px tall and every
      # 9-slice edge cell has a positive size.
      welcome: @["Welcome to my shop!", "Take a look around."],
      portrait: ShopTex(slot: ShopPortraitSlot, width: 128, height: 192),
      cursors: ShopTex(slot: CursorsSlot, width: 704, height: 2320),
      menuTiles: MenuBoxAtlas(slot: MenuChromeSlot, width: 512, height: 512))
    var buffer = newSceneBuffer()
    let count = int(drawShopPage(addr buffer[0], 0, cint(buffer.len), view))
    let cmds = recordScene(buffer, count)
    # drawMenuBox emits 8 shadow cells plus 9 box cells, all sampling
    # MenuTiles (IClickableMenu.cs:955-1010).
    check cmds.countIt(rhiCmdSlot(it.kind) == MenuChromeSlot) == 17
    # Without the atlas the hover falls back to one flat blend.
    var plain = view
    plain.menuTiles = MenuBoxAtlas()
    var plainBuffer = newSceneBuffer()
    let plainCount = int(drawShopPage(addr plainBuffer[0], 0,
                                      cint(plainBuffer.len), plain))
    let plainCmds = recordScene(plainBuffer, plainCount)
    check plainCmds.countIt(rhiCmdSlot(it.kind) == MenuChromeSlot) == 0
    check plainCount == count - 16
