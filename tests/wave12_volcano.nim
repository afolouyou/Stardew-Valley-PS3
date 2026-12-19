## Wave 12: Volcano Dungeon layout decode + generated floor map.

import std/[options, tables, unittest]
import stardew_ps3/content/[locations_data, map]
import stardew_ps3/render/[texture, volcano_view]
import stardew_ps3/sim/[collision, volcano]

const Cell = 64

proc solidTexture(width, height: int): Texture =
  result.width = width
  result.height = height
  result.rgba = newSeq[uint8](width * height * 4)
  for i in 0 ..< width * height:
    result.rgba[i * 4 + 0] = 255
    result.rgba[i * 4 + 1] = 255
    result.rgba[i * 4 + 2] = 255
    result.rgba[i * 4 + 3] = 255

proc putPixel(texture: var Texture, x, y, r, g, b: int) =
  let offset = (y * texture.width + x) * 4
  texture.rgba[offset + 0] = uint8(r)
  texture.rgba[offset + 1] = uint8(g)
  texture.rgba[offset + 2] = uint8(b)
  texture.rgba[offset + 3] = 255

proc testLayout(): VolcanoLayout =
  ## 64x64 walled room, start bottom-left, exit top-right, one lava tile.
  var colors = newSeq[Rgb](Cell * Cell)
  for y in 0 ..< Cell:
    for x in 0 ..< Cell:
      let border = x == 0 or y == 0 or x == Cell - 1 or y == Cell - 1
      colors[y * Cell + x] =
        if border: (r: 0, g: 0, b: 0) else: (r: 255, g: 255, b: 255)
  colors[50 * Cell + 6] = (r: 0, g: 255, b: 0)
  colors[10 * Cell + 50] = (r: 255, g: 0, b: 0)
  colors[40 * Cell + 40] = (r: 0, g: 0, b: 255)
  decodeLayout(Cell, Cell, colors)

proc testTemplate(): GameMap =
  result.width = 16
  result.height = 16
  result.tileWidth = 64
  result.tileHeight = 64
  result.tileSheets.add TileSheetData(
    id: "dungeon", image: "Maps/Mines/volcano_dungeon",
    sheetWidth: 16, sheetHeight: 36, tileWidth: 16, tileHeight: 16,
    tileCount: 576,
    tileProperties: newSeq[Table[string, string]](576))

suite "wave12 volcano: layout texture decode":
  test "cell maths matches GenerateLevel":
    check volcanoLayoutCell(640, 640, 0) == (0, 0)
    check volcanoLayoutCell(640, 640, 9) == (9 * 64, 0)
    check volcanoLayoutCell(640, 640, 10) == (0, 64)
    check volcanoLayoutCell(640, 640, 57) == (7 * 64, 5 * 64)

  test "decodes markers from the selected cell":
    var texture = solidTexture(128, 64)
    # Cell 1 starts at x = 64; put a green start and red end there.
    texture.putPixel(64 + 5, 5, 0, 255, 0)
    texture.putPixel(64 + 10, 10, 255, 0, 0)
    let layout = decodeVolcanoLayout(texture, 1)
    check layout.width == 64 and layout.height == 64
    check layout.startPosition == some((x: 5, y: 5))
    check layout.endPosition == some((x: 10, y: 10))

  test "flip mirrors the cell horizontally":
    var texture = solidTexture(64, 64)
    texture.putPixel(5, 5, 0, 255, 0)
    let layout = decodeVolcanoLayout(texture, 0, flipX = true)
    check layout.startPosition == some((x: Cell - 1 - 5, y: 5))

suite "wave12 volcano: generated floor map":
  test "level 0 map is 64x64 with entrance, exit and caldera warps":
    let layout = testLayout()
    var info = VolcanoMapInfo()
    info.grid = newVolcanoGrid()
    info.startTile = layout.startPosition
    info.endTile = layout.endPosition
    var warpsOut: seq[VolcanoMapWarp]
    let map = buildVolcanoMap(testTemplate(), layout, info, 0, warpsOut)
    check map.width == 64 and map.height == 64
    check map.tileSheets.len == 1
    var targets: seq[string]
    for warp in warpsOut:
      targets.add warp.targetName
    check "IslandNorth" in targets
    check "VolcanoDungeon1" in targets
    check "Caldera" in targets
    # Entrance stairs are carved at the start marker.
    check map.tileAt("Back", 6, 50).present

  test "level 9 exit warps to the Caldera":
    let layout = testLayout()
    var info = VolcanoMapInfo()
    info.grid = newVolcanoGrid()
    info.startTile = layout.startPosition
    info.endTile = layout.endPosition
    var warpsOut: seq[VolcanoMapWarp]
    discard buildVolcanoMap(testTemplate(), layout, info, 9, warpsOut)
    var sawCaldera = false
    for warp in warpsOut:
      if warp.targetName == "Caldera":
        sawCaldera = true
    check sawCaldera

  test "lava blocks as water without a watering-can refill":
    let layout = testLayout()
    var info = VolcanoMapInfo()
    info.grid = newVolcanoGrid()
    var warpsOut: seq[VolcanoMapWarp]
    let map = buildVolcanoMap(testTemplate(), layout, info, 1, warpsOut)
    # Water lives on the Buildings tile so collision blocks it, while the
    # watering can's Back "Water" refill check stays false.
    check map.layerTileProperty("Buildings", 40, 40, "Water") == "T"
    check not map.hasTileProperty("Back", 40, 40, "Water")
    check not map.isTilePassable(40, 40)
    check map.isTilePassable(20, 20)

suite "wave12 volcano: location registry":
  test "ten volcano floors are registered":
    for level in 0 .. 9:
      let kind = LocationKind(ord(locationVolcanoDungeon0) + level)
      check locationDef(kind).name == "VolcanoDungeon" & $level
      check locationDef(kind).debugStart
      check locationForName("VolcanoDungeon" & $level) == some(kind)
      check locationForDebugName("volcanodungeon" & $level) == some(kind)

  test "Island_N's VolcanoEntrance target resolves to floor 0":
    check locationForName("VolcanoEntrance") == some(locationVolcanoDungeon0)
