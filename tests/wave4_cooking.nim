## Wave 4 Lane COZINHA: cooking model, recipe data, fridge storage and the
## cookingRecipes save field. Pure host tests, no PS3 toolchain.

import std/[options, sets, strutils, tables, unittest, xmltree]
import stardew_ps3/save_xml
import stardew_ps3/content/[cooking_data, data, map]
import stardew_ps3/sim/[cooking, items, model, rng]
import stardew_ps3/ui/cooking_ui

proc testContent(): ContentData =
  result.objects = initTable[string, ObjectData]()
  result.objects["24"] = ObjectData(itemId: "24", name: "Parsnip",
                                    displayName: "Parsnip", kind: "Basic",
                                    category: -75, price: 35, edibility: 25,
                                    spriteIndex: 24)
  result.objects["917"] = ObjectData(itemId: "917", name: "Seasoning",
                                     displayName: "Seasoning", kind: "Basic",
                                     category: -7, price: 10, edibility: -300,
                                     spriteIndex: 917)

suite "cooking recipe data":
  test "Data/CookingRecipes uses ingredients 0, output 2, unlock 3, name 4":
    let recipe = parseCookingRecipe(
      "388 1 24 2/ignored/213 1/ s 4 3 /Cheese Cauliflower")
    check recipe.ingredients.len == 2
    check recipe.ingredients[0] == ("388", 1)
    check recipe.ingredients[1] == ("24", 2)
    check recipe.outputs.len == 1
    check recipe.outputs[0] == ("213", 1)
    check recipe.unlockCondition == "s 4 3"
    check recipe.displayName == "Cheese Cauliflower"

  test "a missing count means one and a null name is empty":
    let recipe = parseCookingRecipe("24/ignored/24/nulldefault/null")
    check recipe.ingredients[0] == ("24", 1)
    check recipe.outputs[0] == ("24", 1)
    check recipe.unlockCondition == "nulldefault"
    check recipe.displayName.len == 0

  test "JSON loader keeps the asset order":
    let data = loadCookingDataFromJson(
      """{"Fried Egg":"180 1/x/194 1/default/Fried Egg","Hashbrowns":"24 1/x/210 1/default/Hashbrowns"}""")
    check data.order == @["Fried Egg", "Hashbrowns"]
    check data.recipes.len == 2

suite "cooking simulation":
  test "ingredients match by id and Object category":
    let content = testContent()
    let recipe = parseCookingRecipe("24 1/x/24 1/default/Test")
    var inv = initInventory(4)
    discard inv.add(initItemStack("Object", "24", 1))
    check hasIngredients(inv, recipe, content)
    let byCategory = parseCookingRecipe("-75 1/x/24 1/default/Test")
    check hasIngredients(inv, byCategory, content)
    let missing = parseCookingRecipe("24 2/x/24 1/default/Test")
    check not hasIngredients(inv, missing, content)

  test "cook consumes ingredients and puts the dish in the held item":
    let content = testContent()
    let data = loadCookingDataFromJson(
      """{"Test Dish":"24 2/x/24 1/default/Test Dish"}""")
    var inv = initInventory(4)
    discard inv.add(initItemStack("Object", "24", 3))
    var held = none(ItemStack)
    var rng = initCompatRandom(1)
    let (outcome, seasoning) = cookRecipe(inv, held, "Test Dish", data,
                                          initHashSet[string](), content, rng)
    check outcome == cookOk
    check not seasoning
    check held.isSome
    check held.get.itemId == "24"
    var left = 0
    for slot in inv.slots:
      if slot.isSome:
        left += slot.get.stack
    check left == 1

  test "seasoning gives gold quality and is consumed":
    let content = testContent()
    let data = loadCookingDataFromJson(
      """{"Test Dish":"24 1/x/24 1/default/Test Dish"}""")
    var inv = initInventory(4)
    discard inv.add(initItemStack("Object", "24", 1))
    discard inv.add(initItemStack("Object", "917", 1))
    var held = none(ItemStack)
    var rng = initCompatRandom(1)
    let (outcome, seasoning) = cookRecipe(inv, held, "Test Dish", data,
                                          initHashSet[string](), content, rng)
    check outcome == cookOk
    check seasoning
    check held.get.quality == 2
    check not hasSeasoning(inv, content)

  test "an unlearned recipe is refused":
    let content = testContent()
    let data = loadCookingDataFromJson(
      """{"Locked":"24 1/x/24 1/s 4 3/Locked"}""")
    var inv = initInventory(4)
    discard inv.add(initItemStack("Object", "24", 1))
    var held = none(ItemStack)
    var rng = initCompatRandom(1)
    let (outcome, _) = cookRecipe(inv, held, "Locked", data,
                                  initHashSet[string](), content, rng)
    check outcome == cookNotKnown
    check held.isNone

  test "an incompatible held stack refuses before consuming":
    let content = testContent()
    let data = loadCookingDataFromJson(
      """{"Test Dish":"24 1/x/24 1/default/Test Dish"}""")
    var inv = initInventory(4)
    discard inv.add(initItemStack("Object", "24", 1))
    var held = some(initItemStack("Object", "999", 1))
    var rng = initCompatRandom(1)
    let (outcome, _) = cookRecipe(inv, held, "Test Dish", data,
                                  initHashSet[string](), content, rng)
    check outcome == cookHeldFull
    check inv.slots[0].get.stack == 1

suite "cooking page model":
  test "all recipes are listed, Moss Soup last, unknown rows ghosted":
    let content = testContent()
    let data = loadCookingDataFromJson(
      """{"Moss Soup":"24 1/x/24 1/default/Moss Soup","Known":"24 1/x/24 1/default/Known","Locked":"24 1/x/24 1/s 4 3/Locked"}""")
    var known = initHashSet[string]()
    known.incl "Known"
    let rows = buildCookRows(data, known, initInventory(4), content)
    check rows.len == 3
    check rows[0].name == "Known"
    check rows[0].known
    check rows[1].name == "Locked"
    check not rows[1].known
    check rows[2].name == "Moss Soup"

  test "cursor clamps and scrolls with the visible window":
    var state = CookingPageState()
    state.clampCursor(20, 0)
    check state.cursor == 0
    state.moveCursor(10, 20, 0)
    check state.cursor == 10
    check state.scroll == 4
    state.moveCursor(-100, 20, 0)
    check state.cursor == 0
    check state.scroll == 0

suite "fridge storage":
  test "take moves a stack to the bag and clears the fridge slot":
    var fridge = @[initItemStack("Object", "24", 2)]
    var inv = initInventory(4)
    check fridgeTake(fridge, inv, 0)
    check fridge.len == 0
    check inv.slots[0].get.stack == 2

  test "a full bag keeps the stack in the fridge":
    var fridge = @[initItemStack("Object", "24", 2)]
    var inv = initInventory(1)
    inv.slots[0] = some(initItemStack("Object", "999", 999))
    check not fridgeTake(fridge, inv, 0)
    check fridge.len == 1

  test "store merges matching stacks and empties the bag slot":
    var fridge = @[initItemStack("Object", "24", 1)]
    var inv = initInventory(2)
    inv.slots[1] = some(initItemStack("Object", "24", 3))
    check fridgeStore(fridge, inv, 1)
    check fridge.len == 1
    check fridge[0].stack == 4
    check inv.slots[1].isNone

suite "kitchen tile detection":
  test "Kitchen action is the stove, farmhouse tile 173 is the fridge":
    let map = loadMapFromString("""{
      "format": "sdv-map-1", "width": 2, "height": 1,
      "tileWidth": 64, "tileHeight": 64,
      "tileSheets": [
        {"id": "untitled tile sheet", "image": "Maps/farmhouse_tiles",
         "sheetWidth": 12, "sheetHeight": 20, "tileWidth": 16,
         "tileHeight": 16, "tileCount": 240}
      ],
      "layers": [
        {"id": "Buildings", "width": 2, "height": 1,
         "tiles": [6, 174],
         "tileProperties": {"0": {"Action": "Kitchen"}}}
      ]
    }""")
    check kitchenSpotAt(map, 0, 0) == kitchenStove
    check kitchenSpotAt(map, 1, 0) == kitchenFridge
    check kitchenSpotAt(map, 0, 5) == kitchenNone

const cookingFixture = """<SaveGame><player><name>Lin</name><money>500</money><cookingRecipes><item><key><string>Fried Egg</string></key><value><int>2</int></value></item><unknownCookingMeta keep="yes" /></cookingRecipes><houseUpgradeLevel>0</houseUpgradeLevel></player><locations><GameLocation><name>FarmHouse</name><fridge><isLostItem>false</isLostItem><name>Chest</name><itemId>130</itemId><bigCraftable>true</bigCraftable><playerChest>true</playerChest><items /></fridge><fridgePosition><X>0</X><Y>0</Y></fridgePosition></GameLocation></locations><dayOfMonth>5</dayOfMonth><currentSeason>spring</currentSeason><year>1</year></SaveGame>"""

suite "cooking save state":
  test "loader types cookingRecipes and the FarmHouse fridge":
    let save = loadSaveXml(cookingFixture)
    check save.state.farmer.knownCookingRecipes.contains("Fried Egg")
    check save.state.farmer.knownCookingRecipes.len == 1
    check save.state.farmer.houseUpgradeLevel == 0
    check save.state.fridge.len == 0

  test "an untouched cooking save round-trips byte-for-byte":
    let save = loadSaveXml(cookingFixture)
    check save.toXml() == cookingFixture

  test "learning a recipe appends only the new dictionary entry":
    var save = loadSaveXml(cookingFixture)
    save.state.farmer.knownCookingRecipes.incl("Hashbrowns")
    let written = save.toXml()
    check "<string>Hashbrowns</string>" in written
    check "<string>Fried Egg</string>" in written
    check "<unknownCookingMeta keep=\"yes\" />" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.knownCookingRecipes.len == 2
    check reloaded.state.farmer.knownCookingRecipes.contains("Hashbrowns")

  test "fridge items sync into the Chest's items list only":
    var save = loadSaveXml(cookingFixture)
    var item = initItemStack("Object", "24", 2)
    item.name = "Parsnip"
    save.state.fridge.add item
    save.state.farmer.houseUpgradeLevel = 1
    let written = save.toXml()
    check "<name>Parsnip</name>" in written
    check "<houseUpgradeLevel>1</houseUpgradeLevel>" in written
    check "<playerChest>true</playerChest>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.fridge.len == 1
    check reloaded.state.fridge[0].itemId == "24"
    check reloaded.state.fridge[0].stack == 2
    check reloaded.state.farmer.houseUpgradeLevel == 1

  test "taking from the fridge rewrites the items list":
    var save = loadSaveXml(cookingFixture)
    var item = initItemStack("Object", "24", 2)
    item.name = "Parsnip"
    save.state.fridge.add item
    let withItem = save.toXml()
    var reloaded = loadSaveXml(withItem)
    check fridgeTake(reloaded.state.fridge,
                     reloaded.state.farmer.inventory, 0)
    let taken = reloaded.toXml()
    check "<name>Parsnip</name>" notin taken
    check reloaded.state.farmer.inventory.slots[0].get.itemId == "24"
