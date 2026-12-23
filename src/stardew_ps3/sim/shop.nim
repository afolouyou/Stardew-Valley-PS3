## Data-driven shop stock and transactions.
##
## This module mirrors Stardew Valley's ShopBuilder.GetShopStock,
## ShopBuilder.GetBasePrice and ShopMenu.tryToPurchaseItem for the fields that
## appear in vanilla Data/Shops rows. It is platform-neutral so the pricing
## rules can be tested on the host; the PS3 menu only presents the resolved
## list and calls the purchase/sell procedures below.
##
## Out of scope this stage (their backing systems do not exist yet):
##   * dynamic item queries such as RANDOM_ITEMS / ITEMS_SOLD_BY_PLAYER;
##   * synchronized multiplayer stock;
##   * executing ActionsOnPurchase trigger scripts (the strings are carried on
##     StockEntry and surfaced by the shop session for the host to log).
##
## Currencies (ShopDef.currency 0/1/2/4), trade items and buyback are modelled
## here: chargeCurrency and consumeTradeItem mirror ShopMenu.chargePlayer and
## HasTradeItem/ConsumeTradeItem, while addBuybackItem mirrors AddBuybackItem.
## The menu session owns the per-open buyback list; the purchase layer charges
## the shop's currency instead of always gold.

import std/[math, options, sets, strutils, tables]
import ../content/data
import ./[calendar, items, model, rng]

type
  ShopConditionEnv* = object
    ## Game-state signals evaluated by GameStateQuery conditions. The port has
    ## no mail, friendship or stats systems yet, so those flags stay at their
    ## defaults and gated entries simply never unlock - matching what vanilla
    ## shows before the player earns them.
    date*: GameDate
    daysPlayed*: int
    receivedMail*: Table[string, bool]
    knownRecipes*: Table[string, bool]
    maxHeartsWithAnyDateableNpc*: int
    difficultyModifier*: float64
    ## Achievements earned by the player (Farmer.achievements,
    ## Farmer.cs:243). Empty until the save or a test supplies them.
    achievements*: HashSet[int]
    ## True when every base-game achievement is unlocked; only the
    ## PLAYER_HAS_ALL_ACHIEVEMENTS key reads it.
    hasAllAchievements*: bool
    ## Farmer.stats counters keyed by their vanilla name ("Book_Roe",
    ## "ticketPrizesClaimed", ...). Empty until populated from a save.
    playerStats*: Table[string, int]

  StockEntry* = object
    ## One resolved row of a shop menu: the pair (ISalable,
    ## ItemStockInformation) that ShopBuilder returns, flattened into plain
    ## data. `item` is a template stack (stack == 1 unless the entry forces a
    ## bigger bundle); `price` is charged per unit after modifiers.
    entryId*: string         ## Data/Shops Id, kept for stable display order
    item*: ItemStack         ## purchasable template (price = native resale base)
    price*: int              ## gold per unit, after profit margins/modifiers
    stock*: int              ## remaining units; HighValueStock means unlimited
    ## LimitedStockMode of the row: "Global" (default), "Player" or "None".
    ## Decides whether the remaining stock survives reopening the menu
    ## (SynchronizedShopStock.cs:16-90).
    availableStockLimit*: string
    tradeItemId*: string     ## empty when the purchase is cash-only
    tradeItemAmount*: int    ## units of tradeItemId consumed per purchased unit
    currency*: int           ## ShopDef.Currency: 0 gold, 1 festival, 2 club, 4 Qi
    actionsOnPurchase*: seq[string]  ## trigger actions run after a purchase
    isRecipe*: bool
    outOfSeason*: bool       ## allowed only via Pierre's Missing Stock List

  ShopWallet* = object
    ## The balances ShopMenu.chargePlayer and HasTradeItem touch
    ## (ShopMenu.cs:881-891, :1290-1309, :1518-1553). money and clubCoins live
    ## on FarmerState, golden walnuts on IslandState; festivalScore and Qi gems
    ## are runtime values the port has no typed save field for yet.
    money*: int64
    festivalScore*: int
    clubCoins*: int
    qiGems*: int
    goldenWalnuts*: int
    inventory*: Inventory

  BuybackEntry* = object
    ## One row of ShopMenu.buyBackItems plus its ItemStockInformation
    ## (ShopMenu.cs:1173-1200): the template stack is always 1, `stock` is the
    ## number the shop will buy back at `price` (the price it paid).
    item*: ItemStack
    price*: int
    stock*: int

const HighValueStock* = int.high

proc words(text: string): seq[string] =
  ## splitWhitespace filtered of empty tokens; this toolchain's strutils has no
  ## allowEmpty parameter, so the filter lives here and is used by every
  ## condition parser below.
  for token in text.splitWhitespace:
    if token.len > 0:
      result.add token

proc salePriceOf*(item: ItemStack): int =
  ## Object.salePrice(ignoreProfitMargins: true). The default branch doubles
  ## the base price and scales it by quality ((int)(price*2)*(1+quality*0.25)).
  ## Profit margins are skipped because GetBasePrice passes ignoreProfitMargins;
  ## the fence/recipe/mineral special cases have no counterparts in SeedShop
  ## stock, so the general formula covers every purchasable row here.
  if item.salePriceOverride >= 0:
    return item.salePriceOverride
  let scaled = float64(item.price * 2) *
    (1.0 + float64(item.quality) * 0.25)
  max(0, int(scaled))

proc daysPlayedFor*(date: GameDate): int =
  ## Approximation of FarmerStats.DaysPlayed: whole years are 112 days each,
  ## then the current season/day offset. Deriving it keeps condition
  ## evaluation deterministic without adding new save fields.
  (date.year - 1) * 112 + ord(date.season) * 28 + date.day

func defaultConditionEnv*(date: GameDate): ShopConditionEnv =
  ShopConditionEnv(
    date: date,
    daysPlayed: daysPlayedFor(date),
    receivedMail: initTable[string, bool](),
    knownRecipes: initTable[string, bool](),
    maxHeartsWithAnyDateableNpc: 0,
    difficultyModifier: 1.0,
    achievements: initHashSet[int](),
    hasAllAchievements: false,
    playerStats: initTable[string, int]()
  )

# --- condition evaluation ---------------------------------------------------
#
# GameStateQuery.CheckConditions splits the query on ',' into OR-groups; inside
# a group every token clause must hold (AND). A leading '!' negates one clause.
# Unknown keys evaluate to false, which hides the entry - the conservative
# choice for content the port does not simulate yet.

proc parseDayOfWeek(word: string): Option[int] =
  ## .NET DayOfWeek index (Sunday 0 .. Saturday 6) for a full or three-letter
  ## English day name or a numeric day of month, matching
  ## WorldDate.TryGetDayOfWeekFor (WorldDate.cs:271-300).
  const Names = ["sunday", "monday", "tuesday", "wednesday", "thursday",
                 "friday", "saturday"]
  let lower = word.toLowerAscii
  if lower.len == 0:
    return none(int)
  try:
    let numeric = parseInt(lower)
    return some(numeric mod 7)   # WorldDate.cs:237-239
  except ValueError:
    discard
  for i, name in Names:
    if lower == name or lower == name[0 .. 2]:
      return some(int(i))
  none(int)

proc parseSeasonWord(word: string): Option[Season] =
  case word.toLowerAscii
  of "spring": some(Spring)
  of "summer": some(Summer)
  of "fall", "autumn": some(Fall)
  of "winter": some(Winter)
  else: none(Season)

template takeIntImpl(defaultValue: int): int =
  block:
    var parsed = defaultValue
    if index < parts.len:
      try:
        parsed = parseInt(parts[index])
        inc index
      except ValueError:
        discard
    parsed

template takeRestImpl(): string =
  block:
    var rest = ""
    if index < parts.len:
      rest = parts[index .. ^1].join(" ")
      index = parts.len
    rest

proc evalClause(env: ShopConditionEnv, parts: seq[string],
                index: var int): bool =
  ## Evaluate one clause starting at parts[index]; advance index past the
  ## clause's arguments. Returns whether the clause is satisfied. The
  ## takeInt/takeRest helpers are templates because this toolchain forbids
  ## closures from capturing a var parameter.
  if index >= parts.len:
    return false
  let key = parts[index].toUpperAscii
  inc index
  case key
  of "SEASON":
    # AnyArgMatches (GameStateQuery.cs:315-329): every argument naming a
    # season is tested and OR-ed; the first non-season token ends the clause.
    var matched = false
    while index < parts.len:
      let wanted = parseSeasonWord(parts[index])
      if wanted.isNone:
        break
      inc index
      if wanted.get == env.date.season:
        matched = true
    matched
  of "YEAR":
    takeIntImpl(-1) == env.date.year
  of "DAY_OF_MONTH":
    # AnyArgMatches (GameStateQuery.cs:298-316): every argument is OR-ed and
    # each may be an integer day, "even" or "odd". The first token that is not
    # a valid day ends the clause without being consumed.
    var matched = false
    while index < parts.len:
      let raw = parts[index].toLowerAscii
      if raw == "even":
        inc index
        if env.date.day mod 2 == 0:
          matched = true
      elif raw == "odd":
        inc index
        if env.date.day mod 2 == 1:
          matched = true
      else:
        var day = -1
        try:
          day = parseInt(raw)
        except ValueError:
          break
        inc index
        if day == env.date.day:
          matched = true
    matched
  of "DAY_OF_WEEK":
    # GameStateQuery.cs:315-329 over Helpers.AnyArgMatches (:148-164): every
    # argument that names a day is tested; the first token that is not a day
    # name ends the clause without being consumed. WorldDate.DayOfWeek is
    # DayOfMonth mod 7 with .NET's Sunday = 0 order (WorldDate.cs:237-239).
    let today = env.date.day mod 7
    var matched = false
    while index < parts.len:
      let day = parseDayOfWeek(parts[index])
      if day.isNone:
        break
      inc index
      if day.get == today:
        matched = true
    matched
  of "DAYS_PLAYED":
    # Vanilla requires DaysPlayed >= value.
    env.daysPlayed >= takeIntImpl(0)
  of "PLAYER_HAS_MAIL":
    if index >= parts.len:
      return false
    inc index # skip target ('Current'/'Host')
    env.receivedMail.getOrDefault(takeRestImpl(), false)
  of "PLAYER_HAS_CRAFTING_RECIPE":
    if index >= parts.len:
      return false
    inc index # skip target
    env.knownRecipes.getOrDefault(takeRestImpl(), false)
  of "PLAYER_HEARTS":
    # Layout: PLAYER_HEARTS <who> <npcSelector> <comparison> <value>. Only the
    # generic AnyDateable form appears in Data/Shops today, so the selector is
    # skipped and compared against the best heart level the port tracks.
    if index + 3 > parts.len:
      return false
    inc index, 2 # target + npc selector
    let comparison = parts[index].toUpperAscii
    inc index
    let wanted = takeIntImpl(0)
    let have = env.maxHeartsWithAnyDateableNpc
    case comparison
    of "DECREASE_AT_MOST": have <= wanted
    else: have >= wanted
  of "PLAYER_HAS_ACHIEVEMENT":
    # Layout: PLAYER_HAS_ACHIEVEMENT <who> <achievement index>.
    if index >= parts.len:
      return false
    inc index # target
    env.achievements.contains(takeIntImpl(-1))
  of "PLAYER_HAS_ALL_ACHIEVEMENTS":
    if index < parts.len:
      inc index # target
    env.hasAllAchievements
  of "PLAYER_STAT":
    # Layout used by Data/Shops: PLAYER_STAT <who> <stat key> <value>, a
    # "at least" comparison (GameStateQuery's omitted comparison defaults to
    # >=). A comparison token is accepted when present.
    if index + 2 > parts.len:
      return false
    inc index # target
    let statKey = parts[index]
    inc index
    var comparison = ">="
    if index < parts.len and parts[index].len > 0 and
       not parts[index].startsWith("-") and
       parts[index][0] notin {'0'..'9'}:
      comparison = parts[index].toUpperAscii
      inc index
    let wanted = takeIntImpl(0)
    let have = env.playerStats.getOrDefault(statKey, 0)
    case comparison
    of ">": have > wanted
    of "<": have < wanted
    of "<=", "DECREASE_AT_MOST": have <= wanted
    of "==", "=": have == wanted
    of "!=": have != wanted
    else: have >= wanted
  else:
    false

proc checkConditions*(env: ShopConditionEnv, condition: string): bool =
  ## GameStateQuery.CheckConditions semantics: commas separate clauses that
  ## are ALL evaluated and must succeed (AND). Each clause is one query token
  ## plus its arguments; a leading '!' negates it. Empty/null means TRUE.
  if condition.strip.len == 0:
    return true
  for group in condition.split(','):
    let parts = words(group.strip)
    if parts.len == 0:
      continue
    var index = 0
    while index < parts.len:
      if parts[index].startsWith("!"):
        # Negation binds to exactly one following clause; splice the bare key
        # back onto the token stream so evalClause consumes its arguments.
        let bare = parts[index][1 ..< parts[index].len]
        if bare.len == 0:
          return false
        var rest = @[bare]
        rest.add parts[(index + 1) ..< parts.len]
        var subIndex = 0
        let inner = evalClause(env, rest, subIndex)
        # rest[0] is parts[index] and rest[j] is parts[index + j], so the
        # tokens consumed by the negated clause advance the outer cursor by
        # subIndex. Vanilla keeps evaluating the rest of the group; only the
        # one following condition is negated.
        index += subIndex
        if inner:
          return false
      elif not evalClause(env, parts, index):
        return false
  true

# --- owner resolution -------------------------------------------------------

const
  ## ShopOwnerType (Utility.cs:4177-4222).
  shopOwnerNamedNpc* = 0
  shopOwnerAny* = 1
  shopOwnerAnyOrNone* = 2
  shopOwnerNone* = 3

proc currentShopOwners*(shop: ShopDef,
                        env: ShopConditionEnv): seq[ShopOwnerDef] =
  ## ShopBuilder.GetCurrentOwners (ShopBuilder.cs:209-213): keep the owners
  ## whose GameStateQuery condition passes, preserving data order.
  for owner in shop.owners:
    if checkConditions(env, owner.condition):
      result.add owner

proc selectShopOwner*(shop: ShopDef,
                      env: ShopConditionEnv): Option[ShopOwnerDef] =
  ## The owner Utility.TryOpenShopMenu would settle on for a location shop.
  ## The port does not simulate which NPCs stand in the owner area, so it
  ## ranks the condition-filtered list instead: an explicit AnyOrNone entry
  ## (a counter with no person), then a named NPC (Pierre at SeedShop), then
  ## Any (the stand is staffed), then None. This reproduces the vanilla picks
  ## that matter here: IceCreamStand's OutOfSeason owner wins outside summer,
  ## its Default Any owner wins in summer, and SeedShop skips the Closed row.
  let owners = currentShopOwners(shop, env)
  for wanted in [shopOwnerAnyOrNone, shopOwnerNamedNpc,
                 shopOwnerAny, shopOwnerNone]:
    for owner in owners:
      if owner.ownerType == wanted:
        return some(owner)
  if owners.len > 0:
    return some(owners[0])
  none(ShopOwnerDef)

proc stripSeasonClauses(condition: string): string =
  ## CheckItemCondition re-evaluates a failed condition with SeasonQueryKeys
  ## ({"SEASON", "LOCATION_SEASON"}) forced true. Splitting on ',' gives the
  ## OR-groups; dropping season tokens from each group and rejoining reproduces
  ## that behavior without touching year/mail/day gates.
  var groups: seq[string] = @[]
  for rawGroup in condition.split(','):
    let parts = words(rawGroup.strip)
    var kept: seq[string] = @[]
    var index = 0
    while index < parts.len:
      let key = parts[index].toUpperAscii.strip(true, false, {'!'})
      case key
      of "SEASON":
        inc index
        while index < parts.len and
              parseSeasonWord(parts[index]).isSome:
          inc index
      of "LOCATION_SEASON":
        inc index, 3 # token + map name + season argument
      else:
        kept.add parts[index]
        inc index
    if kept.len > 0:
      groups.add kept.join(" ")
  groups.join(",")

# --- quantity modifiers -----------------------------------------------------

proc applyQuantityModifiers(value: float64,
                            modifiers: openArray[QuantityModifier],
                            env: ShopConditionEnv): float64 =
  ## Utility.ApplyQuantityModifiers in Stack mode: each modifier chains onto
  ## the running value when its own condition holds. Minimum/Maximum modes are
  ## unused by vanilla Data/Shops rows and fall through unchanged.
  result = value
  for modifier in modifiers:
    if modifier.condition.len > 0 and
       not checkConditions(env, modifier.condition):
      continue
    case modifier.modification.toLowerAscii
    of "add":
      result += modifier.amount
    of "multiply":
      result *= modifier.amount
    of "set":
      result = modifier.amount
    else:
      discard

# --- item resolution --------------------------------------------------------

proc unqualified(qualifiedId: string): string =
  ## Strip a leading "(O)"/"(BC)" prefix; anything else is returned verbatim.
  if qualifiedId.len > 3 and qualifiedId.startsWith("("):
    let close = qualifiedId.find(')', 1)
    if close > 0:
      return qualifiedId[(close + 1) ..< qualifiedId.len]
  qualifiedId

proc makeObjectStack(content: ContentData, qualifiedId: string,
                     quality: int): Option[ItemStack] =
  ## Build the purchasable template exactly like ItemRegistry would: an Object
  ## whose stored price is its Data/Objects price, so later resale follows the
  ## usual sellToStorePrice rule regardless of what the shop charged.
  let obj = content.objectById(unqualified(qualifiedId))
  if obj.isSome:
    var item = initItemStack("Object", obj.get.itemId, 1,
                             quality = max(0, quality))
    item.applyObjectData(obj.get)   # new Object ctor data fill (Object.cs:886-900)
    return some item
  # Hats (HatMouse) are not Objects, so Data/Objects cannot describe them.
  # The port has no hat catalogue yet; a generic Hat stack keeps the shop's
  # explicitly-priced rows visible and purchasable instead of emptying it.
  if qualifiedId.startsWith("(H)"):
    return some initItemStack("Hat", unqualified(qualifiedId), 1,
                              quality = max(0, quality))
  none(ItemStack)

proc getBasePrice(item: ItemStack, def: ShopItemDef, shop: ShopDef,
                  content: ContentData, outOfSeason: bool,
                  env: ShopConditionEnv): float64 =
  ## ShopBuilder.GetBasePrice. An explicit non-negative Price wins; otherwise
  ## the fallback is the raw Data/Objects price (use_object_data_price) or the
  ## item's own sale price ignoring profit margins. Profit margins multiply by
  ## the difficulty modifier, and Pierre's Missing Stock List adds 50%.
  var value = float64(def.price)
  if value < 0:
    if def.tradeItemId.len > 0:
      value = 0
    elif def.useObjectDataPrice:
      value = float64(item.price)
    else:
      value = float64(item.salePriceOf())
  # GetBasePrice resolves ApplyProfitMargins as item ?? shop ?? the object's
  # own appliesProfitMargins(); seeds and saplings never opt in, so the last
  # term is false here.
  var margins = false
  if def.applyProfitMargins.isSome:
    margins = def.applyProfitMargins.get
  elif shop.applyProfitMargins.isSome:
    margins = shop.applyProfitMargins.get
  if margins:
    value *= env.difficultyModifier
  if outOfSeason:
    value *= 1.5
  value

# --- stock resolution -------------------------------------------------------

proc resolveShopStock*(shopId: string, shop: ShopDef,
                       content: ContentData,
                       env: ShopConditionEnv): seq[StockEntry] =
  ## Mirror of ShopBuilder.GetShopStock for statically-addressed entries.
  ## Rows whose ItemId is an unresolved query token are skipped, matching how
  ## vanilla drops a shop row when its query yields nothing.
  let pierreStocklist = shopId == "SeedShop" and
    env.receivedMail.getOrDefault("PierreStocklist", false)
  var seenIds = initTable[string, int]()
  for def in shop.items:
    if def.queryId.len > 0:
      continue
    var available = checkConditions(env, def.condition)
    var outOfSeason = false
    if not available and pierreStocklist and def.condition.len > 0:
      # CheckItemCondition re-tests with SeasonQueryKeys relaxed, which lets
      # season-gated rows through at a 50% surcharge during any other season.
      let relaxed = stripSeasonClauses(def.condition)
      available = checkConditions(env, relaxed)
      outOfSeason = available
    if not available:
      continue
    let built = makeObjectStack(content, def.itemId, def.quality)
    if built.isNone:
      continue
    var item = built.get
    # ShopMenu.AddForSale hides recipes the player already knows
    # (ShopMenu.cs:436-448, Game1.player.knowsRecipe(item.Name)). The recipe
    # key is the object's internal Name, which matches Data/CraftingRecipes.
    if def.isRecipe and env.knownRecipes.getOrDefault(item.name, false):
      continue
    var value = getBasePrice(item, def, shop, content, outOfSeason, env)
    if not def.ignoreShopPriceModifiers:
      value = applyQuantityModifiers(value, shop.priceModifiers, env)
    value = applyQuantityModifiers(value, def.priceModifiers, env)
    var stock = def.availableStock
    var stockLimit = def.availableStockLimit
    if def.isRecipe:
      item.stack = 1
      stock = 1
      # ShopBuilder.cs:67-73 forces LimitedStockMode.None for recipes.
      stockLimit = "None"
    if stock < 0:
      stock = HighValueStock
    # Duplicate entry IDs append a counter suffix like vanilla's dedupe warn.
    var entryId = def.entryId
    let dupes = seenIds.getOrDefault(entryId, 0)
    seenIds[entryId] = dupes + 1
    if dupes > 0:
      entryId.add $dupes
    result.add StockEntry(
      entryId: entryId,
      item: item,
      price: max(0, int(floor(value))),
      stock: stock,
      availableStockLimit: stockLimit,
      tradeItemId: def.tradeItemId,
      tradeItemAmount: def.tradeItemAmount,
      currency: shop.currency,
      actionsOnPurchase: def.actionsOnPurchase,
      isRecipe: def.isRecipe,
      outOfSeason: outOfSeason
    )

proc resolveShopStock*(shopId: string, content: ContentData,
                       env: ShopConditionEnv): seq[StockEntry] =
  ## Convenience overload returning an empty list when the shop row is absent,
  ## exactly like DataLoader.Shops().TryGetValue failing in vanilla.
  if not content.shops.hasKey(shopId):
    return @[]
  resolveShopStock(shopId, content.shops[shopId], content, env)

proc walletFrom*(state: GameSave): ShopWallet =
  ## Snapshot the balances the shop rules mutate. The caller writes the result
  ## back with applyWallet when it owns the save (host/session).
  ShopWallet(money: state.farmer.money,
             clubCoins: state.farmer.clubCoins,
             goldenWalnuts: state.island.goldenWalnuts,
             inventory: state.farmer.inventory)

proc applyWallet*(wallet: ShopWallet, state: var GameSave) =
  ## Write back the fields that have a typed home in GameSave. festivalScore
  ## and qiGems stay in the caller because the port has no save field yet.
  state.farmer.money = wallet.money
  state.farmer.clubCoins = wallet.clubCoins
  state.island.goldenWalnuts = wallet.goldenWalnuts
  state.farmer.inventory = wallet.inventory

proc currencyAmount*(wallet: ShopWallet, currency: int): int64 =
  ## ShopMenu.getPlayerCurrencyAmount (ShopMenu.cs:881-891).
  case currency
  of 0: wallet.money
  of 1: int64(wallet.festivalScore)
  of 2: int64(wallet.clubCoins)
  of 4: int64(wallet.qiGems)
  else: 0

proc chargeCurrency*(wallet: var ShopWallet, currency: int, amount: int) =
  ## ShopMenu.chargePlayer (ShopMenu.cs:1290-1309). Currency 3 (the movie
  ## theater's ticket currency) is a no-op there and here.
  case currency
  of 0: wallet.money -= int64(amount)
  of 1: wallet.festivalScore -= amount
  of 2: wallet.clubCoins -= amount
  of 4: wallet.qiGems -= amount
  else: discard

proc qualifyTradeId*(itemId: string): string =
  ## ItemRegistry.QualifyItemId for the ids Data/Shops uses: an already
  ## qualified id is kept, everything else is an Object.
  if itemId.startsWith("("):
    itemId
  else:
    "(O)" & itemId

proc countId*(inventory: Inventory, qualified: string): int =
  ## ItemList.ContainsId's count half: total units of one qualified id.
  for slot in inventory.slots:
    if slot.isSome and slot.get.qualifiedId == qualified:
      result += slot.get.stack

proc reduceId*(inventory: var Inventory, qualified: string, count: int) =
  ## ItemList.ReduceId: remove `count` units across the matching slots.
  var left = count
  for i in 0 ..< inventory.slots.len:
    if left <= 0:
      break
    if inventory.slots[i].isNone or
       inventory.slots[i].get.qualifiedId != qualified:
      continue
    var item = inventory.slots[i].get
    let taken = min(left, item.stack)
    item.stack -= taken
    left -= taken
    inventory.slots[i] = if item.stack <= 0: none(ItemStack) else: some(item)

proc hasTradeItem*(wallet: ShopWallet, itemId: string, count: int): bool =
  ## ShopMenu.HasTradeItem (ShopMenu.cs:1518-1533): Qi gems and golden
  ## walnuts are wallet balances, everything else comes from the bag.
  let id = qualifyTradeId(itemId)
  case id
  of "(O)858": wallet.qiGems >= count
  of "(O)73": wallet.goldenWalnuts >= count
  else: countId(wallet.inventory, id) >= count

proc consumeTradeItem*(wallet: var ShopWallet, itemId: string, count: int) =
  ## ShopMenu.ConsumeTradeItem (ShopMenu.cs:1535-1553).
  let id = qualifyTradeId(itemId)
  case id
  of "(O)858": wallet.qiGems = max(0, wallet.qiGems - count)
  of "(O)73": wallet.goldenWalnuts = max(0, wallet.goldenWalnuts - count)
  else: reduceId(wallet.inventory, id, count)

proc addBuybackItem*(buyback: var seq[BuybackEntry], item: ItemStack,
                     unitPrice, stack: int): int =
  ## ShopMenu.AddBuybackItem (ShopMenu.cs:1173-1200): fill existing matching
  ## buyback stacks first, then append new ones (each row's template has
  ## Stack 1 and the real count lives in the stock). Returns the stack added.
  result = stack
  var left = stack
  while left > 0:
    var merged = false
    for i in 0 ..< buyback.len:
      let cap = maximumStackSize(buyback[i].item)
      if buyback[i].item.sameItem(item) and buyback[i].stock < cap:
        let moved = min(left, cap - buyback[i].stock)
        buyback[i].stock += moved
        left -= moved
        merged = true
        break
    if not merged:
      var row = item
      row.stack = 1
      let moved = min(left, maximumStackSize(row))
      buyback.add BuybackEntry(item: row, price: unitPrice, stock: moved)
      left -= moved

# --- transactions -----------------------------------------------------------

proc maximumStackSize*(entry: StockEntry): int =
  ## Item.maximumStackSize of the row's template: 999 for ordinary objects,
  ## 1 for tools/equipment and tackle (Item.cs:720-751 Object.cs:5677).
  if entry.isRecipe:
    1
  else:
    maximumStackSize(entry.item)

proc affordableUnits*(entry: StockEntry, money: int64): int =
  ## How many units the player can pay for right now, capped by remaining
  ## stock and one stack's worth (vanilla clamps stockToBuy to
  ## maximumStackSize before charging).
  if entry.price <= 0:
    return min(entry.stock, entry.maximumStackSize())
  # Cap the per-click purchase at one stack like vanilla's stockToBuy clamp,
  # then shrink further for remaining stock and available gold.
  let cap = min(entry.stock, entry.maximumStackSize())
  let affordable = int(money div int64(entry.price))
  max(0, min(cap, affordable))

proc canAfford*(entry: StockEntry, money: int64): bool =
  entry.price <= 0 or money >= int64(entry.price)

type
  PurchaseOutcome* = enum
    purchaseOk             ## gold spent, item added/held, stock decremented
    purchaseNoMoney        ## not enough gold for even one unit
    purchaseInventoryFull  ## no room for the requested amount
    purchaseOutOfStock     ## stock already exhausted
    purchaseNotSellable    ## the entry resolves to an unknown item

  PurchaseResult* = object
    ## ShopMenu.tryToPurchaseItem result for the 1.6 held-item flow
    ## (ShopMenu.cs:1352-1353): the bought stack stays in the hand, so it is
    ## NOT inserted into the farmer's inventory. Recipes learn and leave the
    ## hand empty (:1370-1374).
    outcome*: PurchaseOutcome
    held*: Option[ItemStack]

proc validatePurchase(wallet: ShopWallet, entry: StockEntry,
                      units: int): PurchaseOutcome =
  ## Shared ShopMenu.tryToPurchaseItem guards (:1319-1356): visible stock, the
  ## one-stack clamp, the currency balance and any trade item
  ## (:1350, :1456). No mutation happens here.
  if units <= 0 or entry.stock <= 0:
    return purchaseOutOfStock
  if entry.isRecipe:
    # A recipe never enters the bag and only ever costs one unit.
    if units > 1:
      return purchaseOutOfStock
    if currencyAmount(wallet, entry.currency) < int64(entry.price):
      return purchaseNoMoney
    return purchaseOk
  # Vanilla guarantees the menu never submits a request larger than visible
  # stock or one stack, so an over-request is invalid input: refuse cleanly.
  if units > entry.maximumStackSize() or units > entry.stock:
    return purchaseOutOfStock
  if currencyAmount(wallet, entry.currency) < int64(entry.price) * int64(units):
    return purchaseNoMoney
  if entry.tradeItemId.len > 0 and
     not hasTradeItem(wallet, entry.tradeItemId, entry.tradeItemAmount * units):
    return purchaseNotSellable
  result = purchaseOk

proc validatePurchase(state: GameSave, entry: StockEntry,
                      units: int): PurchaseOutcome =
  validatePurchase(walletFrom(state), entry, units)

proc chargePurchase(wallet: var ShopWallet, entry: var StockEntry,
                    units: int) =
  ## chargePlayer + ConsumeTradeItem + HandleSynchedItemPurchase
  ## (:1364-1367, :1398-1401). Recipes learn Item.BaseName without touching
  ## the bag (Item.cs:598-605).
  chargeCurrency(wallet, entry.currency, entry.price * units)
  if entry.tradeItemId.len > 0:
    consumeTradeItem(wallet, entry.tradeItemId, entry.tradeItemAmount * units)
  if entry.isRecipe:
    if entry.stock != HighValueStock:
      entry.stock = max(0, entry.stock - 1)
    return
  if entry.stock != HighValueStock:
    entry.stock = max(0, entry.stock - units)

proc chargePurchase(state: var GameSave, entry: var StockEntry, units: int) =
  var wallet = walletFrom(state)
  chargePurchase(wallet, entry, units)
  applyWallet(wallet, state)
  if entry.isRecipe:
    state.farmer.knownRecipes.incl(entry.item.name)

proc purchase*(state: var GameSave, entry: var StockEntry,
               units: int): PurchaseOutcome =
  ## Legacy inventory-deposit path kept for the old console overlay until it is
  ## removed: clamp to one stack, charge price * units, add the stack to the
  ## inventory, decrement finite stock. Money/stock stay untouched when the bag
  ## cannot take the whole request. Prefer purchaseToHand for the 1.6 flow.
  result = validatePurchase(state, entry, units)
  if result != purchaseOk:
    return
  if not entry.isRecipe:
    var bundle = entry.item
    bundle.uid = 0
    bundle.stack = units
    # Probe on a copy first: inventory.add merges what fits, and a partial
    # deposit must not happen when the request is refused.
    var probe = state.farmer.inventory
    if probe.add(bundle) > 0:
      return purchaseInventoryFull
    discard state.farmer.inventory.add(bundle)
  chargePurchase(state, entry, units)
  result = purchaseOk

proc purchaseToHand*(wallet: var ShopWallet, entry: var StockEntry,
                     units: int): PurchaseResult =
  ## 1.6 shop purchase over an explicit wallet: ShopMenu.tryToPurchaseItem
  ## charges the shop currency (and trade item), then leaves
  ## `heldItem = item.GetSalableInstance(); heldItem.Stack = stockToBuy *
  ## item.Stack` in the player's hand (ShopMenu.cs:1352-1353, :1364,
  ## :1431-1458). Nothing is written to the inventory, so a full bag is not a
  ## refusal; the host later merges the stack into the hand and deposits it
  ## through collectOrDrop/InventoryMenu.
  result.outcome = validatePurchase(wallet, entry, units)
  if result.outcome != purchaseOk:
    return
  if entry.isRecipe:
    # Recipe branch (:1369-1374): LearnRecipe then heldItem = null. The caller
    # owns the recipe set because ShopWallet has no farmer.
    chargePurchase(wallet, entry, units)
    return
  var held = entry.item
  held.uid = 0
  held.stack = units * max(1, entry.item.stack)
  chargePurchase(wallet, entry, units)
  result.held = some(held)

proc purchaseToHand*(state: var GameSave, entry: var StockEntry,
                      units: int): PurchaseResult =
  ## GameSave wrapper around the wallet purchase used by the host and the
  ## older tests; it also learns recipe rows into FarmerState.
  var wallet = walletFrom(state)
  result = purchaseToHand(wallet, entry, units)
  applyWallet(wallet, state)
  if entry.isRecipe and result.outcome == purchaseOk:
    state.farmer.knownRecipes.incl(entry.item.name)

proc sellUnitPrice*(item: ItemStack): int =
  ## ShopMenu sell default: (int)(sellToStorePrice * sellPercentage) with
  ## sellPercentage 1.0 for Pierre's. Non-object stacks still follow the same
  ## half-of-sale-price rule the shipping bin uses.
  item.sellToStorePrice()

proc sellFromSlot*(state: var GameSave, slot: int,
                   units: int): int =
  ## Remove up to `units` from the selected inventory slot and refund gold.
  ## Returns the number actually sold (0 when the slot is empty or invalid).
  if slot < 0 or slot >= state.farmer.inventory.slots.len:
    return 0
  let held = state.farmer.inventory.slots[slot]
  if held.isNone:
    return 0
  var item = held.get
  let sold = max(0, min(units, item.stack))
  if sold == 0:
    return 0
  state.farmer.money += int64(sellUnitPrice(item)) * int64(sold)
  item.stack -= sold
  if item.stack <= 0:
    state.farmer.inventory.slots[slot] = none(ItemStack)
  else:
    state.farmer.inventory.slots[slot] = some(item)
  sold

# --- Club seller ------------------------------------------------------------

const
  ClubSellerPrice* = 1_000_000
    ## GameLocation.cs:12256, the flat price of the club seller's item.
  ClubSellerItemId* = "(BC)127"
    ## Statue Of Endless Fortune (Data/BigCraftables 127), granted by
    ## GameLocation.cs:12260.

proc clubSellerPurchase*(state: var GameSave, content: ContentData): bool =
  ## GameLocation.cs:12254-12266: the club seller charges 1,000,000g and hands
  ## over (BC)127. Vanilla has no single-purchase flag - the action only checks
  ## the money - so repeat purchases are allowed. Returns false when the player
  ## cannot pay or the bag cannot take the statue (vanilla would hold it up;
  ## the port refuses rather than charge for an undeliverable item).
  if state.farmer.money < int64(ClubSellerPrice):
    return false
  var item = initItemStack("BigCraftable", "127", 1)
  if content.bigCraftables.hasKey("127"):
    item.applyBigCraftableData(content.bigCraftables["127"])
  var probe = state.farmer.inventory
  if probe.add(item) > 0:
    return false
  discard state.farmer.inventory.add(item)
  state.farmer.money -= int64(ClubSellerPrice)
  true

# --- confirmation prompts ---------------------------------------------------

type
  ShopConfirmKind* = enum
    ## Pending Yes/No tile action. Vanilla asks before spending in each of
    ## these places; the port keeps the answer on the host session so a cancel
    ## never charges.
    sckNone
    sckSubmerge       ## Submarine.cs:105, :119-134
    sckAscend         ## Submarine.cs:109-116
    sckPainter        ## BeachNightMarket.cs:101, :140-150
    sckWarper         ## BeachNightMarket.cs:137-148
    sckGiftGiver      ## BeachNightMarket.cs:75-82, :181-184
    sckClubSeller     ## GameLocation.cs:9969-9975, :12254-12266

# --- limited stock ledger ---------------------------------------------------

type
  ShopStockLedger* = object
    ## Runtime mirror of FarmerTeam.synchronizedShopStock
    ## (SynchronizedShopStock.cs:16-90). Limited rows keep their remaining
    ## count while the player closes and reopens the menu; FarmerTeam.NewDay
    ## clears it (FarmerTeam.cs:1532), so the ledger carries its day key.
    dayKey*: int
    remaining*: Table[string, int]

proc limitedStockKey(shopId, playerKey: string, entry: StockEntry): string =
  ## GetQualifiedSyncedKey (SynchronizedShopStock.cs:41-49). An empty limit
  ## field means the enum default, LimitedStockMode.Global
  ## (ItemStockInformation.cs:46).
  case entry.availableStockLimit.toLowerAscii
  of "none": ""
  of "player": shopId & "/" & playerKey & "/" & entry.entryId
  else: shopId & "/Global/" & entry.entryId

proc resetShopStockLedger*(ledger: var ShopStockLedger, dayKey: int) =
  ## FarmerTeam.NewDay clears the synchronized stock every morning
  ## (FarmerTeam.cs:1532).
  if ledger.dayKey != dayKey:
    ledger.dayKey = dayKey
    ledger.remaining.clear()

proc applyShopStockLedger*(entries: var seq[StockEntry], ledger: ShopStockLedger,
                           shopId, playerKey: string) =
  ## UpdateLocalStockWithSyncedQuanitities (SynchronizedShopStock.cs:51-90):
  ## override each limited row with the stored remainder and drop rows whose
  ## remainder is zero.
  var kept: seq[StockEntry] = @[]
  for entry in entries.mitems:
    let key = limitedStockKey(shopId, playerKey, entry)
    if key.len > 0 and ledger.remaining.hasKey(key):
      let left = ledger.remaining[key]
      if left <= 0:
        continue
      if entry.stock != HighValueStock:
        entry.stock = min(entry.stock, left)
    kept.add entry
  entries = kept

proc recordShopStockPurchase*(ledger: var ShopStockLedger,
                              shopId, playerKey: string, entry: StockEntry) =
  ## OnItemPurchased (SynchronizedShopStock.cs:29-39): store the row's
  ## remaining count after the purchase. Unlimited and unpinned rows are
  ## ignored, exactly like Stock == int.MaxValue or mode None.
  let key = limitedStockKey(shopId, playerKey, entry)
  if key.len == 0 or entry.stock == HighValueStock:
    return
  ledger.remaining[key] = entry.stock
