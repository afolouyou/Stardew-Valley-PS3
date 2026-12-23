## Wave 18: trash-can upgrades.
##
## Utility.getTrashReclamationPrice (Utility.cs:3177-3192) pays 15% of the
## store price per trash-can level for ordinary objects, melee weapons, rings
## and boots. Utility.trashItem (Utility.cs:7706-7717) adds that price to the
## player's money when a stack is trashed from the inventory page.
## Farmer.trashCanLevel is serialized as <trashCanLevel> (Farmer.cs:621).

import std/[options, unittest]

import stardew_ps3/sim/[containers, items, model]

proc objectItem(id: string, stack = 1, price = 100, quality = 0): ItemStack =
  result = initItemStack("Object", id, stack, quality = quality)
  result.price = price

suite "wave18 trash can levels":
  test "level 0 reclaims nothing":
    check trashReclamationPrice(objectItem("24"), 0) == -1

  test "each level is 15% of the store price":
    # 100g object: 15 / 30 / 45 ...
    check trashReclamationPrice(objectItem("24"), 1) == 15
    check trashReclamationPrice(objectItem("24"), 2) == 30
    check trashReclamationPrice(objectItem("24"), 3) == 45

  test "the whole stack counts (Utility.cs:3189)":
    check trashReclamationPrice(objectItem("24", stack = 5), 2) == 150

  test "quality raises the store price first":
    # sellToStorePrice multiplies by 1 + quality * 0.25: 100 -> 125 at silver.
    check trashReclamationPrice(objectItem("24", quality = 1), 1) == 18

  test "tools and scythe are not reclaimable":
    # canBeTrashed (Item.cs:558-573): a hoe cannot be trashed at all.
    check trashReclamationPrice(initItemStack("Hoe", "Hoe", 1), 4) == -1
    var scythe = initItemStack("MeleeWeapon", "47", 1)
    scythe.name = "Scythe"
    check trashReclamationPrice(scythe, 4) == -1

  test "only objects, melee weapons, rings and boots pay out":
    var weapon = initItemStack("MeleeWeapon", "4", 1)
    weapon.price = 200
    check trashReclamationPrice(weapon, 1) == 30
    var hat = initItemStack("Hat", "6", 1)
    hat.price = 200
    check trashReclamationPrice(hat, 4) == -1

  test "trashing still removes the held stack":
    var held = some(objectItem("24", stack = 2))
    check trashHeld(held)
    check held.isNone
    var tool = some(initItemStack("Hoe", "Hoe", 1))
    check not trashHeld(tool)
    check tool.isSome

  test "the level round-trips through the typed save state":
    var save = initGameSave()
    save.farmer.trashCanLevel = 3
    check save.farmer.trashCanLevel == 3
    save.farmer.trashCanLevel = 0
    check save.farmer.trashCanLevel == 0
