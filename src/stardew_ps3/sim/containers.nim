## Chests and their item-transfer rules. Pure over sim/items: the save layer
## binds ChestState to the <Object xsi:type="Chest"> DOM node and the host
## drives an ItemGrabMenu over it, but nothing here touches XML, RSX or input.
##
## Vanilla anchors:
##   Chest.capacity = 36                    (Chest.cs:34)
##   Chest.GetActualCapacity                (Chest.cs:891-906)
##   Chest.addItem                          (Chest.cs:869-887)
##   ItemGrabMenu.FillOutStacks              (ItemGrabMenu.cs:1042-1120)
##   ItemGrabMenu.organizeItemsInList        (ItemGrabMenu.cs:1135-1185)
##   Item.canBeTrashed                      (Item.cs:558-573)
##   Utility.trashItem                      (Utility.cs:7706-7720)
##   Item.CompareTo                         (Item.cs:817-851)

import std/[algorithm, options, strutils]
import ./items

const
  ChestCapacity* = 36        ## Chest.capacity (Chest.cs:34)
  FridgeCapacity* = ChestCapacity
    ## FarmHouse fridge is a plain player Chest, so Chest.GetActualCapacity
    ## returns the default 36 (Chest.cs:891-906; FarmHouse.cs:26-33).
  BigChestCapacity* = 70     ## SpecialChestTypes.BigChest (Chest.cs:900-901)
  MiniChestCapacity* = 9     ## MiniShippingBin / JunimoChest (Chest.cs:894-899)
  EnricherCapacity* = 1     ## SpecialChestTypes.Enricher (Chest.cs:902-903)

type
  ChestSpecial* = enum
    ## The SpecialChestTypes values the port can meet in a save. The enum
    ## name is also what the save layer writes under <specialChestType>.
    csNone
    csMiniShippingBin
    csJunimoChest
    csAutoLoader
    csEnricher
    csBigChest

  ChestState* = object
    ## Typed view of one placed Chest Object. `location` is the GameLocation
    ## name ("FarmHouse", "Farm", ...), `tileX/tileY` its key in <objects>.
    ## The item list is an Inventory so it shares the stack rules with the
    ## farmer's bag; the DOM keeps every unknown Chest field.
    location*: string
    tileX*, tileY*: int
    itemId*: string          ## Big craftable id, "130" for a plain Chest.
    name*: string
    special*: ChestSpecial
    items*: Inventory

proc chestCapacity*(special: ChestSpecial): int =
  ## Chest.GetActualCapacity (Chest.cs:891-906).
  case special
  of csMiniShippingBin, csJunimoChest: MiniChestCapacity
  of csEnricher: EnricherCapacity
  of csBigChest: BigChestCapacity
  of csNone, csAutoLoader: ChestCapacity

proc initChestItems*(special = csNone): Inventory =
  initInventory(chestCapacity(special))

proc initChestState*(location: string, tileX, tileY: int,
                     itemId = "130", name = "Chest",
                     special = csNone): ChestState =
  ChestState(location: location, tileX: tileX, tileY: tileY,
             itemId: itemId, name: name, special: special,
             items: initChestItems(special))

proc fridgeToInventory*(fridge: seq[ItemStack]): Inventory =
  ## FarmHouse's fridge as the 36-slot Chest grid the ItemGrabMenu edits
  ## (FarmHouse.cs:26-33). The save keeps it as an ordered <items> list, so
  ## slot i is the i-th saved stack and the tail stays empty.
  result = initInventory(max(FridgeCapacity, fridge.len))
  for i in 0 ..< min(fridge.len, result.slots.len):
    result.slots[i] = some(fridge[i])

proc inventoryToFridge*(items: Inventory): seq[ItemStack] =
  ## Inverse of fridgeToInventory: compact the non-empty grid slots back into
  ## the ordered list the save layer writes under <fridge><items>.
  for slot in items.slots:
    if slot.isSome:
      result.add slot.get

proc specialFromName*(value: string): ChestSpecial =
  ## Tolerant <specialChestType> reader: vanilla writes the enum name.
  case value
  of "MiniShippingBin": csMiniShippingBin
  of "JunimoChest": csJunimoChest
  of "AutoLoader": csAutoLoader
  of "Enricher": csEnricher
  of "BigChest": csBigChest
  else: csNone

proc specialName*(special: ChestSpecial): string =
  ## Inverse of specialFromName, matching the XmlSerializer enum spelling.
  case special
  of csNone: ""
  of csMiniShippingBin: "MiniShippingBin"
  of csJunimoChest: "JunimoChest"
  of csAutoLoader: "AutoLoader"
  of csEnricher: "Enricher"
  of csBigChest: "BigChest"

proc addItem*(items: var Inventory, item: ItemStack): Option[ItemStack] =
  ## Chest.addItem (Chest.cs:869-887): merge into matching stacks first, then
  ## use a free slot while the chest is below its actual capacity. Returns the
  ## remainder (none when everything fit).
  if item.stack <= 0:
    return none(ItemStack)
  var leftover = item
  for slot in items.slots.mitems:
    if leftover.stack <= 0:
      break
    if slot.isSome and slot.get.sameItem(leftover):
      let cap = maximumStackSize(slot.get)
      if slot.get.stack < cap:
        let moved = min(cap - slot.get.stack, leftover.stack)
        var merged = slot.get
        merged.stack += moved
        slot = some(merged)
        leftover.stack -= moved
  if leftover.stack > 0:
    let cap = maximumStackSize(leftover)
    for slot in items.slots.mitems:
      if slot.isNone:
        var copy = leftover
        copy.stack = min(leftover.stack, cap)
        slot = some(copy)
        leftover.stack -= copy.stack
        if leftover.stack <= 0:
          return none(ItemStack)
  if leftover.stack > 0:
    return some(leftover)
  none(ItemStack)

proc clickSlot*(inv: var Inventory, held: var Option[ItemStack], index: int,
                one = false): bool =
  ## Cursor click on a slot, shared by the bag and the chest grid. Mirrors the
  ## InventoryMenu paths: left click moves a whole stack, right click one item
  ## (InventoryMenu.cs:309-345 and :387-478). Returns true when something
  ## changed (the host plays the move cue).
  if index < 0 or index >= inv.slots.len:
    return false
  let slot = inv.slots[index]
  if held.isNone:
    if slot.isNone:
      return false
    if one and slot.get.stack > 1:
      var taken = slot.get
      taken.stack = 1
      var rest = slot.get
      rest.stack -= 1
      inv.slots[index] = some(rest)
      held = some(taken)
    else:
      held = slot
      inv.slots[index] = none(ItemStack)
    return true
  var moving = held.get
  if slot.isNone:
    if one and moving.stack > 1:
      var placed = moving
      placed.stack = 1
      moving.stack -= 1
      inv.slots[index] = some(placed)
      held = some(moving)
    else:
      inv.slots[index] = some(moving)
      held = none(ItemStack)
    return true
  var target = slot.get
  let targetCap = maximumStackSize(target)
  if moving.sameItem(target) and target.stack < targetCap:
    let space = targetCap - target.stack
    let moved = if one: min(1, min(space, moving.stack))
                else: min(space, moving.stack)
    if moved > 0:
      target.stack += moved
      moving.stack -= moved
      inv.slots[index] = some(target)
      held = if moving.stack <= 0: none(ItemStack) else: some(moving)
      return true
  if one:
    # A different item under a single-item cursor: vanilla swaps one unit.
    var swapped = target
    inv.slots[index] = some(moving)
    held = some(swapped)
    return true
  inv.slots[index] = some(moving)
  held = some(target)
  true

type
  SortEntry = object
    item: ItemStack
    tool: bool

proc categorySortValue(item: ItemStack): int =
  ## Item.getCategorySortValue (Item.cs:855-862): the tools' -100 sorts as -94.
  if item.category == -100: -94 else: item.category

proc itemLess(a, b: ItemStack): bool =
  ## Item.CompareTo (Item.cs:817-851) as an ascending sort. The .NET comparison
  ## returns `other.Category - this.Category`, so higher categories sort first;
  ## ties go by name, quality (higher first) and stack (smaller first).
  let ca = a.categorySortValue
  let cb = b.categorySortValue
  if ca != cb:
    return ca > cb
  let an = if a.name.len > 0: a.name else: a.itemId
  let bn = if b.name.len > 0: b.name else: b.itemId
  if an != bn:
    return an < bn
  if a.quality != b.quality:
    return a.quality > b.quality
  a.stack < b.stack

proc organize*(inv: var Inventory) =
  ## ItemGrabMenu.organizeItemsInList (ItemGrabMenu.cs:1135-1185): pull the
  ## tools out (they keep their order at the front), merge every stackable
  ## pair, sort, then write the list back over the original slots and null the
  ## rest. Non-tool items only, exactly like vanilla.
  var list: seq[ItemStack] = @[]
  var tools: seq[ItemStack] = @[]
  for slot in inv.slots:
    if slot.isNone:
      continue
    if slot.get.itemType in ["Hoe", "Axe", "Pickaxe", "WateringCan",
                             "FishingRod", "Pan", "Shears", "MilkPail",
                             "Wand", "MeleeWeapon"]:
      tools.add slot.get
    else:
      list.add slot.get
  # Merge matching stacks, keeping the first occurrence.
  var i = 0
  while i < list.len:
    let cap = maximumStackSize(list[i])
    if list[i].stack >= cap:
      inc i
      continue
    var j = i + 1
    while j < list.len:
      if list[i].sameItem(list[j]):
        let space = cap - list[i].stack
        let moved = min(space, list[j].stack)
        list[i].stack += moved
        list[j].stack -= moved
        if list[j].stack == 0:
          list.delete(j)
          continue
      inc j
    inc i
  list.sort(proc (a, b: ItemStack): int =
    if itemLess(a, b): -1
    elif itemLess(b, a): 1
    else: 0)
  var next = 0
  for tool in tools:
    if next >= inv.slots.len: break
    inv.slots[next] = some(tool)
    inc next
  for item in list:
    if next >= inv.slots.len: break
    inv.slots[next] = some(item)
    inc next
  while next < inv.slots.len:
    inv.slots[next] = none(ItemStack)
    inc next

proc fillOutStacks*(chest, player: var Inventory): int =
  ## ItemGrabMenu.FillOutStacks (ItemGrabMenu.cs:1042-1120): merge each bag
  ## stack into a matching chest stack, then put what is left into a free
  ## chest slot. Unlike transferAll this never creates a new stack of a
  ## different item, and it keeps the bag slot's order when the chest cannot
  ## take anything. Returns how many bag slots changed.
  for num in 0 ..< player.slots.len:
    if player.slots[num].isNone:
      continue
    var item = player.slots[num].get
    # Vanilla builds a lookup by qualified id and skips the item when no
    # chest entry can actually stack with it (ItemGrabMenu.cs:1048-1075).
    var stackable = false
    for slot in chest.slots:
      if slot.isSome and slot.get.sameItem(item) and
         slot.get.stack < maximumStackSize(slot.get):
        stackable = true
        break
    if not stackable:
      continue
    var freeSlot = -1
    for i, slot in chest.slots:
      if slot.isNone:
        if freeSlot == -1:
          freeSlot = i
      elif slot.get.sameItem(item) and
           slot.get.stack < maximumStackSize(slot.get):
        let moved = min(maximumStackSize(slot.get) - slot.get.stack, item.stack)
        var merged = slot.get
        merged.stack += moved
        chest.slots[i] = some(merged)
        item.stack -= moved
        if item.stack == 0:
          break
    if item.stack == 0:
      player.slots[num] = none(ItemStack)
      inc result
    elif freeSlot >= 0:
      chest.slots[freeSlot] = some(item)
      player.slots[num] = none(ItemStack)
      inc result
    else:
      # Keep the remainder in the bag slot (vanilla leaves it there too).
      player.slots[num] = some(item)

proc canBeTrashed*(item: ItemStack): bool =
  ## Item.canBeTrashed (Item.cs:558-573): tools cannot be trashed, but a
  ## fishing rod/pan/slingshot can, a scythe (a MeleeWeapon) cannot, and
  ## ordinary objects can. Special items are not modelled on ItemStack, so the
  ## item-type rules are the whole check here.
  case item.itemType
  of "FishingRod", "Pan", "Slingshot":
    true
  of "MeleeWeapon":
    item.name.toLowerAscii != "scythe"
  of "Hoe", "Axe", "Pickaxe", "WateringCan", "Shears", "MilkPail", "Wand":
    false
  else:
    true

proc trashReclamationPrice*(item: ItemStack, trashCanLevel: int): int =
  ## Utility.getTrashReclamationPrice (Utility.cs:3177-3192): the trash can
  ## pays 15% of the store price per upgrade level for ordinary objects,
  ## melee weapons, rings and boots; wallpaper/furniture and anything not
  ## trashable return -1. Big craftables are excluded by the Object branch
  ## (`!obj.bigCraftable`) and the port stores them as itemType
  ## "BigCraftable".
  if trashCanLevel <= 0 or not canBeTrashed(item):
    return -1
  case item.itemType
  of "Object", "MeleeWeapon", "Ring", "Boots":
    discard
  else:
    return -1
  int(float64(item.stack) * float64(sellToStorePrice(item)) *
      0.15 * float64(trashCanLevel))

proc trashHeld*(held: var Option[ItemStack]): bool =
  ## Delete key / trash can (ItemGrabMenu.cs:1280-1284): only the held stack
  ## is trashed, and only when the item allows it. Returns whether it went.
  if held.isNone or not canBeTrashed(held.get):
    return false
  held = none(ItemStack)
  true

proc transferAll*(source, dest: var Inventory): int =
  ## Moves every stack from source into dest with the normal add/merge rules
  ## (the "take all"/"fill stacks" buttons). Returns how many stacks moved.
  var moved = 0
  for i in 0 ..< source.slots.len:
    if source.slots[i].isNone:
      continue
    let item = source.slots[i].get
    let remainder = dest.add(item)
    if remainder == 0:
      source.slots[i] = none(ItemStack)
      inc moved
    elif remainder < item.stack:
      var left = item
      left.stack = remainder
      source.slots[i] = some(left)
      inc moved
  moved

proc countItemStacks*(inv: Inventory): int =
  ## Chest.Items.CountItemStacks: number of non-empty stacks.
  for slot in inv.slots:
    if slot.isSome:
      inc result

proc isEmpty*(inv: Inventory): bool =
  for slot in inv.slots:
    if slot.isSome:
      return false
  true
