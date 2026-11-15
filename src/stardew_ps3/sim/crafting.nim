## Crafting system for Wave 4. Mirrors CraftingRecipe.cs:88-148 parsing and
## Farmer.addItemToInventoryBool merge semantics. Pure simulation — no render
## or platform imports so host tests can exercise recipe resolution without
## RSX/audio.

import std/[options, strutils, tables]
import ./items
import ../content/data

type
  CraftResult* = enum
    ## Outcome of a craft attempt, mirroring vanilla's success/failure paths.
    craftOk
    craftUnknownRecipe
    craftMissingIngredients
    craftInventoryFull

proc unqualifyId*(id: string): string =
  ## Strip a leading "(O)"/"(BC)"/... qualifier; anything else is returned
  ## verbatim. Mirrors the local-id half of ItemRegistry lookup.
  if id.len > 3 and id.startsWith("("):
    let close = id.find(')', 1)
    if close > 0:
      return id[(close + 1) ..< id.len]
  id

proc matchesIngredient*(item: ItemStack, token: string,
                        content: ContentData): bool =
  ## CraftingRecipe.ItemMatchesForCrafting (CraftingRecipe.cs:358-378):
  ##   * negative tokens are Object categories (-4 fish, -5 eggs, ...);
  ##   * -777 is the wild-seeds special case matching (O)495..(O)498
  ##     (CraftingRecipe.cs:264-271);
  ##   * everything else compares QualifiedItemId, with unqualified numeric
  ##     and string ids canonicalised to the "(O)" namespace.
  if token.len == 0:
    return false
  if token[0] == '-':
    if token == "-777":
      let qid = qualifiedId(item)
      return qid == "(O)495" or qid == "(O)496" or
             qid == "(O)497" or qid == "(O)498"
    var category = 0
    try:
      category = parseInt(token)
    except ValueError:
      return false
    let obj = objectById(content, unqualifyId(qualifiedId(item)))
    return obj.isSome and obj.get.category == category
  let want = if token.startsWith("("): token else: "(O)" & token
  qualifiedId(item) == want

proc hasIngredients*(inventory: Inventory,
                     recipe: CraftingRecipeData,
                     content: ContentData): bool =
  ## Non-mutating probe: true when every (itemId, count) pair in the recipe
  ## can be satisfied by summing matching stacks across the inventory. Mirrors
  ## DoesFarmerHaveAdditionalIngredientsInInventory (CraftingRecipe.cs:335-356)
  ## with ItemMatchesForCrafting for the per-item test.
  var needed = initTable[string, int]()
  for ing in recipe.ingredients:
    discard needed.mgetOrPut(ing.itemId, 0)
    needed[ing.itemId] += ing.count
  for slot in inventory.slots:
    if slot.isNone:
      continue
    for token in needed.keys:
      if matchesIngredient(slot.get, token, content):
        needed[token] -= slot.get.stack
  for _, remaining in needed:
    if remaining > 0:
      return false
  true

proc consumeIngredients*(inventory: var Inventory,
                         recipe: CraftingRecipeData,
                         content: ContentData) =
  ## Removes exactly the ingredient counts from the inventory. Caller must
  ## have verified hasIngredients first; this proc does not re-check and will
  ## silently skip missing stacks if called out of order. Mirrors
  ## CraftingRecipe.consumeIngredients (CraftingRecipe.cs:273-333) walking
  ## slots backwards and clearing emptied ones.
  var needed = initTable[string, int]()
  for ing in recipe.ingredients:
    discard needed.mgetOrPut(ing.itemId, 0)
    needed[ing.itemId] += ing.count
  for i in countdown(inventory.slots.len - 1, 0):
    if inventory.slots[i].isNone:
      continue
    for token in needed.keys:
      if needed[token] <= 0 or not matchesIngredient(inventory.slots[i].get, token, content):
        continue
      let take = min(inventory.slots[i].get.stack, needed[token])
      var updated = inventory.slots[i].get
      updated.stack -= take
      needed[token] -= take
      if updated.stack <= 0:
        inventory.slots[i] = none(ItemStack)
      else:
        inventory.slots[i] = some(updated)
      if inventory.slots[i].isNone:
        break

proc makeOutput*(recipe: CraftingRecipeData,
                 content: ContentData): Option[ItemStack] =
  ## Creates the first output item from the recipe. Vanilla picks randomly
  ## from itemToProduce when multiple outputs exist (CraftingRecipe.cs:194),
  ## but the port always takes index 0 because random selection adds no
  ## gameplay value for MVP crafting. Returns none when the recipe has no
  ## outputs or the object lookup fails.
  if recipe.outputs.len == 0:
    return none(ItemStack)
  let outp = recipe.outputs[0]
  let itemType = if recipe.isBigCraftable: "BigCraftable" else: "Object"
  # Always resolve price from objects table so sellToStorePrice works on
  # crafted items shipped via the bin. Display name falls back to the object's
  # DisplayName when the recipe doesn't override it.
  var displayName = recipe.displayName
  var price = 0
  let objOpt = objectById(content, outp.itemId)
  if objOpt.isSome:
    price = objOpt.get.price
    if displayName.len == 0:
      displayName = objOpt.get.displayName
  elif displayName.len == 0:
    displayName = outp.itemId
  some(ItemStack(
    uid: 0,  # caller assigns unique ID before persisting
    itemType: itemType,
    itemId: outp.itemId,
    name: displayName,
    stack: outp.count,
    quality: 0,
    price: price
  ))

proc tryCraft*(inventory: var Inventory,
               recipeName: string,
               recipes: Table[string, CraftingRecipeData],
               content: ContentData): tuple[result: CraftResult, item: Option[ItemStack]] =
  ## End-to-end craft attempt: validate recipe exists, check ingredients,
  ## probe inventory capacity, consume inputs, and produce output. Atomic —
  ## either fully succeeds or leaves the inventory untouched. Mirrors the
  ## sequence in CraftingPage.clickCraftButton (CraftingPage.cs:460-520).
  if not recipes.hasKey(recipeName):
    return (craftUnknownRecipe, none(ItemStack))
  let recipe = recipes[recipeName]
  if not hasIngredients(inventory, recipe, content):
    return (craftMissingIngredients, none(ItemStack))
  let output = makeOutput(recipe, content)
  if output.isNone:
    return (craftMissingIngredients, none(ItemStack))
  if not canAddAll(inventory, @[output.get]):
    return (craftInventoryFull, none(ItemStack))
  consumeIngredients(inventory, recipe, content)
  discard add(inventory, output.get)
  (craftOk, output)
