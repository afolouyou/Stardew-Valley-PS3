## Persistent item and inventory state. XML binding lives in the save layer;
## this module is platform-neutral and deterministic.

import std/[options, strutils]
import ../content/data

type
  ItemStack* = object
    uid*: int              ## Stable in-document identity, not a game item ID.
    itemType*: string      ## XML xsi:type, e.g. "Object", "Hoe". Big craftables
                           ## use "BigCraftable" here (a sim discriminator for
                           ## (BC) ids); the save layer maps them to
                           ## xsi:type="Object" + bigCraftable=true because
                           ## vanilla registers no BigCraftable item type
                           ## (Item.cs:21-28 XmlInclude list).
    itemId*: string        ## Unqualified local item ID, e.g. "24".
    name*: string
    stack*: int
    quality*: int
    price*: int
    salePriceOverride*: int
    waterLeft*: int
    upgradeLevel*: int
    isBottomless*: bool
    ## Boots payload (Boots.cs:86-100). Read from the equipped <boots> node and
    ## consumed by sim/equipment; other item types leave them at 0.
    defenseBonus*: int
    immunityBonus*: int
    ## Serializer-relevant Object payload, filled by the producers that resolve
    ## Data/Objects (crops harvest, tool drops, crafting, shop). Defaults
    ## mirror the Object() field initialisers for a data-less item:
    ## edibility -300 (Object.cs:389-390), category 0, no type string, and
    ## parentSheetIndex -1 which the save layer omits entirely
    ## (Item.cs:331-335 ShouldSerializeparentSheetIndex).
    category*: int
    objType*: string       ## the <type> net string: "Basic", "Seeds", ...
    edibility*: int
    spriteIndex*: int
    ## Object.preserve (<preserve> enum name: "Roe", "AgedRoe", "SmokedFish",
    ## ...). Read-only metadata used by the shipping category mapping; the
    ## writer never rewrites it (unknown item nodes stay in the DOM).
    preserve*: string
    ## Object.preservedParentSheetIndex: the source item id a flavored item
    ## keeps (Object.cs:1000-1003). Empty for ordinary items.
    preservedParentSheetIndex*: string
    ## Data/Objects ContextTags (ItemContextTagManager.cs:45-98). Machine
    ## triggers match against these plus the category-derived tags.
    contextTags*: seq[string]
    ## ColoredObject color, as the canonical name of its `color_*` context tag
    ## (ItemContextTagManager.GetColorFromTags, :391-475). Empty for ordinary
    ## items. Runtime metadata only: the save keeps the original <color> node in
    ## the DOM, this field is what machine CopyColor copies.
    color*: string
    ## Object.orderData (<orderData> net string, Object.cs:460-461). Vanilla
    ## compares it in Item.canStackWith (:735-738) so items with different
    ## order data never merge. Empty is the NetString default.
    orderData*: string

  Inventory* = object
    slots*: seq[Option[ItemStack]]

  FarmInventory* = object
    items*: seq[ItemStack]

const MaxItemStack* = 999

proc itemIdMatches*(dataId, localId: string, category: int): bool =
  ## ItemRegistry id comparison reduced to the port's unqualified ids.
  ## Negative data ids are categories (Bundle.cs:243-249 and
  ## ItemHarvestQuest.OnItemReceived). Used by the bundle and quest rules.
  if dataId.len == 0:
    return false
  if dataId == localId:
    return true
  if dataId.startsWith("(O)"):
    return dataId[3 .. ^1] == localId
  if localId.startsWith("(O)"):
    return localId[3 .. ^1] == dataId
  if dataId.startsWith("-"):
    try:
      return parseInt(dataId) == category
    except ValueError:
      return false
  false

proc initItemStack*(itemType, itemId: string, stack: int, quality = 0,
                    price = 0, salePriceOverride = -1): ItemStack =
  ## Default-initialise a stack the way the Object field initialisers do
  ## before data resolution: inedible (-300), category 0, no <type> string and
  ## parentSheetIndex -1 (omitted from the save, Item.cs:331-335). Producers
  ## that resolve Data/Objects then call applyObjectData on the result.
  ItemStack(itemType: itemType, itemId: itemId, stack: stack,
            quality: quality, price: price,
            salePriceOverride: salePriceOverride,
            edibility: -300, spriteIndex: -1)

proc applyObjectData*(item: var ItemStack, data: ObjectData) =
  ## Fill the Object-constructor fields from Data/Objects, exactly the
  ## assignments `new Object(itemId, ...)` makes when the id resolves
  ## (Object.cs:886-900): internal name, stored price, edibility, the <type>
  ## net string and Category; ResetParentSheetIndex at :874 then takes the
  ## data's SpriteIndex for <parentSheetIndex>.
  item.name = data.name
  item.price = data.price
  item.category = data.category
  item.objType = data.kind
  item.edibility = data.edibility
  item.spriteIndex = data.spriteIndex
  item.contextTags = data.contextTags

proc applyBigCraftableData*(item: var ItemStack, data: BigCraftableData) =
  ## The big-craftable constructor (Object.cs:860-879): name/price from
  ## Data/BigCraftables, type "Crafting", Category -9, and the data sprite
  ## index for <parentSheetIndex>. Placement flags (setOutdoors/setIndoors/
  ## isLamp) stay at the serializer defaults; the port does not place
  ## big craftables yet, so carrying them on ItemStack buys nothing.
  item.name = data.name
  item.price = data.price
  item.category = -9
  item.objType = "Crafting"
  item.spriteIndex = data.spriteIndex

proc initInventory*(capacity = 36): Inventory =
  doAssert capacity >= 0
  Inventory(slots: newSeq[Option[ItemStack]](capacity))

proc qualifiedId*(item: ItemStack): string =
  if item.itemId.startsWith("("):
    return item.itemId
  case item.itemType
  of "Object": "(O)" & item.itemId
  of "BigCraftable": "(BC)" & item.itemId
  of "Boots": "(B)" & item.itemId
  of "Furniture": "(F)" & item.itemId
  of "Hat": "(H)" & item.itemId
  of "Mannequin": "(M)" & item.itemId
  of "Pants", "Clothing": "(P)" & item.itemId
  of "Shirt": "(S)" & item.itemId
  of "Trinket": "(TR)" & item.itemId
  of "Wallpaper": "(WP)" & item.itemId
  of "Flooring": "(FL)" & item.itemId
  of "MeleeWeapon": "(W)" & item.itemId
  of "Hoe", "Axe", "Pickaxe", "WateringCan", "FishingRod", "Pan", "Shears",
     "MilkPail", "Wand": "(T)" & item.itemId
  else: item.itemId

const NonStackableCategory* = -22

proc isObjectLike*(item: ItemStack): bool =
  ## Types that derive from vanilla Object. Big craftables are Objects with a
  ## flag (Item.cs:21-28); Mannequin/Wallpaper/Trinket are Object subclasses
  ## in the decompilation even though the save keeps their own xsi:type.
  item.itemType in ["Object", "BigCraftable", "Mannequin", "Wallpaper",
                    "Trinket"]

proc maximumStackSize*(item: ItemStack): int =
  ## The concrete Item.maximumStackSize overrides the port can hold.
  ## Object.cs:5677-5693: (O)79, (O)842, (O)911 and Category -22 (fishing
  ## tackle, Object.cs:227) are single; every other Object is 999.
  ## Tool.cs:1094-1097, MeleeWeapon.cs:354-357, Boots.cs:205-208,
  ## Hat.cs:246-249, Clothing.cs:251-254 and Furniture.cs:1756-1759 return 1.
  if item.isObjectLike:
    if item.qualifiedId in ["(O)79", "(O)842", "(O)911"] or
       item.category == NonStackableCategory:
      return 1
    return MaxItemStack
  case item.itemType
  of "Hoe", "Axe", "Pickaxe", "WateringCan", "FishingRod", "Pan", "Shears",
     "MilkPail", "Wand", "MeleeWeapon", "Boots", "Hat", "Clothing", "Pants",
     "Shirt", "Furniture":
    1
  else:
    MaxItemStack

proc sameItem*(a, b: ItemStack): bool =
  ## Item.canStackWith (Item.cs:720-751): same runtime type, the same
  ## ColoredObject color, both stackable, the same Object.orderData, quality,
  ## qualified item id and name.
  if a.itemType != b.itemType:
    return false
  # GetType() separates ColoredObject from Object; the port records a colored
  # object by a non-empty color tag name.
  if (a.color.len > 0) != (b.color.len > 0):
    return false
  if a.color.len > 0 and a.color != b.color:
    return false
  if maximumStackSize(a) <= 1 or maximumStackSize(b) <= 1:
    return false
  if isObjectLike(a) and isObjectLike(b) and a.orderData != b.orderData:
    return false
  if a.quality != b.quality:
    return false
  if a.qualifiedId != b.qualifiedId:
    return false
  if a.name != b.name:
    return false
  true

proc wateringCanMax*(item: ItemStack): int =
  case item.upgradeLevel
  of 0: 40
  of 1: 55
  of 2: 70
  of 3: 85
  else: 100

proc sellToStorePrice*(item: ItemStack): int =
  ## Object.sellToStorePrice. Unlike the generic Item path (salePrice()/2),
  ## Object overrides this to return price * qualityMultiplier directly - there
  ## is no division by two on the general branch. Quality levels are sparse
  ## (0 normal, 1 silver, 2 gold, 4 iridium); multiplying by 1+q*0.25 reproduces
  ## the published table exactly (35 / 43 / 52 / 70 for a base-35 crop).
  ## Profession and difficulty multipliers are skipped because the MVP tracks
  ## neither; the cranberry-only halving has no counterpart in SeedShop stock.
  var startPrice = item.salePriceOverride
  if startPrice < 0:
    startPrice = int(float64(item.price) *
      (1.0 + float64(item.quality) * 0.25))
  if startPrice > 0:
    startPrice = max(1, startPrice)
  startPrice

proc add*(inventory: var Inventory, item: ItemStack): int =
  ## Adds as much of `item` as fits, merging into matching stacks first. Returns
  ## the remainder that did not fit. Each slot is capped at the item's
  ## maximumStackSize (Item.cs:506-510, :236), so single-stack items occupy
  ## one slot per unit instead of being packed to 999.
  var remaining = item.stack
  if remaining <= 0:
    return 0
  for slot in inventory.slots.mitems:
    if slot.isSome and slot.get.sameItem(item):
      let cap = maximumStackSize(slot.get)
      if slot.get.stack < cap:
        let moved = min(cap - slot.get.stack, remaining)
        var merged = slot.get
        merged.stack += moved
        slot = some(merged)
        remaining -= moved
        if remaining == 0:
          return 0
  let cap = maximumStackSize(item)
  for slot in inventory.slots.mitems:
    if slot.isNone:
      var copy = item
      copy.stack = min(remaining, cap)
      slot = some(copy)
      remaining -= copy.stack
      if remaining == 0:
        return 0
  remaining

proc canAddAll*(inventory: Inventory, items: openArray[ItemStack]): bool =
  ## Non-mutating capacity check used by actions which must not consume their
  ## source (harvesting a crop) until every produced item can be stored.
  var probe = inventory
  for item in items:
    if probe.add(item) > 0:
      return false
  true

proc removeAt*(inventory: var Inventory, index: int): Option[ItemStack] =
  if index < 0 or index >= inventory.slots.len:
    return none(ItemStack)
  result = inventory.slots[index]
  inventory.slots[index] = none(ItemStack)

proc count*(inventory: Inventory, item: ItemStack): int =
  ## Counting matches item identity (qualified id + quality), not stackability:
  ## a tool or tackle is still "present" even though canStackWith rejects it.
  for slot in inventory.slots:
    if slot.isSome and slot.get.qualifiedId == item.qualifiedId and
       slot.get.quality == item.quality:
      result += slot.get.stack
