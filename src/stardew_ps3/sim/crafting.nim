## Crafting system for Wave 4. Mirrors CraftingRecipe.cs:88-148 parsing and
## Farmer.addItemToInventoryBool merge semantics. Pure simulation — no render
## or platform imports so host tests can exercise recipe resolution without
## RSX/audio.

import std/[options, sets, strutils, tables]
import ./items
import ./profession_effects
import ./rng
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

proc countMatching*(inventory: Inventory, token: string,
                    content: ContentData): int =
  ## Live count of inventory items matching one ingredient token, for the
  ## crafting menu's owned/required readout. Mirrors the per-token counts
  ## DoesFarmerHaveAdditionalIngredientsInInventory accumulates
  ## (CraftingRecipe.cs:335-356). Allocation-free so the menu can call it for
  ## every visible ingredient line each frame.
  for slot in inventory.slots:
    if slot.isSome and matchesIngredient(slot.get, token, content):
      result += slot.get.stack

proc plainLabel(displayName, internalName: string): string =
  ## Data/Objects and Data/BigCraftables ship DisplayName as a
  ## "[LocalizedText Strings\\...]" token because the port dumps no Strings
  ## asset. The internal Name is the authored English label, so prefer it
  ## whenever the display value is a token (or empty).
  if displayName.len > 0 and not displayName.startsWith("[LocalizedText"):
    displayName
  elif internalName.len > 0:
    internalName
  else:
    displayName

proc ingredientLabel*(token: string, content: ContentData): string =
  ## Human-readable name for an ingredient token. Category tokens use the
  ## Object category constants (Object.cs:185-241), -777 is the wild-seeds
  ## special rule (CraftingRecipe.cs:264-271), and anything else resolves
  ## through Data/Objects with the raw token as a fallback.
  case token
  of "-777": return "Wild Seeds"
  of "-81": return "Greens"
  of "-80": return "Flowers"
  of "-79": return "Fruit"
  of "-75": return "Vegetables"
  of "-74": return "Seeds"
  of "-26": return "Artisan Goods"
  of "-25": return "Ingredients"
  of "-24": return "Furniture"
  of "-22": return "Tackle"
  of "-21": return "Bait"
  of "-20": return "Junk"
  of "-19": return "Fertilizer"
  of "-16": return "Building Resources"
  of "-15": return "Metal Resources"
  of "-14": return "Meat"
  of "-12": return "Minerals"
  of "-9": return "Big Craftable"
  of "-8": return "Crafting"
  of "-7": return "Cooking"
  of "-6": return "Milk"
  of "-5": return "Eggs"
  of "-4": return "Fish"
  of "-2": return "Gems"
  else: discard
  let obj = objectById(content, unqualifyId(token))
  if obj.isSome:
    return plainLabel(obj.get.displayName, obj.get.name)
  token

proc effectiveIngredients*(recipe: CraftingRecipeData,
                            professions: Professions): seq[tuple[itemId: string, count: int]] =
  ## CraftingRecipe.cs:140-148: Trapper (profession 7) crafts the Crab Pot from
  ## 25 wood + 2 iron bars instead of 40 wood + 3 copper bars.
  if recipe.outputs.len > 0 and recipe.outputs[0].itemId == "710" and
     professions.contains(PrTrapper):
    result.add ("388", 25)
    result.add ("334", 2)
  else:
    result = recipe.ingredients

proc hasIngredients*(inventory: Inventory,
                     recipe: CraftingRecipeData,
                     content: ContentData,
                     professions: Professions = initHashSet[int]()): bool =
  ## Non-mutating probe: true when every (itemId, count) pair in the recipe
  ## can be satisfied by summing matching stacks across the inventory. Mirrors
  ## DoesFarmerHaveAdditionalIngredientsInInventory (CraftingRecipe.cs:335-356)
  ## with ItemMatchesForCrafting for the per-item test.
  var needed = initTable[string, int]()
  for ing in effectiveIngredients(recipe, professions):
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
                         content: ContentData,
                         professions: Professions = initHashSet[int]()) =
  ## Removes exactly the ingredient counts from the inventory. Caller must
  ## have verified hasIngredients first; this proc does not re-check and will
  ## silently skip missing stacks if called out of order. Mirrors
  ## CraftingRecipe.consumeIngredients (CraftingRecipe.cs:273-333) walking
  ## slots backwards and clearing emptied ones.
  var needed = initTable[string, int]()
  for ing in effectiveIngredients(recipe, professions):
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
                 content: ContentData,
                 rng: var CompatRandom): Option[ItemStack] =
  ## Creates the crafted output item. Vanilla resolves the produced id with
  ## GetItemData(useFirst: false) -> Game1.random.ChooseFrom(itemToProduce)
  ## (CraftingRecipe.cs:194-200): the pick draws Next(count) from the shared
  ## Game1.random stream even for single-entry lists, so the port draws the
  ## same way instead of always taking index 0. Callers feed the world's
  ## shared stream; the port does not yet re-seed it from the day RNG for
  ## every draw site, so per-day draw-order parity with PC is a documented
  ## seam. Returns none when the recipe has no outputs or the lookup fails.
  if recipe.outputs.len == 0:
    return none(ItemStack)
  let outp = rng.choose(recipe.outputs)
  let itemType = if recipe.isBigCraftable: "BigCraftable" else: "Object"
  # Resolve display name/price from the table that owns the output namespace:
  # Data/BigCraftables for big craftables, Data/Objects otherwise. Recipe
  # display overrides win when present.
  var displayName = recipe.displayName
  if displayName.startsWith("[LocalizedText"):
    # Recipe-level display overrides are localized tokens too (Transmute,
    # Wild Seeds); fall back to the produced item's own label.
    displayName = ""
  var price = 0
  let localId = unqualifyId(outp.itemId)
  if recipe.isBigCraftable:
    if content.bigCraftables.hasKey(localId):
      let crafted = content.bigCraftables[localId]
      price = crafted.price
      if displayName.len == 0:
        displayName = plainLabel(crafted.displayName, crafted.name)
  else:
    let objOpt = objectById(content, localId)
    if objOpt.isSome:
      price = objOpt.get.price
      if displayName.len == 0:
        displayName = plainLabel(objOpt.get.displayName, objOpt.get.name)
  if displayName.len == 0:
    displayName = outp.itemId
  var item = initItemStack(itemType, outp.itemId, outp.count)
  item.name = displayName
  item.price = price
  let localDataId = unqualifyId(outp.itemId)
  if recipe.isBigCraftable:
    if content.bigCraftables.hasKey(localDataId):
      # Big-craftable constructor (Object.cs:860-879): type "Crafting",
      # Category -9, sprite index from Data/BigCraftables.
      item.applyBigCraftableData(content.bigCraftables[localDataId])
      item.name = displayName
      item.price = price
  elif content.objects.hasKey(localDataId):
    # Object constructor data resolution (Object.cs:886-900), keeping the
    # recipe's display label in <name> for the menu readout.
    item.applyObjectData(content.objects[localDataId])
    item.name = displayName
    item.price = price
  some(item)

proc tryCraft*(inventory: var Inventory,
               recipeName: string,
               recipes: Table[string, CraftingRecipeData],
               content: ContentData,
               rng: var CompatRandom,
               professions: Professions = initHashSet[int]()): tuple[result: CraftResult, item: Option[ItemStack]] =
  ## End-to-end craft attempt: validate recipe exists, check ingredients,
  ## probe inventory capacity, consume inputs, and produce output. Atomic —
  ## either fully succeeds or leaves the inventory untouched. Mirrors the
  ## sequence in CraftingPage.clickCraftButton (CraftingPage.cs:460-520); the
  ## output id draws from the shared Game1.random stream via makeOutput
  ## (CraftingRecipe.cs:194-200).
  if not recipes.hasKey(recipeName):
    return (craftUnknownRecipe, none(ItemStack))
  let recipe = recipes[recipeName]
  if not hasIngredients(inventory, recipe, content, professions):
    return (craftMissingIngredients, none(ItemStack))
  let output = makeOutput(recipe, content, rng)
  if output.isNone:
    return (craftMissingIngredients, none(ItemStack))
  if not canAddAll(inventory, @[output.get]):
    return (craftInventoryFull, none(ItemStack))
  consumeIngredients(inventory, recipe, content, professions)
  discard add(inventory, output.get)
  (craftOk, output)
