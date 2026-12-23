## Wave 18: the PondQueryMenu presentation.
##
## Geometry follows PondQueryMenu.cs (384-wide box, needs section +116,
## right-edge buttons, centred 400 px confirmation). The view is host-only, so
## these tests drive it with a fixture font and the null renderer, like the
## other menu layout suites.

import std/[options, unittest]

import bones_rhi
import text

import stardew_ps3/render/[font, pond_query_view, texture]
import stardew_ps3/ui/[pond_query, ui_scale]

const
  ScreenW = 1280
  ScreenH = 720
  FontSlot = 11
  ObjectsSlot = 8
  CursorsSlot = 9

proc fixtureFont(atlasY: int): RhiFont =
  result = RhiFont(atlasSlot: FontSlot, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: 12, ascent: 10)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * 10),
      w: 8, h: 10, xOffset: 0, yOffset: 2, xAdvance: 8)

proc installFixtureFonts() =
  let atlas = Texture(width: 128, height: 400,
                      rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272), atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0), atlas)

installFixtureFonts()

proc view(confirming: bool): PondQueryView =
  result = PondQueryView(
    screenWidth: ScreenW, screenHeight: ScreenH,
    model: openPondQuery(0, 0),
    fishName: "Largemouth Bass", fishCount: 3, maxOccupants: 10,
    neededItemId: "24", neededItemCount: 3,
    outputItemId: "812", outputItemCount: 2,
    statusLines: @["Largemouth Bass  3/10", "Growing: 1/5 days"],
    confirmText: "Empty the pond? Every fish will be thrown out.",
    cursors: PondTex(slot: CursorsSlot, width: 704, height: 2256),
    objects: PondTex(slot: ObjectsSlot, width: 384, height: 3664),
    fishIcon: some(PondIcon(srcX: 16, srcY: 16, srcW: 16, srcH: 16)),
    neededIcon: some(PondIcon(srcX: 32, srcY: 32, srcW: 16, srcH: 16)),
    outputIcon: some(PondIcon(srcX: 48, srcY: 48, srcW: 16, srcH: 16)))
  if confirming:
    result.model.confirmingEmpty = true
    result.model.selected = PondNo

suite "wave18 pond query menu":
  test "the box is 384 wide and grows by 116 with unresolved needs":
    check PondMenuWidth == 384
    check pondMenuTotalHeight(false) == 512
    check pondMenuTotalHeight(true) == 512 + 116
    let r = pondMenuRect(ScreenW, ScreenH, true)
    check r.w == 384
    check r.x == (ScreenW - 384) div 2
    check r.y == (ScreenH - 628) div 2

  test "the three buttons stack on the right edge":
    let menu = pondMenuRect(ScreenW, ScreenH, false)
    let ok = pondButtonRect(menu, PondOk)
    let empty = pondButtonRect(menu, PondEmpty)
    let netting = pondButtonRect(menu, PondNetting)
    check ok.x == menu.x + menu.w + 4
    check empty.x == ok.x and netting.x == ok.x
    check ok.y == menu.y + menu.h - 64 - PondBorderWidth
    check empty.y == menu.y + menu.h - 256 - PondBorderWidth
    check netting.y == menu.y + menu.h - 192 - PondBorderWidth
    check ok.w == 64 and ok.h == 64

  test "the confirmation is 400 wide, centred, with Yes left of No":
    let r = pondConfirmRect(ScreenW, ScreenH, 42)
    check r.w == 400
    check r.x == ScreenW div 2 - 200
    let yes = pondConfirmButtonRect(r, true)
    let no = pondConfirmButtonRect(r, false)
    check yes.x + yes.w + 8 == no.x
    check yes.y == no.y and yes.y == r.y + r.h + 32

  test "the menu draws the box, fish grid, buttons and text":
    discard rhiInit(ScreenW, ScreenH, nil, 0)
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let count = int(drawPondQuery(addr buffer[0], 0, cint(buffer.len),
                                  view(confirming = false)))
    check count > 20
    check count < 1000
    check rhiDraw(addr buffer[0], count) == count
    check rhiStats().dropped == 0
    var objects, cursors = 0
    for i in 0 ..< count:
      let slot = rhiCmdSlot(buffer[i].kind)
      if rhiKind(buffer[i].kind) == RhiKindTexturedQuadAlpha and slot == ObjectsSlot:
        inc objects
      elif rhiKind(buffer[i].kind) == RhiKindTexturedQuadAlpha and slot == CursorsSlot:
        inc cursors
    # 10 fish slots (3 bright + 7 faded) + needed + output.
    check objects == 12
    # OK / Empty / Netting.
    check cursors == 3

  test "the confirmation adds a second backdrop and the Yes/No icons":
    discard rhiInit(ScreenW, ScreenH, nil, 0)
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let count = int(drawPondQuery(addr buffer[0], 0, cint(buffer.len),
                                  view(confirming = true)))
    check count > 20
    var cursors = 0
    for i in 0 ..< count:
      if rhiKind(buffer[i].kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(buffer[i].kind) == CursorsSlot:
        inc cursors
    # Three pond buttons plus Yes and No.
    check cursors == 5
