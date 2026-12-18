## Wave 6 lane EQUIP: combined farmer stats (buffs + equipment), movement speed
## integration, equipment slot logic and the typed save round-trip of equipped
## gear. Every rule cites the vanilla source it mirrors.

import std/[options, tables, unittest]
import stardew_ps3/sim/[buffs, equipment, farmer_stats, items, model, movement,
                       types]
import stardew_ps3/ui/inventory
import stardew_ps3/save_xml

proc approx(a, b: float64): bool =
  abs(a - b) < 0.0001

suite "combined farmer stats":
  test "equipment and food buffs add into one effect sum":
    var farmer = initGameSave().farmer
    farmer.maxStamina = 270
    farmer.equipment.leftRing = some(initItemStack("Object", "527", 1))
    check farmer.effectiveMagneticRadius() == 128 + 128  # Farmer.cs:647, :1650
    discard farmer.buffs.applyBuff(Buff(
      id: "food", durationMs: 1000,
      effects: BuffAttributes(maxStamina: 20, speed: 1, attack: 2,
                              defense: 3, luckLevel: 1)))
    check farmer.effectiveMaxStamina() == 290             # Farmer.cs:1842
    check approx(float64(farmer.effectiveSpeedBonus()), 1.0)
    check farmer.effectiveAttack() == 2                   # Farmer.cs:1845
    check farmer.effectiveDefense() == 3                  # Farmer.cs:7313
    check farmer.effectiveLuckLevel() == 1                # Farmer.cs:1615

  test "speed books add their two quarters like addedSpeed":
    var farmer = initGameSave().farmer
    farmer.playerStats["Book_Speed"] = 1
    farmer.playerStats["Book_Speed2"] = 1
    check approx(float64(farmer.effectiveSpeedBonus()), 0.5)  # Farmer.cs:1851

  test "frozen is buff 19":
    var farmer = initGameSave().farmer
    check not farmer.isFrozen()
    discard farmer.buffs.applyBuff(Buff(id: BuffFrozen, durationMs: 1000))
    check farmer.isFrozen()

suite "movement speed":
  let walk = PlayerInput(up: true)
  test "walk keeps its pinned 2.2 px step":
    check approx(movementDistance(walk, FixedStepSeconds), 2.2)

  test "a speed buff raises the base speed before the multiplier":
    check approx(movementDistance(walk, FixedStepSeconds, speedBonus = 1'f32),
                 3.3)

  test "diagonal still scales by 0.707":
    check approx(movementDistance(PlayerInput(up: true, right: true),
                                  FixedStepSeconds, speedBonus = 1'f32),
                 3.3 * 0.707)

  test "the frozen debuff zeroes the step":
    check movementDistance(walk, FixedStepSeconds, speedBonus = 5'f32,
                           frozen = true) == 0.0

suite "equipment slots":
  test "rings fill the left hand then the right":
    var state = initEquipmentState()
    check state.equipmentSlotFor(initItemStack("Object", "527", 1)) ==
      some(slotLeftRing)
    check state.equipItem(initItemStack("Object", "527", 1)) == some(slotLeftRing)
    check state.equipItem(initItemStack("Object", "530", 1)) == some(slotRightRing)
    check state.leftRing.get.itemId == "527"
    check state.rightRing.get.itemId == "530"

  test "hats, boots, shirts, pants and trinkets have fixed slots":
    var state = initEquipmentState()
    check state.equipmentSlotFor(initItemStack("Hat", "4", 1)) == some(slotHat)
    check state.equipmentSlotFor(initItemStack("Boots", "508", 1)) ==
      some(slotBoots)
    check state.equipmentSlotFor(initItemStack("Shirt", "1000", 1)) ==
      some(slotShirt)
    check state.equipmentSlotFor(initItemStack("Pants", "10", 1)) ==
      some(slotPants)
    check state.equipmentSlotFor(initItemStack("Trinket", "1", 1)) ==
      some(slotTrinket)
    check state.equipmentSlotFor(initItemStack("Object", "216", 1)).isNone

  test "unequipping returns the item and empties the slot":
    var state = initEquipmentState()
    discard state.equipItem(initItemStack("Boots", "508", 1))
    let taken = state.unequipItem(slotBoots)
    check taken.get.itemId == "508"
    check state.boots.isNone
    check state.unequipItem(slotBoots).isNone

suite "inventory equipment":
  test "equipping from a slot swaps the displaced item back in":
    var farmer = initGameSave().farmer
    var inv = farmer.inventory
    inv.slots[0] = some(initItemStack("Object", "527", 1))
    check equipFromInventory(farmer, inv, 0)
    check farmer.equipment.leftRing.isSome
    check inv.slots[0].isNone
    inv.slots[0] = some(initItemStack("Object", "530", 1))
    check equipFromInventory(farmer, inv, 0)
    check farmer.equipment.rightRing.get.itemId == "530"
    check inv.slots[0].isNone
    inv.slots[0] = some(initItemStack("Object", "531", 1))
    check equipFromInventory(farmer, inv, 0)
    check farmer.equipment.rightRing.get.itemId == "531"
    check inv.slots[0].get.itemId == "530"   # displaced ring kept in the slot

  test "non-equippable items are refused":
    var farmer = initGameSave().farmer
    var inv = farmer.inventory
    inv.slots[0] = some(initItemStack("Object", "216", 1))
    check not equipFromInventory(farmer, inv, 0)
    check inv.slots[0].isSome

  test "unequipping puts the item back in the bag":
    var farmer = initGameSave().farmer
    var inv = farmer.inventory
    discard farmer.equipment.equipItem(initItemStack("Boots", "508", 1))
    check unequipToInventory(farmer, inv, slotBoots)
    check farmer.equipment.boots.isNone
    check inv.slots.len > 0

suite "equipment save round-trip":
  const equipFixture = """<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>12</maxItems><items><Item xsi:type="Object"><name>Iridium Band</name><itemId>527</itemId><stack>1</stack><category>-96</category><price>1000</price></Item><Item xsi:nil="true" /></items><hat xsi:nil="true" /><boots xsi:nil="true" /><leftRing xsi:nil="true" /><rightRing xsi:nil="true" /><trinket xsi:nil="true" /></player><dayOfMonth>5</dayOfMonth><currentSeason>spring</currentSeason><year>1</year></SaveGame>"""

  test "an untouched equipment save round-trips byte-for-byte":
    let save = loadSaveXml(equipFixture)
    check save.toXml() == equipFixture

  test "an equipped ring is written and reloads into the typed slot":
    let save = loadSaveXml(equipFixture)
    var farmer = save.state.farmer
    var inv = farmer.inventory
    check equipFromInventory(farmer, inv, 0)
    save.state.farmer = farmer
    let written = save.toXml()
    check written != equipFixture
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.equipment.leftRing.isSome
    check reloaded.state.farmer.equipment.leftRing.get.itemId == "527"
    check reloaded.state.farmer.inventory.slots[0].isNone

  test "unequipping writes a nil slot and keeps the item in the bag":
    let save = loadSaveXml(equipFixture)
    var farmer = save.state.farmer
    var inv = farmer.inventory
    discard equipFromInventory(farmer, inv, 0)
    check unequipToInventory(farmer, inv, slotLeftRing)
    save.state.farmer = farmer
    let written = save.toXml()
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.equipment.leftRing.isNone
    var found = false
    for slot in reloaded.state.farmer.inventory.slots:
      if slot.isSome and slot.get.itemId == "527":
        found = true
    check found
