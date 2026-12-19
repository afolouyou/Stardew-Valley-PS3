## Drawing for the Chest ItemGrabMenu. Emission only: the host hands a plain
## ItemGrabView and this module pushes rsx2d commands. Geometry is authored in
## 720p UI space and mapped with ui_scale, like the rest of the menu chrome.
##
## Vanilla draws the chest grid above the player inventory, both 12 columns
## (InventoryMenu.cs:78-85), with the held item following the cursor. No
## source data is read here.

import std/options
import bones_rhi
import ../sim/[containers, items]
import ../ui/[item_grab, layout, ui_scale]
import ./[font, menu_box, scene, uv]

type
  GrabIconTex* = object
    ## Objects atlas bound for this frame. width == 0 means "not bound" and
    ## item cells fall back to flat squares.
    slot*, width*, height*: int

  ItemGrabView* = object
    screenWidth*, screenHeight*: int
    chest*: Inventory
    player*: Inventory
    focus*: GrabFocus
    cursor*: int
    held*: Option[ItemStack]
    notice*: string
    objects*: GrabIconTex
    menuTiles*: MenuBoxAtlas
    chestTitle*: string

const
  Cell* = 64
  Cols* = 12
  PanelPad* = 24
  TextColor* = 0xFF3A2410'u32
  DimText* = 0xFF6A4A28'u32
  SlotFill* = 0x30A07040'u32
  CursorFill* = 0x90F0D070'u32

proc emitSprite(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                tex: GrabIconTex, dstX, dstY, dstW, dstH: int,
                srcX, srcY, srcW, srcH: int) =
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

proc itemIcon(item: ItemStack): Option[IconRect] =
  ## Same rule as the GameMenu inventory page: Object rows index
  ## Maps/springobjects by their local id; everything else (tools, furniture,
  ## wallpaper) falls back to a flat square rather than borrowing an icon.
  if item.itemType in ["Object", "BigCraftable"]:
    objectSourceRect(if item.spriteIndex >= 0: $item.spriteIndex
                     else: item.itemId)
  else:
    none(IconRect)

proc label(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
           x, y: int, text: string, scale: int, argb: uint32) =
  let kind = if scale <= 1: fontSmall else: fontSprite
  let size = vanillaScale(kind, scale)
  index = textCmds(commands, index, maxCommands, kind, cint(x), cint(y),
                   text, cint(size), argb)

proc drawGrid(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
              inv: Inventory, originX, originY: int, focused: bool,
              cursor: int, view: ItemGrabView) =
  ## One 12-column grid. Slots are 64x64 UI px; the icon is the vanilla 4x
  ## 16x16 cell and the stack count sits at the bottom-right of the cell.
  for i in 0 ..< inv.slots.len:
    let col = i mod Cols
    let row = i div Cols
    let x = originX + col * Cell
    let y = originY + row * Cell
    let sx = uiPx(x)
    let sy = uiPx(y)
    let size = uiPx(Cell)
    index = cint(uiBlend(commands, int(index), int(maxCommands),
                         int32(sx), int32(sy), int32(size), int32(size),
                         SlotFill))
    if focused and i == cursor:
      index = cint(uiBlend(commands, int(index), int(maxCommands),
                           int32(sx), int32(sy), int32(size), int32(size),
                           CursorFill))
    if inv.slots[i].isSome:
      let item = inv.slots[i].get
      let icon = itemIcon(item)
      if icon.isSome:
        let r = icon.get
        emitSprite(commands, index, maxCommands, view.objects,
                   sx + uiPx(16), sy + uiPx(16), uiPx(32), uiPx(32),
                   r.x, r.y, r.w, r.h)
      else:
        index = cint(uiBlend(commands, int(index), int(maxCommands),
                             int32(sx + uiPx(20)), int32(sy + uiPx(20)),
                             int32(uiPx(24)), int32(uiPx(24)), 0xFFB08040'u32))
      if item.stack > 1:
        label(commands, index, maxCommands, x + 6, y + Cell - 22,
              $item.stack, 1, TextColor)

proc drawItemGrab*(commands: ptr RhiCmd, count, maxCommands: cint,
                   view: ItemGrabView): cint =
  result = count
  if view.objects.width < 0 and view.menuTiles.width <= 0:
    discard
  discard beginText(fontSprite)
  let sw = uiScreenWidth(view.screenWidth)
  let sh = uiScreenHeight(view.screenHeight)
  let rows = chestRows(view.chest)
  let panelW = Cols * Cell + PanelPad * 2
  let panelH = (rows + 3) * Cell + 150
  let px = max(0, (sw - panelW) div 2)
  let py = max(0, (sh - panelH) div 2)
  let panelX = uiPx(px)
  let panelY = uiPx(py)
  let panelWpx = uiPx(panelW)
  let panelHpx = uiPx(panelH)
  # Dim the world behind the menu, then the parchment panel.
  result = cint(uiBlend(commands, int(result), int(maxCommands), 0, 0,
                        int32(view.screenWidth), int32(view.screenHeight),
                        0x70000000'u32))
  if view.menuTiles.width > 0:
    result = drawMenuBox(commands, result, maxCommands, view.menuTiles,
                         panelX, panelY, panelWpx, panelHpx)
  else:
    result = cint(uiBlend(commands, int(result), int(maxCommands),
                          int32(panelX), int32(panelY), int32(panelWpx),
                          int32(panelHpx), 0xFFF3E6C8'u32))
  let contentX = px + PanelPad
  let contentY = py + 34
  label(commands, result, maxCommands, contentX, py + 6,
        if view.chestTitle.len > 0: view.chestTitle else: "Chest", 2, TextColor)
  drawGrid(commands, result, maxCommands, view.chest, contentX, contentY,
           view.focus == gfChest, view.cursor, view)
  let bagY = contentY + rows * Cell + 26
  label(commands, result, maxCommands, contentX, bagY - 24, "Inventory", 1,
        DimText)
  drawGrid(commands, result, maxCommands, view.player, contentX, bagY,
           view.focus == gfInventory, view.cursor, view)
  # Held stack follows the cursor cell.
  if view.held.isSome:
    let inv = if view.focus == gfChest: view.chest else: view.player
    let capacity = inv.slots.len
    if capacity > 0:
      let cursor = max(0, min(view.cursor, capacity - 1))
      let hx = contentX + (cursor mod Cols) * Cell
      let hy = (if view.focus == gfChest: contentY
                else: bagY) + (cursor div Cols) * Cell
      let icon = itemIcon(view.held.get)
      if icon.isSome:
        let r = icon.get
        emitSprite(commands, result, maxCommands, view.objects,
                   uiPx(hx + 12), uiPx(hy + 12), uiPx(40), uiPx(40),
                   r.x, r.y, r.w, r.h)
  let footerY = py + panelH - 26
  label(commands, result, maxCommands, contentX, footerY,
        "Cross move   Square one   R1 take all   L1+R1 fill   Triangle sort   Tri+Square trash   L1/R1 grid   Circle close",
        1, DimText)
  if view.notice.len > 0:
    label(commands, result, maxCommands, contentX, footerY - 20,
          view.notice, 1, 0xFF8A2A1A'u32)
