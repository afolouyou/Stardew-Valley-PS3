## Data/CookingRecipes loader and parser.
##
## Kept out of content/data.nim on purpose: Data/CookingRecipes uses a
## different field layout from Data/CraftingRecipes, so sharing the crafting
## parser would read the wrong indices. The format is documented on
## CraftingRecipe's index constants (CraftingRecipe.cs:20-33):
##   ingredients / unused / outputs / unlock conditions / display name

import std/[json, os, strutils, tables]

type
  CookingIngredient* = tuple[itemId: string, count: int]

  CookingRecipeData* = object
    ## One row of Data/CookingRecipes.
    ingredients*: seq[CookingIngredient]
    outputs*: seq[CookingIngredient]
    unlockCondition*: string
    displayName*: string

  CookingData* = object
    recipes*: Table[string, CookingRecipeData]
    ## JSON insertion order, i.e. the asset's own order. CraftingPage keeps
    ## the cookingRecipes dictionary order and only moves "Moss Soup" to the
    ## end (CraftingPage.cs:121-146).
    order*: seq[string]

proc parsePairs(raw: string): seq[CookingIngredient] =
  ## Space-separated "id count id count ..." with an implicit count of 1 when
  ## the count is absent (ArgUtility.GetInt(..., i + 1, 1),
  ## CraftingRecipe.cs:124-127 and :136-140).
  let parts = raw.strip().splitWhitespace()
  var i = 0
  while i < parts.len:
    let itemId = parts[i]
    var count = 1
    if i + 1 < parts.len:
      try:
        count = parseInt(parts[i + 1])
      except ValueError:
        count = 1
    result.add (itemId, count)
    i += 2

proc parseCookingRecipe*(raw: string): CookingRecipeData =
  ## Parse one slash-delimited Data/CookingRecipes value.
  let fields = raw.split('/')
  if fields.len > 0:
    result.ingredients = parsePairs(fields[0])
  if fields.len > 2:
    result.outputs = parsePairs(fields[2])
  if fields.len > 3:
    result.unlockCondition = fields[3].strip()
  if fields.len > 4:
    result.displayName = fields[4].strip()
    if result.displayName == "null":
      result.displayName = ""

proc loadCookingDataFromJson*(payload: string): CookingData =
  ## Dictionary<string,string> as emitted by assetdump.
  result.recipes = initTable[string, CookingRecipeData]()
  let root = parseJson(payload)
  if root.kind != JObject:
    raise newException(ValueError, "cooking recipes must be an object")
  for key, node in root:
    if node.kind == JString:
      result.recipes[key] = parseCookingRecipe(node.getStr)
      result.order.add key

proc loadCookingData*(path: string): CookingData =
  ## Optional at runtime: an install without cooking_recipes.json simply has
  ## no cooking recipes, exactly like the other optional dump tables.
  result.recipes = initTable[string, CookingRecipeData]()
  if not fileExists(path):
    return
  result = loadCookingDataFromJson(readFile(path))
