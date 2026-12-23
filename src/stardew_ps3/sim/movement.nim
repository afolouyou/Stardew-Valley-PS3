## Player movement extracted verbatim from sim/world.nim (Wave 0.5 Lane C).
## Covers facing helpers, collision-gated stepping, and per-tick direction
## resolution. Zero behavior change; the speed*60*dt deviation pinned by
## tests/test_characterization.nim is carried over untouched.
##
## Leaf module: imports ./types for FarmWorld/PlayerInput and ./collision for
## Direction/TileSize/farmerBox/Rect/directionVector/isTilePassable/
## isBuildingPassable; NEVER redefines shared types. Keep presentation-free.

import std/math
import ./[collision, crops, model, quarry, types]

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
  if not world.map.isTilePassable(tx, ty, world.swimming):
    return false
  if not isBuildingPassable(world.state.buildings, tx, ty):
    return false
  # Object.IsWeeds/IsTwig/IsBreakableStone all fall through to the default
  # false of Object.isPassable (Object.cs:2932-3046), so every litter object
  # blocks its tile. The litter lives in the Farm location, so it must only
  # block while the active map is the Farm; the save keeps the Farm objects
  # resident when the player warps to Town/SeedShop, and reusing their tile
  # coordinates there put invisible blockers on unrelated maps.
  if world.map.name == "Farm" and
     world.state.farm.objectIndexAt(tx, ty) >= 0:
    return false
  # Placed big craftables are ordinary GameLocation.objects entries, so their
  # tile is solid exactly like litter. Machine state is keyed by tile and only
  # belongs to the Farm (GameLocation.cs:2514-2919 checks objects before the
  # passable tile test). Without this the farmer walks through a Furnace and
  # the front-tile interaction can never line up.
  if world.map.name == "Farm" and
     world.state.machineIndexAt(tx, ty) >= 0:
    return false
  # Placed chests and FarmHouse furniture are Objects too: solid on their own
  # tiles (GameLocation.cs:2514-2919).
  if isChestTileBlocked(world.state.chests, world.map.name, tx, ty):
    return false
  if world.map.name == "FarmHouse" and
     isFurnitureTileBlocked(world.state.furniture, tx, ty):
    return false
  # Terrain features on the Farm: grown trees and bushes block, grass does
  # not (Tree.isPassable, Tree.cs:737-745; Bush.getBoundingBox, Bush.cs:302-320).
  if world.map.name == "Farm" and world.state.farm.blocksMovement(tx, ty):
    return false
  # Quarry stones/ores/trees spawned on Mountain block their tiles like any
  # Object or grown Tree (Mountain.cs:238-321).
  if world.map.name == "Mountain" and world.quarry.quarryBlocks(tx, ty):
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
  ## stop if the destination rectangle hits a blocked tile. The step is
  ## truncated per axis (int(delta)) rather than on the accumulated position,
  ## so a move of 2.2 px from y=208 lands on 206 (-2) instead of 205 (-3);
  ## this matches the pinned walk/run/diagonal deltas. Facing is written on
  ## both success and rejection (pinned by tests/all.nim "player movement
  ## stops at blocked corners"); updateMovement resolves the final facing
  ## from held axes afterwards, mirroring vanilla's dedicated facing pass.
  ## Vanilla keeps Position as a float and adds the full movementSpeed every
  ## tick (Farmer.cs:8600-8616), so sub-pixel deltas accumulate instead of
  ## being truncated per frame. The port used to int() the step, which made a
  ## walk 2 px/frame instead of 2.2 and a diagonal 1 px/axis instead of 1.56.
  ## The collision rectangle still samples integer pixels, exactly like
  ## isCollidingPosition(farmerBox).
  let vector = directionVector(direction)
  let deltaX = float32(vector.x) * float32(distance)
  let deltaY = float32(vector.y) * float32(distance)
  let nextX = world.state.farmer.positionX + deltaX
  let nextY = world.state.farmer.positionY + deltaY
  if world.isRectPassable(farmerBox(int(nextX), int(nextY))):
    world.state.farmer.positionX = nextX
    world.state.farmer.positionY = nextY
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
  ToolStrafeSpeed* = 2.0       ## Farmer.getMovementSpeed's first branch,
                                ## `return 2f` while strafing with a tool
                                ## (Farmer.cs:8065-8068). Not dt-scaled and
                                ## not diagonal-scaled.
  ToolStrafeHoldMs* = 150      ## canStrafeForToolUse: before the first power
                                ## tier, only after 150 ms of holding
                                ## (Farmer.cs:8563-8573).
  HorseSpeedBonus* = 4.6       ## mount speed in getMovementSpeed
                                ## (Farmer.cs:8073).
  HorseCarrotBonus* = 0.4      ## mount.ateCarrotToday (Farmer.cs:8073).
  HorseBookBonus* = 0.5        ## stats.Get("Book_Horse") (Farmer.cs:8073).
  RidingHorseEventSpeedBonus* = 5.0
                                ## the event branch's `isRidingHorse() ? 5f`
                                ## (Farmer.cs:8084).

type
  MovementContext* = object
    ## Every live input of Farmer.getMovementSpeed (Farmer.cs:8063-8090)
    ## that is not the held direction itself. Defaults are the neutral
    ## farmer: walking, no buffs, no tool, no mount, no event.
    speedBonus*: float32        ## Farmer.addedSpeed (buffs + speed books,
                                ## Farmer.cs:1851-1862).
    temporarySpeedBuff*: float32
                                ## Farmer.temporarySpeedBuff (Farmer.cs:492).
                                ## Runtime-only; the port has no setter yet.
    frozen*: bool               ## buff 19; only zeroes outside an event
                                ## (Farmer.cs:8078-8081).
    canRun*: bool               ## false in bathing clothes
                                ## (Farmer.cs:9063).
    usingTool*: bool            ## Farmer.UsingTool (Farmer.cs:1732-1742).
    toolPower*: int             ## Farmer.toolPower (Farmer.cs:433).
    toolHoldElapsedMs*: int      ## toolHoldStartTime - toolHold, i.e. how
                                ## long the use button has been held.
    canReleaseTool*: bool       ## Farmer.canReleaseTool (Farmer.cs:1520).
    ridingHorse*: bool          ## isRidingHorse() (Farmer.cs:2716-2723).
    mountAteCarrotToday*: bool  ## Horse.ateCarrotToday.
    hasBookHorse*: bool         ## stats.Get("Book_Horse") != 0.
    eventUp*: bool              ## Game1.eventUp (Game1.cs:593).
    eventActive*: bool          ## Game1.CurrentEvent != null.
    eventPlayerControlSequence*: bool
                                ## CurrentEvent.playerControlSequence
                                ## (Event.cs:3949-3966).
    eventFarmerAddedSpeed*: int ## Event.farmerAddedSpeed (Event.cs:3880).

proc defaultMovementContext*(): MovementContext =
  ## A neutral, moving farmer. Nim's object default is all zero/false, but
  ## canRun has to start true to match Farmer.Update's normal state.
  MovementContext(canRun: true)

proc heldAxisCount(input: PlayerInput): int =
  ## Number of nonzero entries in Farmer.movementDirections. Vanilla never
  ## holds both opposites on one axis (setMoving guards, Farmer.cs:6881-6906);
  ## the port resolves the conflict Up over Down, Right over Left.
  let upHeld = input.up
  let downHeld = input.down and not input.up
  let rightHeld = input.right
  let leftHeld = input.left and not input.right
  if upHeld or downHeld: inc result
  if rightHeld or leftHeld: inc result

proc canStrafeForToolUse*(ctx: MovementContext): bool =
  ## Farmer.canStrafeForToolUse (Farmer.cs:8563-8573): only while a tool is in
  ## use and may be released. Before the first charge tier it needs more than
  ## 150 ms of holding; from toolPower 1 on it is always allowed.
  if not ctx.usingTool or not ctx.canReleaseTool:
    return false
  if ctx.toolPower < 1:
    return ctx.toolHoldElapsedMs > ToolStrafeHoldMs
  true

proc effectiveSpeed(input: PlayerInput, canRun = true): int =
  ## Farmer.Update sets base.speed to 5 while the run button is held and autoRun
  ## is off, otherwise 2 (Farmer.cs:2694-2710). The port keeps speed on the save
  ## for compatibility but resolves the live value from input here so walk/run
  ## behave like vanilla without mutating persisted state every tick.
  ## Bathing clothes force a walk (Farmer.cs:9063 canOnlyWalk).
  if input.running and canRun: RunSpeed else: WalkSpeed

proc movementDistance*(input: PlayerInput, dt: float64,
                      ctx: MovementContext): float64 =
  ## Farmer.getMovementSpeed (Farmer.cs:8063-8090), branch by branch.
  ## Same-axis opposites resolve exactly like updateMovement below.
  let axisCount = heldAxisCount(input)
  # 1. Strafe while using a tool: a flat 2 px, no dt and no diagonal factor
  #    (Farmer.cs:8065-8068).
  if canStrafeForToolUse(ctx):
    return ToolStrafeSpeed
  let elapsedMs = dt * 1000.0
  let baseSpeed = float64(effectiveSpeed(input, ctx.canRun))
  if not ctx.eventActive or ctx.eventPlayerControlSequence:
    # 2. Normal play, or an event that grants the player control
    #    (Farmer.cs:8070-8082).
    var speed = baseSpeed
    if not ctx.eventUp:
      if ctx.ridingHorse:
        speed += float64(ctx.speedBonus) + HorseSpeedBonus +
                 (if ctx.mountAteCarrotToday: HorseCarrotBonus else: 0.0) +
                 (if ctx.hasBookHorse: HorseBookBonus else: 0.0)
      else:
        speed += float64(ctx.speedBonus) + float64(ctx.temporarySpeedBuff)
    result = max(1.0, speed * MovementMultiplier * elapsedMs)
    if axisCount > 1:
      result *= DiagonalFactor
    # buff 19 only freezes outside an event (Farmer.cs:8078-8081).
    if not ctx.eventActive and ctx.frozen:
      result = 0.0
  else:
    # 3. Scripted event movement: an integer formula, not the dt one
    #    (Farmer.cs:8084-8089).
    var speed = baseSpeed
    if ctx.eventUp:
      speed += float64(max(0, ctx.eventFarmerAddedSpeed - 2))
    else:
      speed += float64(ctx.speedBonus) +
               (if ctx.ridingHorse: RidingHorseEventSpeedBonus
                else: float64(ctx.temporarySpeedBuff))
    var num2 = max(1.0, speed)
    if axisCount > 1:
      # Math.Max(1, (int)Math.Sqrt(2f * (num2 * num2)) / 2): truncate to int,
      # integer-divide by 2, then clamp (Farmer.cs:8086-8088).
      num2 = float64(max(1, int(sqrt(2.0 * num2 * num2)) div 2))
    result = num2

proc movementDistance*(input: PlayerInput, dt: float64,
                      speedBonus = 0.0'f32,
                      frozen = false,
                      canRun = true): float64 =
  ## Backward-compatible wrapper for the pre-Wave-16 call sites.
  movementDistance(input, dt, MovementContext(speedBonus: speedBonus,
                                              frozen: frozen,
                                              canRun: canRun))

proc warpLookahead*(input: PlayerInput, dt: float64,
                    ctx: MovementContext): int =
  ## Farmer.nextPosition shifts the bounding box by ceil(getMovementSpeed())
  ## (Farmer.cs:8148-8166) before MovePositionImpl checks for a warp
  ## (Farmer.cs:8583-8597).
  int(ceil(movementDistance(input, dt, ctx)))

proc warpLookahead*(input: PlayerInput, dt = FixedStepSeconds,
                    speedBonus = 0.0'f32,
                    frozen = false): int =
  ## Backward-compatible wrapper for the pre-Wave-16 call sites. Walk is 3 px,
  ## run 6 px, diagonal scales by 0.707.
  warpLookahead(input, dt, MovementContext(speedBonus: speedBonus,
                                           frozen: frozen, canRun: true))

proc updateMovement*(world: FarmWorld, input: PlayerInput,
                     dt: float64,
                     ctx: MovementContext) =
  # Vanilla's movementDirections never holds both opposites on one axis
  # (setMoving guards, Farmer.cs:6881-6906); the port resolves a same-axis
  # conflict deterministically: Up over Down, Right over Left.
  var upHeld = input.up
  var downHeld = input.down and not input.up
  var rightHeld = input.right
  var leftHeld = input.left and not input.right
  var axisCount = 0
  if upHeld or downHeld: inc axisCount
  if rightHeld or leftHeld: inc axisCount
  if axisCount == 0:
    return
  let oldX = world.state.farmer.positionX
  let oldY = world.state.farmer.positionY
  # getMovementSpeed yields a single value that every per-axis step reuses
  # (Farmer.cs:8544-8551 passes the same movementSpeed to each
  # MovePositionImpl).
  let distance = movementDistance(input, dt, ctx)
  # Farmer.MovePosition (Farmer.cs:8544-8551) calls MovePositionImpl for every
  # held direction in chain order up,down,right,left; its || short-circuit
  # fires only on a warp return, which this port's stepping never produces, so
  # each held axis takes its own step per tick.
  if upHeld:
    discard world.movePlayer(Up, distance)
  if downHeld:
    discard world.movePlayer(Down, distance)
  if rightHeld:
    discard world.movePlayer(Right, distance)
  if leftHeld:
    discard world.movePlayer(Left, distance)
  # Farmer.behaviorOnMovement (Farmer.cs:8384-8387) sets hasMoved only when a
  # step actually lands; a blocked tile or facing-only input must not unlock
  # the bed Sleep action.
  if world.state.farmer.positionX != oldX or
     world.state.farmer.positionY != oldY:
    world.hasMoved = true
  # Facing resolution mirrors Farmer.updateMovementAnimation (Farmer.cs:8703-
  # 8714): left > right > up > down among held directions, evaluated every
  # tick whether or not a step landed.
  if leftHeld:
    world.setFacing(Left)
  elif rightHeld:
    world.setFacing(Right)
  elif upHeld:
    world.setFacing(Up)
  elif downHeld:
    world.setFacing(Down)

proc updateMovement*(world: FarmWorld, input: PlayerInput,
                     dt: float64,
                     speedBonus = 0.0'f32,
                     frozen = false) =
  ## Backward-compatible wrapper for the pre-Wave-16 call sites.
  updateMovement(world, input, dt,
                 MovementContext(speedBonus: speedBonus, frozen: frozen,
                                 canRun: not world.bathingClothes))