## Wave 7 lane EQUIP3: the wiring wave for the equipment core from EQUIP2.
## Covers the CombinedRing recursion, trinket passives derived from
## Data/Trinkets, the combat call-sites that now read Farmer's combined stats,
## and the GameMenu equipment cursor. Every rule cites its vanilla anchor.

import std/[options, unittest]
import stardew_ps3/sim/[buffs, combat, equipment, items, model, rng,
                       weapon_data]
import stardew_ps3/ui/game_menu
import stardew_ps3/save_xml

proc ring(id: string): ItemStack =
  initItemStack("Object", id, 1)

proc approx(a, b: float64): bool =
  abs(a - b) < 0.0001

suite "combined ring":
  test "880 sums the nested rings the save layer flattened":
    var effects = EquipmentEffects()
    var combined = ring("880")
    combined.contextTags = @[CombinedRingTag & "527",
                             CombinedRingTag & "530"]
    effects.addItemEffects(combined)
    # Iridium Band 527: magnet +128, attack x0.1 (Ring.cs:245-246);
    # Thorns? 530 is a Defense +1 ring (Ring.cs:258).
    check int(effects.attributes.magneticRadius) == 128
    check approx(float64(effects.attributes.attackMultiplier), 0.1)
    check int(effects.attributes.defense) == 1
    check reCombined in effects.ringEffects
    check reIridiumBand in effects.ringEffects

  test "nested combined rings are already unwrapped, and 880 never recurses":
    var effects = EquipmentEffects()
    var combined = ring("880")
    combined.contextTags = @[CombinedRingTag & "880",
                             CombinedRingTag & "859"]
    effects.addItemEffects(combined)
    # Lucky Ring 859: +1 luck (Ring.cs:231); the inner 880 is skipped.
    check int(effects.attributes.luckLevel) == 1

suite "trinkets from Data/Trinkets":
  test "the effect class maps to a kind":
    check trinketKindFor("IridiumSpur") == tkIridiumSpur
    check trinketKindFor("ParrotEgg") == tkParrotEgg
    check trinketKindFor("FairyBox") == tkFairyBox
    check trinketKindFor("MagicQuiver") == tkMagicQuiver
    check trinketKindFor("IceRod") == tkIceRod
    check trinketKindFor("FrogEgg") == tkFrogEgg
    check trinketKindFor("MagicHairDye") == tkMagicHairDye
    check trinketKindFor("not-a-trinket") == tkNone

  test "IridiumSpur GeneralStat is Next(5,11) from the generation seed":
    var spur = initItemStack("Trinket", "IridiumSpur", 1)
    spur.contextTags = @[TrinketSeedTag & "12345"]
    let stat = trinketGeneralStat(spur)
    check stat >= 5 and stat <= 10
    check trinketGeneralStat(spur) == stat          # deterministic
    check trinketCritSpeedBuffDurationMs(spur) == stat * 1000

  test "ParrotEgg raises its GeneralStat cap with totalMoneyEarned":
    var egg = initItemStack("Trinket", "ParrotEgg", 1)
    egg.contextTags = @[TrinketSeedTag & "7"]
    check trinketGeneralStat(egg, 0) == 0
    let rich = trinketGeneralStat(egg, 4 * 750000)
    check rich >= 0 and rich <= 3
    check trinketCritSpeedBuffDurationMs(egg) == 0  # not the spur

  test "ParrotEgg's extra-coin loop is deterministic per RNG seed":
    var egg = initItemStack("Trinket", "ParrotEgg", 1)
    egg.contextTags = @[TrinketSeedTag & "99"]
    var a = initCompatRandom(42)
    var b = initCompatRandom(42)
    let first = trinketParrotExtraCoins(a, egg, 750000)
    let second = trinketParrotExtraCoins(b, egg, 750000)
    check first == second

  test "FairyBox heals damage^0.33 capped at a tenth of max health":
    var rng = initCompatRandom(3)
    let heal = trinketFairyHeal(rng, 1000, 100)
    # base = min(1000^0.33 ~ 9.9, 10) = 9, then +-25% jitter.
    check heal >= 6 and heal <= 12

  test "FairyBox does nothing without damage":
    var rng = initCompatRandom(3)
    check trinketFairyHeal(rng, 0, 100) == 0

proc sword(): WeaponData =
  WeaponData(itemId: "1", name: "Sword", minDamage: 10, maxDamage: 20,
             critChance: 0.1, critMultiplier: 2.0, kind: wtStabbingSword)

suite "combat reads the combined stats":
  test "attackMultiplier scales the weapon damage roll":
    var plain = initCompatRandom(1)
    var scaled = initCompatRandom(1)
    var hpA = 1000
    var hpB = 1000
    let a = resolveWeaponHit(plain, sword(), hpA, 0, 0.0, 0, 0, 0, 0, 2)
    let b = resolveWeaponHit(scaled, sword(), hpB, 0, 0.0, 0, 0, 0, 0, 2,
                             attackMultiplier = 1.0'f32)
    check b.appliedDamage > a.appliedDamage

  test "attack adds three damage per point":
    var rngA = initCompatRandom(5)
    var rngB = initCompatRandom(5)
    var hpA = 1000
    var hpB = 1000
    let a = resolveWeaponHit(rngA, sword(), hpA, 0, 0.0, 0, 0, 0, 0, 2)
    let b = resolveWeaponHit(rngB, sword(), hpB, 0, 0.0, 0, 0, 0, 0, 2,
                             attack = 2)
    check b.appliedDamage >= a.appliedDamage + 6

  test "farmerTakeDamage subtracts defense and the Book_Defense point":
    var noDef = initCompatRandom(9)
    var withDef = initCompatRandom(9)
    var hpA = 100
    var hpB = 100
    var invA = 0
    var invB = 0
    discard farmerTakeDamage(noDef, hpA, 20, invulnerabilityMs = invA)
    discard farmerTakeDamage(withDef, hpB, 20, defense = 3,
                             invulnerabilityMs = invB, bookDefense = 1)
    check hpB > hpA

  test "high defense rolls the vanilla 0-20% haircut":
    var withRoll = initCompatRandom(11)
    var without = initCompatRandom(11)
    var hpA = 100
    var hpB = 100
    var invA = 0
    var invB = 0
    discard farmerTakeDamage(without, hpA, 10, defense = 0,
                             invulnerabilityMs = invA)
    discard farmerTakeDamage(withRoll, hpB, 10, defense = 8,
                             invulnerabilityMs = invB)
    check hpB >= hpA

suite "GameMenu equipment cursor":
  test "Down off the grid focuses the equipment icons, Up returns":
    var farmer = initGameSave().farmer
    farmer.inventory = initInventory(36)
    var state: GameMenuState
    state.openMenu(gmInventory)
    for _ in 1 .. 3:
      discard state.handle(farmer, GameMenuInput(down: true))
    check state.equipCursor == 0
    discard state.handle(farmer, GameMenuInput(up: true))
    check state.equipCursor == -1

  test "Cross equips the held ring and takes it back":
    var farmer = initGameSave().farmer
    farmer.inventory = initInventory(36)
    var state: GameMenuState
    state.openMenu(gmInventory)
    for _ in 1 .. 3:
      discard state.handle(farmer, GameMenuInput(down: true))
    state.held = some(ring("527"))
    check state.handle(farmer, GameMenuInput(confirm: true)) == gmaChanged
    check farmer.equipment.leftRing.isSome
    check state.held.isNone
    check state.handle(farmer, GameMenuInput(confirm: true)) == gmaChanged
    check farmer.equipment.leftRing.isNone
    check state.held.get.itemId == "527"

  test "Circle returns an equipped item straight to the bag":
    var farmer = initGameSave().farmer
    farmer.inventory = initInventory(36)
    discard farmer.equipment.equipItem(ring("530"))
    var state: GameMenuState
    state.openMenu(gmInventory)
    for _ in 1 .. 3:
      discard state.handle(farmer, GameMenuInput(down: true))
    check state.handle(farmer, GameMenuInput(secondary: true)) == gmaChanged
    check farmer.equipment.leftRing.isNone

suite "equipment save parsing":
  const combinedFixture = """<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>12</maxItems><items><Item xsi:nil="true" /></items><hat xsi:nil="true" /><boots xsi:nil="true" /><leftRing><isLostItem>false</isLostItem><category>-96</category><name>Combined Ring</name><itemId>880</itemId><stack>1</stack><combinedRings><Ring><isLostItem>false</isLostItem><category>-96</category><name>Iridium Band</name><itemId>527</itemId><stack>1</stack></Ring><Ring><isLostItem>false</isLostItem><category>-96</category><name>Lucky Ring</name><itemId>859</itemId><stack>1</stack></Ring></combinedRings></leftRing><rightRing xsi:nil="true" /><trinket><isLostItem>false</isLostItem><name>Iridium Spur</name><itemId>IridiumSpur</itemId><stack>1</stack><generationSeed>12345</generationSeed></trinket></player><dayOfMonth>5</dayOfMonth><currentSeason>spring</currentSeason><year>1</year></SaveGame>"""

  test "an untouched combined-ring save round-trips byte-for-byte":
    let save = loadSaveXml(combinedFixture)
    check save.toXml() == combinedFixture

  test "nested rings and the trinket seed become typed tags":
    let save = loadSaveXml(combinedFixture)
    let left = save.state.farmer.equipment.leftRing.get
    check (CombinedRingTag & "527") in left.contextTags
    check (CombinedRingTag & "859") in left.contextTags
    let trinket = save.state.farmer.equipment.trinket.get
    check trinketSeed(trinket) == 12345
    check trinketKindFor(trinket.itemId) == tkIridiumSpur

  test "the combined ring contributes every nested effect":
    let save = loadSaveXml(combinedFixture)
    var effects = EquipmentEffects()
    effects.addItemEffects(save.state.farmer.equipment.leftRing.get)
    check int(effects.attributes.magneticRadius) == 128
    check int(effects.attributes.luckLevel) == 1
