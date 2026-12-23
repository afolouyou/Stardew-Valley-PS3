## Wave 15: AnimalHouse floor drops, persisted as GameLocation objects.
##
## FarmAnimal.dayUpdate drops HarvestType.DropOvernight produce with
## Utility.spawnObjectAround (FarmAnimal.cs:1082-1092), which puts an ordinary
## Object (isSpawnedObject = true, canBeGrabbed = true) into the AnimalHouse
## interior's <objects> dictionary. Before this lane the port kept
## BuildingState.floor in memory only, so an egg left on the coop floor
## vanished on save/reload. These tests pin the load/sync round-trip and the
## non-duplicating tile placement.

import std/[sequtils, strutils, unittest]
import stardew_ps3/[save_xml]
import stardew_ps3/sim/[animals, rng]

const coopSave = """<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>100</money></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><buildings><Building><id>coop-guid</id><buildingType>Coop</buildingType><tileX>10</tileX><tileY>5</tileY><tilesWide>6</tilesWide><tilesHigh>3</tilesHigh><humanDoor><X>2</X><Y>2</Y></humanDoor><indoors><GameLocation xsi:type="AnimalHouse"><name>Coop</name><objects><item><key><Vector2><X>3</X><Y>4</Y></Vector2></key><value><Object><name>Hay</name><parentSheetIndex>178</parentSheetIndex><stack>2</stack><unknownHayField keep="yes">h</unknownHayField></Object></value></item><item><key><Vector2><X>5</X><Y>6</Y></Vector2></key><value><Object><name>Furnace</name><parentSheetIndex>13</parentSheetIndex><itemId>13</itemId><bigCraftable>true</bigCraftable><isSpawnedObject>false</isSpawnedObject><tileLocation><X>5</X><Y>6</Y></tileLocation><unknownFurnaceField keep="yes">f</unknownFurnaceField></Object></value></item><item><key><Vector2><X>2</X><Y>3</Y></Vector2></key><value><Object><name>Egg</name><parentSheetIndex>176</parentSheetIndex><itemId>176</itemId><quality>2</quality><stack>1</stack><isSpawnedObject>true</isSpawnedObject><canBeGrabbed>true</canBeGrabbed><tileLocation><X>2</X><Y>3</Y></tileLocation><unknownEggField keep="yes">e</unknownEggField></Object></value></item></objects><animals /><unknownIndoorsField keep="yes">x</unknownIndoorsField></GameLocation></indoors><unknownBuildingField keep="yes">y</unknownBuildingField></Building></buildings></GameLocation></locations></SaveGame>"""

const hutchMixedSave = """<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>100</money></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><buildings><Building><id>hutch-guid</id><buildingType>Slime Hutch</buildingType><tileX>10</tileX><tileY>5</tileY><tilesWide>7</tilesWide><tilesHigh>4</tilesHigh><indoors><GameLocation xsi:type="SlimeHutch"><name>SlimeHutch</name><slimeMatingsLeft>3</slimeMatingsLeft><objects><item><key><Vector2><X>3</X><Y>4</Y></Vector2></key><value><Object><name>Slime Ball</name><parentSheetIndex>56</parentSheetIndex><itemId>56</itemId><bigCraftable>true</bigCraftable><isSpawnedObject>true</isSpawnedObject><tileLocation><X>3</X><Y>4</Y></tileLocation><unknownSlimeBallField keep="yes">q</unknownSlimeBallField></Object></value></item><item><key><Vector2><X>2</X><Y>2</Y></Vector2></key><value><Object><name>Egg</name><itemId>176</itemId><quality>1</quality><isSpawnedObject>true</isSpawnedObject><canBeGrabbed>true</canBeGrabbed><tileLocation><X>2</X><Y>2</Y></tileLocation><unknownEggField keep="yes">e</unknownEggField></Object></value></item></objects><characters /></GameLocation></indoors></Building></buildings></GameLocation></locations></SaveGame>"""

suite "wave15 objects: AnimalHouse floor drops":
  test "spawned interior objects load as typed floor items, hay stays hay":
    let save = loadSaveXml(coopSave)
    check save.state.buildings.len == 1
    let building = save.state.buildings[0]
    check building.floor.len == 1
    check building.floor[0].itemId == "176"
    check building.floor[0].quality == 2
    check building.floor[0].tileX == 2
    check building.floor[0].tileY == 3
    check building.hay == 2

  test "an untouched coop save round-trips byte-for-byte":
    let save = loadSaveXml(coopSave)
    check save.toXml() == coopSave

  test "collecting a floor drop removes exactly its object node":
    var save = loadSaveXml(coopSave)
    save.state.buildings[0].floor.delete(0)
    let xml = save.toXml()
    check xml != coopSave
    check "unknownEggField" notin xml
    # Everything else in the interior survives.
    check "unknownHayField" in xml
    check "unknownFurnaceField" in xml
    check "unknownIndoorsField" in xml
    let reloaded = loadSaveXml(xml)
    check reloaded.state.buildings[0].floor.len == 0
    check reloaded.state.buildings[0].hay == 2

  test "a new drop appends a full spawned Object entry":
    var save = loadSaveXml(coopSave)
    save.state.buildings[0].floor.add FloorItem(
      itemId: "180", quality: 4, tileX: 9, tileY: 9)
    let xml = save.toXml()
    check "<itemId>180</itemId>" in xml
    check "<isSpawnedObject>true</isSpawnedObject>" in xml
    check "<canBeGrabbed>true</canBeGrabbed>" in xml
    check "<quality>4</quality>" in xml
    check "<Vector2><X>9</X><Y>9</Y></Vector2>" in xml
    let reloaded = loadSaveXml(xml)
    check reloaded.state.buildings[0].floor.len == 2
    var found = false
    for item in reloaded.state.buildings[0].floor:
      if item.itemId == "180" and item.quality == 4:
        found = true
    check found

  test "hay edit and floor collection in one pass do not clobber each other":
    var save = loadSaveXml(coopSave)
    save.state.buildings[0].hay = 1
    save.state.buildings[0].floor.delete(0)
    let xml = save.toXml()
    check "<stack>1</stack>" in xml
    check "unknownEggField" notin xml
    check "unknownHayField" in xml
    check "<parentSheetIndex>13</parentSheetIndex>" in xml
    let reloaded = loadSaveXml(xml)
    check reloaded.state.buildings[0].hay == 1
    check reloaded.state.buildings[0].floor.len == 0

  test "addFloorDrop keeps the first drop and moves the second off the tile":
    var coop = CoopState()
    let first = coop.addFloorDrop("176", 1, 4, 4)
    check first == (4, 4)
    let second = coop.addFloorDrop("176", 1, 4, 4)
    check second != (4, 4)
    check coop.floor.len == 2
    check coop.floor[0].tileX == 4 and coop.floor[0].tileY == 4
    check coop.floor[1].tileX == second[0] and coop.floor[1].tileY == second[1]

  test "a spawned slime ball stays a slime ball, a spawned egg stays a floor drop":
    var save = loadSaveXml(hutchMixedSave)
    check save.state.buildings[0].slimeBalls.len == 1
    check save.state.buildings[0].floor.len == 1
    check save.state.buildings[0].floor[0].itemId == "176"
    # Collecting the egg keeps the slime ball entry.
    save.state.buildings[0].floor.delete(0)
    var xml = save.toXml()
    check "unknownEggField" notin xml
    check "unknownSlimeBallField" in xml
    var reloaded = loadSaveXml(xml)
    check reloaded.state.buildings[0].slimeBalls.len == 1
    check reloaded.state.buildings[0].floor.len == 0
    # Collecting the ball keeps nothing from the egg but removes the ball.
    reloaded.state.buildings[0].slimeBalls.delete(0)
    xml = reloaded.toXml()
    check "unknownSlimeBallField" notin xml
    let reloaded2 = loadSaveXml(xml)
    check reloaded2.state.buildings[0].slimeBalls.len == 0
