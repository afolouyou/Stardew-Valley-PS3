## Host-side shop session shared by the Linux and PS3 entries.
##
## The pure page rules live in ui/shop_page; this module owns the state a host
## keeps between frames (open flag, resolved stock, the page state) and applies
## the page's intents through sim/shop. Both hosts drive it, so the two shop
## screens cannot drift apart again.

import std/[options, sets, strutils, tables]

import ../content/data
import ../sim/[shop, world]
import ../render/menu_layout   # ShopVisibleRows: the stock window height
import ./[layout, shop_page]

type
  ShopEventKind* = enum
    seNone
    seMoved
    seBought
    seSold
    seCollected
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
    note*: string              ## one-line log for the gate

  ShopSession* = object
    open*: bool
    shopId*: string
    entries*: seq[StockEntry]
    page*: ShopPageState
    ownerName*: string       ## first open owner's Name ("Pierre")
    welcome*: seq[string]    ## displayable Owners[].Dialogues lines

proc openShopSession*(session: var ShopSession, shopId: string,
                      world: FarmWorld, content: ContentData): bool =
  ## Resolve stock for the date and knowledge, then start at the top of the
  ## list. False (and no visible menu) when the id is unknown or empty.
  if shopId.len == 0 or not content.shops.hasKey(shopId):
    return false
  var env = defaultConditionEnv(world.state.date)
  for recipe in world.state.farmer.knownRecipes:
    env.knownRecipes[recipe] = true
  session.entries = resolveShopStock(shopId, content, env)
  if session.entries.len == 0:
    return false
  session.open = true
  session.shopId = shopId
  session.page = ShopPageState()
  # Welcome header: the first owner that is not the "Closed" placeholder.
  # Dialogue lines are kept only when they are plain text; the dump carries
  # [LocalizedText ...] tokens for most of them and no Strings table is
  # extracted, so a token would render as garbage (same rule as crafting).
  session.ownerName = ""
  session.welcome = @[]
  for owner in content.shops[shopId].owners:
    if owner.id.len == 0 or owner.id == "Closed":
      continue
    session.ownerName = if owner.name.len > 0: owner.name else: owner.id
    # Vanilla takes the FIRST dialogue whose GameStateQuery condition passes
    # and stops (ShopMenu.cs:760-777, SetUpShopOwner). Showing every day's line
    # at once was wrong: Pierre has eight, one per weekday.
    let env = defaultConditionEnv(world.state.date)
    for line in owner.dialogues:
      if not checkConditions(env, line.condition):
        continue
      # Resolve [LocalizedText ...] through the dumped string table when it
      # exists; an unresolved token is skipped like before.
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
    break
  true

proc closeShopSession*(session: var ShopSession) =
  session.open = false
  session.shopId = ""
  session.entries = @[]
  session.page = ShopPageState()

proc shopContext*(session: ShopSession, world: FarmWorld,
                  modifier: ShopModifier): ShopContext =
  let inventory = world.state.farmer.inventory
  result = ShopContext(stockLen: session.entries.len,
                       inventorySlots: inventory.slots.len,
                       money: world.state.farmer.money,
                       modifier: modifier)
  if session.page.stockCursor >= 0 and
     session.page.stockCursor < session.entries.len:
    let entry = session.entries[session.page.stockCursor]
    result.focusedEntry = some(entry)
    result.buySpace = inventorySpaceFor(inventory, entry.item)
  if session.page.inventoryCursor >= 0 and
     session.page.inventoryCursor < inventory.slots.len:
    let slot = inventory.slots[session.page.inventoryCursor]
    if slot.isSome:
      result.focusedStack = slot.get.stack

proc tickShopSession*(session: var ShopSession, world: FarmWorld,
                      input: ShopPageInput, modifier: ShopModifier): ShopEvent =
  ## One shop tick: the pure page turns the input into an intent and the host
  ## applies it through sim/shop. Returns the event the host reacts to.
  let intent = tickShopPage(session.page, input,
                            session.shopContext(world, modifier))
  case intent.kind
  of siBuy:
    if intent.slot >= 0 and intent.slot < session.entries.len:
      let entry = session.entries[intent.slot]
      result.kind = seBought
      result.units = intent.units
      result.itemName = entry.item.name
      result.isRecipe = entry.isRecipe
      result.outcome = purchase(world.state, session.entries[intent.slot],
                                intent.units)
      if result.outcome != purchaseOk:
        result.kind = seRefused
      result.note = "buy " & $intent.units & "x " & entry.item.name &
        " -> " & $result.outcome
    else:
      result.kind = seRefused
      result.note = "buy refused"
  of siSellAll, siSellOne:
    var units = 1
    if intent.kind == siSellAll and intent.slot >= 0 and
       intent.slot < world.state.farmer.inventory.slots.len:
      let slot = world.state.farmer.inventory.slots[intent.slot]
      if slot.isSome:
        units = slot.get.stack
    let sold = sellFromSlot(world.state, intent.slot, units)
    result.kind = if sold > 0: seSold else: seRefused
    result.units = sold
    result.note = "sell " & $sold
  of siCollectOrDrop:
    discard collectOrDrop(session.page, world.state.farmer.inventory)
    result.kind = seCollected
    result.note = "collect"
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
  # Row pop/decay animation: rows ease toward the focused one while the
  # cursor moves. The pure helper lives in shop_page; the session owns the
  # per-frame call so both hosts animate identically.
  let visible = min(ShopVisibleRows,
                    max(0, session.entries.len - session.page.stockScroll))
  tickRowAnimation(session.page, visible,
                   if session.page.focus == sfStock:
                     session.page.stockCursor - session.page.stockScroll
                   else: -1)
