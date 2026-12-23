## Drawing for the vanilla GameMenu shell. Emission only: the host builds a
## plain `GameMenuView` from its globals and this module pushes rsx2d commands.
##
## Moved out of ps3_main in the stage-3 refactor. Geometry lives in ui/layout;
## item icons resolve through render/scene.objectSourceRect, and the tab strip
## stays textual until the MenuTiles/Cursors_1_6 sheets are staged.
##
## The sprite encoding duplicates the small quad-to-command conversion instead
## of exporting emitSceneQuad, so this module owns no other renderer's inter-
## nals. Dedupe later if the host pass grows a shared emitter.

import std/options
import bones_rhi
import ../sim/[equipment, items]
import ../ui/[game_menu, layout, pages_common, pages_options, ui_scale, ux_hints]
import ./[font, menu_box, pages_menu, scene, uv]
export menu_box

type
  MenuIconTex* = object
    ## Objects atlas bound for this frame. width == 0 means "not bound", in
    ## which case inventory cells fall back to flat squares.
    slot*, width*, height*: int

  GameMenuView* = object
    open*: bool
    screenWidth*, screenHeight*: int
    tab*: GameMenuTab
    selected*: int              ## cursor clamped by the host (cursorClamp)
    ## Equipment focus on the inventory page: 0 = item grid, else
    ## EquipmentMenuSlots[equipFocus - 1]. One-based so a default-constructed
    ## view keeps the plain grid.
    equipFocus*: int
    notice*: string
    noticeTicks*: int
    inventory*: Inventory
    equipment*: EquipmentState
    held*: Option[ItemStack]
    ## Page state and the real save snapshot behind it (ui/menu_data).
    pages*: MenuPages
    options*: MenuOptions
    data*: MenuData
    objects*: MenuIconTex
    cursors*: MenuIconTex   ## LooseSprites/Cursors: the tab icons
    mapAtlas*: pages_menu.MapAtlas ## LooseSprites/map* on the overlay slot
                                   ## while the Map tab is open
    socialPortrait*: pages_menu.MapAtlas ## Portraits strip (slot 14) while
                                         ## the Social tab is open
    animalAtlas*: pages_menu.AnimalAtlas ## Animals atlas on the same overlay
                                   ## slot while the Animals tab is open
    menuTiles*: MenuBoxAtlas ## Maps/MenuTiles: the vanilla 9-slice chrome
    farmer*: MenuIconTex    ## Characters/Farmer appearance atlas (slot 0)
    hasPants*, hasShirt*, hasHair*: bool
    totalEarnings*: int64
    playerName*, farmName*: string
    money*: int64
    dateText*: string

const TabIconSrc = [
  # One 16x16 cell per tab, in GameMenuTab order, from ui_atlas.json:
  # inventory (0,368), skills (16,368), social (32,368), map (48,368),
  # crafting (64,368), animals (16,2256), powers (0,2256), collections
  # (80,368), options (96,368), exit (112,368). GameMenu.cs:530-538 draws
  # them from mouseCursors at (num * 16, 368) and moves the active one +8 y.
  (x: 0, y: 368), (x: 16, y: 368), (x: 32, y: 368), (x: 48, y: 368),
  (x: 64, y: 368), (x: 16, y: 2256), (x: 0, y: 2256), (x: 80, y: 368),
  (x: 96, y: 368), (x: 112, y: 368)]

proc gameMenuTabName(tab: GameMenuTab): string =
  case tab
  of gmInventory: "Inventory"
  of gmSkills: "Skills"
  of gmSocial: "Social"
  of gmMap: "Map"
  of gmCrafting: "Crafting"
  of gmAnimals: "Animals"
  of gmPowers: "Powers"
  of gmCollections: "Collections"
  of gmOptions: "Options"
  of gmExit: "Exit"

proc gameMenuTabShort(tab: GameMenuTab): string =
  ## Compact tab-strip label. Vanilla draws a Cursors icon per tab; the port
  ## labels the strip until the menu atlas lands, because binding that slot
  ## together with the panel stalls RPCS3's texture pass (see the module doc).
  ## Four characters keep the label inside the 64 px cell at SmallFont scale 1
  ## (roughly 12 px per character plus the 6 px left inset).
  case tab
  of gmInventory: "Inv"
  of gmSkills: "Skil"
  of gmSocial: "Soc"
  of gmMap: "Map"
  of gmCrafting: "Craf"
  of gmAnimals: "Anim"
  of gmPowers: "Powr"
  of gmCollections: "Coll"
  of gmOptions: "Opt"
  of gmExit: "Exit"

proc emitMenuSprite(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                    textures: MenuIconTex,
                    dstX, dstY, dstW, dstH: int,
                    srcX, srcY, srcW, srcH: int, alpha: uint8 = 255) =
  ## One textured quad, matching hud_view.emitSceneQuad's sprite branch. The
  ## index only advances when a command was actually written.
  if index >= maxCommands or dstW <= 0 or dstH <= 0:
    return
  if textures.slot < 0 or textures.width <= 0 or textures.height <= 0:
    return
  let mapped = spriteUv(srcX, srcY, srcW, srcH,
                        textures.width, textures.height, RhiUvScale)
  if mapped.u1 <= mapped.u0 or mapped.v1 <= mapped.v0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, textures.slot)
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

proc menuLabel(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
               x, y: int, text: string, scale: int, argb: uint32) =
  ## One line of GameMenu text. `scale` is the legacy baked-font scale: 1 is
  ## the tab strip and the footer hints, which are SmallFont details sized to
  ## the 64 px tab cells, and 2/3 are page titles and item names in
  ## SpriteFont1. The y is the top of the line box, matching the baked cell top.
  if index >= maxCommands:
    return
  let kind = if scale <= 1: fontSmall else: fontSprite
  let size = vanillaScale(kind, scale)
  index = textCmds(commands, index, maxCommands, kind,
                   cint(x), cint(y), text, cint(size), argb)

proc menuItemSource(item: ItemStack, sheetWidth, sheetHeight: int): Option[IconRect] =
  ## Single icon resolver (sim/items.resolveItemIcon) mapped into the packed
  ## item atlas (render/scene.itemIconSourceRect). Covers Objects, tools and
  ## weapons; types with no staged sheet still fall back to a flat square.
  itemIconSourceRect(resolveItemIcon(item), sheetWidth, sheetHeight)

proc equipmentSlotLabel(slot: EquipmentSlot): string =
  case slot
  of slotHat: "Hat"
  of slotShirt: "Shirt"
  of slotPants: "Pants"
  of slotBoots: "Boots"
  of slotLeftRing: "Ring L"
  of slotRightRing: "Ring R"
  of slotTrinket: "Trinket"

proc drawGameMenu*(commands: ptr RhiCmd, count, maxCommands: cint,
                   view: GameMenuView): cint =
  ## GameMenu shell: 880x680 cream panel, ten vanilla tabs and the live
  ## inventory page. Vanilla draws fadeToBlackRect over the viewport at 0.4
  ## (GameMenu.cs:489); the port dims only the four bands the opaque panel does
  ## not cover, which is visually identical and avoids a full-screen blend.
  result = count
  if not view.open:
    return
  discard beginText(fontSprite)
  # Map grows the shell by 128 px to the right (GameMenu.cs:422-431); every
  # other page keeps the 880x680 rect from GameMenu.cs:88.
  let menu = layout.gameMenuRectFor(view.screenWidth, view.screenHeight,
                                    if view.tab == gmMap:
                                      layout.MapTabExtraWidth
                                    else:
                                      0)
  ## Text-space origin: menu is a screen-space rect, but textCmds applies the
  ## UI scale to its origin itself, so every label is positioned in raw 720p
  ## UI units. Quads keep using the screen-space rect above.
  let ux = uiScreenWidth(menu.x)
  let uy = uiScreenHeight(menu.y)
  let uh = uiScreenHeight(menu.h)
  let topH = max(0, menu.y)
  let bottomY = menu.y + menu.h
  let bottomH = max(0, view.screenHeight - bottomY)
  let leftW = max(0, menu.x)
  let rightX = menu.x + menu.w
  let rightW = max(0, view.screenWidth - rightX)
  if topH > 0:
    result = cint(uiBlend(commands,int(result),int(maxCommands), 0, 0,
                     cint(view.screenWidth), cint(topH), 0x70000000'u32))
  if bottomH > 0:
    result = cint(uiBlend(commands,int(result),int(maxCommands), 0, cint(bottomY),
                     cint(view.screenWidth), cint(bottomH), 0x70000000'u32))
  if leftW > 0:
    result = cint(uiBlend(commands,int(result),int(maxCommands), 0, cint(menu.y),
                     cint(leftW), cint(menu.h), 0x70000000'u32))
  if rightW > 0:
    result = cint(uiBlend(commands,int(result),int(maxCommands), cint(rightX),
                     cint(menu.y), cint(rightW), cint(menu.h), 0x70000000'u32))
  if view.menuTiles.width > 0:
    # Vanilla chrome: the 9-slice of Maps/MenuTiles (17 quads with shadow).
    result = drawMenuBox(commands, result, maxCommands, view.menuTiles,
                         menu.x, menu.y, menu.w, menu.h)
  else:
    result = cint(uiBlend(commands,int(result),int(maxCommands), cint(menu.x), cint(menu.y),
                     cint(menu.w), cint(menu.h), 0xFFF3E6C8'u32))
    const Border = 4
    result = cint(uiBlend(commands,int(result),int(maxCommands), cint(menu.x), cint(menu.y),
                     cint(menu.w), cint(Border), 0xFF7A4E2D'u32))
    result = cint(uiBlend(commands,int(result),int(maxCommands), cint(menu.x),
                     cint(menu.y + menu.h - Border), cint(menu.w),
                     cint(Border), 0xFF7A4E2D'u32))
    result = cint(uiBlend(commands,int(result),int(maxCommands), cint(menu.x), cint(menu.y),
                     cint(Border), cint(menu.h), 0xFF7A4E2D'u32))
    result = cint(uiBlend(commands,int(result),int(maxCommands),
                     cint(menu.x + menu.w - Border), cint(menu.y),
                     cint(Border), cint(menu.h), 0xFF7A4E2D'u32))

  for i in 0 ..< layout.TabCount:
    let tab = GameMenuTab(i)
    let tr = layout.tabRect(menu, i)
    let selected = tab == view.tab
    # The active tab slides 8 px down, exactly like the vanilla icon
    # (GameMenu.cs:530-538); no highlight rect is drawn behind it.
    let ty = tr.y + uiPx(if selected: 8 else: 0)
    if view.cursors.width > 0 and view.cursors.height > 0:
      let icon = TabIconSrc[ord(tab)]
      # 16x16 cell drawn 4x at 720p. At 150% the edge rule gives 96x96, which
      # is exactly the 6x integer zoom (4 * 1.5), so the atlas grid stays
      # uniform; uiSpan is used because the destination is the 720p rect, not
      # a zoom constant.
      emitMenuSprite(commands, result, maxCommands, view.cursors,
                     tr.x, ty, uiSpan(0, 64), uiSpan(0, 64),
                     icon.x, icon.y, 16, 16)
    else:
      # No atlas bound: keep the compact text so the strip is still usable.
      menuLabel(commands, result, maxCommands,
                uiScreenWidth(tr.x) + 6, uiScreenHeight(ty) + 20,
                tab.gameMenuTabShort, 1,
                if selected: 0xFF3A2410'u32 else: 0xFF6A4A28'u32)

  # Page title sits just under the lifted tab strip and above the page body
  # (pages start at PageTop = 150).
  menuLabel(commands, result, maxCommands, ux + 32, uy + 84,
            view.tab.gameMenuTabName, 2, 0xFF3A2410'u32)
  if view.noticeTicks > 0 and view.notice.len > 0:
    # The blocked-close notice lives above the footer so it never covers the
    # page rows.
    menuLabel(commands, result, maxCommands, ux + 32, uy + uh - 68,
              view.notice, 1, 0xFF8A2A1A'u32)

  case view.tab
  of gmInventory:
    ## The live inventory grid stays here; every other page is emitted by
    ## render/pages_menu so this module keeps owning the shell.
    let origin = layout.inventoryOrigin(menu)
    let inv = view.inventory
    let selected = view.selected
    let objectsBound = view.objects.width > 0
    for i in 0 ..< game_menu.GridCapacity:
      let cell = layout.inventoryCellRect(origin, i)
      let isSel = i == selected
      result = cint(uiBlend(commands,int(result),int(maxCommands),
                       cint(cell.x + 2), cint(cell.y + 2),
                       cint(cell.w - 4), cint(cell.h - 4),
                       if isSel: 0x70D8B060'u32 else: 0x28A07040'u32))
      if i >= inv.slots.len or inv.slots[i].isNone:
        continue
      let item = inv.slots[i].get
      if objectsBound:
        let src = menuItemSource(item, view.objects.width,
                                 view.objects.height)
        if src.isSome:
          let s = src.get
          emitMenuSprite(commands, result, maxCommands, view.objects,
                         cell.x, cell.y, 64, 64, s.x, s.y, s.w, s.h)
        else:
          result = cint(uiBlend(commands,int(result),int(maxCommands),
                           cint(cell.x + 16), cint(cell.y + 16),
                           cint(32), cint(32), 0xC09A6A3A'u32))
      if item.stack > 1:
        menuLabel(commands, result, maxCommands,
                  uiScreenWidth(cell.x) + 36, uiScreenHeight(cell.y) + 42,
                  $item.stack, 1, 0xFFFFFFFF'u32)
    if view.held.isSome:
      let src = menuItemSource(view.held.get, view.objects.width,
                               view.objects.height)
      if src.isSome:
        let s = src.get
        let cell = layout.inventoryCellRect(origin, selected)
        emitMenuSprite(commands, result, maxCommands, view.objects,
                       cell.x + 10, cell.y + 10, 44, 44,
                       s.x, s.y, s.w, s.h, 190)
    let originUiX = uiScreenWidth(origin.x)
    let originUiY = uiScreenHeight(origin.y)
    # Equipment strip under the grid, one cell per EquipmentMenuSlots entry
    # (InventoryPage.cs:71-153). The item description moves below it so the
    # two never overlap.
    const EquipCell = 56
    const EquipGap = 4
    let equipY = originUiY + layout.InventoryRows * layout.InventoryCell + 8
    if view.equipFocus > 0:
      # The strip only draws while it is focused, so the default inventory
      # frame keeps its exact command count (tests/rhi_golden.nim).
      for i, slot in EquipmentMenuSlots:
        let cellX = originUiX + i * (EquipCell + EquipGap)
        let focused = i == view.equipFocus - 1
        result = cint(uiBlend(commands,int(result),int(maxCommands),
                         cint(uiPx(cellX)), cint(uiPx(equipY)),
                         cint(uiSpan(cellX, cellX + EquipCell)),
                         cint(uiSpan(equipY, equipY + EquipCell)),
                         (if focused: 0x70D8B060'u32 else: 0x28A07040'u32)))
        menuLabel(commands, result, maxCommands, cellX + 4, equipY + 2,
                  equipmentSlotLabel(slot), 1,
                  (if focused: 0xFF3A2410'u32 else: 0xFF6A4A28'u32))
        let equipped = view.equipment.equipped(slot)
        if equipped.isSome:
          let itemName = equipped.get.name
          let short = if itemName.len > 9: itemName[0 ..< 9] else: itemName
          menuLabel(commands, result, maxCommands, cellX + 4, equipY + 24,
                    short, 1, 0xFF3A2410'u32)
    let footerY =
      if view.equipFocus > 0: equipY + EquipCell + 20
      else: originUiY + layout.InventoryRows * layout.InventoryCell + 20
    if selected < inv.slots.len and inv.slots[selected].isSome:
      let item = inv.slots[selected].get
      menuLabel(commands, result, maxCommands, originUiX, footerY,
                item.name & "  x" & $item.stack, 2, 0xFF3A2410'u32)
      let kind = if item.objType.len > 0: item.objType else: item.itemType
      menuLabel(commands, result, maxCommands, originUiX,
                footerY + fontLineHeight(fontSprite) *
                vanillaScale(fontSprite, 2),
                kind & "   " & $item.price & "g", 1, 0xFF6A4A28'u32)
    else:
      menuLabel(commands, result, maxCommands, originUiX, footerY,
                "Empty slot", 2, 0xFF6A4A28'u32)
    var footer = flowHintText(flowGameMenu)
    when defined(sdvDebug):
      # -d:sdvDebug keeps Square=save and Triangle=advance-day, so the release
      # "Square split" hint would be false in a debug build.
      footer = hintText([hintMove, hintBack, hintSwitchTab])
    menuLabel(commands, result, maxCommands, originUiX,
              uy + uh - 36, footer, 1, 0xFF6A4A28'u32)
    # Bottom info column (InventoryPage.draw, InventoryPage.cs:864-872):
    # player name under the portrait column, then farm name, funds and date
    # centred at x + 576. Dialogue font at scale 1; the date is dimmed.
    # textWidth is a screen-pixel measurement, so every centring offset is
    # converted back to UI space before it is used as an origin.
    let infoX = ux + 32 + 512 + 32
    let infoY = uy + layout.BorderWidth + layout.SpaceToClearTopBorder
    menuLabel(commands, result, maxCommands,
              ux + 192 - 8 -
              uiScreenWidth(textWidth(fontSprite, view.playerName)) div 2,
              infoY + 448 + 8, view.playerName, 2, 0xFF3A2410'u32)
    let farmLine = "Farm: " & view.farmName
    menuLabel(commands, result, maxCommands,
              infoX - uiScreenWidth(textWidth(fontSprite, farmLine)) div 2,
              infoY + 256 + 4, farmLine, 2, 0xFF3A2410'u32)
    let fundsLine = "Current Funds: " & $view.money & "g"
    menuLabel(commands, result, maxCommands,
              infoX - uiScreenWidth(textWidth(fontSprite, fundsLine)) div 2,
              infoY + 320 + 4, fundsLine, 2, 0xFF3A2410'u32)
    menuLabel(commands, result, maxCommands,
              infoX - uiScreenWidth(textWidth(fontSprite, view.dateText)) div 2,
              infoY + 448, view.dateText, 2, 0xFF2E1C0C'u32)
  else:
    result = drawMenuPages(commands, result, maxCommands, view.tab,
                           view.pages, view.data, view.options, menu,
                           view.selected, view.mapAtlas, view.socialPortrait,
                           MapAtlas(slot: view.cursors.slot,
                                    width: view.cursors.width,
                                    height: view.cursors.height),
                           SkillIconAtlas(slot: view.cursors.slot,
                                          width: view.cursors.width,
                                          height: view.cursors.height),
                           view.animalAtlas)
