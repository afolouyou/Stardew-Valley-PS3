## Farm runtime: map collision, player movement, and the MVP tool actions.
## This module is presentation-free so the same inputs produce the same state at
## 30 or 60 FPS once the caller drives it with the fixed stepper.

import std/[options, strformat, strutils]
import ../content/[data, map]
import ./[collision, crops, items, model, rng]

type
  FarmWorld* = ref object
    map*: GameMap
    state*: GameSave
    content*: ContentData
    rng*: CompatRandom
    notice*: string

  PlayerInput* = object
    up*: bool
    right*: bool
    down*: bool
    left*: bool
    use*: bool              ## Edge-triggered by the caller, not held state.

  ActionKind* = enum
    actionNone
    actionHoed
    actionWatered
    actionRefilled
    actionPlanted
    actionHarvested
    actionShipped
    actionBlocked

  ActionResult* = object
    kind*: ActionKind
    tileX*: int
    tileY*: int
    items*: seq[ItemStack]
    message*: string

const
  FixedStepSeconds* = 1.0 / 60.0

proc newFarmWorld*(map: GameMap, state: GameSave, content: ContentData,
                   seed: int32): FarmWorld =
  new(result)
  result.map = map
  result.state = state
  result.content = content
  result.rng = initCompatRandom(seed)
  result.state.farm.hydrateCrops(content)

proc selectedSlot*(world: FarmWorld): int =
  let index = world.state.farmer.currentToolIndex
  if index >= 0 and index < world.state.farmer.inventory.slots.len:
    index
  else:
    0

proc selectedItem*(world: FarmWorld): Option[ItemStack] =
  let index = world.selectedSlot
  if index >= 0 and index < world.state.farmer.inventory.slots.len:
    world.state.farmer.inventory.slots[index]
  else:
    none(ItemStack)

proc setSelectedSlot*(world: FarmWorld, slot: int) =
  if slot >= 0 and slot < world.state.farmer.inventory.slots.len:
    world.state.farmer.currentToolIndex = slot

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
  let player = world.playerBox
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

proc movePlayer*(world: FarmWorld, direction: Direction, distance: float64): bool =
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
                      dt = FixedStepSeconds) =
  var direction: Option[Direction]
  if input.up: direction = some(Up)
  elif input.right: direction = some(Right)
  elif input.down: direction = some(Down)
  elif input.left: direction = some(Left)
  if direction.isNone:
    return
  let distance = float64(world.state.farmer.speed) * 60.0 * dt
  discard world.movePlayer(direction.get, distance)

proc useHoe*(world: FarmWorld, tx, ty: int): ActionResult =
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  if not world.map.isTileOnMap(tx, ty):
    result.message = "Out of bounds"
    return
  if world.state.farm.dirtIndexAt(tx, ty) >= 0:
    result.message = "Already tilled"
    return
  if world.map.hasTileProperty("Back", tx, ty, "Water"):
    result.message = "Can't till water"
    return
  if world.map.hasTileProperty("Buildings", tx, ty, "Action") or
     not world.isTilePassable(tx, ty):
    result.message = "Can't till here"
    return
  if not world.map.hasTileProperty("Back", tx, ty, "Diggable"):
    result.message = "Can't till here"
    return
  discard world.state.farm.ensureDirt(tx, ty)
  world.state.farmer.stamina = max(0, world.state.farmer.stamina - 2)
  result.kind = actionHoed
  result.message = "Tilled"

proc useWateringCan*(world: FarmWorld, item: var ItemStack,
                    tx, ty: int): ActionResult =
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  if not world.map.isTileOnMap(tx, ty):
    result.message = "Out of bounds"
    return
  if world.map.hasTileProperty("Back", tx, ty, "Water"):
    item.waterLeft = item.wateringCanMax
    result.kind = actionRefilled
    result.message = "Refilled"
    return
  if item.waterLeft <= 0 and not item.isBottomless:
    result.message = "Watering can is empty"
    return
  let index = world.state.farm.dirtIndexAt(tx, ty)
  if index < 0:
    result.message = "Nothing to water"
    return
  world.state.farm.terrain[index].state = DirtWatered
  if not item.isBottomless:
    dec item.waterLeft
  world.state.farmer.stamina = max(0, world.state.farmer.stamina - 2)
  result.kind = actionWatered
  result.message = "Watered"

proc useSeed*(world: FarmWorld, item: var ItemStack, tx, ty: int): ActionResult =
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  let cropData = world.content.cropForSeed(item.itemId)
  if cropData.isNone:
    result.message = "Not a seed"
    return
  let index = world.state.farm.dirtIndexAt(tx, ty)
  if index < 0:
    result.message = "Seeds need tilled soil"
    return
  if world.state.farm.terrain[index].state == DirtInvisible:
    result.message = "Seeds need tilled soil"
    return
  if world.state.farm.terrain[index].crop.isSome:
    result.message = "Already planted"
    return
  if not world.state.farm.terrain[index].plantCrop(
      cropData.get, item.itemId, tx, ty, world.state.date.day, world.rng):
    result.message = "Can't plant here"
    return
  dec item.stack
  result.kind = actionPlanted
  result.message = "Planted"

proc useHarvest*(world: FarmWorld, tx, ty: int): ActionResult =
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  let index = world.state.farm.dirtIndexAt(tx, ty)
  if index < 0:
    result.message = "Nothing to harvest"
    return
  var dirt = world.state.farm.terrain[index]
  if dirt.crop.isNone or not dirt.crop.get.canHarvest:
    result.message = "Nothing to harvest"
    return
  let harvested = dirt.harvestCrop(world.content, world.rng)
  if harvested.items.len == 0:
    result.message = "Nothing to harvest"
    return
  # The harvest is applied to a copy first, because a full inventory must not
  # destroy the crop. This also keeps the RNG draw order identical to vanilla:
  # the attempt still happens, but the crop state is committed only on success.
  if not world.state.farmer.inventory.canAddAll(harvested.items):
    result.message = "Inventory full"
    return
  world.state.farm.terrain[index] = dirt
  for item in harvested.items:
    discard world.state.farmer.inventory.add(item)
    result.items.add item
  result.kind = actionHarvested
  result.message = "Harvested"

proc useSelectedItem*(world: FarmWorld, tx, ty: int): ActionResult =
  ## Uses the selected inventory item on a tile. This is the action-button path;
  ## walked-over crop harvesting and charged tools are added with the input map.
  let slotIndex = world.selectedSlot
  if slotIndex < 0 or slotIndex >= world.state.farmer.inventory.slots.len:
    return world.useHarvest(tx, ty)
  if world.state.farmer.inventory.slots[slotIndex].isNone:
    return world.useHarvest(tx, ty)

  var item = world.state.farmer.inventory.slots[slotIndex].get
  if world.shippingBinAt(tx, ty):
    if item.itemType == "Object" and item.stack > 0:
      world.state.shippingBin.add item
      world.state.farmer.inventory.slots[slotIndex] = none(ItemStack)
      return ActionResult(kind: actionShipped, tileX: tx, tileY: ty,
                          message: "Shipped " & item.name)
    return ActionResult(kind: actionBlocked, tileX: tx, tileY: ty,
                        message: "Only items can be shipped")
  result =
    if item.itemType == "Hoe" or item.itemId.endsWith("Hoe"):
      world.useHoe(tx, ty)
    elif item.itemType == "WateringCan" or item.itemId.contains("WateringCan"):
      world.useWateringCan(item, tx, ty)
    elif world.content.isSeed(item.itemId):
      world.useSeed(item, tx, ty)
    else:
      world.useHarvest(tx, ty)
  if item.stack <= 0:
    world.state.farmer.inventory.slots[slotIndex] = none(ItemStack)
  else:
    world.state.farmer.inventory.slots[slotIndex] = some(item)

proc step*(world: FarmWorld, input: PlayerInput,
           dt = FixedStepSeconds): ActionResult =
  ## One fixed gameplay tick. Callers must not scale the step with render FPS.
  if input.use:
    let target = frontTile(int(world.state.farmer.positionX),
                           int(world.state.farmer.positionY),
                           world.facing)
    result = world.useSelectedItem(target.x, target.y)
    world.notice = result.message
    return
  world.updateMovement(input, dt)
