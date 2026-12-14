## Vanilla menu geometry, pulled from the decompilation so every coordinate
## here is traceable to a `file.cs:line` anchor instead of an invented number.
## This module is presentation-free: it describes rectangles and layout rules
## only, so the host test suite can assert them without any RSX or texture.

import ./ui_scale

type
  Rect* = object
    x*, y*, w*, h*: int


const
  ## IClickableMenu statics (IClickableMenu.cs:45-51).
  BorderWidth* = 40
  TabYPositionRelativeToMenuY* = -48
  SpaceToClearTopBorder* = 96
  SpaceToClearSideBorder* = 16

  ## GameMenu is constructed as 800x600 content plus two borders
  ## (GameMenu.cs:88-90: `800 + borderWidth * 2` by `600 + borderWidth * 2`),
  ## which makes the full chrome 880x680.
  GameMenuContentWidth* = 800
  GameMenuContentHeight* = 600
  GameMenuWidth* = GameMenuContentWidth + BorderWidth * 2
  GameMenuHeight* = GameMenuContentHeight + BorderWidth * 2

  ## Tabs are 64x64 buttons laid out along the top at 64px pitch, one row
  ## (GameMenu.cs:91-188; `new Rectangle(xPositionOnScreen + 64 + 64 * i, ...)`).
  TabSize* = 64
  TabPitch* = 64
  ## The Map page is wider: GameMenu.changeTab does `width += 128` on entering
  ## the map tab and restores `800 + borderWidth * 2` on leaving, without
  ## touching xPositionOnScreen (GameMenu.cs:422-431). The shell therefore
  ## grows to the right.
  MapTabExtraWidth* = 128
  ## 1.6.15 has ten tabs: inventory, skills, social, map, crafting, animals,
  ## powers, collections, options and exit (GameMenu.cs:12-52, :91-188).
  ## GameMenu.numberOfTabs is 9 but the exit tab at index 9 is a real tab
  ## (changeTab only refuses R1 from exit; GameMenu.cs:250-264).
  TabCount* = 10

  ## Inventory is a 12-column x 3-row grid of 64px cells
  ## (InventoryMenu.cs:78-85; `64 * (capacity / rows)` wide, `64 * rows + 16`).
  InventoryColumns* = 12
  InventoryRows* = 3
  InventoryCapacity* = InventoryColumns * InventoryRows
  InventoryCell* = 64

proc contains*(r: Rect, x, y: int): bool =
  x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h

proc centerRect*(screenWidth, screenHeight, w, h: int): Rect =
  Rect(x: (screenWidth - w) div 2, y: (screenHeight - h) div 2, w: w, h: h)

proc inset*(r: Rect, dx, dy: int): Rect =
  Rect(x: r.x + dx, y: r.y + dy, w: r.w - 2 * dx, h: r.h - 2 * dy)

proc gameMenuRect*(screenWidth, screenHeight: int): Rect =
  ## Centered 880x680 shell, exactly as Game1 constructs the GameMenu
  ## (GameMenu.cs:88-90). The 880x680 is 720p UI space: it is mapped to the
  ## screen first and then centred, so the shell stays on screen at any scale.
  centerRect(screenWidth, screenHeight, uiPx(GameMenuWidth),
             uiPx(GameMenuHeight))

proc gameMenuRectFor*(screenWidth, screenHeight, extraWidth: int): Rect =
  ## The vanilla shell top-left never moves; only the width changes per tab
  ## (GameMenu.cs:88 for the base rect, GameMenu.cs:422-431 for the map tab).
  let base = gameMenuRect(screenWidth, screenHeight)
  let extra = uiSpan(0, extraWidth)
  Rect(x: base.x, y: base.y, w: base.w + extra, h: base.h)

proc tabRect*(menu: Rect, index: int): Rect =
  ## Tab i sits at x = menu.x + 64 + 64*i, y = menu.y - 48 + 64
  ## (GameMenu.cs:91: `xPositionOnScreen + 64` for i=0, `+ 128` for i=1, ...;
  ## the `+ 64` in the y term lifts the strip above the content edge). `menu`
  ## is already in screen pixels, so only the offsets go through uiPx.
  Rect(x: menu.x + uiSpan(0, TabPitch * (index + 1)),
       y: menu.y + uiPx(TabYPositionRelativeToMenuY) + uiPx(TabSize),
       w: uiPx(TabSize), h: uiPx(TabSize))

proc inventoryOrigin*(page: Rect): Rect =
  ## The InventoryPage places its grid at the content origin plus the cleared
  ## top border and side border (InventoryPage.cs:70: `xPositionOnScreen +
  ## spaceToClearSideBorder + borderWidth`, `yPositionOnScreen +
  ## spaceToClearTopBorder + borderWidth`).
  Rect(x: page.x + uiPx(SpaceToClearSideBorder + BorderWidth),
       y: page.y + uiPx(SpaceToClearTopBorder + BorderWidth),
       w: uiPx(InventoryColumns * InventoryCell),
       h: uiPx(InventoryRows * InventoryCell))

proc inventoryCellRect*(origin: Rect, index: int): Rect =
  ## InventoryMenu.cs:103: cell j lives at
  ## `xPosition + j % (capacity / rows) * 64` (horizontalGap 0),
  ## `yPositionOnScreen + j / (capacity / rows) * (64 + verticalGap)` (gap 0).
  ## The origin is already scaled; the cell edges are rounded once so
  ## neighbouring cells still share a boundary.
  let col = index mod InventoryColumns
  let row = index div InventoryColumns
  let x0 = uiSpan(0, col * InventoryCell)
  let y0 = uiSpan(0, row * InventoryCell)
  let x1 = uiSpan(0, (col + 1) * InventoryCell)
  let y1 = uiSpan(0, (row + 1) * InventoryCell)
  Rect(x: origin.x + x0, y: origin.y + y0, w: x1 - x0, h: y1 - y0)
