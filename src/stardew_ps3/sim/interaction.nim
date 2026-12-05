## World interactions that are neither movement nor tool use: shipping-bin
## detection, bed lookup, and sleep/day-advance. Extracted verbatim from
## sim/world.nim (Wave 0.5 Lane C) with zero behavior change.
##
## Leaf module: imports ./types for FarmWorld/ActionResult vocabulary and
## ./collision for TileSize/Rect/farmerBox; ./model for FurnitureState/
## BuildingState/GameSave. NEVER redefines shared types. Keep presentation-free.

import std/[options, strutils, tables]
import ./[bed, collision, crops, daily_rng, model, resources, rng, types]
import ./movement

proc shippingBinAt*(world: FarmWorld, tx, ty: int): bool =
  for building in world.state.buildings:
    if building.buildingType != "Shipping Bin":
      continue
    if tx >= building.tileX and tx < building.tileX + building.tilesWide and
       ty >= building.tileY and ty < building.tileY + building.tilesHigh:
      return true

proc bedFurniture*(world: FarmWorld): Option[FurnitureState] =
  for furniture in world.state.furniture:
    if furniture.name.toLowerAscii.contains("bed"):
      return some(furniture)
  none(FurnitureState)

proc canSleep*(world: FarmWorld): bool =
  ## GameLocation.checkAction's Sleep branch (GameLocation.cs:3786): the action
  ## only opens after the farmer has moved since the last day advance, and the
  ## farmer must stand on the single bed's Sleep tile. The old generic
  ## bounding-box test accepted any overlap with the bed and ignored hasMoved.
  if not world.hasMoved:
    return false
  let bed = world.bedFurniture
  if bed.isNone:
    return false
  let standing = tileForStanding(int(world.state.farmer.positionX),
                                 int(world.state.farmer.positionY))
  isSleepTile(bed.get, standing.x, standing.y)

proc bedsideClear*(world: FarmWorld, tx, ty: int): bool =
  ## Vanilla CanItemBePlacedHere for the single bed's left tile: the map/
  ## buildings must be walkable and no existing furniture box may overlap the
  ## tile. The bed itself sits to the right of this tile, so it does not block.
  if not movement.isTilePassable(world, tx, ty):
    return false
  let left = tx * TileSize
  let top = ty * TileSize
  for furniture in world.state.furniture:
    if furniture.boxW <= 0 or furniture.boxH <= 0:
      continue
    if left < furniture.boxX + furniture.boxW and
       left + TileSize > furniture.boxX and
       top < furniture.boxY + furniture.boxH and
       top + TileSize > furniture.boxY:
      return false
  true

proc wakePositionForLastSleep*(world: FarmWorld):
    Option[tuple[x, y, facing: int]] =
  ## BedFurniture.ApplyWakeUpPosition's shifted wake for a persisted single
  ## bed. The saved lastSleepPoint must name the bed's GetBedSpot; the same
  ## bedside predicate as sleep decides left/right placement. Returns none
  ## when the point or bed is missing so the caller keeps its legacy raw spawn
  ## fallback (no fabricated bed, no save mutation).
  let spotX = world.state.farmer.lastSleepPointX
  let spotY = world.state.farmer.lastSleepPointY
  if spotX <= 0 or spotY <= 0:
    return none(tuple[x, y, facing: int])
  for bed in world.state.furniture:
    if not bed.name.toLowerAscii.contains("bed"):
      continue
    let spot = bed.getBedSpot
    if spot.x != spotX or spot.y != spotY:
      continue
    return some(shiftPositionForBed(bed,
      proc(tx, ty: int): bool = world.bedsideClear(tx, ty)))
  none(tuple[x, y, facing: int])

proc advanceToNextDay*(world: FarmWorld) =
  ## Game1._newDayAfterFade's day pass for the Farm, in vanilla's consumption
  ## order: date/ bin / crops (model.nim), then the morning `Game1.random`
  ## stream (Game1.cs:7864-7868), then the stochastic weather roll that
  ## consumes it (UpdateWeatherForNewDay, Game1.cs:8359 -> LocationWeather
  ## :8851), then Farm.DayUpdate's litter spawn (Farm.cs:532-539).
  ##
  ## Stream-parity seam: vanilla draws from `random` between its creation and
  ## the weather roll — friendship mail, `Farmer.resetForNewDay`'s rarecrow
  ## NextDouble, and shared daily luck (Game1.cs:7919-7935) — and again inside
  ## Farm.DayUpdate before spawnWeedsAndStones (forage, farm-type variants,
  ## trees, crows). applyPreWeatherDraws reproduces the first group so the
  ## weather evaluator starts at the same stream position as vanilla when the
  ## stochastic hook is installed; the anchor-only host path keeps the legacy
  ## stream position (daily luck still rolls from a same-seed copy). Machine
  ## draws from GameLocation.passTimeForObjects and the later Farm.DayUpdate
  ## consumers remain deferred (see sim/daily_rng.nim); litter and gameplay
  ## draws continue from after the weather roll.
  ## The Farm map comes from dayUpdateMap because sleeping happens in the
  ## FarmHouse, not on the Farm.
  # NewDay clears Farmer.passedOut (Game1.cs:10380); a previous collapse must
  # not leak into an ordinary morning.
  world.passedOut = false
  world.state.beginNextDay()
  # Game1.random is recreated every morning from the new-day seed and burns
  # dayOfMonth draws before any consumer runs (Game1.cs:7854-7868); the port
  # mirrors that lifecycle on the shared world stream so crafting output
  # picks (CraftingRecipe.cs:194-200) and cutWeed drops draw from a
  # day-deterministic sequence like the PC does.
  world.rng = createDailyRandom(world.state.uniqueIdForThisGame,
                                uint32(world.state.daysPlayed),
                                world.state.farmer.stepsTaken,
                                world.state.date.day)
  # Vanilla consumers between the burn and the weather roll. Daily luck must
  # be rolled for every install, so derive it from a copy of the stream. The
  # world stream itself only advances through these draws when the stochastic
  # weather hook is installed: without Data/LocationContexts the anchor-only
  # roll consumes no shared draws, and keeping world.rng at the post-burn
  # position preserves the legacy litter/crafting sequence host fixtures pin.
  # With the hook installed the evaluator starts at vanilla's stream position.
  var luckRng = world.rng
  world.state.dailyLuck = applyPreWeatherDraws(luckRng,
                                               world.state.friendships.len)
  if world.weatherReroll != nil:
    # One shared stream, exactly like vanilla's UpdateDailyWeather(..., random)
    # call: the evaluator continues from the pre-weather position and replaces
    # the anchor-only result model.nim wrote.
    world.rng = luckRng
    world.state.weatherForTomorrow = world.weatherReroll(world.rng)
  # Location DayUpdate runs after the weather roll and uses the same stream.
  # Farm terrain first: crop newDay (season death/growth), winter cleanup and
  # HoeDirt water retention. Litter respawn follows (Farm.DayUpdate), and only
  # then does outdoor rain water the soil (Game1.cs:8490-8507).
  world.state.farm.updateDay(world.rng, world.state.date.season)
  discard respawnFarmLitter(world.state.farm, world.dayUpdateMap,
                            world.state.buildings,
                            world.state.date, world.state.isRaining,
                            world.rng)
  # Game1 rain pass: after every location's DayUpdate (and therefore after the
  # Farm litter spawn), outdoor raining locations water each HoeDirt unless it
  # is invisible (state 2). The port only simulates the outdoor Farm.
  if world.state.isRaining:
    for dirt in world.state.farm.terrain.mitems:
      if dirt.state != DirtInvisible:
        dirt.state = DirtWatered
  # Farmer.resetForNewDay clears hasMoved (Farmer.cs:3640), so the next sleep
  # prompt requires another real movement.
  world.hasMoved = false

proc sleep*(world: FarmWorld): bool =
  ## Sleep at the parsed single bed. The PC loader resumes at lastSleepLocation
  ## and the GetBedSpot lastSleepPoint; the runtime wake position uses the
  ## vanilla ShiftPositionForBed left-side predicate and Y+32/facing.
  if not world.canSleep:
    return false
  let bed = world.bedFurniture.get
  let spot = bed.getBedSpot
  let wake = shiftPositionForBed(bed,
    proc(tx, ty: int): bool = world.bedsideClear(tx, ty))
  world.advanceToNextDay()
  world.state.farmer.lastSleepLocation = "FarmHouse"
  world.state.farmer.lastSleepPointX = spot.x
  world.state.farmer.lastSleepPointY = spot.y
  world.state.farmer.positionX = float32(wake.x)
  world.state.farmer.positionY = float32(wake.y)
  world.state.farmer.facing = wake.facing
  true

proc passOut*(world: FarmWorld, locationName: string): bool =
  ## PassOutNewDay's save hand-off (Game1.cs:10340-10358): record the current
  ## location and the farmer's standing tile, then run the same day advance as
  ## sleep (crops, weather, shipping, litter, friendship). The simplified
  ## same-tile path keeps the farmer exactly where they collapsed; vanilla
  ## single-player first warps to the bed/home (or a PassOutLocation such as
  ## the hospital) and only then records that destination. Hospital, money
  ## penalty and "found by someone" are deliberately not modelled.
  let tile = tileForStanding(int(world.state.farmer.positionX),
                             int(world.state.farmer.positionY))
  world.state.farmer.lastSleepLocation = locationName
  world.state.farmer.lastSleepPointX = tile.x
  world.state.farmer.lastSleepPointY = tile.y
  world.advanceToNextDay()
  # advanceToNextDay clears the flag for the new day; mark the transition after
  # it so the caller can distinguish a collapse from a normal sleep.
  world.passedOut = true
  true
