## Data/Fish loader. The legacy Data/Fish asset is a dictionary of
## id -> `/`-joined string; tools/assetdump emits it verbatim as
## `data/fish.json`. The column meanings are the ones the game code reads:
##
##   GameLocation.CheckGenericFishRequirements (GameLocation.cs:14071-14200)
##   BobberBar constructor                    (BobberBar.cs:151-184)
##   CrabPot.DayUpdate                        (CrabPot.cs:389-441)
##
## This module is the content adapter: it parses the raw rows into the pure
## FishEntry records that sim/fishing consumes. No rules live here.

import std/[json, os, strutils, tables]
import ../sim/fishing

proc intOr(parts: openArray[string], index, default: int): int =
  if index < 0 or index >= parts.len:
    return default
  try:
    parseInt(parts[index].strip)
  except ValueError:
    default

proc floatOr(parts: openArray[string], index: int, default: float64): float64 =
  if index < 0 or index >= parts.len:
    return default
  try:
    parseFloat(parts[index].strip)
  except ValueError:
    default

proc strOr(parts: openArray[string], index: int, default = ""): string =
  if index < 0 or index >= parts.len:
    return default
  parts[index]

proc boolOr(parts: openArray[string], index: int, default = false): bool =
  if index < 0 or index >= parts.len:
    return default
  case parts[index].strip.toLowerAscii
  of "true": true
  of "false": false
  else: default

proc parseBehavior(value: string): FishBehavior =
  ## BobberBar.cs:166-179.
  case value.strip.toLowerAscii
  of "dart": fbDart
  of "smooth": fbSmooth
  of "sinker", "sink": fbSinker
  of "floater": fbFloater
  else: fbMixed

proc parseFishEntry*(itemId, raw: string): FishEntry =
  ## One Data/Fish row. Trap rows reuse the columns differently
  ## (CrabPot.cs:395-400): column 2 is the chance, column 3 the bait list and
  ## column 4 the water types.
  result = FishEntry(itemId: itemId)
  let parts = raw.split('/')
  if parts.len == 0:
    return
  result.name = parts[0]
  if strOr(parts, 1) == "trap":
    result.isTrap = true
    result.crabPotChance = floatOr(parts, 2, 0.0)
    result.crabPotBaitPreferences = strOr(parts, 3)
    result.crabPotFishTypes = strOr(parts, 4).splitWhitespace
    return
  result.difficulty = intOr(parts, 1, 0)
  result.behavior = parseBehavior(strOr(parts, 2, "mixed"))
  result.minSize = intOr(parts, 3, 1)
  result.maxSize = intOr(parts, 4, 10)
  result.timeSpans = strOr(parts, 5)
  result.seasons = strOr(parts, 6)
  result.weather = strOr(parts, 7)
  result.baitPreferences = strOr(parts, 8)
  result.maxDepth = intOr(parts, 9, 0)
  result.chance = floatOr(parts, 10, 0.0)
  result.depthMultiplier = floatOr(parts, 11, 0.0)
  result.minLevel = intOr(parts, 12, 0)
  result.isTutorialFish = boolOr(parts, 13)

proc parseFishJson*(node: JsonNode): FishTable =
  ## `{"137": "Smallmouth Bass/28/mixed/...", ...}` to FishTable.
  result = initTable[string, FishEntry]()
  if node.kind != JObject:
    return
  for itemId, value in node:
    if value.kind != JString:
      continue
    result[itemId] = parseFishEntry(itemId, value.getStr)

proc loadFishData*(dataDirectory: string): FishTable =
  ## Reads `<dataDirectory>/fish.json`. A missing or malformed dump falls back
  ## to the built-in MvpFish table so the game still runs.
  let path = dataDirectory / "fish.json"
  if not fileExists(path):
    return defaultFishTable()
  try:
    result = parseFishJson(parseFile(path))
  except CatchableError:
    result = defaultFishTable()
  if result.len == 0:
    result = defaultFishTable()
