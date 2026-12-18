## Cursor-driven inventory interactions, extracted from the vanilla click
## semantics so the GameMenu inventory page can be built on top without
## re-deriving the merge/swap rules. Pure over `sim/items`; no RSX or input
## device. Both the menu and the host tests exercise the same logic.

import std/options
import ../sim/[equipment, items, model]

type
  Cursor* = Option[ItemStack]  ## The item currently held by the gamepad
                                ## cursor (None = empty hand).

proc clampIndex*(inv: Inventory, index: int): int =
  if index < 0: 0
  elif index >= inv.slots.len: inv.slots.len - 1
  else: index

proc primaryClick*(inv: var Inventory, cursor: var Cursor, index: int): bool =
  ## Left click on a slot (InventoryMenu.cs:309-345). Pick up the whole stack
  ## with an empty hand, drop the held stack into an empty slot, merge into a
  ## matching stack (leftover stays held), or swap with a different item.
  ## Returns true when the click changed anything (for the move sound).
  let i = clampIndex(inv, index)
  let slot = inv.slots[i]
  if cursor.isNone:
    if slot.isNone:
      return false
    # Pick up the whole stack (Utility.removeItemFromInventory).
    cursor = slot
    inv.slots[i] = none(ItemStack)
    return true
  # Cursor holds an item.
  var held = cursor.get
  if slot.isNone:
    # Drop the whole held stack into the empty slot.
    inv.slots[i] = some(held)
    cursor = none(ItemStack)
    return true
  var target = slot.get
  if sameItem(held, target) and target.stack < MaxItemStack:
    # Merge into the matching stack, keeping the overflow on the cursor.
    let moved = min(MaxItemStack - target.stack, held.stack)
    target.stack += moved
    held.stack -= moved
    inv.slots[i] = some(target)
    cursor = if held.stack <= 0: none(ItemStack) else: some(held)
    return true
  # Different item: swap the held stack with the slot's stack.
  inv.slots[i] = some(held)
  cursor = some(target)
  return true

proc secondaryClick*(inv: var Inventory, cursor: var Cursor, index: int): bool =
  ## Right click on a slot (InventoryMenu.cs:387-478, the `getOne()` /
  ## `ConsumeStack(1)` path). Moves a single item instead of the whole stack.
  ## Returns true when the click changed anything.
  let i = clampIndex(inv, index)
  let slot = inv.slots[i]
  if cursor.isNone:
    if slot.isNone:
      return false
    var target = slot.get
    if target.stack <= 1:
      # Take the last item.
      cursor = some(target)
      inv.slots[i] = none(ItemStack)
    else:
      var one = target
      one.stack = 1
      target.stack -= 1
      inv.slots[i] = some(target)
      cursor = some(one)
    return true
  var held = cursor.get
  if slot.isNone:
    # Place one item into the empty slot.
    var one = held
    one.stack = 1
    held.stack -= 1
    inv.slots[i] = some(one)
    cursor = if held.stack <= 0: none(ItemStack) else: some(held)
    return true
  var target = slot.get
  if sameItem(held, target) and target.stack < MaxItemStack:
    # Add one to the matching stack.
    target.stack += 1
    held.stack -= 1
    inv.slots[i] = some(target)
    cursor = if held.stack <= 0: none(ItemStack) else: some(held)
    return true
  # Different item: swap.
  inv.slots[i] = some(held)
  cursor = some(target)
  return true

proc equipFromInventory*(farmer: var FarmerState, inv: var Inventory,
                         index: int): bool =
  ## Equips the item in one inventory slot (InventoryPage.cs:444-490): the
  ## displaced equipment goes back into the same slot. Returns false when the
  ## slot is empty or the item is not equippable.
  let i = clampIndex(inv, index)
  if inv.slots[i].isNone:
    return false
  let item = inv.slots[i].get
  let slot = farmer.equipment.equipmentSlotFor(item)
  if slot.isNone:
    return false
  let replaced = farmer.equipment.equipped(slot.get)
  inv.slots[i] = replaced
  farmer.equipment.setEquipped(slot.get, some(item))
  true

proc unequipToInventory*(farmer: var FarmerState, inv: var Inventory,
                         slot: EquipmentSlot): bool =
  ## Moves one equipped item back to the bag. Returns false when the slot is
  ## empty or the bag has no room (the item then stays equipped).
  let item = farmer.equipment.unequipItem(slot)
  if item.isNone:
    return false
  if inv.add(item.get) != 0:
    farmer.equipment.setEquipped(slot, item)
    return false
  true
