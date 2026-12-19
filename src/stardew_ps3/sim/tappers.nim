## Tappers on wild trees, ported from
## StardewValley.TerrainFeatures/Tree.UpdateTapperProduct / TryGetTapperOutput
## (Tree.cs:1347-1435) and StardewValley/Object.cs (tapper placement and
## harvest, Object.cs:5747, :6566-6585, :4647-4650).
##
## A tapper is an ordinary Object placed on a grown tree tile. The tree's
## Data/WildTrees TapItems decide what it produces, how many days that takes,
## and the resulting Object.minutesUntilReady (Utility.CalculateMinutesUntilMorning,
## Utility.cs:2594-2601). The state here is the typed view of those three
## Object fields; the save keeps the original <Object> node.
##
## Leaf module: imports terrain_features (WildTreeData), calendar and rng only.

import std/[math, options, strutils]
import ./[calendar, rng, terrain_features]

type
  TapperState* = object
    ## One tapper at a tree tile. `itemId` is the placed object ("105" Tapper
    ## or "264" Heavy Tapper); `heldItemId`/`heldCount` mirror heldObject and
    ## `minutesUntilReady` the Object timer (Object.cs:391-415).
    tileX*, tileY*: int
    itemId*: string
    heldItemId*: string
    heldCount*: int
    minutesUntilReady*: int
    readyForHarvest*: bool
    ## Previous output id, used by TapItems.PreviousItemId matching.
    previousItemId*: string

  TapperProduct* = object
    itemId*: string
    count*: int
    minutesUntilReady*: int

const
  TapperItemId* = "105"
  HeavyTapperItemId* = "264"

proc isTapperId*(itemId: string): bool =
  ## Object.IsTapper is a context-tag check (Object.cs:6127-6130); the port
  ## knows the two vanilla tapper ids.
  let bare = if itemId.startsWith("(O)"): itemId[3 .. ^1] else: itemId
  bare == TapperItemId or bare == HeavyTapperItemId

proc timeMultiplier*(tapperItemId: string): float64 =
  ## Tree.UpdateTapperProduct reads "tapper_multiplier_<n>" context tags and
  ## uses 1/n (Tree.cs:1357-1366). The heavy tapper's tag is 2.
  if tapperItemId == HeavyTapperItemId or tapperItemId == "(O)" & HeavyTapperItemId:
    0.5
  else:
    1.0

proc tapConditionPasses(condition: string, season: Season,
                        dayOfMonth: int): bool =
  ## The GameStateQuery subset the vanilla TapItems use:
  ##   [!]LOCATION_SEASON Target <season>   (Target = the tree's location)
  ##   DAY_OF_MONTH <day...>
  ## Unknown clauses are treated as unmet when positive, met when negated.
  if condition.len == 0:
    return true
  for raw in condition.split(','):
    let clause = raw.strip
    if clause.len == 0:
      continue
    var negated = false
    var text = clause
    if text[0] == '!':
      negated = true
      text = text[1 .. ^1].strip
    let parts = text.splitWhitespace
    var ok = false
    if parts.len >= 3 and parts[0].toUpperAscii == "LOCATION_SEASON" and
       parts[1].toLowerAscii == "target":
      for i in 2 ..< parts.len:
        case parts[i].toLowerAscii
        of "spring": ok = ok or season == Spring
        of "summer": ok = ok or season == Summer
        of "fall": ok = ok or season == Fall
        of "winter": ok = ok or season == Winter
        else: discard
    elif parts.len >= 2 and parts[0].toUpperAscii == "DAY_OF_MONTH":
      for i in 1 ..< parts.len:
        if parseInt(parts[i]) == dayOfMonth:
          ok = true
    if negated:
      ok = not ok
    if not ok:
      return false
  true

proc tapperProduct*(data: WildTreeData, previousItemId: string,
                    season: Season, dayOfMonth, daysPlayed: int,
                    uniqueId: uint64, tileX, tileY: int,
                    timeOfDay: int, tapperItemId = TapperItemId):
                    Option[TapperProduct] =
  ## Tree.TryGetTapperOutput (Tree.cs:1375-1435): the per-tree
  ## CreateRandom(uniqueID, daysPlayed, 73137, x*9, y*13), first matching
  ## TapItem wins, and minutesUntilReady is CalculateMinutesUntilMorning with
  ## the tapper's time multiplier. PREVIOUS_OUTPUT_ID resolves to the previous
  ## item id. A row whose ItemId is PREVIOUS_OUTPUT_ID repeats the last output.
  var r = createRandom(float64(uniqueId), float64(daysPlayed), 73137.0,
                       float64(tileX) * 9.0, float64(tileY) * 13.0)
  let multiplier = timeMultiplier(tapperItemId)
  var previous = previousItemId
  if previous.len > 0 and not previous.startsWith("(O)"):
    previous = "(O)" & previous
  var pass = 0
  while pass < 2:
    for tap in data.tapItems:
      if not tapConditionPasses(tap.condition, season, dayOfMonth):
        continue
      if tap.previousItemIds.len > 0:
        var matched = false
        for candidate in tap.previousItemIds:
          let expected =
            if candidate.len == 0: ""
            elif candidate.startsWith("(O)"): candidate
            else: "(O)" & candidate
          if expected == previous:
            matched = true
            break
        if not matched:
          continue
      if tap.season >= 0 and tap.season != ord(season):
        continue
      if not r.nextBool(tap.chance):
        continue
      var itemId = tap.itemId
      if itemId == "PREVIOUS_OUTPUT_ID":
        itemId = previous
      if itemId.len == 0:
        continue
      var count = 1
      var days = float64(tap.daysUntilReady)
      for modifier in tap.daysUntilReadyModifiers:
        if not tapConditionPasses(modifier.condition, season, dayOfMonth):
          continue
        case modifier.modification
        of 0: days += modifier.amount
        of 1: days -= modifier.amount
        of 2: days *= modifier.amount
        of 3:
          if modifier.amount != 0: days /= modifier.amount
        of 4: days = modifier.amount
        else: discard
      let dayCount = int(max(1.0, floor(days * multiplier)))
      return some(TapperProduct(
        itemId: itemId, count: count,
        minutesUntilReady: calculateMinutesUntilMorning(timeOfDay, dayCount)))
    # Tree.cs:1425-1428: retry once without the previous-output filter.
    if previous.len == 0:
      break
    previous = ""
    inc pass
  none(TapperProduct)

proc startTapper*(tapper: var TapperState, data: WildTreeData,
                  season: Season, dayOfMonth, daysPlayed: int,
                  uniqueId: uint64, timeOfDay: int) =
  ## Tree.cs:900-910 (DayUpdate): a tapped tree whose tapper has no held
  ## object gets its next product.
  if tapper.heldItemId.len > 0 or tapper.readyForHarvest:
    return
  let product = tapperProduct(data, tapper.previousItemId, season, dayOfMonth,
                              daysPlayed, uniqueId, tapper.tileX,
                              tapper.tileY, timeOfDay, tapper.itemId)
  if product.isSome:
    tapper.heldItemId = product.get.itemId
    tapper.heldCount = product.get.count
    tapper.minutesUntilReady = product.get.minutesUntilReady
    tapper.readyForHarvest = tapper.minutesUntilReady <= 0

proc advanceTapper*(tapper: var TapperState, minutes: int) =
  ## The 10-minute clock decrementing Object.minutesUntilReady (Object.cs
  ## minutesUntilReady is a NetIntDelta consumed by the game clock).
  if tapper.heldItemId.len == 0:
    return
  tapper.minutesUntilReady -= minutes
  if tapper.minutesUntilReady <= 0:
    tapper.minutesUntilReady = 0
    tapper.readyForHarvest = true

proc collectTapper*(tapper: var TapperState, data: WildTreeData,
                    season: Season, dayOfMonth, daysPlayed: int,
                    uniqueId: uint64, timeOfDay: int): Option[TapperProduct] =
  ## Object.checkForActionOnMachine harvest branch (Object.cs:4635-4650): take
  ## the held item, clear the tapper, then UpdateTapperProduct immediately
  ## seeds the next output with the just-collected item as PreviousItemId.
  if tapper.heldItemId.len == 0 or not tapper.readyForHarvest:
    return none(TapperProduct)
  result = some(TapperProduct(itemId: tapper.heldItemId,
                              count: tapper.heldCount,
                              minutesUntilReady: tapper.minutesUntilReady))
  tapper.previousItemId = tapper.heldItemId
  tapper.heldItemId = ""
  tapper.heldCount = 0
  tapper.minutesUntilReady = 0
  tapper.readyForHarvest = false
  tapper.startTapper(data, season, dayOfMonth, daysPlayed, uniqueId,
                     timeOfDay)

proc canTapTree*(tree: TreeState, data: WildTreeData): bool =
  ## Object.canBePlacedHere tapper branch (Object.cs:5747): grown, not a
  ## stump, and the tree type has TapItems (WildTreeData.CanBeTapped).
  tree.growthStage >= TreeMaxStage and not tree.stump and
    data.tapItems.len > 0
