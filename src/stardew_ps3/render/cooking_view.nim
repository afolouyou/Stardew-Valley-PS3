## Pure drawing for the cooking / fridge overlay.
##
## Same split as craft_view: the host resolves game state (known recipes,
## ingredient ownership, fridge rows) into flat values and this module owns
## geometry and command emission only. Command budget stays well under the
## 8192 FIFO: a frame is one panel, a title, at most 7 rows and 7 detail lines.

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

proc drawCookingMenu*(commands: ptr RhiCmd, count, maxCommands: cint,
                      view: CookingMenuView): cint =
  result = count
  let panelW = cint(uiPx(CraftPanelW))
  let panelH = cint(uiPx(CraftPanelH))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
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
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(uiPx(24)), py + cint(uiPx(16)), view.title,
                    cint(titleSize), 0xFFFFE0A0'u32)

  let last = min(view.scroll + CraftVisibleRows, view.rows.len)
  for i in view.scroll ..< last:
    let row = view.rows[i]
    let y = py + cint(uiPx(56 + (i - view.scroll) * CraftRowH))
    let highlighted = i == view.cursor
    if highlighted:
      result = cint(uiBlend(commands, int(result), int(maxCommands),
                            px + cint(uiPx(12)), y - cint(uiPx(4)),
                            panelW - cint(uiPx(24)), cint(uiPx(36)),
                            0x40FFFFFF'u32))
    let label = if row.known: row.label else: row.label & "  (not learned)"
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), y, label, cint(rowSize),
                      if not row.known: 0xFF807870'u32
                      elif highlighted: 0xFFFFFFFF'u32
                      else: 0xFFD0C0A8'u32)
    if row.count > 1:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + panelW - cint(uiPx(250)), y, "x" & $row.count,
                        cint(rowSize),
                        if highlighted: 0xFFFFFFFF'u32 else: 0xFFD0C0A8'u32)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + panelW - cint(uiPx(140)), y,
                      if row.ready: "Ready" else: "Missing", cint(rowSize),
                      if row.ready: 0xFF80E080'u32 else: 0xFFE08080'u32)

  result = cint(uiFill(commands, int(result), int(maxCommands),
                       px + cint(uiPx(16)), py + cint(uiPx(330)),
                       panelW - cint(uiPx(32)), cint(uiPx(2)),
                       0x60C8A050'u32))
  if view.detailTitle.len > 0:
    result = textCmds(commands, result, maxCommands, fontSprite,
                      px + cint(uiPx(24)), py + cint(uiPx(340)),
                      view.detailTitle, cint(titleSize), 0xFFFFE0A0'u32)
    let ingStep = lineHeight(fontSmall, rowSize)
    var lineY = py + cint(uiPx(340)) +
                cint(lineHeight(fontSprite, titleSize)) + cint(uiPx(2))
    for line in view.detailLines:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + cint(uiPx(32)), lineY,
                        line.label & "   " & $line.owned & "/" & $line.count,
                        cint(rowSize),
                        if line.owned >= line.count: 0xFF80E080'u32
                        else: 0xFFE08080'u32)
      lineY += cint(ingStep)
  if view.heldLabel.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + panelH - cint(uiPx(58)),
                      "Held: " & view.heldLabel,
                      cint(vanillaScale(fontSmall, 1)), 0xFFFFE0A0'u32)
  if view.notice.len > 0:
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(24)), py + panelH - cint(uiPx(44)),
                      view.notice, cint(vanillaScale(fontSmall, 1)),
                      0xFFE08080'u32)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(uiPx(24)), py + panelH - cint(uiPx(28)),
                    view.footer, cint(vanillaScale(fontSmall, 1)),
                    0xFFB0A898'u32)
