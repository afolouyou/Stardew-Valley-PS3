## Wave 18: item icons in the overnight shipping summary.
##
## ShippingMenu lists every shipped stack with its item icon next to the
## name; the port's rows now carry the object id and the view draws the
## 16x16 Objects cell at 2x when the atlas is bound.

import std/[unittest]

import bones_rhi
import text

import stardew_ps3/render/[font, shipping_view, texture]
import stardew_ps3/ui/[shipping_summary, ui_scale]

const
  ScreenW = 1280
  ScreenH = 720
  FontSlot = 11
  ObjectsSlot = 8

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
setUiScale(1, 1)

proc rows(): seq[ShippingRow] =
  @[ShippingRow(kind: shippingItemRow, label: "Parsnip", itemId: "24",
                count: 3, value: 105),
    ShippingRow(kind: shippingCategoryRow, label: "Farming", value: 105),
    ShippingRow(kind: shippingTotalRow, label: "Total", value: 105)]

proc record(bound: bool): seq[RhiCmd] =
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let view = ShippingView(screenWidth: ScreenW, screenHeight: ScreenH,
                          rows: rows(), pageIndex: 0, pageCount: 1,
                          objectsSlot: ObjectsSlot,
                          objectsTexW: (if bound: 384 else: 0),
                          objectsTexH: (if bound: 3664 else: 0))
  let count = int(drawShippingSummary(addr buffer[0], 0, cint(buffer.len),
                                      view))
  check rhiDraw(addr buffer[0], count) == count
  buffer[0 ..< count]

suite "wave18 shipping icons":
  test "an item row draws its object icon at 2x":
    var icons = 0
    for c in record(bound = true):
      if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(c.kind) == ObjectsSlot:
        inc icons
        check c.w == int32(28)
        check c.h == int32(28)
    check icons == 1

  test "category and total rows have no icon":
    var icons = 0
    for c in record(bound = true):
      if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(c.kind) == ObjectsSlot:
        inc icons
    check icons == 1

  test "without the atlas no icon is emitted":
    for c in record(bound = false):
      check not (rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
                 rhiCmdSlot(c.kind) == ObjectsSlot)
