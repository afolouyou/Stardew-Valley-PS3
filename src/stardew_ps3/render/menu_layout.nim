## Pure geometry for the 1.6 shop page. No PS3 ABI, no textures, no state: the
## host tests can pin every rectangle without linking ps3_rsx2d.
##
## Reference: Catadora B's ShopMenu 1.6.15 notes (Menus/ is absent from this
## container's decompilation, so the numbers are attributed, not re-verified):
## - menu 1080x680;
## - four stock rows of 106 px at (x+16, y+16+i*106, 1048, 106);
## - sell backpack 12x3 at (x+280, y+496);
## - money at (x-36, y+460);
## - 44x48 scroll arrows;
## - no footer bar.
##
## Scale policy: 100% at 720p, 50% at 480p, nothing in between, so atlases are
## never sampled at fractional scales.
##
## Deviation from the reference: the backpack at y+496 with three 64 px rows
## ends 8 px below the 680 px panel. Rather than reproducing that overflow, the
## grid is lifted so its last row keeps an 8 px margin inside the panel (720p:
## y+500; 480p: y+310). Only the vertical origin changes; column pitch, cell
## size and the money/arrow anchors stay as attributed. Revisit only if the
## vanilla hitbox turns out to depend on the exact y+496.

import ../ui/layout

const
  ShopRefWidth* = 1080
  ShopRefHeight* = 680
  ShopRowX* = 16
  ShopRowY* = 16
  ShopRowWidth* = 1048
  ShopRowHeight* = 106
  ShopVisibleRows* = 4
  ShopInventoryX* = 280
  ShopInventoryY* = 496
  ShopInventoryCols* = layout.InventoryColumns
  ShopInventoryRows* = layout.InventoryRows
  ShopMoneyX* = -36
  ShopMoneyY* = 460
  ShopMoneyWidth* = 150
  ShopMoneyHeight* = 44
  ShopArrowWidth* = 44
  ShopArrowHeight* = 48
  ShopPanelMargin* = 8

type
  ShopLayout* = object
    scalePct*: int                 ## 100 or 50
    panel*: layout.Rect
    rows*: array[ShopVisibleRows, layout.Rect]
    inventoryOriginX*, inventoryOriginY*: int
    cell*: int
    money*: layout.Rect
    upArrow*, downArrow*: layout.Rect

proc scaleBy*(value, scalePct: int): int =
  value * scalePct div 100

proc pickScalePct*(screenWidth, screenHeight: int): int =
  ## Largest supported scale that fits: full size if the 1080x680 reference
  ## fits, otherwise half size. Callers below 1080x680 get 50% even if the
  ## screen is tiny; the host is expected to run 1280x720 or 640x480.
  if screenWidth >= ShopRefWidth and screenHeight >= ShopRefHeight: 100
  else: 50

proc shopLayout*(screenWidth, screenHeight: int): ShopLayout =
  result.scalePct = pickScalePct(screenWidth, screenHeight)
  let pct = result.scalePct
  let width = scaleBy(ShopRefWidth, pct)
  let height = scaleBy(ShopRefHeight, pct)
  let x = (screenWidth - width) div 2
  let y = (screenHeight - height) div 2
  result.panel = layout.Rect(x: x, y: y, w: width, h: height)
  for i in 0 ..< ShopVisibleRows:
    result.rows[i] = layout.Rect(
      x: x + scaleBy(ShopRowX, pct),
      y: y + scaleBy(ShopRowY + i * ShopRowHeight, pct),
      w: scaleBy(ShopRowWidth, pct),
      h: scaleBy(ShopRowHeight, pct))
  result.inventoryOriginX = x + scaleBy(ShopInventoryX, pct)
  result.cell = scaleBy(layout.InventoryCell, pct)
  # Fit the 12x3 grid inside the panel instead of copying the 8 px overflow
  # from the reference layout (see the module header).
  let gridHeight = ShopInventoryRows * result.cell
  let gridBottomLimit = y + height - scaleBy(ShopPanelMargin, pct) - gridHeight
  result.inventoryOriginY =
    min(y + scaleBy(ShopInventoryY, pct), gridBottomLimit)
  result.money = layout.Rect(
    x: x + scaleBy(ShopMoneyX, pct),
    y: y + scaleBy(ShopMoneyY, pct),
    w: scaleBy(ShopMoneyWidth, pct),
    h: scaleBy(ShopMoneyHeight, pct))
  let arrowW = scaleBy(ShopArrowWidth, pct)
  let arrowH = scaleBy(ShopArrowHeight, pct)
  let arrowX = x + width - arrowW - scaleBy(8, pct)
  let midY = y + height div 2
  result.upArrow = layout.Rect(x: arrowX, y: midY - arrowH - scaleBy(4, pct),
                               w: arrowW, h: arrowH)
  result.downArrow = layout.Rect(x: arrowX, y: midY + scaleBy(4, pct),
                                 w: arrowW, h: arrowH)

proc stockRowRect*(l: ShopLayout, visibleIndex: int): layout.Rect =
  ## Rect of a visible row; out-of-range indices return an empty rect instead
  ## of raising so a short list can never draw outside the panel.
  if visibleIndex < 0 or visibleIndex >= ShopVisibleRows:
    return layout.Rect()
  l.rows[visibleIndex]

proc inventoryCellRect*(l: ShopLayout, index: int): layout.Rect =
  ## Cell for backpack slot `index` in the 12x3 grid.
  if index < 0 or index >= ShopInventoryCols * ShopInventoryRows:
    return layout.Rect()
  layout.Rect(
    x: l.inventoryOriginX + (index mod ShopInventoryCols) * l.cell,
    y: l.inventoryOriginY + (index div ShopInventoryCols) * l.cell,
    w: l.cell, h: l.cell)

proc tooltipAnchor*(l: ShopLayout, row: int): tuple[x, y: int] =
  ## Tooltip grows up-right from the focused row, like the cursor tooltip.
  let r = l.stockRowRect(row)
  (r.x + r.w, max(l.panel.y + scaleBy(8, l.scalePct), r.y - scaleBy(40, l.scalePct)))
