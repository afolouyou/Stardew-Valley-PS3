## Content tables for the Forge, Geode, Dye and Tailoring menus. Pure data
## parsing: no render, host or platform imports.
##
## objects.json already carries the geode drop graph (`GeodeDropsDefaultItems`,
## `GeodeDrops`) even though content/data.nim ignores those fields, so this
## module re-reads the same file for just the geode slice. Data/TailoringRecipes
## is not part of the current assetdump; when tailoring_recipes.json is absent
## the recipe list stays empty and the sewing machine only dyes and merges.

import std/[json, options, os, strutils, tables]
import ../sim/[geode, tailoring]

type
  ForgeData* = object
    geodes*: seq[GeodeInfo]
    tailorRecipes*: seq[TailorRecipe]
    ## True when the tailoring asset was found; the UI says so otherwise.
    tailoringLoaded*: bool

proc jsonStr(node: JsonNode, key: string): string =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return ""
  let value = node[key]
  if value.kind == JString: value.getStr else: ""

proc jsonInt(node: JsonNode, key: string, default = 0): int =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JInt: int(value.getInt)
  of JFloat: int(value.getFloat)
  of JString:
    try: parseInt(value.getStr)
    except ValueError: default
  else: default

proc jsonFloat(node: JsonNode, key: string, default = 0.0): float64 =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return default
  let value = node[key]
  case value.kind
  of JInt: float64(value.getInt)
  of JFloat: value.getFloat
  of JString:
    try: parseFloat(value.getStr)
    except ValueError: default
  else: default

proc jsonBool(node: JsonNode, key: string, default = false): bool =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return default
  let value = node[key]
  if value.kind == JBool: value.getBool else: default

proc jsonStrings(node: JsonNode, key: string): seq[string] =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return
  let value = node[key]
  if value.kind != JArray:
    return
  for entry in value:
    if entry.kind == JString:
      result.add entry.getStr

proc loadGeodeInfo*(path: string): seq[GeodeInfo] =
  ## One GeodeInfo per Data/Objects row that carries geode fields. The JSON is
  ## the typed ObjectData graph assetdump writes, so field names match
  ## ObjectDataDefinition (GeodeDropsDefaultItems, GeodeDrops, ContextTags).
  if not fileExists(path):
    return
  let root = parseFile(path)
  if root.kind != JObject:
    raise newException(ValueError, "Data/Objects must be an object: " & path)
  for id, node in root:
    if node.kind != JObject:
      continue
    if not node.hasKey("GeodeDrops") and not node.hasKey("GeodeDropsDefaultItems"):
      continue
    var info = GeodeInfo(itemId: id,
                         dropsDefaultItems: jsonBool(node, "GeodeDropsDefaultItems"),
                         contextTags: jsonStrings(node, "ContextTags"))
    if node.hasKey("GeodeDrops") and node["GeodeDrops"].kind == JArray:
      for entry in node["GeodeDrops"]:
        if entry.kind != JObject:
          continue
        info.drops.add GeodeDrop(
          id: jsonStr(entry, "Id"),
          chance: jsonFloat(entry, "Chance", 1.0),
          precedence: jsonInt(entry, "Precedence"),
          condition: jsonStr(entry, "Condition"),
          itemId: jsonStr(entry, "ItemId"),
          randomItemIds: jsonStrings(entry, "RandomItemId"),
          minStack: jsonInt(entry, "MinStack", -1),
          maxStack: jsonInt(entry, "MaxStack", -1),
          quality: jsonInt(entry, "Quality", -1))
    result.add info

proc loadTailorRecipes*(path: string): seq[TailorRecipe] =
  ## Data/TailoringRecipes rows. The asset is a List<TailorItemRecipe>; both
  ## the PascalCase member names and their camelCase JSON spellings are
  ## accepted so an assetdump spelling change does not silently empty the menu.
  if not fileExists(path):
    return
  let root = parseFile(path)
  if root.kind != JArray:
    raise newException(ValueError, "Data/TailoringRecipes must be an array: " & path)
  for node in root:
    if node.kind != JObject:
      continue
    var recipe = TailorRecipe(
      firstItemTags: jsonStrings(node, "FirstItemTags"),
      secondItemTags: jsonStrings(node, "SecondItemTags"),
      craftedItemId: jsonStr(node, "CraftedItemId"),
      craftedItemIds: jsonStrings(node, "CraftedItemIds"),
      craftedItemIdFeminine: jsonStr(node, "CraftedItemIdFeminine"))
    if recipe.firstItemTags.len == 0:
      recipe.firstItemTags = jsonStrings(node, "firstItemTags")
    if recipe.secondItemTags.len == 0:
      recipe.secondItemTags = jsonStrings(node, "secondItemTags")
    if recipe.craftedItemId.len == 0:
      recipe.craftedItemId = jsonStr(node, "craftedItemId")
    if recipe.craftedItemIds.len == 0:
      recipe.craftedItemIds = jsonStrings(node, "craftedItemIds")
    if recipe.craftedItemIdFeminine.len == 0:
      recipe.craftedItemIdFeminine = jsonStr(node, "craftedItemIdFeminine")
    result.add recipe

proc tailoringPath(dataDirectory: string): string =
  dataDirectory & "/tailoring_recipes.json"

proc loadForgeData*(dataDirectory: string): ForgeData =
  ForgeData(
    geodes: loadGeodeInfo(dataDirectory & "/objects.json"),
    tailorRecipes: loadTailorRecipes(tailoringPath(dataDirectory)),
    tailoringLoaded: fileExists(tailoringPath(dataDirectory)))
