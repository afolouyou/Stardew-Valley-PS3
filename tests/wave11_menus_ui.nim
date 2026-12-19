## Wave 11 MENUS lane: menu/page fidelity fixes.
##
## Covers the rules changed this wave: the crafting tab lists only learned
## recipes, the Collections list keeps its focused row inside the drawn window,
## ExitPage labels, the Map page's warp-list toggle and the shop item icons.

import std/[options, unittest]

import stardew_ps3/render/[scene, shop_view, slots, texture]
import stardew_ps3/sim/items
import stardew_ps3/ui/[game_menu, inventory, pages_collections, pages_common,
                       pages_map]

suite "wave11 menu ui":
  test "crafting tab only lists learned recipes":
    var data: MenuData
    data.collections.crafting = @[
      CollectionEntry(name: "Torch", got: true),
      CollectionEntry(name: "Chest", got: false),
      CollectionEntry(name: "Furnace", got: true)]
    let learned = data.learnedCrafting
    check learned.len == 2
    check learned[0].name == "Torch"
    check learned[1].name == "Furnace"

  test "collections cursor stays inside the drawn window":
    var data: MenuData
    for i in 0 ..< 20:
      data.collections.fish.add CollectionEntry(name: "Fish" & $i, got: true)
    var state = CollectionsPageState(tab: ctFish)
    for _ in 0 ..< CollectionsVisibleRows + 2:
      discard state.handleCollections(GameMenuInput(down: true), data)
    check state.nav.cursor == CollectionsVisibleRows + 2
    # The renderer draws CollectionsVisibleRows rows starting at scroll.
    check state.nav.cursor < state.nav.scroll + CollectionsVisibleRows

  test "exit page keeps the two ExitPage rows":
    check ExitRowCount == ExitRowLabels.len
    check ExitRowLabels[0] == "Exit to Title"
    check ExitRowLabels[1] == "Exit to Desktop"
    var inv = initInventory(36)
    var state: GameMenuState
    state.openMenu(gmExit)
    # Desktop stays the safe default; Up reaches the title row.
    check state.cursor == 1
    check state.handle(inv, GameMenuInput(up: true)) == gmaChanged
    check state.cursor == 0
    check state.handle(inv, GameMenuInput(confirm: true)) == gmaRequestTitle

  test "shop item icons resolve Objects by item id":
    var bank: TextureBank
    bank[ObjectsSlot] = Texture(width: 384, height: 1024)
    var item = initItemStack("Object", "24", 1) # spriteIndex stays -1
    let expected = objectSourceRect("24").get
    let icon = itemIcon(bank, item)
    check icon.srcX == expected.x
    check icon.srcY == expected.y
    # A save-loaded stack has spriteIndex 0 but must still use its item id.
    item.spriteIndex = 0
    let loaded = itemIcon(bank, item)
    check loaded.srcX == expected.x
    check loaded.srcY == expected.y
    # Non-Objects have no cell on the objects sheet.
    check itemIcon(bank, initItemStack("Weapon", "1", 1)).srcW == 0

  test "map page honours the warp-list toggle":
    var data: MenuData
    data.locationName = "Farm"
    data.mapExits = @["Town", "Forest"]
    var state: MapPageState
    # Hidden until Cross, matching the footer hint.
    check state.visibleExits(data).len == 0
    check state.handleMap(GameMenuInput(confirm: true), data)
    check state.visibleExits(data) == @["Town", "Forest"]
    check state.handleMap(GameMenuInput(confirm: true), data)
    check state.visibleExits(data).len == 0
