## Runtime representation of the converted Stardew map format produced by
## tools/assetdump. Rendering and collision both read this same data, so tile
## properties cannot drift between presentation and simulation.

import std/[json, strutils, tables]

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
    width*: int
    height*: int
    tileWidth*: int
    tileHeight*: int
    properties*: Table[string, string]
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
  result = initTable[string, string]()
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

  result.width = readInt(root, "width")
  result.height = readInt(root, "height")
  result.tileWidth = readInt(root, "tileWidth", 64)
  result.tileHeight = readInt(root, "tileHeight", 64)
  result.properties = readStringTable(root{"properties"})
  result.layerIndex = initTable[string, int]()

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
      sheet.tileProperties = newSeq[Table[string, string]](sheet.tileCount)
      for i in 0 ..< sheet.tileProperties.len:
        sheet.tileProperties[i] = initTable[string, string]()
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
        properties: readStringTable(layerNode{"properties"}),
        tileProperties: initTable[int, Table[string, string]]()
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
