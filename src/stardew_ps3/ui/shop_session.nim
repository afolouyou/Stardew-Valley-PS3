## Host-side shop session shared by the Linux and PS3 entries.
##
## The pure page rules live in ui/shop_page; this module owns the state a host
## keeps between frames (open flag, resolved stock, the page state) and applies
## the page's intents through sim/shop. Both hosts drive it, so the two shop
## screens cannot drift apart again.

import std/[options, sets, strutils, tables]

import ../content/data
import ../sim/[shop, world]
import ./[layout, shop_page]

type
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
    for line in owner.dialogues:
      if line.text.len == 0 or line.text.startsWith("[LocalizedText"):
        continue
      session.welcome.add line.text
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
                      input: ShopPageInput, modifier: ShopModifier): string =
  ## One shop tick: the pure page turns the input into an intent and the host
  ## applies it through sim/shop. Returns a short log line for the gate.
  let intent = tickShopPage(session.page, input,
                            session.shopContext(world, modifier))
  case intent.kind
  of siBuy:
    if intent.slot >= 0 and intent.slot < session.entries.len:
      let outcome = purchase(world.state, session.entries[intent.slot],
                             intent.units)
      result = "buy " & $intent.units & "x " &
        session.entries[intent.slot].item.name & " -> " & $outcome
    else:
      result = "buy refused"
  of siSellAll, siSellOne:
    var units = 1
    if intent.kind == siSellAll and intent.slot >= 0 and
       intent.slot < world.state.farmer.inventory.slots.len:
      let slot = world.state.farmer.inventory.slots[intent.slot]
      if slot.isSome:
        units = slot.get.stack
    let sold = sellFromSlot(world.state, intent.slot, units)
    result = "sell " & $sold
  of siCollectOrDrop:
    discard collectOrDrop(session.page, world.state.farmer.inventory)
    result = "collect"
  of siClose:
    session.open = false
    result = "close"
  of siChanged:
    result = "move"
  of siRefused:
    result = "refused"
  of siNone:
    discard
