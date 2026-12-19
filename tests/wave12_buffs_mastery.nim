## Wave 12 lane BUFFS-MASTERY: mastery progression/rewards/perks, named
## Data/Buffs defaults for food, the mastery HUD label and the stats
## round-trip. Every rule cites the vanilla source it mirrors.

import std/[json, strutils, tables, unittest]
import stardew_ps3/sim/[buffs, food, items, mastery, model, skills]
import stardew_ps3/content/equipment_data
import stardew_ps3/render/buff_view
import stardew_ps3/save_xml

suite "mastery thresholds":
  test "getMasteryExpNeededForLevel mirrors the switch":
    check masteryExpNeededForLevel(0) == 0
    check masteryExpNeededForLevel(1) == 10000
    check masteryExpNeededForLevel(2) == 25000
    check masteryExpNeededForLevel(3) == 45000
    check masteryExpNeededForLevel(4) == 70000
    check masteryExpNeededForLevel(5) == 100000
    check masteryExpNeededForLevel(6) == high(int)

  test "currentMasteryLevel counts the reached thresholds":
    check currentMasteryLevel(-5) == 0
    check currentMasteryLevel(0) == 0
    check currentMasteryLevel(9999) == 0
    check currentMasteryLevel(10000) == 1
    check currentMasteryLevel(24999) == 1
    check currentMasteryLevel(25000) == 2
    check currentMasteryLevel(100000) == 5
    check currentMasteryLevel(999999) == 5

  test "available levels and bar progress subtract the spent/current base":
    check masteryLevelsAvailable(45000, 0) == 3
    check masteryLevelsAvailable(45000, 2) == 1
    check masteryLevelsAvailable(45000, 5) == -2
    let progress = masteryProgress(30000)  # level 2 (25k), next 45k
    check progress.current == 2
    check progress.intoLevel == 5000
    check progress.span == 20000
    check abs(progress.ratio - 0.25) < 0.0001
    check masteryProgress(100000).ratio == 1.0

  test "mastery XP gives farming half and keeps a one point floor":
    check masteryXpGain(0, 10) == 5
    check masteryXpGain(0, 1) == 1      # max(1, 1 div 2)
    check masteryXpGain(1, 10) == 10
    check masteryXpGain(3, 1) == 1
    check masteryXpGain(5, 10) == 0     # which == 5 returns early
    check masteryXpGain(1, 0) == 0
    check masteryXpGain(1, -4) == 0

  test "Farmer.Level halves the six skill levels and gates at 25":
    check farmerLevel(10, 10, 10, 10, 10, 0) == 25
    check farmerLevel(10, 10, 10, 10, 10, 10) == 30
    check farmerLevel(1, 2, 3, 4, 5, 0) == 7  # 15 div 2
    check canGainMastery(25)
    check not canGainMastery(24)

suite "mastery stats":
  test "addMasteryExp is inert below level 25":
    var stats = initTable[string, int]()
    check not addMasteryExp(stats, 1, 100, farmerLevel = 24)
    check stats.getOrDefault(MasteryExpKey, 0) == 0

  test "addMasteryExp accumulates and reports a new mastery level":
    var stats = initTable[string, int]()
    check not addMasteryExp(stats, 1, 9999, farmerLevel = 25)
    check stats[MasteryExpKey] == 9999
    check addMasteryExp(stats, 1, 1, farmerLevel = 25)
    check stats[MasteryExpKey] == 10000
    check not addMasteryExp(stats, 0, 1, farmerLevel = 25)  # 1 div 2 -> floor 1
    check stats[MasteryExpKey] == 10001

  test "gainExperience feeds mastery from the pre-gain farmer level":
    var farmer = initGameSave().farmer
    farmer.farmingLevel = 10
    farmer.fishingLevel = 10
    farmer.foragingLevel = 10
    farmer.combatLevel = 10
    farmer.miningLevel = 10
    discard farmer.gainExperience(skFishing, 10)
    check farmer.playerStats[MasteryExpKey] == 10
    discard farmer.gainExperience(skFarming, 10)
    check farmer.playerStats[MasteryExpKey] == 15  # 10 + 10 div 2

  test "below level 25 skill XP leaves mastery untouched":
    var farmer = initGameSave().farmer
    discard farmer.gainExperience(skFishing, 10)
    check farmer.playerStats.getOrDefault(MasteryExpKey, 0) == 0

  test "the state snapshot reads the stats keys":
    var stats = initTable[string, int]()
    stats[MasteryExpKey] = 25000
    stats[MasteryLevelsSpentKey] = 1
    stats[masteryStatKey(msFishing)] = 1
    stats[TrinketSlotsKey] = 1
    let state = masteryState(stats)
    check state.exp == 25000
    check state.levelsSpent == 1
    check msFishing in state.claimed
    check msFarming notin state.claimed
    check state.trinketSlots == 1

suite "mastery rewards":
  test "each track lists the vanilla rewards in order":
    check masteryRewards(msFarming)[0].id == "(W)66"
    check masteryRewards(msFarming)[1].id == "Statue Of Blessings"
    check masteryRewards(msFarming)[2].kind == mrPerk
    check masteryRewards(msFishing)[0].id == "(T)AdvancedIridiumRod"
    check masteryRewards(msFishing)[1].id == "(O)ChallengeBait"
    check masteryRewards(msForaging)[0].id == "(O)MysticTreeSeed"
    check masteryRewards(msForaging)[1].id == "(O)TreasureTotem"
    check masteryRewards(msMining)[0].id == "Statue Of The Dwarf King"
    check masteryRewards(msMining)[1].id == "Heavy Furnace"
    check masteryRewards(msCombat)[0].id == "Anvil"
    check masteryRewards(msCombat)[1].id == "Mini-Forge"
    for skill in MasterySkill:
      check masteryRewards(skill).len == 3

  test "claiming needs an unspent level and cannot be repeated":
    var stats = initTable[string, int]()
    check not claimMastery(stats, msMining).ok
    stats[MasteryExpKey] = 10000
    let first = claimMastery(stats, msMining)
    check first.ok
    check first.rewards.len == 3
    check stats[masteryStatKey(msMining)] == 1
    check stats[MasteryLevelsSpentKey] == 1
    check hasMastery(stats, msMining)
    check not claimMastery(stats, msMining).ok  # already claimed
    check not claimMastery(stats, msCombat).ok  # level already spent

  test "the combat track also unlocks a trinket slot":
    var stats = initTable[string, int]()
    stats[MasteryExpKey] = 70000
    let claim = claimMastery(stats, msCombat)
    check claim.ok
    check claim.trinketSlots == 1
    check stats[TrinketSlotsKey] == 1
    check combatMasteryTrinketSlots(stats) == 1

suite "mastery perks":
  test "perks stay neutral until their track is claimed":
    var stats = initTable[string, int]()
    check mysteryBoxId(stats) == "(O)MysteryBox"
    check miningMasteryDropCount(stats) == 1
    check fishingMasteryGoldenTreasureChance(stats, 0.05) == 0.0
    check farmingMasteryForageCrackerChance(stats, 1.0, 1.0) == 0.0
    stats[masteryStatKey(msForaging)] = 1
    stats[masteryStatKey(msMining)] = 1
    stats[masteryStatKey(msFishing)] = 1
    stats[masteryStatKey(msFarming)] = 1
    check mysteryBoxId(stats) == "(O)GoldenMysteryBox"
    check miningMasteryDropCount(stats) == 2
    check abs(fishingMasteryGoldenTreasureChance(stats, 0.05) - 0.30) < 0.0001
    check abs(farmingMasteryForageCrackerChance(stats, 2.0, 1.5) - 0.003) <
      0.0001
    check farmingMasteryMysteryBoxCrackerChance(stats) == 0.005
    check farmingMasteryTreasureCrackerChance(stats) == 0.05

  test "the HUD label shows the live bar text":
    check masteryHudLabel(MasteryState(exp: 10000)) == "Mastery 1  0/15000"
    check masteryHudLabel(MasteryState(exp: 30000)) == "Mastery 2  5000/20000"
    check masteryHudLabel(MasteryState(exp: 100000)) == "Mastery MAX"

suite "named Data/Buffs food":
  const buffsJson = """
  {"17": {"DisplayName": "Tipsy", "Description": null, "IsDebuff": true,
          "GlowColor": "#7F22007F", "Duration": 30000, "MaxDuration": -1,
          "IconTexture": "TileSheets\\BuffsIcons", "IconSpriteIndex": 17,
          "Effects": {"Speed": -1, "Defense": 2}, "ActionsOnApply": null},
   "13": {"DisplayName": "Slimed", "IsDebuff": true, "Duration": 2500,
          "MaxDuration": 3000, "IconSpriteIndex": 13, "Effects": null}}"""

  test "buffs.json rows parse into NamedBuffData":
    let table = parseBuffs(parseJson(buffsJson))
    check table.len == 2
    check table["17"].displayName == "Tipsy"
    check table["17"].isDebuff
    check table["17"].durationMs == 30000
    check table["17"].effects.speed == -1'f32
    check table["17"].effects.defense == 2'f32
    check table["17"].iconSheetIndex == 17
    check table["13"].maxDurationMs == 3000

  test "a named buff seeds the row duration and effects":
    let table = parseBuffs(parseJson(buffsJson))
    var farmer = initGameSave().farmer
    var item = initItemStack("Object", "346", 1)  # beer
    item.edibility = 20
    let inline = FoodBuffData(id: "Tipsy", buffId: "17", durationMinutes: 0)
    let result = eatFood(item, farmer, @[inline], isDrink = true,
                        namedBuffs = table)
    check result.buffIds == @["17"]
    check farmer.buffs.isApplied("17")
    check farmer.buffs.applied[0].durationMs == 30000
    check farmer.buffs.applied[0].effects.speed == -1'f32

  test "quality does not stretch a named buff but inline effects still add":
    let table = parseBuffs(parseJson(buffsJson))
    var farmer = initGameSave().farmer
    var item = initItemStack("Object", "346", 1)
    item.edibility = 20
    item.quality = 4
    let inline = FoodBuffData(id: "Tipsy", buffId: "17", durationMinutes: 0,
                              attributes: BuffAttributes(attack: 3))
    discard eatFood(item, farmer, @[inline], isDrink = true,
                    namedBuffs = table)
    check farmer.buffs.applied[0].durationMs == 30000  # not 45000
    check farmer.buffs.applied[0].effects.speed == -1'f32
    check farmer.buffs.applied[0].effects.attack == 3'f32

  test "MaxDuration rolls inside the row range":
    let table = parseBuffs(parseJson(buffsJson))
    var farmer = initGameSave().farmer
    var item = initItemStack("Object", "216", 1)
    item.edibility = 20
    let inline = FoodBuffData(id: "Slimed", buffId: "13", durationMinutes: 0)
    discard eatFood(item, farmer, @[inline], namedBuffs = table,
                    durationRoll = 999)
    check farmer.buffs.applied[0].durationMs == 2500 + (999 mod 501)

  test "without the Data/Buffs table the old inline path is unchanged":
    var farmer = initGameSave().farmer
    var item = initItemStack("Object", "216", 1)
    item.edibility = 20
    let inline = FoodBuffData(id: "Food", durationMinutes: 10,
                              attributes: BuffAttributes(luckLevel: 1))
    discard eatFood(item, farmer, @[inline])
    check farmer.buffs.applied[0].durationMs == 7000

suite "mastery stats persistence":
  const fixture = """<SaveGame><player><name>Lin</name><money>10</money><stats><Values><item><key><string>daysPlayed</string></key><value><unsignedInt>1</unsignedInt></value></item></Values></stats></player><dayOfMonth>1</dayOfMonth></SaveGame>"""

  test "an untouched save still round-trips byte-for-byte":
    let save = loadSaveXml(fixture)
    check save.toXml() == fixture

  test "mastery counters are appended and reload":
    let save = loadSaveXml(fixture)
    save.state.farmer.playerStats[MasteryExpKey] = 25000
    save.state.farmer.playerStats[MasteryLevelsSpentKey] = 1
    save.state.farmer.playerStats[masteryStatKey(msFishing)] = 1
    save.syncStats()
    let written = save.toXml()
    check "MasteryExp" in written
    check "masteryLevelsSpent" in written
    check "mastery_1" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.playerStats[MasteryExpKey] == 25000
    check reloaded.state.farmer.playerStats[MasteryLevelsSpentKey] == 1
    check reloaded.state.farmer.playerStats[masteryStatKey(msFishing)] == 1
