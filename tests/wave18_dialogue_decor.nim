## Wave 18: the vanilla dialogue decorations.
##
## DialogueBox draws an animated page arrow from LooseSprites/Cursors
## (9x9 cell at 232,346, six 90 ms frames, 4x; DialogueBox.cs:569-583) and a
## friendship jewel (11x11 cell at 4x, x + width - 64 / y + 256;
## DialogueBox.cs:151, :707-710) while a portrait is shown.

import std/[unittest]

import bones_rhi
import text

import stardew_ps3/render/[dialogue_view, font, texture]
import stardew_ps3/ui/ui_scale

const
  ScreenW = 1280
  ScreenH = 720
  FontSlot = 11
  PortraitSlot = 13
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

proc record(view: DialogueView): seq[RhiCmd] =
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let count = int(drawDialogueBox(addr buffer[0], 0, cint(buffer.len), view))
  check rhiDraw(addr buffer[0], count) == count
  result = buffer[0 ..< count]

proc baseView(): DialogueView =
  DialogueView(screenWidth: ScreenW, screenHeight: ScreenH,
               speaker: "Abigail", lines: @["Hello there."],
               charsShown: 12, pageChars: 12,
               pageIndex: 0, pageCount: 2,
               portraitSlot: PortraitSlot, portraitTexW: 128,
               portraitTexH: 320, portraitIndex: 1,
               cursorsSlot: CursorsSlot, cursorsTexW: 704, cursorsTexH: 2256,
               friendshipHearts: 4, animMs: 0)

proc cursorQuads(cmds: seq[RhiCmd]): seq[RhiCmd] =
  for c in cmds:
    if rhiKind(c.kind) == RhiKindTexturedQuadAlpha and
       rhiCmdSlot(c.kind) == CursorsSlot:
      result.add c

suite "wave18 dialogue decorations":
  test "the page arrow animates through six 9x9 frames at 4x":
    var view = baseView()
    view.animMs = 0
    let first = record(view).cursorQuads
    check first.len == 2            # arrow + jewel
    check first[0].w == int32(36)   # 9 * 4
    check first[0].h == int32(36)
    # Frame index is (ms div 90) mod 6 over 9 px cells from x 232.
    view.animMs = 90 * 3
    let later = record(view).cursorQuads
    check later[0].u0 != first[0].u0

  test "the arrow sits left of the portrait column":
    let view = baseView()
    let cmds = record(view)
    var arrow: RhiCmd
    for c in cmds.cursorQuads:
      if c.w == int32(36):
        arrow = c
    # Panel right edge minus 40 minus the 160 px portrait shift.
    let px720 = (ScreenW - DialoguePanelW) div 2
    check arrow.x == int32(px720 + DialoguePanelW - 40 - 160)

  test "the jewel cell follows half-hearts and blinks below ten":
    var view = baseView()
    view.friendshipHearts = 4
    view.animMs = 0
    let a = record(view).cursorQuads[1]
    view.animMs = 250
    let b = record(view).cursorQuads[1]
    check a.u0 != b.u0          # blink cell changes every 250 ms
    # Ten hearts use the static full-heart cell.
    view.friendshipHearts = 10
    let full = record(view).cursorQuads[1]
    # spriteUv samples texel centres: (2 * srcX + 1) * scale / (2 * texW)
    # (render/uv.nim).
    check int(full.u0) == (2 * 269 + 1) * 65536 div (2 * 704)

  test "no jewel without a portrait or without a speaker":
    var view = baseView()
    view.portraitSlot = -1
    check record(view).cursorQuads.len == 1   # only the arrow
    var view2 = baseView()
    view2.friendshipHearts = -1
    check record(view2).cursorQuads.len == 1
