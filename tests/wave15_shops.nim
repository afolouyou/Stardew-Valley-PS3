## Wave 15 - shops/economy closing lane.
##
## Covers the limited-stock ledger (the runtime mirror of
## FarmerTeam.synchronizedShopStock) and the 4% NPC-comment branch of
## Game1.UpdateShopPlayerItemInventory. The Yes/No tile prompts (Submarine,
## Night Market painter/warper/gift, club seller) live on the host session,
## which the pure host suite cannot import; their money/stock helpers are
## already covered by wave14_shops and wave14_locations.

import std/[options, sets, tables, unittest]

import stardew_ps3/content/data
import stardew_ps3/sim/[calendar, items, model, rng, shop]

proc parsnip(stack: int, quality = 0): ItemStack =
  ItemStack(itemType: "Object", itemId: "24", name: "Parsnip", stack: stack,
            quality: quality, price: 35, edibility: 25, salePriceOverride: -1)

proc seedStock(limit: string, stock = 1): StockEntry =
  StockEntry(entryId: "book", item: parsnip(1), price: 100, stock: stock,
             availableStockLimit: limit)

suite "wave15 limited shop stock ledger":
  test "a limited row stays sold out when the menu is reopened":
    var ledger = ShopStockLedger()
    ledger.resetShopStockLedger(5)
    var bought = seedStock("Player")
    bought.stock = 0                 # the purchase consumed the only unit
    ledger.recordShopStockPurchase("Bookseller", "p1", bought)
    var reopened = @[seedStock("Player")]
    applyShopStockLedger(reopened, ledger, "Bookseller", "p1")
    # UpdateLocalStockWithSyncedQuanitities drops rows at zero
    # (SynchronizedShopStock.cs:76-86).
    check reopened.len == 0

  test "a remaining count clamps the rebuilt stock":
    var ledger = ShopStockLedger()
    ledger.resetShopStockLedger(5)
    var bought = seedStock("Global", stock = 5)
    bought.stock = 2
    ledger.recordShopStockPurchase("SeedShop", "p1", bought)
    var reopened = @[seedStock("Global", stock = 5)]
    applyShopStockLedger(reopened, ledger, "SeedShop", "p1")
    check reopened.len == 1
    check reopened[0].stock == 2

  test "Global rows ignore the player key, Player rows do not":
    var ledger = ShopStockLedger()
    ledger.resetShopStockLedger(5)
    var globalRow = seedStock("Global")
    globalRow.stock = 0
    ledger.recordShopStockPurchase("SeedShop", "p1", globalRow)
    var playerRow = seedStock("Player")
    playerRow.stock = 0
    ledger.recordShopStockPurchase("SeedShop", "p1", playerRow)

    var otherGlobal = @[seedStock("Global")]
    applyShopStockLedger(otherGlobal, ledger, "SeedShop", "p2")
    check otherGlobal.len == 0
    var otherPlayer = @[seedStock("Player")]
    applyShopStockLedger(otherPlayer, ledger, "SeedShop", "p2")
    check otherPlayer.len == 1
    check otherPlayer[0].stock == 1

  test "None rows are never remembered":
    var ledger = ShopStockLedger()
    ledger.resetShopStockLedger(5)
    var row = seedStock("None")
    row.stock = 0
    ledger.recordShopStockPurchase("SeedShop", "p1", row)
    check ledger.remaining.len == 0

  test "the ledger resets on a new day only":
    var ledger = ShopStockLedger()
    ledger.resetShopStockLedger(5)
    var row = seedStock("Global")
    row.stock = 0
    ledger.recordShopStockPurchase("SeedShop", "p1", row)
    check ledger.remaining.len == 1
    ledger.resetShopStockLedger(5)
    check ledger.remaining.len == 1
    # FarmerTeam.NewDay clears it (FarmerTeam.cs:1532).
    ledger.resetShopStockLedger(6)
    check ledger.remaining.len == 0

  test "resolveShopStock carries the row's limit and recipes force None":
    var content = ContentData()
    content.objects = initTable[string, ObjectData]()
    content.objects["24"] = ObjectData(itemId: "24", name: "Parsnip",
                                      category: -75, price: 35, edibility: 25)
    var shop = ShopDef(currency: 0, applyProfitMargins: none(bool),
                       priceModifiers: @[], owners: @[], items: @[])
    shop.items.add ShopItemDef(
      entryId: "a", itemId: "(O)24", price: 10, availableStock: 1,
      availableStockLimit: "Player", tradeItemAmount: 1)
    shop.items.add ShopItemDef(
      entryId: "b", itemId: "(O)24", price: 10, availableStock: 1,
      availableStockLimit: "Player", isRecipe: true, tradeItemAmount: 1)
    let env = defaultConditionEnv(initGameDate(1, Spring, 1))
    let stock = resolveShopStock("TestShop", shop, content, env)
    check stock.len == 2
    check stock[0].availableStockLimit == "Player"
    check stock[1].availableStockLimit == "None"

# --- 4% NPC buyer branch ----------------------------------------------------

proc firstFourPercentSeed(): int32 =
  ## Smallest seed whose first NextDouble lands in the 4% branch, so the test
  ## exercises the NPC path deterministically.
  var seed = 1
  while seed < 100000:
    var rng = initCompatRandom(int32(seed))
    if rng.nextDouble() < 0.04:
      return int32(seed)
    inc seed
  doAssert false, "no seed under 100000 hits the 4% roll"

proc townBuyer(name: string, married = false, age = 0,
               canSocialize = true): ShopBuyer =
  ShopBuyer(name: name, homeRegion: "Town", canComment: false,
            canSocialize: canSocialize, age: age, married: married)

suite "wave15 NPC buyer branch":
  test "an eligible villager takes the unit and skips the 15% roll":
    let seed = firstFourPercentSeed()
    var rng = initCompatRandom(seed)
    var entry = ShopPlayerItems(itemsFromPlayerToSell: @[parsnip(1)])
    var buyers = @[townBuyer("Abigail")]
    var purchased = initHashSet[string]()
    var comments: seq[ShopBuyerComment]
    let sold = updateShopPlayerItemInventory(entry, rng, buyers, purchased,
                                            comments)
    check sold == 1
    check comments.len == 1
    check comments[0].npc == "Abigail"
    check "Abigail" in purchased
    check entry.itemsFromPlayerToSell.len == 0
    # Stream parity: four-percent draw, then Next(1) for the roster pick, then
    # the loop ends because the stack hit zero.
    var reference = initCompatRandom(seed)
    discard reference.nextDouble()
    discard reference.nextInt(1)
    check rng.nextDouble() == reference.nextDouble()

  test "a married or child villager never comments and the 15% roll runs":
    let seed = firstFourPercentSeed()
    for buyer in [townBuyer("Abigail", married = true),
                  townBuyer("Vincent", age = 2)]:
      var rng = initCompatRandom(seed)
      var entry = ShopPlayerItems(itemsFromPlayerToSell: @[parsnip(1)])
      var buyers = @[buyer]
      var purchased = initHashSet[string]()
      var comments: seq[ShopBuyerComment]
      discard updateShopPlayerItemInventory(entry, rng, buyers, purchased,
                                            comments)
      check comments.len == 0
      check purchased.len == 0
      var reference = initCompatRandom(seed)
      discard reference.nextDouble()   # 4% roll
      discard reference.nextInt(1)     # GetRandomNpc draw
      discard reference.nextDouble()   # 15% roll
      check rng.nextDouble() == reference.nextDouble()

  test "non-social villagers are dropped and redrawn":
    let seed = firstFourPercentSeed()
    var rng = initCompatRandom(seed)
    var entry = ShopPlayerItems(itemsFromPlayerToSell: @[parsnip(1)])
    var buyers = @[townBuyer("Krobus", canSocialize = false),
                   townBuyer("Abigail")]
    var purchased = initHashSet[string]()
    var comments: seq[ShopBuyerComment]
    discard updateShopPlayerItemInventory(entry, rng, buyers, purchased,
                                          comments)
    check comments.len == 1
    check comments[0].npc == "Abigail"

  test "a roster-less pass draws no NPC pick and stays deterministic":
    var base = ShopPlayerItems(itemsFromPlayerToSell: @[parsnip(20)])
    var first = base
    var second = base
    var rngA = initCompatRandom(12345)
    var rngB = initCompatRandom(12345)
    check updateShopPlayerItemInventory(first, rngA) ==
          updateShopPlayerItemInventory(second, rngB)
    check first == second
