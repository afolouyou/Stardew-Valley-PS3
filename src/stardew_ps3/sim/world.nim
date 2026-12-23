## Farm runtime facade: owns the constructor and the fixed-step tick dispatcher.
## Movement, tool, and interaction logic were extracted verbatim into ./movement,
## ./tools, ./interaction (Wave 0.5 Lane C) so Phase 1 lanes can edit separate
## files simultaneously; shared types live in ./types. This module imports them
## all and exposes thin wrappers so every existing call site (tests/all.nim,
## tests/test_characterization.nim, tools/qa/soak.nim, ps3_main.nim) compiles
## UNCHANGED. Behavior is identical to pre-split HEAD: known deviations pinned
## by the characterization suite (speed*60*dt, watering-can refill-on-full,
## hardcoded stamina 2, whole-stack shipping) are carried over untouched.
## Presentation-free: imports nothing from render/, content/platform, or
## ps3_main. Direction/TileSize/farmerBox/Rect/directionVector/isTilePassable/
## isBuildingPassable live in ./collision and are NEVER redefined here.

import std/[options, strutils, tables]
import ../content/[data, map]
import ./[calendar, collision, crops, items, model, rng, types]
# Extracted domains. All four modules depend only on ./types + leaf sim modules,
# so there is no circular import between them and this facade.
import ./[farmer_stats, fishing_flow, interaction, movement, tools]

# Re-export the shared vocabulary so callers importing only stardew_ps3/sim/world
# see FarmWorld, PlayerInput, ActionKind values, ActionResult, FixedStepSeconds,
# selectedSlot/selectedItem/setSelectedSlot exactly as before the split. Without
# these lines the types defined in ./types are visible inside world.nim but not
# transitively exported to its own importers.
export types

proc newFarmWorld*(map: GameMap, state: GameSave, content: ContentData,
                   seed: int32): FarmWorld =
  new(result)
  result.map = map
  result.state = state
  result.content = content
  result.rng = initCompatRandom(seed)
  result.state.farm.hydrateCrops(content)
  # GameLocation map property gate used by Farm.ShouldSpawnForestFarmForage
  # (Farm.cs:1667-1680). A standard Farm map has no such property.
  result.state.farm.spawnsForage =
    map.properties.getOrDefault("SpawnForestFarmForage", "").len > 0
  # Farm.ShouldSpawnBeachFarmForage / ShouldSpawnMountainOres read the map
  # properties of the same names (Farm.cs:1658-1690). The ore rect is the
  # "x y width height" value TryGetMapPropertyAs parses.
  result.state.farm.spawnsBeachForage =
    map.properties.getOrDefault("SpawnBeachFarmForage", "").len > 0
  let oreRect = map.properties.getOrDefault("SpawnMountainFarmOreRect", "")
  if oreRect.len > 0:
    let parts = oreRect.replace(",", " ").splitWhitespace
    if parts.len >= 4:
      try:
        result.state.farm.mountainOreRect = (
          x: parseInt(parts[0]), y: parseInt(parts[1]),
          width: parseInt(parts[2]), height: parseInt(parts[3]))
      except ValueError:
        discard
  # GameLocation.IsGreenhouse comes from the map property (GameLocation.cs:
  # 1985-1988) and SeedsIgnoreSeasonsHere returns it (GameLocation.cs:658-661).
  result.state.farm.seedsIgnoreSeasons = map.properties.hasKey("IsGreenhouse")

# --- Thin wrappers preserving the public API ----------------------------------
# Each wrapper delegates to the corresponding extracted module so that callers
# importing only stardew_ps3/sim/world see the same surface as before the split.

proc facing*(world: FarmWorld): Direction =
  movement.facing(world)

proc setFacing*(world: FarmWorld, direction: Direction) =
  movement.setFacing(world, direction)

proc playerBox*(world: FarmWorld): Rect =
  movement.playerBox(world)

proc isTilePassable*(world: FarmWorld, tx, ty: int): bool =
  movement.isTilePassable(world, tx, ty)

proc isRectPassable*(world: FarmWorld, box: Rect): bool =
  movement.isRectPassable(world, box)

proc movePlayer*(world: FarmWorld, direction: Direction,
                 distance: float64): bool =
  movement.movePlayer(world, direction, distance)

proc terrainSpeedBuff*(world: FarmWorld): float64 =
  ## Grass.doCollisionAction (Grass.cs:214-220) and HoeDirt.doCollisionAction
  ## (HoeDirt.cs:353-365): -0.33 with the Book_Grass stat, -1 without it.
  ## HoeDirt only applies to a crop past phase 0 while running.
  let standing = tileForStanding(int(world.state.farmer.positionX),
                                 int(world.state.farmer.positionY))
  let bookGrass = world.state.farmer.playerStats.getOrDefault("Book_Grass") != 0
  for grass in world.state.farm.grasses:
    if grass.tileX == standing.x and grass.tileY == standing.y:
      return if bookGrass: -0.33 else: -1.0
  for dirt in world.state.farm.terrain:
    if dirt.tileX == standing.x and dirt.tileY == standing.y and
       dirt.crop.isSome and dirt.crop.get.currentPhase != 0:
      return if bookGrass: -0.33 else: -1.0
  0.0

proc movementContext*(world: FarmWorld,
                      event: MovementContext = defaultMovementContext()):
                      MovementContext =
  ## The live inputs of Farmer.getMovementSpeed (Farmer.cs:8063-8090) the
  ## world already knows: buffs/equipment, the tool charge, Book_Horse and the
  ## event state a host passes in. Mountstate has no port equivalent yet, so
  ## ridingHorse / mountAteCarrotToday stay false unless a caller supplies
  ## them through `event`.
  let farmer = world.state.farmer
  result = event
  result.speedBonus = farmer.effectiveSpeedBonus()
  result.frozen = farmer.isFrozen()
  result.canRun = not world.bathingClothes
  result.usingTool = world.toolCharging
  result.toolHoldElapsedMs = world.toolChargeMs
  result.canReleaseTool = world.toolCharging
  result.toolPower =
    min(world.selectedItem.map(maxToolPower).get(0),
        world.toolChargeMs div ToolChargeTierMs)
  result.hasBookHorse = farmer.playerStats.getOrDefault("Book_Horse") != 0
  # Terrain collision speed changes (Farmer.temporarySpeedBuff): tall grass and
  # a grown crop under the farmer slow the step, reset every movement like
  # Farmer.cs:8543. Flooring's farm speed bonus is not typed yet.
  result.temporarySpeedBuff = world.terrainSpeedBuff()

proc updateMovement*(world: FarmWorld, input: PlayerInput,
                     dt = FixedStepSeconds) =
  ## Farmer.getMovementSpeed reads addedSpeed from active buffs and equipped
  ## gear, the tool-strafe branch, Book_Horse, and zeroes the step under the
  ## Frozen debuff outside events (Farmer.cs:8063-8090).
  movement.updateMovement(world, input, dt, world.movementContext())

proc useHoe*(world: FarmWorld, tx, ty: int): ActionResult =
  tools.useHoe(world, tx, ty)

proc useWateringCan*(world: FarmWorld, item: var ItemStack,
                    tx, ty: int): ActionResult =
  tools.useWateringCan(world, item, tx, ty)

proc useSeed*(world: FarmWorld, item: var ItemStack,
              tx, ty: int): ActionResult =
  tools.useSeed(world, item, tx, ty)

proc useHarvest*(world: FarmWorld, tx, ty: int): ActionResult =
  tools.useHarvest(world, tx, ty)

proc useSelectedItem*(world: FarmWorld, tx, ty: int,
                      power = 0): ActionResult =
  tools.useSelectedItem(world, tx, ty, power)

proc shippingBinAt*(world: FarmWorld, tx, ty: int): bool =
  interaction.shippingBinAt(world, tx, ty)

proc bedFurniture*(world: FarmWorld): Option[FurnitureState] =
  interaction.bedFurniture(world)

proc greenhouseUnlocked*(world: FarmWorld): bool =
  interaction.greenhouseUnlocked(world)

proc canSleep*(world: FarmWorld): bool =
  interaction.canSleep(world)

proc sleep*(world: FarmWorld, timeWentToSleep = -1): bool =
  interaction.sleep(world, timeWentToSleep)

proc passOut*(world: FarmWorld, locationName: string,
              timeWentToSleep = -1): bool =
  interaction.passOut(world, locationName, timeWentToSleep)

proc wakePositionForLastSleep*(world: FarmWorld):
    Option[tuple[x, y, facing: int]] =
  interaction.wakePositionForLastSleep(world)

proc advanceToNextDay*(world: FarmWorld, minutesUntilMorning = 0) =
  interaction.advanceToNextDay(world, minutesUntilMorning)

# --- WorldEvents skeleton -----------------------------------------------------
# Minimal registration surface for the 10-minute clock, day start/end, and
# season change. Nothing fires yet beyond leaving these seams documented;
# consumers (crops DayUpdate, machines, NPCs, weather) attach in Waves 1-2.

proc registerTenMinuteHandler*(world: FarmWorld,
                               handler: proc(world: FarmWorld)) =
  world.tenMinuteHandlers.add handler

proc registerDayStartHandler*(world: FarmWorld,
                              handler: proc(world: FarmWorld)) =
  world.dayStartHandlers.add handler

proc registerDayEndHandler*(world: FarmWorld,
                            handler: proc(world: FarmWorld)) =
  world.dayEndHandlers.add handler

proc registerSeasonChangeHandler*(world: FarmWorld,
                                  handler: proc(world: FarmWorld,
                                                newSeason: Season)) =
  world.seasonChangeHandlers.add handler

proc fireTenMinuteTick*(world: FarmWorld) =
  ## One ten-minute clock update. GameLocation.performTenMinuteUpdate ends with
  ## passTimeForObjects(10) (GameLocation.cs:13661-13676), so machines advance
  ## exactly once per step. Callers must invoke this once per GameClock.advance
  ## step (advanceWorldClock below does that); calling it again for the same
  ## step would double-tick every machine.
  for h in world.tenMinuteHandlers:
    h(world)
  world.state.advanceMachineMinutes(10)

proc advanceWorldClock*(world: FarmWorld, clock: var GameClock,
                        deltaSeconds: float64): int =
  ## Advance the simulated clock and dispatch exactly one ten-minute update per
  ## elapsed step. The UI passes simulated seconds (not frame counts), keeping
  ## machine timers framerate-independent and free of double ticks.
  result = clock.advance(deltaSeconds)
  for _ in 0 ..< result:
    world.fireTenMinuteTick()

proc fireDayStart*(world: FarmWorld) =
  for h in world.dayStartHandlers:
    h(world)

proc fireDayEnd*(world: FarmWorld) =
  for h in world.dayEndHandlers:
    h(world)

proc fireSeasonChange*(world: FarmWorld, newSeason: Season) =
  for h in world.seasonChangeHandlers:
    h(world, newSeason)

# --- Tick dispatcher ----------------------------------------------------------

proc step*(world: FarmWorld, input: PlayerInput,
           dt = FixedStepSeconds,
           event: MovementContext = MovementContext(canRun: true)): ActionResult =
  ## One fixed gameplay tick. Callers must not scale the step with render FPS.
  ## `event` carries the host's event/mount state for Farmer.getMovementSpeed;
  ## its tool fields are overwritten from the world.
  ## A fishing rod owns the tick while a cast is active, and consumes the use
  ## press when it is the selected tool (FishingRod.DoFunction, :383): the
  ## charge/cast/minigame run on this fixed step with the HELD button state.
  if world.fishing.phase != fpIdle or (world.isRodSelected and input.use):
    result = world.fishingStep(input)
    world.notice = result.message
    return result
  # Tool charge (Farmer.toolHold / toolPower, Game1.cs:13030-13050). A held
  # press with a chargeable tool starts the timer instead of acting, movement
  # stops while charging (Farmer.CanMove = false), and the release performs the
  # action with the accumulated power. A plain tap (useHeld false) keeps the
  # immediate power-0 behavior every existing call site relies on.
  if world.toolCharging:
    if input.useHeld:
      world.toolChargeMs += int(dt * 1000.0)
      # Farmer.Update still processes movement while strafing with a tool
      # (Farmer.cs:8539, canStrafeForToolUse at :8563-8573); getMovementSpeed
      # then returns the flat 2f (Farmer.cs:8065-8068).
      let ctx = world.movementContext(event)
      if canStrafeForToolUse(ctx):
        movement.updateMovement(world, input, dt, ctx)
      return ActionResult(kind: actionNone)
    let cap = world.selectedItem.map(maxToolPower).get(0)
    let power = min(cap, world.toolChargeMs div ToolChargeTierMs)
    world.toolCharging = false
    world.toolChargeMs = 0
    let target = frontTile(int(world.state.farmer.positionX),
                           int(world.state.farmer.positionY),
                           world.facing)
    result = world.useSelectedItem(target.x, target.y, power)
    world.notice = result.message
    return
  if input.use:
    let target = frontTile(int(world.state.farmer.positionX),
                           int(world.state.farmer.positionY),
                           world.facing)
    if input.useHeld and world.selectedItem.map(maxToolPower).get(0) > 0:
      world.toolCharging = true
      world.toolChargeMs = 0
      return ActionResult(kind: actionNone)
    result = world.useSelectedItem(target.x, target.y)
    world.notice = result.message
    return
  movement.updateMovement(world, input, dt, world.movementContext(event))
