## Persistent item and inventory state. XML binding lives in the save layer;
## this module is platform-neutral and deterministic.

import std/[options, strutils]

type
  ItemStack* = object
    uid*: int              ## Stable in-document identity, not a game item ID.
    itemType*: string      ## XML xsi:type, e.g. "Object", "Hoe".
    itemId*: string        ## Unqualified local item ID, e.g. "24".
    name*: string
    stack*: int
    quality*: int
    price*: int
    salePriceOverride*: int
    waterLeft*: int
    upgradeLevel*: int
    isBottomless*: bool

  Inventory* = object
    slots*: seq[Option[ItemStack]]

  FarmInventory* = object
    items*: seq[ItemStack]

const MaxItemStack* = 999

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

proc sameItem*(a, b: ItemStack): bool =
  a.qualifiedId == b.qualifiedId and a.quality == b.quality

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
  ## the remainder that did not fit.
  var remaining = item.stack
  if remaining <= 0:
    return 0
  for slot in inventory.slots.mitems:
    if slot.isSome and slot.get.sameItem(item) and slot.get.stack < MaxItemStack:
      let space = MaxItemStack - slot.get.stack
      let moved = min(space, remaining)
      var merged = slot.get
      merged.stack += moved
      slot = some(merged)
      remaining -= moved
      if remaining == 0:
        return 0
  for slot in inventory.slots.mitems:
    if slot.isNone:
      var copy = item
      copy.stack = min(remaining, MaxItemStack)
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
  for slot in inventory.slots:
    if slot.isSome and slot.get.sameItem(item):
      result += slot.get.stack
