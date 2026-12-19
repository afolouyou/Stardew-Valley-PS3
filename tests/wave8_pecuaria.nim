## Wave 8 lane PECUARIA: husbandry inside a Coop/Barn, hay from the silo and
## the typed hay/piecesOfHay save round-trip.
##
## Every rule cites the decompilation; fixtures are inline XML modelled on a
## real 1.6 save (unknown fields preserved).

import std/[options, strutils, tables, unittest]
import stardew_ps3/[save_xml]
import stardew_ps3/sim/[animals, husbandry, model, rng]

proc chickenData(): AnimalData =
  AnimalData(daysToMature: 3, daysToProduce: 1, happinessDrain: 4,
             friendshipForFasterProduce: 200, harvestType: htDropOvernight,
             produceItemIds: @["176"], deluxeProduceItemIds: @["180"],
             deluxeProduceMinimumFriendship: 100,
             eggItemIds: @["176"], incubationTime: 2)

proc cowData(): AnimalData =
  AnimalData(daysToMature: 5, daysToProduce: 1, happinessDrain: 5,
             friendshipForFasterProduce: 100, harvestType: htCollect,
             produceItemIds: @["184"], eggItemIds: @[])

suite "wave8 pecuaria: in-house interaction":
  test "animalAt accepts one tile of reach and rejects farther animals":
    # FarmAnimal.GetBoundingBox is 48x48 px, about one tile.
    var building = BuildingState(animals: @[
      AnimalState(kind: akWhiteChicken, id: 1, tileX: 4, tileY: 5)])
    check building.animalAt(4, 5) == 0
    check building.animalAt(5, 5) == 0
    check building.animalAt(6, 5) == -1
    building.animals.setLen(0)
    check building.animalAt(4, 5) == -1

  test "petting grants friendship then opens the info menu":
    # FarmAnimal.cs:693-795.
    var building = BuildingState(animals: @[
      AnimalState(kind: akWhiteChicken, id: 7, tileX: 2, tileY: 2,
                  friendship: 100, happiness: 100)])
    let first = building.petAt(2, 2, 1000, happinessDrain = 4)
    check first.kind == hkPet
    check first.friendshipGain == 15
    check building.animals[0].friendship == 115
    let second = building.petAt(2, 2, 1000, happinessDrain = 4)
    check second.kind == hkInfo
    check second.animalIndex == 0

  test "petting after 19:00 reports the sleeping animal":
    var building = BuildingState(animals: @[
      AnimalState(kind: akWhiteChicken, id: 7, tileX: 2, tileY: 2,
                  friendship: 100)])
    let r = building.petAt(2, 2, 1900, happinessDrain = 4)
    check r.kind == hkPetAsleep
    check building.animals[0].friendship == 100

  test "collect takes carried produce with its quality, else a floor drop":
    # FarmAnimal.cs:1057-1061 and :1082-1092.
    var building = BuildingState(
      animals: @[AnimalState(kind: akWhiteCow, id: 3, tileX: 1, tileY: 1,
                             currentProduce: "184", produceQuality: 2)],
      floor: @[FloorItem(itemId: "176", quality: 1, tileX: 6, tileY: 6)])
    let milk = building.collectAt(1, 1)
    check milk.kind == hkCollect
    check milk.itemId == "184"
    check milk.quality == 2
    check building.animals[0].currentProduce.len == 0
    let egg = building.collectAt(6, 6)
    check egg.kind == hkFloor
    check egg.itemId == "176"
    check egg.quality == 1
    check building.floor.len == 0

  test "hay is placed on a trough and the animal door toggles":
    # AnimalHouse.cs:64-82; Building.animalDoorOpen.
    var building = BuildingState(animals: @[
      AnimalState(kind: akWhiteChicken, id: 1)])
    check building.placeHayAt(onTrough = false, holdingHay = true).kind ==
      hkNothing
    check building.placeHayAt(onTrough = true, holdingHay = false).kind ==
      hkNothing
    check building.placeHayAt(onTrough = true, holdingHay = true).kind == hkHay
    check building.hay == 1
    let door = building.toggleAnimalDoor()
    check door.kind == hkDoor
    check building.animalDoorOpen
    check building.animalDoorOpenAmount == 1.0
    discard building.toggleAnimalDoor()
    check not building.animalDoorOpen

  test "auto-feed fills the trough from the silo up to the animal limit":
    # AnimalHouse.cs:195-225.
    var building = BuildingState(
      maxOccupants: 4, hay: 0,
      animals: @[AnimalState(kind: akWhiteChicken, id: 1),
                 AnimalState(kind: akWhiteChicken, id: 2)])
    var silo = 3
    check building.feedAllAnimals(silo) == 3
    check building.hay == 3
    check silo == 0

suite "wave8 pecuaria: daily pass":
  test "dayUpdate runs each animal with its own RNG and eats trough hay":
    # FarmAnimal.cs:936-1118, :1009; AnimalHouse.cs:186-193.
    var rows = initTable[string, AnimalData]()
    rows["White Chicken"] = chickenData()
    var building = BuildingState(
      hay: 2, maxOccupants: 4,
      animals: @[AnimalState(kind: akWhiteChicken, id: 10, age: 5,
                             happiness: 255, fullness: 100,
                             daysSinceLastLay: 5)])
    var silo = 0
    let results = building.dayUpdate(rows, daysPlayed = 40, siloHay = silo)
    check results.len == 1
    check results[0].ateHay
    check building.hay == 1
    check building.animals[0].daysOwned == 1

  test "the same animal id and day give the same stream":
    var rows = initTable[string, AnimalData]()
    rows["White Chicken"] = chickenData()
    proc run(): tuple[age, happiness, produce: int] =
      var building = BuildingState(
        hay: 5,
        animals: @[AnimalState(kind: akWhiteChicken, id: 21, age: 5,
                               happiness: 200, fullness: 150,
                               daysSinceLastLay: 5)])
      var silo = 0
      discard building.dayUpdate(rows, daysPlayed = 12, siloHay = silo)
      (building.animals[0].age, building.animals[0].happiness,
       building.animals[0].produceQuality)
    check run() == run()

  test "auto-feed refills after the animal pass":
    var rows = initTable[string, AnimalData]()
    rows["White Chicken"] = chickenData()
    var building = BuildingState(
      autoFeed: true, maxOccupants: 4, hay: 0,
      animals: @[AnimalState(kind: akWhiteChicken, id: 5, age: 5,
                             happiness: 255, fullness: 255,
                             daysSinceLastLay: 5)])
    var silo = 10
    discard building.dayUpdate(rows, daysPlayed = 3, siloHay = silo)
    check building.hay == 4
    check silo == 6

  test "a collect-harvest animal keeps its produce instead of dropping it":
    # FarmAnimal.cs:1057-1061.
    var rows = initTable[string, AnimalData]()
    rows["White Cow"] = cowData()
    var building = BuildingState(
      hay: 1, animals: @[AnimalState(kind: akWhiteCow, id: 8, age: 9,
                                     happiness: 255, fullness: 255,
                                     daysSinceLastLay: 5)])
    var silo = 0
    discard building.dayUpdate(rows, daysPlayed = 4, siloHay = silo)
    check building.floor.len == 0
    check building.animals[0].currentProduce == "184"

suite "wave8 pecuaria: incubator and movement":
  test "eggSpecies matches the species EggItemIds":
    var rows = initTable[string, AnimalData]()
    rows["White Chicken"] = chickenData()
    rows["White Cow"] = cowData()
    check rows.eggSpecies("176") == some(akWhiteChicken)
    check rows.eggSpecies("999") == none(AnimalKind)

  test "an egg hatches only after its IncubationTime and when there is room":
    # AnimalHouse.cs:108-160.
    var rows = initTable[string, AnimalData]()
    rows["White Chicken"] = chickenData()
    var building = BuildingState(maxOccupants: 2, incubatorEgg: "176")
    check building.advanceIncubator(rows, newId = 100, ownerId = 1).kind ==
      hkNothing
    check building.animals.len == 0
    let hatched = building.advanceIncubator(rows, newId = 100, ownerId = 1)
    check hatched.kind == hkHatch
    check building.animals.len == 1
    check building.animals[0].kind == akWhiteChicken
    check building.animals[0].id == 100
    check building.incubatorEgg.len == 0
    # A full house refuses the next hatch.
    building.incubatorEgg = "176"
    building.incubatorDays = 2
    building.animals.add AnimalState(kind: akWhiteChicken, id: 101)
    check building.hatchIncubator(102, 1).kind == hkNothing
    check building.animals.len == 2

  test "wandering stays inside the map and on passable tiles":
    var building = BuildingState(animals: @[
      AnimalState(kind: akWhiteChicken, id: 1, tileX: 0, tileY: 0)])
    var rng = initCompatRandom(3)
    proc passable(x, y: int): bool {.closure.} = x >= 0 and y >= 0
    var moved = 0
    for _ in 0 ..< 200:
      moved += building.wanderAnimals(4, 4, passable, rng, chance = 1.0)
      check building.animals[0].tileX >= 0
      check building.animals[0].tileY >= 0
      check building.animals[0].tileX < 4
      check building.animals[0].tileY < 4
    check moved > 0

suite "wave8 pecuaria: save":
  const animalHouseFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><piecesOfHay>12</piecesOfHay><buildings><Building><buildingType>Coop</buildingType><tileX>10</tileX><tileY>5</tileY><tilesWide>6</tilesWide><tilesHigh>3</tilesHigh><humanDoor><X>2</X><Y>2</Y></humanDoor><indoors><GameLocation xsi:type="AnimalHouse"><name>Coop</name><objects><item><key><Vector2><X>3</X><Y>4</Y></Vector2></key><value><Object><name>Hay</name><parentSheetIndex>178</parentSheetIndex><stack>2</stack><customHayField note="keep">preserved</customHayField></Object></value></item><item><key><Vector2><X>5</X><Y>6</Y></Vector2></key><value><Object><name>Furnace</name><parentSheetIndex>13</parentSheetIndex><stack>1</stack></Object></value></item></objects><animals><item><key><long>42</long></key><value><FarmAnimal><friendshipTowardFarmer>120</friendshipTowardFarmer><age>5</age><happiness>180</happiness><type>White Chicken</type><myID>42</myID></FarmAnimal></value></item></animals></GameLocation></indoors></Building></buildings></GameLocation></locations></SaveGame>"""

  test "hay and piecesOfHay parse into the typed state":
    let save = loadSaveXml(animalHouseFixture)
    check save.state.buildings.len == 1
    check save.state.buildings[0].hay == 2
    check save.state.piecesOfHay == 12

  test "an untouched animal-house save round-trips byte-for-byte":
    let save = loadSaveXml(animalHouseFixture)
    check save.toXml() == animalHouseFixture

  test "feeding rewrites only the existing hay stack and the silo count":
    var save = loadSaveXml(animalHouseFixture)
    save.state.buildings[0].hay = 1
    save.state.piecesOfHay = 11
    let written = save.toXml()
    check "<stack>1</stack>" in written
    check "<piecesOfHay>11</piecesOfHay>" in written
    check "<stack>2</stack>" notin written
    # The non-hay object and the unknown hay field survive.
    check "<parentSheetIndex>13</parentSheetIndex>" in written
    check "customHayField" in written
    # Reloading sees the new values.
    let reloaded = loadSaveXml(written)
    check reloaded.state.buildings[0].hay == 1
    check reloaded.state.piecesOfHay == 11
