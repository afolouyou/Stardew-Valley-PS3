## Wave 18: product icons in the GameMenu Crafting tab.
##
## The crafting tab lists learned recipes; each row now draws the crafted
## item's Objects cell when the atlas is bound (CraftingPage shows the item
## next to its recipe).

import std/[unittest]

import bones_rhi
import text

import stardew_ps3/render/[font, pages_menu, texture]
import stardew_ps3/ui/[game_menu, layout, menu_data, pages_common,
                       pages_options, ui_scale]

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

proc data(): MenuData =
  result.collections.crafting = @[
    CollectionEntry(name: "Chest", detail: "Learned", got: true, itemId: "130"),
    CollectionEntry(name: "Furnace", detail: "Learned", got: true,
                    itemId: "13")]

proc record(itemsBound: bool): seq[RhiCmd] =
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let menu = layout.gameMenuRect(ScreenW, ScreenH)
  let count = int(drawMenuPages(addr buffer[0], 0, cint(buffer.len),
                                gmCrafting, MenuPages(), data(),
                                initMenuOptions(), menu, 0,
                                items = MapAtlas(slot: ObjectsSlot,
                                  width: (if itemsBound: 384 else: 0),
                                  height: (if itemsBound: 3664 else: 0))))
  check count > 0
  buffer[0 ..< count]

suite "wave18 crafting tab icons":
  test "each learned recipe row draws its product icon":
    var icons = 0
    for c in record(true):
      if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(c.kind) == ObjectsSlot:
        inc icons
        check c.w == int32(28)
    check icons == 2

  test "without the Objects atlas the rows stay text only":
    for c in record(false):
      check not (rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
                 rhiCmdSlot(c.kind) == ObjectsSlot)

suite "wave18 collections icons":
  test "a collection row draws its item icon when the atlas is bound":
    discard rhiInit(ScreenW, ScreenH, nil, 0)
    var buffer = newSeq[RhiCmd](RhiMaxCommands)
    let menu = layout.gameMenuRect(ScreenW, ScreenH)
    var pages: MenuPages
    pages.collections.tab = ctCrafting
    let count = int(drawMenuPages(addr buffer[0], 0, cint(buffer.len),
                                  gmCollections, pages, data(),
                                  initMenuOptions(), menu, 0,
                                  items = MapAtlas(slot: ObjectsSlot,
                                    width: 384, height: 3664)))
    var icons = 0
    for i in 0 ..< count:
      if rhiKind(buffer[i].kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(buffer[i].kind) == ObjectsSlot:
        inc icons
    check icons >= 2
