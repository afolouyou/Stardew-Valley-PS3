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

proc matches*(warp: MapWarp, mapWidth, mapHeight, positionX, positionY: int,
              up, down, left, right: bool): bool =
  ## A warp inside the map fires when the farmer's standing tile is the
  ## source tile. Edge warps fire when the farmer is against that edge, on
  ## one of the source rows/columns, and pushing outward.
  let box = farmerBox(positionX, positionY)
  let standing = tileForStanding(positionX, positionY)
  if warp.sourceX >= 0 and warp.sourceX < mapWidth and
     warp.sourceY >= 0 and warp.sourceY < mapHeight:
    return standing.x == warp.sourceX and standing.y == warp.sourceY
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
               positionY: int, up, down, left, right: bool): Option[MapWarp] =
  for warp in warps:
    if warp.matches(mapWidth, mapHeight, positionX, positionY,
                    up, down, left, right):
      return some(warp)
  none(MapWarp)
