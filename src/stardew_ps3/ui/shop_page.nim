## Pure state and rules for the 1.6 shop page (ShopMenu). No PS3 ABI, no
## renderer types, no world globals: the console host owns `GameSave`, slot
## indices and textures, and only asks this module what a pad edge means.
##
## Reference: Catadora B's ShopMenu 1.6.15 notes (the decompiled `Menus/`
## folder is not in this container, so the layout/interaction claims are
## attributed rather than re-verified here). The purchase arithmetic reuses
## `sim/shop` so money, stock and stack limits stay single-sourced.
##
## Scope: gold, currencies, trade items, buyback rows and the held stack. The
## session (ui/shop_session) resolves the active currency and owns the buyback
## list; this page only navigates them and returns intents.
##
## Held stack, per Catadora B (ShopMenu.cs:1352-1353): the only way to hold an
## item in the shop is buying one. There is no drag-from-backpack pickup, and
## selling requires an empty hand (:1024). `holdFromPurchase` models that
## origin; `collectOrDrop` is the Circle/menuButton exit (ShopMenu.cs:967-978).
##
## Selling truncates per unit before multiplying (ShopMenu.cs:1035-1036), which
## is what `sellTotal` pins on top of sim/shop.sellUnitPrice.
##
## Deliberate differences from the old overlay in ps3_main:
## - no quantity selector: Cross buys `modifier` units, clamped by stock,
##   money, stack size and free inventory space;
## - no buy/sell pane: the 12x3 backpack is always visible, so L1/R1 are free
##   for the x5/x25 modifiers;
## - the modifier is a pure parameter. L1=5x and R1=25x are approved; the
##   L1+R1=x999 combo needs l1_held/r1_held exposed by the console ABI and is
##   resolved by the host hook, not here.

import std/options
import ../sim/[items, shop]
import ./layout

type
  ShopFocus* = enum
    sfStock        ## purchasable stock rows
    sfInventory    ## the 12x3 backpack grid

  ShopModifier* = enum
    smOne = 1
    smFive = 5
    smTwentyFive = 25
    smAll = 999

  ShopPageState* = object
    focus*: ShopFocus
    stockCursor*: int
    stockScroll*: int
    inventoryCursor*: int
    held*: Option[ItemStack]
    rowScale*: seq[float32]
    ## ShopMenu.safetyTimer (:264, 250 ms) in fixed 60 Hz ticks. Clicks are
    ## ignored while it runs, so the same Cross press that opened the menu
    ## cannot also buy the first row.
    safetyTimer*: int

  ShopPageInput* = object
    ## Press edges for one fixed tick, derived by the host from the pad.
    up*, down*, left*, right*: bool
    confirm*, secondary*, back*: bool

  ShopIntentKind* = enum
    siNone
    siChanged      ## focus/cursor moved; the host may play a cue
    siBuy          ## buy `units` of the focused stock row (`slot`)
    siSellAll      ## sell the whole stack in inventory `slot`
    siSellOne      ## sell one unit from inventory `slot`
    siCollectOrDrop ## put the held stack into inventory `slot`
    siDiscardHeld  ## Square on the stock pane with a held stack: delete it
    siClose        ## only when the hand is empty
    siRefused      ## action had no valid target (empty slot, no money, full bag)

  ShopIntent* = object
    kind*: ShopIntentKind
    units*: int
    slot*: int

  ShopContext* = object
    ## Everything the rules need about the outside world for one tick.
    stockLen*: int          ## purchasable rows, including buyback rows
    buybackLen*: int        ## trailing rows that are buyback entries
    inventorySlots*: int
    money*: int64           ## the active shop currency, already resolved
    modifier*: ShopModifier
    focusedEntry*: Option[StockEntry]
    buySpace*: int          ## inventorySpaceFor(inv, focused item); recipes pass 0
    focusedStack*: int      ## units in the focused backpack slot (0 = empty)

const
  RowGrowStep* = 0.03'f32   ## observed hover growth per frame (to confirm)
  RowMaxScale* = 1.1'f32
  RowMinScale* = 1.0'f32
  ## ShopMenu.safetyTimer starts at 250 ms (:264); the fixed step is 1/60 s.
  SafetyTimerTicks* = 15

proc modifierFor*(l1, r1: bool): ShopModifier =
  ## L1 alone 5x, R1 alone 25x, both 999x (Shift / Shift+Ctrl / Shift+Ctrl+1).
  ## Convenience for the host hook once the ABI exposes held states; the page
  ## itself only ever sees a `ShopModifier`, so the 4a-1 tests pin the pure
  ## mapping without depending on pad plumbing.
  if l1 and r1: smAll
  elif r1: smTwentyFive
  elif l1: smFive
  else: smOne

proc inventorySpaceFor*(inventory: Inventory, item: ItemStack): int =
  ## Units of `item` that still fit: matching stacks with room first, then one
  ## full stack per empty slot. Recipes never call this.
  for slot in inventory.slots:
    if slot.isNone:
      result += MaxItemStack
    elif slot.get.sameItem(item) and slot.get.stack < MaxItemStack:
      result += MaxItemStack - slot.get.stack

proc buyQuantity*(entry: StockEntry, money: int64, space: int,
                  modifier: ShopModifier): int =
  ## Units a Cross press should buy given the free inventory space for the
  ## item. This is the core clamp; the Inventory overload below computes the
  ## space for callers that have the bag at hand.
  ## Mirrors vanilla's clamp order (stock, one stack, money) and additionally
  ## clamps by free space, because sim/shop.purchase refuses the whole request
  ## when the bag cannot take it. Returns 0 when nothing can be bought, so the
  ## host can refuse with a notice instead of charging or mutating stock.
  if entry.stock <= 0:
    return 0
  if entry.isRecipe:
    # purchase() only accepts one unit for a recipe and it never enters the bag.
    if money < int64(entry.price): return 0
    return 1
  let stackCap = entry.maximumStackSize()
  let stockCap =
    if entry.stock == HighValueStock: stackCap
    else: entry.stock
  let afford =
    if entry.price <= 0: stackCap
    else: int(money div int64(entry.price))
  let wanted = min(modifier.ord, min(stackCap, min(stockCap, afford)))
  max(0, min(wanted, max(0, space)))

proc buyQuantity*(entry: StockEntry, money: int64, inventory: Inventory,
                  modifier: ShopModifier): int =
  ## Convenience overload for callers that already hold the bag.
  if entry.isRecipe:
    # A recipe never consumes bag space; the core path handles money/stock.
    return buyQuantity(entry, money, MaxItemStack, modifier)
  buyQuantity(entry, money, inventorySpaceFor(inventory, entry.item), modifier)

proc heldRoomFor*(entry: StockEntry, held: Option[ItemStack]): int =
  ## How many units of `entry` still fit in the hand before charging. Vanilla
  ## clamps stockToBuy by (held.maximumStackSize - held.Stack) / item.Stack
  ## before charging (ShopMenu.cs:1431-1452), so a purchase never overflows the
  ## held stack and gets dumped afterwards. An empty hand takes a full stack; a
  ## different item in hand takes nothing.
  if entry.isRecipe:
    return 1 # recipes never reach the hand; the host ignores held
  let perUnit = max(1, entry.item.stack)
  if held.isNone:
    return entry.maximumStackSize() div perUnit
  if not sameItem(held.get, entry.item):
    return 0
  max(0, (entry.maximumStackSize() - held.get.stack) div perUnit)

proc buyQuantityHeld*(entry: StockEntry, money: int64,
                      modifier: ShopModifier,
                      held: Option[ItemStack]): int =
  ## Same clamp as buyQuantity, but by held-stack room instead of backpack
  ## space: the 1.6 flow puts the purchase in the hand, so a full bag is not a
  ## refusal (ShopMenu.cs:1352-1353). Recipes only need money/stock.
  if entry.stock <= 0:
    return 0
  if entry.isRecipe:
    return buyQuantity(entry, money, MaxItemStack, modifier)
  let perUnit = max(1, entry.item.stack)
  let stackCap = entry.maximumStackSize() div perUnit
  let stockCap =
    if entry.stock == HighValueStock: stackCap
    else: entry.stock
  let afford =
    if entry.price <= 0: stackCap
    else: int(money div int64(entry.price))
  let room = heldRoomFor(entry, held)
  let wanted = min(modifier.ord, min(stackCap, min(stockCap, afford)))
  max(0, min(wanted, room))

proc sellableUnits*(inventory: Inventory, slot: int): int =
  ## Units a Cross press would sell from `slot` (whole stack), 0 for empty.
  if slot < 0 or slot >= inventory.slots.len: return 0
  if inventory.slots[slot].isNone: return 0
  inventory.slots[slot].get.stack

proc clampStock*(state: var ShopPageState, stockLen: int) =
  state.stockCursor =
    if stockLen <= 0: 0
    else: max(0, min(state.stockCursor, stockLen - 1))

proc clampInventory*(state: var ShopPageState, inventorySlots: int) =
  state.inventoryCursor =
    if inventorySlots <= 0: 0
    else: max(0, min(state.inventoryCursor, inventorySlots - 1))

proc gridRows*(inventorySlots: int): int =
  ## Row count for the 12-column backpack grid.
  if inventorySlots <= 0: 0
  else: (inventorySlots + layout.InventoryColumns - 1) div layout.InventoryColumns

proc moveInventoryCursor*(state: var ShopPageState, inventorySlots: int,
                          dCol, dRow: int): bool =
  ## Grid move with horizontal wrap and vertical clamp, like the GameMenu page.
  if inventorySlots <= 0: return false
  let cols = layout.InventoryColumns
  let rows = gridRows(inventorySlots)
  var col = state.inventoryCursor mod cols
  var row = state.inventoryCursor div cols
  col = ((col + dCol) mod cols + cols) mod cols
  row = max(0, min(row + dRow, max(0, rows - 1)))
  let target = min(row * cols + col, inventorySlots - 1)
  if target == state.inventoryCursor: return false
  state.inventoryCursor = target
  true

proc keepStockVisible*(state: var ShopPageState, visibleRows: int) =
  ## Keeps the focused row inside the four-row window.
  if visibleRows <= 0:
    state.stockScroll = 0
    return
  if state.stockScroll > state.stockCursor:
    state.stockScroll = state.stockCursor
  if state.stockScroll + visibleRows <= state.stockCursor:
    state.stockScroll = state.stockCursor - visibleRows + 1
  state.stockScroll = max(0, state.stockScroll)

proc tickShopPage*(state: var ShopPageState, input: ShopPageInput,
                   ctx: ShopContext, visibleRows = 4): ShopIntent =
  ## One fixed-step sample. Navigation mutates `state`; item/stock/money changes
  ## are returned as an intent for the host to apply through sim/shop. Back is
  ## checked first: with a held stack it becomes CollectOrDrop, never a close.
  result = ShopIntent(kind: siNone, slot: -1)
  let total = max(0, ctx.stockLen)
  clampStock(state, ctx.stockLen)
  clampInventory(state, ctx.inventorySlots)

  # ShopMenu.safetyTimer (:264, :1022): clicks are ignored for the first
  # 250 ms after the menu opens. Navigation and Back still work.
  var pressed = input
  if state.safetyTimer > 0:
    dec state.safetyTimer
    pressed.confirm = false
    pressed.secondary = false

  if input.back:
    if state.held.isSome:
      result.kind = siCollectOrDrop
      result.slot = state.inventoryCursor
    else:
      result.kind = siClose
    return

  if state.focus == sfStock:
    if input.up:
      if state.stockCursor > 0:
        dec state.stockCursor
        keepStockVisible(state, visibleRows)
        return ShopIntent(kind: siChanged, slot: -1)
      return ShopIntent(kind: siNone, slot: -1)
    if input.down:
      if state.stockCursor + 1 < total:
        inc state.stockCursor
        keepStockVisible(state, visibleRows)
        return ShopIntent(kind: siChanged, slot: -1)
      # Down past the last shop row enters the backpack (pad focus rule).
      if ctx.inventorySlots > 0:
        state.focus = sfInventory
        state.inventoryCursor = 0
        return ShopIntent(kind: siChanged, slot: -1)
      return ShopIntent(kind: siNone, slot: -1)
    if pressed.confirm:
      if ctx.focusedEntry.isNone:
        return ShopIntent(kind: siRefused, slot: state.stockCursor)
      let entry = ctx.focusedEntry.get
      # The 1.6 purchase lands in the hand, so the clamp is hand room, never
      # backpack space (ShopMenu.cs:1352-1353, :1431-1458).
      let qty = buyQuantityHeld(entry, ctx.money, ctx.modifier, state.held)
      if qty <= 0:
        return ShopIntent(kind: siRefused, slot: state.stockCursor)
      return ShopIntent(kind: siBuy, units: qty, slot: state.stockCursor)
    if pressed.secondary and state.held.isSome:
      # Square on the stock pane has no other meaning; it is the trash can
      # escape for a held stack that the bag cannot take.
      return ShopIntent(kind: siDiscardHeld, slot: -1)
    return result

  # sfInventory
  if input.up:
    let row = state.inventoryCursor div layout.InventoryColumns
    if row == 0:
      state.focus = sfStock
      state.stockCursor = max(0, total - 1)
      keepStockVisible(state, visibleRows)
      return ShopIntent(kind: siChanged, slot: -1)
    if moveInventoryCursor(state, ctx.inventorySlots, 0, -1):
      return ShopIntent(kind: siChanged, slot: -1)
    return ShopIntent(kind: siNone, slot: -1)
  if input.down:
    if moveInventoryCursor(state, ctx.inventorySlots, 0, 1):
      return ShopIntent(kind: siChanged, slot: -1)
    return ShopIntent(kind: siNone, slot: -1)
  if input.left:
    return ShopIntent(kind: (if moveInventoryCursor(state, ctx.inventorySlots,
                                                    -1, 0): siChanged
                             else: siNone), slot: -1)
  if input.right:
    return ShopIntent(kind: (if moveInventoryCursor(state, ctx.inventorySlots,
                                                    1, 0): siChanged
                             else: siNone), slot: -1)
  if pressed.confirm:
    if state.held.isSome:
      return ShopIntent(kind: siCollectOrDrop, slot: state.inventoryCursor)
    if ctx.inventorySlots <= 0 or ctx.focusedStack <= 0:
      return ShopIntent(kind: siRefused, slot: state.inventoryCursor)
    return ShopIntent(kind: siSellAll, slot: state.inventoryCursor)
  if pressed.secondary:
    if ctx.focusedStack <= 0:
      return ShopIntent(kind: siRefused, slot: state.inventoryCursor)
    return ShopIntent(kind: siSellOne, slot: state.inventoryCursor)

proc sellTotal*(item: ItemStack, units: int): int =
  ## Gold a sale pays for `units`. Vanilla truncates the unit price before
  ## multiplying (ShopMenu.cs:1035-1036), so this is unit * units, not the
  ## truncation of a total.
  if units <= 0: return 0
  sellUnitPrice(item) * units

proc holdFromPurchase*(state: var ShopPageState, item: ItemStack): bool =
  ## Puts a just-purchased stack in the hand (ShopMenu.cs:1352-1353). There is
  ## no pickup from the backpack: vanilla only creates heldItem on purchase.
  ## Refuses when the hand is already full or the stack is empty, so a second
  ## purchase of the same item has to merge through the host first
  ## (ShopMenu.cs:1431-1458).
  if state.held.isSome or item.stack <= 0: return false
  state.held = some(item)
  true

proc mergeHeld*(state: var ShopPageState, item: ItemStack): Option[ItemStack] =
  ## Puts a purchased stack in the hand, merging into the held stack when the
  ## item matches (ShopMenu.cs:1431-1458). Returns the leftover that did not
  ## fit, so the host can deposit or refuse it; None means the hand absorbed
  ## everything. A different held item is never replaced.
  if item.stack <= 0:
    return none(ItemStack)
  if state.held.isNone:
    if item.stack <= MaxItemStack:
      state.held = some(item)
      return none(ItemStack)
    var held = item
    held.stack = MaxItemStack
    state.held = some(held)
    var rest = item
    rest.stack = item.stack - MaxItemStack
    return some(rest)
  var held = state.held.get
  if not sameItem(held, item):
    return some(item)
  let moved = min(MaxItemStack - held.stack, item.stack)
  held.stack += moved
  state.held = some(held)
  if moved < item.stack:
    var rest = item
    rest.stack = item.stack - moved
    return some(rest)
  none(ItemStack)

proc collectOrDrop*(state: var ShopPageState, inventory: var Inventory): bool =
  ## Circle with a held stack: put it back. Only clears the hand when the whole
  ## stack fits, so a full bag keeps the item visible instead of deleting it.
  if state.held.isNone: return false
  let item = state.held.get
  if inventory.add(item) > 0: return false
  state.held = none(ItemStack)
  true

proc collectOrDrop*(state: var ShopPageState, inventory: var Inventory,
                    slot: int): bool =
  ## Circle over a focused backpack slot. InventoryMenu.leftClick with a held
  ## item places, merges or swaps into that slot before falling back to any
  ## free space, which is what lets a full bag be rearranged instead of
  ## dead-locking the menu. Returns true when something changed; the hand may
  ## still hold the swapped-out item.
  if state.held.isNone:
    return false
  if slot < 0 or slot >= inventory.slots.len:
    return collectOrDrop(state, inventory)
  var item = state.held.get
  if inventory.slots[slot].isNone:
    inventory.slots[slot] = some(item)
    state.held = none(ItemStack)
    return true
  var target = inventory.slots[slot].get
  if target.sameItem(item) and target.stack < MaxItemStack:
    let moved = min(MaxItemStack - target.stack, item.stack)
    target.stack += moved
    inventory.slots[slot] = some(target)
    item.stack -= moved
    state.held = if item.stack <= 0: none(ItemStack) else: some(item)
    return true
  # Different item: swap the whole stacks.
  inventory.slots[slot] = some(item)
  state.held = some(target)
  true

proc tickRowAnimation*(state: var ShopPageState, rowCount, focusedRow: int) =
  ## Advances the per-row hover scale one fixed tick toward 1.1 (focused) or 1.0.
  ## The 0.03 step is the observed per-frame growth; the final formula is still
  ## open with Catadora B, so the value never jumps and never depends on Hz.
  if rowCount <= 0:
    state.rowScale.setLen(0)
    return
  if state.rowScale.len != rowCount:
    state.rowScale = newSeq[float32](rowCount)
    for i in 0 ..< rowCount:
      state.rowScale[i] = RowMinScale
  for i in 0 ..< rowCount:
    let target = if i == focusedRow: RowMaxScale else: RowMinScale
    if state.rowScale[i] < target:
      state.rowScale[i] = min(target, state.rowScale[i] + RowGrowStep)
    elif state.rowScale[i] > target:
      state.rowScale[i] = max(target, state.rowScale[i] - RowGrowStep)
