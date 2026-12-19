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
import ./font

const
  ## Panel geometry shared with host/dialogue's pagination (the number of
  ## lines per page is derived from the tallest box).
  DialoguePanelW* = 760
  DialoguePanelMinH* = 180
  DialoguePanelMaxH* = 360
  DialoguePanelBottom* = 40
  DialoguePadX* = 28
  ## The speaker line is drawn at py + 10 with SpriteFont1's 42 px line, so
  ## the header must reserve 10 + 42 + a small gap before the first body line.
  ## 40 px let the first body line overlap the speaker by 12 px.
  DialogueHeaderH* = 56
  DialogueHintH* = 44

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
  # 720p line step: fontLineHeight is the raw metric; lineHeight() would
  # already carry the UI scale and get scaled again here.
  let bodyStep = fontLineHeight(fontSprite) * bodySize
  let responseLines = if view.responsesShown: view.responses.len else: 0
  let neededH = DialogueHeaderH + (view.lines.len + responseLines) * bodyStep +
                DialogueHintH
  let panelH720 = clamp(neededH, DialoguePanelMinH, DialoguePanelMaxH)
  # The 720p layout of the screen; every drawn rect is its uiPx image, so a
  # text origin stays in one space (720p) and the font maps it once.
  let uiW = uiScreenWidth(view.screenWidth)
  let uiH = uiScreenHeight(view.screenHeight)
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
  if view.speaker.len > 0:
    result = textCmds(commands, result, maxCommands, fontSprite,
                      cint(px720 + DialoguePadX), cint(py720 + 10),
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
                      cint(px720 + DialoguePadX), cint(y), text,
                      cint(bodySize), 0xFFFFFFFF'u32)
    remaining -= line.len + 1
    y += bodyStep
  # Answers: one line each, the selected one highlighted with a '>' prefix and
  # the warm header colour, like the vanilla response list. They share the
  # body font and step so the panel height above is exact.
  if view.responsesShown:
    for i, response in view.responses:
      let selected = i == view.selectedResponse
      let label = (if selected: "> " else: "  ") & response
      result = textCmds(commands, result, maxCommands, fontSprite,
                        cint(px720 + DialoguePadX), cint(y), label,
                        cint(bodySize),
                        if selected: 0xFFFFE0A0'u32 else: 0xFFD8D0C0'u32)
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
