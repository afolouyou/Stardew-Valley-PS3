## Cooking simulation. Pure: no render, host or platform imports.
##
## Mirrors the cooking half of CraftingPage and CraftingRecipe:
##   * every recipe is listed, unlearned rows are "ghosted"
##     (CraftingPage.cs:233);
##   * ingredients match by item id, Object category or the -777 wild-seed
##     rule through CraftingRecipe.ItemMatchesForCrafting
##     (CraftingRecipe.cs:358-378);
##   * a cooked dish gets gold quality when the farmer also has seasoning
##     (item 917), which is consumed (CraftingPage.cs:438-450).

import std/[options, sets, tables]
import ./[crafting, items, rng]
import ../content/[cooking_data, data, map]

type
  CookResult* = enum
    cookOk
    cookUnknownRecipe
    cookNotKnown
    cookMissingIngredients
    cookHeldFull

  KitchenSpot* = enum
    kitchenNone
    kitchenStove
    kitchenFridge

const NoExtraItems: array[0, ItemStack] = []

proc kitchenSpotAt*(map: GameMap, tx, ty: int): KitchenSpot =
  ## FarmHouse.checkAction (FarmHouse.cs:694-704): the fridge is the Buildings
  ## tile with index 173, the stove is the tile carrying the Kitchen action
  ## (GameLocation.cs:9001-9004). Layer-tile properties win over tilesheet
  ## properties, same as every other Action lookup.
  let action = effectiveTileProperty(map, "Buildings", tx, ty, "Action")
  if action == "Kitchen" or action == "kitchen":
    return kitchenStove
  let tile = map.tileAt("Buildings", tx, ty)
  if tile.present and tile.sheet >= 0 and tile.sheet < map.tileSheets.len and
     map.tileSheets[tile.sheet].id == "untitled tile sheet" and
     tile.index == 173:
    return kitchenFridge
  kitchenNone

proc neededIngredients(recipe: CookingRecipeData): Table[string, int] =
  result = initTable[string, int]()
  for ing in recipe.ingredients:
    result[ing.itemId] = result.getOrDefault(ing.itemId, 0) + ing.count

proc hasIngredients*(inventory: Inventory, recipe: CookingRecipeData,
                     content: ContentData,
                     extra: openArray[ItemStack]): bool =
  ## Non-mutating probe over the player bag plus extra material containers
  ## (the fridge/mini-fridges passed to CraftingPage, GameLocation.cs:8207-
  ## 8232). Same token matching as the crafting page.
  let needed = neededIngredients(recipe)
  var remaining = needed
  for slot in inventory.slots:
    if slot.isNone:
      continue
    for token in remaining.keys:
      if remaining[token] > 0 and
         matchesIngredient(slot.get, token, content):
        remaining[token] -= slot.get.stack
  for item in extra:
    for token in remaining.keys:
      if remaining[token] > 0 and
         matchesIngredient(item, token, content):
        remaining[token] -= item.stack
  for _, left in remaining:
    if left > 0:
      return false
  true

proc hasIngredients*(inventory: Inventory, recipe: CookingRecipeData,
                     content: ContentData): bool =
  ## Bag-only probe, kept for callers with no material container.
  hasIngredients(inventory, recipe, content, NoExtraItems)

proc craftableCount*(inventory: Inventory, recipe: CookingRecipeData,
                     content: ContentData,
                     extra: openArray[ItemStack]): int =
  ## CraftingRecipe.getCraftableCount (CraftingRecipe.cs:456-492): the worst
  ## ingredient decides, -1 when the recipe has no ingredients. Extra
  ## containers count towards each ingredient, like getContainerContents.
  result = -1
  let needed = neededIngredients(recipe)
  for token, count in needed:
    var owned = 0
    for slot in inventory.slots:
      if slot.isSome and matchesIngredient(slot.get, token, content):
        owned += slot.get.stack
    for item in extra:
      if matchesIngredient(item, token, content):
        owned += item.stack
    let possible = if count > 0: owned div count else: 0
    if result == -1 or possible < result:
      result = possible

proc craftableCount*(inventory: Inventory, recipe: CookingRecipeData,
                     content: ContentData): int =
  craftableCount(inventory, recipe, content, NoExtraItems)

proc consumeIngredients*(inventory: var Inventory, recipe: CookingRecipeData,
                         content: ContentData) =
  ## Same backwards walk as CraftingRecipe.consumeIngredients
  ## (CraftingRecipe.cs:273-333). Caller has checked hasIngredients.
  var remaining = neededIngredients(recipe)
  for i in countdown(inventory.slots.len - 1, 0):
    if inventory.slots[i].isNone:
      continue
    for token in remaining.keys:
      if remaining[token] <= 0 or
         not matchesIngredient(inventory.slots[i].get, token, content):
        continue
      let take = min(inventory.slots[i].get.stack, remaining[token])
      var updated = inventory.slots[i].get
      updated.stack -= take
      remaining[token] -= take
      if updated.stack <= 0:
        inventory.slots[i] = none(ItemStack)
        break
      inventory.slots[i] = some(updated)

proc countIngredient*(inventory: Inventory, extra: openArray[ItemStack],
                       token: string, content: ContentData): int =
  ## Units of one ingredient token in the bag plus material containers, for
  ## the cooking page's "owned/count" detail lines.
  for slot in inventory.slots:
    if slot.isSome and matchesIngredient(slot.get, token, content):
      result += slot.get.stack
  for item in extra:
    if matchesIngredient(item, token, content):
      result += item.stack

proc consumeIngredients*(inventory: var Inventory, recipe: CookingRecipeData,
                         content: ContentData,
                         extra: var seq[ItemStack]) =
  ## CraftingRecipe.consumeIngredients with material containers
  ## (CraftingRecipe.cs:273-333): drain the player's bag first, then the extra
  ## containers in order, walking each backwards and removing emptied slots
  ## from the extra list (inventory.RemoveEmptySlots).
  var remaining = neededIngredients(recipe)
  for i in countdown(inventory.slots.len - 1, 0):
    if inventory.slots[i].isNone:
      continue
    for token in remaining.keys:
      if remaining[token] <= 0 or
         not matchesIngredient(inventory.slots[i].get, token, content):
        continue
      let take = min(inventory.slots[i].get.stack, remaining[token])
      var updated = inventory.slots[i].get
      updated.stack -= take
      remaining[token] -= take
      if updated.stack <= 0:
        inventory.slots[i] = none(ItemStack)
        break
      inventory.slots[i] = some(updated)
  for i in countdown(extra.len - 1, 0):
    for token in remaining.keys:
      if remaining[token] <= 0 or
         not matchesIngredient(extra[i], token, content):
        continue
      let take = min(extra[i].stack, remaining[token])
      extra[i].stack -= take
      remaining[token] -= take
      if extra[i].stack <= 0:
        break
  var kept: seq[ItemStack] = @[]
  for item in extra:
    if item.stack > 0:
      kept.add item
  extra = kept

proc hasSeasoning*(inventory: Inventory, content: ContentData): bool =
  ## (O)917, the "seasoning" ingredient CraftingPage adds for gold quality.
  countMatching(inventory, "917", content) > 0

proc makeCookingOutput*(recipe: CookingRecipeData, content: ContentData,
                        rng: var CompatRandom,
                        quality = 0): Option[ItemStack] =
  ## Reuse the crafting producer: it resolves the output id through
  ## Data/Objects, draws the entry from Game1.random exactly like
  ## CraftingRecipe.GetItemData (CraftingRecipe.cs:194-200) and fills the
  ## Object constructor fields.
  let asCrafting = CraftingRecipeData(
    ingredients: recipe.ingredients,
    outputs: recipe.outputs,
    isBigCraftable: false,
    unlockCondition: recipe.unlockCondition,
    displayName: recipe.displayName)
  result = makeOutput(asCrafting, content, rng)
  if result.isSome and quality > 0:
    var item = result.get
    item.quality = quality
    result = some(item)

proc mergeHeld*(held: var Option[ItemStack], item: ItemStack): bool =
  ## CraftingPage's heldItem branch (CraftingPage.cs:462-476): an empty hand
  ## takes the dish, a matching stack grows, anything else refuses.
  if held.isNone:
    held = some(item)
    return true
  var current = held.get
  if current.sameItem(item) and
     current.stack + item.stack <= maximumStackSize(current):
    current.stack += item.stack
    held = some(current)
    return true
  false

proc cookRecipeInto(inventory: var Inventory, extra: var seq[ItemStack],
                    held: var Option[ItemStack], recipeName: string,
                    data: CookingData, known: HashSet[string],
                    content: ContentData, rng: var CompatRandom):
    tuple[result: CookResult, seasoningUsed: bool] =
  if not data.recipes.hasKey(recipeName):
    return (cookUnknownRecipe, false)
  let recipe = data.recipes[recipeName]
  let isDefault = recipe.unlockCondition == "default"
  if not isDefault and not known.contains(recipeName):
    return (cookNotKnown, false)
  if not hasIngredients(inventory, recipe, content, extra):
    return (cookMissingIngredients, false)
  var seasoning = countMatching(inventory, "917", content) > 0
  if not seasoning:
    for item in extra:
      if matchesIngredient(item, "917", content):
        seasoning = true
        break
  let quality = if seasoning: 2 else: 0
  let output = makeCookingOutput(recipe, content, rng, quality)
  if output.isNone:
    return (cookMissingIngredients, false)
  if not mergeHeld(held, output.get):
    return (cookHeldFull, false)
  consumeIngredients(inventory, recipe, content, extra)
  var usedSeasoning = false
  if seasoning:
    # CraftingRecipe.ConsumeAdditionalIngredients for the 917 pair
    # (CraftingPage.cs:449-450, :480-487), bag first then containers.
    for i in countdown(inventory.slots.len - 1, 0):
      if inventory.slots[i].isSome and
         matchesIngredient(inventory.slots[i].get, "917", content):
        var updated = inventory.slots[i].get
        dec updated.stack
        if updated.stack <= 0:
          inventory.slots[i] = none(ItemStack)
        else:
          inventory.slots[i] = some(updated)
        usedSeasoning = true
        break
    if not usedSeasoning:
      for i in countdown(extra.len - 1, 0):
        if matchesIngredient(extra[i], "917", content):
          dec extra[i].stack
          if extra[i].stack <= 0:
            extra.delete(i)
          usedSeasoning = true
          break
  (cookOk, usedSeasoning)

proc cookRecipe*(inventory: var Inventory, held: var Option[ItemStack],
                 recipeName: string, data: CookingData,
                 known: HashSet[string], content: ContentData,
                 rng: var CompatRandom):
    tuple[result: CookResult, seasoningUsed: bool] =
  ## End-to-end cook attempt. The produced dish goes to heldItem, exactly like
  ## CraftingPage (CraftingPage.cs:433-504): the ingredients are consumed only
  ## after the hand accepted the dish.
  var extra: seq[ItemStack] = @[]
  cookRecipeInto(inventory, extra, held, recipeName, data, known, content, rng)

proc cookRecipe*(inventory: var Inventory, held: var Option[ItemStack],
                 recipeName: string, data: CookingData,
                 known: HashSet[string], content: ContentData,
                 rng: var CompatRandom, extra: var seq[ItemStack]):
    tuple[result: CookResult, seasoningUsed: bool] =
  ## Same cook, with the fridge/mini-fridge material containers available to
  ## both the ingredient probe and the consumption (GameLocation.cs:8207-8232).
  cookRecipeInto(inventory, extra, held, recipeName, data, known, content, rng)
