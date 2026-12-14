## UI metrics for the port's render layer.
##
## Every value here is the PORT's current geometry, moved verbatim out of the
## drawing modules so a vanilla-alignment fix is one line here instead of a
## hunt through literals. They are NOT vanilla numbers yet: Catadora A's
## decompiled table gets applied one entry at a time, each commit citing the
## vanilla value and its file:line.
##
## Not owned here: the DayTimeMoneyBox anchors live in ui/hud.nim and the
## GameMenu shell/tab/grid geometry in ui/layout.nim; both already have a
## single owner outside render/.
##
## Every value is 720p UI space. Consumers map it to the screen through
## ui/ui_scale (uiPx/uiSpan), so at 100% the numbers are used verbatim and at
## 1080p the whole composition scales by 150%. Never bake a scale into a
## constant here: the table is the reference, the scale point is ui_scale.

# ---------------------------------------------------------------------------
# HUD
# ---------------------------------------------------------------------------

const
  ## Volume panel (drawHud): panel rect, per-line text origin and the hint gap.
  VolumePanelX* = 12
  VolumePanelY* = 92
  VolumePanelW* = 430
  VolumeTextX* = 24
  VolumeTextY* = 102          ## panel top + 10
  VolumeHintGap* = 4          ## last value line -> hint line
  VolumePanelPad* = 18        ## extra panel height around the four lines

  ## Stamina bar: centred, clamped between a minimum and maximum width and
  ## lifted over the hotbar chrome.
  StaminaBarMaxWidth* = 360
  StaminaBarMinWidth* = 160
  StaminaBarSideMargin* = 120  ## keeps the bar clear of the screen edges
  StaminaBarHeight* = 16
  StaminaBarBottomOffset* = 88 ## hotbar clearance + gap below the bar
  StaminaBorder* = 2
  StaminaEmptyMarker* = 3     ## minimum fill while exhausted

  ## Contextual machine prompt: bottom-anchored, clamped to the top.
  MachinePromptBottomOffset* = 210
  MachinePromptMinY* = 8
  MachinePromptPadX* = 12
  MachinePromptPadY* = 6

  ## Transient notice: bottom-anchored line with a padded panel.
  NoticeBottomOffset* = 170
  NoticePadX* = 12
  NoticePadY* = 3

# ---------------------------------------------------------------------------
# Hotbar
# ---------------------------------------------------------------------------

const
  ## Toolbar.cs:31-36 / :197-205: a 800x96 box at (W/2 - 400, H - 104) with
  ## twelve 64x64 cells at (W/2 - 384 + 64*i, H - 88), no gap.
  HotbarSlotSize* = 64
  HotbarSlotGap* = 0
  HotbarSlotCount* = 12
  HotbarBackdropW* = 800
  HotbarBackdropH* = 96
  HotbarBackdropXOffset* = -400   ## from the viewport centre
  HotbarBackdropYOffset* = 104    ## from the viewport bottom
  HotbarCellYOffset* = 88         ## from the viewport bottom
  HotbarCellXOffset* = -384       ## from the viewport centre
  ## Cell art in the UI atlas (ui_atlas.json rects, packed into Cursors):
  ## MenuTiles (128,128) normal and (0,896) selected.
  HotbarCellSrcX* = 32
  HotbarCellSelectedSrcX* = 96
  HotbarCellSrcY* = 2256
  HotbarCellSrcSize* = 64
  HotbarPlaceholderInset* = 12
  HotbarIconScale* = 4        ## 16x16 source -> 64x64 drawn, matching tile zoom

# ---------------------------------------------------------------------------
# Shop page (moved from render/menu_layout.nim)
# ---------------------------------------------------------------------------

const
  ShopRefWidth* = 1080
  ShopRefHeight* = 680
  ## Welcome header above the stock list, matching docs/ui-ref/ref-shop.png.
  ## The decompiled Menus/ folder is not in this container, so the band height
  ## and the row pitch below it are reference-derived, not ShopMenu.cs numbers.
  ShopWelcomeX* = 8
  ShopWelcomeY* = 8
  ShopWelcomeHeight* = 88
  ShopWelcomePad* = 12
  ShopRowX* = 16
  ShopRowY* = ShopWelcomeY + ShopWelcomeHeight + 8
  ShopRowWidth* = 1048
  ShopRowHeight* = 78
  ShopVisibleRows* = 4
  ShopInventoryX* = 280
  ShopInventoryY* = 476   ## 496 absolute at 720p; 8 px margin, see header
  ShopInventoryPanelX* = 256
  ShopInventoryPanelY* = 424
  ShopInventoryPanelWidth* = 824
  ShopInventoryPanelHeight* = 252
  ShopMoneyX* = -36
  ShopMoneyY* = 460
  ShopMoneyWidth* = 150
  ShopMoneyHeight* = 44
  ShopArrowWidth* = 44
  ShopArrowHeight* = 48
  ## Scrollbar chrome, measured from docs/ui-ref/ref-shop.png. The decompiled
  ## Menus/ folder is not in this container, so these are reference-derived
  ## (no ShopMenu.cs line to cite); they replace the old up/down arrow boxes.
  ShopScrollbarWidth* = 8
  ShopScrollbarMargin* = 10
  ShopScrollbarMinThumb* = 32
  ShopScrollbarTrackColor* = 0x50000000'u32
  ShopScrollbarThumbColor* = 0xE0C8A060'u32

# ---------------------------------------------------------------------------
# Crafting page (moved from render/craft_view.nim)
# ---------------------------------------------------------------------------

const
  CraftVisibleRows* = 7
  CraftPanelW* = 760
  CraftPanelH* = 560
  CraftRowH* = 38
