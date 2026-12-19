## Shop page view shared by the Linux and PS3 entries.
##
## Turns a ui/shop_session into the flat ShopPageView that
## render/menu_draw.drawShopPage consumes. Keeping it here (instead of one copy
## per host) is what stops the two shop screens from drifting apart.

import std/options

import ../ui/[layout, shop_page, shop_session]
import ../sim/[items, shop, world]
import ./[menu_box, menu_draw, menu_layout, scene, slots, texture]

const
  ShopIconCell = 16
  ShopIconColumns = 24
  ## Kept for callers that still index the sheet by hand; itemIcon itself
  ## resolves Objects through render/scene.objectSourceRect by item id.

proc itemIconSource(item: ItemStack): Option[IconRect] =
  ## Objects index Maps/springobjects by their item id. Loaded inventory items
  ## do not carry <parentSheetIndex> (save_xml.parseItemNode leaves
  ## spriteIndex at its 0 default), so spriteIndex must not drive this lookup;
  ## this mirrors render/menu_view.menuItemSource.
  if item.itemType == "Object":
    objectSourceRect(item.itemId)
  else:
    none(IconRect)

proc itemIcon*(bank: TextureBank, item: ItemStack): MenuIcon =
  ## 16x16 cell of the objects sheet, same indexing as drawHotbar.
  let sheet = bank[ObjectsSlot]
  if sheet.width <= 0 or sheet.height <= 0:
    return MenuIcon()
  let src = itemIconSource(item)
  if src.isNone:
    return MenuIcon()
  let s = src.get
  MenuIcon(slot: ObjectsSlot,
           srcX: s.x, srcY: s.y, srcW: s.w, srcH: s.h,
           texW: sheet.width, texH: sheet.height, alpha: 255)

proc modifierLabel*(modifier: ShopModifier): string =
  case modifier
  of smOne: "x1"
  of smFive: "Q x5"
  of smTwentyFive: "E x25"
  of smAll: "Q+E x999"

proc shopPageView*(session: ShopSession, world: FarmWorld,
                   bank: TextureBank, modifier: ShopModifier,
                   screenWidth, screenHeight: int): ShopPageView =
  ## No default viewport: the shop must be laid out for the same screen the
  ## HUD and the menu use, or `--size` desynchronises it from everything else.
  let page = session.page
  # ShopMenu.updatePosition reserves the merchant column only when a portrait
  # is drawn; the owner is what decides that (the texture is bound by the host).
  let hasPortrait = session.ownerName.len > 0
  result = ShopPageView(
    layout: shopLayout(screenWidth, screenHeight, hasPortrait),
    focusInventory: page.focus == sfInventory,
    focusedRow: (if page.focus == sfStock: page.stockCursor - page.stockScroll
                 else: -1),
    focusedSlot: (if page.focus == sfInventory: page.inventoryCursor else: -1),
    moneyText: $world.state.farmer.money,
    currencyText: "g",
    hintText: "Q/E " & modifierLabel(modifier),
    hasPrev: page.stockScroll > 0,
    hasNext: page.stockScroll + ShopVisibleRows < session.entries.len,
    empty: session.entries.len == 0,
    scrollRow: page.stockScroll,
    totalRows: session.entries.len,
    ownerName: session.ownerName,
    welcome: session.welcome,
    cursors: ShopTex(slot: CursorsSlot, width: bank[CursorsSlot].width,
                     height: bank[CursorsSlot].height),
    portrait: ShopTex(slot: ShopPortraitSlot, width: bank[ShopPortraitSlot].width,
                      height: bank[ShopPortraitSlot].height),
    menuTiles: MenuBoxAtlas(slot: MenuChromeSlot, width: bank[MenuChromeSlot].width,
                            height: bank[MenuChromeSlot].height))
  for i in 0 ..< ShopVisibleRows:
    let index = page.stockScroll + i
    if index >= session.entries.len:
      break
    let entry = session.entries[index]
    result.rows.add ShopRowView(
      name: entry.item.name,
      priceText: $entry.price & "g",
      stockText: (if entry.stock == HighValueStock: "" else: "x" & $entry.stock),
      icon: some(itemIcon(bank, entry.item)),
      isRecipe: entry.isRecipe,
      iconScale: (if entry.isRecipe: 0.75'f32 else: 1.0'f32),
      scale: (if i < page.rowScale.len: page.rowScale[i] else: 1.0'f32))
  for i in 0 ..< min(world.state.farmer.inventory.slots.len,
                    layout.InventoryColumns * layout.InventoryRows):
    let slot = world.state.farmer.inventory.slots[i]
    if slot.isSome:
      result.slots.add ShopSlotView(icon: some(itemIcon(bank, slot.get)),
                                    count: slot.get.stack)
    else:
      result.slots.add ShopSlotView()
  if page.focus == sfStock and page.stockCursor >= 0 and
     page.stockCursor < session.entries.len:
    let entry = session.entries[page.stockCursor]
    result.tooltip = some(entry.item.name & "   " & $entry.price & "g")
