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
import ./[font, menu_box, menu_layout, uv]

type
  ShopTex* = object
    ## One bound atlas for the shop's non-item sprites (coin, portrait).
    slot*, width*, height*: int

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
    scrollRow*: int          ## first visible stock row (window top)
    totalRows*: int          ## stock rows in the whole list, not just visible
    ownerName*: string       ## welcome header title (Owners[].Name)
    welcome*: seq[string]    ## plain-text Owners[].Dialogues lines
    cursors*: ShopTex        ## Cursors: coin, portrait background
    portrait*: ShopTex       ## Portraits/<owner> sheet (64x64 face at 0,0)
    menuTiles*: MenuBoxAtlas ## Maps/MenuTiles: the hover box 9-slice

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

proc emitIcon(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
              tex: ShopTex, dstX, dstY, dstW, dstH: int,
              srcX, srcY, srcW, srcH: int) =
  ## Same textured quad as above, but the source cell is given explicitly:
  ## the portrait face is a 64x64 sub-rect of its sheet and the coin is one
  ## 9x10 Cursors cell.
  if index >= maxCommands or dstW <= 0 or dstH <= 0:
    return
  if tex.width <= 0 or tex.height <= 0 or tex.slot < 0:
    return
  let mapped = spriteUv(srcX, srcY, srcW, srcH, tex.width, tex.height,
                       RhiUvScale)
  if mapped.u1 <= mapped.u0 or mapped.v1 <= mapped.v0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, tex.slot)
  command.x = int32(dstX)
  command.y = int32(dstY)
  command.w = int32(dstW)
  command.h = int32(dstH)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  command.color = 0xFFFFFFFF'u32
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

proc wrapText(font: FontKind, text: string, maxWidth, scale: int): seq[string] =
  ## Greedy word wrap measured with the same layout the draw uses.
  ## ShopMenu.cs:787 wraps the welcome text at 304 px in dialogueFont.
  result = @[]
  if maxWidth <= 0 or text.len == 0:
    result.add text
    return
  var line = ""
  for word in text.splitWhitespace():
    let candidate = if line.len == 0: word else: line & " " & word
    if line.len > 0 and textWidth(font, candidate, scale) > maxWidth:
      result.add line
      line = word
    else:
      line = candidate
  if line.len > 0:
    result.add line

proc drawShopPage*(commands: ptr RhiCmd, count, maxCommands: cint,
                   view: ShopPageView): cint =
  ## Emits the whole page and returns the new command count. The caller keeps
  ## the backdrop; this only owns the menu rect and its contents.
  result = count
  let l = view.layout
  let pct = l.scalePct
  let pad = scaledBy(12, pct)
  let textScale = if pct >= 100: 2 else: 1
  let smallScale = 1
  # Text roles: names, money and "Sold out" are UI text (SpriteFont1); prices,
  # stock, counts, arrows and the tooltip are details (SmallFont). Both fonts
  # share the one uploaded atlas, so a single bind covers the whole page.
  let nameFont = fontSprite
  let nameSize = vanillaScale(nameFont, textScale)
  let detailFont = fontSmall
  let detailSize = vanillaScale(detailFont, smallScale)
  discard beginText(nameFont)

  result = cint(uiBlend(commands,int(result),int(maxCommands),
                   cint(l.panel.x), cint(l.panel.y),
                   cint(l.panel.w), cint(l.panel.h), PanelColor))
  result = cint(uiFill(commands,int(result),int(maxCommands),
                  cint(l.panel.x), cint(l.panel.y),
                  cint(l.panel.w), cint(scaledBy(4, pct)), BorderColor))
  result = cint(uiFill(commands,int(result),int(maxCommands),
                  cint(l.panel.x), cint(l.panel.y + l.panel.h - scaledBy(4, pct)),
                  cint(l.panel.w), cint(scaledBy(4, pct)), BorderColor))

  # Merchant column, entirely left of the panel (ShopMenu.cs:2014-2024):
  # a 64x64 portrait cell scaled 4x at (x-320+20, y+20), and the owner's
  # dialogue as a hover box at y+312 once a portrait is drawn. Only shops whose
  # portrait anchor fits on screen have this column (ShopLayout.portrait is
  # empty otherwise); at 720p it never fits, exactly like vanilla.
  let portrait = l.portrait
  if portrait.w > 0 and view.portrait.width > 0 and view.portrait.height > 0:
    # Themed frame behind the face (ShopMenu.cs:2013, Cursors 603,414,74,74).
    if view.cursors.width > 0 and view.cursors.height > 0:
      emitIcon(commands, result, maxCommands, view.cursors,
               portrait.x, portrait.y,
               scaledBy(ShopPortraitBgSrcSize * ShopPortraitZoom, pct),
               scaledBy(ShopPortraitBgSrcSize * ShopPortraitZoom, pct),
               ShopPortraitBgSrcX, ShopPortraitBgSrcY, ShopPortraitBgSrcSize,
               ShopPortraitBgSrcSize)
    emitIcon(commands, result, maxCommands, view.portrait,
             portrait.x + scaledBy(ShopPortraitInset, pct),
             portrait.y + scaledBy(ShopPortraitInset, pct),
             scaledBy(256, pct), scaledBy(256, pct), 0, 0, 64, 64)
    var rawLines: seq[string] = @[]
    if view.ownerName.len > 0:
      rawLines.add view.ownerName
    for line in view.welcome:
      rawLines.add line
    if rawLines.len > 0:
      # Hover text: dialogueFont, wrapped at 304 in vanilla (ShopMenu.cs:787),
      # drawn at x - textWidth - 64, y+312 (ShopMenu.cs:2024).
      let font = fontSprite
      let size = vanillaScale(font, textScale)
      let wrapWidth = scaledBy(304, pct)
      var lines: seq[string] = @[]
      for line in rawLines:
        for piece in wrapText(font, line, wrapWidth, size):
          lines.add piece
      var boxW = 0
      for line in lines:
        boxW = max(boxW, textWidth(font, line, size))
      let boxPad = scaledBy(8, pct)
      let lineH = lineHeight(font, size)
      let boxH = lineH * lines.len + boxPad * 2
      let boxX = l.panel.x - boxW - scaledBy(64, pct)
      let boxY = l.panel.y + scaledBy(312, pct)
      if boxX > 0:
        # Vanilla draws the hover background with IClickableMenu.drawHoverText,
        # i.e. the menuTexture 9-slice (IClickableMenu.cs:955-1010), not a flat
        # blend. Consume UX B's helper when the MenuTiles atlas is bound and
        # keep the blend as the no-asset fallback.
        if view.menuTiles.width > 0 and boxW + boxPad * 2 >= 40 and
           boxH >= 40:
          result = drawMenuBox(commands, result, maxCommands,
                               view.menuTiles, boxX, boxY,
                               boxW + boxPad * 2, boxH)
        else:
          result = cint(uiBlend(commands, int(result), int(maxCommands),
                           cint(boxX), cint(boxY), cint(boxW + boxPad * 2),
                           cint(boxH), 0xE0201810'u32))
        var lineY = boxY + boxPad
        for line in lines:
          result = textCmds(commands, result, maxCommands, font,
                            cint(boxX + boxPad), cint(lineY), line,
                            cint(size), TextColor)
          lineY += lineH

  # Stock rows, already sliced to the visible window by the host.
  for i in 0 ..< min(view.rows.len, ShopVisibleRows):
    let row = view.rows[i]
    let rect = scaledRect(l.stockRowRect(i), row.scale)
    let focused = not view.focusInventory and i == view.focusedRow
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(rect.x), cint(rect.y), cint(rect.w), cint(rect.h),
                     if focused: RowFocusBlend else: RowBlend))
    let iconBox = max(scaledBy(48, pct), scaledBy(16, pct))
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
    # Centre the line box (lineHeight), not the glyph ink: every row of the
    # list keeps one baseline no matter which letters it carries.
    let nameY = rect.y + rect.h div 2 - lineHeight(nameFont, nameSize) div 2
    result = textCmds(commands, result, maxCommands, nameFont,
                      cint(textX), cint(nameY), row.name, cint(nameSize),
                      TextColor)
    if row.priceText.len > 0:
      let priceW = textWidth(detailFont, row.priceText, detailSize)
      result = textCmds(commands, result, maxCommands, detailFont,
                        cint(rect.x + rect.w - scaledBy(ShopPriceRightInset, pct) - priceW),
                        cint(nameY), row.priceText, cint(detailSize),
                        PriceColor)
      # Currency coin: Cursors (193 + currency * 9, 373, 9, 10) at 4x, right
      # of the price (ShopMenu.cs:1938). Gold is currency 0.
      if view.cursors.width > 0 and view.cursors.height > 0:
        emitIcon(commands, result, maxCommands, view.cursors,
                 rect.x + rect.w - scaledBy(ShopCoinRightInset, pct),
                 rect.y + scaledBy(ShopCoinTopOffset, pct),
                 scaledBy(ShopCoinSrcSize * ShopCoinZoom, pct),
                 scaledBy(ShopCoinSrcHeight * ShopCoinZoom, pct),
                 ShopCoinSrcX, ShopCoinSrcY, ShopCoinSrcSize,
                 ShopCoinSrcHeight)
    if row.stockText.len > 0:
      let stockW = textWidth(detailFont, row.stockText, detailSize)
      result = textCmds(commands, result, maxCommands, detailFont,
                        cint(rect.x + rect.w - pad - stockW),
                        cint(nameY - lineHeight(detailFont, detailSize)),
                        row.stockText, cint(detailSize), DimTextColor)

  if view.empty and view.rows.len == 0:
    # Vanilla only prints "Sold out" when the whole list is empty
    # (ShopMenu.cs:1964-1968); rows never carry a per-line sold-out label.
    let label = "Sold out"
    let labelW = textWidth(nameFont, label, nameSize)
    result = textCmds(commands, result, maxCommands, nameFont,
                      cint(l.panel.x + (l.panel.w - labelW) div 2),
                      cint(l.panel.y + l.panel.h div 2 - lineHeight(nameFont,
                                                                   nameSize) div 2),
                      label, cint(nameSize), SoldOutColor)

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
                     cint(invPanel.w), cint(scaledBy(2, pct)), 0x60C8A060'u32))
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(invPanel.x), cint(invPanel.y + invPanel.h -
                                            scaledBy(2, pct)),
                     cint(invPanel.w), cint(scaledBy(2, pct)), 0x60C8A060'u32))
  for i in 0 ..< min(view.slots.len, ShopInventoryCols * ShopInventoryRows):
    let cell = l.inventoryCellRect(i)
    let focused = view.focusInventory and i == view.focusedSlot
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(cell.x + scaledBy(2, pct)), cint(cell.y + scaledBy(2, pct)),
                     cint(cell.w - scaledBy(4, pct)), cint(cell.h - scaledBy(4, pct)),
                     if focused: RowFocusBlend else: RowBlend))
    let slot = view.slots[i]
    if slot.icon.isSome:
      let inset = scaledBy(6, pct)
      emitIcon(commands, result, maxCommands, slot.icon.get,
               cell.x + inset, cell.y + inset,
               cell.w - inset * 2, cell.h - inset * 2)
    if slot.count > 1:
      let countText = $slot.count
      let countW = textWidth(detailFont, countText, detailSize)
      result = textCmds(commands, result, maxCommands, detailFont,
                        cint(cell.x + cell.w - countW - scaledBy(4, pct)),
                        cint(cell.y + cell.h -
                             lineHeight(detailFont, detailSize) -
                             scaledBy(4, pct)),
                        countText, cint(detailSize), TextColor)

  # Money and currency sit outside the panel's left edge in 1.6.
  let moneyY = l.money.y + (l.money.h - lineHeight(nameFont, nameSize)) div 2
  result = textCmds(commands, result, maxCommands, nameFont,
                    cint(l.money.x), cint(moneyY), view.moneyText,
                    cint(nameSize), TextColor)
  if view.currencyText.len > 0:
    let currencyW = textWidth(detailFont, view.currencyText, detailSize)
    result = textCmds(commands, result, maxCommands, detailFont,
                      cint(l.money.x + l.money.w - currencyW),
                      cint(l.money.y + l.money.h + scaledBy(2, pct)),
                      view.currencyText, cint(detailSize), DimTextColor)

  # Scroll column, entirely OUTSIDE the panel on its right, exactly like
  # vanilla (ShopMenu.cs:380-397 builds it, :1982-1991 draws it): up/down
  # arrows 44x48, a 24-wide runner and the 24x40 bar. Only drawn while the
  # stock list actually scrolls (ShopMenu.cs:1988 `forSale.Count > 4`).
  if view.totalRows > ShopVisibleRows and
     view.cursors.width > 0 and view.cursors.height > 0:
    let arrowX = l.panel.x + l.panel.w + scaledBy(ShopScrollRightInset, pct)
    let upY = l.panel.y + scaledBy(ShopScrollTopInset, pct)
    let downY = l.panel.y + l.panel.h - scaledBy(ShopScrollBottomInset, pct)
    emitIcon(commands, result, maxCommands, view.cursors, arrowX, upY,
             scaledBy(44, pct), scaledBy(48, pct), ShopArrowSrcX,
             ShopArrowUpSrcY, ShopArrowSrcSize, ShopArrowSrcHeight)
    emitIcon(commands, result, maxCommands, view.cursors, arrowX, downY,
             scaledBy(44, pct), scaledBy(48, pct), ShopArrowSrcX,
             ShopArrowDownSrcY, ShopArrowSrcSize, ShopArrowSrcHeight)
    let runnerX = arrowX + scaledBy(ShopScrollBarOffsetX, pct)
    let runnerY = upY + scaledBy(48 + ShopScrollRunnerGap, pct)
    let runnerH = scaledBy(ShopScrollRunnerHeight, pct)
    let barW = scaledBy(ShopScrollBarW, pct)
    let barH = scaledBy(ShopScrollBarH, pct)
    # Runner back texture (6x6 Cursors cell at 4x): top cap, stretched middle
    # and bottom cap. The general nine-slice lives in UX B's menu work; this
    # strip is the only shape the shop needs.
    let capH = scaledBy(ShopScrollBarBackSrcSize * 4, pct)
    if runnerH > capH * 2:
      emitIcon(commands, result, maxCommands, view.cursors, runnerX, runnerY,
               barW, capH, ShopScrollBarBackSrcX, ShopScrollBarBackSrcY,
               ShopScrollBarBackSrcSize, ShopScrollBarBackSrcSize)
      emitIcon(commands, result, maxCommands, view.cursors, runnerX,
               runnerY + runnerH - capH, barW, capH,
               ShopScrollBarBackSrcX, ShopScrollBarBackSrcY,
               ShopScrollBarBackSrcSize, ShopScrollBarBackSrcSize)
      emitIcon(commands, result, maxCommands, view.cursors, runnerX,
               runnerY + capH, barW, runnerH - capH * 2,
               ShopScrollBarBackSrcX + 2, ShopScrollBarBackSrcY + 2,
               ShopScrollBarBackSrcSize - 4, ShopScrollBarBackSrcSize - 4)
    # Thumb position is setScrollBarToCurrentIndex (ShopMenu.cs:918-928):
    # runnerH / (total - 4 + 1) per index, pinned to the bottom at the end.
    let step = runnerH div max(1, view.totalRows - ShopVisibleRows + 1)
    var thumbY = step * view.scrollRow + upY + scaledBy(48 + ShopScrollRunnerGap, pct)
    if view.scrollRow >= view.totalRows - ShopVisibleRows:
      thumbY = downY - barH - scaledBy(ShopScrollRunnerGap, pct)
    emitIcon(commands, result, maxCommands, view.cursors, runnerX, thumbY,
             barW, barH, ShopScrollBarFrontSrcX, ShopScrollBarFrontSrcY,
             ShopScrollBarFrontSrcW, ShopScrollBarFrontSrcH)

  # Tooltip last so nothing paints over it.
  if view.tooltip.isSome:
    var tooltip = view.tooltip.get
    if view.hintText.len > 0:
      tooltip.add "\n" & view.hintText
    let lines = tooltip.split('\n')
    var maxW = 0
    for line in lines:
      maxW = max(maxW, textWidth(detailFont, line, detailSize))
    let boxW = maxW + pad * 2
    let lineH = lineHeight(detailFont, detailSize) + scaledBy(4, pct)
    let boxH = lineH * lines.len + pad
    let anchor = l.tooltipAnchor(max(0, view.focusedRow))
    let boxX = max(l.panel.x + scaledBy(4, pct),
                   min(anchor.x - boxW, l.panel.x + l.panel.w - boxW -
                       scaledBy(4, pct)))
    let boxY = max(l.panel.y + scaledBy(4, pct),
                   min(anchor.y, l.panel.y + l.panel.h - boxH -
                       scaledBy(4, pct)))
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(boxX), cint(boxY), cint(boxW), cint(boxH),
                     0xF0201810'u32))
    result = cint(uiFill(commands,int(result),int(maxCommands),
                    cint(boxX), cint(boxY), cint(boxW), cint(scaledBy(2, pct)),
                    0xFFC8A060'u32))
    var lineY = boxY + pad div 2
    for line in lines:
      result = textCmds(commands, result, maxCommands, detailFont,
                        cint(boxX + pad), cint(lineY), line,
                        cint(detailSize), 0xFFFFE0A0'u32)
      lineY += lineH
