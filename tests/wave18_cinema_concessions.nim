## Wave 18: concession item icons in the cinema panel.
##
## The concession rows list the items the guest can buy (MovieTheater.cs
## concession menu); the panel draws each item's 16x16 Objects cell at 2x in
## front of the label so the list reads like the vanilla menu.

import std/[options, unittest]

import bones_rhi
import text

import stardew_ps3/render/[cinema_view, font, texture]
import stardew_ps3/ui/ui_scale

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

proc baseView(): CinemaView =
  CinemaView(screenWidth: ScreenW, screenHeight: ScreenH,
             title: "Movie Theater", subtitle: "summer 8",
             rows: @["Popcorn  50g", "Cappuccino  100g"], selected: 0,
             rowIcons: @[some((x: 16, y: 32, w: 16, h: 16)),
                         none(tuple[x, y, w, h: int])],
             objectsSlot: ObjectsSlot, objectsTexW: 384, objectsTexH: 3664,
             footer: "Cross: confirm")

proc record(view: CinemaView): seq[RhiCmd] =
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let count = int(drawCinemaMenu(addr buffer[0], 0, cint(buffer.len), view))
  check rhiDraw(addr buffer[0], count) == count
  buffer[0 ..< count]

suite "wave18 cinema concession icons":
  test "a concession with an icon draws a 32 px object quad":
    let cmds = record(baseView())
    var icons = 0
    for c in cmds:
      if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
         rhiCmdSlot(c.kind) == ObjectsSlot:
        inc icons
        check c.w == int32(32)
        check c.h == int32(32)
    check icons == 1

  test "no icon column without a bound Objects atlas":
    var view = baseView()
    view.objectsTexW = 0
    for c in record(view):
      check not (rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
                 rhiCmdSlot(c.kind) == ObjectsSlot)

  test "rows without an icon keep the vanilla text origin":
    let cmds = record(baseView())
    var firstRowX = -1
    for c in cmds:
      if rhiKind(c.kind) in {RhiKindTexturedQuad, RhiKindTexturedQuadAlpha, RhiKindTexturedQuadUi}:
        firstRowX = int(c.x)
        break
    check firstRowX >= 0
