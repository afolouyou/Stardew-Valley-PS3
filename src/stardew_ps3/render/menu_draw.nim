## Drawing for the 1.6 shop page. Emission only: it takes a plain view and
## pushes ps3_rsx2d commands. The host owns textures, slots and state.
##
## The view carries icons already resolved to source rectangles (`MenuIcon`),
## so this module never reads gWorld, gContent or the texture bank. Geometry
## lives in render/menu_layout so host tests can pin it without the ABI.
##
## Layout per Catadora B: four stock rows, a 12x3 sell grid, money on the left
## and arrows on the right. Deliberately no footer: shop controls are advertised
## in the tooltip, matching 1.6.

import std/[options, strutils]
import bones_rhi
import ../ui/layout
import ./[menu_layout, uv]

type
  MenuIcon* = object
    ## Resolved atlas cell plus the texture size the UV math needs.
    slot*: int
    srcX*, srcY*, srcW*, srcH*: int
    texW*, texH*: int
    alpha*: int              ## 0..255, 128 for recipe ghosts

  ShopRowView* = object
    name*, priceText*, stockText*: string
    icon*: Option[MenuIcon]
    isBuyback*, isRecipe*: bool
    iconScale*: float32      ## 0.75 for recipes (Item.cs:458-465)
    scale*: float32          ## hover animation, 1.0 .. 1.1

  ShopSlotView* = object
    icon*: Option[MenuIcon]
    count*: int

  ShopPageView* = object
    layout*: ShopLayout
    focusInventory*: bool
    focusedRow*: int         ## index into rows, -1 when the backpack has focus
    focusedSlot*: int        ## index into slots, -1 when the list has focus
    rows*: seq[ShopRowView]
    slots*: seq[ShopSlotView]
    moneyText*, currencyText*: string
    tooltip*: Option[string]
    hintText*: string        ## quantity modifier line, supplied by the host
    hasPrev*, hasNext*: bool
    empty*: bool             ## whole list empty: centred "Sold out" (:1964-1968)

const
  PanelColor* = 0xFFF3E6C8'u32
  BorderColor* = 0xFF7A4E2D'u32
  RowBlend* = 0x28A07040'u32
  RowFocusBlend* = 0x70D8B060'u32
  TextColor* = 0xFF3A2410'u32
  DimTextColor* = 0xFF6A4A28'u32
  PriceColor* = 0xFF2A6A2A'u32
  SoldOutColor* = 0xFF8A2A1A'u32

proc emitIcon(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
              icon: MenuIcon, dstX, dstY, dstW, dstH: int) =
  ## One textured quad with texel-centre UVs, matching ps3_main.emitQuad.
  ## Advances `index` only when a command was actually written.
  if index >= maxCommands or dstW <= 0 or dstH <= 0:
    return
  if icon.texW <= 0 or icon.texH <= 0 or icon.slot < 0:
    return
  let mapped = spriteUv(icon.srcX, icon.srcY, icon.srcW, icon.srcH,
                        icon.texW, icon.texH, RhiUvScale)
  if mapped.u1 <= mapped.u0 or mapped.v1 <= mapped.v0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, icon.slot)
  command.x = int32(dstX)
  command.y = int32(dstY)
  command.w = int32(dstW)
  command.h = int32(dstH)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  let alpha = uint32(max(0, min(255, icon.alpha)))
  command.color = (alpha shl 24) or 0x00FFFFFF'u32
  table[int(index)] = command
  inc index

proc scaledRect(r: layout.Rect, scale: float32): layout.Rect =
  ## Grows a row around its own centre so the hover animation does not shift
  ## the text baseline.
  if scale <= 1.0'f32 or r.w <= 0 or r.h <= 0:
    return r
  let w = int(float32(r.w) * scale)
  let h = int(float32(r.h) * scale)
  layout.Rect(x: r.x - (w - r.w) div 2, y: r.y - (h - r.h) div 2, w: w, h: h)

proc drawShopPage*(commands: ptr RhiCmd, count, maxCommands: cint,
                   view: ShopPageView): cint =
  ## Emits the whole page and returns the new command count. The caller keeps
  ## the backdrop; this only owns the menu rect and its contents.
  result = count
  let l = view.layout
  let pct = l.scalePct
  let pad = scaleBy(12, pct)
  let textScale = if pct >= 100: 2 else: 1
  let smallScale = 1

  result = cint(uiBlend(commands,int(result),int(maxCommands),
                   cint(l.panel.x), cint(l.panel.y),
                   cint(l.panel.w), cint(l.panel.h), PanelColor))
  result = cint(uiFill(commands,int(result),int(maxCommands),
                  cint(l.panel.x), cint(l.panel.y),
                  cint(l.panel.w), cint(scaleBy(4, pct)), BorderColor))
  result = cint(uiFill(commands,int(result),int(maxCommands),
                  cint(l.panel.x), cint(l.panel.y + l.panel.h - scaleBy(4, pct)),
                  cint(l.panel.w), cint(scaleBy(4, pct)), BorderColor))

  # Stock rows, already sliced to the visible window by the host.
  for i in 0 ..< min(view.rows.len, ShopVisibleRows):
    let row = view.rows[i]
    let rect = scaledRect(l.stockRowRect(i), row.scale)
    let focused = not view.focusInventory and i == view.focusedRow
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(rect.x), cint(rect.y), cint(rect.w), cint(rect.h),
                     if focused: RowFocusBlend else: RowBlend))
    let iconBox = max(scaleBy(48, pct), scaleBy(16, pct))
    var textX = rect.x + pad
    if row.icon.isSome:
      let icon = row.icon.get
      let iconScale = if row.iconScale > 0: row.iconScale else: 1.0'f32
      let drawn = int(float32(iconBox) * iconScale)
      let iconX = rect.x + pad + (iconBox - drawn) div 2
      let iconY = rect.y + (rect.h - drawn) div 2
      emitIcon(commands, result, maxCommands, icon, iconX, iconY,
               drawn, drawn)
      textX = rect.x + pad + iconBox + pad
    let nameY = rect.y + rect.h div 2 - int(uiTextHeight(textScale)) div 2
    result = cint(uiText(commands,int(result),int(maxCommands), cint(textX), cint(nameY),
                    row.name.cstring,int(textScale), TextColor))
    if row.priceText.len > 0:
      let priceW = int(uiTextWidth(row.priceText.cstring, smallScale))
      result = cint(uiText(commands,int(result),int(maxCommands),
                      cint(rect.x + rect.w - pad - priceW),
                      cint(nameY), row.priceText.cstring,int(smallScale),
                      PriceColor))
    if row.stockText.len > 0:
      let stockW = int(uiTextWidth(row.stockText.cstring, smallScale))
      result = cint(uiText(commands,int(result),int(maxCommands),
                      cint(rect.x + rect.w - pad - stockW),
                      cint(nameY - int(uiTextHeight(smallScale))),
                      row.stockText.cstring,int(smallScale), DimTextColor))

  if view.empty and view.rows.len == 0:
    # Vanilla only prints "Sold out" when the whole list is empty
    # (ShopMenu.cs:1964-1968); rows never carry a per-line sold-out label.
    let label = "Sold out"
    let labelW = int(uiTextWidth(label.cstring, textScale))
    result = cint(uiText(commands,int(result),int(maxCommands),
                    cint(l.panel.x + (l.panel.w - labelW) div 2),
                    cint(l.panel.y + l.panel.h div 2),
                    label.cstring,int(textScale), SoldOutColor))

  # Backpack panel and grid, always visible (no buy/sell pane in 1.6). The
  # panel rect comes from menu_layout and is sized so the grid fits inside the
  # 680 menu; vanilla's 12 px bleed is deliberately not reproduced.
  let invPanel = l.inventoryPanel
  if invPanel.w > 0 and invPanel.h > 0:
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(invPanel.x), cint(invPanel.y),
                     cint(invPanel.w), cint(invPanel.h), 0x30A07040'u32))
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(invPanel.x), cint(invPanel.y),
                     cint(invPanel.w), cint(scaleBy(2, pct)), 0x60C8A060'u32))
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(invPanel.x), cint(invPanel.y + invPanel.h -
                                            scaleBy(2, pct)),
                     cint(invPanel.w), cint(scaleBy(2, pct)), 0x60C8A060'u32))
  for i in 0 ..< min(view.slots.len, ShopInventoryCols * ShopInventoryRows):
    let cell = l.inventoryCellRect(i)
    let focused = view.focusInventory and i == view.focusedSlot
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(cell.x + scaleBy(2, pct)), cint(cell.y + scaleBy(2, pct)),
                     cint(cell.w - scaleBy(4, pct)), cint(cell.h - scaleBy(4, pct)),
                     if focused: RowFocusBlend else: RowBlend))
    let slot = view.slots[i]
    if slot.icon.isSome:
      let inset = scaleBy(6, pct)
      emitIcon(commands, result, maxCommands, slot.icon.get,
               cell.x + inset, cell.y + inset,
               cell.w - inset * 2, cell.h - inset * 2)
    if slot.count > 1:
      let countText = $slot.count
      let countW = int(uiTextWidth(countText.cstring, smallScale))
      result = cint(uiText(commands,int(result),int(maxCommands),
                      cint(cell.x + cell.w - countW - scaleBy(4, pct)),
                      cint(cell.y + cell.h - int(uiTextHeight(smallScale)) -
                           scaleBy(4, pct)),
                      countText.cstring,int(smallScale), TextColor))

  # Money and currency sit outside the panel's left edge in 1.6.
  let moneyY = l.money.y + (l.money.h - int(uiTextHeight(textScale))) div 2
  result = cint(uiText(commands,int(result),int(maxCommands), cint(l.money.x),
                  cint(moneyY), view.moneyText.cstring,int(textScale),
                  TextColor))
  if view.currencyText.len > 0:
    let currencyW = int(uiTextWidth(view.currencyText.cstring,
                                    cint(smallScale)))
    result = cint(uiText(commands,int(result),int(maxCommands),
                    cint(l.money.x + l.money.w - currencyW),
                    cint(l.money.y + l.money.h + scaleBy(2, pct)),
                    view.currencyText.cstring,int(smallScale), DimTextColor))

  # Scroll arrows only when there is something off-window.
  if view.hasPrev:
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(l.upArrow.x), cint(l.upArrow.y),
                     cint(l.upArrow.w), cint(l.upArrow.h), RowBlend))
    result = cint(uiText(commands,int(result),int(maxCommands),
                    cint(l.upArrow.x + l.upArrow.w div 2 - 4),
                    cint(l.upArrow.y + l.upArrow.h div 2 - 8),
                    "^".cstring,int(smallScale), DimTextColor))
  if view.hasNext:
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(l.downArrow.x), cint(l.downArrow.y),
                     cint(l.downArrow.w), cint(l.downArrow.h), RowBlend))
    result = cint(uiText(commands,int(result),int(maxCommands),
                    cint(l.downArrow.x + l.downArrow.w div 2 - 4),
                    cint(l.downArrow.y + l.downArrow.h div 2 - 8),
                    "v".cstring,int(smallScale), DimTextColor))

  # Tooltip last so nothing paints over it.
  if view.tooltip.isSome:
    var tooltip = view.tooltip.get
    if view.hintText.len > 0:
      tooltip.add "\n" & view.hintText
    let lines = tooltip.split('\n')
    var maxW = 0
    for line in lines:
      maxW = max(maxW, int(uiTextWidth(line.cstring, smallScale)))
    let boxW = maxW + pad * 2
    let lineH = int(uiTextHeight(smallScale)) + scaleBy(4, pct)
    let boxH = lineH * lines.len + pad
    let anchor = l.tooltipAnchor(max(0, view.focusedRow))
    let boxX = max(l.panel.x + scaleBy(4, pct),
                   min(anchor.x - boxW, l.panel.x + l.panel.w - boxW -
                       scaleBy(4, pct)))
    let boxY = max(l.panel.y + scaleBy(4, pct),
                   min(anchor.y, l.panel.y + l.panel.h - boxH -
                       scaleBy(4, pct)))
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(boxX), cint(boxY), cint(boxW), cint(boxH),
                     0xF0201810'u32))
    result = cint(uiFill(commands,int(result),int(maxCommands),
                    cint(boxX), cint(boxY), cint(boxW), cint(scaleBy(2, pct)),
                    0xFFC8A060'u32))
    var lineY = boxY + pad div 2
    for line in lines:
      result = cint(uiText(commands,int(result),int(maxCommands),
                      cint(boxX + pad), cint(lineY), line.cstring,int(smallScale), 0xFFFFE0A0'u32))
      lineY += lineH
