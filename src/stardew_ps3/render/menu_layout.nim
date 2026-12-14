## Pure geometry for the 1.6 shop page. No PS3 ABI, no textures, no state: the
## host tests can pin every rectangle without linking ps3_rsx2d.
##
## Reference: Catadora B's ShopMenu 1.6.15 notes (Menus/ is absent from this
## container's decompilation, so the numbers are attributed, not re-verified):
## - menu 1080x680;
## - four stock rows of 106 px at (x+16, y+16+i*106, 1048, 106);
##   the port now reserves a welcome header at the panel top (ref-shop.png)
##   and keeps four rows of 78 px below it, so the list still ends above the
##   backpack panel; the 106 px pitch in the notes assumed no header;
## - sell backpack 12x3 at (x+280, y+496);
## - money at (x-36, y+460);
## - 44x48 scroll arrows;
## - no footer bar.
##
## Scale policy: 100% at 720p, 50% at 480p, nothing in between, so atlases are
## never sampled at fractional scales.
##
## Deviation from the reference (Catadora B, 09/Dez): vanilla 1.6 really bleeds
## the backpack — the last slot reaches y+692 and InventoryMenu bounds run to
## y+704 — while the menu panel is 680. The port keeps the 680 panel and moves
## the grid origin from y+496 to y+476 (480 absolute at 720p). With contiguous
## 64 px cells the last row spans y+604..668, leaving 8 px to the inventory
## panel bottom (y+676) and 12 px to the menu (y+680). At 480p the same constant
## is y+308 absolute. Hit and draw share this origin through inventoryCellRect.
## Column pitch, cell size and money/arrow anchors stay as measured.

import ../ui/layout
import ../ui/ui_scale
import ./ui_metrics

const
  ShopInventoryCols* = layout.InventoryColumns
  ShopInventoryRows* = layout.InventoryRows

export ui_metrics

type
  ShopLayout* = object
    scalePct*: int                 ## 100 or 50
    panel*: layout.Rect
    welcome*: layout.Rect          ## header band with the owner's welcome
    rows*: array[ShopVisibleRows, layout.Rect]
    inventoryPanel*: layout.Rect
    inventoryOriginX*, inventoryOriginY*: int
    cell*: int
    money*: layout.Rect
    upArrow*, downArrow*: layout.Rect

proc scaleBy*(value, scalePct: int): int =
  value * scalePct div 100

proc scaledBy*(value, pct: int): int =
  ## Reference-unit geometry at `pct`, then mapped to the screen by the UI
  ## scale point. Drawing code uses this; `scaleBy` alone stays for layout math
  ## that already applies uiPx to the final rect.
  uiPx(scaleBy(value, pct))

proc pickScalePct*(screenWidth, screenHeight: int): int =
  ## Largest supported scale that fits: full size if the 1080x680 reference
  ## fits, otherwise half size. Callers below 1080x680 get 50% even if the
  ## screen is tiny; the host is expected to run 1280x720 or 640x480.
  if screenWidth >= ShopRefWidth and screenHeight >= ShopRefHeight: 100
  else: 50

proc shopLayout*(screenWidth, screenHeight: int): ShopLayout =
  ## Sizes and offsets are reference units at `pct`, then mapped to the screen
  ## by the UI scale point (ui_scale): the panel is centred in SCREEN space,
  ## everything inside it is an offset from that origin. At 100% uiPx is the
  ## identity, so this is the same layout as before.
  result.scalePct = pickScalePct(screenWidth, screenHeight)
  let pct = result.scalePct
  let width = uiPx(scaleBy(ShopRefWidth, pct))
  let height = uiPx(scaleBy(ShopRefHeight, pct))
  let x = (screenWidth - width) div 2
  let y = (screenHeight - height) div 2
  result.panel = layout.Rect(x: x, y: y, w: width, h: height)
  result.welcome = layout.Rect(
    x: x + uiPx(scaleBy(ShopWelcomeX, pct)),
    y: y + uiPx(scaleBy(ShopWelcomeY, pct)),
    w: uiPx(scaleBy(ShopRefWidth - 2 * ShopWelcomeX, pct)),
    h: uiPx(scaleBy(ShopWelcomeHeight, pct)))
  for i in 0 ..< ShopVisibleRows:
    result.rows[i] = layout.Rect(
      x: x + uiPx(scaleBy(ShopRowX, pct)),
      y: y + uiPx(scaleBy(ShopRowY + i * ShopRowHeight, pct)),
      w: uiPx(scaleBy(ShopRowWidth, pct)),
      h: uiPx(scaleBy(ShopRowHeight, pct)))
  result.inventoryPanel = layout.Rect(
    x: x + uiPx(scaleBy(ShopInventoryPanelX, pct)),
    y: y + uiPx(scaleBy(ShopInventoryPanelY, pct)),
    w: uiPx(scaleBy(ShopInventoryPanelWidth, pct)),
    h: uiPx(scaleBy(ShopInventoryPanelHeight, pct)))
  result.inventoryOriginX = x + uiPx(scaleBy(ShopInventoryX, pct))
  result.inventoryOriginY = y + uiPx(scaleBy(ShopInventoryY, pct))
  result.cell = uiPx(scaleBy(layout.InventoryCell, pct))
  result.money = layout.Rect(
    x: x + uiPx(scaleBy(ShopMoneyX, pct)),
    y: y + uiPx(scaleBy(ShopMoneyY, pct)),
    w: uiPx(scaleBy(ShopMoneyWidth, pct)),
    h: uiPx(scaleBy(ShopMoneyHeight, pct)))
  let arrowW = uiPx(scaleBy(ShopArrowWidth, pct))
  let arrowH = uiPx(scaleBy(ShopArrowHeight, pct))
  let arrowX = x + width - arrowW - uiPx(scaleBy(8, pct))
  let midY = y + height div 2
  result.upArrow = layout.Rect(x: arrowX,
                               y: midY - arrowH - uiPx(scaleBy(4, pct)),
                               w: arrowW, h: arrowH)
  result.downArrow = layout.Rect(x: arrowX, y: midY + uiPx(scaleBy(4, pct)),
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
  (r.x + r.w, max(l.panel.y + uiPx(scaleBy(8, l.scalePct)),
                  r.y - uiPx(scaleBy(40, l.scalePct))))
