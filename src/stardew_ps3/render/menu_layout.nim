## Pure geometry for the 1.6 shop page. No PS3 ABI, no textures, no state: the
## host tests can pin every rectangle without linking ps3_rsx2d.
##
## Reference: StardewValley.Menus/ShopMenu.cs 1.6.15.
## - menu 1080x680: width = 1000 + borderWidth * 2, height = 600 + borderWidth *
##   2 with borderWidth 40 (ShopMenu.cs:1819-1823, IClickableMenu.cs:45);
## - panel x: anchored as if the 800-wide body were centred, then kept only
##   when a portrait is drawn to its left and fits: `x - 320 > 0`
##   (ShopMenu.cs:1824-1831). At 1280 wide that guard always recentres to
##   x = 100, so no portrait shows at 720p;
## - portrait background at (x-320, y), the 64x64 portrait at 4x inside it at
##   (+20, +20), and the welcome hover text left of that at y+312 when a
##   portrait is drawn (ShopMenu.cs:2014-2024);
## - money box outside the panel at (x-36, y+height-inventory.height-12)
##   (ShopMenu.cs:1764);
## - four stock rows of 106 px at (x+16, y+16+i*106, 1048, 106) in the
##   vanilla list; the port reserves a welcome header at the panel top
##   (ref-shop.png) and keeps four rows of 78 px below it, so the list still
##   ends above the backpack panel;
## - sell backpack 12x3 at (x+280, y+496);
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
    portrait*: layout.Rect        ## 256x256 at (x-320, y); empty without room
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

proc shopPanelX*(screenWidth, scalePct: int, hasPortrait: bool): int =
  ## ShopMenu.updatePosition (ShopMenu.cs:1824-1831): the portrait layout
  ## anchors the panel 100 px right of the centred one (half of the 1000-800
  ## body difference), and keeps that anchor only while the 320 px portrait
  ## column fits on screen. `showMerchantPortraits` is a player option; the
  ## port has no options menu, so it is taken as the vanilla default (on).
  ## The port's 50% shop scale halves every offset like the rest of the layout.
  let centered = (screenWidth - uiPx(scaleBy(ShopRefWidth, scalePct))) div 2
  if hasPortrait:
    let anchored = centered + uiPx(scaleBy((1000 - 800) div 2, scalePct))
    if anchored - uiPx(scaleBy(320, scalePct)) > 0:
      return anchored
  centered

proc shopLayout*(screenWidth, screenHeight: int,
                 hasPortrait = false): ShopLayout =
  ## Sizes and offsets are reference units at `pct`, then mapped to the screen
  ## by the UI scale point (ui_scale): the panel is centred in SCREEN space,
  ## everything inside it is an offset from that origin. At 100% uiPx is the
  ## identity, so this is the same layout as before.
  result.scalePct = pickScalePct(screenWidth, screenHeight)
  let pct = result.scalePct
  let width = uiPx(scaleBy(ShopRefWidth, pct))
  let height = uiPx(scaleBy(ShopRefHeight, pct))
  let x = shopPanelX(screenWidth, pct, hasPortrait)
  let y = (screenHeight - height) div 2
  result.panel = layout.Rect(x: x, y: y, w: width, h: height)
  # The merchant column sits entirely left of the panel; it exists only when
  # the portrait anchor survived the `x - 320 > 0` guard (ShopMenu.cs:1826).
  # At 1280x720 that guard is always false (anchored x = 200, 200-320 < 0), so
  # the portrait never draws at 720p - that is vanilla, not a port bug. With
  # the port's 150% UI scale it also does not fit at 1920x1080 (needs > 2280
  # px). Do not "fix" this by removing the guard.
  if hasPortrait and x - uiPx(scaleBy(320, pct)) > 0:
    result.portrait = layout.Rect(x: x - uiPx(scaleBy(320, pct)), y: y,
                                  w: uiPx(scaleBy(256, pct)),
                                  h: uiPx(scaleBy(256, pct)))
  for i in 0 ..< ShopVisibleRows:
    result.rows[i] = layout.Rect(
      x: x + uiPx(scaleBy(ShopRowX, pct)),
      y: y + uiPx(scaleBy(ShopRowY + i * ShopRowPitch, pct)),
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
