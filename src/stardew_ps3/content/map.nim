## Runtime representation of the converted Stardew map format produced by
## tools/assetdump. Rendering and collision both read this same data, so tile
## properties cannot drift between presentation and simulation.

import std/[json, os, sets, strutils, tables]

type
  TileRef* = object
    present*: bool
    sheet*: int
    index*: int

  TileSheetData* = object
    id*: string
    image*: string
    sheetWidth*: int
    sheetHeight*: int
    tileWidth*: int
    tileHeight*: int
    tileCount*: int
    tileProperties*: seq[Table[string, string]]

  MapLayer* = object
    id*: string
    width*: int
    height*: int
    properties*: Table[string, string]
    tiles*: seq[int32]
    ## Per-tile property overrides. xTile stores these on the layer tile in
    ## addition to the shared tile-index properties; Stardew uses them for
    ## map-specific collision and actions.
    tileProperties*: Table[int, Table[string, string]]

  GameMap* = object
    ## Source map basename ("Farm", "Town", "SeedShop", ...), filled by
    ## loadMap(path). Collision code uses it to keep location-local state
    ## (Farm litter) from blocking other maps; empty for in-memory fixtures.
    name*: string
    width*: int
    height*: int
    tileWidth*: int
    tileHeight*: int
    properties*: Table[string, string]
    ## Tiles listed by the map's `Doors` property (x y ...). Vanilla treats an
    ## open door tile as walkable even though the Buildings layer carries an
    ## opaque door sprite; without this the SeedShop inner doors read as
    ## walls and the shop counter is unreachable.
    doors*: HashSet[(int, int)]
    tileSheets*: seq[TileSheetData]
    layers*: seq[MapLayer]
    layerIndex*: Table[string, int]

const
  TileCodeStride* = 65536
  EmptyTileCode* = 0

proc decodeTile*(code: int32): TileRef =
  if code <= 0:
    return TileRef(present: false)
  let value = int(code) - 1
  TileRef(
    present: true,
    sheet: value div TileCodeStride,
    index: value mod TileCodeStride
  )

proc encodeTile*(sheet, index: int): int32 =
  int32(1 + sheet * TileCodeStride + index)

proc readStringTable(node: JsonNode): Table[string, string] =
  # Leave the Table default-initialised: the first insert sizes its backing
  # seq to the actual entry count instead of reserving 32 slots up front.
  if node.isNil or node.kind != JObject:
    return
  for key, value in node:
    if value.kind == JString:
      result[key] = value.getStr
    else:
      result[key] = $value

proc readInt(node: JsonNode, key: string, default = 0): int =
  if node.isNil or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JInt: value.getInt
  of JString:
    try: parseInt(value.getStr)
    except ValueError: default
  else: default

proc readString(node: JsonNode, key: string): string =
  if node.isNil or not node.hasKey(key) or node[key].kind != JString:
    return ""
  node[key].getStr

proc parseMap*(root: JsonNode, sourceName = "<memory>"): GameMap =
  if readString(root, "format") != "sdv-map-1":
    raise newException(ValueError, "unsupported map format in " & sourceName)

  result.name = splitFile(sourceName).name
  result.width = readInt(root, "width")
  result.height = readInt(root, "height")
  result.tileWidth = readInt(root, "tileWidth", 64)
  result.tileHeight = readInt(root, "tileHeight", 64)
  result.properties = readStringTable(root{"properties"})
  result.doors = initHashSet[(int, int)]()
  let doorSpec = result.properties.getOrDefault("Doors", "")
  let doorParts = doorSpec.splitWhitespace()
  var doorIndex = 0
  while doorIndex + 1 < doorParts.len:
    try:
      result.doors.incl((parseInt(doorParts[doorIndex]),
                         parseInt(doorParts[doorIndex + 1])))
    except ValueError:
      discard
    doorIndex += 4
  # Default Table: grows on the first insert, no 32-slot reservation.

  if root.hasKey("tileSheets"):
    for sheetNode in root["tileSheets"]:
      var sheet = TileSheetData(
        id: readString(sheetNode, "id"),
        image: readString(sheetNode, "image"),
        sheetWidth: readInt(sheetNode, "sheetWidth"),
        sheetHeight: readInt(sheetNode, "sheetHeight"),
        tileWidth: readInt(sheetNode, "tileWidth", 16),
        tileHeight: readInt(sheetNode, "tileHeight", 16),
        tileCount: readInt(sheetNode, "tileCount")
      )
      # Default-initialised Tables are already empty and read-safe, and a
      # first insert grows them. Calling initTable for every tile index would
      # allocate a 32-entry backing seq per tile even when the sheet has only a
      # handful of property overrides (the biggest single heap cost of a map).
      sheet.tileProperties = newSeq[Table[string, string]](sheet.tileCount)
      if sheetNode.hasKey("tileProperties"):
        for key, propsNode in sheetNode["tileProperties"]:
          try:
            let index = parseInt(key)
            if index in 0 ..< sheet.tileCount:
              sheet.tileProperties[index] = readStringTable(propsNode)
          except ValueError:
            discard
      result.tileSheets.add sheet

  if root.hasKey("layers"):
    for layerNode in root["layers"]:
      var layer = MapLayer(
        id: readString(layerNode, "id"),
        width: readInt(layerNode, "width"),
        height: readInt(layerNode, "height"),
        properties: readStringTable(layerNode{"properties"})
      )
      layer.tiles = newSeq[int32](layer.width * layer.height)
      if layerNode.hasKey("tiles"):
        let tiles = layerNode["tiles"]
        let count = min(tiles.len, layer.tiles.len)
        for i in 0 ..< count:
          if tiles[i].kind == JInt:
            layer.tiles[i] = int32(tiles[i].getInt)
      if layerNode.hasKey("tileProperties"):
        for key, propsNode in layerNode["tileProperties"]:
          try:
            let index = parseInt(key)
            if index >= 0 and index < layer.tiles.len:
              layer.tileProperties[index] = readStringTable(propsNode)
          except ValueError:
            discard
      result.layerIndex[layer.id] = result.layers.len
      result.layers.add layer

proc loadMap*(path: string): GameMap =
  parseMap(parseFile(path), path)

proc loadMapFromString*(json: string): GameMap =
  parseMap(parseJson(json))

proc findLayer*(map: GameMap, id: string): int =
  if map.layerIndex.hasKey(id):
    map.layerIndex[id]
  else:
    -1

proc drawGroup*(layer: MapLayer): string =
  ## The layer's Draw override, or its own id when it has none. Data-only
  ## layers (Paths) fall through as their own group and are never drawn.
  if layer.properties.hasKey("Draw"):
    layer.properties["Draw"]
  else:
    layer.id

proc tileCode*(layer: MapLayer, x, y: int): int32 =
  if x < 0 or y < 0 or x >= layer.width or y >= layer.height:
    return EmptyTileCode
  layer.tiles[y * layer.width + x]

proc tileAt*(map: GameMap, layerId: string, x, y: int): TileRef =
  if not map.layerIndex.hasKey(layerId):
    return TileRef(present: false)
  decodeTile(map.layers[map.layerIndex[layerId]].tileCode(x, y))

proc tileProperties*(map: GameMap, tile: TileRef): Table[string, string] =
  if not tile.present or tile.sheet < 0 or tile.sheet >= map.tileSheets.len:
    return initTable[string, string]()
  let sheet = map.tileSheets[tile.sheet]
  if tile.index < 0 or tile.index >= sheet.tileProperties.len:
    return initTable[string, string]()
  sheet.tileProperties[tile.index]

proc hasTileProperty*(map: GameMap, layerId: string, x, y: int,
                      propertyName: string): bool =
  let tile = map.tileAt(layerId, x, y)
  if not tile.present:
    return false
  map.tileProperties(tile).hasKey(propertyName)

proc tileProperty*(map: GameMap, layerId: string, x, y: int,
                   propertyName: string): string =
  let tile = map.tileAt(layerId, x, y)
  if not tile.present:
    return ""
  let props = map.tileProperties(tile)
  if props.hasKey(propertyName):
    props[propertyName]
  else:
    ""

proc isTileOnMap*(map: GameMap, x, y: int): bool =
  x >= 0 and y >= 0 and x < map.width and y < map.height

proc splitMapProperty*(map: GameMap, name: string): seq[string] =
  if not map.properties.hasKey(name):
    return @[]
  for part in map.properties[name].splitWhitespace:
    result.add part

proc hasLayerTileProperty*(map: GameMap, layerId: string, x, y: int,
                           propertyName: string): bool =
  ## Tests a property stored directly on the layer tile, in addition to the
  ## shared tile-index properties. Vanilla checks both for passability.
  if not map.layerIndex.hasKey(layerId):
    return false
  let layer = map.layers[map.layerIndex[layerId]]
  if x < 0 or y < 0 or x >= layer.width or y >= layer.height:
    return false
  let index = y * layer.width + x
  layer.tileProperties.hasKey(index) and
    layer.tileProperties[index].hasKey(propertyName)

proc layerTileProperty*(map: GameMap, layerId: string, x, y: int,
                        propertyName: string): string =
  if not map.layerIndex.hasKey(layerId):
    return ""
  let layer = map.layers[map.layerIndex[layerId]]
  if x < 0 or y < 0 or x >= layer.width or y >= layer.height:
    return ""
  let index = y * layer.width + x
  if layer.tileProperties.hasKey(index) and
     layer.tileProperties[index].hasKey(propertyName):
    return layer.tileProperties[index][propertyName]
  ""

proc effectiveTileProperty*(map: GameMap, layerId: string, x, y: int,
                            propertyName: string): string =
  ## GameLocation first reads properties stored on the map layer tile, then
  ## falls back to the shared tile-sheet index property.  Town doors use the
  ## former; keeping this order is required for Action/TouchAction fidelity.
  result = map.layerTileProperty(layerId, x, y, propertyName)
  if result.len == 0:
    result = map.tileProperty(layerId, x, y, propertyName)

proc hasTilePropertyAnywhere*(map: GameMap, layerId: string, x, y: int,
                              propertyName: string): bool =
  ## GameLocation.doesTileHaveProperty presence test
  ## (GameLocation.cs:13203-13219): per-tile Properties first, then the
  ## shared tile-sheet index property, regardless of the stored value.
  map.hasLayerTileProperty(layerId, x, y, propertyName) or
    map.hasTileProperty(layerId, x, y, propertyName)

proc tilePassableForNpcSchedule*(map: GameMap, x, y: int): bool =
  ## PathFindController.isPositionImpassableForNPCSchedule, inverted
  ## (PathFindController.cs:513-536). The warp and terrain-feature halves
  ## live with the caller; this covers the map-driven half: the Buildings
  ## layer's Action/Passable/NPCPassable vocabulary and Back's NoPath.
  if not isTileOnMap(map, x, y):
    return false
  let buildings = map.tileAt("Buildings", x, y)
  if buildings.present:
    # TileIndexProperties first, then the per-tile Properties override
    # (PathFindController.cs:518-519; note the reverse order of
    # doesTileHaveProperty).
    var action = map.tileProperty("Buildings", x, y, "Action")
    if action.len == 0:
      action = map.layerTileProperty("Buildings", x, y, "Action")
    if action.len > 0:
      if action.startsWith("LockedDoorWarp"):
        return false
      if not (action.contains("Door") or action.contains("Passable")):
        return false
    elif not map.hasTilePropertyAnywhere("Buildings", x, y, "Passable") and
         not map.hasTilePropertyAnywhere("Buildings", x, y, "NPCPassable"):
      return false
  if map.hasTilePropertyAnywhere("Back", x, y, "NoPath"):
    return false
  true

proc scheduleTerrainBonus*(map: GameMap, x, y: int): int =
  ## getPreferenceValueForTerrainType (PathFindController.cs:539-548): lower
  ## values attract the schedule A*; only the Back layer's Type property
  ## counts, case-insensitively.
  if not isTileOnMap(map, x, y):
    return 0
  case map.effectiveTileProperty("Back", x, y, "Type").toLowerAscii
  of "stone": -7
  of "wood": -4
  of "dirt": -2
  of "grass": -1
  else: 0
