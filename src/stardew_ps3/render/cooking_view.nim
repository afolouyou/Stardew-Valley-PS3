## Pure drawing for the cooking / fridge overlay.
##
## Same split as craft_view: the host resolves game state (known recipes,
## ingredient ownership, fridge rows) into flat values and this module owns
## geometry and command emission only. Command budget stays well under the
## 8192 FIFO: a frame is one panel, a title, at most 7 rows, a clipped detail
## block and three footer lines.
##
## Layout is expressed in 720p UI space. Quad rects are mapped to the screen
## through uiPx/uiSpan; text origins stay in UI space because textCmds applies
## the UI scale to the origin itself. Every text line is fitted to its column,
## so nothing can cross the panel border at 100% or 150%.

import bones_rhi

import ../ui/ui_scale
import ./font
import ./ui_metrics
export ui_metrics

type
  CookingRowView* = object
    label*: string
    known*: bool
    ready*: bool
    count*: int

  CookingLineView* = object
    label*: string
    owned*: int
    count*: int

  CookingMenuView* = object
    screenWidth*, screenHeight*: int
    title*: string
    rows*: seq[CookingRowView]
    cursor*: int
    scroll*: int
    detailTitle*: string
    detailLines*: seq[CookingLineView]
    heldLabel*: string
    notice*: string
    footer*: string

const
  Pad* = 24
  TitleTop* = 16
  ListTop* = 56
  ListRows* = CraftVisibleRows        ## 7 rows at CraftRowH
  RuleTop* = 330
  DetailTitleTop* = 338
  ## Footer block, bottom-up: the hint, the notice above it and the held item
  ## above that. The detail block is clipped to end above all three.
  FooterTop* = CraftPanelH - 28
  NoticeTop* = CraftPanelH - 50
  HeldTop* = CraftPanelH - 72

proc fitLine(kind: FontKind, text: string, maxWidth, scale: int): string =
  ## Trims a line to the available pixel width with an ASCII ellipsis.
  if maxWidth <= 0 or text.len == 0:
    return ""
  if textWidth(kind, text, scale) <= maxWidth:
    return text
  var shortened = text
  while shortened.len > 1 and
      textWidth(kind, shortened & "..", scale) > maxWidth:
    shortened.setLen(shortened.len - 1)
  shortened & ".."

proc drawCookingMenu*(commands: ptr RhiCmd, count, maxCommands: cint,
                      view: CookingMenuView): cint =
  result = count
  let panelW = cint(uiPx(CraftPanelW))
  let panelH = cint(uiPx(CraftPanelH))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
  ## Text-space origin and inner right edge (720p UI units).
  let ux = uiScreenWidth(int(px))
  let uy = uiScreenHeight(int(py))
  let rightUi = ux + CraftPanelW - Pad
  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                        panelW, panelH, 0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py,
                       panelW, cint(uiPx(4)), 0xFFC8A050'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(uiPx(4)), panelW, cint(uiPx(4)),
                       0xFFC8A050'u32))
  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  let rowSize = vanillaScale(fontSmall, 2)
  let smallSize = vanillaScale(fontSmall, 1)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    cint(ux + Pad), cint(uy + TitleTop),
                    fitLine(fontSprite, view.title,
                            uiSpan(ux + Pad, rightUi), titleSize),
                    cint(titleSize), 0xFFFFE0A0'u32)

  let last = min(view.scroll + ListRows, view.rows.len)
  for i in view.scroll ..< last:
    let row = view.rows[i]
    let slot = i - view.scroll
    let y = py + cint(uiPx(ListTop + slot * CraftRowH))
    let rowUiY = uy + ListTop + slot * CraftRowH
    let highlighted = i == view.cursor
    if highlighted:
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            px + cint(uiPx(12)), y - cint(uiPx(4)),
                            panelW - cint(uiPx(24)), cint(uiPx(36)),
                            0x40FFFFFF'u32))
    # Right-aligned status columns; the label gets whatever they leave.
    let readyText = if row.ready: "Ready" else: "Missing"
    let readyW = textWidth(fontSmall, readyText, rowSize)
    let readyUiX = rightUi - uiScreenWidth(readyW)
    var countUiX = readyUiX - 16
    if row.count > 1:
      let countW = textWidth(fontSmall, "x" & $row.count, rowSize)
      countUiX = readyUiX - 16 - uiScreenWidth(countW)
    let label = if row.known: row.label else: row.label & "  (not learned)"
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(ux + Pad), cint(rowUiY),
                      fitLine(fontSmall, label,
                              uiSpan(ux + Pad, countUiX - 8), rowSize),
                      cint(rowSize),
                      if not row.known: 0xFF807870'u32
                      elif highlighted: 0xFFFFFFFF'u32
                      else: 0xFFD0C0A8'u32)
    if row.count > 1:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        cint(countUiX), cint(rowUiY), "x" & $row.count,
                        cint(rowSize),
                        if highlighted: 0xFFFFFFFF'u32 else: 0xFFD0C0A8'u32)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(readyUiX), cint(rowUiY), readyText, cint(rowSize),
                      if row.ready: 0xFF80E080'u32 else: 0xFFE08080'u32)

  # Scroll indicator for the recipe/fridge list.
  if view.rows.len > ListRows:
    let trackX = px + panelW - cint(uiPx(14))
    let trackY = py + cint(uiPx(ListTop))
    let trackH = uiPx(ListRows * CraftRowH)
    let thumbH = max(uiPx(24), trackH * ListRows div view.rows.len)
    let denom = max(1, view.rows.len - ListRows)
    let thumbY = trackY + (trackH - thumbH) * view.scroll div denom
    result = cint(uiFill(commands, int(result), int(maxCommands),
                         trackX, trackY, cint(uiPx(4)), cint(trackH),
                         0x30301808'u32))
    result = cint(uiFill(commands, int(result), int(maxCommands),
                         trackX, cint(thumbY), cint(uiPx(4)), cint(thumbH),
                         0xA0C8A050'u32))

  result = cint(uiFill(commands, int(result), int(maxCommands),
                       px + cint(uiPx(16)), py + cint(uiPx(RuleTop)),
                       panelW - cint(uiPx(32)), cint(uiPx(2)),
                       0x60C8A050'u32))
  if view.detailTitle.len > 0:
    result = textCmds(commands, result, maxCommands, fontSprite,
                      cint(ux + Pad), cint(uy + DetailTitleTop),
                      fitLine(fontSprite, view.detailTitle,
                              uiSpan(ux + Pad, rightUi), titleSize),
                      cint(titleSize), 0xFFFFE0A0'u32)
    let ingStep = fontLineHeight(fontSmall) * rowSize
    let detailTop = DetailTitleTop + fontLineHeight(fontSprite) * titleSize + 2
    var lineY = uy + detailTop
    # The detail block may grow down to whichever footer line is actually
    # drawn, so a short recipe keeps more ingredients visible.
    let detailBottom =
      if view.heldLabel.len > 0: HeldTop - 6
      elif view.notice.len > 0: NoticeTop - 6
      else: FooterTop - 6
    let maxLines = max(0, (detailBottom - detailTop) div max(1, ingStep))
    var drawn = 0
    for line in view.detailLines:
      if drawn >= maxLines:
        break
      result = textCmds(commands, result, maxCommands, fontSmall,
                        cint(ux + 32), cint(lineY),
                        fitLine(fontSmall,
                                line.label & "   " & $line.owned & "/" &
                                $line.count,
                                uiSpan(ux + 32, rightUi), rowSize),
                        cint(rowSize),
                        if line.owned >= line.count: 0xFF80E080'u32
                        else: 0xFFE08080'u32)
      lineY += ingStep
      inc drawn
  if view.heldLabel.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(ux + Pad), cint(uy + HeldTop),
                      fitLine(fontSmall, "Held: " & view.heldLabel,
                              uiSpan(ux + Pad, rightUi), smallSize),
                      cint(smallSize), 0xFFFFE0A0'u32)
  if view.notice.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      cint(ux + Pad), cint(uy + NoticeTop),
                      fitLine(fontSmall, view.notice,
                              uiSpan(ux + Pad, rightUi), smallSize),
                      cint(smallSize), 0xFFE08080'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    cint(ux + Pad), cint(uy + FooterTop),
                    fitLine(fontSmall, view.footer,
                            uiSpan(ux + Pad, rightUi), smallSize),
                    cint(smallSize), 0xFFB0A898'u32)
