## Player movement extracted verbatim from sim/world.nim (Wave 0.5 Lane C).
## Covers facing helpers, collision-gated stepping, and per-tick direction
## resolution. Zero behavior change; the speed*60*dt deviation pinned by
## tests/test_characterization.nim is carried over untouched.
##
## Leaf module: imports ./types for FarmWorld/PlayerInput and ./collision for
## Direction/TileSize/farmerBox/Rect/directionVector/isTilePassable/
## isBuildingPassable; NEVER redefines shared types. Keep presentation-free.

import std/options
import ./[collision, model, types]

proc facing*(world: FarmWorld): Direction =
  case world.state.farmer.facing
  of 0: Up
  of 1: Right
  of 2: Down
  else: Left

proc setFacing*(world: FarmWorld, direction: Direction) =
  world.state.farmer.facing = ord(direction)

proc playerBox*(world: FarmWorld): Rect =
  farmerBox(int(world.state.farmer.positionX), int(world.state.farmer.positionY))

proc isTilePassable*(world: FarmWorld, tx, ty: int): bool =
  world.map.isTilePassable(tx, ty) and
    isBuildingPassable(world.state.buildings, tx, ty)

proc isRectPassable*(world: FarmWorld, box: Rect): bool =
  world.isTilePassable(box.x div TileSize, box.y div TileSize) and
    world.isTilePassable(box.right div TileSize, box.bottom div TileSize) and
    world.isTilePassable(box.x div TileSize, box.bottom div TileSize) and
    world.isTilePassable(box.right div TileSize, box.y div TileSize)

proc movePlayer*(world: FarmWorld, direction: Direction,
                 distance: float64): bool =
  ## Character.MovePosition for the keyboard controller: try the whole step and
  ## stop if the destination rectangle hits a blocked tile.
  let vector = directionVector(direction)
  let currentX = world.state.farmer.positionX
  let currentY = world.state.farmer.positionY
  let nextX = int(currentX + float32(float64(vector.x) * distance))
  let nextY = int(currentY + float32(float64(vector.y) * distance))
  if world.isRectPassable(farmerBox(nextX, nextY)):
    world.state.farmer.positionX = float32(nextX)
    world.state.farmer.positionY = float32(nextY)
    world.setFacing(direction)
    return true
  world.setFacing(direction)
  false

proc updateMovement*(world: FarmWorld, input: PlayerInput,
                     dt: float64) =
  var direction: Option[Direction]
  if input.up: direction = some(Up)
  elif input.right: direction = some(Right)
  elif input.down: direction = some(Down)
  elif input.left: direction = some(Left)
  if direction.isNone:
    return
  # DEVIATION pinned by characterization tests: speed*60*dt instead of vanilla
  # speed*0.066*elapsedMs (Farmer.cs:8063-8082). Wave 1 flips it deliberately.
  let distance = float64(world.state.farmer.speed) * 60.0 * dt
  discard world.movePlayer(direction.get, distance)