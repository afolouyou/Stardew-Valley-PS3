## Data/Buildings: the carpenter blueprints (cost, materials, footprint,
## doors, interior map). The dump comes from the player's own install via
## tools/assetdump; nothing here is game content baked into the repository.
##
## Field names mirror StardewValley.GameData.Buildings.BuildingData
## (Building.cs reads them through TryGetData, Building.cs:453-520).

import std/[json, strutils, tables]

type
  BuildingMaterial* = object
    itemId*: string     ## qualified id, e.g. "(O)388"
    amount*: int

  BuildingData* = object
    id*: string         ## Data/Buildings key ("Coop", "Silo", ...)
    name*: string       ## localized Name token
    texture*: string    ## "Buildings\\Coop"
    sourceX*, sourceY*, sourceW*, sourceH*: int
    drawOffsetX*, drawOffsetY*: int
    sortTileOffset*: int
    sizeX*, sizeY*: int
    collisionMap*: seq[string]
    humanDoorX*, humanDoorY*: int
    animalDoorX*, animalDoorY*: int
    buildCost*: int
    buildMaterials*: seq[BuildingMaterial]
    buildDays*: int
    maxOccupants*: int
    hayCapacity*: int
    indoorMap*: string
    builder*: string
    buildCondition*: string
    magicalConstruction*: bool
    ## ValidOccupantTypes: the animal house kinds this building accepts
    ## (Building.cs GetData, FarmAnimal.CanLiveIn FarmAnimal.cs:1227-1237).
    validOccupantTypes*: seq[string]
    ## BuildingToUpgrade: the building type this blueprint upgrades
    ## (CarpenterMenu.cs:272, :1034-1050).
    buildingToUpgrade*: string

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

proc jsonBool(node: JsonNode, key: string, default = false): bool =
  if node.isNil or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JBool: value.getBool
  of JString: value.getStr.toLowerAscii == "true"
  else: default

proc jsonString(node: JsonNode, key: string): string =
  if node.isNil or not node.hasKey(key) or node[key].kind != JString:
    return ""
  node[key].getStr

proc pointX(node: JsonNode): int = jsonInt(node, "X", -1)
proc pointY(node: JsonNode): int = jsonInt(node, "Y", -1)

proc parseCollisionMap(node: JsonNode): seq[string] =
  ## The data value is a multi-line string of X/O rows with indentation.
  if node.isNil or node.kind != JString:
    return
  for line in node.getStr.splitLines:
    let row = line.strip
    if row.len > 0:
      result.add row

proc parseBuilding(id: string, node: JsonNode): BuildingData =
  result.id = id
  result.name = jsonString(node, "Name")
  result.texture = jsonString(node, "Texture")
  let source = node{"SourceRect"}
  result.sourceX = jsonInt(source, "X")
  result.sourceY = jsonInt(source, "Y")
  result.sourceW = jsonInt(source, "Width")
  result.sourceH = jsonInt(source, "Height")
  let draw = node{"DrawOffset"}
  result.drawOffsetX = jsonInt(draw, "X")
  result.drawOffsetY = jsonInt(draw, "Y")
  result.sortTileOffset = jsonInt(node, "SortTileOffset")
  let size = node{"Size"}
  result.sizeX = jsonInt(size, "X")
  result.sizeY = jsonInt(size, "Y")
  result.collisionMap = parseCollisionMap(node{"CollisionMap"})
  result.humanDoorX = pointX(node{"HumanDoor"})
  result.humanDoorY = pointY(node{"HumanDoor"})
  result.animalDoorX = pointX(node{"AnimalDoor"})
  result.animalDoorY = pointY(node{"AnimalDoor"})
  result.buildCost = jsonInt(node, "BuildCost")
  if node.hasKey("BuildMaterials") and node["BuildMaterials"].kind == JArray:
    for material in node["BuildMaterials"]:
      result.buildMaterials.add BuildingMaterial(
        itemId: jsonString(material, "ItemId"),
        amount: jsonInt(material, "Amount", 1))
  result.buildDays = jsonInt(node, "BuildDays")
  result.maxOccupants = jsonInt(node, "MaxOccupants")
  result.hayCapacity = jsonInt(node, "HayCapacity")
  result.indoorMap = jsonString(node, "IndoorMap")
  result.builder = jsonString(node, "Builder")
  result.buildCondition = jsonString(node, "BuildCondition")
  result.magicalConstruction = jsonBool(node, "MagicalConstruction")
  result.buildingToUpgrade = jsonString(node, "BuildingToUpgrade")
  if node.hasKey("ValidOccupantTypes") and
     node["ValidOccupantTypes"].kind == JArray:
    for occupant in node["ValidOccupantTypes"]:
      if occupant.kind == JString:
        result.validOccupantTypes.add occupant.getStr

proc loadBuildingData*(path: string): Table[string, BuildingData] =
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/Buildings must be an object: " & path)
  result = initTable[string, BuildingData]()
  for key, node in root:
    if node.kind == JObject:
      result[key] = parseBuilding(key, node)

proc blueprint*(buildings: Table[string, BuildingData],
                id: string): BuildingData =
  ## The row for an id, or a default when the install predates the dump.
  if buildings.hasKey(id): buildings[id] else: BuildingData(id: id)
