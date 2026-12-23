## Drawing for the mailbox letter viewer.
##
## Text-only like the quest panel: it paints one page of already-wrapped lines
## with the font atlas the HUD owns, so it needs no texture slot and cannot
## overflow the 15-slot budget. Pagination lives in ui/letter_view.nim.

import bones_rhi

import ../ui/[letter_view, ui_scale]
import ./[font, uv]

type
  LetterView* = object
    screenWidth*, screenHeight*: int
    title*: string
    lines*: seq[string]
    page*, pageCount*: int
    ## LooseSprites/Cursors for the back/forward buttons
    ## (LetterViewerMenu.cs:93,98: 12x11 cells at 352/365,495 drawn 4x).
    ## texW/H 0 = not bound, skip.
    cursorsSlot*, cursorsTexW*, cursorsTexH*: int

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
  # Back/forward buttons, bottom corners (48x44 at 4x). The inactive side is
  # dimmed.
  if view.cursorsTexW > 0 and view.cursorsTexH > 0:
    for forward in [false, true]:
      let active = if forward: view.page + 1 < view.pageCount else: view.page > 0
      let bx = (if forward: px + panelW - cint(uiPx(32 + 48))
                else: px + cint(uiPx(32)))
      let by = py + panelH - cint(uiPx(32 + 64))
      let cellX = if forward: 365 else: 352
      let mapped = spriteUv(cellX, 495, 12, 11, view.cursorsTexW,
                           view.cursorsTexH, RhiUvScale)
      if mapped.u1 > mapped.u0 and mapped.v1 > mapped.v0:
        let table = cast[ptr UncheckedArray[RhiCmd]](commands)
        var command = table[int(result)]
        command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha,
                                   view.cursorsSlot)
        command.x = int32(bx)
        command.y = int32(by)
        command.w = int32(uiPx(48))
        command.h = int32(uiPx(44))
        command.u0 = mapped.u0
        command.v0 = mapped.v0
        command.u1 = mapped.u1
        command.v1 = mapped.v1
        command.color = (if active: 0xFFFFFFFF'u32 else: 0x60FFFFFF'u32)
        table[int(result)] = command
        inc result
  let indicator = $(view.page + 1) & "/" & $max(1, view.pageCount)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + panelW - cint(uiPx(90)), py + panelH - cint(uiPx(64)),
                    indicator, cint(vanillaScale(fontSmall, 1)),
                    0xFFB0A898'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(uiPx(24)), py + panelH - cint(uiPx(32)),
                    "D-pad page   Cross next   Circle close",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
