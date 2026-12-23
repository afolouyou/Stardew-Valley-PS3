## Pure presentation state for the overnight shipping summary. The simulation
## has already sold the bin and credited the money in beginNextDay
## (Game1.cs:8050-8078); this module only models the informational ShippingMenu
## overlay (Game1.cs:9112-9122), its rows and pagination. No PS3 ABI, no save
## mutation and no money math.

import ../sim/shipping
import ./hud

const
  ## ShippingMenu.cs:248-290 groups the sold items in this order.
  ShippingCategoryLabels* = ["Farming", "Foraging", "Fishing", "Mining",
                             "Other"]

type
  ShippingRowKind* = enum
    shippingItemRow
    shippingCategoryRow
    shippingTotalRow

  ShippingRow* = object
    kind*: ShippingRowKind
    label*: string
    itemId*: string     ## item rows only: icon source
    count*: int
    value*: int

  ShippingSummaryState* = object
    open*: bool
    page*: int

proc shippingCanOpen*(summary: ShippingSummary): bool =
  ## Vanilla only pushes the menu when the shipped list is non-empty
  ## (Game1.cs:9112-9122).
  summary.lines.len > 0

proc openShippingSummary*(state: var ShippingSummaryState,
                          summary: ShippingSummary): bool =
  ## Open on page 0 only when there is something to report. An empty summary
  ## leaves the modal closed and resets the cursor.
  state = ShippingSummaryState()
  if not summary.shippingCanOpen:
    return false
  state.open = true
  true

proc closeShippingSummary*(state: var ShippingSummaryState) =
  state = ShippingSummaryState()

proc shippingCloseRequested*(confirm, cancel: bool): bool =
  ## Cross or Circle both dismiss the informational overlay. The caller clears
  ## the runtime summary afterwards; no money changes here.
  confirm or cancel

proc formatMoney*(value: int): string =
  ## Reuse the HUD MoneyDial digit policy (skip leading zeros, always keep the
  ## final digit) so the summary reads like the clock/money display.
  for digit in moneyDigits(value):
    result.add char(ord('0') + digit.digit)

proc shippingRows*(summary: ShippingSummary): seq[ShippingRow] =
  ## Item lines in shipped order, then non-zero category totals in vanilla
  ## order, then the grand total (ShippingMenu.cs:248-290).
  for line in summary.lines:
    result.add ShippingRow(kind: shippingItemRow, label: line.name,
                           itemId: line.itemId,
                           count: line.count, value: line.total)
  for category in 0 ..< ShippingCategoryLabels.len:
    let amount = summary.categoryTotals[category]
    if amount > 0:
      result.add ShippingRow(kind: shippingCategoryRow,
                             label: ShippingCategoryLabels[category],
                             value: amount)
  result.add ShippingRow(kind: shippingTotalRow, label: "Total",
                         value: summary.total)

proc paginateShipping*(rows: seq[ShippingRow], rowsPerPage: int):
    seq[seq[ShippingRow]] =
  ## Split the report into screen-sized pages. A non-positive row cap yields no
  ## pages; the caller only opens the modal when there is at least one line.
  if rowsPerPage <= 0:
    return @[]
  var i = 0
  while i < rows.len:
    let last = min(i + rowsPerPage, rows.len)
    result.add rows[i ..< last]
    i = last

proc advanceShippingPage*(state: var ShippingSummaryState, pageCount,
                          delta: int) =
  ## L1/R1 paging clamps at the ends instead of wrapping.
  if pageCount <= 0:
    state.page = 0
  else:
    state.page = max(0, min(state.page + delta, pageCount - 1))
