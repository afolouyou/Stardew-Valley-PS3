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
  DialogueHeaderH* = 40
  DialogueHintH* = 44

type
  DialogueView* = object
    screenWidth*, screenHeight*: int
    speaker*: string          ## header name; "" hides the header line
    lines*: seq[string]       ## the current page, already wrapped
    charsShown*: int          ## typewriter reveal (a newline counts as one)
    pageChars*: int           ## flat length of the page
    pageIndex*, pageCount*: int

proc drawDialogueBox*(commands: ptr RhiCmd, count, maxCommands: cint,
                      view: DialogueView): cint =
  ## Modal NPC speech box. No portrait atlas yet (Wave 2 social core ships
  ## text only), so the header carries the speaker name where vanilla draws a
  ## face. Text is revealed one character per DialogueTypingFramesPerChar ticks
  ## by host/dialogue; the view only paints the revealed prefix.
  result = count
  if view.lines.len == 0:
    return
  let panelW = cint(uiPx(DialoguePanelW))
  # Size the box to the full page, not the revealed prefix, so it does not
  # jump while typing. Pagination already capped the page to the line count
  # that fits the tallest box, so the computed height fits the min/max range.
  discard beginText(fontSprite)
  let bodySize = uiZoom(vanillaScale(fontSprite, 2))
  let bodyStep = lineHeight(fontSprite, bodySize)
  let neededH = uiPx(DialogueHeaderH) + view.lines.len * bodyStep +
                uiPx(DialogueHintH)
  let panelH = cint(clamp(neededH, uiPx(DialoguePanelMinH),
                          uiPx(DialoguePanelMaxH)))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint(max(uiPx(8), view.screenHeight - int(panelH) -
                        uiPx(DialoguePanelBottom)))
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
                      px + cint(uiPx(DialoguePadX)), py + cint(uiPx(10)),
                      view.speaker, cint(bodySize), 0xFFFFE0A0'u32)
  # Body text: the page is pre-wrapped, so the typewriter only reveals whole
  # lines plus a prefix of the line it is currently typing. That keeps the line
  # breaks stable and avoids re-wrapping every frame; only the partially
  # revealed line allocates a substring.
  var remaining = min(view.charsShown, view.pageChars)
  var y = py + cint(uiPx(DialogueHeaderH))
  for line in view.lines:
    if remaining <= 0:
      break
    let visible = min(line.len, remaining)
    let text = if visible >= line.len: line else: line[0 ..< visible]
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(uiPx(DialoguePadX)), y, text, cint(bodySize),
                      0xFFFFFFFF'u32)
    remaining -= line.len + 1
    y += cint(bodyStep)
  # Advance hint appears once every glyph is on screen; show the page counter
  # when the line split into more than one page.
  if view.charsShown >= view.pageChars:
    let hint =
      if view.pageCount > 1:
        $(view.pageIndex + 1) & "/" & $view.pageCount & "  Cross >>"
      else:
        "Cross >>"
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + panelW - cint(uiPx(160)),
                      py + panelH - cint(uiPx(32)), hint,
                      cint(uiZoom(vanillaScale(fontSmall, 1))),
                      0xFFB0A898'u32)
