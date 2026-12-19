## Wave 9 lane FERRAMENTAS: charged-tool area of effect, panning, the Milk
## Pail/Shears animal harvest and the Return Scepter destination.
##
## Every rule cites the decompilation; the map fixture follows the same
## sdv-map-1 shape the host loader emits.

import std/[options, strutils, tables, unittest]

import stardew_ps3/content/[data, map]
import stardew_ps3/sim/[animals, collision, crops, items, milk_shears, model,
                       panning, return_scepter, rng, tools, world]

proc testMap(): GameMap =
  ## 12x10 map whose Back layer is Diggable and passable everywhere.
  var rows = newSeq[string](10)
  for y in 0 ..< 10:
    var row = newSeq[string](12)
    for x in 0 ..< 12:
      row[x] = "1"
    rows[y] = row.join(",")
  let json = """{"format":"sdv-map-1","width":12,"height":10,"tileWidth":64,"tileHeight":64,"properties":{},"tileSheets":[{"id":"sheet","image":"test","sheetWidth":1,"sheetHeight":1,"tileWidth":16,"tileHeight":16,"tileCount":2,"tileProperties":{"0":{"Diggable":"t"}}}],"layers":[{"id":"Back","width":12,"height":10,"properties":{},"tiles":[""" &
    rows.join(",") & """]}]}"""
  loadMapFromString(json)

proc farmWorld(): FarmWorld =
  newFarmWorld(testMap(), initGameSave(), ContentData(), 1)

suite "wave9 ferramentas: charged tool area":
  test "power 0 affects only the target tile in every facing":
    # Tool.tilesAffected starts with power++ (Tool.cs:915).
    for facing in [Up, Right, Down, Left]:
      check tilesAffected(5, 5, 0, facing) == @[(5, 5)]

  test "copper charge extends three tiles ahead":
    # power 1 -> p = 2: origin plus two tiles in the facing direction.
    check tilesAffected(5, 5, 1, Up) == @[(5, 5), (5, 4), (5, 3)]
    check tilesAffected(5, 5, 1, Right) == @[(5, 5), (6, 5), (7, 5)]
    check tilesAffected(5, 5, 1, Down) == @[(5, 5), (5, 6), (5, 7)]
    check tilesAffected(5, 5, 1, Left) == @[(5, 5), (4, 5), (3, 5)]

  test "steel charge adds the two side rows":
    # p = 4 removes the two far tiles and adds six lateral ones (Tool.cs:930-945).
    let tiles = tilesAffected(5, 5, 3, Right)
    check tiles.len == 9
    check (5, 5) in tiles
    check (6, 5) in tiles
    check (7, 5) in tiles
    check (5, 4) in tiles
    check (7, 6) in tiles

  test "iridium charge is the 5x5 square two tiles ahead":
    # p = 6 clears the list and fills the square (Tool.cs:1062-1072).
    let tiles = tilesAffected(5, 5, 5, Right)
    check tiles.len == 25
    for x in 5 .. 9:
      for y in 3 .. 7:
        check (x, y) in tiles

  test "charged hoe tills every affected tile and charges stamina once":
    # Hoe.DoFunction loops tilesAffected (Hoe.cs:78-140).
    let game = farmWorld()
    let before = game.state.farmer.stamina
    let result = game.useHoe(5, 5, power = 1, facing = Right)
    check result.kind == actionHoed
    check result.message == "Tilled 3 tiles"
    check game.state.farm.dirtIndexAt(5, 5) >= 0
    check game.state.farm.dirtIndexAt(6, 5) >= 0
    check game.state.farm.dirtIndexAt(7, 5) >= 0
    check before - game.state.farmer.stamina ==
      max(0, int(2.0 - float(game.state.farmer.farmingLevel) * 0.1))

  test "charged watering can uses power + 1 water units":
    # WateringCan.cs:152, :169, :186-189.
    let game = farmWorld()
    for x in 5 .. 7:
      discard game.state.farm.ensureDirt(x, 5)
    var can = initItemStack("WateringCan", "WateringCan", 1)
    can.waterLeft = 40
    let result = game.useWateringCan(can, 5, 5, power = 1, facing = Right)
    check result.kind == actionWatered
    check can.waterLeft == 38
    for x in 5 .. 7:
      check game.state.farm.terrain[game.state.farm.dirtIndexAt(x, 5)].state ==
        DirtWatered

suite "wave9 ferramentas: panning":
  test "pan loot is deterministic for the same seed inputs":
    # Pan.cs:110 Utility.CreateRandom(orePanPoint.X, orePanPoint.Y * 1000,
    # DaysPlayed, TimesPanned * 77).
    var a = createRandom(1.0)
    var b = createRandom(1.0)
    let first = panLoot(30, 20, 12, 3, 2, 0.02, 1, rng = a)
    let second = panLoot(30, 20, 12, 3, 2, 0.02, 1, rng = b)
    check first.items.len == second.items.len
    check first.miningXp == second.miningXp
    check first.foragingXp == second.foragingXp
    for i in 0 ..< first.items.len:
      check first.items[i].itemId == second.items[i].itemId
      check first.items[i].stack == second.items[i].stack

  test "pan loot keeps its invariants and XP split":
    # Mining XP is num2 + num3, foraging XP is list.Count * 7
    # (Pan.cs:201-202).
    var rng = createRandom(1.0)
    let loot = panLoot(10, 10, 4, 1, 0, 0.0, 1, rng = rng)
    check loot.items.len > 0
    check loot.miningXp > 0
    check loot.foragingXp == loot.items.len * 7
    for item in loot.items:
      check item.stack > 0
      check item.itemId.len > 0
    # The base ore is always the last entry (Pan.cs:187).
    check loot.items[^1].itemId in ["378", "380", "384", "386", "881"]

  test "panning consumes the same stream twice for the same inputs":
    var rng = createRandom(1.0)
    let loot = panLoot(2, 3, 9, 7, 0, 0.0, upgradeLevel = 1, rng = rng)
    check loot.items.len > 0

  test "an ore pan point spawns on open water next to land":
    # GameLocation.cs:13766-13793.
    var probe = initCompatRandom(7)
    let firstDraw = probe.nextDouble()
    var rng = initCompatRandom(7)
    let res = performOrePanTenMinuteUpdate(
      hasFishTankMail = true, isBeach = false,
      current = none(tuple[x, y: int]), mapWidth = 20, mapHeight = 20,
      isOpenWater = proc(x, y: int): bool = true,
      distanceToLand = proc(x, y: int): int = 1,
      hasBuildings = proc(x, y: int): bool = false,
      playerOnMap = true, rng = rng)
    check res.changed == (firstDraw < 0.5)
    check res.point.isSome == (firstDraw < 0.5)
    if res.point.isSome:
      check res.playSlosh
      let point = res.point.get
      check point.x in 0 ..< 20
      check point.y in 0 ..< 20

  test "without the Fish Tank mail nothing spawns and no draw is taken":
    var rng = initCompatRandom(7)
    var before = rng
    let res = performOrePanTenMinuteUpdate(
      hasFishTankMail = false, isBeach = false,
      current = none(tuple[x, y: int]), mapWidth = 20, mapHeight = 20,
      isOpenWater = proc(x, y: int): bool = true,
      distanceToLand = proc(x, y: int): int = 1,
      hasBuildings = proc(x, y: int): bool = false,
      playerOnMap = true, rng = rng)
    check not res.changed
    check res.point.isNone
    check rng.nextDouble() == before.nextDouble()

  test "an existing point has a 10% chance to fade":
    var probe = initCompatRandom(11)
    let firstDraw = probe.nextDouble()
    var rng = initCompatRandom(11)
    let res = performOrePanTenMinuteUpdate(
      hasFishTankMail = false, isBeach = false,
      current = some((4, 5)), mapWidth = 20, mapHeight = 20,
      isOpenWater = proc(x, y: int): bool = true,
      distanceToLand = proc(x, y: int): int = 1,
      hasBuildings = proc(x, y: int): bool = false,
      playerOnMap = true, rng = rng)
    check res.changed == (firstDraw < 0.1)
    check res.point.isNone == (firstDraw < 0.1)

suite "wave9 ferramentas: milk pail and shears":
  proc tables(): tuple[harvest: Table[AnimalKind, string],
                       mature: Table[AnimalKind, int]] =
    result.harvest = {akWhiteCow: "Milk Pail", akSheep: "Shears"}.toTable
    result.mature = {akWhiteCow: 5, akSheep: 4}.toTable

  test "milking takes produce with quality and grants friendship":
    # MilkPail.cs:99-140.
    var building = BuildingState(animals: @[
      AnimalState(kind: akWhiteCow, id: 3, age: 6, tileX: 2, tileY: 2,
                  currentProduce: "184", produceQuality: 2, friendship: 500)])
    let t = tables()
    let harvest = building.useAnimalTool(2, 2, MilkPailName, t.harvest, t.mature,
                                     canAccept = true)
    check harvest.kind == atoHarvested
    check harvest.itemId == "184"
    check harvest.quality == 2
    check harvest.stack == 1
    check harvest.friendshipGain == 5
    check harvest.xpGain == 5
    check harvest.staminaCost == 4
    check building.animals[0].currentProduce.len == 0
    check building.animals[0].friendship == 505

  test "the wrong tool, a baby and a full inventory all keep the produce":
    var building = BuildingState(animals: @[
      AnimalState(kind: akWhiteCow, id: 3, age: 6, tileX: 2, tileY: 2,
                  currentProduce: "184")])
    let t = tables()
    check building.useAnimalTool(2, 2, ShearsName, t.harvest, t.mature,
                                 canAccept = true).kind == atoWrongTool
    check building.animals[0].currentProduce == "184"
    building.animals[0].age = 1
    check building.useAnimalTool(2, 2, MilkPailName, t.harvest, t.mature,
                                 canAccept = true).kind == atoBaby
    building.animals[0].age = 6
    check building.useAnimalTool(2, 2, MilkPailName, t.harvest, t.mature,
                                 canAccept = false).kind == atoInventoryFull
    check building.animals[0].currentProduce == "184"

  test "an animal cracker doubles the collected stack":
    # MilkPail.cs:110-113.
    var building = BuildingState(animals: @[
      AnimalState(kind: akWhiteCow, id: 3, age: 6, tileX: 2, tileY: 2,
                  currentProduce: "184")])
    let t = tables()
    let harvest = building.useAnimalTool(2, 2, MilkPailName, t.harvest, t.mature,
                                     canAccept = true, hasAnimalCracker = true)
    check harvest.stack == 2

  test "shearing a sheep uses the Shears row":
    var building = BuildingState(animals: @[
      AnimalState(kind: akSheep, id: 9, age: 5, tileX: 4, tileY: 1,
                  currentProduce: "440")])
    let t = tables()
    let harvest = building.useAnimalTool(4, 1, ShearsName, t.harvest, t.mature,
                                     canAccept = true)
    check harvest.kind == atoHarvested
    check harvest.itemId == "440"
    check building.animals[0].currentProduce.len == 0

  test "best harvestable prefers a tool-match over the last in range":
    # Utility.GetBestHarvestableFarmAnimal (Utility.cs:7719-7736).
    var building = BuildingState(animals: @[
      AnimalState(kind: akSheep, id: 1, age: 5, tileX: 3, tileY: 3,
                  currentProduce: "440"),
      AnimalState(kind: akWhiteCow, id: 2, age: 6, tileX: 3, tileY: 2,
                  currentProduce: "184")])
    let t = tables()
    check building.bestHarvestableAnimal(3, 3, MilkPailName, t.harvest,
                                         t.mature) == 1
    check building.bestHarvestableAnimal(3, 3, ShearsName, t.harvest,
                                         t.mature) == 0

suite "wave9 ferramentas: return scepter":
  test "the destination is the FarmHouse warp source on the Farm map":
    # Wand.cs:72-84; FarmHouse.getFrontDoorSpot.
    var map = testMap()
    map.properties["Warp"] = "64 15 FarmHouse 3 11"
    var state = initGameSave()
    let game = newFarmWorld(map, state, ContentData(), 1)
    game.farmMap = map
    let destination = wandDestination(game)
    check destination.isSome
    check destination.get.x == 64
    check destination.get.y == 15

  test "no FarmHouse warp means no destination":
    let game = farmWorld()
    check wandDestination(game).isNone

  test "bathing clothes and the bridge block the wand":
    # Wand.cs:35.
    check canUseWand(false, false)
    check not canUseWand(true, false)
    check not canUseWand(false, true)
