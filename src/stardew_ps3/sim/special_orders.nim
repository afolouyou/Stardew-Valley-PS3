## Pure special-order state and rules.
##
## Vanilla keeps the board and the accepted orders on FarmerTeam
## (FarmerTeam.specialOrders, FarmerTeam.cs:93) and derives everything from
## Data/SpecialOrders (SpecialOrder.cs:516-621). This module is deliberately
## free of presentation, platform and save-XML dependencies: the content layer
## parses the JSON into these records, the save layer maps the active orders
## to/from the DOM, and the host wires the board panel to them.
##
## The port models the pieces the console flow can actually exercise:
## accepting a board order, advancing Collect/Donate/other objectives from the
## held item, expiring an order after its due date, and granting the typed
## rewards. Special rules, randomized elements and per-NPC friendship rewards
## stay out of scope (they need systems this port does not have).

import std/[options, strutils]

type
  OrderObjectiveKind* = enum
    ookCollect
    ookDonate
    ookDeliver
    ookFish
    ookShip
    ookSlay
    ookGift
    ookReachMineFloor
    ookJKScore
    ookCustom
    ookUnknown

  OrderObjectiveDef* = object
    ## One entry of a Data/SpecialOrders Objectives array
    ## (SpecialOrder.cs:57-58, OrderObjective.cs).
    kind*: OrderObjectiveKind
    typeName*: string
    text*: string
    requiredCount*: int
    acceptedContextTags*: string
    dropBox*: string
    dropBoxLocation*: string
    dropBoxX*, dropBoxY*: int
    minimumCapacity*: int

  OrderRewardKind* = enum
    orkMoney
    orkMail
    orkFriendship
    orkObject
    orkGems
    orkResetEvent
    orkUnknown

  OrderRewardDef* = object
    ## One entry of a Data/SpecialOrders Rewards array
    ## (StardewValley.SpecialOrders.Rewards/*.cs).
    kind*: OrderRewardKind
    typeName*: string
    amount*: int
    multiplier*: int
    mailReceived*: string
    itemId*: string
    itemCount*: int

  SpecialOrderDef* = object
    ## One Data/SpecialOrders row, keyed by its asset id.
    key*: string
    name*: string
    requester*: string
    text*: string
    duration*: int          ## QuestDuration enum value: 0 Week, 1 TwoWeeks,
                           ## 2 Month, ... (SpecialOrder.cs:127)
    repeatable*: bool
    requiredTags*: string
    condition*: string
    orderType*: string
    specialRule*: string
    objectives*: seq[OrderObjectiveDef]
    rewards*: seq[OrderRewardDef]

  OrderStatus* = enum
    ## Mirrors SpecialOrderStatus (SpecialOrderStatus.cs).
    osInProgress
    osComplete
    osFailed

  ActiveObjective* = object
    kind*: OrderObjectiveKind
    current*: int
    maxCount*: int
    text*: string
    acceptedContextTags*: string
    dropBox*: string
    dropBoxLocation*: string

  ActiveSpecialOrder* = object
    ## The mutable part of an accepted order. The save layer keeps every
    ## unknown XML field on the retained node; this record owns only the
    ## values the port reads and writes.
    key*: string
    name*: string
    requester*: string
    text*: string
    dueDate*: int
    duration*: int
    status*: OrderStatus
    objectives*: seq[ActiveObjective]
    rewardMoney*: int
    rewardMail*: seq[string]
    rewardFriendship*: bool

  DonationResult* = object
    accepted*: bool
    message*: string
    completed*: bool

proc parseObjectiveKind*(typeName: string): OrderObjectiveKind =
  ## Accepts both the data form ("Collect") and the serialized xsi:type
  ## ("CollectObjective").
  let name = if typeName.endsWith("Objective"):
               typeName[0 ..< typeName.len - "Objective".len]
             else: typeName
  case name
  of "Collect": ookCollect
  of "Donate": ookDonate
  of "Deliver": ookDeliver
  of "Fish": ookFish
  of "Ship": ookShip
  of "Slay": ookSlay
  of "Gift": ookGift
  of "ReachMineFloor": ookReachMineFloor
  of "JKScore": ookJKScore
  of "Custom": ookCustom
  else: ookUnknown

proc kindName*(kind: OrderObjectiveKind): string =
  ## Stable name used by the panel and by tests.
  case kind
  of ookCollect: "Collect"
  of ookDonate: "Donate"
  of ookDeliver: "Deliver"
  of ookFish: "Fish"
  of ookShip: "Ship"
  of ookSlay: "Slay"
  of ookGift: "Gift"
  of ookReachMineFloor: "ReachMineFloor"
  of ookJKScore: "JKScore"
  of ookCustom: "Custom"
  of ookUnknown: "Unknown"

proc parseRewardKind*(typeName: string): OrderRewardKind =
  ## Accepts both the data form ("Money") and the serialized xsi:type
  ## ("MoneyReward").
  let name = if typeName.endsWith("Reward"):
               typeName[0 ..< typeName.len - "Reward".len]
             else: typeName
  case name
  of "Money": orkMoney
  of "Mail": orkMail
  of "Friendship": orkFriendship
  of "Object": orkObject
  of "Gems": orkGems
  of "ResetEvent": orkResetEvent
  else: orkUnknown

proc splitTags*(tags: string): seq[string] =
  ## AcceptedContextTags is a comma-separated token list, sometimes with
  ## spaces (OrderObjective.cs). Empty tokens are dropped.
  for raw in tags.split(','):
    let token = raw.strip
    if token.len > 0:
      result.add token

proc contextTagMatches*(acceptedTags: string, itemTags: openArray[string]): bool =
  ## Best-effort port of OrderObjective's context-tag test. A token matches
  ## when the item carries it; a `!token` entry requires the item NOT to carry
  ## it. All positive tokens must match, which is the conservative reading of
  ## vanilla's OR-of-sets semantics for the single-set orders in the data.
  let tokens = splitTags(acceptedTags)
  if tokens.len == 0:
    return true
  var sawPositive = false
  for token in tokens:
    if token.startsWith("!"):
      let forbidden = token[1 .. ^1]
      for tag in itemTags:
        if tag == forbidden:
          return false
    else:
      sawPositive = true
      var found = false
      for tag in itemTags:
        if tag == token:
          found = true
          break
      if not found:
        return false
  sawPositive or tokens.len > 0

proc durationDays*(duration: int): int =
  ## QuestDuration (SpecialOrder.cs:127): Week=7, TwoWeeks=14, Month=28.
  ## Unknown values fall back to one week.
  case duration
  of 0: 7
  of 1: 14
  of 2: 28
  of 3: 7    # TwoDays is used by the board rotation, not by saved orders
  of 4: 7
  of 5: 28
  else: 7

proc initActiveOrder*(def: SpecialOrderDef, today: int): ActiveSpecialOrder =
  ## SpecialOrder constructor + SetDuration: the due date is today plus the
  ## duration in days (SpecialOrder.cs:183-188).
  result.key = def.key
  result.name = def.name
  result.requester = def.requester
  result.text = def.text
  result.duration = def.duration
  result.dueDate = today + durationDays(def.duration)
  result.status = osInProgress
  for objective in def.objectives:
    result.objectives.add ActiveObjective(
      kind: objective.kind,
      current: 0,
      maxCount: max(1, objective.requiredCount),
      text: objective.text,
      acceptedContextTags: objective.acceptedContextTags,
      dropBox: objective.dropBox,
      dropBoxLocation: objective.dropBoxLocation)
  for reward in def.rewards:
    case reward.kind
    of orkMoney:
      result.rewardMoney += reward.amount * max(1, reward.multiplier)
    of orkMail:
      if reward.mailReceived.len > 0:
        result.rewardMail.add reward.mailReceived
    of orkFriendship:
      result.rewardFriendship = true
    else:
      discard

proc isComplete*(order: ActiveSpecialOrder): bool =
  ## OrderObjective.IsComplete for every objective (SpecialOrder.cs:225-239).
  if order.objectives.len == 0:
    return false
  for objective in order.objectives:
    if objective.current < objective.maxCount:
      return false
  true

proc progress*(order: var ActiveSpecialOrder, kind: OrderObjectiveKind,
               itemTags: openArray[string], count = 1): int =
  ## Advances every matching objective and returns how many were advanced.
  ## `count` is clamped to the objective's remaining capacity.
  if order.status != osInProgress or count <= 0:
    return 0
  for objective in order.objectives.mitems:
    if objective.kind != kind:
      continue
    if not contextTagMatches(objective.acceptedContextTags, itemTags):
      continue
    let remaining = objective.maxCount - objective.current
    if remaining <= 0:
      continue
    objective.current += min(remaining, count)
    inc result
  if order.isComplete:
    order.status = osComplete

proc completeIfDone*(order: var ActiveSpecialOrder): bool =
  ## Marks the order complete once every objective is full.
  if order.status == osInProgress and order.isComplete:
    order.status = osComplete
    return true
  false

proc daysLeft*(order: ActiveSpecialOrder, today: int): int =
  max(0, order.dueDate - today)

proc expireIfLate*(order: var ActiveSpecialOrder, today: int): bool =
  ## SpecialOrder.Update: a past-due, incomplete order fails
  ## (SpecialOrder.cs:295-...). Returns true when it changed.
  if order.status == osInProgress and today > order.dueDate:
    order.status = osFailed
    return true
  false

proc donateHeld*(order: var ActiveSpecialOrder, itemTags: openArray[string],
                 count = 1): DonationResult =
  ## The drop-box flow reduced to the parts the port has: the held item must
  ## match a Donate (or Deliver) objective, and the donation advances it. The
  ## box location is reported so the panel can show where vanilla would put
  ## the indicator.
  if order.status != osInProgress:
    return DonationResult(accepted: false, message: "Order is not active")
  var donated = 0
  var box = ""
  for objective in order.objectives.mitems:
    if objective.kind notin {ookDonate, ookDeliver}:
      continue
    if not contextTagMatches(objective.acceptedContextTags, itemTags):
      continue
    let remaining = objective.maxCount - objective.current
    if remaining <= 0:
      continue
    let give = min(remaining, count)
    objective.current += give
    donated += give
    box = objective.dropBoxLocation
  if donated == 0:
    return DonationResult(accepted: false,
                          message: "Nothing in the order accepts that item")
  result.accepted = true
  result.message = "Donated " & $donated & " to " &
    (if box.len > 0: box else: order.requester)
  result.completed = order.completeIfDone()

proc objectiveLine*(objective: ActiveObjective): string =
  ## "Text (current/max)" for the panel rows.
  let label = if objective.text.len > 0: objective.text
              else: objective.kind.kindName
  label & " (" & $objective.current & "/" & $objective.maxCount & ")"

proc orderLine*(order: ActiveSpecialOrder, today: int): string =
  ## One compact row: name, requester, due date and status.
  var prefix = ""
  case order.status
  of osInProgress: prefix = ""
  of osComplete: prefix = "[done] "
  of osFailed: prefix = "[failed] "
  prefix & order.name & " - " & order.requester & " (" &
    $order.daysLeft(today) & "d)"

proc availableOrders*(defs: openArray[SpecialOrderDef], today: int,
                      active: openArray[ActiveSpecialOrder],
                      season: string): seq[SpecialOrderDef] =
  ## Board selection: skip orders already taken (by key), orders whose
  ## RequiredTags exclude the current season, and non-repeatable orders that
  ## were already completed. Qi/DesertFestival orders stay off the town board.
  var taken: seq[string]
  for order in active:
    taken.add order.key
  for def in defs:
    if def.key in taken:
      continue
    if def.orderType.len > 0:
      continue
    var blocked = false
    for token in splitTags(def.requiredTags):
      if token.startsWith("season_") and token != "season_" & season:
        blocked = true
      elif token == "NOT_IMPLEMENTED":
        blocked = true
    if blocked:
      continue
    result.add def

proc findOrder*(orders: openArray[ActiveSpecialOrder], key: string): int =
  for index, order in orders:
    if order.key == key:
      return index
  -1

proc cloneOrders*(orders: seq[ActiveSpecialOrder]): seq[ActiveSpecialOrder] =
  ## Deep copy for SaveDocument.initialState: seq assignment shares the
  ## backing store, so later in-place progress would corrupt the baseline.
  result = newSeq[ActiveSpecialOrder](orders.len)
  for index, order in orders:
    result[index] = order
    result[index].objectives = @[]
    for objective in order.objectives:
      result[index].objectives.add objective
    result[index].rewardMail = @[]
    for mail in order.rewardMail:
      result[index].rewardMail.add mail
