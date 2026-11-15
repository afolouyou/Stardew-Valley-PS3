## Player movement extracted verbatim from sim/world.nim (Wave 0.5 Lane C).
## Covers facing helpers, collision-gated stepping, and per-tick direction
## resolution. Zero behavior change; the speed*60*dt deviation pinned by
## tests/test_characterization.nim is carried over untouched.
##
## Leaf module: imports ./types for FarmWorld/PlayerInput and ./collision for
## Direction/TileSize/farmerBox/Rect/directionVector/isTilePassable/
## isBuildingPassable; NEVER redefines shared types. Keep presentation-free.

import std/options
import ./[collision, crops, model, types]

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
  ## GameLocation.isCollidingPosition tests the map tiles, then buildings,
  ## then living characters (NPCs/animals) in order (GameLocation.cs:2514-2919).
  ## Wave 2 adds the NPC branch via an injected predicate so this module never
  ## imports npc_facade (which pulls std/json + std/tables transitively through
  ## content/npc). A nil blocker means "no NPCs block", the pre-Wave-2 behavior.
  if not world.map.isTilePassable(tx, ty):
    return false
  if not isBuildingPassable(world.state.buildings, tx, ty):
    return false
  # Object.IsWeeds/IsTwig/IsBreakableStone all fall through to the default
  # false of Object.isPassable (Object.cs:2932-3046), so every litter object
  # blocks its tile.
  if world.state.farm.objectIndexAt(tx, ty) >= 0:
    return false
  if not world.npcBlocker.isNil and world.npcBlocker(tx, ty):
    return false
  true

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

const
  MovementMultiplier* = 0.066   ## Farmer.movementMultiplier (Farmer.cs:8071).
  DiagonalFactor* = 0.707       ## movementDirections.Count > 1 scaling
                                ## (Farmer.cs:8074-8077).
  WalkSpeed* = 2                ## Farmer.base.speed when not running
                                ## (Farmer.cs:2694, :2710).
  RunSpeed* = 5                 ## Farmer.runningSpeed (Farmer.cs:99, :2701-2706).

proc effectiveSpeed(input: PlayerInput): int =
  ## Farmer.Update sets base.speed to 5 while the run button is held and autoRun
  ## is off, otherwise 2 (Farmer.cs:2694-2710). The port keeps speed on the save
  ## for compatibility but resolves the live value from input here so walk/run
  ## behave like vanilla without mutating persisted state every tick.
  if input.running: RunSpeed else: WalkSpeed

proc updateMovement*(world: FarmWorld, input: PlayerInput,
                     dt: float64) =
  # Count active axes first: vanilla multiplies by 0.707 when more than one
  # direction is held (Farmer.cs:8074-8077), then picks a single facing via the
  # same up>right>down>left priority the old elif chain encoded.
  var axisCount = 0
  if input.up or input.down: inc axisCount
  if input.left or input.right: inc axisCount
  var direction: Option[Direction]
  if input.up: direction = some(Up)
  elif input.right: direction = some(Right)
  elif input.down: direction = some(Down)
  elif input.left: direction = some(Left)
  if direction.isNone:
    return
  # Vanilla formula: max(1, speed * 0.066 * elapsedMs) with the diagonal factor
  # applied afterwards (Farmer.cs:8071-8082). At 60 Hz (dt=1/60, elapsedMs~=16.67)
  # this yields ~2.2 px/frame walking and ~5.5 px/frame running, matching PC.
  let elapsedMs = dt * 1000.0
  var distance = max(1.0, float64(effectiveSpeed(input)) *
                     MovementMultiplier * elapsedMs)
  if axisCount > 1:
    distance *= DiagonalFactor
  discard world.movePlayer(direction.get, distance)