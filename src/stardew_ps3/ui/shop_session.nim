## Host-side shop session shared by the Linux and PS3 entries.
##
## The pure page rules live in ui/shop_page; this module owns the state a host
## keeps between frames (open flag, resolved stock, the page state) and applies
## the page's intents through sim/shop. Both hosts drive it, so the two shop
## screens cannot drift apart again.

import std/[options, sets, strutils, tables]

import ../content/data
import ../sim/[items, model, shop, world]
import ../render/menu_layout   # ShopVisibleRows: the stock window height
import ./[layout, shop_page]

type
  ShopEventKind* = enum
    seNone
    seMoved
    seBought
    seSold
    seCollected
    seDiscarded
    seClosed
    seRefused

  ShopEvent* = object
    ## What one tick did, so each host can play its cue and show its status
    ## line without re-deriving the result from a log string.
    kind*: ShopEventKind
    units*: int
    itemName*: string
    isRecipe*: bool
    outcome*: PurchaseOutcome  ## purchase result for seBought/seRefused
    actions*: seq[string]     ## StockEntry.actionsOnPurchase, for the host
    note*: string              ## one-line log for the gate

  ShopSession* = object
    open*: bool
    shopId*: string
    entries*: seq[StockEntry]
    page*: ShopPageState
    ownerName*: string       ## selected owner's Name ("Pierre")
    ownerType*: int          ## ShopOwnerType of the selected owner
    ownerPortrait*: string   ## portrait asset name, empty for pseudo owners
    welcome*: seq[string]    ## displayable Owners[].Dialogues lines
    closedMessage*: string   ## resolved ClosedMessage when the shop stays shut
    currency*: int           ## ShopDef.Currency of the open shop
    ## Buyback rows, appended after the stock rows (ShopMenu.buyBackItems,
    ## ShopMenu.cs:1150-1200). Runtime only, like the vanilla menu.
    buyback*: seq[BuybackEntry]
    ## Balances with no typed FarmerState field yet; the host may seed them.
    festivalScore*: int
    qiGems*: int

proc sessionWallet*(session: ShopSession, world: FarmWorld): ShopWallet =
  ## The wallet ShopMenu.chargePlayer would see right now.
  result = walletFrom(world.state)
  result.festivalScore = session.festivalScore
  result.qiGems = session.qiGems

proc storeWallet*(session: var ShopSession, wallet: ShopWallet,
                  world: FarmWorld) =
  ## Write the wallet back: the save fields go through applyWallet and the two
  ## runtime-only balances stay on the session.
  applyWallet(wallet, world.state)
  session.festivalScore = wallet.festivalScore
  session.qiGems = wallet.qiGems

proc shopEnv(world: FarmWorld): ShopConditionEnv =
  ## The live condition context: date, known recipes, achievements and mail
  ## the port tracks. Unsupported keys still evaluate false (conservative).
  result = defaultConditionEnv(world.state.date)
  for recipe in world.state.farmer.knownRecipes:
    result.knownRecipes[recipe] = true
  for achievement in world.state.farmer.achievements:
    result.achievements.incl achievement
  result.hasAllAchievements = world.state.farmer.hasAllAchievements
  for key, value in world.state.farmer.playerStats:
    result.playerStats[key] = value

proc openShopSession*(session: var ShopSession, shopId: string,
                      world: FarmWorld, content: ContentData,
                      envOverride: Option[ShopConditionEnv] = none(
                        ShopConditionEnv),
                      ledger: ptr ShopStockLedger = nil): bool =
  ## Resolve the owner and stock for the date and knowledge, then start at the
  ## top of the list. False (and no visible menu) when the id is unknown,
  ## empty, closed by the owner's ClosedMessage, or has no stock.
  session = ShopSession()
  if shopId.len == 0 or not content.shops.hasKey(shopId):
    return false
  var env = if envOverride.isSome: envOverride.get else: shopEnv(world)
  let shop = content.shops[shopId]
  let owner = selectShopOwner(shop, env)
  if owner.isSome:
    let picked = owner.get
    session.ownerName = if picked.name.len > 0: picked.name else: picked.id
    session.ownerType = picked.ownerType
    session.ownerPortrait = picked.portrait
    # Utility.TryOpenShopMenu shows ClosedMessage and does not open the menu
    # (Utility.cs:4305-4318). Resolve it through the string table like any
    # other localized token.
    if picked.closedMessage.len > 0:
      let message = resolveLocalizedText(picked.closedMessage, content.strings)
      session.closedMessage =
        if message.startsWith("[LocalizedText"): picked.closedMessage
        else: message
      return false
    # Vanilla takes the FIRST dialogue whose GameStateQuery condition passes
    # and stops (ShopMenu.cs:760-777, SetUpShopOwner).
    for line in picked.dialogues:
      if not checkConditions(env, line.condition):
        continue
      let resolved = resolveLocalizedText(line.text, content.strings)
      if resolved.len > 0 and not resolved.startsWith("[LocalizedText"):
        session.welcome.add resolved
      break
    if session.welcome.len == 0:
      # No matching line: vanilla falls back to ShopMenu.cs.11457
      # (ShopMenu.cs:787); the key may be absent from the dump.
      let fallback = resolveLocalizedText(
        "[LocalizedText Strings\\StringsFromCSFiles:ShopMenu.cs.11457]",
        content.strings)
      if fallback.len > 0 and not fallback.startsWith("[LocalizedText"):
        session.welcome.add fallback
  session.entries = resolveShopStock(shopId, shop, content, env)
  if ledger != nil:
    applyShopStockLedger(session.entries, ledger[],
                         shopId, $world.state.uniqueIdForThisGame)
  if session.entries.len == 0:
    return false
  session.open = true
  session.shopId = shopId
  session.currency = shop.currency
  session.page = ShopPageState(safetyTimer: SafetyTimerTicks)
  true

proc closeShopSession*(session: var ShopSession) =
  session = ShopSession()

proc shopContext*(session: ShopSession, world: FarmWorld,
                  modifier: ShopModifier): ShopContext =
  let inventory = world.state.farmer.inventory
  let wallet = session.sessionWallet(world)
  result = ShopContext(stockLen: session.entries.len + session.buyback.len,
                       buybackLen: session.buyback.len,
                       inventorySlots: inventory.slots.len,
                       money: wallet.money,
                       modifier: modifier)
  if session.page.stockCursor >= 0 and
     session.page.stockCursor < session.entries.len:
    let entry = session.entries[session.page.stockCursor]
    result.focusedEntry = some(entry)
    result.money = currencyAmount(wallet, entry.currency)
    result.buySpace = inventorySpaceFor(inventory, entry.item)
  elif session.page.stockCursor >= session.entries.len and
       session.page.stockCursor - session.entries.len < session.buyback.len:
    # Buyback rows are ordinary forSale entries in vanilla: gold-priced
    # templates appended after the stock (ShopMenu.cs:1194-1196).
    let bb = session.buyback[session.page.stockCursor - session.entries.len]
    result.focusedEntry = some(StockEntry(
      entryId: "buyback", item: bb.item, price: bb.price, stock: bb.stock,
      currency: session.currency))
    result.money = currencyAmount(wallet, session.currency)
    result.buySpace = inventorySpaceFor(inventory, bb.item)
  if session.page.inventoryCursor >= 0 and
     session.page.inventoryCursor < inventory.slots.len:
    let slot = inventory.slots[session.page.inventoryCursor]
    if slot.isSome:
      result.focusedStack = slot.get.stack

proc tickShopSession*(session: var ShopSession, world: FarmWorld,
                      input: ShopPageInput, modifier: ShopModifier,
                      ledger: ptr ShopStockLedger = nil): ShopEvent =
  ## One shop tick: the pure page turns the input into an intent and the host
  ## applies it through sim/shop. Returns the event the host reacts to.
  let intent = tickShopPage(session.page, input,
                            session.shopContext(world, modifier))
  var wallet = session.sessionWallet(world)
  case intent.kind
  of siBuy:
    var entry: StockEntry
    var fromBuyback = false
    var buybackIndex = -1
    if intent.slot >= 0 and intent.slot < session.entries.len:
      entry = session.entries[intent.slot]
    elif intent.slot >= session.entries.len and
         intent.slot - session.entries.len < session.buyback.len:
      buybackIndex = intent.slot - session.entries.len
      let bb = session.buyback[buybackIndex]
      entry = StockEntry(entryId: "buyback", item: bb.item, price: bb.price,
                         stock: bb.stock, currency: session.currency)
      fromBuyback = true
    else:
      result.kind = seRefused
      result.note = "buy refused"
      return
    result.units = intent.units
    result.itemName = entry.item.name
    result.isRecipe = entry.isRecipe
    result.actions = entry.actionsOnPurchase
    let bought = purchaseToHand(wallet, entry, intent.units)
    result.outcome = bought.outcome
    if not fromBuyback and intent.slot >= 0 and
       intent.slot < session.entries.len:
      session.entries[intent.slot] = entry
    if bought.outcome == purchaseOk:
      result.kind = seBought
      if fromBuyback:
        session.buyback[buybackIndex].stock -= intent.units
        if session.buyback[buybackIndex].stock <= 0:
          session.buyback.delete(buybackIndex)
          session.page.stockCursor =
            min(session.page.stockCursor,
                session.entries.len + session.buyback.len - 1)
      else:
        if ledger != nil and intent.slot < session.entries.len:
          recordShopStockPurchase(ledger[], session.shopId,
                                  $world.state.uniqueIdForThisGame,
                                  session.entries[intent.slot])
        if entry.isRecipe:
          world.state.farmer.knownRecipes.incl(entry.item.name)
      if bought.held.isSome:
        # ShopMenu.cs:1352-1353: the purchase lives in the hand. Merge into an
        # existing hand stack; if the remainder cannot fit, put it in the bag
        # (CollectOrDrop) instead of dropping it.
        let leftover = session.page.mergeHeld(bought.held.get)
        if leftover.isSome and wallet.inventory.add(leftover.get) > 0:
          discard
    else:
      result.kind = seRefused
    result.note = "buy " & $intent.units & "x " & entry.item.name &
      " -> " & $result.outcome
  of siSellAll, siSellOne:
    var units = 1
    var soldItem: Option[ItemStack]
    if intent.slot >= 0 and
       intent.slot < wallet.inventory.slots.len:
      soldItem = wallet.inventory.slots[intent.slot]
    if intent.kind == siSellAll and soldItem.isSome:
      units = soldItem.get.stack
    let sold = sellFromSlot(world.state, intent.slot, units)
    if sold > 0 and soldItem.isSome:
      # ShopMenu.cs:1058-1060: every sale enters the buyback list at the price
      # it paid.
      discard session.buyback.addBuybackItem(
        soldItem.get, sellUnitPrice(soldItem.get), sold)
      # ShopMenu.cs:1063-1078: an edible Object sold at a ShopLocation is also
      # queued for resale tomorrow.
      world.state.recordPlayerSoldItem(session.shopId, soldItem.get, sold)
    wallet = session.sessionWallet(world)
    result.kind = if sold > 0: seSold else: seRefused
    result.units = sold
    result.note = "sell " & $sold
  of siCollectOrDrop:
    # Circle with a held stack: slot first (place/merge/swap), then any space.
    if collectOrDrop(session.page, wallet.inventory, intent.slot):
      result.kind = if session.page.held.isNone: seCollected else: seMoved
      result.note = if session.page.held.isNone: "collect" else: "swap"
    else:
      result.kind = seRefused
      result.outcome = purchaseInventoryFull
      result.note = "inventory full"
  of siDiscardHeld:
    if session.page.held.isSome:
      session.page.held = none(ItemStack)
      result.kind = seDiscarded
      result.note = "discard"
    else:
      result.kind = seRefused
  of siClose:
    session.open = false
    result.kind = seClosed
    result.note = "close"
  of siChanged:
    result.kind = seMoved
    result.note = "move"
  of siRefused:
    result.kind = seRefused
    result.note = "refused"
  of siNone:
    discard
  session.storeWallet(wallet, world)
  # Row pop/decay animation: rows ease toward the focused one while the
  # cursor moves. The pure helper lives in shop_page; the session owns the
  # per-frame call so both hosts animate identically.
  let visible = min(ShopVisibleRows,
                    max(0, session.entries.len + session.buyback.len -
                           session.page.stockScroll))
  tickRowAnimation(session.page, visible,
                   if session.page.focus == sfStock:
                     session.page.stockCursor - session.page.stockScroll
                   else: -1)
