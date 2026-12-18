## Wave 6 mines: elevator menu state and real-map floor construction.

import std/[json, options, os, sequtils, tables, unittest]
import stardew_ps3/sim/mines
import stardew_ps3/content/[map, mine_data]

proc mineMapFixture(): GameMap =
  ## Tiny sdv-map-1 map: sheet index 1 is stone, 2 dirt, 3 stone-with-front,
  ## 4 stone under a Buildings wall, 5 plain stone. Buildings carries a
  ## ladder (173), an exit (115) and an elevator (112).
  const json = """
  {
    "format": "sdv-map-1", "width": 4, "height": 4,
    "tileWidth": 64, "tileHeight": 64, "properties": {},
    "tileSheets": [{
      "index": 0, "id": "mine", "image": "Maps/Mines/mine",
      "sheetWidth": 16, "sheetHeight": 15, "tileWidth": 16,
      "tileHeight": 16, "tileCount": 16,
      "tileProperties": {
        "1": {"Type": "Stone"}, "2": {"Type": "Dirt"},
        "3": {"Type": "Stone"}, "4": {"Type": "Stone"},
        "5": {"Type": "Stone"}
      }
    }],
    "layers": [
      {"id": "Back", "width": 4, "height": 4, "tiles": [
        3, 3, 3, 3,
        3, 2, 2, 3,
        3, 4, 2, 3,
        3, 2, 6, 3]},
      {"id": "Buildings", "width": 4, "height": 4, "tiles": [
        0, 0, 0, 174,
        0, 0, 0, 0,
        0, 0, 0, 0,
        113, 0, 116, 0]},
      {"id": "Front", "width": 4, "height": 4, "tiles": [
        0, 0, 0, 0,
        0, 0, 0, 0,
        0, 3, 0, 0,
        0, 0, 0, 0]}
    ]
  }"""
  parseMap(parseJson(json), "MinesFixture")

suite "wave6 mines - real level maps":
  test "map floor predicate follows isTileClearForMineObjects":
    let map = mineMapFixture()
    check map.isMineFloorTile(1, 1)       # Stone, no Front
    check not map.isMineFloorTile(0, 0)   # Dirt
    check not map.isMineFloorTile(1, 2)   # Stone hidden by a Front tile
    check not map.isMineFloorTile(3, 0)   # Ladder sprite: reserved
    check map.isMineFloorTile(2, 2)

  test "special Buildings tiles and map ladder are recorded":
    let map = mineMapFixture()
    let floor = createMineFloorForMap(2, map, 1'u32, 12345'u64)
    check floor.width == 4 and floor.height == 4
    check floor.mapLadder == some((x: 3, y: 0))
    check floor.exitTile == some((x: 2, y: 3))
    check floor.elevatorTile == some((x: 0, y: 3))
    # The map's ladder wins over the generated one.
    check floor.ladder == floor.mapLadder
    check floor.ladderKind == lkLadder
    for obj in floor.objects:
      check not (obj.x == 3 and obj.y == 0)
      check not (obj.x == 2 and obj.y == 3)
      check not (obj.x == 0 and obj.y == 3)

  test "a map without a ladder keeps the generated ladder path":
    var map = mineMapFixture()
    # Clear the ladder Buildings tile.
    map.layers[map.layerIndex["Buildings"]].tiles[3] = 0
    let floor = createMineFloorForMap(2, map, 1'u32, 12345'u64)
    check floor.mapLadder.isNone
    check floor.exitTile.isSome

  test "layout map paths match MineShaft.loadLevel layout numbers":
    check mineMapPath("/assets", 1) == "/assets/maps/Mines/1.json"
    check mineMapPath("/assets", 30) == "/assets/maps/Mines/10.json"
    check mineMapPath("/assets", 40) == "/assets/maps/Mines/10.json"
    check mineMapPath("/assets", 120) == "/assets/maps/Mines/120.json"
    # No dump behind this root: the caller falls back to stand-in geometry.
    check loadMineMap("/nonexistent-sdv-root", 1).isNone

  test "staged level maps parse and generate on their real tiles":
    let root = "build/ps3/run/assets"
    if fileExists(root & "/maps/Mines/1.json"):
      let loaded = loadMineMap(root, 1)
      check loaded.isSome
      let map = loaded.get
      check map.width == 20 and map.height == 20
      let floor = createMineFloorForMap(1, map, 1'u32, 12345'u64)
      check floor.exitTile.isSome
      for obj in floor.objects:
        check map.isMineFloorTile(obj.x, obj.y)
      check floor.stonesLeft ==
        floor.objects.countIt(it.kind == moStone)
    if fileExists(root & "/maps/Mines/120.json"):
      let loaded = loadMineMap(root, 120)
      check loaded.isSome
      check loaded.get.width == 20 and loaded.get.height == 16
      let floor = createMineFloorForMap(120, loaded.get, 1'u32, 12345'u64)
      check floor.area == 80
      check floor.challengeStatueTile.isSome

  test "elevator menu cursor and selection":
    var state = initMineState()
    state.reachMineLevel(23)
    check elevatorFloors(state.lowestLevelReached) == @[0, 5, 10, 15, 20]
    state.openElevatorMenu()
    check state.elevatorOpen
    check state.selectedElevatorFloor() == some(0)
    state.moveElevatorCursor(2)
    check state.selectedElevatorFloor() == some(10)
    check state.chooseElevatorFloor() == some(10)
    check not state.elevatorOpen
    check state.selectedElevatorFloor().isNone
    # Cursor starts on the current floor when that floor is listed.
    state.mineLevel = 15
    state.openElevatorMenu()
    check state.selectedElevatorFloor() == some(15)
    state.moveElevatorCursor(-10)
    check state.selectedElevatorFloor() == some(0)
    state.moveElevatorCursor(10)
    check state.selectedElevatorFloor() == some(20)
    # Beyond level 120 the menu still caps at the bottom floor.
    state.lowestLevelReached = 200
    state.closeElevatorMenu()
    state.openElevatorMenu()
    check elevatorFloors(state.lowestLevelReached)[^1] == MineBottomLevel
