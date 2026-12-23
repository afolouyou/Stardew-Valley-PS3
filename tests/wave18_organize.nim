## Wave 18: the inventory organize button.
##
## InventoryPage.cs:103 places it at (x + width, y + height / 3 - 64 + 8) and
## :590-594 sorts the backpack through ItemGrabMenu.organizeItemsInList, which
## the port already has as sim/containers.organize.

import std/[options, unittest]

import stardew_ps3/sim/[containers, equipment, items, model]
import stardew_ps3/ui/[inventory_page, layout]

suite "wave18 inventory organize":
  test "the button sits right of the shell at a third of its height":
    let pos = organizePosition(layout.GameMenuWidth, layout.GameMenuHeight)
    check pos.x == layout.GameMenuWidth
    # 680 / 3 - 64 + 8 = 170.
    check pos.y == 680 div 3 - 64 + 8

  test "organize pulls tools to the front and merges stacks":
    var inv = initInventory(12)
    var parsnip = initItemStack("Object", "24", 3)
    parsnip.price = 35
    inv.slots[0] = some(parsnip)
    inv.slots[2] = some(initItemStack("Axe", "Axe", 1))
    var parsnip2 = initItemStack("Object", "24", 4)
    parsnip2.price = 35
    inv.slots[5] = some(parsnip2)
    organize(inv)
    check inv.slots[0].get.itemType == "Axe"
    var total = 0
    for slot in inv.slots:
      if slot.isSome and slot.get.itemType == "Object":
        check slot.get.itemId == "24"
        total += slot.get.stack
    check total == 7

  test "the organize focus is reachable from the trash and close buttons":
    check moveFocus(InventoryTrashFocus, 1, 0) == InventoryOrganizeFocus
    check moveFocus(InventoryOrganizeFocus, -1, 0) == InventoryGridFocus
    check moveFocus(InventoryOrganizeFocus, 0, -1) == InventoryCloseFocus
    check moveFocus(InventoryOrganizeFocus, 0, 1) == InventoryTrashFocus
    check focusKind(InventoryOrganizeFocus) == ifkOrganize
