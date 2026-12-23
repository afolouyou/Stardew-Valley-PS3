## Wave 16 M4: full Item.canStackWith rule (Item.cs:720-751) and the
## per-type maximumStackSize overrides (Object.cs:5677-5693,
## Tool.cs:1094-1097, MeleeWeapon.cs:354-357, Boots.cs:205-208,
## Hat.cs:246-249, Clothing.cs:251-254, Furniture.cs:1756-1759).

import std/[options, unittest]
import stardew_ps3/sim/[containers, cooking, items, shipping, shop]

suite "wave16 maximumStackSize":
  test "ordinary objects stack to 999":
    check maximumStackSize(initItemStack("Object", "24", 1)) == 999

  test "the three single objects and tackle category are 1":
    # Object.cs:5677-5693
    for id in ["79", "842", "911"]:
      check maximumStackSize(initItemStack("Object", id, 1)) == 1
    var tackle = initItemStack("Object", "686", 1)
    tackle.category = -22
    check maximumStackSize(tackle) == 1

  test "big craftable id 79 is not the Object id 79":
    # Object.maximumStackSize switches on QualifiedItemId, so (BC)79 is 999.
    check maximumStackSize(initItemStack("BigCraftable", "79", 1)) == 999

  test "tools and equipment are single":
    for kind in ["Hoe", "Axe", "Pickaxe", "WateringCan", "FishingRod",
                 "Pan", "Shears", "MilkPail", "Wand", "MeleeWeapon",
                 "Boots", "Hat", "Clothing", "Pants", "Shirt", "Furniture"]:
      check maximumStackSize(initItemStack(kind, "1", 1)) == 1

suite "wave16 sameItem":
  test "same type, id, quality and name stack":
    let a = initItemStack("Object", "24", 1)
    let b = initItemStack("Object", "24", 5)
    check a.sameItem(b)

  test "quality must match":
    var b = initItemStack("Object", "24", 1)
    b.quality = 1
    check not initItemStack("Object", "24", 1).sameItem(b)

  test "qualified id and runtime type must match":
    check not initItemStack("Object", "24", 1).sameItem(
      initItemStack("BigCraftable", "24", 1))

  test "name must match":
    var a = initItemStack("Object", "24", 1)
    var b = initItemStack("Object", "24", 1)
    a.name = "Cauliflower"
    b.name = "Parsnip"
    check not a.sameItem(b)

  test "colored objects compare their color":
    var red = initItemStack("Object", "600", 1)
    var red2 = initItemStack("Object", "600", 1)
    var blue = initItemStack("Object", "600", 1)
    red.color = "red"
    red2.color = "red"
    blue.color = "blue"
    check red.sameItem(red2)
    check not red.sameItem(blue)
    # A ColoredObject and a plain Object are different runtime types.
    check not red.sameItem(initItemStack("Object", "600", 1))

  test "orderData must match for Objects":
    var a = initItemStack("Object", "194", 1)
    var b = initItemStack("Object", "194", 1)
    a.orderData = "QI_COOKING"
    check not a.sameItem(b)
    b.orderData = "QI_COOKING"
    check a.sameItem(b)

  test "non-stackable items never stack":
    # Item.cs:730-733: maximumStackSize() <= 1 on either side returns false.
    var tackle = initItemStack("Object", "686", 1)
    tackle.category = -22
    check not tackle.sameItem(tackle)
    check not initItemStack("Object", "79", 1).sameItem(
      initItemStack("Object", "79", 1))
    check not initItemStack("Hoe", "1", 1).sameItem(
      initItemStack("Hoe", "1", 1))

suite "wave16 consumers":
  test "inventory add splits single-stack items one per slot":
    var inv = initInventory(3)
    check inv.add(initItemStack("Object", "79", 3)) == 0
    for i in 0 ..< 3:
      check inv.slots[i].isSome
      check inv.slots[i].get.stack == 1

  test "inventory add caps an ordinary stack at 999 then spills":
    var inv = initInventory(2)
    check inv.add(initItemStack("Object", "24", 1000)) == 0
    check inv.slots[0].get.stack == 999
    check inv.slots[1].get.stack == 1

  test "containers addItem distributes non-stackables":
    var chest = initInventory(2)
    check chest.addItem(initItemStack("Object", "842", 2)).isNone
    check chest.slots[0].get.stack == 1
    check chest.slots[1].get.stack == 1

  test "containers addItem reports the remainder when full":
    var chest = initInventory(1)
    let left = chest.addItem(initItemStack("Object", "911", 2))
    check left.isSome
    check left.get.stack == 1

  test "cooking mergeHeld refuses a single-stack item":
    var held = some(initItemStack("Object", "79", 1))
    check not mergeHeld(held, initItemStack("Object", "79", 1))
    var dish = some(initItemStack("Object", "194", 1))
    check mergeHeld(dish, initItemStack("Object", "194", 1))
    check dish.get.stack == 2

  test "shipping consolidation keeps tackle separate":
    var tackle = initItemStack("Object", "686", 1)
    tackle.category = -22
    let rows = consolidateShipping([tackle, tackle])
    check rows.len == 2
    let normal = consolidateShipping([
      initItemStack("Object", "24", 1),
      initItemStack("Object", "24", 1)])
    check normal.len == 1
    check normal[0].stack == 2

  test "shop buyback rows respect maximumStackSize":
    var rows: seq[BuybackEntry]
    discard addBuybackItem(rows, initItemStack("Object", "79", 1), 35, 2)
    check rows.len == 2
    for row in rows:
      check row.stock == 1
