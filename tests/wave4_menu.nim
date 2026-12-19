## Wave 4 MENU lane: the GameMenu pages. Pure rules plus an emission smoke
## test through the null backend, so the page code is exercised without RSX.

import std/[options, sets, tables, unittest]

import bones_rhi

import stardew_ps3/content/[data, map]
import stardew_ps3/render/[menu_view, pages_menu]
import stardew_ps3/sim/[animals, items, model]
import stardew_ps3/ui/[game_menu, layout, menu_data, pages_animals,
                      pages_collections, pages_common, pages_map,
                      pages_options, pages_powers, pages_skills, pages_social,
                      ui_scale]

proc sampleData(): MenuData =
  ## A save with something in every page that can carry real data.
  var save = initGameSave()
  save.farmer.name = "Alex"
  save.farmer.farmName = "Test Farm"
  save.farmer.money = 1234
  save.farmer.farmingLevel = 3
  save.farmer.fishingLevel = 4
  save.farmer.fishingExperience = 500
  save.farmer.combatLevel = 2
  save.farmer.combatXp = 120
  save.farmer.fishCaught = @[FishCaughtEntry(itemId: "(O)145", count: 2,
                                            maxSize: 12)]
  save.farmer.knownRecipes = initHashSet[string]()
  save.farmer.knownRecipes.incl "Torch"
  save.farmer.achievements = initHashSet[int]()
  save.farmer.achievements.incl 5
  save.farmer.mail.received = @["HasRustyKey", "spring_1"]
  save.friendships = initTable[string, FriendshipState]()
  save.friendships["Abigail"] = FriendshipState(points: 600, giftsThisWeek: 1,
                                                status: friendFriendly)
  save.friendships["Lewis"] = FriendshipState(points: 120,
                                              status: friendFriendly)
  save.buildings = @[
    BuildingState(buildingType: "Coop", animals: @[
      AnimalState(kind: akWhiteChicken, name: "Clucky", friendship: 750,
                  happiness: 200, age: 12, currentProduce: "(O)176")])]
  save.dailyLuck = 0.05

  var content: ContentData
  content.objects = {"145": ObjectData(itemId: "145", name: "Pufferfish",
                                       displayName: "Pufferfish")}.toTable
  content.craftingRecipes = {"Torch": CraftingRecipeData(),
                             "Chest": CraftingRecipeData()}.toTable
  content.craftingRecipeOrder = @["Torch", "Chest"]

  var gameMap = GameMap(name: "Farm")
  gameMap.properties = initTable[string, string]()
  gameMap.properties["Warp"] = "10 10 Town 1 1 20 20 Forest 5 5 30 30 Town 2 2"
  buildMenuData(save, content, gameMap, "Spring 1, Year 1")

suite "game menu pages":
  test "skills page lists six skills including luck":
    let data = sampleData()
    check data.skills.len == 6
    check data.skills[0].tracked and data.skills[0].level == 3
    check data.skills[1].tracked and data.skills[1].xp == 500
    check data.skills[2].tracked   # foraging level comes from the save
    check data.skills[3].tracked   # mining level comes from the save
    check data.skills[4].tracked and data.skills[4].level == 2
    check data.skills[5].tracked and data.skills[5].name == "Luck"
    check totalLevel(data) == 9
    check trackedSkills(data) == 6

  test "social page is sorted, paginated five at a time and shows hearts":
    let data = sampleData()
    check data.social.len == 2
    check data.social[0].name == "Abigail"
    check data.social[0].hearts == 2
    check heartsForPoints(2749) == 10
    check heartsText(2) == "##........"
    var state: SocialPageState
    check pageCount(data) == 1
    check state.handleSocial(GameMenuInput(down: true), data)
    check state.nav.cursor == 1
    check state.pageOf() == 0

  test "social paging moves the window once the cursor passes five":
    var data = sampleData()
    for i in 0 ..< 7:
      data.social.add SocialEntry(name: "N" & $i)
    var state: SocialPageState
    for _ in 0 ..< 5:
      check state.handleSocial(GameMenuInput(down: true), data)
    check state.nav.cursor == 5
    check state.pageOf() == 1
    check state.visibleEntries(data).first == 5

  test "map page reports the real location and distinct warp exits":
    let data = sampleData()
    check data.locationName == "Farm"
    check data.mapExits == @["Town", "Forest"]
    var state: MapPageState
    check state.handleMap(GameMenuInput(down: true), data)
    check state.nav.cursor == 1
    check not state.handleMap(GameMenuInput(down: true), data)

  test "collections keep one tab per collection and cycle with left/right":
    let data = sampleData()
    check collectionTabCount() == 8
    check collectionTabName(ctCrafting) == "Crafting"
    var state: CollectionsPageState
    check state.tab == ctShipped
    check state.handleCollections(GameMenuInput(right: true), data)
    check state.tab == ctFish
    check state.currentEntries(data).len == 1
    check state.currentEntries(data)[0].name == "Pufferfish"
    check state.handleCollections(GameMenuInput(left: true), data)
    check state.tab == ctShipped
    # Wrapping backwards from the first tab lands on the last.
    check state.handleCollections(GameMenuInput(left: true), data)
    check state.tab == ctLetters
    # Crafting knows both recipes and marks the learned one.
    state.tab = ctCrafting
    let recipes = state.currentEntries(data)
    check recipes.len == 2
    check gotCount(recipes) == 1

  test "animals page reads the saved coop and maps 100 friendship per heart":
    let data = sampleData()
    check data.animals.len == 1
    check data.animals[0].name == "Clucky"
    check data.animals[0].species == "White Chicken"
    check friendshipHearts(data.animals[0]) == 7
    var state: AnimalsPageState
    check not state.handleAnimals(GameMenuInput(down: true), data)
    check state.focusedAnimal(data) == 0

  test "powers page marks owned special items from their mail flags":
    let data = sampleData()
    check data.powers.len == PowerMails.len
    var rusty, skull = -1
    for i, power in data.powers:
      if power.mailId == "HasRustyKey": rusty = i
      if power.mailId == "HasSkullKey": skull = i
    check rusty >= 0 and skull >= 0
    check data.powers[rusty].owned
    check not data.powers[skull].owned
    var state: PowersPageState
    check state.handlePowers(GameMenuInput(right: true), data)
    check state.nav.cursor == 1

  test "options adjust volumes, UI scale and auto-run":
    var options = initMenuOptions()
    check options.masterVolume == 100
    check options.musicVolume == 55
    check options.sfxVolume == 90
    check options.focusedOption == optMasterVolume
    check options.handleOptions(GameMenuInput(left: true))
    check options.masterVolume == 95
    check options.adjustOption(optMusicVolume, -1)
    check options.musicVolume == 50
    options.cursor = 3
    check options.handleOptions(GameMenuInput(right: true))
    check options.uiScaleMode == 1
    check uiScaleLabel(1) == "100%"
    options.cursor = 4
    check options.handleOptions(GameMenuInput(confirm: true))
    check not options.autoRun

  test "the GameMenu dispatches every tab to its page":
    var inv = initInventory(36)
    var state: GameMenuState
    let data = sampleData()
    state.openMenu(gmSkills)
    check state.handle(inv, GameMenuInput(down: true), data) == gmaChanged
    check state.pages.skills.nav.cursor == 1
    state.openMenu(gmOptions)
    check state.handle(inv, GameMenuInput(left: true), data) ==
      gmaOptionChanged
    check state.options.masterVolume == 95

  test "exit page offers title and desktop and returns the matching action":
    var inv = initInventory(36)
    var state: GameMenuState
    state.openMenu(gmExit)
    # Desktop is the default row, preserving the pre-title-screen behaviour.
    check state.cursor == 1
    check state.handle(inv, GameMenuInput(confirm: true)) == gmaRequestExit
    state.openMenu(gmExit)
    check state.handle(inv, GameMenuInput(up: true)) == gmaChanged
    check state.cursor == 0
    check state.handle(inv, GameMenuInput(confirm: true)) == gmaRequestTitle
    # Circle still closes the menu instead of leaving the game.
    check state.handle(inv, GameMenuInput(back: true)) == gmaClose
    check not state.open

  test "the tab strip clamps at both ends":
    var inv = initInventory(36)
    var state: GameMenuState
    state.openMenu(gmInventory)
    check state.handle(inv, GameMenuInput(prevTab: true)) == gmaNone
    state.tab = gmExit
    check state.handle(inv, GameMenuInput(nextTab: true)) == gmaNone

proc menuCommandCount(tab: GameMenuTab, data: MenuData,
                      screenWidth = 1280, screenHeight = 720): int =
  var inv = initInventory(36)
  inv.slots[0] = some(initItemStack("Object", "24", stack = 3))
  let pages = MenuPages()
  let options = initMenuOptions()
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  let view = GameMenuView(
    open: true, screenWidth: screenWidth, screenHeight: screenHeight,
    tab: tab, selected: 0, inventory: inv, held: none(ItemStack),
    pages: pages, options: options, data: data)
  int(drawGameMenu(addr buffer[0], 0, cint(buffer.len), view))

suite "game menu page emission":
  test "every tab emits commands inside the frame budget":
    let data = sampleData()
    for tab in GameMenuTab:
      let count = menuCommandCount(tab, data)
      check count > 0
      # The 8192 FIFO is the hard cap; the plan targets <= 6000.
      check count < 6000

  test "a 150% UI scale still fits the frame budget":
    let data = sampleData()
    setUiScale(3, 2)
    defer: setUiScale(1, 1)
    let menu = gameMenuRect(1920, 1080)
    check menu.w == uiPx(880)
    for tab in GameMenuTab:
      let count = menuCommandCount(tab, data, 1920, 1080)
      check count > 0
      check count < 6000
