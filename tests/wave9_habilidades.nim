## Wave 9 HABILIDADES: skill XP/levels (Farmer.cs:3027-3137), profession
## choice (LevelUpMenu.cs) and typed save round-trips.

import std/[options, sets, strutils, unittest]
import stardew_ps3/save_xml
import stardew_ps3/content/professions_data
import stardew_ps3/sim/[model, professions, skills]
import stardew_ps3/ui/[levelup_ui, pages_common]

suite "skill XP table":
  test "thresholds match Farmer.getBaseExperienceForLevel":
    check xpForLevel(1) == 100
    check xpForLevel(5) == 2150
    check xpForLevel(10) == 15000
    check xpForLevel(11) == -1
    check levelForXp(0) == 0
    check levelForXp(99) == 0
    check levelForXp(100) == 1
    check levelForXp(2149) == 4
    check levelForXp(2150) == 5
    check levelForXp(15000) == 10
    check levelForXp(999999) == 10

  test "xpIndex maps the five skills and luck has no slot":
    check xpIndex(skFarming) == 0
    check xpIndex(skFishing) == 1
    check xpIndex(skForaging) == 2
    check xpIndex(skMining) == 3
    check xpIndex(skCombat) == 4
    check xpIndex(skLuck) == -1
    for index in 0 .. 4:
      check xpIndex(skillFromIndex(index)) == index

  test "farming harvest XP is the Crop.cs:693 logarithm":
    check farmingXpForHarvest(0) == 0
    # round(16 * ln(0.018 * 100 + 1)) = round(16 * ln(2.8)) = 16
    check farmingXpForHarvest(100) == 16
    check farmingXpForHarvest(1000) >
      farmingXpForHarvest(100)

suite "gainExperience":
  test "XP raises the level and queues only 5/10 milestones":
    var farmer = initGameSave().farmer
    let gained = farmer.gainExperience(skFarming, 100)
    check gained == @[1]
    check farmer.farmingLevel == 1
    check farmer.farmingXp == 100
    check farmer.pendingLevelUps.len == 0

    # Jump straight across level 5: every level is reported, only 5 queued.
    let big = farmer.gainExperience(skFarming, 2150 - 100)
    check 5 in big
    check farmer.farmingLevel == 5
    check farmer.pendingLevelUps.len == 1
    check farmer.pendingLevelUps[0] == (skill: ord(skFarming), level: 5)

    let entry = farmer.takePendingLevelUp()
    check entry == (skill: ord(skFarming), level: 5)
    check farmer.pendingLevelUps.len == 0
    check farmer.takePendingLevelUp() == (skill: -1, level: 0)

  test "luck and non-positive amounts never gain XP":
    var farmer = initGameSave().farmer
    check farmer.gainExperience(skLuck, 500).len == 0
    check farmer.luckLevel == 0
    check farmer.gainExperience(skMining, 0).len == 0
    check farmer.gainExperience(skMining, -5).len == 0
    check farmer.miningXp == 0

  test "each skill writes its own farmer field":
    var farmer = initGameSave().farmer
    discard farmer.gainExperience(skForaging, 100)
    discard farmer.gainExperience(skMining, 100)
    discard farmer.gainExperience(skFishing, 100)
    discard farmer.gainExperience(skCombat, 100)
    check farmer.foragingXp == 100 and farmer.foragingLevel == 1
    check farmer.miningXp == 100 and farmer.miningLevel == 1
    check farmer.fishingExperience == 100 and farmer.fishingLevel == 1
    check farmer.combatXp == 100 and farmer.combatLevel == 1

suite "professions":
  test "profession ids follow skill * 6 and the level-5 pick":
    check professionName(0) == "Rancher"
    check professionName(19) == "Geologist"
    check professionName(29) == "Desperado"
    check professionChoices(0, 5, false) == (0, 1)
    check professionChoices(0, 10, true) == (2, 3)
    check professionChoices(0, 10, false) == (4, 5)
    check professionChoices(3, 10, true) == (20, 21)
    check professionChoices(4, 10, false) == (28, 29)

  test "choosing assigns a fresh set and applies the health perks":
    var farmer = initGameSave().farmer
    farmer.professions = initHashSet[int]()
    check farmer.chooseProfession(24)        # Fighter: +15 max health
    check farmer.maxHealth == 115
    check not farmer.chooseProfession(24)    # duplicate is a no-op
    check farmer.maxHealth == 115
    check farmer.hasProfession(24)
    check farmer.chooseProfession(27)        # Defender: +25
    check farmer.maxHealth == 140

  test "effects read the ids the game already consumes":
    var farmer = initGameSave().farmer
    farmer.professions = initHashSet[int]()
    check farmer.extraOrePerNode() == 0
    discard farmer.chooseProfession(18)      # Miner
    check farmer.extraOrePerNode() == 1
    discard farmer.chooseProfession(1)       # Tiller
    check farmer.cropValueMultiplier() == 1.10

suite "LevelUpMenu state":
  test "level 5 offers the two base professions":
    var farmer = initGameSave().farmer
    farmer.farmingLevel = 5
    farmer.pendingLevelUps.add (skill: ord(skFarming), level: 5)
    let entry = farmer.takePendingLevelUp()
    var state = beginLevelUp(farmer, entry.skill, entry.level)
    check state.open and state.hasChoice
    check state.left == 0 and state.right == 1
    check state.selectedProfession() == 0
    discard state.handleLevelUp(GameMenuInput(right: true))
    check state.selectedProfession() == 1
    check state.handleLevelUp(GameMenuInput(confirm: true)) == luaChoose
    # A profession choice cannot be dismissed.
    check state.handleLevelUp(GameMenuInput(back: true)) == luaNone

  test "level 10 follows the level-5 pick":
    var farmer = initGameSave().farmer
    farmer.professions = initHashSet[int]()
    farmer.professions.incl 0               # picked Rancher
    let state = beginLevelUp(farmer, ord(skFarming), 10)
    check (state.left, state.right) == (2, 3)

  test "a plain level is an info panel closed with Cross":
    let farmer = initGameSave().farmer
    var state = beginLevelUp(farmer, ord(skMining), 3)
    check state.open and not state.hasChoice
    check state.handleLevelUp(GameMenuInput(confirm: true)) == luaClose

suite "skills in the save":
  const skillsFixture = """<SaveGame><player><name>Wren</name><money>50</money><farmingLevel>2</farmingLevel><foragingLevel>1</foragingLevel><miningLevel>4</miningLevel><fishingLevel>3</fishingLevel><combatLevel>2</combatLevel><luckLevel>1</luckLevel><professions><int>0</int><int>12</int></professions><experiencePoints><int>150</int><int>450</int><int>120</int><int>1300</int><int>300</int><int>0</int></experiencePoints><unknownPlayerField keep="yes">x</unknownPlayerField></player><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""

  test "every experiencePoints index loads into the typed farmer":
    let save = loadSaveXml(skillsFixture)
    check save.state.farmer.farmingXp == 150
    check save.state.farmer.fishingExperience == 450
    check save.state.farmer.foragingXp == 120
    check save.state.farmer.miningXp == 1300
    check save.state.farmer.combatXp == 300
    check save.state.farmer.farmingLevel == 2
    check save.state.farmer.foragingLevel == 1
    check save.state.farmer.miningLevel == 4
    check save.state.farmer.luckLevel == 1
    check save.state.farmer.professions.contains(0)
    check save.state.farmer.professions.contains(12)

  test "an untouched skills save round-trips byte-for-byte":
    let save = loadSaveXml(skillsFixture)
    check save.toXml() == skillsFixture

  test "mutating XP writes only its experiencePoints slot":
    var save = loadSaveXml(skillsFixture)
    discard save.state.farmer.gainExperience(skForaging, 300)
    let written = save.toXml()
    # index 2 becomes 420 (level 2 starts at 380); other slots keep digits.
    check "<int>150</int><int>450</int><int>420</int><int>1300</int>" in written
    check "<foragingLevel>2</foragingLevel>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.foragingXp == 420
    check reloaded.state.farmer.foragingLevel == 2

  test "choosing a profession writes the professions list":
    var save = loadSaveXml(skillsFixture)
    check save.state.farmer.chooseProfession(19)
    let written = save.toXml()
    check "<professions><int>0</int><int>12</int><int>19</int></professions>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.professions.contains(19)
