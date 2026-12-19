## Data/FarmAnimals: the animal species table (price, house, maturity,
## produce). The dump comes from the player's own install via tools/assetdump;
## nothing here is game content baked into the repository.
##
## Field names mirror StardewValley.GameData.FarmAnimals.FarmAnimalData, as
## read by FarmAnimal (FarmAnimal.cs:392-490, :1016-1056, :1190-1205) and
## PurchaseAnimalsMenu (PurchaseAnimalsMenu.cs:243, :490).

import std/[json, os, strutils, tables]

type
  FarmAnimalData* = object
    id*: string              ## Data/FarmAnimals key ("White Chicken")
    displayName*: string     ## localized display token
    house*: string           ## "Coop" / "Barn" (FarmAnimal.displayHouse)
    gender*: int
    purchasePrice*: int      ## -1 when the species is not sold
    sellPrice*: int
    requiredBuilding*: string
    daysToMature*: int
    daysToProduce*: int
    harvestType*: int        ## 0 Collect, 1 DropOvernight, 2 DigUp
    harvestTool*: string     ## "Milk Pail" / "Shears" / "" (FarmAnimalData.HarvestTool)
    produceItemIds*: seq[string]
    deluxeProduceItemIds*: seq[string]
    friendshipForFasterProduce*: int
    deluxeProduceMinimumFriendship*: int
    deluxeProduceCareDivisor*: float64
    deluxeProduceLuckMultiplier*: float64
    happinessDrain*: int
    texture*: string
    spriteWidth*, spriteHeight*: int
    eggItemIds*: seq[string]
    incubationTime*: int

proc jsonInt(node: JsonNode, key: string, default = 0): int =
  if node.isNil or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JInt: value.getInt
  of JFloat: int(value.getFloat)
  of JString:
    try: parseInt(value.getStr)
    except ValueError: default
  else: default

proc jsonFloat(node: JsonNode, key: string, default = 0.0): float64 =
  if node.isNil or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JFloat: value.getFloat
  of JInt: float64(value.getInt)
  of JString:
    try: parseFloat(value.getStr)
    except ValueError: default
  else: default

proc jsonString(node: JsonNode, key: string): string =
  if node.isNil or not node.hasKey(key) or node[key].kind != JString:
    return ""
  node[key].getStr

proc jsonIntList(node: JsonNode, key: string): seq[int] =
  if node.isNil or not node.hasKey(key) or node[key].kind != JArray:
    return
  for entry in node[key]:
    case entry.kind
    of JInt: result.add entry.getInt
    of JString:
      try: result.add parseInt(entry.getStr)
      except ValueError: discard
    else: discard

proc produceIds(node: JsonNode): seq[string] =
  ## ProduceItemIds is a weighted list of {ItemId, MinimumFriendship, ...}.
  ## The sim keeps every id and filters by friendship at roll time
  ## (FarmAnimal.GetProduceID, FarmAnimal.cs:910-931).
  if node.isNil or node.kind != JArray:
    return
  for entry in node:
    let id = jsonString(entry, "ItemId")
    if id.len > 0 and not result.contains(id):
      result.add id

proc parseAnimal(id: string, node: JsonNode): FarmAnimalData =
  result.id = id
  result.displayName = jsonString(node, "DisplayName")
  result.house = jsonString(node, "House")
  result.gender = jsonInt(node, "Gender")
  result.purchasePrice = jsonInt(node, "PurchasePrice", -1)
  result.sellPrice = jsonInt(node, "SellPrice")
  result.requiredBuilding = jsonString(node, "RequiredBuilding")
  result.daysToMature = jsonInt(node, "DaysToMature")
  result.daysToProduce = jsonInt(node, "DaysToProduce")
  result.harvestType = jsonInt(node, "HarvestType")
  result.harvestTool = jsonString(node, "HarvestTool")
  result.produceItemIds = produceIds(node{"ProduceItemIds"})
  result.deluxeProduceItemIds = produceIds(node{"DeluxeProduceItemIds"})
  result.friendshipForFasterProduce = jsonInt(node, "FriendshipForFasterProduce", -1)
  result.deluxeProduceMinimumFriendship =
    jsonInt(node, "DeluxeProduceMinimumFriendship", -1)
  result.deluxeProduceCareDivisor =
    jsonFloat(node, "DeluxeProduceCareDivisor", -1.0)
  result.deluxeProduceLuckMultiplier =
    jsonFloat(node, "DeluxeProduceLuckMultiplier", 0.0)
  result.happinessDrain = jsonInt(node, "HappinessDrain")
  result.texture = jsonString(node, "Texture")
  result.spriteWidth = jsonInt(node, "SpriteWidth")
  result.spriteHeight = jsonInt(node, "SpriteHeight")
  result.incubationTime = jsonInt(node, "IncubationTime", -1)
  for egg in jsonIntList(node, "EggItemIds"):
    result.eggItemIds.add $egg

proc loadFarmAnimalData*(path: string): Table[string, FarmAnimalData] =
  ## Reads the assetdump's farm_animals.json. A missing file is an empty
  ## table: pre-dump installs keep every menu closed rather than crashing.
  result = initTable[string, FarmAnimalData]()
  if not fileExists(path):
    return
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/FarmAnimals must be an object: " & path)
  for key, node in root:
    if node.kind == JObject:
      result[key] = parseAnimal(key, node)

proc animalData*(animals: Table[string, FarmAnimalData],
                 id: string): FarmAnimalData =
  if animals.hasKey(id): animals[id] else: FarmAnimalData(id: id)
