## Drawing for the mailbox letter viewer.
##
## Text-only like the quest panel: it paints one page of already-wrapped lines
## with the font atlas the HUD owns, so it needs no texture slot and cannot
## overflow the 15-slot budget. Pagination lives in ui/letter_view.nim.

import bones_rhi

import ../ui/[letter_view, ui_scale]
import ./font

type
  LetterView* = object
    screenWidth*, screenHeight*: int
    title*: string
    lines*: seq[string]
    page*, pageCount*: int

proc drawLetterView*(commands: ptr RhiCmd, count, maxCommands: cint,
                     view: LetterView): cint =
  result = count
  let panelW = cint(uiPx(760))
  let panelH = cint(uiPx(520))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
  # Parchment-ish letter card, matching the quest panel's chrome so the two
  # modals read as one family.
  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                        panelW, panelH, 0xE0302820'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py,
                       panelW, cint(uiPx(4)), 0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(uiPx(4)), panelW, cint(uiPx(4)),
                       0xFFC8A060'u32))
  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(uiPx(24)), py + cint(uiPx(14)), view.title,
                    cint(titleSize), 0xFFFFE0A0'u32)
  let bodySize = vanillaScale(fontSmall, 2)
  var y = py + cint(uiPx(66))
  for line in view.lines:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(26)), y, line, cint(bodySize),
                      0xFFFFFFFF'u32)
    y += cint(uiPx(46))
  let indicator = $(view.page + 1) & "/" & $max(1, view.pageCount)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + panelW - cint(uiPx(90)), py + panelH - cint(uiPx(64)),
                    indicator, cint(vanillaScale(fontSmall, 1)),
                    0xFFB0A898'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(uiPx(24)), py + panelH - cint(uiPx(32)),
                    "D-pad page   Cross next   Circle close",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
