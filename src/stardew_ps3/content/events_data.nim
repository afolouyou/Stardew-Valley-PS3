## Data/Events loader and the pure precondition evaluator.
##
## Vanilla keeps one Dictionary<string,string> per location under
## Data/Events/<location> (GameLocation.TryGetLocationEvents,
## GameLocation.cs:16490-16505). The key is the event id followed by
## slash-separated preconditions; the value is the event script the event
## engine parses. assetdump already emits that shape as data/events.json, so
## this module only has to split the key, evaluate the subset of
## Preconditions.cs the port can answer, and return the first unseen match.
##
## Content module only: std/json + std containers and the same optional-file
## contract as festival.nim (fileExists from oscommon so the PS3 cross-build
## never sees posix_fadvise). It never reads the save or the clock directly;
## the caller fills EventContext from its own state, which keeps this module
## pure and testable on the host.

import std/[json, options, sets, strutils, tables]
from std/private/oscommon import fileExists

type
  EventContext* = object
    ## Everything Preconditions.cs can ask about, flattened into plain data.
    ## Missing fields fail closed, which is exactly what vanilla does for a
    ## precondition the port cannot answer.
    locationName*: string
    season*: string            ## lowercase: spring/summer/fall/winter
    day*: int
    year*: int
    daysPlayed*: int
    timeOfDay*: int            ## HHMM, same units as the clock
    dayOfWeek*: string         ## Mon..Sun
    weather*: string           ## e.g. Sun, Rain, Storm, Festival
    isRaining*: bool
    isFestivalDay*: bool
    upcomingFestival*: bool
    friendship*: Table[string, int]
    mailReceived*: HashSet[string]
    mailForTomorrow*: HashSet[string]
    eventsSeen*: HashSet[string]
    ## Game1.eventsSeenSinceLastLocationChange (Game1.cs:663): events already
    ## started in this location visit. Cleared on every location change
    ## (:6401) and never saved; it exists to stop an event looping.
    eventsSeenSinceLastLocationChange*: HashSet[string]
    secretNotesSeen*: HashSet[int]
    dialogueAnswers*: HashSet[string]
    activeDialogueEvents*: HashSet[string]
    items*: Table[string, int]
    money*: int64
    totalMoneyEarned*: int64
    freeInventorySlots*: int
    npcsHere*: HashSet[string]
    npcsVisible*: HashSet[string]
    shipped*: Table[string, int]
    spouseName*: string
    datingNpcs*: HashSet[string]
    hasPet*: bool
    petType*: string
    reachedMineBottom*: bool
    farmhouseUpgradeLevel*: int
    female*: bool
    tileX*, tileY*: int
    goldenWalnuts*: int
    communityCenterDone*: bool
    ## NetWorldState ids active anywhere (Preconditions.WorldState, "*").
    worldStates*: HashSet[string]
    ## Unmodified skill levels keyed by vanilla skill name (Preconditions.Skill,
    ## e.g. "Farming").
    skills*: Table[string, int]
    jojaBundlesDone*: bool
    spouseBed*: bool
    ## Bridge to the real GameStateQuery engine for the "G" precondition. The
    ## sim layer has no IO and the evaluator lives in the host, so the caller
    ## supplies it; nil fails closed like an unknown query.
    gameStateQuery*: proc (query: string): bool {.closure.}

  EventPrecondition* = object
    ## One slash-separated key entry after the event id: optional '!' plus the
    ## precondition name and its space-separated arguments
    ## (Event.CheckPrecondition, Event.cs:4187-4208).
    raw*: string
    negated*: bool
    key*: string
    args*: seq[string]

  EventScriptRow* = object
    ## One Data/Events row: the event id, its preconditions and the script.
    eventId*: string
    preconditionText*: string
    preconditions*: seq[EventPrecondition]
    script*: string

  EventsData* = object
    byLocation*: Table[string, seq[EventScriptRow]]
    order*: seq[string]

# --- parsing -----------------------------------------------------------------

proc splitPreconditions(raw: string): seq[string] =
  ## Event.SplitPreconditions: slash-separated, quote aware. Event scripts keep
  ## quoted runs intact, so a '/' inside quotes is not a separator.
  result = @[]
  var current = ""
  var quoted = false
  for ch in raw:
    if ch == '"':
      quoted = not quoted
      current.add ch
    elif ch == '/' and not quoted:
      result.add current
      current = ""
    else:
      current.add ch
  result.add current

proc parseEventPrecondition*(raw: string): EventPrecondition =
  ## Event.CheckPrecondition (Event.cs:4187-4200): a leading '!' inverts the
  ## result and the rest is split space-quote aware.
  result = EventPrecondition(raw: raw)
  var text = raw.strip
  if text.len > 0 and text[0] == '!':
    result.negated = true
    text = text[1 .. ^1]
  let tokens = text.splitWhitespace()
  if tokens.len > 0:
    result.key = tokens[0]
    if tokens.len > 1:
      result.args = tokens[1 .. ^1]

proc parseEventKey*(key: string): EventScriptRow =
  ## GameLocation.checkEventPrecondition (GameLocation.cs:16480-16504): entry 0
  ## is the event id, entries 1.. are preconditions. An empty entry is skipped.
  let parts = splitPreconditions(key)
  if parts.len == 0:
    return
  result.eventId = parts[0].strip
  result.preconditionText = key
  for i in 1 ..< parts.len:
    if parts[i].strip.len > 0:
      result.preconditions.add parseEventPrecondition(parts[i])

proc loadEventsData*(path: string): EventsData =
  ## data/events.json is optional at runtime like every other dump artifact:
  ## an install without it simply has no local events. Shape is
  ## { location: { preconditionKey: script } } as emitted by assetdump.
  result = EventsData(byLocation: initTable[string, seq[EventScriptRow]](),
                      order: @[])
  if not fileExists(path):
    return
  let stream = open(path, fmRead)
  defer: stream.close()
  let root = parseJson(stream.readAll())
  if root.kind != JObject:
    raise newException(ValueError, "events must be an object: " & path)
  for location, table in root:
    if table.kind != JObject:
      continue
    var rows: seq[EventScriptRow] = @[]
    for key, value in table:
      if value.kind != JString:
        continue
      var row = parseEventKey(key)
      row.script = value.getStr
      rows.add row
    result.byLocation[location] = rows
    result.order.add location

proc rowsForLocation*(events: EventsData, location: string): seq[EventScriptRow] =
  if events.byLocation.hasKey(location):
    events.byLocation[location]
  else:
    @[]

# --- precondition evaluation -------------------------------------------------

proc parseIntArg(args: seq[string], index: int, fallback: int): int =
  if index >= args.len:
    return fallback
  try:
    parseInt(args[index])
  except ValueError:
    fallback

proc seasonMatches(want: string, season: string): bool =
  want.toLowerAscii == season.toLowerAscii

proc communityCenterDone(ctx: EventContext): bool =
  ## Preconditions.CommunityCenterOrWarehouseDone (Preconditions.cs:155-170):
  ## done when the finale events were seen, otherwise the flag.
  ctx.communityCenterDone or ctx.eventsSeen.contains("191393") or
    ctx.eventsSeen.contains("502261")

proc anySeason(args: seq[string], season: string): bool =
  ## Preconditions.Season (Preconditions.cs:507-524): any listed season wins.
  for arg in args:
    if seasonMatches(arg, season):
      return true
  false

proc sawEvent(args: seq[string], seen: HashSet[string]): bool =
  ## Preconditions.SawEvent (Preconditions.cs:16-33): any listed id.
  for arg in args:
    if seen.contains(arg):
      return true
  false

proc dayOfWeekMatches(args: seq[string], dayOfWeek: string): bool =
  ## Preconditions.DayOfWeek (Preconditions.cs:400-423): any listed name.
  for arg in args:
    if cmpIgnoreCase(arg, dayOfWeek) == 0:
      return true
  false

proc evaluatePrecondition*(pre: EventPrecondition, ctx: EventContext,
                           randomRolls: openArray[float],
                           randomIndex: var int): bool =
  ## The subset of Preconditions.cs the port can answer from EventContext.
  ## Unknown keys return false, matching Event.CheckPrecondition's warning
  ## path (Event.cs:4196-4200); the leading '!' is applied at the end.
  var value = false
  case pre.key
  of "e", "SawEvent":
    value = sawEvent(pre.args, ctx.eventsSeen)
  of "k", "NotSawEvent":
    value = not sawEvent(pre.args, ctx.eventsSeen)
  of "f", "Friendship":
    ## Preconditions.cs:218-235: pairs npc minPoints, all must pass.
    value = true
    var i = 0
    while i + 1 < pre.args.len:
      let npc = pre.args[i]
      let needed = parseIntArg(pre.args, i + 1, 0)
      if not ctx.friendship.hasKey(npc) or ctx.friendship[npc] < needed:
        value = false
        break
      i += 2
  of "t", "Time":
    ## Preconditions.cs:365-379: min <= time <= max, inclusive.
    let lo = parseIntArg(pre.args, 0, 0)
    let hi = parseIntArg(pre.args, 1, 0)
    value = ctx.timeOfDay >= lo and ctx.timeOfDay <= hi
  of "n", "LocalMail":
    ## Preconditions.cs:315-325.
    value = pre.args.len > 0 and ctx.mailReceived.contains(pre.args[0])
  of "l", "NotLocalMail":
    value = pre.args.len > 0 and not ctx.mailReceived.contains(pre.args[0])
  of "Hn", "HostMail":
    ## Preconditions.cs:60-72: host mail. Single player: host == local.
    value = pre.args.len > 0 and ctx.mailReceived.contains(pre.args[0])
  of "Hl", "NotHostMail":
    ## Preconditions.cs:75-90 (obsolete alias of !HostMail).
    value = pre.args.len > 0 and not ctx.mailReceived.contains(pre.args[0])
  of "*", "WorldState":
    ## Preconditions.cs:93-105: any active world-state id.
    value = pre.args.len > 0 and ctx.worldStates.contains(pre.args[0])
  of "*n", "HostOrLocalMail":
    ## Preconditions.cs:101-112: host mail then local mail. This port is
    ## single-player (host == local), and mailForTomorrow is NOT part of the
    ## check, so only mailReceived matters.
    value = pre.args.len > 0 and ctx.mailReceived.contains(pre.args[0])
  of "*l", "NotHostOrLocalMail":
    ## Preconditions.cs:118-121 negates HostOrLocalMail.
    value = pre.args.len > 0 and not ctx.mailReceived.contains(pre.args[0])
  of "p", "NpcVisibleHere":
    ## Preconditions.cs:489-503: the NPC is in this location AND not
    ## invisible; npcsHere alone would accept a hidden NPC.
    value = pre.args.len > 0 and ctx.npcsHere.contains(pre.args[0]) and
      ctx.npcsVisible.contains(pre.args[0])
  of "v", "NpcVisible":
    ## Preconditions.cs:471-486: the NPC exists and is not invisible.
    value = pre.args.len > 0 and ctx.npcsVisible.contains(pre.args[0])
  of "z", "NotSeason":
    ## Preconditions.cs:526-532 delegates to Season, so it takes any listed
    ## season and negates the result.
    value = not anySeason(pre.args, ctx.season)
  of "Season":
    value = anySeason(pre.args, ctx.season)
  of "w", "Weather":
    ## Preconditions.cs:381-399: "rainy"/"sunny" are special, otherwise the
    ## raw weather id must match.
    if pre.args.len > 0:
      case pre.args[0]
      of "rainy": value = ctx.isRaining
      of "sunny": value = not ctx.isRaining
      else: value = pre.args[0] == ctx.weather
  of "d", "NotDayOfWeek":
    value = not dayOfWeekMatches(pre.args, ctx.dayOfWeek)
  of "DayOfWeek":
    value = dayOfWeekMatches(pre.args, ctx.dayOfWeek)
  of "y", "Year":
    ## Preconditions.cs:554-568: year 1 means exactly year 1, else >=.
    let want = parseIntArg(pre.args, 0, 1)
    value = if want == 1: ctx.year == 1 else: ctx.year >= want
  of "j", "DaysPlayed":
    ## Preconditions.cs:198-208: strictly greater than the argument.
    value = ctx.daysPlayed > parseIntArg(pre.args, 0, 0)
  of "u", "DayOfMonth":
    ## Preconditions.cs:687-706: any listed day.
    value = false
    for arg in pre.args:
      if parseIntArg(@[arg], 0, -1) == ctx.day:
        value = true
        break
  of "i", "HasItem":
    ## Preconditions.cs:583-602: the first listed item id must be carried.
    value = pre.args.len > 0 and ctx.items.hasKey(pre.args[0]) and
      ctx.items[pre.args[0]] > 0
  of "m", "EarnedMoney":
    value = ctx.totalMoneyEarned >= int64(parseIntArg(pre.args, 0, 0))
  of "M", "HasMoney":
    value = ctx.money >= int64(parseIntArg(pre.args, 0, 0))
  of "c", "FreeInventorySlots":
    value = ctx.freeInventorySlots >= parseIntArg(pre.args, 0, 0)
  of "g", "Gender":
    ## Preconditions.cs:570-581: the argument is the requested gender.
    if pre.args.len > 0:
      let wantMale = cmpIgnoreCase(pre.args[0], "male") == 0
      value = (not ctx.female) == wantMale
  of "b", "ReachedMineBottom":
    value = ctx.reachedMineBottom
  of "S", "SawSecretNote":
    value = ctx.secretNotesSeen.contains(parseIntArg(pre.args, 0, -1))
  of "q", "ChoseDialogueAnswers":
    ## Preconditions.cs:296-313: every listed answer id must be selected.
    value = true
    for arg in pre.args:
      if not ctx.dialogueAnswers.contains(arg):
        value = false
        break
  of "ActiveDialogueEvent":
    value = pre.args.len > 0 and ctx.activeDialogueEvents.contains(pre.args[0])
  of "A", "NotActiveDialogueEvent":
    value = pre.args.len == 0 or
      not ctx.activeDialogueEvents.contains(pre.args[0])
  of "F", "NotFestivalDay":
    value = not ctx.isFestivalDay
  of "FestivalDay":
    value = ctx.isFestivalDay
  of "UpcomingFestival":
    value = ctx.upcomingFestival
  of "U", "NotUpcomingFestival":
    value = not ctx.upcomingFestival
  of "H", "IsHost":
    ## Single player: the local farmer is always the host.
    value = true
  of "G", "GameStateQuery":
    ## Preconditions.cs:738-755: the rest of the entry is one query string.
    if pre.args.len > 0 and ctx.gameStateQuery != nil:
      value = ctx.gameStateQuery(pre.args.join(" "))
  of "Skill":
    ## Preconditions.cs:757-770: skill name then minimum unmodified level.
    if pre.args.len > 1:
      value = ctx.skills.getOrDefault(pre.args[0]) >= parseIntArg(pre.args, 1, 0)
  of "J", "JojaBundlesDone":
    ## Preconditions.cs:207-215.
    value = ctx.jojaBundlesDone
  of "B", "SpouseBed":
    ## Preconditions.cs:531-540.
    value = ctx.spouseBed
  of "X", "NotCommunityCenterOrWarehouseDone":
    ## Preconditions.cs:171-181 (obsolete alias of !C).
    value = not communityCenterDone(ctx)
  of "h", "MissingPet":
    ## Preconditions.cs:35-49.
    value = not ctx.hasPet and
      (pre.args.len == 0 or cmpIgnoreCase(pre.args[0], ctx.petType) == 0)
  of "O", "Spouse":
    value = ctx.spouseName.len > 0
  of "o", "NotSpouse":
    value = ctx.spouseName.len == 0
  of "D", "Dating":
    value = pre.args.len > 0 and ctx.datingNpcs.contains(pre.args[0])
  of "L", "InUpgradedHouse":
    value = ctx.farmhouseUpgradeLevel >= parseIntArg(pre.args, 0, 2)
  of "N", "GoldenWalnuts":
    value = ctx.goldenWalnuts >= parseIntArg(pre.args, 0, 0)
  of "C", "CommunityCenterOrWarehouseDone":
    value = communityCenterDone(ctx)
  of "s", "Shipped":
    ## Preconditions.cs:265-282: pairs item minShipped, all must pass.
    value = true
    var i = 0
    while i + 1 < pre.args.len:
      let item = pre.args[i]
      let needed = parseIntArg(pre.args, i + 1, 0)
      if not ctx.shipped.hasKey(item) or ctx.shipped[item] < needed:
        value = false
        break
      i += 2
  of "a", "Tile":
    ## Preconditions.cs:612-643: pairs of x y tiles; standing on any matches.
    value = false
    var i = 0
    while i + 1 < pre.args.len:
      if ctx.tileX == parseIntArg(pre.args, i, -1) and
         ctx.tileY == parseIntArg(pre.args, i + 1, -1):
        value = true
        break
      i += 2
  of "r", "Random":
    ## Preconditions.cs:253-263: NextDouble() <= probability. The host feeds
    ## deterministic rolls so the evaluator stays pure; without a roll the
    ## check fails closed.
    if pre.args.len > 0 and randomIndex < randomRolls.len:
      var probability = 0.0
      try:
        probability = parseFloat(pre.args[0])
      except ValueError:
        probability = 0.0
      value = randomRolls[randomIndex] <= probability
      inc randomIndex
  else:
    value = false
  if pre.negated:
    not value
  else:
    value

proc preconditionsMet*(row: EventScriptRow, ctx: EventContext,
                       randomRolls: openArray[float] = []): bool =
  ## GameLocation.checkEventPrecondition (GameLocation.cs:16480-16504): the id
  ## must be unseen and every listed precondition must match. An empty id or
  ## "-1" disables the row.
  if row.eventId.len == 0 or row.eventId == "-1":
    return false
  ## checkEventPrecondition(check_seen = true) rejects an id already in either
  ## set (GameLocation.cs:16489): the saved set and the per-visit one.
  if ctx.eventsSeen.contains(row.eventId) or
     ctx.eventsSeenSinceLastLocationChange.contains(row.eventId):
    return false
  var randomIndex = 0
  for pre in row.preconditions:
    if not evaluatePrecondition(pre, ctx, randomRolls, randomIndex):
      return false
  true

proc splitScriptCommands(raw: string): seq[string] =
  ## Event.ParseCommands: slash-separated, quote aware.
  result = @[]
  var current = ""
  var quoted = false
  for ch in raw:
    if ch == '"':
      quoted = not quoted
      current.add ch
    elif ch == '/' and not quoted:
      result.add current
      current = ""
    else:
      current.add ch
  result.add current

proc isValidLocationEvent*(row: EventScriptRow): bool =
  ## GameLocation.IsValidLocationEvent (GameLocation.cs:15550-15565): a row
  ## only auto-triggers from checkForEvents when its key contains '/' or is an
  ## integer id, its script has at least the 3 header entries, and the second
  ## entry is "follow", a digit or '-'. Data/Events carries script-only keys
  ## like "itsagift" and "didntHear" without preconditions; without this gate
  ## the first such row (innocuous key, no preconditions) starts an empty
  ## event the moment a location loads.
  if '/' notin row.preconditionText:
    try:
      discard parseInt(row.eventId.strip)
    except ValueError:
      return false
  let parts = splitScriptCommands(row.script)
  if parts.len < 3:
    return false
  let text = parts[1].strip
  text == "follow" or
    (text.len > 0 and (text[0] in {'0'..'9'} or text[0] == '-'))

proc firstMatchingEvent*(events: EventsData, location: string,
                         ctx: EventContext,
                         randomRolls: openArray[float] = []):
    Option[EventScriptRow] =
  ## GameLocation.checkForEvents scans the location's table in order and
  ## starts the first row whose preconditions pass (GameLocation.cs:15651+),
  ## gated by IsValidLocationEvent (:15550-15565).
  for row in events.rowsForLocation(location):
    if isValidLocationEvent(row) and preconditionsMet(row, ctx, randomRolls):
      return some(row)
  none(EventScriptRow)

proc markEventSeen*(ctx: var EventContext, eventId: string) =
  ctx.eventsSeen.incl eventId

proc rowById*(events: EventsData, location, eventId: string):
    Option[EventScriptRow] =
  ## Look up one Data/Events row by its id inside a location. Used by
  ## fork/switchEvent, which name another event key of the current location
  ## (Event.DefaultCommands.Fork, Event.cs:1843-1855).
  for row in events.rowsForLocation(location):
    if row.eventId == eventId:
      return some(row)
  none(EventScriptRow)

proc anyRowById*(events: EventsData, eventId: string): Option[EventScriptRow] =
  ## Fallback lookup across every location, for scripts that fork into an
  ## event registered elsewhere.
  for location in events.order:
    for row in events.rowsForLocation(location):
      if row.eventId == eventId:
        return some(row)
  none(EventScriptRow)
