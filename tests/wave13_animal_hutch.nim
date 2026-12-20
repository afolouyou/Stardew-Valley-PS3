## Wave 13 lane ANIMAL-HUTCH: Marnie's animal-shop response menu, Slime Hutch
## persistence/day pass and the AnimalHouse auto-feed path.
##
## Rules cite the 1.6.15 decompilation; no game content is baked in.

import std/[strutils, tables, unittest]
import stardew_ps3/save_xml
import stardew_ps3/sim/[animal_shop, animals, husbandry, model, rng, slime_hutch]

suite "wave13 animal shop: Marnie's counter":
  test "the catalogue and the counter both open the response list":
    # GameLocation.cs:11040-11105.
    check counterBehavior(marniePresent = true, atCounterTile = true,
                          islandToday = false, hasAnimalCatalogue = false,
                          isTuesday = false) == accShopMenu
    check counterBehavior(marniePresent = true, atCounterTile = false,
                          islandToday = false, hasAnimalCatalogue = true,
                          isTuesday = false) == accShopMenu
    check counterBehavior(marniePresent = false, atCounterTile = false,
                          islandToday = false, hasAnimalCatalogue = true,
                          isTuesday = true) == accShopMenu

  test "Marnie present but away from the counter does nothing":
    # The source returns false before the island/Tuesday fallbacks.
    check counterBehavior(marniePresent = true, atCounterTile = false,
                          islandToday = true, hasAnimalCatalogue = false,
                          isTuesday = true) == accNothing

  test "island money box, Tuesday absence and no shop":
    check counterBehavior(marniePresent = false, atCounterTile = false,
                          islandToday = true, hasAnimalCatalogue = false,
                          isTuesday = false) == accMoneyBox
    check counterBehavior(marniePresent = false, atCounterTile = false,
                          islandToday = false, hasAnimalCatalogue = false,
                          isTuesday = true) == accAbsent
    check counterBehavior(marniePresent = false, atCounterTile = false,
                          islandToday = false, hasAnimalCatalogue = false,
                          isTuesday = false) == accNothing

  test "the response order is Supplies, Purchase, [Adopt], Leave":
    # GameLocation.cs:11059-11065.
    check shopChoices(false) == @[ascSupplies, ascPurchase, ascLeave]
    check shopChoices(true) ==
      @[ascSupplies, ascPurchase, ascAdopt, ascLeave]

  test "the menu moves and dispatches each response":
    var menu: AnimalShopMenuState
    menu.openAnimalShopMenu(canAdopt = true)
    check menu.choices.len == 4
    check menu.handleAnimalShopMenuInput(
      up = false, down = true, confirm = false, cancel = false) == asmeChanged
    check menu.cursor == 1
    check menu.handleAnimalShopMenuInput(
      up = false, down = false, confirm = true, cancel = false) == asmePurchase
    check not menu.open
    menu.openAnimalShopMenu(canAdopt = true)
    menu.cursor = 2
    check menu.handleAnimalShopMenuInput(
      up = false, down = false, confirm = true, cancel = false) == asmeAdopt
    menu.openAnimalShopMenu(canAdopt = false)
    menu.cursor = 2
    check menu.handleAnimalShopMenuInput(
      up = false, down = false, confirm = true, cancel = false) == asmeClose
    menu.openAnimalShopMenu(canAdopt = false)
    check menu.handleAnimalShopMenuInput(
      up = false, down = false, confirm = false, cancel = true) == asmeClose
    check not menu.open

suite "wave13 slime hutch: typed bridge and interactions":
  proc slime(id, x, y: int, cute: bool, age = 0): SlimeSaveState =
    SlimeSaveState(id: id, name: "Green Slime", color: "0,255,0,255",
                   cute: cute, ageUntilFullGrown: age, tileX: x, tileY: y)

  test "the Building fields rebuild the pure hutch and write back":
    # SlimeHutch.cs:14-18.
    var building = BuildingState(
      slimeMatingsLeft: 2, slimeWaterSpots: [true, false, false, false],
      slimes: @[slime(1, 5, 5, true), slime(2, 6, 5, false)])
    var hutch = hutchFromBuilding(building)
    check hutch.slimeMatingsLeft == 2
    check hutch.waterSpots[0]
    check hutch.slimes.len == 2
    check hutch.slimes[1].cute == false
    hutch.waterSpots[1] = true
    hutch.slimes.add SlimeState(id: 3, color: "0,255,0,255", cute: true,
                               tileX: 7, tileY: 5)
    hutch.writeBack(building)
    check building.slimeWaterSpots[1]
    check building.slimes.len == 3
    check building.slimes[2].id == 3

  test "the day pass halves a baby's growth time":
    # GreenSlime.cs:779-782.
    var hutch = SlimeHutchState(
      slimes: @[SlimeState(id: 1, ageUntilFullGrown: 120000)])
    var rng = initCompatRandom(1)
    discard hutch.dayUpdate(rng, 20, 20, proc(x, y: int): bool = false)
    check hutch.slimes[0].ageUntilFullGrown == 60000

  test "breaking a slime ball is deterministic and inside vanilla ranges":
    # Object.cs:4273-4316.
    let first = harvestSlimeBall(10, 2, 3, 4)
    let second = harvestSlimeBall(10, 2, 3, 4)
    check first == second
    check first.slimeCount >= 10 and first.slimeCount <= 20
    check first.petrifiedSlimeCount >= 0

  test "collecting removes only the ball on that tile":
    var balls = @[SlimeBall(x: 3, y: 4), SlimeBall(x: 5, y: 6)]
    check not collectSlimeBall(balls, 0, 0)
    check collectSlimeBall(balls, 5, 6)
    check balls.len == 1
    check balls[0] == SlimeBall(x: 3, y: 4)

suite "wave13 animal house: auto-feed":
  test "AutoFeed tops the troughs up from the silo":
    # AnimalHouse.cs:186-225.
    var building = BuildingState(maxOccupants: 4, autoFeed: true, hay: 0)
    var silo = 6
    discard building.dayUpdate(initTable[string, AnimalData](), 0, silo)
    check building.hay == 4
    check silo == 2

  test "AutoFeed off leaves the silo alone":
    var building = BuildingState(maxOccupants: 4, autoFeed: false, hay: 0)
    var silo = 6
    discard building.dayUpdate(initTable[string, AnimalData](), 0, silo)
    check building.hay == 0
    check silo == 6

suite "wave13 slime hutch persistence":
  const hutchIndoors = """<buildings><Building><buildingType>Slime Hutch</buildingType><tileX>10</tileX><tileY>5</tileY><tilesWide>7</tilesWide><tilesHigh>4</tilesHigh><humanDoor><X>2</X><Y>2</Y></humanDoor><indoors><GameLocation xsi:type="SlimeHutch"><name>SlimeHutch</name><slimeMatingsLeft>2</slimeMatingsLeft><waterSpots><boolean>true</boolean><boolean>false</boolean><boolean>false</boolean><boolean>true</boolean></waterSpots><characters><GreenSlime xsi:type="GreenSlime"><name>Green Slime</name><health>100</health><Position><X>320</X><Y>384</Y></Position><cute>true</cute><ageUntilFullGrown>120000</ageUntilFullGrown><color><R>0</R><G>255</G><B>0</B><A>255</A></color><unknownSlimeField keep="yes">z</unknownSlimeField></GreenSlime></characters><unknownIndoorsField keep="yes">x</unknownIndoorsField></GameLocation></indoors><unknownBuildingField keep="yes">y</unknownBuildingField></Building></buildings>"""
  const fixture = """<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><player><name>Lin</name><money>10</money></player><locations><GameLocation xsi:type="Farm"><name>Farm</name>""" &
    hutchIndoors & """</GameLocation></locations><dayOfMonth>1</dayOfMonth></SaveGame>"""

  test "the hutch fields parse into the typed building":
    # SlimeHutch.cs:14-18, GreenSlime.cs:40-97.
    let save = loadSaveXml(fixture)
    check save.state.buildings.len == 1
    let building = save.state.buildings[0]
    check building.slimeMatingsLeft == 2
    check building.slimeWaterSpots == [true, false, false, true]
    check building.slimes.len == 1
    check building.slimes[0].name == "Green Slime"
    check building.slimes[0].color == "0,255,0,255"
    check building.slimes[0].cute
    check building.slimes[0].ageUntilFullGrown == 120000
    check building.slimes[0].tileX == 5
    check building.slimes[0].tileY == 6

  test "an untouched hutch save round-trips byte-for-byte":
    let save = loadSaveXml(fixture)
    check save.toXml() == fixture

  test "typed hutch edits preserve unknown XML":
    var save = loadSaveXml(fixture)
    save.state.buildings[0].slimeMatingsLeft = 4
    save.state.buildings[0].slimeWaterSpots[1] = true
    save.state.buildings[0].slimes[0].cute = false
    save.state.buildings[0].slimes[0].ageUntilFullGrown = 60000
    let written = save.toXml()
    check "<slimeMatingsLeft>4</slimeMatingsLeft>" in written
    check "<cute>false</cute>" in written
    check "<ageUntilFullGrown>60000</ageUntilFullGrown>" in written
    check """<unknownSlimeField keep="yes">z</unknownSlimeField>""" in written
    check """<unknownIndoorsField keep="yes">x</unknownIndoorsField>""" in written
    check """<unknownBuildingField keep="yes">y</unknownBuildingField>""" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.buildings[0].slimeMatingsLeft == 4
    check reloaded.state.buildings[0].slimeWaterSpots[1]
    check not reloaded.state.buildings[0].slimes[0].cute
    check reloaded.state.buildings[0].slimes[0].ageUntilFullGrown == 60000
    check reloaded.toXml() == written
