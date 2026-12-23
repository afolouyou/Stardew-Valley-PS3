## Wave 18: the shared cursor tooltip (render/tooltip.nim).
##
## Vanilla builds the hover box in IClickableMenu.drawHoverText
## (IClickableMenu.cs:996-1414): the width follows the longest line, and the
## box flips left/up when it would leave the viewport. These tests pin the wrap
## and the clamp without a renderer.

import std/[strutils, unittest]

import bones_rhi
import stardew_ps3/render/tooltip

proc measure10(text: string): int =
  ## Deterministic stand-in for the SmallFont measurement: 10 px per glyph.
  text.len * 10

suite "wave18 generic tooltip":
  test "wrap keeps whole words and respects the width":
    let lines = wrapLine("Current Funds: 1334g", 120, measure10)
    check lines.len == 2
    for line in lines:
      check line.len * 10 <= 120 or line.split(' ').len == 1
      check line.len > 0

  test "an overlong single word stays whole":
    let lines = wrapLine("Supercalifragilisticexpialidocious", 60, measure10)
    check lines == @["Supercalifragilisticexpialidocious"]

  test "empty text yields one empty line":
    check wrapLine("", 100, measure10) == @[""]

  test "tooltipLines wraps every source line in order":
    let lines = tooltipLines(["Farm: Granja", "Current Funds: 1334g"], 100,
                             measure10)
    check lines[0] == "Farm:"
    check lines[^1] == "1334g"

  test "the box grows with the longest line":
    let box = tooltipLayout(["ab", "abcdef"], 100, 100, 1280, 720, 14,
                            measure = measure10)
    check box.w == 6 * 10 + TooltipPadX * 2
    check box.h == TooltipPadY * 2 + 2 * 14 + TooltipLineGap

  test "the box flips left and up near the right/bottom edges":
    let box = tooltipLayout(["abcdefghij"], 1270, 700, 1280, 720, 14,
                            measure = measure10)
    check box.x + box.w <= 1270
    check box.y + box.h <= 700

  test "the box always stays inside the viewport":
    for anchor in [(0, 0), (640, 360), (1279, 719), (1279, 0), (0, 719)]:
      let box = tooltipLayout(["a very long line of text here", "second"],
                              anchor[0], anchor[1], 1280, 720, 14,
                              measure = measure10)
      check box.x >= 0
      check box.y >= 0
      check box.x + box.w <= 1280
      check box.y + box.h <= 720

  test "emission writes the backdrop, the rule and one text per line":
    var buffer = newSeq[RhiCmd](256)
    let lines = @["Parsnip", "x5"]
    let box = tooltipLayout(lines, 40, 40, 1280, 720, 14, measure = measure10)
    let count = int(tooltipCmds(addr buffer[0], 0, cint(buffer.len), box, lines,
                               14))
    # 1 backdrop + 1 top rule + 2 text lines.
    check count >= 4
    check count < 256
    for i in 0 ..< count:
      check int(buffer[i].x) >= box.x - 1
      check int(buffer[i].y) >= box.y - 1
      check int(buffer[i].x) + int(buffer[i].w) <= box.x + box.w + 1
      check int(buffer[i].y) + int(buffer[i].h) <= box.y + box.h + 1
