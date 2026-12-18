## Wave 4 CARPENTER lane: construction, animal purchase/query and their save
## round-trip. Host-only; no PS3 toolchain and no staged assets are needed.

import std/[options, os, strutils, tables, unittest, xmltree]

import bones_rhi

import stardew_ps3/[save_xml]
import stardew_ps3/content/[building_data, map]
import stardew_ps3/render/[carpenter_view, menu_box]
import stardew_ps3/sim/[animals, carpenter, collision, items, model]
import stardew_ps3/ui/carpenter_ui

const buildingSave = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>10000</money><maxItems>4</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:type="Object"><isLostItem>false</isLostItem><category>-16</category><hasBeenInInventory>true</hasBeenInInventory><name>Wood</name><parentSheetIndex>388</parentSheetIndex><itemId>388</itemId><specialItem>false</specialItem><isRecipe>false</isRecipe><quality>0</quality><stack>400</stack><price>2</price></Item><Item xsi:type="Object"><isLostItem>false</isLostItem><category>-16</category><hasBeenInInventory>true</hasBeenInInventory><name>Stone</name><parentSheetIndex>390</parentSheetIndex><itemId>390</itemId><specialItem>false</specialItem><isRecipe>false</isRecipe><quality>0</quality><stack>200</stack><price>2</price></Item></items></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><buildings><Building><id>11111111-1111-1111-1111-111111111111</id><skinId /><tileX>10</tileX><tileY>5</tileY><tilesWide>6</tilesWide><tilesHigh>3</tilesHigh><maxOccupants>4</maxOccupants><currentOccupants>1</currentOccupants><daysOfConstructionLeft>0</daysOfConstructionLeft><daysUntilUpgrade>0</daysUntilUpgrade><upgradeName /><buildingType>Coop</buildingType><hayCapacity>0</hayCapacity><humanDoor><X>11</X><Y>7</Y></humanDoor><animalDoor><X>12</X><Y>7</Y></animalDoor><animalDoorOpen>false</animalDoorOpen><animalDoorOpenAmount>0</animalDoorOpenAmount><magical>false</magical><owner>0</owner><indoors><GameLocation xsi:type="AnimalHouse"><name>Coop</name><warps><Warp><x>2</x><y>10</y><targetX>21</targetX><targetY>11</targetY><targetName>Farm</targetName></Warp></warps><animals><item><key><long>42</long></key><value><FarmAnimal><currentProduce>176</currentProduce><friendshipTowardFarmer>120</friendshipTowardFarmer><age>5</age><daysOwned>5</daysOwned><health>3</health><produceQuality>1</produceQuality><daysSinceLastLay>0</daysSinceLastLay><happiness>180</happiness><fullness>0</fullness><wasAutoPet>false</wasAutoPet><wasPet>true</wasPet><allowReproduction>true</allowReproduction><type>White Chicken</type><buildingTypeILiveIn>Coop</buildingTypeILiveIn><myID>42</myID><ownerID>123</ownerID><parentId>0</parentId><moodMessage>1</moodMessage><isEating>false</isEating><customAnimalField note="keep">preserved</customAnimalField></FarmAnimal></value></item></animals><unknownIndoorsField keep="yes">x</unknownIndoorsField></GameLocation></indoors><unknownBuildingField keep="yes">y</unknownBuildingField></Building></buildings></GameLocation></locations><dayOfMonth>5</dayOfMonth><currentSeason>summer</currentSeason><year>1</year><gameVersion>1.6.15.24356</gameVersion></SaveGame>"""

proc testMap(): GameMap =
  ## 12x10 map whose Back layer is buildable everywhere and passable.
  var rows = newSeq[string](10)
  for y in 0 ..< 10:
    var row = newSeq[string](12)
    for x in 0 ..< 12:
      row[x] = "1"
    rows[y] = row.join(",")
  let json = """{"format":"sdv-map-1","width":12,"height":10,"tileWidth":64,"tileHeight":64,"properties":{},"tileSheets":[{"id":"sheet","image":"test","sheetWidth":1,"sheetHeight":1,"tileWidth":16,"tileHeight":16,"tileCount":2,"tileProperties":{"0":{"Buildable":"t"}}}],"layers":[{"id":"Back","width":12,"height":10,"properties":{},"tiles":[""" &
    rows.join(",") & """]}]}"""
  loadMapFromString(json)

proc coopData(): BuildingData =
  BuildingData(id: "Coop", sizeX: 6, sizeY: 3, buildCost: 4000,
    buildMaterials: @[BuildingMaterial(itemId: "(O)388", amount: 300),
                      BuildingMaterial(itemId: "(O)390", amount: 100)],
    buildDays: 3, maxOccupants: 4, hayCapacity: 0, indoorMap: "Coop",
    humanDoorX: 1, humanDoorY: 2, animalDoorX: 2, animalDoorY: 2,
    validOccupantTypes: @["Coop"], builder: "Robin")

proc siloData(): BuildingData =
  BuildingData(id: "Silo", sizeX: 3, sizeY: 3, buildCost: 100,
    buildMaterials: @[BuildingMaterial(itemId: "(O)390", amount: 100)],
    buildDays: 2, maxOccupants: 20, hayCapacity: 240, builder: "Robin")

suite "wave4 carpenter data":
  test "Data/Buildings rows expose occupant types and upgrade source":
    let path = getTempDir() / "wave4_buildings.json"
    writeFile(path, """{"Big Coop":{"Name":"[LocalizedText X]","Size":{"X":6,"Y":3},"BuildCost":10000,"BuildDays":2,"MaxOccupants":8,"IndoorMap":"Coop2","ValidOccupantTypes":["Coop"],"BuildingToUpgrade":"Coop","Builder":"Robin","HumanDoor":{"X":1,"Y":2}}}""")
    defer: removeFile(path)
    let rows = loadBuildingData(path)
    check rows["Big Coop"].validOccupantTypes == @["Coop"]
    check rows["Big Coop"].buildingToUpgrade == "Coop"
    check rows["Big Coop"].sizeX == 6
    check rows["Big Coop"].humanDoorY == 2

suite "wave4 carpenter rules":
  test "materials count across stacks and qualities":
    var inv = initInventory(3)
    inv.slots[0] = some(initItemStack("Object", "388", 50))
    inv.slots[1] = some(initItemStack("Object", "388", 25, quality = 2))
    check inv.countById("(O)388") == 75
    check inv.reduceById("(O)388", 60) == 0
    check inv.countById("(O)388") == 15
    check inv.reduceById("(O)388", 20) == 5

  test "affordability needs money and every material":
    var save = initGameSave()
    save.farmer.money = 5000
    save.farmer.inventory = initInventory(2)
    save.farmer.inventory.slots[0] = some(initItemStack("Object", "388", 300))
    let data = coopData()
    var check = save.canAfford(data)
    check not check.ok
    check check.missingMaterials.len == 1   # only the 100 stone
    save.farmer.inventory.slots[1] = some(initItemStack("Object", "390", 100))
    check save.canAfford(data).ok

  test "consume is all-or-nothing":
    var save = initGameSave()
    save.farmer.money = 5000
    save.farmer.inventory = initInventory(1)
    save.farmer.inventory.slots[0] = some(initItemStack("Object", "388", 300))
    check not consumeForBuild(save, coopData())
    check save.farmer.money == 5000
    check save.farmer.inventory.countById("(O)388") == 300
    save.farmer.inventory.slots.add some(initItemStack("Object", "390", 100))
    check consumeForBuild(save, coopData())
    check save.farmer.money == 1000
    check save.farmer.inventory.countById("(O)388") == 0

  test "blueprints filter by builder, condition and upgrade prerequisite":
    var rows = initTable[string, BuildingData]()
    rows["Coop"] = BuildingData(id: "Coop", builder: "Robin")
    rows["Big Coop"] = BuildingData(id: "Big Coop", builder: "Robin",
                                    buildingToUpgrade: "Coop")
    rows["Barn"] = BuildingData(id: "Barn", builder: "Robin",
                                buildCondition: "PLAYER_HAS_MAIL x")
    rows["Wizard Tower"] = BuildingData(id: "Wizard Tower", builder: "Wizard")
    let save = initGameSave()
    check blueprintsFor(rows, save) == @["Coop"]
    var withCoop = initGameSave()
    withCoop.buildings.add BuildingState(buildingType: "Coop")
    check blueprintsFor(rows, withCoop) == @["Coop", "Big Coop"]

  test "placement validates terrain, buildings, farmer and door":
    let map = testMap()
    let data = coopData()
    let farmerFar = rect(0, 0, FarmerBoxWidth, FarmerBoxHeight)
    check canPlace(map, @[], farmerFar, data, 2, 2).ok
    var overBuilding = @[BuildingState(buildingType: "Silo", tileX: 3,
                                       tileY: 3, tilesWide: 3, tilesHigh: 3)]
    check not canPlace(map, overBuilding, farmerFar, data, 2, 2).ok
    let farmerOnFootprint = rect(3 * TileSize, 3 * TileSize,
                                 FarmerBoxWidth, FarmerBoxHeight)
    check not canPlace(map, @[], farmerOnFootprint, data, 2, 2).ok
    # Off the map.
    check not canPlace(map, @[], farmerFar, data, 10, 8).ok
    # An object under the footprint blocks construction.
    let blocked = proc(tx, ty: int): bool = tx == 4 and ty == 3
    check not canPlace(map, @[], farmerFar, data, 2, 2, blocked = blocked).ok

  test "placing adds a building, consumes, and exposes its door":
    var save = initGameSave()
    save.farmer.money = 5000
    save.farmer.inventory = initInventory(2)
    save.farmer.inventory.slots[0] = some(initItemStack("Object", "388", 300))
    save.farmer.inventory.slots[1] = some(initItemStack("Object", "390", 100))
    let map = testMap()
    let farmerFar = rect(0, 0, FarmerBoxWidth, FarmerBoxHeight)
    let placed = save.placeBuilding(map, farmerFar, coopData(), 2, 2, "guid-1")
    check placed.ok
    check save.buildings.len == 1
    check save.buildings[0].buildingType == "Coop"
    check save.buildings[0].daysOfConstructionLeft == 3
    check save.buildings[0].humanDoorX == 3
    check save.buildings[0].humanDoorY == 4
    check save.farmer.money == 1000
    check not save.placeBuilding(map, farmerFar, siloData(), 2, 2, "guid-2").ok

  test "construction counts down and skips festivals and green rain":
    var save = initGameSave()
    save.buildings.add BuildingState(buildingType: "Coop",
                                      daysOfConstructionLeft: 3)
    check save.advanceConstruction(false, false, 2).len == 0
    check save.buildings[0].daysOfConstructionLeft == 2
    check save.advanceConstruction(true, false, 2).len == 0
    check save.buildings[0].daysOfConstructionLeft == 2
    check save.advanceConstruction(false, true, 1).len == 0
    check save.buildings[0].daysOfConstructionLeft == 2
    check save.advanceConstruction(false, true, 2).len == 0
    check save.buildings[0].daysOfConstructionLeft == 1
    let done = save.advanceConstruction(false, false, 2)
    check done == @["Coop finished"]
    check save.buildings[0].daysOfConstructionLeft == 0

  test "an upgrade finishes into the new blueprint":
    var save = initGameSave()
    save.farmer.money = 20000
    save.farmer.inventory = initInventory(2)
    save.farmer.inventory.slots[0] = some(initItemStack("Object", "388", 400))
    save.farmer.inventory.slots[1] = some(initItemStack("Object", "390", 150))
    save.buildings.add BuildingState(buildingType: "Coop", maxOccupants: 4)
    let bigCoop = BuildingData(id: "Big Coop", buildingToUpgrade: "Coop",
      buildCost: 10000, buildDays: 2, maxOccupants: 8, indoorMap: "Coop2",
      buildMaterials: @[BuildingMaterial(itemId: "(O)388", amount: 400),
                        BuildingMaterial(itemId: "(O)390", amount: 150)])
    var rows = initTable[string, BuildingData]()
    rows["Big Coop"] = bigCoop
    check save.upgradeBuilding(0, bigCoop)
    check save.buildings[0].daysUntilUpgrade == 2
    check save.advanceConstruction(false, false, 1, rows).len == 0
    check save.buildings[0].daysUntilUpgrade == 1
    let finished = save.advanceConstruction(false, false, 1, rows)
    check finished == @["Big Coop upgrade finished"]
    check save.buildings[0].buildingType == "Big Coop"
    check save.buildings[0].maxOccupants == 8
    check save.buildings[0].indoorsName == "Coop2"

  test "moving and demolishing":
    var save = initGameSave()
    let map = testMap()
    let farmerFar = rect(0, 0, FarmerBoxWidth, FarmerBoxHeight)
    save.buildings.add BuildingState(buildingType: "Coop", tileX: 2, tileY: 2,
      tilesWide: 6, tilesHigh: 3, humanDoorX: 3, humanDoorY: 4)
    check save.moveBuilding(map, farmerFar, 0, 1, 1).ok
    check save.buildings[0].tileX == 1
    check save.buildings[0].humanDoorX == 2
    check save.demolishBuilding(0)
    check save.buildings.len == 0

  test "silo capacity adds up and animal houses accept their species":
    var save = initGameSave()
    save.buildings.add BuildingState(buildingType: "Silo", hayCapacity: 240)
    save.buildings.add BuildingState(buildingType: "Silo", hayCapacity: 240)
    check save.totalHayCapacity == 480
    check canHouseAnimal(coopData(), "Coop")
    check not canHouseAnimal(coopData(), "Barn")

suite "wave4 animal purchase and query":
  test "species names round-trip and unknown species stay untyped":
    check animalKindFor("White Chicken") == some(akWhiteChicken)
    check akPig.typeName == "Pig"
    check animalKindFor("Modded Goose").isNone

  test "adoption respects capacity, then rename, move and sell":
    var coop: seq[AnimalState]
    var barn: seq[AnimalState]
    let chicken = AnimalState(kind: akWhiteChicken, id: 7, name: "Cluck")
    check addAnimal(coop, chicken, 2)
    check addAnimal(coop, AnimalState(kind: akBrownChicken, id: 8), 2)
    check not addAnimal(coop, AnimalState(kind: akDuck, id: 9), 2)
    check coop.animalIndex(7) == 0
    check renameAnimal(coop, 0, "Nugget")
    check coop[0].name == "Nugget"
    check not renameAnimal(coop, 0, "   ")
    check moveAnimal(coop, barn, 0, 4)
    check coop.len == 1
    check barn.len == 1
    let sold = sellAnimal(barn, 0, 800)
    check sold.isSome
    check sold.get.name == "Nugget"
    check barn.len == 0

suite "wave4 carpenter UI":
  proc entries(): seq[CarpenterEntry] =
    @[CarpenterEntry(kind: cekBlueprint, id: "Coop", label: "Coop",
                     detail: "4000g", enabled: true),
      CarpenterEntry(kind: cekBlueprint, id: "Barn", label: "Barn",
                     detail: "6000g", enabled: false),
      CarpenterEntry(kind: cekDemolish, id: "demolish:0", label: "Demolish",
                     enabled: true)]

  test "the list clamps and emits a select":
    var ui = initCarpenterUi()
    ui.openCarpenterUi(entries(), 5, 5)
    check ui.handleCarpenterInput(CarpenterInput(up: true)) == cueChanged
    check ui.cursor == 0
    check ui.handleCarpenterInput(CarpenterInput(down: true)) == cueChanged
    check ui.cursor == 1
    check ui.handleCarpenterInput(CarpenterInput(confirm: true)) == cueSelect
    check ui.selectedEntry().get.id == "Barn"
    check ui.handleCarpenterInput(CarpenterInput(cancel: true)) == cueClose
    check not ui.open

  test "placement mode moves the ghost and cancels":
    var ui = initCarpenterUi()
    ui.openCarpenterUi(entries(), 5, 5)
    ui.beginPlacement("Coop", 5, 5)
    check ui.handleCarpenterInput(CarpenterInput(right: true)) == cueChanged
    check ui.placeX == 6
    check ui.handleCarpenterInput(CarpenterInput(down: true)) == cueChanged
    check ui.placeY == 6
    check ui.handleCarpenterInput(CarpenterInput(confirm: true)) == cuePlaceConfirm
    check ui.handleCarpenterInput(CarpenterInput(cancel: true)) == cuePlaceCancel
    check not ui.placing

  test "animal shop walks choose -> place -> name":
    var ui = initAnimalShop()
    ui.openAnimalShop(@[AnimalShopEntry(animalId: "White Chicken",
                                        label: "White Chicken", house: "Coop",
                                        price: 400, available: true)],
                      @["Coop (10,5) 0/4"], @[true])
    check ui.handleAnimalShopInput(CarpenterInput(confirm: true)) == aseChanged
    check ui.phase == aspPlace
    check ui.confirmAnimalPlacement() == aseChanged
    check ui.phase == aspName
    check ui.name.len > 0
    check ui.handleAnimalShopInput(CarpenterInput(confirm: true)) == aseNameConfirmed

  test "animal query emits rename, move and sell intents":
    var ui: AnimalQueryState
    ui.openAnimalQuery(0, 0, "Cluck")
    ui.moveLabels = @["Barn (3,3)"]
    check ui.handleAnimalQueryInput(CarpenterInput(confirm: true)) == aqeRename
    check ui.handleAnimalQueryInput(CarpenterInput(down: true)) == aqeChanged
    check ui.handleAnimalQueryInput(CarpenterInput(confirm: true)) == aqeMove
    check ui.handleAnimalQueryInput(CarpenterInput(down: true)) == aqeChanged
    check ui.handleAnimalQueryInput(CarpenterInput(confirm: true)) == aqeSell
    check ui.handleAnimalQueryInput(CarpenterInput(cancel: true)) == aqeClose

suite "wave4 building and animal persistence":
  test "building fields load from the save":
    let save = loadSaveXml(buildingSave)
    check save.state.buildings.len == 1
    let building = save.state.buildings[0]
    check building.buildingType == "Coop"
    check building.id == "11111111-1111-1111-1111-111111111111"
    check building.maxOccupants == 4
    check building.humanDoorX == 11
    check building.animalDoorX == 12
    check building.indoorsName == "Coop"
    check building.warpTargetName == "Farm"
    check building.warpTargetX == 21
    check building.animals.len == 1
    check building.animals[0].kind == akWhiteChicken
    check building.animals[0].ownerId == 123

  test "an untouched building save round-trips byte-for-byte":
    let save = loadSaveXml(buildingSave)
    check save.toXml() == buildingSave

  test "a new building and animal are written while unknown XML survives":
    var save = loadSaveXml(buildingSave)
    let map = testMap()
    let farmerFar = rect(0, 0, FarmerBoxWidth, FarmerBoxHeight)
    check save.state.placeBuilding(map, farmerFar, siloData(), 0, 7,
                                   "22222222-2222-2222-2222-222222222222").ok
    check addAnimal(save.state.buildings[0].animals,
      AnimalState(kind: akBrownChicken, id: 99, name: "Pepper",
                  allowReproduction: true), 4)
    let written = save.toXml()
    check written.contains("<buildingType>Silo</buildingType>")
    check written.contains("22222222-2222-2222-2222-222222222222")
    check written.contains("<type>Brown Chicken</type>")
    check written.contains("<name>Pepper</name>")
    check written.contains("""<customAnimalField note="keep">preserved</customAnimalField>""")
    check written.contains("""<unknownBuildingField keep="yes">y</unknownBuildingField>""")

  test "a typed building change alone reserializes":
    # The initialState copy must not share the buildings backing store.
    var save = loadSaveXml(buildingSave)
    save.state.buildings[0].animalDoorOpen = true
    check save.toXml().contains("<animalDoorOpen>true</animalDoorOpen>")

  test "a typed animal change alone reserializes":
    var save = loadSaveXml(buildingSave)
    save.state.buildings[0].animals[0].friendship = 500
    check save.toXml().contains("<friendshipTowardFarmer>500</friendshipTowardFarmer>")

  test "a demolished building leaves the save":
    var save = loadSaveXml(buildingSave)
    check save.state.demolishBuilding(0)
    let written = save.toXml()
    check not written.contains("<Building")
    check not written.contains("unknownBuildingField")

suite "wave4 carpenter render budget":
  test "the panel and the ghost stay inside a small FIFO":
    var cmds: array[1024, RhiCmd]
    let atlas = MenuBoxAtlas(slot: 2, width: 512, height: 512)
    var view = CarpenterPanelView(screenWidth: 1280, screenHeight: 720,
      title: "Carpenter", moneyText: "10000g", cursor: 1, menuTiles: atlas,
      footer: "X select  O close")
    for i in 0 ..< 6:
      view.rows.add CarpenterRowView(label: "Coop " & $i,
                                     detail: "4000g", enabled: i mod 2 == 0)
    view.detailLines = @["Coop", "4000g  300 wood"]
    let drawn = drawCarpenterPanel(cast[ptr RhiCmd](addr cmds[0]), 0, 1024, view)
    check drawn > 0
    check drawn < 1024
    let ghost = drawPlacementGhost(cast[ptr RhiCmd](addr cmds[0]), 0, 1024,
      PlacementGhostView(cameraX: 0, cameraY: 0, tileX: 2, tileY: 3,
                         tilesWide: 6, tilesHigh: 3, valid: true, ticks: 13),
      1280, 720)
    check ghost == 5
