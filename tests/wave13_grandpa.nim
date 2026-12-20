## Wave 13 lane GRANDPA-PERFECTION: grandpa score/candles, the shrine position,
## the perfection score and its ingredient percentages. Every expected value
## comes from the vanilla formulas (Utility.cs, Farm.cs) and is asserted here
## without needing a device or the full game assets.

import std/[math, sets, strutils, tables, unittest]
import stardew_ps3/sim/[grandpa, items, model, perfection]
import stardew_ps3/save_xml

suite "grandpa score":
  test "empty save scores zero and one candle":
    check grandpaScore(GrandpaInputs()) == 0
    check grandpaCandlesFromScore(0) == 1

  test "money milestones are cumulative with the 1M double point":
    var i = GrandpaInputs()
    i.totalMoneyEarned = 49_999
    check grandpaScore(i) == 0
    i.totalMoneyEarned = 50_000
    check grandpaScore(i) == 1
    i.totalMoneyEarned = 100_000
    check grandpaScore(i) == 2
    i.totalMoneyEarned = 200_000
    check grandpaScore(i) == 3
    i.totalMoneyEarned = 300_000
    check grandpaScore(i) == 4
    i.totalMoneyEarned = 500_000
    check grandpaScore(i) == 5
    i.totalMoneyEarned = 999_999
    check grandpaScore(i) == 5
    i.totalMoneyEarned = 1_000_000
    check grandpaScore(i) == 7

  test "each one-point check mirrors Utility.getGrandpaScore":
    var i = GrandpaInputs()
    i.achievements = toHashSet([5])
    check grandpaScore(i) == 1
    i = GrandpaInputs(hasSkullKey: true)
    check grandpaScore(i) == 1
    i = GrandpaInputs(completedCommunityCenter: true)
    check grandpaScore(i) == 1
    i = GrandpaInputs(communityCenterAccessible: true)
    check grandpaScore(i) == 3   # one shared point plus the extra two
    i = GrandpaInputs(marriedOrRoommates: true, homeUpgradeLevel: 1)
    check grandpaScore(i) == 0
    i = GrandpaInputs(marriedOrRoommates: true, homeUpgradeLevel: 2)
    check grandpaScore(i) == 1
    i = GrandpaInputs(hasRustyKey: true)
    check grandpaScore(i) == 1
    i = GrandpaInputs(achievements: toHashSet([26]))
    check grandpaScore(i) == 1
    i = GrandpaInputs(achievements: toHashSet([34]))
    check grandpaScore(i) == 1
    i = GrandpaInputs(friendsAt1975Plus: 4)
    check grandpaScore(i) == 0
    i = GrandpaInputs(friendsAt1975Plus: 5)
    check grandpaScore(i) == 1
    i = GrandpaInputs(friendsAt1975Plus: 10)
    check grandpaScore(i) == 2
    i = GrandpaInputs(farmerLevel: 14)
    check grandpaScore(i) == 0
    i = GrandpaInputs(farmerLevel: 15)
    check grandpaScore(i) == 1
    i = GrandpaInputs(farmerLevel: 25)
    check grandpaScore(i) == 2
    i = GrandpaInputs(petLoveMessage: true)
    check grandpaScore(i) == 1

  test "the maximum save scores 21":
    let i = GrandpaInputs(
      totalMoneyEarned: 1_000_000,
      achievements: toHashSet([5, 26, 34]),
      hasSkullKey: true,
      communityCenterAccessible: true,
      completedCommunityCenter: true,
      marriedOrRoommates: true,
      homeUpgradeLevel: 2,
      hasRustyKey: true,
      friendsAt1975Plus: 10,
      farmerLevel: 25,
      petLoveMessage: true)
    check grandpaScore(i) == MaxGrandpaScore

  test "candles switch at 4, 8 and 12":
    check grandpaCandlesFromScore(-1) == 1
    check grandpaCandlesFromScore(3) == 1
    check grandpaCandlesFromScore(4) == 2
    check grandpaCandlesFromScore(7) == 2
    check grandpaCandlesFromScore(8) == 3
    check grandpaCandlesFromScore(11) == 3
    check grandpaCandlesFromScore(12) == 4
    check grandpaCandlesFromScore(21) == 4

suite "grandpa shrine":
  test "map property parses, missing or bad input falls back to 8 7":
    check parseGrandpaShrinePosition("") == (x: 8, y: 7)
    check parseGrandpaShrinePosition("14 9") == (x: 14, y: 9)
    check parseGrandpaShrinePosition("  3   5 ") == (x: 3, y: 5)
    check parseGrandpaShrinePosition("3") == (x: 8, y: 7)
    check parseGrandpaShrinePosition("a b") == (x: 8, y: 7)

  test "checkAction covers one tile either side on the shrine row":
    check isGrandpaShrineTile(7, 7, 8, 7)
    check isGrandpaShrineTile(8, 7, 8, 7)
    check isGrandpaShrineTile(9, 7, 8, 7)
    check not isGrandpaShrineTile(6, 7, 8, 7)
    check not isGrandpaShrineTile(10, 7, 8, 7)
    check not isGrandpaShrineTile(8, 8, 8, 7)

suite "perfection ingredients":
  test "isPotentialBasicShipped mirrors Object.cs":
    check isPotentialBasicShipped("433", -999, "Basic")
    check not isPotentialBasicShipped("24", 0, "Basic")
    check not isPotentialBasicShipped("145", -4, "Fish")
    check not isPotentialBasicShipped("80", -2, "Minerals")
    check not isPotentialBasicShipped("194", -7, "Cooking")
    check not isPotentialBasicShipped("24", -8, "Basic")
    check not isPotentialBasicShipped("24", -79, "Basic", excludeFromShippingCollection = true)
    check isPotentialBasicShipped("24", -79, "Basic")

  test "shipped percent counts membership of the potential set":
    let shipped = toHashSet(["24", "188", "433"])
    check shippedPercent(shipped, ["24", "188", "190", "433"]) == 0.75
    check shippedPercent(shipped, []) == 0.0
    check shippedPercent(toHashSet(["24"]), ["24"]) == 1.0

  test "recipe, fish and friendship percentages share the ratio shape":
    check recipePercent(2, 4) == 0.5
    check recipePercent(0, 0) == 0.0
    check fishCaughtPercent(72, 72) == 1.0
    check fishCaughtPercent(9, 72) == 0.125
    check maxedFriendshipPercent(5, 10) == 0.5

  test "obelisk types add one per built type":
    check obeliskTypesBuilt(false, false, false, false) == 0
    check obeliskTypesBuilt(true, false, true, false) == 2
    check obeliskTypesBuilt(true, true, true, true) == 4

  test "stardrop count and completion":
    var sources: set[StardropSource] = {}
    check numStardropsFound(sources) == 0
    check not foundAllStardrops(sources)
    for source in [ssFair, ssFish, ssMines, ssSewer, ssMuseum, ssSpouse]:
      sources.incl source
    check numStardropsFound(sources) == 6
    check not foundAllStardrops(sources)
    sources.incl ssStatue
    check numStardropsFound(sources) == 7
    check foundAllStardrops(sources)
    # gotMaxStamina short-circuits the mail checks (Utility.cs:6055-6058).
    check foundAllStardrops({}, gotMaxStamina = true)

suite "percentGameComplete":
  test "nothing done scores zero":
    check percentGameComplete(PerfectionInputs()) == 0.0

  test "every requirement scores exactly one":
    let i = PerfectionInputs(
      shippedPercent: 1.0,
      obeliskTypesBuilt: 4,
      hasGoldClock: true,
      completedAllMonsterSlayerQuests: true,
      maxedFriendshipPercent: 1.0,
      farmerLevel: 25,
      foundAllStardrops: true,
      cookedRecipesPercent: 1.0,
      craftedRecipesPercent: 1.0,
      fishCaughtPercent: 1.0,
      goldenWalnutsFound: 130)
    check abs(percentGameComplete(i) - 1.0) < 1e-9

  test "shipped items are worth 15 of the 100 points":
    let i = PerfectionInputs(shippedPercent: 1.0)
    check abs(percentGameComplete(i) - 15.0 / 100.0) < 1e-9

  test "golden walnuts clamp at 130":
    let at130 = percentGameComplete(PerfectionInputs(goldenWalnutsFound: 130))
    let over = percentGameComplete(PerfectionInputs(goldenWalnutsFound: 500))
    check abs(at130 - 5.0 / 100.0) < 1e-9
    check at130 == over

  test "level is capped at 25 and obelisks at 4":
    let a = percentGameComplete(PerfectionInputs(farmerLevel: 25))
    let b = percentGameComplete(PerfectionInputs(farmerLevel: 40))
    check a == b
    let c = percentGameComplete(PerfectionInputs(obeliskTypesBuilt: 4))
    let d = percentGameComplete(PerfectionInputs(obeliskTypesBuilt: 9))
    check c == d

const grandpaFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>5000</money><basicShipped><item><key><string>24</string></key><value><int>3</int></value></item><item><key><string>92</string></key><value><int>1</int></value></item></basicShipped><recipesCooked><item><key><string>200</string></key><value><int>2</int></value></item></recipesCooked><craftingRecipes><item><key><string>Chest</string></key><value><int>4</int></value></item><item><key><string>Torch</string></key><value><int>0</int></value></item></craftingRecipes><hasCompletedAllMonsterSlayerQuests>true</hasCompletedAllMonsterSlayerQuests><unknownPlayerField keep="yes">x</unknownPlayerField></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><grandpaScore>2</grandpaScore><hasSeenGrandpaNote>true</hasSeenGrandpaNote><unknownFarmField keep="yes">y</unknownFarmField></GameLocation></locations><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame><unknownSaveField attr="keep"><child /></unknownSaveField></SaveGame>"""

suite "grandpa and perfection save fields":
  test "typed fields load without disturbing the DOM":
    let save = loadSaveXml(grandpaFixture)
    check save.state.farm.grandpaScore == 2
    check save.state.farm.hasSeenGrandpaNote
    check save.state.farmer.basicShipped == toHashSet(["24", "92"])
    check save.state.farmer.recipesCooked == toHashSet(["200"])
    # Only a times-crafted count > 0 marks the recipe as crafted.
    check save.state.farmer.craftedRecipes == toHashSet(["Chest"])
    check save.state.farmer.hasCompletedAllMonsterSlayerQuests

  test "an untouched save still round-trips byte-for-byte":
    let save = loadSaveXml(grandpaFixture)
    check save.toXml() == grandpaFixture

  test "shrine changes rewrite only the owned nodes":
    var save = loadSaveXml(grandpaFixture)
    save.state.farm.grandpaScore = 4
    save.state.farm.hasSeenGrandpaNote = false
    save.state.farmer.basicShipped.incl "188"
    let written = save.toXml()
    check "<grandpaScore>4</grandpaScore>" in written
    check "<hasSeenGrandpaNote>false</hasSeenGrandpaNote>" in written
    check "<string>188</string>" in written
    # Existing shipped counts and every unknown node are preserved verbatim.
    check "<key><string>24</string></key><value><int>3</int></value>" in written
    check "<unknownPlayerField keep=\"yes\">x</unknownPlayerField>" in written
    check "<unknownFarmField keep=\"yes\">y</unknownFarmField>" in written
    check "<unknownSaveField attr=\"keep\"><child /></unknownSaveField>" in written

  test "shipping a new object records it in basicShipped":
    var save = loadSaveXml(grandpaFixture)
    save.state.shippingBin.add initItemStack("Object", "188", 1)
    discard save.state.sellShippingBin()
    check "188" in save.state.farmer.basicShipped
    check "<string>188</string>" in save.toXml()
