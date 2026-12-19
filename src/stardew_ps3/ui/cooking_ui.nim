## Pure state and rules for the cooking page.
##
## The page reuses the crafting overlay's window arithmetic, but the vanilla
## cooking page is a distinct screen: every Data/CookingRecipes row is listed,
## unlearned recipes are ghosted (CraftingPage.cs:233), and the dish lands in
## the held item first (CraftingPage.cs:433-504). The fridge is the same
## screen's storage side, modelled on the FarmHouse fridge Chest
## (FarmHouse.cs:26-33, :700-701).

import std/[options, sets, tables]
import ../sim/[cooking, items]
import ../content/[cooking_data, data]

type
  CookingMode* = enum
    cookingRecipes
    cookingFridge

  CookRow* = object
    ## One recipe row of the list.
    name*: string
    known*: bool
    ready*: bool
    craftable*: int
    produced*: int

  CookingPageState* = object
    open*: bool
    mode*: CookingMode
    cursor*: int
    scroll*: int
    ## Dish produced by the last cook, or an ingredient moved between the
    ## fridge and the bag. Returned to the inventory when the page closes.
    held*: Option[ItemStack]
    ## Transient line shown inside the page (refusals, "used last seasoning").
    notice*: string
    noticeTicks*: int

const
  CookingVisibleRows* = 7

proc recipeKnown*(known: HashSet[string], name: string,
                  recipe: CookingRecipeData): bool =
  ## Farmer.cookingRecipes contains the recipe, or it is a "default" recipe
  ## seeded on every new farmer (Farmer.cs:2423-2427).
  known.contains(name) or recipe.unlockCondition == "default"

proc buildCookRows*(data: CookingData, known: HashSet[string],
                    inventory: Inventory, content: ContentData,
                    extra: seq[ItemStack] = @[]): seq[CookRow] =
  ## CraftingPage.GetRecipesToDisplay cooking branch
  ## (CraftingPage.cs:121-146): every recipe, "Moss Soup" forced last.
  ## `extra` is the fridge/mini-fridge material containers.
  var names: seq[string]
  for name in data.order:
    if name != "Moss Soup":
      names.add name
  names.add "Moss Soup"
  for name in names:
    if not data.recipes.hasKey(name):
      continue
    let recipe = data.recipes[name]
    result.add CookRow(
      name: name,
      known: recipeKnown(known, name, recipe),
      ready: hasIngredients(inventory, recipe, content, extra),
      craftable: craftableCount(inventory, recipe, content, extra),
      produced: (if recipe.outputs.len > 0: recipe.outputs[0].count else: 1))

proc rowCount*(state: CookingPageState, rows, fridge: int): int =
  case state.mode
  of cookingRecipes: rows
  of cookingFridge: fridge

proc clampCursor*(state: var CookingPageState, rows, fridge: int) =
  let count = state.rowCount(rows, fridge)
  if count <= 0:
    state.cursor = 0
    state.scroll = 0
    return
  state.cursor = max(0, min(state.cursor, count - 1))
  if state.cursor < state.scroll:
    state.scroll = state.cursor
  elif state.cursor >= state.scroll + CookingVisibleRows:
    state.scroll = state.cursor - CookingVisibleRows + 1
  state.scroll = max(0, min(state.scroll, max(0, count - CookingVisibleRows)))

proc moveCursor*(state: var CookingPageState, delta, rows, fridge: int) =
  state.cursor += delta
  state.clampCursor(rows, fridge)

proc switchMode*(state: var CookingPageState, rows, fridge: int) =
  state.mode = if state.mode == cookingRecipes: cookingFridge else: cookingRecipes
  state.cursor = 0
  state.scroll = 0
  state.clampCursor(rows, fridge)

proc setNotice*(state: var CookingPageState, message: string) =
  state.notice = message
  state.noticeTicks = 150

proc tickNotice*(state: var CookingPageState) =
  if state.noticeTicks > 0:
    dec state.noticeTicks
    if state.noticeTicks == 0:
      state.notice = ""

proc returnHeld*(state: var CookingPageState, inventory: var Inventory): bool =
  ## The held dish goes back to the bag when the page closes; refuse to close
  ## (like GameMenu.readyToClose) when there is no room.
  if state.held.isNone:
    return true
  if inventory.add(state.held.get) == 0:
    state.held = none(ItemStack)
    return true
  false

proc fridgeTake*(fridge: var seq[ItemStack], inventory: var Inventory,
                 index: int): bool =
  ## Move one fridge stack into the bag. True when anything moved.
  if index < 0 or index >= fridge.len:
    return false
  let leftover = inventory.add(fridge[index])
  if leftover == 0:
    fridge.delete(index)
    return true
  if leftover < fridge[index].stack:
    var partial = fridge[index]
    partial.stack = leftover
    fridge[index] = partial
    return true
  false

proc fridgeStore*(fridge: var seq[ItemStack], inventory: var Inventory,
                  index: int): bool =
  ## Move one bag stack into the fridge, merging matching stacks first.
  if index < 0 or index >= inventory.slots.len or inventory.slots[index].isNone:
    return false
  let item = inventory.slots[index].get
  var remaining = item.stack
  for slot in fridge.mitems:
    if slot.sameItem(item) and slot.stack < MaxItemStack:
      let moved = min(MaxItemStack - slot.stack, remaining)
      slot.stack += moved
      remaining -= moved
      if remaining == 0:
        break
  if remaining > 0:
    var copy = item
    copy.stack = remaining
    fridge.add copy
    remaining = 0
  inventory.slots[index] = none(ItemStack)
  true
