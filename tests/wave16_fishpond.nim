## Wave 16: Fish Pond.
##
## Anchors: StardewValley.Buildings/FishPond.cs (occupancy, population gates,
## day pass, catch, needs), StardewValley.Menus/PondQueryMenu.cs (what the
## menu shows) and FishingRod.cs:806-810 (a pond bites in 1000 ms).
##
## Data/FishPondData is content, so the mechanics are tested with explicit
## PondData rows; nothing here claims to be a vanilla table.

import std/[options, strutils, tables, unittest]
import stardew_ps3/[save_xml]
import stardew_ps3/sim/[fish_pond, items, model, rng]
import stardew_ps3/ui/pond_query

proc pondRow(produce = 0.15, maxProduce = 0.95, spawnTime = -1,
         maxPopulation = -1): PondData =
  PondData(maxPopulation: maxPopulation, spawnTime: spawnTime,
           baseMinProduceChance: produce, baseMaxProduceChance: maxProduce)

proc ctx(days = 10'u32, uid = 12345'u64, x = 4, y = 6): PondContext =
  PondContext(daysPlayed: days, uniqueIdForThisGame: uid, tileX: x, tileY: y)

suite "wave16 fish pond: occupancy and gates":
  test "spawn time follows the fish price thresholds (FishPond.cs:189-215)":
    check spawnTimeForPrice(30) == 1
    check spawnTimeForPrice(31) == 2
    check spawnTimeForPrice(80) == 2
    check spawnTimeForPrice(81) == 3
    check spawnTimeForPrice(120) == 3
    check spawnTimeForPrice(121) == 4
    check spawnTimeForPrice(250) == 4
    check spawnTimeForPrice(251) == 5

  test "first fish sets the species and the gate-less cap is 10":
    var state = PondState()
    let data = pondRow()
    state.updateMaximumOccupancy(data)
    check state.maxOccupants == 10
    check state.addFish("145", data)
    check state.fishType == "145"
    check state.fishCount == 1
    check state.maxOccupants == 10

  test "population gates cap the pond until unlocked":
    var gates = initTable[int, seq[string]]()
    gates[3] = @["390 1"]
    gates[5] = @["390 2"]
    let data = PondData(maxPopulation: -1, spawnTime: 1,
                        baseMinProduceChance: 0.15,
                        baseMaxProduceChance: 0.95,
                        populationGates: gates)
    var state = PondState(lastUnlockedPopulationGate: 0)
    state.updateMaximumOccupancy(data)
    check state.maxOccupants == 2   # gate at 3 stops growth
    state.lastUnlockedPopulationGate = 3
    state.updateMaximumOccupancy(data)
    check state.maxOccupants == 4   # gate at 5 stops growth
    state.lastUnlockedPopulationGate = 5
    state.updateMaximumOccupancy(data)
    check state.maxOccupants == 10

  test "MaxPopulation from data wins":
    var state = PondState()
    state.updateMaximumOccupancy(pondRow(0.15, 0.95, -1, 6))
    check state.maxOccupants == 6

  test "catchFish returns the species and decrements":
    var state = PondState(fishType: "145", fishCount: 2, maxOccupants: 10)
    check state.catchFish() == some("145")
    check state.fishCount == 1
    check state.catchFish() == some("145")
    check state.catchFish().isNone
    check not state.canPondBeFished

suite "wave16 fish pond: day pass":
  test "spawn after SpawnTime when there is room and no gate":
    var state = PondState(fishType: "145", fishCount: 1, maxOccupants: 10,
                          daysSinceSpawn: 0)
    let data = pondRow(0.0, 0.0, 1)
    let events = state.dayUpdate(data, ctx(), fishPrice = 50)
    check events.spawnedFish
    check state.fishCount == 2
    check state.daysSinceSpawn == 0

  test "no spawn while the pond is full":
    var state = PondState(fishType: "145", fishCount: 4, maxOccupants: 4,
                          daysSinceSpawn: 5)
    let data = pondRow(0.0, 0.0, 1)
    let events = state.dayUpdate(data, ctx(), fishPrice = 50)
    check not events.spawnedFish
    check state.fishCount == 4

  test "a population gate creates a request at the cap":
    var gates = initTable[int, seq[string]]()
    gates[2] = @["390 2"]
    let data = PondData(maxPopulation: -1, spawnTime: 1,
                        baseMinProduceChance: 0.0,
                        baseMaxProduceChance: 0.0,
                        populationGates: gates)
    var state = PondState(fishType: "145", fishCount: 1, maxOccupants: 1,
                          daysSinceSpawn: 1)
    let events = state.dayUpdate(data, ctx(), fishPrice = 50)
    check events.questCreated
    check state.neededItemId == "390"
    check state.neededItemCount == 2
    check state.hasUnresolvedNeeds(data, ctx())

  test "produce chance always passes at 1.0 and fills output":
    var data = pondRow(1.0, 1.0, 5)
    data.producedItems = @[PondReward(itemId: "346", requiredPopulation: 1,
                                      chance: 1.0, precedence: 0)]
    var state = PondState(fishType: "145", fishCount: 3, maxOccupants: 10)
    let events = state.dayUpdate(data, ctx(), fishPrice = 50)
    check events.producedOutput
    check state.outputItemId == "346"
    check state.outputItemCount == 1

  test "higher-precedence reward wins":
    var rng = initCompatRandom(7)
    var data = pondRow()
    data.producedItems = @[
      PondReward(itemId: "346", requiredPopulation: 1, chance: 1.0,
                 precedence: 5),
      PondReward(itemId: "347", requiredPopulation: 1, chance: 1.0,
                 precedence: 1)]
    let produced = rng.getFishProduce(data, 5, "145")
    check produced.isSome
    # Vanilla keeps the LAST matching reward whose precedence is lower
    # (FishPond.cs:255), so 347 (precedence 1) replaces 346 (5).
    check produced.get.itemId == "347"

  test "golden animal cracker doubles the output":
    var rng = initCompatRandom(7)
    var data = pondRow()
    data.producedItems = @[PondReward(itemId: "346", requiredPopulation: 1,
                                      chance: 1.0, precedence: 0)]
    let plain = rng.getFishProduce(data, 5, "145")
    var rng2 = initCompatRandom(7)
    let golden = rng2.getFishProduce(data, 5, "145", true)
    check plain.get.stack == 1
    check golden.get.stack == 2

  test "harvest clears the output and grants vanilla XP":
    var state = PondState(outputItemId: "346", outputItemCount: 3)
    let item = state.harvestOutput()
    check item.isSome
    check item.get.itemId == "346"
    check item.get.stack == 3
    check state.outputItemId.len == 0
    check state.harvestOutput().isNone
    check harvestExperience(100) == 14   # 10 + int(100 * 0.04)

  test "quest XP is SpawnTime * 5 + 20":
    check questExperience(pondRow(0.15, 0.95, 4), 10) == 40
    check questExperience(pondRow(0.15, 0.95, -1), 100) == 35  # price 100 -> 3

suite "wave16 fish pond: feeding and resolution":
  test "feed only the needed item, then unlock the next gate":
    var gates = initTable[int, seq[string]]()
    gates[2] = @["390 2"]
    let data = PondData(spawnTime: 1, baseMinProduceChance: 0.0,
                        baseMaxProduceChance: 0.0,
                        populationGates: gates)
    var state = PondState(fishType: "145", fishCount: 1, maxOccupants: 1,
                          neededItemId: "390", neededItemCount: 2)
    check state.feedNeededItem(data, ctx(), "346", seed = 1) == pfrNone
    check state.feedNeededItem(data, ctx(), "390", seed = 1) == pfrProgress
    check state.neededItemCount == 1
    check state.feedNeededItem(data, ctx(), "390", seed = 1) == pfrResolved
    check state.hasCompletedRequest
    check state.lastUnlockedPopulationGate == 2
    check state.maxOccupants == 10
    check state.neededItemCount == -1

  test "the next day clears a completed request":
    var state = PondState(fishType: "145", fishCount: 1, maxOccupants: 10,
                          hasCompletedRequest: true, neededItemId: "390",
                          neededItemCount: -1)
    discard state.dayUpdate(pondRow(0.0, 0.0, 5),
                            ctx(), fishPrice = 50)
    check not state.hasCompletedRequest
    check state.neededItemId.len == 0

  test "clearPond drops the species and every counter":
    var state = PondState(fishType: "145", fishCount: 5, maxOccupants: 10,
                          lastUnlockedPopulationGate: 4, neededItemId: "390",
                          neededItemCount: 2, outputItemId: "346",
                          outputItemCount: 1, goldenAnimalCracker: true)
    state.clearPond(seed = 99)
    check state.fishCount == 0
    check state.fishType.len == 0
    check state.lastUnlockedPopulationGate == 0
    check state.neededItemId.len == 0
    check state.outputItemId.len == 0
    check not state.goldenAnimalCracker
    check state.seedOffset == 99

  test "water color picks the first matching rule":
    let data = PondData(waterColors: @[
      PondWaterColor(minPopulation: 5, color: "0,0,255,255"),
      PondWaterColor(minPopulation: 1, color: "0,255,0,255")])
    var state = PondState(fishCount: 3)
    check waterColorFor(data, state) == "0,255,0,255"
    state.fishCount = 7
    check waterColorFor(data, state) == "0,0,255,255"
    state.fishCount = 0
    check waterColorFor(data, state).len == 0

  test "netting style follows the placement formula":
    check nettingStyleFor(9, 6) == 2   # (3 + 2) % 3
    check nettingStyleFor(0, 0) == 0

const pondSave = """<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>100</money></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><buildings><Building><id>pond-guid</id><buildingType>Fish Pond</buildingType><tileX>4</tileX><tileY>6</tileY><tilesWide>5</tilesWide><tilesHigh>5</tilesHigh><maxOccupants>5</maxOccupants><currentOccupants>3</currentOccupants><daysOfConstructionLeft>0</daysOfConstructionLeft><fishType>145</fishType><lastUnlockedPopulationGate>1</lastUnlockedPopulationGate><hasCompletedRequest>false</hasCompletedRequest><goldenAnimalCracker>true</goldenAnimalCracker><neededItem><Object><itemId>390</itemId><stack>1</stack><unknownNeededField keep="yes">n</unknownNeededField></Object></neededItem><neededItemCount>2</neededItemCount><daysSinceSpawn>1</daysSinceSpawn><nettingStyle>2</nettingStyle><seedOffset>123</seedOffset><hasSpawnedFish>false</hasSpawnedFish><output><Object><itemId>812</itemId><stack>2</stack><unknownOutputField keep="yes">o</unknownOutputField></Object></output><unknownBuildingField keep="yes">y</unknownBuildingField></Building></buildings></GameLocation></locations></SaveGame>"""

suite "wave16 fish pond: save round-trip":
  test "an untouched pond save round-trips byte-for-byte":
    let save = loadSaveXml(pondSave)
    check save.state.buildings.len == 1
    let building = save.state.buildings[0]
    check building.buildingType == "Fish Pond"
    check building.pondFishType == "145"
    check building.currentOccupants == 3
    check building.maxOccupants == 5
    check building.pondLastUnlockedPopulationGate == 1
    check building.pondGoldenAnimalCracker
    check building.pondNeededItemId == "390"
    check building.pondNeededItemCount == 2
    check building.pondOutputItemId == "812"
    check building.pondOutputItemCount == 2
    check save.toXml() == pondSave

  test "typed pond edits sync and reload, unknown nodes survive":
    var save = loadSaveXml(pondSave)
    var pond = save.state.buildings[0].toPondState()
    pond.fishType = "132"
    pond.fishCount = 4
    pond.maxOccupants = 10
    pond.lastUnlockedPopulationGate = 9
    pond.hasCompletedRequest = true
    pond.neededItemId = "346"
    pond.neededItemCount = 5
    pond.daysSinceSpawn = 3
    pond.nettingStyle = 0
    pond.seedOffset = 456
    pond.hasSpawnedFish = true
    pond.outputItemId = "347"
    pond.outputItemCount = 4
    save.state.buildings[0].applyPondState(pond)
    let xml = save.toXml()
    check "unknownBuildingField" in xml
    check "unknownNeededField" in xml
    check "unknownOutputField" in xml
    let reloaded = loadSaveXml(xml)
    let b = reloaded.state.buildings[0]
    check b.pondFishType == "132"
    check b.currentOccupants == 4
    check b.maxOccupants == 10
    check b.pondLastUnlockedPopulationGate == 9
    check b.pondHasCompletedRequest
    check b.pondNeededItemId == "346"
    check b.pondNeededItemCount == 5
    check b.pondDaysSinceSpawn == 3
    check b.pondSeedOffset == 456
    check b.pondHasSpawnedFish
    check b.pondOutputItemId == "347"
    check b.pondOutputItemCount == 4
    let again = reloaded.state.buildings[0].toPondState()
    check again.fishCount == 4
    check again.fishType == "132"

  test "a pond with no item nodes gains them only when the sim sets one":
    var save = loadSaveXml(pondSave)
    var building = save.state.buildings[0]
    building.pondOutputItemId = ""
    building.pondOutputItemCount = 0
    building.pondNeededItemId = ""
    building.pondNeededItemCount = 0
    save.state.buildings[0] = building
    let xml = save.toXml()
    # The existing holders stay (the DOM is preserved), now with empty ids.
    let reloaded = loadSaveXml(xml)
    check reloaded.state.buildings[0].pondOutputItemId.len == 0
    check reloaded.state.buildings[0].pondNeededItemId.len == 0

suite "wave16 fish pond: PondQueryMenu state":
  test "the options are OK / Empty Pond / Change Netting":
    let model = openPondQuery(2, 0)
    check model.open
    check model.pondIndex == 2
    check model.pondQueryOptions == @["OK", "Empty Pond", "Change Netting"]

  test "navigation wraps and asking to empty switches to Yes/No":
    var model = openPondQuery(0, 0)
    model.pondQueryMove(-1)
    check model.selected == PondNetting
    model.pondQueryMove(1)
    check model.selected == PondOk
    model.pondQueryMove(1)
    check model.selected == PondEmpty
    check model.pondQueryActivate(confirm = true, cancel = false) == pqaNone
    check model.confirmingEmpty
    check model.selected == PondNo
    check model.pondQueryOptions == @["Yes", "No"]

  test "confirming Yes empties and closes; No returns to the menu":
    var model = openPondQuery(0, 0)
    model.requestEmptyPond()
    check model.pondQueryActivate(confirm = true, cancel = false) ==
      pqaCancelEmpty
    check not model.confirmingEmpty
    check model.open
    model.requestEmptyPond()
    model.selected = PondYes
    check model.pondQueryActivate(confirm = true, cancel = false) == pqaEmpty
    check not model.open

  test "change netting cycles through the four styles":
    var model = openPondQuery(0, 3)
    model.selected = PondNetting
    check model.pondQueryActivate(confirm = true, cancel = false) ==
      pqaCycleNetting
    check model.nettingStyle == 0

  test "cancel closes the menu":
    var model = openPondQuery(0, 0)
    check model.pondQueryActivate(confirm = false, cancel = true) == pqaClose
    check not model.open

  test "status lines cover empty, population, output and needs":
    var data = defaultPondData()
    data.spawnTime = 3
    check pondStatusLines(PondState(), data) == @["The pond is empty."]
    var state = PondState(fishType: "145", fishCount: 3, maxOccupants: 5,
                          outputItemId: "346", outputItemCount: 2,
                          neededItemId: "390", neededItemCount: 4,
                          daysSinceSpawn: 1)
    let lines = pondStatusLines(state, data, "Sunfish", 50)
    check lines[0] == "Sunfish  3/5"
    check "Ready: 346 x2" in lines
    check "Needed: 390 x4" in lines
    check "Growing: 1/3 days" in lines
