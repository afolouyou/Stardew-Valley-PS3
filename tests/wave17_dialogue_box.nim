## Wave 17 dialogue box: the painted geometry and the pagination that feeds it
## must share one grid, and nothing may leave the panel or overlap.
##
## Anchors (checked against the decompilation):
##   DialogueBox.cs:118,409,421,443   y = viewport height - height - 64
##   DialogueBox.cs:113,414,430      x = centred, width <= 1240
##   DialogueBox.cs:908,928          body text at x + 8, y + 8
##   DialogueBox.cs:896-906          selected answer box + 60% dim
##   DialogueBox.cs:334-338          question height = text + answers + 40
##   UiFont.json                     SpriteFont1 effectiveLineSpacing = 42

import std/[sequtils, unittest]

import bones_rhi
import text

import stardew_ps3/render/[dialogue_view, font, texture]
import stardew_ps3/ui/[dialogue, ui_scale]
import stardew_ps3/host/dialogue

const
  FontSlotLocal = 11
  PortraitSlotLocal = 9

proc fixtureFont(atlasY, glyphH, lineH: int): RhiFont =
  ## Printable ASCII in an 8x(glyphH) cell with an 8 px advance, so a text
  ## quad's height is exactly the glyph height the layout must clear.
  result = RhiFont(atlasSlot: FontSlotLocal, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: lineH, ascent: lineH - 2)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * glyphH),
      w: 8, h: int32(glyphH), xOffset: 0, yOffset: 0, xAdvance: 8)

proc installFixtureFonts() =
  ## Real line heights (SmallFont 28, SpriteFont1 42) so the layout numbers
  ## under test are the ones the game uses.
  let atlas = Texture(width: 128, height: 400,
                      rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272, glyphH = 10, lineH = 28),
              atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0, glyphH = 40, lineH = 42),
              atlas)

proc record(view: DialogueView, width = 1280, height = 720): seq[RhiCmd] =
  var sized = view
  sized.screenWidth = width
  sized.screenHeight = height
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let count = int(drawDialogueBox(addr buffer[0], 0, cint(buffer.len), sized))
  buffer[0 ..< count]

proc textQuads(cmds: seq[RhiCmd]): seq[RhiCmd] =
  cmds.filterIt(rhiKind(it.kind) == RhiKindTexturedQuadAlpha and
                rhiCmdSlot(it.kind) == FontSlotLocal)

proc blends(cmds: seq[RhiCmd]): seq[RhiCmd] =
  cmds.filterIt(rhiKind(it.kind) == RhiKindBlendRect)

proc lineYs(quads: seq[RhiCmd]): seq[int32] =
  ## One entry per painted text line. Glyphs of a line are emitted together at
  ## the same y, so consecutive duplicates collapse.
  for q in quads:
    if result.len == 0 or result[^1] != q.y:
      result.add q.y

proc fullPage(view: var DialogueView) =
  ## Reveal every line: the typewriter only paints lines while chars remain,
  ## so a short pageChars would hide the tail of the page.
  var chars = 0
  for line in view.lines:
    chars += line.len + 1
  view.charsShown = chars
  view.pageChars = chars

proc baseView(): DialogueView =
  DialogueView(screenWidth: 1280, screenHeight: 720, speaker: "Abigail",
               lines: @["Hello there."], charsShown: 12, pageChars: 12,
               pageIndex: 0, pageCount: 1)

suite "wave17 dialogue box geometry":
  test "pagination and painting share one line step":
    # The stale 34 px host guess let a 7-line page paint its last line under
    # the hint; both sides now read the renderer's 42 px step.
    check DialogueBodyLineH == 42
    check DialogueLineH == DialogueBodyLineH
    check DialogueMaxLines ==
      (DialoguePanelMaxH - DialogueHeaderH - DialogueHintH) div DialogueBodyLineH
    # Six lines plus header and hint still fit the tallest box.
    check DialogueHeaderH + DialogueMaxLines * DialogueBodyLineH +
          DialogueHintH <= DialoguePanelMaxH

  test "box sits 64 px above the bottom and is centred at 720p and 1080p":
    installFixtureFonts()
    for (width, height) in [(1280, 720), (1920, 1080)]:
      setUiScaleForScreenHeight(height)
      defer: setUiScaleForScreenHeight(720)
      let cmds = record(baseView(), width, height)
      let panel = cmds[0]
      check rhiKind(panel.kind) == RhiKindBlendRect
      let uiW = uiScreenWidth(width)
      let uiH = uiScreenHeight(height)
      check panel.x == int32(uiPx((uiW - DialoguePanelW) div 2))
      # DialogueBox.cs:118: y = viewport height - height - 64.
      check panel.y + panel.h == int32(uiPx(uiH - DialoguePanelBottom))
      for c in cmds:
        check c.x >= 0
        check c.y >= 0
        check c.x + c.w <= int32(width)
        check c.y + c.h <= int32(height)

  test "body lines never overlap the speaker, each other, or the hint":
    installFixtureFonts()
    var view = baseView()
    view.lines = @["line one", "line two", "line three", "line four",
                   "line five", "line six"]
    fullPage(view)
    let ys = lineYs(textQuads(record(view)))
    # speaker, six body lines, hint
    check ys.len == 1 + view.lines.len + 1
    const glyphH = 40          # fixture SpriteFont1 glyph height
    check ys[1] >= ys[0] + glyphH
    for i in 2 .. view.lines.len:
      check ys[i] - ys[i - 1] >= glyphH
    check ys[^1] >= ys[^2] + glyphH

  test "text stays inside the panel's padded column":
    installFixtureFonts()
    let view = baseView()
    let cmds = record(view)
    let panel = cmds[0]
    let px720 = (uiScreenWidth(1280) - DialoguePanelW) div 2
    for q in textQuads(cmds):
      check q.x >= int32(uiPx(px720 + DialoguePadX))
      check q.x + q.w <= int32(uiPx(px720 + DialoguePanelW - DialoguePadX))

  test "a text-only box shrinks to its one-line minimum":
    installFixtureFonts()
    let cmds = record(baseView())
    # One line needs header + line + hint, not the 180 px portrait floor.
    check cmds[0].h == int32(uiPx(DialogueMinTextH))

  test "the portrait column keeps its 128 px reservation":
    installFixtureFonts()
    var view = baseView()
    view.portraitSlot = PortraitSlotLocal
    view.portraitTexW = 128
    view.portraitTexH = 320
    view.portraitIndex = 1
    let cmds = record(view)
    let portrait = cmds.filterIt(rhiKind(it.kind) == RhiKindTexturedQuadAlpha and
                                rhiCmdSlot(it.kind) == PortraitSlotLocal)
    check portrait.len == 1
    let px720 = (uiScreenWidth(1280) - DialoguePanelW) div 2
    # DialogueBox.cs:686-706 keeps the portrait on the right edge.
    check portrait[0].x ==
      int32(uiPx(px720 + DialoguePanelW - DialoguePortraitRight -
                 DialoguePortraitSize))
    check portrait[0].w == int32(uiPx(DialoguePortraitSize))
    check DialoguePortraitSize == 128
    # Body text stays on the left of the 128 px face.
    let firstText = textQuads(cmds)[0]
    check firstText.x + firstText.w <= portrait[0].x

  test "answers grow the panel instead of running under the hint":
    installFixtureFonts()
    var view = baseView()
    view.lines = @["l1", "l2", "l3", "l4", "l5", "l6"]
    view.responses = @["Yes", "No", "Maybe", "Later", "Never"]
    view.responsesShown = true
    view.selectedResponse = 4
    fullPage(view)
    let cmds = record(view)
    let ys = lineYs(textQuads(cmds))
    # speaker, six body lines, five answers, hint
    check ys.len == 1 + 6 + 5 + 1
    let lastAnswerY = ys[^2]
    check ys[^1] >= lastAnswerY + 40
    # Vanilla draws the selected answer inside a box (width - 8, height + 16);
    # the port's translucent fill must cover exactly that selected row.
    let highlight = blends(cmds).filterIt(
      it.h == int32(uiSpan(0, DialogueBodyLineH + 16)))
    check highlight.len == 1
    check highlight[0].w == int32(uiSpan(0, DialoguePanelW - 8))
    check highlight[0].y == lastAnswerY - int32(uiPx(8))

  test "a page is capped at the lines the box can paint":
    let measure = proc(s: string): int = s.len * 40
    let long = "one two three four five six seven eight nine ten eleven twelve " &
               "thirteen fourteen fifteen sixteen seventeen eighteen"
    let pages = paginatePages(@[long], dialogueInnerWidth(false),
                              DialogueMaxLines, measure)
    check pages.len > 1
    for page in pages:
      check page.len <= DialogueMaxLines
