## Shipping-bin menu adapter. The vanilla shipping bin is an ItemGrabMenu
## over the bin's item list (ShippingBin / ItemGrabMenu), so the port reuses the
## Chest grab UI: the bin's seq[ItemStack] is projected into an Inventory for
## the menu and written back afterwards. Pure state, no rendering.

import std/options
import ../sim/items

const ShippingBinSlots* = 36
  ## ItemGrabMenu grid capacity used for the shipping bin (12 columns x 3
  ## rows, the same inventory grid the chest menu draws).

proc binToInventory*(items: seq[ItemStack],
                     capacity = ShippingBinSlots): Inventory =
  ## Pack the bin list into menu slots, merging nothing: the bin keeps one
  ## entry per stack exactly like the dictionary it mirrors.
  result = initInventory(max(capacity, items.len))
  for i, item in items:
    result.slots[i] = some(item)

proc inventoryToBin*(inventory: Inventory): seq[ItemStack] =
  ## Flatten the menu grid back into the bin list, dropping empty slots.
  for slot in inventory.slots:
    if slot.isSome:
      result.add slot.get
