## Drawing for the vanilla GameMenu shell. Emission only: the host builds a
## plain `GameMenuView` from its globals and this module pushes rsx2d commands.
##
## Moved out of ps3_main in the stage-3 refactor. Geometry lives in ui/layout;
## the inventory page lives in render/inventory_view and the tab strip stays
## textual until the MenuTiles/Cursors_1_6 sheets are staged.
##
## The sprite encoding duplicates the small quad-to-command conversion instead
## of exporting emitSceneQuad, so this module owns no other renderer's inter-
## nals. Dedupe later if the host pass grows a shared emitter.

import std/options
import bones_rhi
import ../sim/[equipment, items]
import ../ui/[game_menu, layout, pages_common, pages_options, ui_scale, ux_hints]
import ./[font, inventory_view, menu_box, pages_menu, uv]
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
    trashCanLevel*: int     ## Farmer.trashCanLevel for the trash-can sprite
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
  # (pages start at PageTop = 150). The Inventory page has no title in vanilla:
  # the tab strip is its header (InventoryPage.cs:764 draws straight into the
  # page), so the port does not add one there either.
  if view.tab != gmInventory:
    menuLabel(commands, result, maxCommands, ux + 32, uy + 84,
              view.tab.gameMenuTabName, 2, 0xFF3A2410'u32)
  if view.noticeTicks > 0 and view.notice.len > 0:
    # The blocked-close notice lives above the footer so it never covers the
    # page rows.
    menuLabel(commands, result, maxCommands, ux + 32, uy + uh - 68,
              view.notice, 1, 0xFF8A2A1A'u32)

  case view.tab
  of gmInventory:
    ## InventoryPage (InventoryPage.cs:764-890) lives in
    ## render/inventory_view; this module keeps owning the shell and the tabs.
    var footer = flowHintText(flowGameMenu)
    when defined(sdvDebug):
      # -d:sdvDebug keeps Square=save and Triangle=advance-day, so the release
      # "Square split" hint would be false in a debug build.
      footer = hintText([hintMove, hintBack, hintSwitchTab])
    if view.selected >= 0 and view.selected < view.inventory.slots.len and
       view.inventory.slots[view.selected].isSome:
      let item = view.inventory.slots[view.selected].get
      footer = item.name & " x" & $item.stack & "   " & footer
    result = inventory_view.drawInventoryPage(commands, result, maxCommands,
      inventory_view.InventoryView(
        screenWidth: view.screenWidth,
        screenHeight: view.screenHeight,
        menu: menu,
        selected: view.selected,
        equipFocus: view.equipFocus - 1,
        inventory: view.inventory,
        equipment: view.equipment,
        held: view.held,
        objects: inventory_view.InvTex(slot: view.objects.slot,
          width: view.objects.width, height: view.objects.height),
        cursors: inventory_view.InvTex(slot: view.cursors.slot,
          width: view.cursors.width, height: view.cursors.height),
        menuTiles: inventory_view.InvTex(slot: view.menuTiles.slot,
          width: view.menuTiles.width, height: view.menuTiles.height),
        farmer: inventory_view.InvTex(slot: view.farmer.slot,
          width: view.farmer.width, height: view.farmer.height),
        trashCanLevel: view.trashCanLevel,
        hasPants: view.hasPants, hasShirt: view.hasShirt,
        hasHair: view.hasHair,
        playerName: view.playerName, farmName: view.farmName,
        dateText: view.dateText, money: view.money,
        totalEarnings: view.totalEarnings,
        footer: footer))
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
                           view.animalAtlas,
                           MapAtlas(slot: view.objects.slot,
                                    width: view.objects.width,
                                    height: view.objects.height))
