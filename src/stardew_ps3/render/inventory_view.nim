## Drawing for the vanilla Inventory page (InventoryPage.cs / InventoryMenu.cs).
##
## Emission only: the host hands in a flat view, this module pushes rsx2d
## commands. Geometry comes from ui/inventory_page, item icons from
## render/scene.objectSourceRect and the farmer portrait from the appearance
## atlas the world already binds on slot 0.
##
## What is drawn, in vanilla order (InventoryPage.cs:764-890):
##   grid slots + hotbar labels (InventoryMenu.cs:525-548)
##   horizontal partition (InventoryPage.cs:766)
##   equipment icons (InventoryPage.cs:771-865)
##   portrait + farmer (InventoryPage.cs:867-881)
##   name / farm / funds / earnings / date (InventoryPage.cs:883-890)
##   trash can (InventoryPage.cs:893-895), close button (IClickableMenu.cs:127)

import std/options
import bones_rhi
import ../sim/[equipment, items]
import ../ui/[inventory_page, layout, ui_scale]
import ./[appearance, font, scene, tooltip, uv]

type
  InvTex* = object
    ## One bound atlas. width == 0 means "not bound"; the caller then falls
    ## back to flat fills instead of sampling an unrelated sheet.
    slot*, width*, height*: int

  InventoryView* = object
    screenWidth*, screenHeight*: int
    menu*: layout.Rect          ## the 880x680 shell in screen pixels
    selected*: int              ## grid cursor
    equipFocus*: int            ## -1 grid, 0..6 equipment, 7 trash, 8 close
    inventory*: Inventory
    equipment*: EquipmentState
    held*: Option[ItemStack]
    objects*: InvTex            ## Maps/springobjects
    cursors*: InvTex            ## LooseSprites/Cursors
    menuTiles*: InvTex          ## Maps/MenuTiles
    farmer*: InvTex             ## Characters/Farmer appearance atlas
    trashCanLevel*: int         ## Farmer.trashCanLevel: picks the lid sprite
    hasPants*, hasShirt*, hasHair*: bool
    playerName*, farmName*, dateText*: string
    money*, totalEarnings*: int64
    notice*: string
    noticeTicks*: int
    footer*: string

const
  ## Palette matching the rest of the menu pages.
  PanelText* = 0xFF3A2410'u32
  DimText* = 0xFF6A4A28'u32
  SlotFocus* = 0x60D8B060'u32
  SlotBlend* = 0x28A07040'u32
  TrashFocus* = 0x60C04030'u32
  CloseFocus* = 0x60C04030'u32

proc emitSprite(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                tex: InvTex, dstX, dstY, dstW, dstH: int,
                srcX, srcY, srcW, srcH: int, alpha: uint8 = 255) =
  ## One textured quad with texel-centre UVs, following the same rules as
  ## menu_view.emitMenuSprite so the two menu renderers never disagree.
  if index >= maxCommands or dstW <= 0 or dstH <= 0:
    return
  if tex.slot < 0 or tex.width <= 0 or tex.height <= 0:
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
  command.color = (uint32(alpha) shl 24) or 0xFFFFFF'u32
  table[int(index)] = command
  inc index

proc emitCell(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
              tex: InvTex, cell, dstX, dstY, dstW, dstH: int,
              alpha: uint8 = 255) =
  ## One 16x16 MenuTiles cell scaled to the destination.
  let src = standardTileSource(cell, tex.width, tex.height)
  if src.w <= 0:
    return
  emitSprite(commands, index, maxCommands, tex, dstX, dstY, dstW, dstH,
             src.x, src.y, src.w, src.h, alpha)

proc emitLabel(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
               x, y: int, text: string, scale: int, argb: uint32) =
  if index >= maxCommands or text.len == 0:
    return
  let kind = if scale <= 1: fontSmall else: fontSprite
  let size = vanillaScale(kind, scale)
  index = textCmds(commands, index, maxCommands, kind, cint(x), cint(y),
                   text, cint(size), argb)

proc itemIconSource(item: ItemStack): Option[IconRect] =
  ## Objects index Maps/springobjects by their local id. Other item types
  ## (hats, shirts, boots, trinkets) live on sheets this port does not bind,
  ## so they draw the generic slot plus their name instead.
  if item.itemType == "Object":
    objectSourceRect(item.itemId)
  else:
    none(IconRect)

proc drawGrid(view: InventoryView, commands: ptr RhiCmd, index: var cint,
              maxCommands: cint, origin: layout.Rect) =
  for i in 0 ..< layout.InventoryColumns * layout.InventoryRows:
    let cell = layout.inventoryCellRect(origin, i)
    if view.menuTiles.width > 0:
      emitCell(commands, index, maxCommands, view.menuTiles, 10,
               cell.x, cell.y, cell.w, cell.h)
    else:
      index = cint(uiBlend(commands, int(index), int(maxCommands),
                          cint(cell.x + 2), cint(cell.y + 2),
                          cint(cell.w - 4), cint(cell.h - 4), SlotBlend))
    if i == view.selected:
      index = cint(uiBlend(commands, int(index), int(maxCommands),
                          cint(cell.x + 2), cint(cell.y + 2),
                          cint(cell.w - 4), cint(cell.h - 4), SlotFocus))
    if i < view.inventory.slots.len and view.inventory.slots[i].isSome:
      let item = view.inventory.slots[i].get
      let src = itemIconSource(item)
      if src.isSome and view.objects.width > 0:
        let s = src.get
        emitSprite(commands, index, maxCommands, view.objects,
                   cell.x, cell.y, cell.w, cell.h, s.x, s.y, s.w, s.h)
      else:
        index = cint(uiBlend(commands, int(index), int(maxCommands),
                            cint(cell.x + 16), cint(cell.y + 16),
                            cint(32), cint(32), 0xC09A6A3A'u32))
      if item.stack > 1:
        emitLabel(commands, index, maxCommands,
                  uiScreenWidth(cell.x) + 40, uiScreenHeight(cell.y) + 44,
                  $item.stack, 1, 0xFFFFFFFF'u32)
  # Hotbar labels 1..9, 0, -, = above the first row (InventoryMenu.cs:543-548).
  for col in 0 ..< layout.InventoryColumns:
    let cell = layout.inventoryCellRect(origin, col)
    let label = columnLabel(col)
    let width = textWidth(fontSmall, label, vanillaScale(fontSmall, 1))
    emitLabel(commands, index, maxCommands,
              uiScreenWidth(cell.x) + (uiScreenWidth(64) - width) div 2,
              uiScreenHeight(cell.y) - 14, label, 1, DimText)

proc drawEquipment(view: InventoryView, commands: ptr RhiCmd, index: var cint,
                   maxCommands: cint, ux, uy: int) =
  for i, slot in EquipmentMenuSlots:
    let pos = equipmentPosition(i)
    let cellX = ux + pos.x
    let cellY = uy + pos.y
    let focused = view.equipFocus == i
    let equipped = view.equipment.equipped(slot)
    if equipped.isSome:
      if view.menuTiles.width > 0:
        emitCell(commands, index, maxCommands, view.menuTiles,
                 equipmentFilledCell(), uiPx(cellX), uiPx(cellY),
                 uiSpan(cellX, cellX + EquipCell),
                 uiSpan(cellY, cellY + EquipCell))
      else:
        index = cint(uiBlend(commands, int(index), int(maxCommands),
                            cint(uiPx(cellX)), cint(uiPx(cellY)),
                            cint(uiSpan(cellX, cellX + EquipCell)),
                            cint(uiSpan(cellY, cellY + EquipCell)),
                            SlotBlend))
      let item = equipped.get
      let src = itemIconSource(item)
      if src.isSome and view.objects.width > 0:
        let s = src.get
        emitSprite(commands, index, maxCommands, view.objects,
                   uiPx(cellX), uiPx(cellY),
                   uiSpan(cellX, cellX + EquipCell),
                   uiSpan(cellY, cellY + EquipCell), s.x, s.y, s.w, s.h)
      else:
        # No icon sheet for this item type. Vanilla always has the item's own
        # sprite (InventoryPage.cs:771-865); keep only a two-character hint,
        # and only on the focused cell, so it cannot overflow or cover a
        # neighbour.
        if focused:
          let raw = equipmentSlotShortLabel(slot)
          let maxWidth = uiSpan(cellX + 2, cellX + EquipCell - 2)
          let label = fitText(raw, maxWidth,
            proc(s: string): int =
              textWidth(fontSmall, s, vanillaScale(fontSmall, 1)))
          let labelWidth = uiScreenWidth(
            textWidth(fontSmall, label, vanillaScale(fontSmall, 1)))
          emitLabel(commands, index, maxCommands,
                    cellX + (EquipCell - labelWidth) div 2,
                    cellY + (EquipCell - lineHeight(fontSmall, 1)) div 2,
                    label, 1, PanelText)
    else:
      if view.menuTiles.width > 0:
        emitCell(commands, index, maxCommands, view.menuTiles,
                 equipmentPlaceholderCell(slot), uiPx(cellX), uiPx(cellY),
                 uiSpan(cellX, cellX + EquipCell),
                 uiSpan(cellY, cellY + EquipCell))
      else:
        index = cint(uiBlend(commands, int(index), int(maxCommands),
                            cint(uiPx(cellX)), cint(uiPx(cellY)),
                            cint(uiSpan(cellX, cellX + EquipCell)),
                            cint(uiSpan(cellY, cellY + EquipCell)),
                            SlotBlend))
    if focused:
      index = cint(uiBlend(commands, int(index), int(maxCommands),
                          cint(uiPx(cellX)), cint(uiPx(cellY)),
                          cint(uiSpan(cellX, cellX + EquipCell)),
                          cint(uiSpan(cellY, cellY + EquipCell)), SlotFocus))

proc drawPortrait(view: InventoryView, commands: ptr RhiCmd, index: var cint,
                  maxCommands: cint, ux, uy: int) =
  ## Vanilla draws the daybg backdrop 128x192 and the farmer at 4x on top of
  ## it (InventoryPage.cs:867-881, FarmerRenderer.cs:824). The port has no
  ## backdrop slot, so only the farmer is emitted, at the exact vanilla
  ## position and scale; the sprite stays inside the 128x192 portrait frame.
  let px = ux + FarmerPortraitOffsetX
  let py = uy + FarmerPortraitOffsetY
  if view.farmer.width <= 0:
    emitLabel(commands, index, maxCommands, px + 8,
              py + (PortraitBackdropHeight - lineHeight(fontSmall, 1)) div 2,
              "Farmer", 1, DimText)
    return
  const Scale = FarmerPortraitScale
  let dx = uiPx(px)
  let dy = uiPx(py)
  let w = uiSpan(0, 16 * Scale)
  let h = uiSpan(0, 32 * Scale)
  emitSprite(commands, index, maxCommands, view.farmer,
             int(dx), int(dy), w, h, appearance.BaseDownX, 32, 16, 32)
  if view.hasPants:
    emitSprite(commands, index, maxCommands, view.farmer,
               int(dx), int(dy), w, h, appearance.BaseDownX,
               appearance.PantsY + 32, 16, 32)
  if view.hasShirt:
    # Shirt at position + (16 * scale, 56) with an 8x8 source at 4x
    # (FarmerRenderer.cs:684-690, scale 1).
    emitSprite(commands, index, maxCommands, view.farmer,
               uiPx(px + FarmerShirtOffsetX), uiPx(py + FarmerShirtOffsetY),
               uiSpan(0, 8 * Scale), uiSpan(0, 8 * Scale),
               0, appearance.ShirtY, 8, 8)
  if view.hasHair:
    emitSprite(commands, index, maxCommands, view.farmer,
               int(dx), int(dy) + uiPx(4), w, h,
               appearance.BaseDownX, appearance.HairY, 16, 32)

proc drawInfo(view: InventoryView, commands: ptr RhiCmd, index: var cint,
              maxCommands: cint, ux, uy: int) =
  let lines = inventoryInfoLines(view.playerName, view.farmName, view.dateText,
                                 view.money, view.totalEarnings)
  # Name is centred on the portrait column, the other four on the info column
  # (InventoryPage.cs:864-872).
  let nameY = uy + NameOffsetY
  let nameWidth = textWidth(fontSprite, lines[4], vanillaScale(fontSprite, 2))
  emitLabel(commands, index, maxCommands,
            ux + NameCenterOffsetX - uiScreenWidth(nameWidth) div 2,
            nameY, lines[4], 2, PanelText)
  let offsets = [FarmOffsetY, FundsOffsetY, EarningsOffsetY, DateOffsetY]
  for i in 0 ..< 4:
    let line = lines[i]
    let width = textWidth(fontSprite, line, vanillaScale(fontSprite, 2))
    emitLabel(commands, index, maxCommands,
              ux + InfoOffsetX - uiScreenWidth(width) div 2,
              uy + InfoOffsetY + offsets[i], line, 2,
              if i == 3: 0xFF2E1C0C'u32 else: PanelText)

proc drawTrash(view: InventoryView, commands: ptr RhiCmd, index: var cint,
               maxCommands: cint, ux, uy: int) =
  let pos = trashPosition(layout.GameMenuWidth)
  let x = uiPx(ux + pos.x)
  let y = uiPx(uy + pos.y)
  let w = uiSpan(0, TrashWidth)
  let h = uiSpan(0, TrashHeight)
  if view.equipFocus == InventoryTrashFocus:
    index = cint(uiBlend(commands, int(index), int(maxCommands),
                        cint(x - 4), cint(y - 4), cint(w + 8), cint(h + 8),
                        TrashFocus))
  if view.cursors.width > 0:
    # InventoryPage.cs:97 / :873: the can and lid cells shift 18 px per
    # trash-can upgrade level.
    let srcX = 564 + view.trashCanLevel * 18
    emitSprite(commands, index, maxCommands, view.cursors,
               int(x), int(y), w, h, srcX, 102, 18, 26)
    emitSprite(commands, index, maxCommands, view.cursors,
               int(x) + uiPx(60), int(y) + uiPx(40), w,
               uiSpan(0, 40), srcX, 129, 18, 10)
  emitLabel(commands, index, maxCommands, ux + pos.x + 4,
            uy + pos.y + TrashHeight + 2, "Trash", 1, DimText)

proc drawOrganize(view: InventoryView, commands: ptr RhiCmd, index: var cint,
                  maxCommands: cint, ux, uy: int) =
  ## InventoryPage.cs:103: 64x64 Cursors cell (162,440) at 4x, right of the
  ## shell; focused it gets the same warm highlight as the other buttons.
  let pos = organizePosition(layout.GameMenuWidth, layout.GameMenuHeight)
  let x = uiPx(ux + pos.x)
  let y = uiPx(uy + pos.y)
  let size = uiSpan(0, 64)
  if view.equipFocus == InventoryOrganizeFocus:
    index = cint(uiBlend(commands, int(index), int(maxCommands),
                        cint(x - 4), cint(y - 4), cint(size + 8),
                        cint(size + 8), TrashFocus))
  if view.cursors.width > 0:
    emitSprite(commands, index, maxCommands, view.cursors,
               int(x), int(y), size, size, 162, 440, 16, 16)

proc drawClose(view: InventoryView, commands: ptr RhiCmd, index: var cint,
               maxCommands: cint, ux, uy: int) =
  let pos = closePosition(layout.GameMenuWidth)
  let x = uiPx(ux + pos.x)
  let y = uiPx(uy + pos.y)
  let size = uiSpan(0, CloseWidth)
  if view.equipFocus == InventoryCloseFocus:
    index = cint(uiBlend(commands, int(index), int(maxCommands),
                        cint(x - 4), cint(y - 4), cint(size + 8),
                        cint(size + 8), CloseFocus))
  if view.cursors.width > 0:
    emitSprite(commands, index, maxCommands, view.cursors,
               int(x), int(y), size, size, 337, 494, 12, 12)

proc focusedItem(view: InventoryView): Option[ItemStack] =
  ## The item under the pad cursor: a grid slot or one of the seven
  ## equipment cells.
  if view.equipFocus < 0:
    if view.selected >= 0 and view.selected < view.inventory.slots.len:
      return view.inventory.slots[view.selected]
    return none(ItemStack)
  let slot = focusSlot(view.equipFocus)
  if slot.isSome:
    return view.equipment.equipped(slot.get)
  none(ItemStack)

proc tooltipContent(view: InventoryView, ux, uy: int):
    tuple[box: TooltipBox, lines: seq[string]] =
  ## Box and wrapped lines of the cursor tooltip, empty when the focused slot
  ## holds nothing.
  let item = view.focusedItem()
  if item.isNone:
    return
  let it = item.get
  var lines: seq[string] = @[if it.name.len > 0: it.name else: it.itemId]
  if it.stack > 1:
    lines.add "x" & $it.stack
  if it.quality > 0:
    lines.add ["", "Silver", "Gold", "Iridium"][min(3, it.quality)] & " quality"
  if it.itemType.len > 0:
    lines.add it.itemType
  result.lines = tooltipLines(lines, TooltipMaxWidth, measureSmall)
  var anchorX, anchorY: int
  if view.equipFocus < 0:
    let cell = layout.inventoryCellRect(layout.inventoryOrigin(view.menu),
                                       view.selected)
    anchorX = uiScreenWidth(cell.x) + uiScreenWidth(cell.w)
    anchorY = uiScreenHeight(cell.y)
  else:
    let pos = equipmentPosition(view.equipFocus)
    anchorX = ux + pos.x + EquipCell
    anchorY = uy + pos.y
  let lineH = lineHeight(fontSmall, vanillaScale(fontSmall, 1))
  result.box = tooltipLayout(result.lines,
                             anchorX, anchorY,
                             uiScreenWidth(view.screenWidth),
                             uiScreenHeight(view.screenHeight),
                             lineH, measure = measureSmall)

proc tooltipBoxFor*(view: InventoryView): Option[TooltipBox] =
  ## The box the cursor tooltip occupies in 720p UI space, none when the
  ## focused slot is empty. Exposed so layout tests can exclude the cursor
  ## overlay (vanilla's drawHoverText may overlap the page chrome).
  view.tooltipContent(uiScreenWidth(view.menu.x),
                      uiScreenHeight(view.menu.y)).box.option

proc drawTooltip(view: InventoryView, commands: ptr RhiCmd, index: var cint,
                 maxCommands: cint, ux, uy: int) =
  ## Cursor tooltip for the focused slot (IClickableMenu.drawHoverText,
  ## IClickableMenu.cs:996-1414). Vanilla shows the item's name and details;
  ## the port only owns the fields the save model carries.
  let content = view.tooltipContent(ux, uy)
  if content.lines.len == 0:
    return
  let lineH = lineHeight(fontSmall, vanillaScale(fontSmall, 1))
  index = tooltipCmds(commands, index, maxCommands, content.box, content.lines,
                      lineH)

proc drawInventoryPage*(commands: ptr RhiCmd, count, maxCommands: cint,
                        view: InventoryView): cint =
  ## Emits the inventory page inside an already drawn GameMenu shell.
  result = count
  discard beginText(fontSprite)
  let menu = view.menu
  let ux = uiScreenWidth(menu.x)
  let uy = uiScreenHeight(menu.y)
  let origin = layout.inventoryOrigin(menu)

  view.drawGrid(commands, result, maxCommands, origin)

  # Horizontal partition under the grid (InventoryPage.cs:766).
  let partitionY = menu.y + uiPx(PartitionOffsetY)
  result = cint(uiFill(commands, int(result), int(maxCommands),
                       cint(menu.x + uiPx(16)), cint(partitionY),
                       cint(menu.w - uiPx(32)), cint(max(1, uiSpan(0, 4))),
                       0xFF7A4E2D'u32))

  view.drawEquipment(commands, result, maxCommands, ux, uy)
  view.drawPortrait(commands, result, maxCommands, ux, uy)
  view.drawInfo(commands, result, maxCommands, ux, uy)
  view.drawTrash(commands, result, maxCommands, ux, uy)
  view.drawOrganize(commands, result, maxCommands, ux, uy)
  view.drawClose(commands, result, maxCommands, ux, uy)
  # Tooltip last so nothing paints over it.
  view.drawTooltip(commands, result, maxCommands, ux, uy)

  if view.held.isSome:
    let src = itemIconSource(view.held.get)
    if src.isSome and view.objects.width > 0:
      let s = src.get
      let cell = layout.inventoryCellRect(origin, view.selected)
      emitSprite(commands, result, maxCommands, view.objects,
                 cell.x + 10, cell.y + 10, 44, 44, s.x, s.y, s.w, s.h, 190)

  if view.noticeTicks > 0 and view.notice.len > 0:
    emitLabel(commands, result, maxCommands, ux + 32,
              uy + layout.GameMenuHeight - 68, view.notice, 1, 0xFF8A2A1A'u32)
  if view.footer.len > 0:
    emitLabel(commands, result, maxCommands, ux + 32,
              uy + layout.GameMenuHeight - 36, view.footer, 1, DimText)
