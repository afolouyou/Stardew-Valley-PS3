## Wave 5 lane BUFFS: BuffManager/BuffEffects, food consumption, equipment
## effects, equipment data parsing and the save round-trip of equipped items.
## Every rule cites the vanilla source it mirrors.

import std/[json, options, os, tables, unittest]
import stardew_ps3/sim/[buffs, equipment, food, items, model]
import stardew_ps3/content/equipment_data
import stardew_ps3/render/buff_view
import stardew_ps3/save_xml

proc buff(id: string, duration: int, speed = 0'f32,
          attack = 0'f32, defense = 0'f32): Buff =
  Buff(id: id, durationMs: duration, totalDurationMs: duration,
       effects: BuffAttributes(speed: speed, attack: attack,
                               defense: defense), visible: true)

suite "buff effects and manager":
  test "BuffEffects.Add sums every additive and multiplicative field":
    var a = BuffAttributes(speed: 1'f32, luckLevel: 2'f32,
                           attackMultiplier: 0.1'f32)
    check a.hasAnyValue()
    a.add BuffAttributes(speed: 0.5'f32, defense: 3'f32,
                         attackMultiplier: 0.2'f32)
    check a.speed == 1.5'f32
    check a.luckLevel == 2'f32
    check a.defense == 3'f32
    check abs(a.attackMultiplier - 0.3'f32) < 0.0001'f32
    a.clear()
    check not a.hasAnyValue()

  test "apply refreshes an existing id instead of stacking":
    var manager = initBuffManager()
    check manager.applyBuff(buff("food", 60000, speed = 1))
    check manager.applyBuff(buff("food", 30000, speed = 2))
    check manager.applied.len == 1
    check manager.applied[0].durationMs == 30000
    check manager.combinedEffects().speed == 2'f32

  test "invalid buffs are rejected exactly like BuffManager.Apply":
    var manager = initBuffManager()
    check not manager.applyBuff(buff("", 1000))
    check not manager.applyBuff(buff("food", 0))
    check not manager.applyBuff(buff("food", -1))
    check manager.applyBuff(buff("full", BuffEndless))
    check manager.isApplied("full")

  test "update decrements finite timers and drops expired buffs":
    var manager = initBuffManager()
    discard manager.applyBuff(buff("food", 60000))
    discard manager.applyBuff(buff("yoba", BuffEndless))
    let noneYet = manager.updateBuffs(10000)
    check noneYet.len == 0
    check manager.applied[0].durationMs == 50000
    let removed = manager.updateBuffs(50000)
    check removed == @["food"]
    check not manager.isApplied("food")
    check manager.isApplied("yoba")
    let endlessStill = manager.updateBuffs(999999)
    check endlessStill.len == 0
    check manager.isApplied("yoba")

  test "name containment and removal match the vanilla helpers":
    var manager = initBuffManager()
    discard manager.applyBuff(buff("statue_of_blessings_3", 1000))
    check manager.hasBuffWithNameContaining("blessings")
    check not manager.hasBuffWithNameContaining("frozen")
    check manager.removeBuff("statue_of_blessings_3")
    check not manager.removeBuff("statue_of_blessings_3")

  test "combined effects add equipment after the buffs":
    var manager = initBuffManager()
    discard manager.applyBuff(buff("food", 1000, attack = 2))
    let combined = manager.combinedEffects(
      BuffAttributes(attack: 1'f32, defense: 4'f32))
    check combined.attack == 3'f32
    check combined.defense == 4'f32

suite "food and drink":
  test "stamina and health follow Object's edibility formulas":
    var farmer = initGameSave().farmer
    let bread = initItemStack("Object", "216", 1)
    var edible = bread
    edible.edibility = 20
    check edible.staminaRecoveredOnConsumption() == 50   # ceil(20*2.5)
    check edible.healthRecoveredOnConsumption() == 22    # int(50*0.45)
    edible.quality = 1
    check edible.staminaRecoveredOnConsumption() == 70   # 50 + 1*20
    check edible.healthRecoveredOnConsumption() == 31    # int(70*0.45)

  test "special consumables keep their hard-coded values":
    var lifeElixir = initItemStack("Object", "773", 1)
    lifeElixir.edibility = 80
    check lifeElixir.staminaRecoveredOnConsumption() == 0
    check lifeElixir.healthRecoveredOnConsumption() == 999
    var tonic = initItemStack("Object", "349", 1)
    tonic.edibility = 200
    check tonic.staminaRecoveredOnConsumption() == 500
    check tonic.healthRecoveredOnConsumption() == 0
    var stardrop = initItemStack("Object", "434", 1)
    stardrop.edibility = 100
    check stardrop.staminaRecoveredOnConsumption() == 999
    check stardrop.healthRecoveredOnConsumption() == 0

  test "eating restores stamina/health and clamps to the maxima":
    var farmer = initGameSave().farmer
    farmer.stamina = farmer.maxStamina - 10
    farmer.health = farmer.maxHealth - 5
    var item = initItemStack("Object", "216", 1)
    item.edibility = 20
    let result = eatFood(item, farmer)
    check result.status == eatOk
    check result.consumed
    check farmer.stamina == farmer.maxStamina
    check farmer.health == farmer.maxHealth
    check result.staminaGained == 10
    check result.healthGained == 5

  test "a stardrop raises max stamina by 34 and refills":
    var farmer = initGameSave().farmer
    farmer.stamina = 10
    var stardrop = initItemStack("Object", "434", 1)
    stardrop.edibility = 100
    discard eatFood(stardrop, farmer)
    check farmer.maxStamina == 304
    check farmer.stamina == 304

  test "food buffs get the 1.5x quality duration":
    check eatDurationMs(5) == 3500
    check eatDurationMs(5, quality = 1) == 4900  # int(5*1.5)=7 minutes
    check eatDurationMs(BuffEndless, quality = 4) == BuffEndless
    var farmer = initGameSave().farmer
    var item = initItemStack("Object", "225", 1)
    item.edibility = 20
    let data = FoodBuffData(id: "Food", durationMinutes: 10,
                            attributes: BuffAttributes(luckLevel: 1))
    let result = eatFood(item, farmer, @[data])
    check result.buffIds == @["food"]
    check farmer.buffs.isApplied("food")
    check farmer.buffs.applied[0].durationMs == 7000

  test "full and quenched debuffs refuse another meal":
    var farmer = initGameSave().farmer
    discard farmer.buffs.applyBuff(buff(BuffFull, 10000))
    var item = initItemStack("Object", "216", 1)
    item.edibility = 20
    var result = eatFood(item, farmer)
    check result.status == eatFull
    check not result.consumed
    discard farmer.buffs.applyBuff(buff(BuffQuenched, 10000))
    result = eatFood(item, farmer, isDrink = true)
    check result.status == eatQuenched
    check not result.consumed

  test "the sturdy ring halves debuff durations only":
    var farmer = initGameSave().farmer
    var sturdy = initItemStack("Object", "525", 1)
    farmer.equipment.leftRing = some(sturdy)
    let debuff = FoodBuffData(id: "Debuff", buffId: "test_debuff",
                              durationMinutes: 10,
                              isDebuff: true,
                              attributes: BuffAttributes(speed: -1))
    let good = FoodBuffData(id: "Good", buffId: "test_good",
                            durationMinutes: 10,
                            attributes: BuffAttributes(speed: 1))
    var item = initItemStack("Object", "216", 1)
    item.edibility = 20
    discard eatFood(item, farmer, @[debuff, good])
    check farmer.buffs.applied[0].durationMs == 3500  # 7000 div 2
    check farmer.buffs.applied[1].durationMs == 7000  # not a debuff

suite "equipment":
  test "ring attributes follow Ring.AddEquipmentEffects":
    var effects = EquipmentEffects(attributes: BuffAttributes())
    effects.addItemEffects(initItemStack("Object", "527", 1))
    check effects.attributes.magneticRadius == 128'f32
    check abs(effects.attributes.attackMultiplier - 0.1'f32) < 0.0001'f32
    check reIridiumBand in effects.ringEffects

  test "gem rings add their single stat":
    var effects = EquipmentEffects(attributes: BuffAttributes())
    effects.addItemEffects(initItemStack("Object", "531", 1))
    check abs(effects.attributes.criticalChanceMultiplier - 0.1'f32) <
      0.0001'f32
    effects.addItemEffects(initItemStack("Object", "859", 1))
    check effects.attributes.luckLevel == 1'f32

  test "boots add defense and immunity from their saved bonuses":
    var boots = initItemStack("Boots", "508", 1)
    boots.defenseBonus = 3
    boots.immunityBonus = 1
    var effects = EquipmentEffects(attributes: BuffAttributes())
    effects.addItemEffects(boots)
    check effects.attributes.defense == 3'f32
    check effects.attributes.immunity == 1'f32

  test "equipment effects combine both rings and boots":
    var state = initEquipmentState()
    state.leftRing = some(initItemStack("Object", "527", 1))
    state.rightRing = some(initItemStack("Object", "530", 1))
    var boots = initItemStack("Boots", "508", 1)
    boots.defenseBonus = 3
    state.boots = some(boots)
    let effects = state.equipmentEffects()
    check effects.attributes.magneticRadius == 128'f32
    check effects.attributes.defense == 4'f32
    check not state.sturdyRingEquipped()
    state.leftRing = some(initItemStack("Object", "525", 1))
    check state.sturdyRingEquipped()

suite "equipment data":
  test "food buffs parse from the inline Data/Objects array":
    let node = parseJson("""[
      {"Id":"Food","BuffId":null,"Duration":480,"IsDebuff":false,
       "GlowColor":null,"IconSpriteIndex":0,
       "CustomAttributes":{"MiningLevel":3,"MagneticRadius":32,"Speed":0.5}}]""")
    let parsed = parseFoodBuffs(node)
    check parsed.len == 1
    check parsed[0].id == "Food"
    check parsed[0].durationMinutes == 480
    check parsed[0].attributes.miningLevel == 3'f32
    check parsed[0].attributes.magneticRadius == 32'f32
    check parsed[0].attributes.speed == 0.5'f32

  test "a null Buffs array is the common empty case":
    check parseFoodBuffs(newJNull()).len == 0
    check parseFoodBuffs(parseJson("null")).len == 0

  test "boots and hats parse from their slash rows":
    let dir = getTempDir() / "sdv-buffs-test"
    createDir(dir)
    writeFile(dir / "boots.json",
      """{"508":"Combat Boots/Reinforced with iron mesh./150/3/0/4/Combat Boots"}""")
    writeFile(dir / "hats.json",
      """{"4":"Straw Hat/Light and cool./false/true//Straw Hat"}""")
    defer:
      removeFile(dir / "boots.json")
      removeFile(dir / "hats.json")
      removeDir(dir)
    let boots = loadBoots(dir / "boots.json")
    check boots["508"].name == "Combat Boots"
    check boots["508"].price == 150
    check boots["508"].defenseBonus == 3
    check boots["508"].immunityBonus == 0
    check boots["508"].colorIndex == 4
    let hats = loadHats(dir / "hats.json")
    check hats["4"].name == "Straw Hat"
    check hats["4"].hairDrawType == 1   # skipHairDraw false
    check hats["4"].ignoreHairstyleOffset

suite "buff HUD layout":
  test "time left formats like Buff.getTimeLeft":
    check formatBuffTime(-1) == "all day"
    check formatBuffTime(0) == "0:00"
    check formatBuffTime(65) == "1:05"
    check formatBuffTime(600) == "10:00"

  test "entries follow application order and skip invisible buffs":
    var manager = initBuffManager()
    var coffee = buff("food", 60000)
    coffee.displayName = "Coffee"
    discard manager.applyBuff(coffee)
    var hidden = buff("hidden", 5000)
    hidden.visible = false
    discard manager.applyBuff(hidden)
    var tipsy = buff(BuffTipsy, 30000)
    tipsy.isDebuff = true
    discard manager.applyBuff(tipsy)
    let entries = buffHudEntries(manager)
    check entries.len == 2
    check entries[0].label == "Coffee"
    check entries[0].secondsLeft == 60
    check entries[1].label == BuffTipsy
    check entries[1].isDebuff
    check buffHudHeight(entries) == 2 * BuffRowHeight
    check buffHudHeight([]) == 0

suite "equipment save round-trip":
  const equipmentFixture = """<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>1</maxItems><items><Item xsi:nil="true" /></items><hat><isLostItem>false</isLostItem><category>-95</category><name>Straw Hat</name><itemId>4</itemId><stack>1</stack><which xsi:nil="true" /><skipHairDraw>false</skipHairDraw></hat><boots><isLostItem>false</isLostItem><category>-97</category><name>Combat Boots</name><itemId>508</itemId><stack>1</stack><defenseBonus>3</defenseBonus><immunityBonus>1</immunityBonus><indexInTileSheet>508</indexInTileSheet></boots><leftRing><isLostItem>false</isLostItem><category>-96</category><name>Iridium Band</name><itemId>527</itemId><stack>1</stack></leftRing><trinket xsi:nil="true" /></player><dayOfMonth>5</dayOfMonth><currentSeason>spring</currentSeason><year>1</year></SaveGame>"""

  test "an untouched equipment save round-trips byte-for-byte":
    let save = loadSaveXml(equipmentFixture)
    check save.toXml() == equipmentFixture

  test "equipped items become a typed view without rewriting the DOM":
    let save = loadSaveXml(equipmentFixture)
    let farmer = save.state.farmer
    check farmer.equipment.hat.isSome
    check farmer.equipment.hat.get.itemId == "4"
    check farmer.equipment.hat.get.itemType == "Hat"
    check farmer.equipment.boots.get.defenseBonus == 3
    check farmer.equipment.boots.get.immunityBonus == 1
    check farmer.equipment.leftRing.get.itemId == "527"
    check farmer.equipment.rightRing.isNone
    check farmer.equipment.trinket.isNone
    check farmer.buffs.applied.len == 0
