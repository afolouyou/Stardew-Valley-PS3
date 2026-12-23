## Wave 18: the letter viewer's page buttons.
##
## LetterViewerMenu draws the back and forward buttons from LooseSprites/Cursors
## (12x11 cells at 352/365,495, 4x; LetterViewerMenu.cs:93,98), dimming the side
## that has no page.

import std/[unittest]

import bones_rhi
import text

import stardew_ps3/render/[font, letter_view, texture]
import stardew_ps3/ui/ui_scale

const
  ScreenW = 1280
  ScreenH = 720
  FontSlot = 11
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
setUiScale(1, 1)

proc view(page, pageCount: int, bound = true): LetterView =
  LetterView(screenWidth: ScreenW, screenHeight: ScreenH,
             title: "A Letter", lines: @["Hello there."],
             page: page, pageCount: pageCount,
             cursorsSlot: CursorsSlot,
             cursorsTexW: (if bound: 704 else: 0),
             cursorsTexH: (if bound: 2256 else: 0))

proc record(v: LetterView): seq[RhiCmd] =
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let count = int(drawLetterView(addr buffer[0], 0, cint(buffer.len), v))
  check rhiDraw(addr buffer[0], count) == count
  buffer[0 ..< count]

proc cursorQuads(cmds: seq[RhiCmd]): seq[RhiCmd] =
  for c in cmds:
    if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
       rhiCmdSlot(c.kind) == CursorsSlot:
      result.add c

suite "wave18 letter buttons":
  test "both buttons draw at 4x from the Cursors cells":
    let quads = record(view(page = 1, pageCount = 3)).cursorQuads
    check quads.len == 2
    for q in quads:
      check q.w == int32(48)
      check q.h == int32(44)

  test "the back button dims on the first page":
    let quads = record(view(page = 0, pageCount = 3)).cursorQuads
    check quads.len == 2
    check quads[0].color == 0x60FFFFFF'u32   # back, inactive
    check quads[1].color == 0xFFFFFFFF'u32   # forward, active

  test "the forward button dims on the last page":
    let quads = record(view(page = 2, pageCount = 3)).cursorQuads
    check quads[0].color == 0xFFFFFFFF'u32
    check quads[1].color == 0x60FFFFFF'u32

  test "no buttons without a bound Cursors atlas":
    check record(view(page = 1, pageCount = 3, bound = false)).cursorQuads.len == 0
