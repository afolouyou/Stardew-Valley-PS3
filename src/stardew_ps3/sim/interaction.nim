## World interactions that are neither movement nor tool use: shipping-bin
## detection, bed lookup, and sleep/day-advance. Extracted verbatim from
## sim/world.nim (Wave 0.5 Lane C) with zero behavior change.
##
## Leaf module: imports ./types for FarmWorld/ActionResult vocabulary and
## ./collision for TileSize/Rect/farmerBox; ./model for FurnitureState/
## BuildingState/GameSave. NEVER redefines shared types. Keep presentation-free.

import std/[options, strutils]
import ./[collision, model, types]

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

proc sleep*(world: FarmWorld): bool =
  ## Sleep at the parsed bed. The PC loader resumes at lastSleepLocation and
  ## lastSleepPoint, so update both together with the new day.
  if not world.canSleep:
    return false
  let bed = world.bedFurniture.get
  let spotX = bed.tileX + 1
  let spotY = bed.tileY + 1
  world.state.advanceToNextDay()
  world.state.farmer.lastSleepLocation = "FarmHouse"
  world.state.farmer.lastSleepPointX = spotX
  world.state.farmer.lastSleepPointY = spotY
  world.state.farmer.positionX = float32(spotX * TileSize)
  world.state.farmer.positionY = float32(spotY * TileSize)
  world.state.farmer.facing = ord(Down)
  true
