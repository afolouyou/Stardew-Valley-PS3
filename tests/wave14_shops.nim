## Wave 14 - shops/economy lane.
##
## Covers the ShopLocation player-sold stock (persistence + overnight pass) and
## the club seller's 1,000,000g item.

import std/[options, strutils, tables, unittest]

import stardew_ps3/[save_xml]
import stardew_ps3/content/data
import stardew_ps3/sim/[items, model, rng, shop]

const Wave14ShopSave = "<?xml version=\"1.0\" encoding=\"utf-8\"?>" &
  "<SaveGame xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">" &
  "<player><name>Lin</name><money>10</money></player>" &
  "<dayOfMonth>1</dayOfMonth><currentSeason>spring</currentSeason>" &
  "<year>1</year><locations>" &
  "<GameLocation xsi:type=\"SeedShop\"><name>SeedShop</name>" &
  "<itemsFromPlayerToSell>" &
  "<Item xsi:type=\"Object\"><name>Parsnip</name><itemId>24</itemId>" &
  "<stack>3</stack><quality>0</quality><price>35</price></Item>" &
  "</itemsFromPlayerToSell>" &
  "<itemsToStartSellingTomorrow>" &
  "<Item xsi:type=\"Object\"><name>Parsnip</name><itemId>24</itemId>" &
  "<stack>2</stack><quality>0</quality><price>35</price></Item>" &
  "</itemsToStartSellingTomorrow>" &
  "<unknownField>keep me</unknownField>" &
  "</GameLocation></locations></SaveGame>"

proc parsnip(stack: int, quality = 0): ItemStack =
  ItemStack(itemType: "Object", itemId: "24", name: "Parsnip", stack: stack,
            quality: quality, price: 35, edibility: 25, salePriceOverride: -1)

suite "wave14 shop location items":
  test "player-sold lists load and round-trip byte-for-byte":
    let save = loadSaveXml(Wave14ShopSave)
    let entry = save.state.shopPlayerItems["SeedShop"]
    check entry.itemsFromPlayerToSell.len == 1
    check entry.itemsFromPlayerToSell[0].stack == 3
    check entry.itemsToStartSellingTomorrow.len == 1
    check entry.itemsToStartSellingTomorrow[0].stack == 2
    check save.toXml() == Wave14ShopSave

  test "an edit rewrites only the list and keeps unknown location fields":
    var save = loadSaveXml(Wave14ShopSave)
    save.state.shopPlayerItems["SeedShop"].itemsToStartSellingTomorrow.add(
      parsnip(4))
    let written = save.toXml()
    check written != Wave14ShopSave
    check "<unknownField>keep me</unknownField>" in written
    let reloaded = loadSaveXml(written)
    let tomorrow =
      reloaded.state.shopPlayerItems["SeedShop"].itemsToStartSellingTomorrow
    check tomorrow.len == 2
    check tomorrow[1].stack == 4

  test "sold items are queued only at a ShopLocation and only when edible":
    var state = initGameSave()
    state.recordPlayerSoldItem("SeedShop", parsnip(3), 3)
    check state.shopPlayerItems["SeedShop"].itemsToStartSellingTomorrow.len == 1
    check state.shopPlayerItems["SeedShop"].itemsToStartSellingTomorrow[0].stack == 3
    # Non-Object and non-edible items never join the resale queue
    # (ShopMenu.cs:1069-1078).
    state.recordPlayerSoldItem("SeedShop",
      ItemStack(itemType: "Object", itemId: "127", name: "Statue",
                stack: 1, edibility: -300), 1)
    state.recordPlayerSoldItem("Farm",
      ItemStack(itemType: "Object", itemId: "24", name: "Parsnip",
                stack: 1, edibility: 25), 1)
    check state.shopPlayerItems["SeedShop"].itemsToStartSellingTomorrow.len == 1
    check not state.shopPlayerItems.hasKey("Farm")

  test "DayUpdate moves tomorrow onto the shelf, merging equal stacks":
    var entry = ShopPlayerItems()
    entry.itemsToStartSellingTomorrow = @[parsnip(2), parsnip(5, quality = 1)]
    entry.itemsFromPlayerToSell = @[parsnip(1)]
    shopLocationDayUpdate(entry)
    check entry.itemsToStartSellingTomorrow.len == 0
    check entry.itemsFromPlayerToSell.len == 2
    check entry.itemsFromPlayerToSell[0].stack == 3   # merged by name+quality
    check entry.itemsFromPlayerToSell[1].quality == 1

  test "DayUpdate keeps tomorrow's overflow when the shelf is full":
    var entry = ShopPlayerItems()
    for i in 0 ..< MaxItemsToSellFromPlayer:
      entry.itemsFromPlayerToSell.add parsnip(1, quality = i)
    entry.itemsToStartSellingTomorrow = @[parsnip(1)]
    shopLocationDayUpdate(entry)
    check entry.itemsFromPlayerToSell.len == MaxItemsToSellFromPlayer
    check entry.itemsToStartSellingTomorrow.len == 1

  test "overnight pass drops non-Objects and is deterministic":
    var base = ShopPlayerItems()
    base.itemsFromPlayerToSell = @[
      ItemStack(itemType: "Hoe", itemId: "0", name: "Hoe", stack: 1),
      parsnip(20)]
    var first = base
    var second = base
    var rngA = initCompatRandom(12345)
    var rngB = initCompatRandom(12345)
    let soldA = updateShopPlayerItemInventory(first, rngA)
    let soldB = updateShopPlayerItemInventory(second, rngB)
    check soldA == soldB
    check first == second
    # The tool row was removed; an Object row never drops below one unit in a
    # single pass (C#'s loop bound re-reads the shrinking stack).
    check first.itemsFromPlayerToSell.len == 1
    check first.itemsFromPlayerToSell[0].stack >= 1
    check soldA <= 19

suite "wave14 club seller":
  test "charges 1,000,000g and delivers (BC)127, repeatable":
    var content = ContentData()
    content.bigCraftables["127"] = BigCraftableData(
      itemId: "127", name: "Statue Of Endless Fortune")
    var state = initGameSave()
    state.farmer.inventory = initInventory(4)
    state.farmer.money = 2_000_000
    check clubSellerPurchase(state, content)
    check state.farmer.money == 1_000_000
    check state.farmer.inventory.slots[0].isSome
    check state.farmer.inventory.slots[0].get.itemType == "BigCraftable"
    check state.farmer.inventory.slots[0].get.itemId == "127"
    # Vanilla has no single-purchase flag; only the money is checked
    # (GameLocation.cs:12254-12266).
    check clubSellerPurchase(state, content)
    check state.farmer.money == 0
    check not clubSellerPurchase(state, content)
    check state.farmer.money == 0

  test "refuses without charging when the bag is full":
    var content = ContentData()
    var state = initGameSave()
    state.farmer.inventory = initInventory(1)
    discard state.farmer.inventory.add(
      initItemStack("Object", "24", 999))
    state.farmer.money = 2_000_000
    check not clubSellerPurchase(state, content)
    check state.farmer.money == 2_000_000
