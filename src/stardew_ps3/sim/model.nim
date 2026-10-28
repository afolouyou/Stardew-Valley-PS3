## Aggregate persistent state for the Farm MVP.

import ./[calendar, crops, items]

type
  FarmerState* = object
    name*: string
    farmName*: string
    money*: int64
    maxItems*: int
    maxStamina*: int
    stamina*: int
    positionX*: float32
    positionY*: float32
    speed*: int
    facing*: int
    farmingLevel*: int
    currentToolIndex*: int
    homeLocation*: string
    lastSleepLocation*: string
    lastSleepPointX*, lastSleepPointY*: int
    shirtIndex*, pantsIndex*, hairIndex*: int
    shirtColor*, pantsColor*, hairColor*: uint32
    female*: bool
    inventory*: Inventory

  FurnitureState* = object
    name*: string
    itemId*: string
    tileX*, tileY*: int
    sourceX*, sourceY*, sourceW*, sourceH*: int
    boxX*, boxY*, boxW*, boxH*: int
    flipped*: bool

  BuildingState* = object
    buildingType*: string
    tileX*, tileY*: int
    tilesWide*, tilesHigh*: int
    humanDoorX*, humanDoorY*: int

  GameSave* = object
    date*: GameDate
    farmer*: FarmerState
    farm*: FarmState
    shippingBin*: seq[ItemStack]
    furniture*: seq[FurnitureState]
    buildings*: seq[BuildingState]

proc initGameSave*(): GameSave =
  result.date = initGameDate(1, Spring, 1)
  result.farmer.maxItems = 36
  result.farmer.maxStamina = 270
  result.farmer.stamina = 270
  result.farmer.speed = 5
  result.farmer.facing = 2
  result.farmer.currentToolIndex = 0
  result.farmer.homeLocation = "FarmHouse"
  result.farmer.lastSleepLocation = "FarmHouse"
  result.farmer.shirtIndex = -1
  result.farmer.pantsIndex = 0
  result.farmer.hairIndex = 0
  result.farmer.shirtColor = 0xFFFFFF'u32
  result.farmer.pantsColor = 0x2E55B7'u32
  result.farmer.hairColor = 0x592717'u32
  result.farmer.inventory = initInventory(36)

proc sellPrice*(item: ItemStack): int =
  item.sellToStorePrice() * item.stack

proc sellShippingBin*(state: var GameSave): int64 =
  ## Game1.newDay ships the bin before location DayUpdate: each Object adds
  ## sellToStorePrice * stack, then the bin is cleared. Non-Object items add 0.
  for item in state.shippingBin:
    if item.itemType == "Object":
      result += int64(item.sellPrice())
  state.farmer.money += result
  state.shippingBin.setLen(0)

proc advanceToNextDay*(state: var GameSave) =
  ## MVP new-day order: increment date, sell shipped items, clear bin, then
  ## run location DayUpdate (crops consume water).
  state.date.advanceDay()
  discard state.sellShippingBin()
  state.farm.updateDay()
  state.farmer.stamina = state.farmer.maxStamina
