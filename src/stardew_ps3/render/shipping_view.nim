## Drawing for the overnight shipping summary. The report itself (lines,
## category totals, pagination) is decided by sim/shipping and
## ui/shipping_summary; this module only paints the page it is handed, in the
## same chrome as the sleep confirmation. Extracted verbatim from ps3_main so
## the host capture harness can render it without the console entry point.

import bones_rhi

import ./font
import ../ui/shipping_summary

type
  ShippingView* = object
    screenWidth*, screenHeight*: int
    rows*: seq[ShippingRow]   ## the page currently shown
    pageIndex*, pageCount*: int

proc drawShippingSummary*(commands: ptr RhiCmd, count, maxCommands: cint,
                          view: ShippingView): cint =
  ## Informational overnight shipping panel. The chrome intentionally mirrors
  ## the sleep confirmation; the money was already credited, so this only
  ## reports the shipped lines, non-zero category totals and the grand total.
  result = count
  let panelW = cint(640)
  let panelH = cint(480)
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                        panelW, panelH, 0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py,
                       panelW, cint(4), 0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(4), panelW, cint(4),
                       0xFFC8A060'u32))
  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  let rowSize = vanillaScale(fontSmall, 2)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(24), py + cint(16), "Shipping",
                    cint(titleSize), 0xFFFFE0A0'u32)
  var y = py + cint(56)
  for row in view.rows:
    let label =
      if row.kind == shippingItemRow: row.label
      else: "  " & row.label
    let color =
      case row.kind
      of shippingItemRow: 0xFFFFFFFF'u32
      of shippingCategoryRow: 0xFFFFE0A0'u32
      of shippingTotalRow: 0xFF80E080'u32
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(28), y, label, cint(rowSize), color)
    if row.kind == shippingItemRow:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + cint(370), y, "x" & $row.count,
                        cint(rowSize), color)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(480), y, formatMoney(row.value) & "g",
                      cint(rowSize), color)
    y += cint(30)
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(24), py + panelH - cint(34),
                    "L1/R1 page   Cross/Circle close",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
  if view.pageCount > 1:
    let pageText = $(view.pageIndex + 1) & "/" & $view.pageCount
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + panelW -
                        cint(24 + textWidth(fontSmall, pageText,
                                            vanillaScale(fontSmall, 1))),
                      py + panelH - cint(34), pageText,
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
