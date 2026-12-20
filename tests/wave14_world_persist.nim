## Wave 14: persistence of dynamic GameLocation objects.
##
## The concrete gap closed here is the Slime Hutch: SlimeHutch.DayUpdate parks
## each (BC)56 Slime Ball in the interior <objects> dictionary
## (SlimeHutch.cs:91-105), and the port used to keep that list only in memory.
## Mine and Volcano Dungeon levels are *not* Game1.locations (they live in
## MineShaft.activeMines / VolcanoDungeon.activeLevels), so vanilla never saves
## their per-level stones, ores or barrels; those stay runtime-only and the
## existing mine counter persistence is the only saved state there.

import std/[options, strutils, unittest, xmltree]
import stardew_ps3/[save_dom, save_xml]
import stardew_ps3/sim/model

const hutchSave = """<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>100</money></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><buildings><Building><id>hutch-guid</id><buildingType>Slime Hutch</buildingType><tileX>10</tileX><tileY>5</tileY><tilesWide>7</tilesWide><tilesHigh>4</tilesHigh><indoors><GameLocation xsi:type="SlimeHutch"><name>SlimeHutch</name><slimeMatingsLeft>3</slimeMatingsLeft><waterSpots><boolean>true</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean></waterSpots><objects><item><key><Vector2><X>3</X><Y>4</Y></Vector2></key><value><Object><name>Slime Ball</name><parentSheetIndex>56</parentSheetIndex><itemId>56</itemId><bigCraftable>true</bigCraftable><fragility>2</fragility><tileLocation><X>3</X><Y>4</Y></tileLocation><unknownSlimeBallField keep="yes">q</unknownSlimeBallField></Object></value></item><item><key><Vector2><X>5</X><Y>6</Y></Vector2></key><value><Object><name>Furnace</name><parentSheetIndex>13</parentSheetIndex><itemId>13</itemId><bigCraftable>true</bigCraftable><tileLocation><X>5</X><Y>6</Y></tileLocation><unknownFurnaceField keep="yes">f</unknownFurnaceField></Object></value></item></objects><characters /><unknownIndoorsField keep="yes">x</unknownIndoorsField></GameLocation></indoors><unknownBuildingField keep="yes">y</unknownBuildingField></Building></buildings></GameLocation></locations></SaveGame>"""

const emptyHutchSave = """<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>100</money></player><locations><GameLocation xsi:type="Farm"><name>Farm</name><buildings><Building><id>hutch-guid</id><buildingType>Slime Hutch</buildingType><tileX>10</tileX><tileY>5</tileY><indoors><GameLocation xsi:type="SlimeHutch"><name>SlimeHutch</name><slimeMatingsLeft>3</slimeMatingsLeft><characters /></GameLocation></indoors></Building></buildings></GameLocation></locations></SaveGame>"""

suite "wave14 world persistence: Slime Hutch objects":
  test "existing (BC)56 objects load as typed slime balls":
    let save = loadSaveXml(hutchSave)
    check save.state.buildings.len == 1
    check save.state.buildings[0].slimeBalls.len == 1
    check save.state.buildings[0].slimeBalls[0].x == 3
    check save.state.buildings[0].slimeBalls[0].y == 4

  test "an untouched hutch save still round-trips byte-for-byte":
    let save = loadSaveXml(hutchSave)
    check save.toXml() == hutchSave

  test "collecting a slime ball removes exactly its object node":
    var save = loadSaveXml(hutchSave)
    save.state.buildings[0].slimeBalls.delete(0)
    let xml = save.toXml()
    check xml != hutchSave
    check not xml.contains("unknownSlimeBallField")
    check xml.contains("unknownFurnaceField")
    check xml.contains("<name>Furnace</name>")
    let reloaded = loadSaveXml(xml)
    check reloaded.state.buildings[0].slimeBalls.len == 0

  test "a dropped slime ball gains a full (BC)56 object entry":
    var save = loadSaveXml(emptyHutchSave)
    save.state.buildings[0].slimeBalls.add SlimeBall(x: 7, y: 8)
    let xml = save.toXml()
    check xml.contains("<objects>")
    check xml.contains("<itemId>56</itemId>")
    check xml.contains("<fragility>2</fragility>")
    check xml.contains("<bigCraftable>true</bigCraftable>")
    check xml.contains("<Vector2><X>7</X><Y>8</Y></Vector2>")
    let reloaded = loadSaveXml(xml)
    check reloaded.state.buildings[0].slimeBalls.len == 1
    check reloaded.state.buildings[0].slimeBalls[0].x == 7
    check reloaded.state.buildings[0].slimeBalls[0].y == 8

  test "moving a ball rewrites its key without duplicating the entry":
    var save = loadSaveXml(hutchSave)
    save.state.buildings[0].slimeBalls[0].x = 9
    let xml = save.toXml()
    check xml.contains("<Vector2><X>9</X><Y>4</Y></Vector2>")
    check not xml.contains("<Vector2><X>3</X><Y>4</Y></Vector2>")
    check xml.count("<itemId>56</itemId>") == 1
    let reloaded = loadSaveXml(xml)
    check reloaded.state.buildings[0].slimeBalls.len == 1
    check reloaded.state.buildings[0].slimeBalls[0].x == 9

  test "saving twice is stable and keeps non-slime hutch objects":
    var save = loadSaveXml(hutchSave)
    save.state.buildings[0].slimeBalls.add SlimeBall(x: 1, y: 2)
    let first = save.toXml()
    let second = loadSaveXml(first).toXml()
    check first == second
    check first.count("<itemId>56</itemId>") == 2
    check first.contains("unknownFurnaceField")
