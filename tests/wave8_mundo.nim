## Wave 8 lane MUNDO: Data/Locations (fish/forage spawns), Data/WildTrees
## (tree growth/chop/tap rules) and Data/FloorsAndPaths.
##
## Anchors: StardewValley/GameLocation.cs (fish :13924-14060, forage
## :15162-15225), StardewValley.TerrainFeatures/Tree.cs (:892-995, :1347-1435),
## StardewValley/Utility.cs (:2594-2601, :2630-2633) and the GameData POCOs.

import std/[json, options, tables, unittest]
import stardew_ps3/content/world_data
import stardew_ps3/sim/[calendar, fishing, forage, rng, tappers,
                      terrain_features]

const locationFixture = """
{
  "Default": {
    "Fish": [
      { "Id": "(O)168", "ItemId": "(O)168", "Chance": 1.0, "Precedence": 1000 }
    ],
    "Forage": []
  },
  "Forest": {
    "MinDailyForageSpawn": 2,
    "MaxDailyForageSpawn": 3,
    "MaxSpawnedForageAtOnce": 5,
    "ChanceForClay": 0.05,
    "Fish": [
      { "Id": "(O)145", "ItemId": "(O)145", "Chance": 1.0, "Season": 0,
        "Precedence": 0, "Condition": "LOCATION_SEASON Here spring summer",
        "SpecificBaitMultiplier": 1.66,
        "BobberPosition": { "X": 51, "Y": 100, "Width": 15, "Height": 255 } },
      { "Id": "(O)143", "ItemId": "(O)143", "Chance": 0.5, "Precedence": -10,
        "MinFishingLevel": 6, "MinDistanceFromShore": 3 }
    ],
    "Forage": [
      { "Id": "Oak", "ItemId": "(O)16", "Chance": 0.9 },
      { "Id": "SummerSpice", "ItemId": "(O)396", "Chance": 0.6,
        "Season": 1, "Condition": "DAY_OF_MONTH 11 12" }
    ],
    "ArtifactSpots": [
      { "Id": "common", "ItemId": "(O)535", "Chance": 1.0,
        "Precedence": 100 },
      { "Id": "priority", "ItemId": "(O)114", "Chance": 1.0,
        "Precedence": -100 }
    ]
  }
}
"""

const treeFixture = """
{
  "1": {
    "SeedItemId": "(O)309", "GrowthChance": 0.2,
    "FertilizedGrowthChance": 1.0, "SeedSpreadChance": 0.15,
    "SeedOnShakeChance": 0.05, "SeedOnChopChance": 0.75,
    "DropWoodOnChop": true, "DropHardwoodOnLumberChop": true,
    "GrowsMoss": true,
    "ChopItems": [
      { "Id": "(O)92", "ItemId": "(O)92", "ForStump": true, "Chance": 1,
        "MinStack": 1, "MaxStack": -1 }
    ],
    "TapItems": [
      { "Id": "Default", "ItemId": "(O)725", "DaysUntilReady": 7, "Chance": 1 }
    ]
  },
  "7": {
    "SeedItemId": "(O)891", "GrowthChance": 0.2, "IsStumpDuringWinter": true,
    "TapItems": [
      { "Id": "Initial_Fall", "ItemId": "(O)420", "DaysUntilReady": 1,
        "Season": 2, "Chance": 1,
        "PreviousItemId": [ "" ] },
      { "Id": "Initial_NotFall", "ItemId": "(O)404", "DaysUntilReady": 2,
        "Condition": "!LOCATION_SEASON Target Winter", "Chance": 1,
        "DaysUntilReadyModifiers": [
          { "Id": "Fall", "Condition": "LOCATION_SEASON Target Fall",
            "Modification": 4, "Amount": 1 }
        ] }
    ]
  }
}
"""

const floorFixture = """
{
  "0": { "Id": "0", "ItemId": "328", "Texture": "Maps\\springobjects",
         "Corner": { "X": 0, "Y": 0 }, "FarmSpeedBuff": -1,
         "FootstepSound": "woodyStep", "PlacementSound": "axchop",
         "RemovalDebrisType": 12 },
  "1": { "Id": "1", "ItemId": "329", "Texture": "Maps\\springobjects",
         "Corner": { "X": 64, "Y": 0 }, "FarmSpeedBuff": 0.1,
         "FootstepSound": "stoneStep", "PlacementSound": "hammer",
         "RemovalDebrisType": 14 }
}
"""

proc tableOf(entries: openArray[FishEntry]): FishTable =
  result = initTable[string, FishEntry]()
  for entry in entries:
    result[entry.itemId] = entry

let sunfish = FishEntry(itemId: "145", name: "Sunfish", difficulty: 30,
                       behavior: fbMixed, minSize: 5, maxSize: 15,
                       timeSpans: "600 1900", weather: "sunny", minLevel: 0)
let catfish = FishEntry(itemId: "143", name: "Catfish", difficulty: 75,
                       behavior: fbMixed, minSize: 12, maxSize: 72,
                       timeSpans: "600 2400", weather: "both", minLevel: 0)
let trash = FishEntry(itemId: "168", name: "Trash", difficulty: 0,
                      behavior: fbMixed, minSize: 1, maxSize: 10)

suite "wave8 mundo: Data/Locations loader":
  let data = parseLocationsJson(parseJson(locationFixture))

  test "fish rows keep chance, season, rectangle and condition":
    check data.hasKey("Forest")
    let fish = data["Forest"].fish
    check fish.len == 2
    check fish[0].itemId == "(O)145"
    check fish[0].season == 0
    check fish[0].bobberX == 51 and fish[0].bobberW == 15
    check fish[0].bobberH == 255
    check fish[0].condition == "LOCATION_SEASON Here spring summer"
    check abs(fish[0].specificBaitMultiplier - 1.66) < 1e-9
    check fish[0].canBeInherited        # default true
    check fish[1].precedence == -10
    check fish[1].minFishingLevel == 6
    check fish[1].minDistanceFromShore == 3
    check fish[1].maxDistanceFromShore == -1   # default: no maximum

  test "forage rows keep season, condition and chance":
    let forage = data["Forest"].forage
    check forage.len == 2
    check forage[0].itemId == "(O)16"
    check forage[0].season == -1
    check abs(forage[1].chance - 0.6) < 1e-9
    check forage[1].season == 1
    check forage[1].condition == "DAY_OF_MONTH 11 12"

  test "location counters fall back to LocationData defaults":
    check data["Forest"].minDailyForageSpawn == 2
    check data["Forest"].maxSpawnedForageAtOnce == 5
    check abs(data["Forest"].chanceForClay - 0.05) < 1e-9
    check data.locationDataFor("Nowhere").minDailyWeeds == 2
    check data.locationDataFor("Nowhere").maxSpawnedForageAtOnce == 6

  test "spawn lists are Default followed by the location":
    let spawns = data.fishSpawnsFor("Forest")
    check spawns.len == 3
    check spawns[0].itemId == "(O)168"
    check spawns[1].itemId == "(O)145"
    check data.forageSpawnsFor("Forest").len == 2

  test "artifact rows keep precedence and continue-on-drop":
    let artifacts = data.artifactSpawnsFor("Forest")
    check artifacts.len == 2
    check artifacts[0].itemId == "(O)535"
    check artifacts[1].precedence == -100
    var rng = initCompatRandom(5)
    # Stable OrderBy(Precedence): the -100 row is tried first and, since
    # ContinueOnDrop is false, stops the loop.
    let dug = digArtifactSpot(artifacts, rng)
    check dug == @["(O)114"]

suite "wave8 mundo: Data/Locations fish selection":
  let rules = @[
    FishSpawnRule(id: "spring", itemId: "(O)145", chance: 1.0, season: 0,
                  precedence: 0, specificBaitMultiplier: 1.66),
    FishSpawnRule(id: "any", itemId: "(O)143", chance: 1.0, season: -1,
                  precedence: 10)]

  test "a season mismatch is skipped and the next row wins":
    var rng = initCompatRandom(1)
    let ctx = FishSpawnContext(season: Summer, timeOfDay: 1200,
                               dayOfMonth: 5, fishingLevel: 0)
    let caught = chooseFishFromSpawns(tableOf([sunfish, catfish]), rules,
                                      rng, ctx)
    check caught.isSome
    check caught.get.itemId == "143"

  test "matching season returns the sunfish at noon, dry":
    var rng = initCompatRandom(2)
    let ctx = FishSpawnContext(season: Spring, timeOfDay: 1200,
                               dayOfMonth: 5, fishingLevel: 0)
    let caught = chooseFishFromSpawns(tableOf([sunfish, catfish]), rules,
                                      rng, ctx)
    check caught.isSome
    check caught.get.itemId == "145"

  test "rain blocks a sunny-only Data/Fish row":
    var rng = initCompatRandom(2)
    let ctx = FishSpawnContext(season: Spring, timeOfDay: 1200,
                               dayOfMonth: 5, fishingLevel: 0, raining: true)
    # Sunfish is sunny-only, Catfish is rainy but has no season restriction,
    # so the season-0 row is dropped and the any-season row catches.
    let caught = chooseFishFromSpawns(tableOf([sunfish, catfish]), rules,
                                      rng, ctx)
    check caught.isSome
    check caught.get.itemId == "143"

  test "min level and water depth gate a row":
    var rng = initCompatRandom(3)
    let row = @[FishSpawnRule(id: "deep", itemId: "(O)143", chance: 1.0,
                              minFishingLevel: 6, minDistanceFromShore: 3,
                              maxDistanceFromShore: -1)]
    let shallow = FishSpawnContext(season: Spring, timeOfDay: 1200,
                                   dayOfMonth: 5, fishingLevel: 6,
                                   waterDepth: 2)
    check chooseFishFromSpawns(tableOf([catfish]), row, rng, shallow).isNone
    var rng2 = initCompatRandom(3)
    let deep = FishSpawnContext(season: Spring, timeOfDay: 1200,
                                dayOfMonth: 5, fishingLevel: 6,
                                waterDepth: 3)
    check chooseFishFromSpawns(tableOf([catfish]), row, rng2, deep).isSome

  test "a failed spawn falls back to the tutorial Sunfish":
    var rng = initCompatRandom(4)
    let never = @[FishSpawnRule(id: "none", itemId: "(O)145", chance: 0.0)]
    let ctx = FishSpawnContext(season: Spring, timeOfDay: 1200,
                               dayOfMonth: 5, fishingLevel: 0,
                               tutorialCatch: true)
    let caught = chooseFishFromSpawns(tableOf([sunfish]), never, rng, ctx)
    check caught.isSome
    check caught.get.itemId == "145"

  test "specific bait multiplies the chance":
    let rule = FishSpawnRule(chance: 0.2, specificBaitMultiplier: 2.0,
                             specificBaitBuff: 0.1)
    let plain = FishSpawnContext()
    check abs(spawnChance(rule, plain) - 0.2) < 1e-9
    var targeted = FishSpawnContext(targetBaitItemId: "(O)145")
    var r = rule
    r.itemId = "(O)145"
    check abs(spawnChance(r, targeted) - 0.5) < 1e-9

  test "the query subset handles seasons, time, day and negation":
    let ctx = FishSpawnContext(season: Fall, timeOfDay: 1200, dayOfMonth: 12)
    check queryPasses("", ctx)
    check queryPasses("LOCATION_SEASON Here fall", ctx)
    check not queryPasses("LOCATION_SEASON Here spring", ctx)
    check queryPasses("TIME 600 1800", ctx)
    check not queryPasses("TIME 1800 2600", ctx)
    check queryPasses("DAY_OF_MONTH 11 12", ctx)
    check queryPasses("!LOCATION_SEASON Here spring", ctx)
    check not queryPasses("!LOCATION_SEASON Here fall", ctx)
    check queryPasses("SEASON_DAY fall 12", ctx)

suite "wave8 mundo: location forage":
  let rules = @[
    ForageSpawnRule(id: "oak", itemId: "16", chance: 1.0),
    ForageSpawnRule(id: "summer", itemId: "396", chance: 1.0, season: 1)]

  test "Next(min,max+1) attempts, capped by MaxSpawnedForageAtOnce":
    var rng = initCompatRandom(12)
    var spawned: seq[ForageState]
    let count = spawnLocationForage(spawned, rules, Spring, 20, 20,
                                    maxSpawnedAtOnce = 5,
                                    minDaily = 3, maxDaily = 3,
                                    existingOnMap = 0,
                                    canPlace = proc(x, y: int): bool = true,
                                    rng = rng)
    check count == 3
    check spawned.len == 3

  test "the cap subtracts what is already on the map":
    var rng = initCompatRandom(12)
    var spawned: seq[ForageState]
    let count = spawnLocationForage(spawned, rules, Spring, 20, 20,
                                    maxSpawnedAtOnce = 5,
                                    minDaily = 3, maxDaily = 3,
                                    existingOnMap = 4,
                                    canPlace = proc(x, y: int): bool = true,
                                    rng = rng)
    check count == 1

  test "a full map spawns nothing":
    var rng = initCompatRandom(12)
    var spawned: seq[ForageState]
    check spawnLocationForage(spawned, rules, Spring, 20, 20, 5, 3, 3, 5,
                              proc(x, y: int): bool = true, rng) == 0

  test "season filters the eligible list":
    var rng = initCompatRandom(13)
    var spawned: seq[ForageState]
    discard spawnLocationForage(spawned, rules, Spring, 20, 20, 10, 4, 4, 0,
                                proc(x, y: int): bool = true, rng)
    for entry in spawned:
      check entry.itemId == "16"

  test "no placeable tile means no spawn":
    var rng = initCompatRandom(14)
    var spawned: seq[ForageState]
    check spawnLocationForage(spawned, rules, Spring, 20, 20, 10, 4, 4, 0,
                              proc(x, y: int): bool = false, rng) == 0

suite "wave8 mundo: Data/WildTrees":
  let trees = parseWildTreesJson(parseJson(treeFixture))

  test "rows keep growth, stump and tap fields":
    let oak = trees["1"]
    check abs(oak.growthChance - 0.2) < 1e-9
    check abs(oak.seedSpreadChance - 0.15) < 1e-9
    check oak.dropWoodOnChop
    check oak.growsMoss
    check oak.chopItems.len == 1
    check oak.chopItems[0].forStump
    check oak.tapItems.len == 1
    check oak.tapItems[0].daysUntilReady == 7
    check trees["7"].isStumpDuringWinter

  test "a missing type gets WildTreeData's defaults":
    let unknown = trees.wildTreeData("99")
    check abs(unknown.growthChance - 0.2) < 1e-9
    check abs(unknown.fertilizedGrowthChance - 1.0) < 1e-9
    check unknown.dropWoodOnChop

  test "treeDayUpdate honors the row's GrowthChance":
    var never = TreeState(tileX: 0, tileY: 0, growthStage: 1, treeType: "1",
                          health: 10)
    var rng = initCompatRandom(1)
    var data = defaultWildTreeData("1")
    data.growthChance = 0.0
    for _ in 0 ..< 20:
      never.treeDayUpdate(rng, Spring, data = data)
    check never.growthStage == 1
    var always = TreeState(tileX: 0, tileY: 0, growthStage: 1, treeType: "1",
                           health: 10)
    data.growthChance = 1.0
    for _ in 0 ..< 4:
      always.treeDayUpdate(rng, Spring, data = data)
    check always.growthStage == 5

  test "IsStumpDuringWinter stumps the tree and spring restores it":
    var mushroom = TreeState(tileX: 1, tileY: 1, growthStage: 5,
                             treeType: "7", health: 10)
    var rng = initCompatRandom(2)
    mushroom.treeDayUpdate(rng, Winter, data = trees["7"])
    check mushroom.stump
    mushroom.treeDayUpdate(rng, Spring, data = trees["7"])
    check not mushroom.stump
    check mushroom.health == 10

  test "chopping a tapped tree is refused":
    var tree = TreeState(tileX: 1, tileY: 1, growthStage: 5, treeType: "1",
                         health: 10, tapped: true)
    let chop = tree.treeChop(4, 1, 7, data = trees["1"])
    check not chop.acted

  test "ChopItems add their drop on the stump":
    var tree = TreeState(tileX: 2, tileY: 3, growthStage: 5, treeType: "1",
                         health: 5, stump: true)
    let chop = tree.treeChop(4, 1, 7, data = trees["1"])
    check chop.destroyed
    var sap = 0
    for drop in chop.drops:
      if drop.itemId == "92" or drop.itemId == "(O)92": sap += drop.count
    check sap >= 1

  test "a forager can get the tree's seed on chop":
    var found = false
    for seed in 0'u64 ..< 100'u64:
      var tree = TreeState(tileX: 4, tileY: 4, growthStage: 5, treeType: "1",
                           health: 5)
      let chop = tree.treeChop(4, 1, seed, foragingLevel = 1,
                               data = trees["1"])
      for drop in chop.drops:
        if drop.itemId == "(O)309": found = true
    check found

suite "wave8 mundo: tappers":
  let trees = parseWildTreesJson(parseJson(treeFixture))

  test "CalculateMinutesUntilMorning matches Utility.cs:2594-2601":
    check calculateMinutesUntilMorning(600, 1) == 1600
    check calculateMinutesUntilMorning(600, 2) == 3200
    check calculateMinutesUntilMorning(2600, 1) == 400
    check calculateMinutesUntilMorning(600, 0) == 0
    check convertTimeToMinutes(1830) == 18 * 60 + 30

  test "oak tapper yields pine tar in seven days":
    let product = tapperProduct(trees["1"], "", Spring, 1, 100, 7'u64,
                                10, 12, 600)
    check product.isSome
    check product.get.itemId == "(O)725"
    # 7 days at 06:00: 1600 + (7 - 1) * 1600.
    check product.get.minutesUntilReady == 11200

  test "the heavy tapper halves the wait":
    let product = tapperProduct(trees["1"], "", Spring, 1, 100, 7'u64,
                                10, 12, 600, HeavyTapperItemId)
    check product.isSome
    # floor(7 * 0.5) = 3 days.
    check product.get.minutesUntilReady == 4800

  test "mushroom tree Fall modifier sets one day":
    let fall = tapperProduct(trees["7"], "", Fall, 10, 100, 7'u64,
                             10, 12, 600)
    check fall.isSome
    check fall.get.itemId == "(O)420"
    check fall.get.minutesUntilReady == 1600

  test "a winter condition row is skipped":
    let winter = tapperProduct(trees["7"], "", Winter, 10, 100, 7'u64,
                               10, 12, 600)
    check winter.isNone

  test "start, advance and collect cycle":
    var tap = TapperState(tileX: 10, tileY: 12, itemId: TapperItemId)
    tap.startTapper(trees["1"], Spring, 1, 100, 7'u64, 600)
    check tap.heldItemId == "(O)725"
    check not tap.readyForHarvest
    tap.advanceTapper(11199)
    check not tap.readyForHarvest
    tap.advanceTapper(1)
    check tap.readyForHarvest
    let collected = tap.collectTapper(trees["1"], Spring, 1, 100, 7'u64, 600)
    check collected.isSome
    check collected.get.itemId == "(O)725"
    # The next product is seeded immediately with the collected previous id.
    check tap.heldItemId == "(O)725"
    check tap.previousItemId == "(O)725"

  test "canTapTree needs a grown tree and a tappable type":
    var tree = TreeState(growthStage: 5, health: 10)
    check canTapTree(tree, trees["1"])
    tree.stump = true
    check not canTapTree(tree, trees["1"])
    tree.stump = false
    # Type 9 (palm) has no TapItems in this fixture: not tappable.
    check not canTapTree(tree, defaultWildTreeData("9"))
    check isTapperId("(O)105")
    check isTapperId("264")
    check not isTapperId("(O)13")

suite "wave8 mundo: Data/FloorsAndPaths":
  let paths = parseFloorsAndPathsJson(parseJson(floorFixture))

  test "rows keep corner, sounds and speed buff":
    check paths.len == 2
    check paths["0"].itemId == "328"
    check paths["0"].cornerX == 0 and paths["0"].cornerY == 0
    check paths["0"].footstepSound == "woodyStep"
    check paths["0"].removalDebrisType == 12
    check paths["1"].cornerX == 64
    check abs(paths["1"].farmSpeedBuff - 0.1) < 1e-9

  test "item lookup and the Farm speed buff":
    check floorPathForItem(paths, "(O)329").isSome
    check floorPathForItem(paths, "329").get.id == "1"
    check abs(farmSpeedBuff(paths, "329") - 0.1) < 1e-9
    # -1 means "vanilla default": no boost.
    check farmSpeedBuff(paths, "328") == 0.0
    check floorPathForItem(paths, "999").isNone
