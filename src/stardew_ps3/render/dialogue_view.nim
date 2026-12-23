## Drawing for the NPC dialogue box. Game rules stay in host/dialogue and
## ps3_main: page splitting, wrapping and the typewriter progress are decided
## there and handed over as flat values. This module owns only the geometry and
## the emission order, like menu_view and craft_view, so the host suite can
## capture the real scene without the console entry point.
##
## The box is vanilla's dialogueFont (SpriteFont1), so the line step is the
## font's own line height instead of a baked cell: the box grows with the font
## or lines would overlap.

import bones_rhi
import text

import ../ui/ui_scale
import ./[font, uv]

const
  ## Panel geometry shared with host/dialogue's pagination (the number of
  ## lines per page is derived from the tallest box).
  DialoguePanelW* = 760
  DialoguePanelMinH* = 180
  DialoguePanelMaxH* = 360
  ## DialogueBox places the box 64 px above the viewport bottom:
  ## y = Game1.uiViewport.Height - height - 64 (DialogueBox.cs:118, :409, :421,
  ## :443). 40 px was the port's own margin and sat 24 px too low.
  DialoguePanelBottom* = 64
  ## Text inset. Vanilla draws the dialogue at x + 8, y + 8 with the width
  ## minus the portrait area (DialogueBox.cs:908, :928); 28 was the port's own
  ## margin and pushed the text 20 px right.
  DialoguePadX* = 8
  ## The speaker line is drawn at py + 10 with SpriteFont1's 42 px line, so
  ## the header must reserve 10 + 42 + a small gap before the first body line.
  ## 40 px let the first body line overlap the speaker by 12 px.
  DialogueHeaderH* = 56
  DialogueHintH* = 44
  ## One body line step at 720p. SpriteFont1's effectiveLineSpacing is 42
  ## (assets/fonts/UiFont.json) and the dialogue draws it at scale 1, so this
  ## is both the painted step and the number host/dialogue paginates with.
  ## They used to disagree (host assumed 34), which let a "fits" page paint
  ## its last line under the advance hint.
  DialogueBodyLineH* = 42
  ## Shortest text-only box: header + one body line + the hint strip. A box
  ## with a portrait also has to clear the portrait column below.
  DialogueMinTextH* = DialogueHeaderH + DialogueBodyLineH + DialogueHintH
  ## Portrait column. DialogueBox draws the 64x64 face at 4x (256 px) on the
  ## RIGHT side of the box (DialogueBox.cs:686-706, `num = x + width - 448 + 4`),
  ## with the text on the left at width - 460 - 24 (:908, :928). The port's
  ## 760-wide 720p box uses half the portrait size, 128 px, which still fits
  ## the 180 px minimum height.
  DialoguePortraitSize* = 128
  DialoguePortraitGap* = 12
  DialoguePortraitTop* = 24
  ## Right margin of the portrait column (vanilla leaves 8 px to the edge the
  ## same way the text does).
  DialoguePortraitRight* = 8

proc dialogueInnerWidth*(hasPortrait: bool): int =
  ## Wrapping width shared by host/dialogue pagination and this renderer. The
  ## portrait column is only reserved when the session actually bound a
  ## portrait sheet, so host tests without assets keep the old width.
  DialoguePanelW - DialoguePadX * 2 -
    (if hasPortrait: DialoguePortraitSize + DialoguePortraitGap else: 0)

type
  DialogueView* = object
    screenWidth*, screenHeight*: int
    speaker*: string          ## header name; "" hides the header line
    lines*: seq[string]       ## the current page, already wrapped
    charsShown*: int          ## typewriter reveal (a newline counts as one)
    pageChars*: int           ## flat length of the page
    pageIndex*, pageCount*: int
    responses*: seq[string]   ## selectable answers ($q/$r/$y), shown after the
                              ## page text finishes typing
    selectedResponse*: int    ## highlighted answer (wraps in the host)
    responsesShown*: bool     ## draw the answer list instead of more pages
    portraitSlot*: int        ## -1 when no portrait sheet is bound
    portraitTexW*, portraitTexH*: int
    portraitIndex*: int       ## Dialogue.getPortraitIndex cell in the sheet
    ## LooseSprites/Cursors for the vanilla page arrow and friendship jewel
    ## (DialogueBox.cs:151,569-583,707-710). texW/H 0 = not bound, skip.
    cursorsSlot*, cursorsTexW*, cursorsTexH*: int
    ## Speaker hearts (friendship points div 250); -1 hides the jewel.
    friendshipHearts*: int
    ## Animation clock for the blinking arrow/jewel.
    animMs*: int

proc emitPortrait(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                  slot, texW, texH, srcX, srcY, dstX, dstY, dstSize: int) =
  ## One 64x64 portrait cell scaled into the dialogue box. Same texel-centre
  ## UV mapping as the shop portrait (render/menu_draw.emitIcon).
  if index >= maxCommands or slot < 0 or texW < 64 or texH < 64:
    return
  let mapped = spriteUv(srcX, srcY, 64, 64, texW, texH, RhiUvScale)
  if mapped.u1 <= mapped.u0 or mapped.v1 <= mapped.v0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, slot)
  command.x = int32(dstX)
  command.y = int32(dstY)
  command.w = int32(dstSize)
  command.h = int32(dstSize)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  command.color = 0xFFFFFFFF'u32
  table[int(index)] = command
  inc index

proc emitCell(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
              slot, texW, texH, srcX, srcY, srcW, srcH, dstX, dstY,
              dstW, dstH: int) =
  ## One arbitrary atlas cell (the page arrow and friendship jewel are 9x9 and
  ## 11x11 Cursors cells drawn at 4x, DialogueBox.cs:569-583, :707-710).
  if index >= maxCommands or slot < 0 or texW <= 0 or texH <= 0 or
     srcW <= 0 or srcH <= 0 or dstW <= 0 or dstH <= 0:
    return
  let mapped = spriteUv(srcX, srcY, srcW, srcH, texW, texH, RhiUvScale)
  if mapped.u1 <= mapped.u0 or mapped.v1 <= mapped.v0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, slot)
  command.x = int32(dstX)
  command.y = int32(dstY)
  command.w = int32(dstW)
  command.h = int32(dstH)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  command.color = 0xFFFFFFFF'u32
  table[int(index)] = command
  inc index

proc drawDialogueBox*(commands: ptr RhiCmd, count, maxCommands: cint,
                      view: DialogueView): cint =
  ## Modal NPC speech box. No portrait atlas yet (Wave 2 social core ships
  ## text only), so the header carries the speaker name where vanilla draws a
  ## face. Text is revealed one character per DialogueTypingFramesPerChar ticks
  ## by host/dialogue; the view only paints the revealed prefix.
  result = count
  if view.lines.len == 0 and view.responses.len == 0:
    return
  # Size the box to the full page, not the revealed prefix, so it does not
  # jump while typing. Pagination already capped the page to the line count
  # that fits the tallest box, so the computed height fits the min/max range.
  discard beginText(fontSprite)
  # Text is laid out in 720p UI space and rhiTextFont applies the UI scale
  # exactly once, so the scale here must be the 720p one: uiZoom of it would
  # multiply by the snap AND the scale (a 42 px line step became 126 at 150%).
  let bodySize = vanillaScale(fontSprite, 2)
  let hintSize = vanillaScale(fontSmall, 1)
  let bodyStep = DialogueBodyLineH
  # The 720p layout of the screen; every drawn rect is its uiPx image, so a
  # text origin stays in one space (720p) and the font maps it once.
  let uiW = uiScreenWidth(view.screenWidth)
  let uiH = uiScreenHeight(view.screenHeight)
  let hasPortrait = view.portraitSlot >= 0 and view.portraitTexW >= 64 and
                    view.portraitTexH >= 64
  let responseLines = if view.responsesShown: view.responses.len else: 0
  let neededH = DialogueHeaderH + (view.lines.len + responseLines) * bodyStep +
                DialogueHintH
  # A text-only box may shrink to its one-line minimum; a portrait box keeps
  # the 180 px floor so the 128 px face (top 24) always fits. The answer list
  # is uncapped in vanilla (heightForQuestions, DialogueBox.cs:334-338), so a
  # question box may grow past the speech cap up to the screen edge instead
  # of painting its last answer over the hint.
  let minH =
    if hasPortrait: max(DialoguePanelMinH, DialoguePortraitTop +
                        DialoguePortraitSize + 8)
    else: DialogueMinTextH
  let maxH =
    if responseLines > 0: max(DialoguePanelMaxH, uiH - DialoguePanelBottom - 8)
    else: DialoguePanelMaxH
  let panelH720 = clamp(neededH, minH, maxH)
  let px720 = (uiW - DialoguePanelW) div 2
  let py720 = max(8, uiH - panelH720 - DialoguePanelBottom)
  let panelW = cint(uiPx(DialoguePanelW))
  let panelH = cint(uiPx(panelH720))
  let px = cint(uiPx(px720))
  let py = cint(uiPx(py720))
  # Panel body + gold border strips, matching the shop chrome palette.
  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                        panelW, panelH, 0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py,
                       panelW, cint(uiPx(4)), 0xFFC8A050'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(uiPx(4)), panelW, cint(uiPx(4)),
                       0xFFC8A050'u32))
  # Portrait column: the 64x64 face cell scaled to 128 px, matching the
  # 4x/1240-wide vanilla box at half size (DialogueBox.cs:697-706). Text shifts
  # right by the same reservation dialogueInnerWidth computes.
  # Vanilla keeps the text on the left and the portrait on the right
  # (DialogueBox.cs:686-706, :908, :928); dialogueInnerWidth reserves the
  # same portrait column.
  let textX720 = px720 + DialoguePadX
  if hasPortrait:
    let columns = max(1, view.portraitTexW div 64)
    let rows = max(1, view.portraitTexH div 64)
    let cell = if view.portraitIndex >= 0 and
                  view.portraitIndex < columns * rows:
                 view.portraitIndex else: 0
    let srcX = (cell mod columns) * 64
    let srcY = (cell div columns) * 64
    var portraitCount = result
    emitPortrait(commands, portraitCount, maxCommands, view.portraitSlot,
                 view.portraitTexW, view.portraitTexH, srcX, srcY,
                 int(uiPx(px720 + DialoguePanelW - DialoguePortraitRight -
                          DialoguePortraitSize)),
                 int(uiPx(py720 + DialoguePortraitTop)),
                 int(uiPx(DialoguePortraitSize)))
    result = portraitCount
  if view.speaker.len > 0:
    result = textCmds(commands, result, maxCommands, fontSprite,
                      cint(textX720), cint(py720 + 10),
                      view.speaker, cint(bodySize), 0xFFFFE0A0'u32)
  # Body text: the page is pre-wrapped, so the typewriter only reveals whole
  # lines plus a prefix of the line it is currently typing. That keeps the line
  # breaks stable and avoids re-wrapping every frame; only the partially
  # revealed line allocates a substring.
  var remaining = min(view.charsShown, view.pageChars)
  var y = py720 + DialogueHeaderH
  for line in view.lines:
    if remaining <= 0:
      break
    let visible = min(line.len, remaining)
    let text = if visible >= line.len: line else: line[0 ..< visible]
    result = textCmds(commands, result, maxCommands, fontSprite,
                      cint(textX720), cint(y), text,
                      cint(bodySize), 0xFFFFFFFF'u32)
    remaining -= line.len + 1
    y += bodyStep
  # Answers: one line each. Vanilla draws the selected answer inside a texture
  # box (x + 4, num - 8, width - 8, height + 16) and dims the others to 60%
  # alpha (DialogueBox.cs:896-906); the port has no 9-slice cursor box here, so
  # the highlight is a translucent fill on the same rect. Text is plain white
  # like SpriteText.drawString, not a coloured prefix.
  if view.responsesShown:
    for i, response in view.responses:
      let selected = i == view.selectedResponse
      if selected:
        let hlX = px720 + 4
        let hlY = y - 8
        result = cint(uiBlend(commands, int(result), int(maxCommands),
                              cint(uiPx(hlX)), cint(uiPx(hlY)),
                              cint(uiSpan(hlX, hlX + DialoguePanelW - 8)),
                              cint(uiSpan(hlY, hlY + bodyStep + 16)),
                              0x33FFF0C0'u32))
      result = textCmds(commands, result, maxCommands, fontSprite,
                        cint(textX720), cint(y), response,
                        cint(bodySize),
                        if selected: 0xFFFFFFFF'u32 else: 0x99FFFFFF'u32)
      y += bodyStep
  # Advance hint appears once every glyph is on screen; show the page counter
  # when the line split into more than one page.
  if view.charsShown >= view.pageChars:
    let hint =
      if view.responsesShown:
        "Cross: choose"
      elif view.pageCount > 1:
        $(view.pageIndex + 1) & "/" & $view.pageCount & "  Cross >>"
      else:
        "Cross >>"
    let hintW = rhiTextWidth(fontOf(fontSmall), hint, hintSize, 1, 1)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(px720 + DialoguePanelW - DialoguePadX - hintW),
                      cint(py720 + panelH720 - 32), hint,
                      cint(hintSize), 0xFFB0A898'u32)
  # Vanilla page arrow (DialogueBox.cs:569-583): Cursors (232,346,9,9), six
  # 90 ms frames at 4x, moved left of the portrait area when one is drawn.
  if view.charsShown >= view.pageChars and not view.responsesShown and
     view.pageCount > 1 and view.cursorsTexW > 0 and view.cursorsTexH > 0:
    let frame = (view.animMs div 90) mod 6
    let shift = if hasPortrait: 160 else: 0
    emitCell(commands, result, maxCommands, view.cursorsSlot,
             view.cursorsTexW, view.cursorsTexH, 232 + frame * 9, 346, 9, 9,
             int(uiPx(px720 + DialoguePanelW - 40 - shift)),
             int(uiPx(py720 + panelH720 - 40)), int(uiPx(36)), int(uiPx(36)))
  # Friendship jewel (DialogueBox.cs:151, :707-710): an 11x11 Cursors cell at
  # 4x at (x + width - 64, y + 256) while a portrait is shown. Ten hearts use
  # the static cell; otherwise the cell blinks and the row follows half-hearts.
  if hasPortrait and not view.responsesShown and view.friendshipHearts >= 0 and
     view.cursorsTexW > 0 and view.cursorsTexH > 0:
    var sx = 269
    var sy = 494
    if view.friendshipHearts < 10:
      sx = max(140, 140 + ((view.animMs mod 1000) div 250) * 11)
      sy = max(532, 532 + (view.friendshipHearts div 2) * 11)
    emitCell(commands, result, maxCommands, view.cursorsSlot,
             view.cursorsTexW, view.cursorsTexH, sx, sy, 11, 11,
             int(uiPx(px720 + DialoguePanelW - 64)), int(uiPx(py720 + 256)),
             int(uiPx(44)), int(uiPx(44)))
