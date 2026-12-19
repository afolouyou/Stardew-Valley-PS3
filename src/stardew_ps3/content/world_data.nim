## Data/Locations, Data/WildTrees and Data/FloorsAndPaths loaders.
##
## tools/assetdump serializes the typed 1.6 data graphs with IncludeFields, so
## the JSON keys are exactly the C# field names. This module is the content
## adapter: it parses the raw nodes into the pure records sim/ consumes
## (FishSpawnRule, ForageSpawnRule, WildTreeData, FloorPathData). No gameplay
## rules live here.
##
## Sources:
##   StardewValley.GameData.Locations/LocationData.cs
##   StardewValley.GameData.Locations/SpawnFishData.cs
##   StardewValley.GameData.Locations/SpawnForageData.cs
##   StardewValley.GameData.WildTrees/WildTreeData.cs
##   StardewValley.GameData.FloorsAndPaths/FloorPathData.cs

import std/[json, options, os, strutils, tables]
import ../sim/[calendar, fishing, forage, terrain_features]

type
  LocationData* = object
    ## One Data/Locations row. Only the fields the port reads are typed; the
    ## music and query-only fields stay in the JSON dump.
    name*: string
    fish*: seq[FishSpawnRule]
    forage*: seq[ForageSpawnRule]
    artifacts*: seq[ArtifactSpotRule]
    minDailyWeeds*, maxDailyWeeds*: int
    firstDayWeedMultiplier*: int
    minDailyForageSpawn*, maxDailyForageSpawn*: int
    maxSpawnedForageAtOnce*: int
    chanceForClay*: float64
    canPlantHere*: Option[bool]
    canHaveGreenRainSpawns*: bool

  LocationDataSet* = Table[string, LocationData]
    ## Keyed by the Data/Locations entry name, including "Default".

  FloorPathData* = object
    ## One Data/FloorsAndPaths row (FloorPathData.cs).
    id*: string
    itemId*: string
    texture*: string
    cornerX*, cornerY*: int
    winterTexture*: string
    winterCornerX*, winterCornerY*: int
    placementSound*: string
    removalSound*: string
    removalDebrisType*: int
    footstepSound*: string
    connectType*: int
    shadowType*: int
    cornerSize*: int
    farmSpeedBuff*: float64

  FloorPathTable* = Table[string, FloorPathData]

  WorldData* = object
    locations*: LocationDataSet
    wildTrees*: WildTreeTable
    floorsAndPaths*: FloorPathTable

# --- JSON helpers ----------------------------------------------------------

proc jInt(node: JsonNode, key: string, default = 0): int =
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JInt:
    node[key].getInt
  else:
    default

proc jFloat(node: JsonNode, key: string, default = 0.0): float64 =
  if node.kind == JObject and node.hasKey(key):
    case node[key].kind
    of JFloat: node[key].getFloat
    of JInt: float64(node[key].getInt)
    else: default
  else:
    default

proc jStr(node: JsonNode, key: string, default = ""): string =
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JString:
    node[key].getStr
  else:
    default

proc jBool(node: JsonNode, key: string, default = false): bool =
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JBool:
    node[key].getBool
  else:
    default

proc jOptInt(node: JsonNode, key: string): int =
  ## Nullable<int>/enum? fields serialize as the value or null.
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JInt:
    node[key].getInt
  else:
    -1

proc jList(node: JsonNode, key: string): JsonNode =
  if node.kind == JObject and node.hasKey(key) and node[key].kind == JArray:
    node[key]
  else:
    newJArray()

proc jStrings(node: JsonNode, key: string): seq[string] =
  let list = jList(node, key)
  for entry in list:
    if entry.kind == JString:
      result.add entry.getStr

proc jObjects(node: JsonNode, key: string): seq[JsonNode] =
  for entry in jList(node, key):
    if entry.kind == JObject:
      result.add entry

proc jRectX(node: JsonNode, key: string): tuple[x, y, w, h: int] =
  ## Rectangle? serializes with its fields; a null rectangle is absent.
  if node.kind != JObject or not node.hasKey(key) or node[key].kind != JObject:
    return (-1, -1, -1, -1)
  let r = node[key]
  (jInt(r, "X"), jInt(r, "Y"), jInt(r, "Width"), jInt(r, "Height"))

proc qualified(id: string): string =
  ## Item ids in the data are already qualified ("(O)16"). Keep the raw id for
  ## the spawn rule so matching stays exact.
  id

# --- Data/Locations --------------------------------------------------------

proc parseFishSpawn(node: JsonNode): FishSpawnRule =
  result.id = jStr(node, "Id")
  result.itemId = qualified(jStr(node, "ItemId"))
  result.randomItemIds = jStrings(node, "RandomItemId")
  result.chance = jFloat(node, "Chance", 1.0)
  result.season = jOptInt(node, "Season")
  result.fishAreaId = jStr(node, "FishAreaId")
  (result.bobberX, result.bobberY, result.bobberW,
   result.bobberH) = jRectX(node, "BobberPosition")
  (result.playerX, result.playerY, result.playerW,
   result.playerH) = jRectX(node, "PlayerPosition")
  result.minFishingLevel = jInt(node, "MinFishingLevel")
  result.minDistanceFromShore = jInt(node, "MinDistanceFromShore")
  result.maxDistanceFromShore = jInt(node, "MaxDistanceFromShore", -1)
  result.applyDailyLuck = jBool(node, "ApplyDailyLuck")
  result.curiosityLureBuff = jFloat(node, "CuriosityLureBuff", -1.0)
  result.specificBaitBuff = jFloat(node, "SpecificBaitBuff")
  result.specificBaitMultiplier = jFloat(node, "SpecificBaitMultiplier", 1.66)
  result.catchLimit = jInt(node, "CatchLimit", -1)
  result.isBossFish = jBool(node, "IsBossFish")
  result.setFlagOnCatch = jStr(node, "SetFlagOnCatch")
  result.requireMagicBait = jBool(node, "RequireMagicBait")
  result.precedence = jInt(node, "Precedence")
  result.ignoreFishDataRequirements = jBool(node, "IgnoreFishDataRequirements")
  result.canBeInherited = jBool(node, "CanBeInherited", true)
  result.chanceBoostPerLuckLevel = jFloat(node, "ChanceBoostPerLuckLevel")
  result.useFishCaughtSeededRandom = jBool(node, "UseFishCaughtSeededRandom")
  result.condition = jStr(node, "Condition")

proc parseForageSpawn(node: JsonNode): ForageSpawnRule =
  result.id = jStr(node, "Id")
  result.itemId = qualified(jStr(node, "ItemId"))
  result.chance = jFloat(node, "Chance", 1.0)
  result.season = jOptInt(node, "Season")
  result.condition = jStr(node, "Condition")

proc parseLocation(name: string, node: JsonNode): LocationData =
  result.name = name
  for entry in jObjects(node, "Fish"):
    result.fish.add parseFishSpawn(entry)
  for entry in jObjects(node, "Forage"):
    result.forage.add parseForageSpawn(entry)
  for entry in jObjects(node, "ArtifactSpots"):
    result.artifacts.add ArtifactSpotRule(
      id: jStr(entry, "Id"),
      itemId: qualified(jStr(entry, "ItemId")),
      chance: jFloat(entry, "Chance", 1.0),
      precedence: jInt(entry, "Precedence"),
      condition: jStr(entry, "Condition"),
      continueOnDrop: jBool(entry, "ContinueOnDrop"))
  result.minDailyWeeds = jInt(node, "MinDailyWeeds", 2)
  result.maxDailyWeeds = jInt(node, "MaxDailyWeeds", 5)
  result.firstDayWeedMultiplier = jInt(node, "FirstDayWeedMultiplier", 15)
  result.minDailyForageSpawn = jInt(node, "MinDailyForageSpawn", 1)
  result.maxDailyForageSpawn = jInt(node, "MaxDailyForageSpawn", 4)
  result.maxSpawnedForageAtOnce = jInt(node, "MaxSpawnedForageAtOnce", 6)
  result.chanceForClay = jFloat(node, "ChanceForClay", 0.03)
  if node.kind == JObject and node.hasKey("CanPlantHere") and
     node["CanPlantHere"].kind == JBool:
    result.canPlantHere = some(node["CanPlantHere"].getBool)
  else:
    result.canPlantHere = none(bool)
  result.canHaveGreenRainSpawns = jBool(node, "CanHaveGreenRainSpawns", true)

proc parseLocationsJson*(node: JsonNode): LocationDataSet =
  result = initTable[string, LocationData]()
  if node.kind != JObject:
    return
  for name, entry in node:
    if entry.kind == JObject:
      result[name] = parseLocation(name, entry)

proc locationDataFor*(data: LocationDataSet, name: string): LocationData =
  ## The row for a location, or the "Default" row when it has none
  ## (GameLocation.GetData, GameLocation.cs:14352-14380).
  if data.hasKey(name):
    return data[name]
  if data.hasKey("Default"):
    return data["Default"]
  LocationData(name: name, minDailyWeeds: 2, maxDailyWeeds: 5,
               firstDayWeedMultiplier: 15, minDailyForageSpawn: 1,
               maxDailyForageSpawn: 4, maxSpawnedForageAtOnce: 6,
               chanceForClay: 0.03, canHaveGreenRainSpawns: true)

proc fishSpawnsFor*(data: LocationDataSet, name: string): seq[FishSpawnRule] =
  ## Default + location rows in that order, exactly the concatenation at
  ## GameLocation.cs:13963-13966 (sorting happens in sim/fishing).
  if data.hasKey("Default"):
    result.add data["Default"].fish
  if data.hasKey(name):
    result.add data[name].fish

proc forageSpawnsFor*(data: LocationDataSet, name: string): seq[ForageSpawnRule] =
  ## Default + location forage rows (GameLocation.cs:15167).
  if data.hasKey("Default"):
    result.add data["Default"].forage
  if data.hasKey(name):
    result.add data[name].forage

proc artifactSpawnsFor*(data: LocationDataSet,
                        name: string): seq[ArtifactSpotRule] =
  ## Default + location artifact rows (GameLocation.cs:14297-14301).
  if data.hasKey("Default"):
    result.add data["Default"].artifacts
  if data.hasKey(name):
    result.add data[name].artifacts

# --- Data/WildTrees --------------------------------------------------------

proc parseChopItem(node: JsonNode): WildTreeChopItem =
  result.id = jStr(node, "Id")
  result.itemId = qualified(jStr(node, "ItemId"))
  result.condition = jStr(node, "Condition")
  result.season = jOptInt(node, "Season")
  result.chance = jFloat(node, "Chance", 1.0)
  result.minStack = jInt(node, "MinStack", 1)
  result.maxStack = jInt(node, "MaxStack", -1)
  result.minSize = jInt(node, "MinSize")
  result.maxSize = jInt(node, "MaxSize")
  result.forStump = jBool(node, "ForStump")

proc parseTapItem(node: JsonNode): WildTreeTapItem =
  result.id = jStr(node, "Id")
  result.itemId = qualified(jStr(node, "ItemId"))
  result.condition = jStr(node, "Condition")
  result.previousItemIds = jStrings(node, "PreviousItemId")
  result.season = jOptInt(node, "Season")
  result.chance = jFloat(node, "Chance", 1.0)
  result.daysUntilReady = jInt(node, "DaysUntilReady")
  for modifier in jObjects(node, "DaysUntilReadyModifiers"):
    result.daysUntilReadyModifiers.add TapDayModifier(
      condition: jStr(modifier, "Condition"),
      modification: jInt(modifier, "Modification"),
      amount: jFloat(modifier, "Amount"))

proc parseWildTree(treeType: string, node: JsonNode): WildTreeData =
  result = defaultWildTreeData(treeType)
  if node.kind != JObject:
    return
  result.seedItemId = jStr(node, "SeedItemId")
  result.seedPlantable = jBool(node, "SeedPlantable", true)
  result.growthChance = jFloat(node, "GrowthChance", TreeGrowthChance)
  result.fertilizedGrowthChance =
    jFloat(node, "FertilizedGrowthChance", TreeFertilizedGrowthChance)
  result.seedSpreadChance = jFloat(node, "SeedSpreadChance", TreeSeedSpreadChance)
  result.seedOnShakeChance = jFloat(node, "SeedOnShakeChance", 0.05)
  result.seedOnChopChance = jFloat(node, "SeedOnChopChance", 0.75)
  result.dropWoodOnChop = jBool(node, "DropWoodOnChop", true)
  result.dropHardwoodOnLumberChop =
    jBool(node, "DropHardwoodOnLumberChop", true)
  result.isLeafy = jBool(node, "IsLeafy", true)
  result.isLeafyInWinter = jBool(node, "IsLeafyInWinter")
  result.isLeafyInFall = jBool(node, "IsLeafyInFall", true)
  result.growsInWinter = jBool(node, "GrowsInWinter")
  result.isStumpDuringWinter = jBool(node, "IsStumpDuringWinter")
  result.growsMoss = jBool(node, "GrowsMoss")
  for entry in jObjects(node, "ChopItems"):
    result.chopItems.add parseChopItem(entry)
  for entry in jObjects(node, "TapItems"):
    result.tapItems.add parseTapItem(entry)
  for entry in jObjects(node, "SeedDropItems"):
    result.seedDropItems.add parseChopItem(entry)

proc parseWildTreesJson*(node: JsonNode): WildTreeTable =
  result = initTable[string, WildTreeData]()
  if node.kind != JObject:
    return
  for treeType, entry in node:
    result[treeType] = parseWildTree(treeType, entry)

# --- Data/FloorsAndPaths ---------------------------------------------------

proc parseFloorPath(node: JsonNode): FloorPathData =
  result.id = jStr(node, "Id")
  result.itemId = qualified(jStr(node, "ItemId"))
  result.texture = jStr(node, "Texture")
  let corner = if node.hasKey("Corner"): node["Corner"] else: newJNull()
  result.cornerX = jInt(corner, "X")
  result.cornerY = jInt(corner, "Y")
  result.winterTexture = jStr(node, "WinterTexture")
  let winterCorner =
    if node.hasKey("WinterCorner"): node["WinterCorner"] else: newJNull()
  result.winterCornerX = jInt(winterCorner, "X")
  result.winterCornerY = jInt(winterCorner, "Y")
  result.placementSound = jStr(node, "PlacementSound")
  result.removalSound = jStr(node, "RemovalSound")
  result.removalDebrisType = jInt(node, "RemovalDebrisType", 14)
  result.footstepSound = jStr(node, "FootstepSound")
  result.connectType = jInt(node, "ConnectType")
  result.shadowType = jInt(node, "ShadowType")
  result.cornerSize = jInt(node, "CornerSize", 4)
  result.farmSpeedBuff = jFloat(node, "FarmSpeedBuff", -1.0)

proc parseFloorsAndPathsJson*(node: JsonNode): FloorPathTable =
  result = initTable[string, FloorPathData]()
  if node.kind != JObject:
    return
  for id, entry in node:
    if entry.kind == JObject:
      result[id] = parseFloorPath(entry)

proc floorPathForItem*(paths: FloorPathTable, itemId: string): Option[FloorPathData] =
  ## Lookup by the unqualified item id ("328" for Wood Floor).
  let bare = if itemId.startsWith("(O)"): itemId[3 .. ^1] else: itemId
  for row in paths.values:
    if row.itemId == bare or row.itemId == "(O)" & bare:
      return some(row)
  none(FloorPathData)

proc farmSpeedBuff*(paths: FloorPathTable, itemId: string): float64 =
  ## FloorPathData.FarmSpeedBuff: the Farm-only walk boost for a placed path
  ## (negative means "use the vanilla path default", so it resolves to 0 here).
  let row = floorPathForItem(paths, itemId)
  if row.isSome and row.get.farmSpeedBuff > 0:
    row.get.farmSpeedBuff
  else:
    0.0

# --- entry point -----------------------------------------------------------

proc readJson(path: string, into: var JsonNode): bool =
  if not fileExists(path):
    return false
  try:
    into = parseFile(path)
    true
  except CatchableError:
    false

proc loadWorldData*(dataDirectory: string): WorldData =
  ## Reads `<dataDirectory>/locations.json`, `wild_trees.json` and
  ## `floors_and_paths.json`. Missing or malformed files leave the matching
  ## table empty so the game still runs with sim defaults.
  result.locations = initTable[string, LocationData]()
  result.wildTrees = initTable[string, WildTreeData]()
  result.floorsAndPaths = initTable[string, FloorPathData]()
  var node: JsonNode
  if readJson(dataDirectory / "locations.json", node):
    result.locations = parseLocationsJson(node)
  if readJson(dataDirectory / "wild_trees.json", node):
    result.wildTrees = parseWildTreesJson(node)
  if readJson(dataDirectory / "floors_and_paths.json", node):
    result.floorsAndPaths = parseFloorsAndPathsJson(node)
