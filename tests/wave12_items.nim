## Wave 12 lane ITEMS: ItemGrabMenu extras, shop held-item flow, currencies,
## trade items and buyback. Host-only; no assets, renderer or device needed.
##
## Reference decompilation (read-only):
##   SV/StardewValley.Menus/ItemGrabMenu.cs (FillOutStacks :1042-1120,
##     organizeItemsInList :1135-1185, trash :1280-1284)
##   SV/StardewValley.Menus/ShopMenu.cs (currency :881-891/:1290-1309,
##     buyback :1150-1200, purchase :1319-1500, trade :1518-1553,
##     safetyTimer :264)
##   SV/StardewValley/Item.cs (canBeTrashed :558-573)

import std/[options, strutils, tables, unittest]

import stardew_ps3/[save_xml]
import stardew_ps3/content/[data, map]
import stardew_ps3/sim/[containers, items, model, shop, world]
import stardew_ps3/ui/[item_grab, shop_page, shop_session]

let testMapJson = """{"format":"sdv-map-1","width":20,"height":20,"tileWidth":64,"tileHeight":64,"properties":{},"tileSheets":[{"id":"sheet","image":"test","sheetWidth":1,"sheetHeight":1,"tileWidth":16,"tileHeight":16,"tileCount":2,"tileProperties":{"0":{"Diggable":"T"}}}],"layers":[{"id":"Back","width":20,"height":20,"properties":{},"tiles":[""" &
  repeat("1,", 20 * 20 - 1) & "1]}]}"

proc testContent(): ContentData =
  result.crops = initTable[string, CropData]()
  result.objects = initTable[string, ObjectData]()

proc testWorld(slots = 36): FarmWorld =
  var state = initGameSave()
  state.farmer.money = 1000
  state.farmer.inventory = initInventory(slots)
  newFarmWorld(loadMapFromString(testMapJson), state, testContent(), 1)

let parsnip = initItemStack("Object", "24", stack = 1, price = 35)
proc entry(price = 100, stock = 10, currency = 0,
           tradeItemId = "", tradeAmount = 0): StockEntry =
  StockEntry(entryId: "row", item: parsnip, price: price, stock: stock,
             currency: currency, tradeItemId: tradeItemId,
             tradeItemAmount: tradeAmount)

const chestFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>QA</name><money>500</money><maxItems>12</maxItems><dayOfMonthForSaveGame>1</dayOfMonthForSaveGame><seasonForSaveGame>0</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /><Item xsi:nil="true" /></items></player><uniqueIDForThisGame>987654321</uniqueIDForThisGame><latestID>1000000000000000001</latestID><locations><GameLocation xsi:type="Farm"><name>Farm</name><terrainFeatures/><objects><item><key><Vector2><X>2</X><Y>3</Y></Vector2></key><value><Object xsi:type="Chest"><name>Chest</name><itemId>130</itemId><stack>1</stack><items><Item xsi:type="Object"><name>Parsnip</name><itemId>24</itemId><stack>4</stack><price>35</price></Item></items></Object></value></item></objects></GameLocation></locations><shippingBin/><currentSeason>spring</currentSeason><dayOfMonth>1</dayOfMonth><year>1</year><gameVersion>1.6.15.24356</gameVersion></SaveGame>"""

suite "wave 12 items: containers round-trip":
  test "chest edits survive the save round-trip and unknown fields stay":
    let save = loadSaveXml(chestFixture)
    check save.state.chests.len == 1
    var doc = save
    # Fill a chest from the bag, then organize it, exactly like the menu.
    var bag = initInventory(2)
    var parsnip = initItemStack("Object", "24", 2)
    parsnip.name = "Parsnip"  # canStackWith compares Name (Item.cs:747-750)
    bag.slots[0] = some(parsnip)
    bag.slots[1] = some(initItemStack("Object", "25", 3))
    doc.state.chests[0].items.slots[1] = bag.slots[1]
    bag.slots[1] = none(ItemStack)
    discard fillOutStacks(doc.state.chests[0].items, bag)
    organize(doc.state.chests[0].items)
    let xml = doc.toXml()
    let reloaded = loadSaveXml(xml)
    check reloaded.state.chests.len == 1
    var parsnips = 0
    for slot in reloaded.state.chests[0].items.slots:
      if slot.isSome and slot.get.itemId == "24":
        parsnips += slot.get.stack
    check parsnips == 6
    # An untouched document is byte-for-byte identical.
    check loadSaveXml(chestFixture).toXml() == chestFixture

suite "wave 12 items: containers":
  test "fillOutStacks merges into matching chest stacks then free slots":
    var chest = initInventory(3)
    var bag = initInventory(3)
    chest.slots[0] = some(initItemStack("Object", "24", 5))
    bag.slots[0] = some(initItemStack("Object", "24", MaxItemStack))
    bag.slots[1] = some(initItemStack("Object", "25", 4))
    check fillOutStacks(chest, bag) == 1
    check chest.slots[0].get.stack == MaxItemStack
    # The remainder of a matched item goes into the first free chest slot.
    check chest.slots[1].get.itemId == "24"
    check chest.slots[1].get.stack == 5
    check bag.slots[0].isNone
    # Vanilla only touches bag items that can stack with an existing chest
    # entry, so the cauliflower stays where it is (ItemGrabMenu.cs:1049-1075).
    check bag.slots[1].get.itemId == "25"

  test "fillOutStacks never creates a stack of a different item":
    var chest = initInventory(1)
    var bag = initInventory(2)
    chest.slots[0] = some(initItemStack("Object", "24", MaxItemStack))
    bag.slots[0] = some(initItemStack("Object", "24", 3))
    bag.slots[1] = some(initItemStack("Object", "25", 2))
    check fillOutStacks(chest, bag) == 0
    check bag.slots[0].get.stack == 3
    check bag.slots[1].get.stack == 2

  test "fillOutStacks keeps the remainder when the chest is full":
    var chest = initInventory(2)
    var bag = initInventory(1)
    chest.slots[0] = some(initItemStack("Object", "24", MaxItemStack - 1))
    chest.slots[1] = some(initItemStack("Object", "25", 1))
    bag.slots[0] = some(initItemStack("Object", "24", 5))
    check fillOutStacks(chest, bag) == 0
    check chest.slots[0].get.stack == MaxItemStack
    check bag.slots[0].get.stack == 4

  test "trash rules follow Item.canBeTrashed":
    check canBeTrashed(initItemStack("Object", "24", 1))
    check canBeTrashed(initItemStack("FishingRod", "0", 1))
    check not canBeTrashed(initItemStack("Hoe", "0", 1))
    var scythe = initItemStack("MeleeWeapon", "47", 1)
    scythe.name = "Scythe"
    check not canBeTrashed(scythe)
    var sword = initItemStack("MeleeWeapon", "1", 1)
    sword.name = "Rusty Sword"
    check canBeTrashed(sword)
    var held = some(initItemStack("Object", "24", 2))
    check trashHeld(held)
    check held.isNone
    var tool = some(initItemStack("Hoe", "0", 1))
    check not trashHeld(tool)
    check tool.isSome

suite "wave 12 items: ItemGrabMenu actions":
  test "fill stacks and trash are their own actions":
    var chest = initInventory(2)
    var bag = initInventory(2)
    chest.slots[0] = some(initItemStack("Object", "24", 1))
    bag.slots[0] = some(initItemStack("Object", "24", 2))
    var grab: ItemGrabState
    grab.openGrab(0)
    check handleGrab(grab, chest, bag, ItemGrabInput(fillStacks: true)) ==
      gaFilled
    check chest.slots[0].get.stack == 3
    check bag.slots[0].isNone
    # Nothing left to merge: the action reports no change.
    check handleGrab(grab, chest, bag, ItemGrabInput(fillStacks: true)) ==
      gaNone
    grab.held = some(initItemStack("Object", "25", 1))
    check handleGrab(grab, chest, bag, ItemGrabInput(trash: true)) ==
      gaTrashed
    check grab.held.isNone

suite "wave 12 items: shop wallet, currency and trade":
  test "currency balances map to the four ShopMenu wallets":
    var wallet = ShopWallet(money: 100, festivalScore: 7, clubCoins: 3,
                            qiGems: 2)
    check currencyAmount(wallet, 0) == 100
    check currencyAmount(wallet, 1) == 7
    check currencyAmount(wallet, 2) == 3
    check currencyAmount(wallet, 4) == 2
    check currencyAmount(wallet, 3) == 0   # movie tickets read 0
    chargeCurrency(wallet, 2, 2)
    check wallet.clubCoins == 1
    chargeCurrency(wallet, 4, 1)
    check wallet.qiGems == 1
    chargeCurrency(wallet, 3, 5)           # no-op, ShopMenu.cs:1305
    check wallet.money == 100

  test "trade items come from the bag, Qi gems or golden walnuts":
    var wallet = ShopWallet(qiGems: 4, goldenWalnuts: 2,
                            inventory: initInventory(2))
    wallet.inventory.slots[0] = some(initItemStack("Object", "390", 3))
    check hasTradeItem(wallet, "390", 3)
    check hasTradeItem(wallet, "(O)858", 4)
    check hasTradeItem(wallet, "73", 2)
    check not hasTradeItem(wallet, "390", 4)
    consumeTradeItem(wallet, "390", 2)
    check wallet.inventory.slots[0].get.stack == 1
    consumeTradeItem(wallet, "858", 3)
    check wallet.qiGems == 1
    consumeTradeItem(wallet, "73", 5)
    check wallet.goldenWalnuts == 0

  test "purchaseToHand charges the shop currency, not always gold":
    var wallet = ShopWallet(money: 100, clubCoins: 10)
    var row = entry(price = 4, stock = 3, currency = 2)
    let bought = purchaseToHand(wallet, row, 2)
    check bought.outcome == purchaseOk
    check bought.held.get.stack == 2
    check wallet.clubCoins == 2
    check wallet.money == 100
    check row.stock == 1

  test "a trade purchase consumes the item and refuses without it":
    var wallet = ShopWallet(inventory: initInventory(2))
    wallet.inventory.slots[0] = some(initItemStack("Object", "390", 2))
    var row = entry(price = 0, stock = 2, tradeItemId = "390",
                    tradeAmount = 2)
    check purchaseToHand(wallet, row, 1).outcome == purchaseOk
    check wallet.inventory.slots[0].isNone
    var poor = ShopWallet(inventory: initInventory(2))
    poor.inventory.slots[0] = some(initItemStack("Object", "390", 1))
    var second = entry(price = 0, stock = 1, tradeItemId = "390",
                       tradeAmount = 2)
    check purchaseToHand(poor, second, 1).outcome == purchaseNotSellable
    check second.stock == 1
    check poor.inventory.slots[0].get.stack == 1

  test "buyback merges matching stacks and caps at one stack":
    var list: seq[BuybackEntry]
    let sword = initItemStack("Object", "24", 1)
    discard addBuybackItem(list, sword, 35, 4)
    discard addBuybackItem(list, sword, 35, 3)
    check list.len == 1
    check list[0].stock == 7
    check list[0].price == 35
    var huge: seq[BuybackEntry]
    discard addBuybackItem(huge, sword, 35, MaxItemStack + 2)
    check huge.len == 2
    check huge[0].stock == MaxItemStack
    check huge[1].stock == 2

suite "wave 12 items: shop page held flow":
  test "the safety timer swallows Cross for 250 ms":
    var state = ShopPageState(focus: sfStock, safetyTimer: 1)
    let ctx = ShopContext(stockLen: 1, inventorySlots: 36, money: 1000,
                          modifier: smOne, focusedEntry: some(entry()))
    check tickShopPage(state, ShopPageInput(confirm: true), ctx).kind == siNone
    check state.safetyTimer == 0
    check tickShopPage(state, ShopPageInput(confirm: true), ctx).kind == siBuy

  test "buying with a held stack clamps by hand room":
    var state = ShopPageState(focus: sfStock,
      held: some(initItemStack("Object", "24", MaxItemStack - 1)))
    let ctx = ShopContext(stockLen: 1, inventorySlots: 36, money: 1000,
                          modifier: smAll, focusedEntry: some(entry()))
    let intent = tickShopPage(state, ShopPageInput(confirm: true), ctx)
    check intent.kind == siBuy
    check intent.units == 1

  test "Square on the stock pane discards a held stack":
    var state = ShopPageState(focus: sfStock, held: some(parsnip))
    let ctx = ShopContext(stockLen: 1, inventorySlots: 36, money: 0,
                          modifier: smOne, focusedEntry: some(entry()))
    check tickShopPage(state, ShopPageInput(secondary: true), ctx).kind ==
      siDiscardHeld
    # Without a held stack Square keeps its old meaning (nothing here).
    state.held = none(ItemStack)
    check tickShopPage(state, ShopPageInput(secondary: true), ctx).kind ==
      siNone

  test "collectOrDrop on a slot places, merges and swaps":
    var inv = initInventory(2)
    var state = ShopPageState(held: some(initItemStack("Object", "24", 2)))
    check collectOrDrop(state, inv, 0)
    check state.held.isNone
    check inv.slots[0].get.stack == 2
    state.held = some(initItemStack("Object", "24", 3))
    check collectOrDrop(state, inv, 0)
    check inv.slots[0].get.stack == 5
    check state.held.isNone
    inv.slots[1] = some(initItemStack("Object", "25", 7))
    state.held = some(initItemStack("Object", "24", 1))
    check collectOrDrop(state, inv, 1)
    check state.held.get.itemId == "25"
    check inv.slots[1].get.itemId == "24"

suite "wave 12 items: shop session":
  test "a full backpack buys to the hand instead of refusing":
    let world = testWorld(slots = 1)
    world.state.farmer.inventory.slots[0] =
      some(initItemStack("Object", "999", MaxItemStack))
    var session = ShopSession(open: true, entries: @[entry(price = 10)],
                              page: ShopPageState(focus: sfStock))
    let event = tickShopSession(session, world, ShopPageInput(confirm: true),
                                smOne)
    check event.kind == seBought
    check session.page.held.isSome
    check session.entries[0].stock == 9
    check world.state.farmer.money == 990
    # Circle over the full bag swaps with the focused slot, so the menu can
    # always make progress instead of dead-locking.
    let collected = tickShopSession(session, world, ShopPageInput(back: true),
                                    smOne)
    check collected.kind == seMoved
    check session.page.held.isSome
    check session.page.held.get.itemId == "999"
    # Square on the stock pane is the trash escape.
    session.page.focus = sfStock
    let discarded = tickShopSession(session, world,
                                    ShopPageInput(secondary: true), smOne)
    check discarded.kind == seDiscarded
    check session.page.held.isNone

  test "selling adds a buyback row that can be bought again":
    let world = testWorld(slots = 4)
    world.state.farmer.inventory.slots[0] =
      some(initItemStack("Object", "24", 3, price = 35))
    var session = ShopSession(open: true,
                              page: ShopPageState(focus: sfInventory))
    let sold = tickShopSession(session, world, ShopPageInput(confirm: true),
                               smOne)
    check sold.kind == seSold
    check sold.units == 3
    check session.buyback.len == 1
    check session.buyback[0].stock == 3
    let moneyAfterSale = world.state.farmer.money
    # Up from the bag enters the stock pane on the buyback row.
    discard tickShopSession(session, world, ShopPageInput(up: true), smOne)
    check session.page.focus == sfStock
    check session.page.stockCursor == 0
    let bought = tickShopSession(session, world, ShopPageInput(confirm: true),
                                 smAll)
    check bought.kind == seBought
    check session.buyback.len == 0
    check world.state.farmer.money == moneyAfterSale - 35 * 3
