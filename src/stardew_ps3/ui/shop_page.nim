## Pure state and rules for the 1.6 shop page (ShopMenu). No PS3 ABI, no
## renderer types, no world globals: the console host owns `GameSave`, slot
## indices and textures, and only asks this module what a pad edge means.
##
## Reference: Catadora B's ShopMenu 1.6.15 notes (the decompiled `Menus/`
## folder is not in this container, so the layout/interaction claims are
## attributed rather than re-verified here). The purchase arithmetic reuses
## `sim/shop` so money, stock and stack limits stay single-sourced.
##
## Deliberate differences from the old overlay in ps3_main:
## - no quantity selector: Cross buys `modifier` units, clamped by stock,
##   money, stack size and free inventory space;
## - no buy/sell pane: the 12x3 backpack is always visible, so L1/R1 are free
##   for the x5/x25 modifiers;
## - buyback rows join the stock list, so there is no separate focus region.

import std/options
import ../sim/[items, shop]
import ./layout

type
  ShopFocus* = enum
    sfStock        ## stock list, including appended buyback rows
    sfInventory    ## the 12x3 backpack grid

  ShopModifier* = enum
    smOne = 1
    smFive = 5
    smTwentyFive = 25
    smAll = 999

  BuybackEntry* = object
    ## A sold stack that reappears as a stock row. Price and stack semantics are
    ## still open with Catadora B (docs/SHOPMENU_PLAN.md §7); the module stores
    ## what the host gives it and never re-derives the price.
    item*: ItemStack
    price*: int

  ShopPageState* = object
    focus*: ShopFocus
    stockCursor*: int
    stockScroll*: int
    inventoryCursor*: int
    held*: Option[ItemStack]
    buyback*: seq[BuybackEntry]
    rowScale*: seq[float32]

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
    siClose        ## only when the hand is empty
    siRefused      ## action had no valid target (empty slot, no money, full bag)

  ShopIntent* = object
    kind*: ShopIntentKind
    units*: int
    slot*: int

  ShopContext* = object
    ## Everything the rules need about the outside world for one tick.
    stockLen*: int          ## purchasable rows, excluding buyback
    inventorySlots*: int
    money*: int64
    modifier*: ShopModifier
    focusedEntry*: Option[StockEntry]
    buySpace*: int          ## inventorySpaceFor(inv, focused item); recipes pass 0
    focusedStack*: int      ## units in the focused backpack slot (0 = empty)

const
  BuybackCap* = 12          ## provisional; vanilla cap to confirm
  RowGrowStep* = 0.03'f32   ## observed hover growth per frame (to confirm)
  RowMaxScale* = 1.1'f32
  RowMinScale* = 1.0'f32

proc modifierFor*(l1, r1: bool): ShopModifier =
  ## L1 alone 5x, R1 alone 25x, both 999x (Shift / Shift+Ctrl / Shift+Ctrl+1).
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

proc sellableUnits*(inventory: Inventory, slot: int): int =
  ## Units a Cross press would sell from `slot` (whole stack), 0 for empty.
  if slot < 0 or slot >= inventory.slots.len: return 0
  if inventory.slots[slot].isNone: return 0
  inventory.slots[slot].get.stack

proc focusedIsBuyback*(state: ShopPageState, stockLen: int): bool =
  state.stockCursor >= stockLen

proc combinedStockLen*(stockLen, buybackLen: int): int =
  max(0, stockLen) + max(0, buybackLen)

proc buybackIndex*(state: ShopPageState, stockLen: int): int =
  ## Index into `state.buyback` for the focused row, or -1 for a shop row.
  let idx = state.stockCursor - stockLen
  if idx >= 0 and idx < state.buyback.len: idx else: -1

proc clampStock*(state: var ShopPageState, stockLen, buybackLen: int) =
  let total = combinedStockLen(stockLen, buybackLen)
  state.stockCursor =
    if total <= 0: 0
    else: max(0, min(state.stockCursor, total - 1))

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
  let total = combinedStockLen(ctx.stockLen, state.buyback.len)
  clampStock(state, ctx.stockLen, state.buyback.len)
  clampInventory(state, ctx.inventorySlots)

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
    if input.confirm:
      if state.held.isSome:
        result.kind = siCollectOrDrop
        result.slot = state.inventoryCursor
        return
      if ctx.focusedEntry.isNone:
        return ShopIntent(kind: siRefused, slot: state.stockCursor)
      let entry = ctx.focusedEntry.get
      let qty = buyQuantity(entry, ctx.money, ctx.buySpace, ctx.modifier)
      # tick stays free of a mutable bag copy: the host supplies the free space
      # for the focused item and applies the purchase through sim/shop.
      if qty <= 0:
        return ShopIntent(kind: siRefused, slot: state.stockCursor)
      return ShopIntent(kind: siBuy, units: qty, slot: state.stockCursor)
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
  if input.confirm:
    if state.held.isSome:
      return ShopIntent(kind: siCollectOrDrop, slot: state.inventoryCursor)
    if ctx.inventorySlots <= 0 or ctx.focusedStack <= 0:
      return ShopIntent(kind: siRefused, slot: state.inventoryCursor)
    return ShopIntent(kind: siSellAll, slot: state.inventoryCursor)
  if input.secondary:
    if ctx.focusedStack <= 0:
      return ShopIntent(kind: siRefused, slot: state.inventoryCursor)
    return ShopIntent(kind: siSellOne, slot: state.inventoryCursor)

proc recordSale*(state: var ShopPageState, item: ItemStack, price: int,
                 cap = BuybackCap) =
  ## Appends a sold stack as a buyback row. Newest rows go last so the shop
  ## list keeps its data order and the player can page down to what just sold.
  state.buyback.add BuybackEntry(item: item, price: price)
  while cap > 0 and state.buyback.len > cap:
    state.buyback.delete(0)

proc consumeBuyback*(state: var ShopPageState, index: int): Option[BuybackEntry] =
  ## Removes and returns a buyback row once the host has bought it back.
  if index < 0 or index >= state.buyback.len: return none(BuybackEntry)
  result = some(state.buyback[index])
  state.buyback.delete(index)

proc holdFromSlot*(state: var ShopPageState, inventory: var Inventory,
                   slot: int): bool =
  ## Picks up a stack into the held state (future drag support). Returns false
  ## for an empty/invalid slot or when something is already held.
  if state.held.isSome: return false
  if slot < 0 or slot >= inventory.slots.len: return false
  if inventory.slots[slot].isNone: return false
  state.held = inventory.slots[slot]
  inventory.slots[slot] = none(ItemStack)
  true

proc collectOrDrop*(state: var ShopPageState, inventory: var Inventory): bool =
  ## Circle with a held stack: put it back. Only clears the hand when the whole
  ## stack fits, so a full bag keeps the item visible instead of deleting it.
  if state.held.isNone: return false
  let item = state.held.get
  if inventory.add(item) > 0: return false
  state.held = none(ItemStack)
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
