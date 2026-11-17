## World interactions that are neither movement nor tool use: shipping-bin
## detection, bed lookup, and sleep/day-advance. Extracted verbatim from
## sim/world.nim (Wave 0.5 Lane C) with zero behavior change.
##
## Leaf module: imports ./types for FarmWorld/ActionResult vocabulary and
## ./collision for TileSize/Rect/farmerBox; ./model for FurnitureState/
## BuildingState/GameSave. NEVER redefines shared types. Keep presentation-free.

import std/[options, strutils]
import ./[collision, model, resources, rng, types]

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
  let bed = world.bedFurniture
  if bed.isNone:
    return false
  let b = bed.get
  let player = farmerBox(int(world.state.farmer.positionX),
                         int(world.state.farmer.positionY))
  player.x < b.boxX + b.boxW and player.x + player.w > b.boxX and
    player.y < b.boxY + b.boxH and player.y + player.h > b.boxY

proc advanceToNextDay*(world: FarmWorld) =
  ## Game1.newDay's location DayUpdate pass for the Farm. model.nim advances
  ## the date, weather, bin and crops; Farm.DayUpdate then ends with
  ## spawnWeedsAndStones + spawnWeeds (Farm.cs:532-539). The grass half is not
  ## modelled yet, so only the litter spawn runs. The Farm map comes from
  ## dayUpdateMap because sleeping happens in the FarmHouse, not on the Farm.
  world.state.advanceToNextDay()
  # Game1.random is recreated every morning from the new-day seed and burns
  # dayOfMonth draws before any consumer runs (Game1.cs:7854-7868); the port
  # mirrors that lifecycle on the shared world stream so crafting output
  # picks (CraftingRecipe.cs:194-200) and cutWeed drops draw from a
  # day-deterministic sequence like the PC does.
  world.rng = createDailyRandom(world.state.uniqueIdForThisGame,
                                uint32(world.state.daysPlayed),
                                world.state.farmer.stepsTaken,
                                world.state.date.day)
  discard respawnFarmLitter(world.state.farm, world.dayUpdateMap,
                            world.state.buildings,
                            world.state.daysPlayed,
                            world.state.farmer.stepsTaken,
                            world.state.uniqueIdForThisGame,
                            world.state.date, world.state.isRaining)

proc sleep*(world: FarmWorld): bool =
  ## Sleep at the parsed bed. The PC loader resumes at lastSleepLocation and
  ## lastSleepPoint, so update both together with the new day.
  if not world.canSleep:
    return false
  let bed = world.bedFurniture.get
  let spotX = bed.tileX + 1
  let spotY = bed.tileY + 1
  world.advanceToNextDay()
  world.state.farmer.lastSleepLocation = "FarmHouse"
  world.state.farmer.lastSleepPointX = spotX
  world.state.farmer.lastSleepPointY = spotY
  world.state.farmer.positionX = float32(spotX * TileSize)
  world.state.farmer.positionY = float32(spotY * TileSize)
  world.state.farmer.facing = ord(Down)
  true
