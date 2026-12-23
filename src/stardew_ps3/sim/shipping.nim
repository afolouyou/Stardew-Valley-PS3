## ShippingMenu summary built when the day is sold (ShippingMenu.cs:248-290).
##
## Runtime-only: the summary is consumed by the UI that reproduces the overnight
## shipping menu, then cleared. It is deliberately not part of save XML, so a
## reload rebuilds nothing and an untouched save keeps its exact bytes.

import ./[items, profession_effects]

type
  ShippedLine* = object
    name*: string
    itemId*: string     ## unqualified object id, for the summary icon
    count*: int
    unitPrice*: int
    total*: int
    category*: int      # 0=farming 1=foraging 2=fishing 3=mining 4=other

  ShippingSummary* = object
    lines*: seq[ShippedLine]
    categoryTotals*: array[6, int]   # [0..4] per category, [5]=total
    total*: int

const
  FarmingCategory* = 0
  ForagingCategory* = 1
  FishingCategory* = 2
  MiningCategory* = 3
  OtherCategory* = 4
  TotalCategory* = 5

proc shippingCategory*(item: ItemStack): int =
  ## ShippingMenu.getCategoryIndexForObject (ShippingMenu.cs:293-330). The
  ## preserve check runs after the explicit qualified-id list and before the
  ## Object.Category switch.
  case item.qualifiedId
  of "(O)396", "(O)402", "(O)406", "(O)418", "(O)414", "(O)296", "(O)410":
    return ForagingCategory
  else:
    discard
  if item.preserve == "SmokedFish" or item.preserve == "AgedRoe" or
     item.preserve == "Roe":
    return FishingCategory
  case item.category
  of -80, -79, -75, -26, -14, -6, -5:
    FarmingCategory
  of -21, -20, -4:
    FishingCategory
  of -81, -27, -23:
    ForagingCategory
  of -15, -12, -2:
    MiningCategory
  else:
    OtherCategory

proc consolidateShipping*(items: openArray[ItemStack]): seq[ItemStack] =
  ## Utility.consolidateStacks (Utility.cs:3404-3425) for the shipping list.
  ## Only Objects are shipped/parsed by ShippingMenu.parseItems; same
  ## qualified id + quality stacks up to MaxItemStack, the remainder stays as
  ## the next line. First occurrence order is preserved.
  for item in items:
    if item.itemType == "Object":
      result.add item
  var i = 0
  while i < result.len:
    var j = i + 1
    while j < result.len:
      let cap = maximumStackSize(result[i])
      if result[i].stack < cap and result[i].sameItem(result[j]):
        let space = cap - result[i].stack
        let moved = min(space, result[j].stack)
        result[i].stack += moved
        result[j].stack -= moved
        if result[j].stack <= 0:
          result.delete(j)
          continue
      inc j
    inc i

proc buildShippingSummary*(items: openArray[ItemStack],
                           professions: Professions = default(Professions)):
    ShippingSummary =
  ## ShippingMenu.parseItems' totals (ShippingMenu.cs:256-290): one line per
  ## consolidated Object, unit price from sellToStorePrice after the
  ## profession multipliers, line total unitPrice*count, summed into its
  ## category and the grand total. Non-Objects are ignored, exactly like
  ## parseItems' `if item is Object` guard.
  for item in consolidateShipping(items):
    let unitPrice = professions.professionAwareSellPrice(item)
    let count = item.stack
    let lineTotal = unitPrice * count
    let category = shippingCategory(item)
    result.lines.add ShippedLine(name: item.name, itemId: item.itemId,
                                 count: count,
                                 unitPrice: unitPrice, total: lineTotal,
                                 category: category)
    result.categoryTotals[category] += lineTotal
    result.categoryTotals[TotalCategory] += lineTotal
    result.total += lineTotal

proc clearShippingSummary*(summary: var ShippingSummary) =
  ## Drop the runtime summary after the closing UI is done with it. The empty
  ## state matches a day with nothing in the bin.
  summary.lines.setLen(0)
  summary.categoryTotals = [0, 0, 0, 0, 0, 0]
  summary.total = 0
