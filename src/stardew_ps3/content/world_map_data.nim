## Data/WorldMap loader for the GameMenu Map tab.
##
## Vanilla builds the world map from `Data/WorldMap`
## (WorldMapManager.cs, MapRegion.cs, MapAreaPosition.cs): each region names a
## base texture plus a pixel area, and each area carries tooltips and
## location positions. `build/ps3/run/assets/data/world_map.json` is an offline
## conversion of that dictionary (region -> BaseTexture/MapAreas, with the
## MonoGame Rectangle objects reduced to X/Y/Width/Height). The parser below
## also accepts the full serialized shape, since it only reads those keys.
##
## Coordinates in this file are *world-map pixels*, the native resolution of
## LooseSprites/map (300x180 for the Valley base, source rect from the data).
## The renderer scales them into its map rect; nothing here knows about the
## screen.
##
## Vanilla anchors: MapPage.cs:299-345 draws the base texture and area
## textures; MapAreaPosition.cs:105-170 maps a location tile to a map pixel;
## MapPage.cs:126-170 turns tooltips into clickable areas.

import std/[json, options, os, strutils, tables]

type
  MapRect* = object
    ## One xTile/MonoGame Rectangle as serialized by assetdump (X, Y, Width,
    ## Height). An empty rect (width/height 0) means "not set".
    x*, y*, w*, h*: int

  WorldMapTexture* = object
    ## One BaseTexture entry: the atlas name plus where to read and draw it.
    texture*: string
    source*: MapRect
    mapArea*: MapRect

  WorldMapTooltip* = object
    ## One clickable label on the map (WorldMapTooltipData).
    id*: string
    text*: string
    area*: MapRect

  WorldMapPosition* = object
    ## One in-game location mapped onto the region (WorldMapAreaPositionData).
    id*: string
    locationName*: string
    locationNames*: seq[string]
    tileArea*: MapRect
    mapArea*: MapRect

  WorldMapArea* = object
    ## One section of a region (WorldMapAreaData).
    id*: string
    area*: MapRect
    scrollText*: string
    tooltips*: seq[WorldMapTooltip]
    positions*: seq[WorldMapPosition]

  WorldMapRegion* = object
    ## One map region: "Valley" or "GingerIsland" in 1.6.
    id*: string
    baseTextures*: seq[WorldMapTexture]
    areas*: seq[WorldMapArea]

  WorldMapData* = object
    regions*: seq[WorldMapRegion]

  MapTooltipRef* = object
    ## A tooltip flattened out of its area, ready for cursor navigation.
    region*: int
    areaIndex*: int
    tooltipIndex*: int
    areaId*: string
    id*: string
    text*: string
    rect*: MapRect

  MapPoint* = object
    ## A resolved position on one region's map, in map pixels.
    region*: int
    x*, y*: int

proc isEmpty*(r: MapRect): bool =
  r.w <= 0 or r.h <= 0

proc contains*(r: MapRect, x, y: int): bool =
  not r.isEmpty and x >= r.x and y >= r.y and
    x < r.x + r.w and y < r.y + r.h

proc centerX*(r: MapRect): int = r.x + r.w div 2
proc centerY*(r: MapRect): int = r.y + r.h div 2

proc parseMapRect(node: JsonNode): MapRect =
  ## Reads the X/Y/Width/Height keys of a serialized Rectangle. Missing nodes
  ## and the extra MonoGame properties (Left, Right, Center, ...) are ignored.
  if node.isNil or node.kind != JObject:
    return
  template field(name: string): int =
    if node.hasKey(name) and node[name].kind == JInt: node[name].getInt
    else: 0
  MapRect(x: field("X"), y: field("Y"), w: field("Width"), h: field("Height"))

proc localizedToken(text: string, strings: Table[string, string]): string =
  ## Replaces every [LocalizedText Asset\Path:Key] token the strings table
  ## knows. Unknown tokens become "" so callers can fall back to an id instead
  ## of printing the raw token.
  result = ""
  var rest = text
  while rest.len > 0:
    let start = rest.find("[LocalizedText ")
    if start < 0:
      result.add rest
      break
    result.add rest[0 ..< start]
    let finish = rest.find(']', start)
    if finish < 0:
      result.add rest[start .. ^1]
      break
    let body = rest[start + len("[LocalizedText ") ..< finish]
    let colon = body.find(':')
    if colon > 0:
      let asset = body[0 ..< colon]
      let key = body[colon + 1 .. ^1]
      if strings.hasKey(asset & ":" & key):
        result.add strings[asset & ":" & key]
      elif strings.hasKey(key):
        result.add strings[key]
      # else: drop the token; the page shows the area id.
    rest = rest[finish + 1 .. ^1]

proc parseWorldMap*(root: JsonNode,
                    strings: Table[string, string] = initTable[
                      string, string]()): WorldMapData =
  ## `{"Valley": {"BaseTexture": [...], "MapAreas": [...]}, ...}` to typed data.
  if root.isNil or root.kind != JObject:
    return
  for regionId, regionNode in root:
    if regionNode.kind != JObject:
      continue
    var region = WorldMapRegion(id: regionId)
    if regionNode.hasKey("BaseTexture") and
       regionNode["BaseTexture"].kind == JArray:
      for texNode in regionNode["BaseTexture"]:
        if texNode.kind != JObject:
          continue
        region.baseTextures.add WorldMapTexture(
          texture: if texNode.hasKey("Texture") and
                      texNode["Texture"].kind == JString:
                     texNode["Texture"].getStr.replace('\\', '/')
                   else: "",
          source: parseMapRect(if texNode.hasKey("SourceRect"):
                                 texNode["SourceRect"] else: nil),
          mapArea: parseMapRect(if texNode.hasKey("MapPixelArea"):
                                  texNode["MapPixelArea"] else: nil))
    if regionNode.hasKey("MapAreas") and regionNode["MapAreas"].kind == JArray:
      for areaNode in regionNode["MapAreas"]:
        if areaNode.kind != JObject:
          continue
        var area = WorldMapArea(
          id: if areaNode.hasKey("Id") and areaNode["Id"].kind == JString:
                areaNode["Id"].getStr else: "",
          area: parseMapRect(if areaNode.hasKey("PixelArea"):
                               areaNode["PixelArea"] else: nil))
        if areaNode.hasKey("ScrollText") and
           areaNode["ScrollText"].kind == JString:
          area.scrollText = localizedToken(areaNode["ScrollText"].getStr,
                                           strings)
        if areaNode.hasKey("Tooltips") and
           areaNode["Tooltips"].kind == JArray:
          for tooltipNode in areaNode["Tooltips"]:
            if tooltipNode.kind != JObject:
              continue
            area.tooltips.add WorldMapTooltip(
              id: if tooltipNode.hasKey("Id") and
                     tooltipNode["Id"].kind == JString:
                    tooltipNode["Id"].getStr else: "Default",
              text: if tooltipNode.hasKey("Text") and
                       tooltipNode["Text"].kind == JString:
                      localizedToken(tooltipNode["Text"].getStr, strings)
                    else: "",
              area: parseMapRect(if tooltipNode.hasKey("PixelArea"):
                                   tooltipNode["PixelArea"] else: nil))
        if areaNode.hasKey("WorldPositions") and
           areaNode["WorldPositions"].kind == JArray:
          for posNode in areaNode["WorldPositions"]:
            if posNode.kind != JObject:
              continue
            var pos = WorldMapPosition(
              id: if posNode.hasKey("Id") and posNode["Id"].kind == JString:
                    posNode["Id"].getStr else: "",
              locationName: if posNode.hasKey("LocationName") and
                               posNode["LocationName"].kind == JString:
                              posNode["LocationName"].getStr else: "",
              tileArea: parseMapRect(if posNode.hasKey("TileArea"):
                                       posNode["TileArea"] else: nil),
              mapArea: parseMapRect(if posNode.hasKey("MapPixelArea"):
                                      posNode["MapPixelArea"] else: nil))
            if posNode.hasKey("LocationNames") and
               posNode["LocationNames"].kind == JArray:
              for nameNode in posNode["LocationNames"]:
                if nameNode.kind == JString:
                  pos.locationNames.add nameNode.getStr
            area.positions.add pos
        region.areas.add area
    result.regions.add region

proc loadWorldMap*(path: string,
                   strings: Table[string, string] = initTable[
                     string, string]()): WorldMapData =
  ## Optional at runtime: a missing or malformed world_map.json leaves the map
  ## page on its location/warp list fallback.
  if not fileExists(path):
    return
  try:
    result = parseWorldMap(parseFile(path), strings)
  except CatchableError:
    result = WorldMapData()

proc regionCount*(data: WorldMapData): int = data.regions.len

proc regionIndex*(data: WorldMapData, id: string): int =
  ## Exact id match, -1 when absent.
  for i, region in data.regions:
    if region.id == id:
      return i
  -1

proc regionAt*(data: WorldMapData, index: int): WorldMapRegion =
  if index >= 0 and index < data.regions.len: data.regions[index]
  else: WorldMapRegion()

proc baseTexture*(region: WorldMapRegion): WorldMapTexture =
  if region.baseTextures.len > 0: region.baseTextures[0]
  else: WorldMapTexture()

proc tooltipRefs*(data: WorldMapData, regionIndex: int): seq[MapTooltipRef] =
  ## Every tooltip of one region in data order. The absolute rect is the
  ## tooltip's own PixelArea, else its area's PixelArea (MapAreaTooltip.cs:37-
  ## 50), both already in region pixels.
  let region = data.regionAt(regionIndex)
  for ai, area in region.areas:
    for ti, tooltip in area.tooltips:
      var rect = tooltip.area
      if rect.isEmpty:
        rect = area.area
      result.add MapTooltipRef(
        region: regionIndex, areaIndex: ai, tooltipIndex: ti,
        areaId: area.id, id: tooltip.id,
        text: if tooltip.text.len > 0: tooltip.text
              elif area.scrollText.len > 0: area.scrollText
              else: area.id & (if tooltip.id != "Default": "/" & tooltip.id
                               else: ""),
        rect: rect)

proc matchesLocation(pos: WorldMapPosition, locationName: string): bool =
  if pos.locationName.len > 0 and pos.locationName != locationName:
    return false
  if pos.locationNames.len > 0 and locationName notin pos.locationNames:
    return false
  true

proc positionPixel(area: WorldMapArea, pos: WorldMapPosition,
                   tileX, tileY, mapWidth, mapHeight: int): MapPoint =
  ## MapAreaPosition.GetMapPixelPosition (MapAreaPosition.cs:105-170): an
  ## empty position rect falls back to the area, a <=1 px rect is a fixed
  ## point, otherwise the tile is interpolated inside TileArea (or the whole
  ## map when the area is unset or larger than the map).
  var rect = pos.mapArea
  if rect.isEmpty:
    rect = area.area
  if rect.w <= 1 and rect.h <= 1:
    return MapPoint(x: rect.x, y: rect.y)
  var zone = pos.tileArea
  if zone.isEmpty or (mapWidth > 0 and zone.x + zone.w > mapWidth) or
     (mapHeight > 0 and zone.y + zone.h > mapHeight):
    zone = MapRect(x: 0, y: 0,
                   w: max(zone.w, mapWidth), h: max(zone.h, mapHeight))
  let ratioX =
    if zone.w <= 1: 0.5
    else: min(1.0, max(0.0,
      float64(tileX - zone.x) / float64(zone.w - 1)))
  let ratioY =
    if zone.h <= 1: 0.5
    else: min(1.0, max(0.0,
      float64(tileY - zone.y) / float64(zone.h - 1)))
  MapPoint(x: rect.x + int(ratioX * float64(rect.w)),
           y: rect.y + int(ratioY * float64(rect.h)))

proc playerPoint*(data: WorldMapData, locationName: string,
                  tileX, tileY, mapWidth = 0, mapHeight = 0): Option[MapPoint] =
  ## First region/area/position matching the location and tile, mirroring
  ## WorldMapManager.GetPositionDataWithoutFallback's search order.
  ## Positions with no location name are context-only rows (their
  ## LocationContext is not part of the trimmed dump), so they are kept as a
  ## fallback and never shadow an explicit name match.
  var fallback: Option[MapPoint]
  for ri, region in data.regions:
    for area in region.areas:
      for pos in area.positions:
        if not pos.matchesLocation(locationName):
          continue
        if not pos.tileArea.isEmpty and
           not pos.tileArea.contains(tileX, tileY):
          continue
        var point = positionPixel(area, pos, tileX, tileY, mapWidth, mapHeight)
        point.region = ri
        if pos.locationName.len > 0 or pos.locationNames.len > 0:
          return some(point)
        if fallback.isNone:
          fallback = some(point)
  fallback

proc areaTooltipAt*(data: WorldMapData, regionIndex, x, y: int): int =
  ## Index into tooltipRefs of the tooltip containing a map pixel, -1 when
  ## none. Later tooltips win, matching the clickable list's last match.
  let refs = data.tooltipRefs(regionIndex)
  result = -1
  for i, refItem in refs:
    if refItem.rect.contains(x, y):
      result = i
