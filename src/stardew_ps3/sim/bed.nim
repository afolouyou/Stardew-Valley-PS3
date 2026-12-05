## Pure vanilla single-bed geometry (BedFurniture.cs). No world/save/UI.
##
## The FarmHouse bed is a BedFurniture with bedType Single. Its Sleep tile is
## the GetBedSpot tile (origin + 1,1); waking places the farmer on that spot,
## shifted one tile left when the tile left of the bed is clear, and always
## adds Y+32 with facing right (left-clear) or left (left-blocked). Double,
## child and spouse/disconnect wake-up variants are intentionally deferred.

import ./[collision, model]

proc getBedSpot*(bed: FurnitureState): tuple[x, y: int] =
  ## BedFurniture.GetBedSpot: one tile right and one row below the origin.
  (bed.tileX + 1, bed.tileY + 1)

proc isBedTile*(bed: FurnitureState, tx, ty: int): bool =
  ## DoesTileHaveProperty("Bed", "Back"): the row below the bed origin,
  ## across the bed's bounding-box width (the FarmHouse bed is 2 tiles wide).
  let width = max(1, bed.boxW div TileSize)
  ty == bed.tileY + 1 and tx >= bed.tileX and tx < bed.tileX + width

proc isSleepTile*(bed: FurnitureState, tx, ty: int): bool =
  ## TouchAction Sleep on a single bed: the GetBedSpot tile.
  let spot = bed.getBedSpot
  tx == spot.x and ty == spot.y

proc shiftPositionForBed*(
    bed: FurnitureState,
    canPlaceAt: proc(tx, ty: int): bool): tuple[x, y, facing: int] =
  ## BedFurniture.ShiftPositionForBed for a single bed. Start at the bed spot;
  ## move one tile left and face right when the tile left of the bed is clear,
  ## otherwise stay on the spot facing left. Vanilla always adds Y+32.
  let spot = bed.getBedSpot
  var x = spot.x * TileSize
  let y = spot.y * TileSize + 32
  var facing = ord(Left)
  if canPlaceAt(bed.tileX - 1, bed.tileY + 1):
    x -= TileSize
    facing = ord(Right)
  (x, y, facing)
