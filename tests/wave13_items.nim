## Wave 13 lane ITEMS: fridge as an ItemGrabMenu Chest, cooking with fridge
## ingredients, and trigger actions (ActionsOnPurchase). Host-only; no assets,
## renderer or device needed.
##
## Reference decompilation (read-only):
##   SV/StardewValley.Locations/FarmHouse.cs (fridge Chest :26-33, :696-703)
##   SV/StardewValley.Objects/Chest.cs (GetActualCapacity :891-906,
##     checkForAction :765-790)
##   SV/StardewValley/GameLocation.cs (ActivateKitchen :8207-8232)
##   SV/StardewValley.Menus/CraftingPage.cs (material containers :149-158,
##     consume :453-480)
##   SV/StardewValley.Triggers/TriggerActionManager.cs (DefaultActions :20-380)

import std/[options, sets, tables, unittest]

import stardew_ps3/content/[cooking_data, data]
import stardew_ps3/sim/[containers, cooking, items, model, rng, shop, trigger_actions]
import stardew_ps3/ui/item_grab

proc testContent(): ContentData =
  result.objects = initTable[string, ObjectData]()
  result.objects["24"] = ObjectData(itemId: "24", name: "Parsnip",
                                    displayName: "Parsnip", kind: "Basic",
                                    category: -75, price: 35, edibility: 25,
                                    spriteIndex: 24)
  result.objects["200"] = ObjectData(itemId: "200", name: "Cooked Dish",
                                     displayName: "Cooked Dish",
                                     kind: "Basic", category: -7,
                                     price: 50, edibility: 40,
                                     spriteIndex: 200)
  result.objects["917"] = ObjectData(itemId: "917", name: "Seasoning",
                                     displayName: "Seasoning",
                                     kind: "Basic", category: -7,
                                     price: 10, edibility: -300,
                                     spriteIndex: 917)

proc testSave(slots = 36): GameSave =
  result = initGameSave()
  result.farmer.inventory = initInventory(slots)

suite "wave 13 items: fridge storage":
  test "fridge grid round-trips through the 36-slot Chest view":
    let fridge = @[initItemStack("Object", "24", 5),
                   initItemStack("Object", "200", 1, quality = 2)]
    let grid = fridgeToInventory(fridge)
    check grid.slots.len == FridgeCapacity
    check FridgeCapacity == 36
    check grid.slots[0].get.itemId == "24"
    check grid.slots[1].get.quality == 2
    check grid.slots[2].isNone
    let back = inventoryToFridge(grid)
    check back.len == 2
    check back[0].stack == 5
    check back[1].quality == 2

  test "the grab menu moves a stack between the fridge grid and the bag":
    var fridge = fridgeToInventory(@[initItemStack("Object", "24", 3)])
    var bag = initInventory(4)
    var state: ItemGrabState
    state.openGrab(0)
    # Take the fridge stack into the hand, then drop it into the bag.
    discard handleGrab(state, fridge, bag, ItemGrabInput(confirm: true))
    check state.held.isSome
    check fridge.slots[0].isNone
    state.focus = gfInventory
    discard handleGrab(state, fridge, bag, ItemGrabInput(confirm: true))
    check state.held.isNone
    check bag.slots[0].get.stack == 3
    check inventoryToFridge(fridge).len == 0

proc dishRecipe(): CookingRecipeData =
  CookingRecipeData(ingredients: @[("24", 2)],
                    outputs: @[("200", 1)],
                    unlockCondition: "default", displayName: "Dish")

suite "wave 13 items: cooking with the fridge":
  test "fridge ingredients satisfy a recipe and are consumed there":
    let content = testContent()
    var bag = initInventory(4)
    var fridge = @[initItemStack("Object", "24", 2)]
    check not hasIngredients(bag, dishRecipe(), content)
    check hasIngredients(bag, dishRecipe(), content, fridge)
    check craftableCount(bag, dishRecipe(), content, fridge) == 1
    var held: Option[ItemStack]
    var rng = initCompatRandom(1)
    var data = CookingData()
    data.recipes = initTable[string, CookingRecipeData]()
    data.recipes["Dish"] = dishRecipe()
    let (outcome, _) = cookRecipe(bag, held, "Dish", data,
                                 initHashSet[string](), content, rng, fridge)
    check outcome == cookOk
    check held.isSome
    check held.get.itemId == "200"
    check fridge.len == 0
    check bag.slots[0].isNone

suite "wave 13 items: trigger actions":
  test "AddItem creates the object and respects quality and count":
    let content = testContent()
    var save = testSave()
    let result = runTriggerAction(save, content, "AddItem 24 5 1")
    check result.outcome == toOk
    check save.farmer.inventory.slots[0].get.itemId == "24"
    check save.farmer.inventory.slots[0].get.stack == 5
    check save.farmer.inventory.slots[0].get.quality == 1
    check save.farmer.inventory.slots[0].get.name == "Parsnip"

  test "AddItem overflow is reported instead of dropped":
    let content = testContent()
    var save = testSave(slots = 1)
    save.farmer.inventory.slots[0] =
      some(initItemStack("Object", "200", MaxItemStack))
    let result = runTriggerAction(save, content, "AddItem 24 2")
    check result.outcome == toOk
    check result.pendingItems.len == 1
    check result.pendingItems[0].stack == 2

  test "money, mail, quest, event, recipe and stat actions mutate the save":
    let content = testContent()
    var save = testSave()
    check runTriggerAction(save, content, "AddMoney 250").outcome == toOk
    check save.farmer.money == 250
    # Negative money clamps at zero (TriggerActionManager.cs:204-216).
    check runTriggerAction(save, content, "AddMoney -1000").outcome == toOk
    check save.farmer.money == 0
    check runTriggerAction(save, content,
                           "AddMail Current testMail Now").outcome == toOk
    check "testMail" in save.farmer.mail.mailbox
    check runTriggerAction(save, content,
                           "AddMail Current tomorrowMail").outcome == toOk
    check "tomorrowMail" in save.farmer.mail.forTomorrow
    check runTriggerAction(save, content, "AddQuest 5").outcome == toOk
    check save.farmer.questLog.len == 1
    check save.farmer.questLog[0].id == "5"
    check runTriggerAction(save, content,
                           "MarkEventSeen Current 123 true").outcome == toOk
    check "123" in save.farmer.eventsSeen
    check runTriggerAction(save, content,
                           "MarkCookingRecipeKnown Current Dish").outcome == toOk
    check "Dish" in save.farmer.knownCookingRecipes
    check runTriggerAction(save, content,
                           "IncrementStat daysPlayed 3").outcome == toOk
    check save.farmer.playerStats["daysPlayed"] == 3

  test "unknown and malformed actions are reported":
    let content = testContent()
    var save = testSave()
    check runTriggerAction(save, content, "NoSuchAction 1").outcome == toUnknown
    check runTriggerAction(save, content, "AddMoney").outcome == toInvalid
    check runTriggerActions(save, content,
                            @["AddMoney 1", "NoSuchAction"]).len == 2

suite "wave 13 items: shop ActionsOnPurchase":
  test "a purchase carries its actions and they run on the save":
    let content = testContent()
    var save = testSave()
    save.farmer.money = 1000
    let item = initItemStack("Object", "24", 1, price = 35)
    var entry = StockEntry(entryId: "row", item: item, price: 10, stock: 5,
                           currency: 0,
                           actionsOnPurchase: @["AddMoney 50",
                                                "AddMail Current boughtMail Now"])
    var wallet = walletFrom(save)
    let bought = purchaseToHand(wallet, entry, 1)
    check bought.outcome == purchaseOk
    applyWallet(wallet, save)
    check save.farmer.money == 990
    let results = runTriggerActions(save, content, entry.actionsOnPurchase)
    check allOk(results)
    check save.farmer.money == 1040
    check "boughtMail" in save.farmer.mail.mailbox
