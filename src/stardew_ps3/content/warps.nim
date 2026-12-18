## Map warp parsing and edge/tile matching. Stardew stores warps as a flat
## "sourceX sourceY TargetMap targetX targetY" sequence on the map Warp
## property. A source outside the map bounds is an edge warp: the player has
## to stand against that edge and hold the outward direction.

import std/[options, strutils]
import ./map
import ../sim/collision

type
  MapWarp* = object
    sourceX*, sourceY*: int
    targetName*: string
    targetX*, targetY*: int

proc parseWarps*(map: GameMap): seq[MapWarp] =
  let parts = map.splitMapProperty("Warp")
  var i = 0
  while i + 4 < parts.len:
    try:
      result.add MapWarp(
        sourceX: parseInt(parts[i]),
        sourceY: parseInt(parts[i + 1]),
        targetName: parts[i + 2],
        targetX: parseInt(parts[i + 3]),
        targetY: parseInt(parts[i + 4])
      )
    except ValueError:
      discard
    i += 5

proc boxTouches(warp: MapWarp, box: Rect): bool =
  ## GameLocation.isCollidingWithWarp (GameLocation.cs:2137-2161) matches the
  ## source column against either vertical edge of the rectangle and the source
  ## row against either horizontal edge. Right/Bottom are exclusive, so the
  ## corner tile is included exactly as vanilla's position.Right / 64 does.
  (warp.sourceX == box.x div TileSize or
   warp.sourceX == box.right div TileSize) and
  (warp.sourceY == box.y div TileSize or
   warp.sourceY == box.bottom div TileSize)

proc matches*(warp: MapWarp, mapWidth, mapHeight, positionX, positionY: int,
              up, down, left, right: bool, lookahead = 0): bool =
  ## Inside-map warps use vanilla's next-position rectangle test: the farmer
  ## warps when the source tile touches any edge of the box, not only when the
  ## box center's standing tile is the source. `lookahead` is
  ## ceil(Farmer.getMovementSpeed()) from Farmer.nextPosition
  ## (Farmer.cs:8148-8166); MovePositionImpl checks it before collision
  ## (Farmer.cs:8583-8597). Edge warps keep the original against-the-edge rule
  ## because their source coordinates lie outside the map bounds.
  let box = farmerBox(positionX, positionY)
  let standing = tileForStanding(positionX, positionY)
  if warp.sourceX >= 0 and warp.sourceX < mapWidth and
     warp.sourceY >= 0 and warp.sourceY < mapHeight:
    # With no direction held there is no next position to test. Preserve the
    # port's existing tile trigger for the frame where the player stops on the
    # source, but avoid firing from an adjacent tile merely because the box
    # edge overlaps it.
    if not (up or down or left or right):
      return standing.x == warp.sourceX and standing.y == warp.sourceY
    if warp.boxTouches(box):
      return true
    if lookahead > 0:
      if up and warp.boxTouches(farmerBox(positionX, positionY - lookahead)):
        return true
      if down and warp.boxTouches(farmerBox(positionX, positionY + lookahead)):
        return true
      if left and warp.boxTouches(farmerBox(positionX - lookahead, positionY)):
        return true
      if right and warp.boxTouches(farmerBox(positionX + lookahead, positionY)):
        return true
    return false
  if warp.sourceX < 0:
    return left and box.x <= FarmerBoxOffsetX and
      standing.y == warp.sourceY
  if warp.sourceX >= mapWidth:
    return right and box.right >= mapWidth * TileSize - 8 and
      standing.y == warp.sourceY
  if warp.sourceY < 0:
    return up and box.y <= 0 and
      standing.x == warp.sourceX
  if warp.sourceY >= mapHeight:
    return down and box.bottom >= mapHeight * TileSize - 8 and
      standing.x == warp.sourceX
  false

proc findWarp*(warps: seq[MapWarp], mapWidth, mapHeight, positionX,
               positionY: int, up, down, left, right: bool,
               lookahead = 0): Option[MapWarp] =
  for warp in warps:
    if warp.matches(mapWidth, mapHeight, positionX, positionY,
                    up, down, left, right, lookahead):
      return some(warp)
  none(MapWarp)

proc interiorDoorArrival*(map: GameMap): Option[tuple[x, y: int]] =
  ## Where a building's human door puts the farmer inside its interior.
  ## Building.checkAction warps to `indoors.warps[0]` one tile above its
  ## source (Building.cs:947-963); updateInteriorWarps points that warp back at
  ## the human door (Building.cs:1799-1816). Returns none when the interior
  ## has no warp rows.
  let warps = parseWarps(map)
  if warps.len == 0:
    return none(tuple[x, y: int])
  some((warps[0].sourceX, warps[0].sourceY - 1))
