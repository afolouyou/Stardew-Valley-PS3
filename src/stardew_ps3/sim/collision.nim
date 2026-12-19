## Tile collision shared by the host build and the PS3 runtime. The rules are
## ported from GameLocation.isTilePassable/isTilePassable(Rectangle), including
## its corner-sampling behavior rather than a more permissive approximation.

import ../content/map
import ./model
import std/[sets, tables]

type
  Rect* = object
    x*, y*, w*, h*: int

  Direction* = enum
    Up = 0
    Right = 1
    Down = 2
    Left = 3

const
  TileSize* = 64
  FarmerBoxOffsetX* = 8
  FarmerBoxWidth* = 48
  FarmerBoxHeight* = 32

proc rect*(x, y, w, h: int): Rect =
  Rect(x: x, y: y, w: w, h: h)

proc right*(r: Rect): int =
  r.x + r.w

proc bottom*(r: Rect): int =
  r.y + r.h

proc farRight*(r: Rect): int =
  r.x + r.w - 1

proc farBottom*(r: Rect): int =
  r.y + r.h - 1

proc center*(r: Rect): tuple[x, y: int] =
  (r.x + r.w div 2, r.y + r.h div 2)

proc standingTile*(r: Rect): tuple[x, y: int] =
  let center = r.center
  (center.x div TileSize, center.y div TileSize)

proc buildingCollisionMap*(buildingType: string): seq[string] =
  ## Vanilla Data/Buildings collision maps for the buildings that can occur on
  ## the standard farm. An empty result means every occupied tile is blocked.
  case buildingType
  of "Farmhouse":
    @["XXXXXXXXX", "XXXXXXXXX", "XXXXXXXXX", "XOOOOOOOX", "XXXXOOOXXX"]
  of "Pet Bowl":
    @["OX", "OO"]
  else:
    @[]

proc isBuildingPassable*(buildings: seq[BuildingState],
                         tileX, tileY: int): bool =
  for building in buildings:
    let rx = tileX - building.tileX
    let ry = tileY - building.tileY
    if rx < 0 or ry < 0 or rx >= building.tilesWide or
       ry >= building.tilesHigh:
      continue
    let collision = buildingCollisionMap(building.buildingType)
    if collision.len == 0:
      return false
    if ry < collision.len and rx < collision[ry].len:
      return collision[ry][rx] != 'X'
    return true
  true

proc buildingOccupies*(buildings: seq[BuildingState],
                       tileX, tileY: int): bool =
  ## Building.occupiesTile: the tile lies inside the building footprint.
  ## Vanilla also expands the footprint by tile-property radii (doors,
  ## kitchens); the port builds from save data only and does not model those.
  for building in buildings:
    if tileX >= building.tileX and tileY >= building.tileY and
       tileX < building.tileX + building.tilesWide and
       tileY < building.tileY + building.tilesHigh:
      return true
  false

proc isChestTileBlocked*(chests: seq[ChestState], locationName: string,
                         tileX, tileY: int): bool =
  ## A placed Chest is an Object, so its tile is solid
  ## (GameLocation.cs:2514-2919). Chests carry the location they were saved
  ## in, so FarmHouse chests never block the Farm at the same coordinates.
  for chest in chests:
    if chest.location == locationName and chest.tileX == tileX and
       chest.tileY == tileY:
      return true
  false

proc isFurnitureTileBlocked*(furniture: seq[FurnitureState],
                             tileX, tileY: int): bool =
  ## Furniture blocks the tiles under its bounding box
  ## (Furniture.getBoundingBox, Furniture.cs:760-840).
  for item in furniture:
    let px = tileX * TileSize + TileSize div 2
    let py = tileY * TileSize + TileSize div 2
    if px >= item.boxX and px < item.boxX + item.boxW and
       py >= item.boxY and py < item.boxY + item.boxH:
      return true
  false

proc isTilePassable*(map: GameMap, tileX, tileY: int,
                     swimming = false): bool =
  if not map.isTileOnMap(tileX, tileY):
    return false
  # GameLocation.isTilePassable rejects water before it looks at the Back
  # Passable key. Bridges are ordinary non-water Back/Buildings tiles, so
  # this keeps their walkable centers open while blocking the river.
  # A swimming farmer (bath house pool, Farmer.swimming) can cross water;
  # every other caller keeps the default and the dry-land rule.
  if not swimming and
     (map.hasTileProperty("Back", tileX, tileY, "Water") or
      map.hasTileProperty("Buildings", tileX, tileY, "Water")):
    return false
  let back = map.tileAt("Back", tileX, tileY)
  if back.present and
     (map.tileProperties(back).hasKey("Passable") or
      map.hasLayerTileProperty("Back", tileX, tileY, "Passable")):
    return false
  # An open door is walkable even though its Buildings-layer sprite is opaque
  # and has no Shadow/Passable marker. The map's Doors property is the
  # authoritative list (x y ...); the port has no per-door open state yet, so
  # these tiles are treated as open, matching the shop's daytime hours.
  if map.doors.contains((tileX, tileY)):
    return true
  let buildings = map.tileAt("Buildings", tileX, tileY)
  if buildings.present:
    let props = map.tileProperties(buildings)
    if not props.hasKey("Shadow") and not props.hasKey("Passable") and
       not map.hasLayerTileProperty("Buildings", tileX, tileY, "Shadow") and
       not map.hasLayerTileProperty("Buildings", tileX, tileY, "Passable"):
      return false
  true

proc isPointPassable*(map: GameMap, pixelX, pixelY: int): bool =
  map.isTilePassable(pixelX div TileSize, pixelY div TileSize)

proc isRectPassable*(map: GameMap, box: Rect): bool =
  ## GameLocation.isTilePassable(Rectangle) tests four corners: top-left,
  ## bottom-right, bottom-left, then top-right.
  map.isPointPassable(box.x, box.y) and
    map.isPointPassable(box.right, box.bottom) and
    map.isPointPassable(box.x, box.bottom) and
    map.isPointPassable(box.right, box.y)

proc farmerBox*(positionX, positionY: int): Rect =
  rect(positionX + FarmerBoxOffsetX, positionY,
       FarmerBoxWidth, FarmerBoxHeight)

proc tileForStanding*(positionX, positionY: int): tuple[x, y: int] =
  farmerBox(positionX, positionY).standingTile

proc frontTile*(positionX, positionY: int, facing: Direction): tuple[x, y: int] =
  result = tileForStanding(positionX, positionY)
  case facing
  of Up: dec result.y
  of Right: inc result.x
  of Down: inc result.y
  of Left: dec result.x

proc directionVector*(facing: Direction): tuple[x, y: int] =
  case facing
  of Up: (0, -1)
  of Right: (1, 0)
  of Down: (0, 1)
  of Left: (-1, 0)
