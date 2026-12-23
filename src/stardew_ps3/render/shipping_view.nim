## Drawing for the overnight shipping summary. The report itself (lines,
## category totals, pagination) is decided by sim/shipping and
## ui/shipping_summary; this module only paints the page it is handed, in the
## same chrome as the sleep confirmation. Extracted verbatim from ps3_main so
## the host capture harness can render it without the console entry point.

import std/options

import bones_rhi

import ../ui/ui_scale
import ./[font, scene, uv]
import ../ui/shipping_summary

type
  ShippingView* = object
    screenWidth*, screenHeight*: int
    rows*: seq[ShippingRow]   ## the page currently shown
    pageIndex*, pageCount*: int
    ## Maps/springobjects atlas for the item icons (width 0 = text only).
    objectsSlot*, objectsTexW*, objectsTexH*: int

proc drawShippingSummary*(commands: ptr RhiCmd, count, maxCommands: cint,
                          view: ShippingView): cint =
  ## Informational overnight shipping panel. The chrome intentionally mirrors
  ## the sleep confirmation; the money was already credited, so this only
  ## reports the shipped lines, non-zero category totals and the grand total.
  result = count
  # 720p panel and offsets, mapped once by the UI scale point (identity at
  # 100%); the panel stays centred on the real screen.
  let panelW = cint(uiPx(640))
  let panelH = cint(uiPx(480))
  let px = cint((view.screenWidth - int(panelW)) div 2)
  let py = cint((view.screenHeight - int(panelH)) div 2)
  result = cint(uiBlend(commands, int(result), int(maxCommands), px, py,
                        panelW, panelH, 0xE0201810'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px, py,
                       panelW, cint(uiPx(4)), 0xFFC8A060'u32))
  result = cint(uiFill(commands, int(result), int(maxCommands), px,
                       py + panelH - cint(uiPx(4)), panelW, cint(uiPx(4)),
                       0xFFC8A060'u32))
  discard beginText(fontSprite)
  let titleSize = vanillaScale(fontSprite, 2)
  let rowSize = vanillaScale(fontSmall, 2)
  result = textCmds(commands, result, maxCommands, fontSprite,
                    px + cint(uiPx(24)), py + cint(uiPx(16)), "Shipping",
                    cint(titleSize), 0xFFFFE0A0'u32)
  var y = py + cint(uiPx(56))
  for row in view.rows:
    let label =
      if row.kind == shippingItemRow: row.label
      else: "  " & row.label
    var textOffset = 0
    if row.kind == shippingItemRow and row.itemId.len > 0 and
       view.objectsTexW > 0 and view.objectsTexH > 0:
      # 16x16 object cell at 2x in front of the line (ShippingMenu draws the
      # item icon next to its name).
      let src = objectSourceRect(row.itemId)
      if src.isSome:
        let cell = src.get
        let mapped = spriteUv(cell.x, cell.y, cell.w, cell.h,
                             view.objectsTexW, view.objectsTexH, RhiUvScale)
        if mapped.u1 > mapped.u0 and mapped.v1 > mapped.v0:
          let table = cast[ptr UncheckedArray[RhiCmd]](commands)
          var command = table[int(result)]
          command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha,
                                     view.objectsSlot)
          command.x = int32(px + uiPx(28))
          command.y = int32(y - uiPx(2))
          command.w = int32(uiPx(28))
          command.h = int32(uiPx(28))
          command.u0 = mapped.u0
          command.v0 = mapped.v0
          command.u1 = mapped.u1
          command.v1 = mapped.v1
          command.color = 0xFFFFFFFF'u32
          table[int(result)] = command
          inc result
          textOffset = uiPx(34)
    let color =
      case row.kind
      of shippingItemRow: 0xFFFFFFFF'u32
      of shippingCategoryRow: 0xFFFFE0A0'u32
      of shippingTotalRow: 0xFF80E080'u32
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(28)) + cint(textOffset), y, label,
                      cint(rowSize), color)
    if row.kind == shippingItemRow:
      result = textCmds(commands, result, maxCommands, fontSmall,
                        px + cint(uiPx(370)), y, "x" & $row.count,
                        cint(rowSize), color)
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + cint(uiPx(480)), y, formatMoney(row.value) & "g",
                      cint(rowSize), color)
    y += cint(uiPx(30))
  result = textCmds(commands, result, maxCommands, fontSmall,
                    px + cint(uiPx(24)), py + panelH - cint(uiPx(34)),
                    "L1/R1 page   Cross/Circle close",
                    cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
  if view.pageCount > 1:
    let pageText = $(view.pageIndex + 1) & "/" & $view.pageCount
    result = textCmds(commands, result, maxCommands, fontSmall,
                      px + panelW -
                        cint(uiPx(24) + textWidth(fontSmall, pageText,
                                            vanillaScale(fontSmall, 1))),
                      py + panelH - cint(uiPx(34)), pageText,
                      cint(vanillaScale(fontSmall, 1)), 0xFFB0A898'u32)
