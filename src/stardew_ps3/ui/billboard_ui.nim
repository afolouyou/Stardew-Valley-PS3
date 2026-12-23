## Pure state for the Town bulletin board (StardewValley.Menus/Billboard).
##
## Vanilla opens two different menus from the same board
## (GameLocation.cs:9810-9811): "Billboard 1" is the month calendar with the
## season, year, birthdays, festivals and weddings (Billboard.cs:156-337) and
## "Billboard 3" is the "Help Wanted" board with the quest of the day
## (Billboard.cs:156-337, :440-500).
##
## This module keeps the state machine free of RSX, of the save and of the
## content tables: the host resolves real data (birthdays, festival dates,
## wedding dates, quest generation) and hands the rows in. render/billboard_view
## paints it.

import std/[strutils]
import ../sim/[calendar, rng]

const
  CalendarDays* = 28

type
  BillboardEventKind* = enum
    bekBirthday
    bekFestival
    bekWedding
    bekFishingDerby
    bekBookseller

  BillboardEvent* = object
    kind*: BillboardEventKind
    ## Already-resolved display line ("Abigail's Birthday", "Egg Festival",
    ## "Alex and Haley's Wedding", ...).
    label*: string

  BillboardDay* = object
    events*: seq[BillboardEvent]

  BillboardMode* = enum
    bmCalendar     ## "Billboard 1"
    bmDailyQuest   ## "Billboard 3"

  BillboardInput* = object
    up*, down*, left*, right*: bool
    confirm*, back*: bool

  BillboardAction* = enum
    bbaNone
    bbaChanged
    bbaClose
    bbaAccept      ## Cross on the daily board: accept the quest of the day

  DailyQuestKind* = enum
    ## The classes Utility.getQuestOfTheDay can return (Utility.cs:3195-3246).
    dqkNone
    dqkItemDelivery
    dqkResourceCollection
    dqkFishing
    dqkSlayMonster
    dqkSocialize

  DailyQuest* = object
    kind*: DailyQuestKind
    title*: string
    description*: string
    objective*: string
    targetNpc*: string
    ## Display label for targetNpc (internal names drive quest matching, the
    ## label drives the text, e.g. "Abigail" -> "Abigail").
    targetLabel*: string
    itemId*: string
    ## Monster name for dqkSlayMonster ("Green Slime", ...).
    monsterName*: string
    required*: int
    reward*: int

  BillboardState* = object
    ## Runtime only; never serialized.
    open*: bool
    mode*: BillboardMode
    season*: Season
    year*: int
    dayOfMonth*: int
    ## One entry per day of the month, index day-1.
    days*: array[CalendarDays, BillboardDay]
    ## Selected day-1 on the calendar page.
    cursor*: int
    daily*: DailyQuest
    dailyAccepted*: bool

proc seasonTitle*(season: Season): string =
  ## Utility.getSeasonNameFromNumber (Utility.cs:2498-2515) capitalizes the
  ## enum name; Season's $ is already capitalized.
  $season

proc birthdayEvent*(name: string): BillboardEvent =
  ## Billboard.cs:262-265: Strings\UI:Billboard_Birthday = "{0}'s Birthday",
  ## except names ending in 's' which use "{0}' Birthday".
  let suffix = if name.endsWith("s"): "' Birthday" else: "'s Birthday"
  BillboardEvent(kind: bekBirthday, label: name & suffix)

proc festivalEvent*(name: string): BillboardEvent =
  ## Billboard.cs:213-217: the Data/Festivals/<id> "name" field.
  BillboardEvent(kind: bekFestival, label: name)

proc weddingEvent*(a, b: string): BillboardEvent =
  ## Billboard.cs:325-327: Strings\UI:Calendar_Wedding = "{0} and {1}'s
  ## Wedding".
  BillboardEvent(kind: bekWedding, label: a & " and " & b & "'s Wedding")

proc fishingDerbyEvent*(name: string): BillboardEvent =
  ## Billboard.cs:231-241: Trout Derby (summer 20-21) and SquidFest
  ## (winter 12-13).
  BillboardEvent(kind: bekFishingDerby, label: name)

proc booksellerEvent*(name = "Bookseller"): BillboardEvent =
  ## Billboard.cs:243-247 with Strings\1_6_Strings:Bookseller.
  BillboardEvent(kind: bekBookseller, label: name)

proc addEvent*(state: var BillboardState, day: int, event: BillboardEvent) =
  ## Day is 1-based like the calendar grid (Billboard.cs:203-220).
  if day < 1 or day > CalendarDays:
    return
  state.days[day - 1].events.add event

proc openCalendar*(state: var BillboardState, season: Season, year,
                   dayOfMonth: int) =
  state.open = true
  state.mode = bmCalendar
  state.season = season
  state.year = year
  state.dayOfMonth = dayOfMonth
  state.days = default(array[CalendarDays, BillboardDay])
  state.cursor = max(0, min(CalendarDays - 1, dayOfMonth - 1))

proc openDailyQuest*(state: var BillboardState, quest: DailyQuest,
                     accepted: bool) =
  state.open = true
  state.mode = bmDailyQuest
  state.daily = quest
  state.dailyAccepted = accepted

proc closeBillboard*(state: var BillboardState) =
  state.open = false

proc hoverText*(state: BillboardState, day: int): string =
  ## BillboardDay.HoverText (Billboard.cs:80-98): one DisplayName per line,
  ## trimmed.
  if day < 1 or day > CalendarDays:
    return ""
  var lines: seq[string]
  for event in state.days[day - 1].events:
    lines.add event.label
  lines.join("\n").strip

proc hasEvent*(state: BillboardState, day: int,
               kind: BillboardEventKind): bool =
  if day < 1 or day > CalendarDays:
    return false
  for event in state.days[day - 1].events:
    if event.kind == kind:
      return true

proc handle*(state: var BillboardState, input: BillboardInput): BillboardAction =
  ## One tick of menu input. Menus act on press edges, never on held
  ## directions (Game1.cs:4885).
  if not state.open:
    return bbaNone
  if input.back:
    state.closeBillboard()
    return bbaClose
  case state.mode
  of bmCalendar:
    # ClickableComponent neighbours (Billboard.cs:206-214): the grid does not
    # wrap at its edges and the bottom row has no down neighbour.
    var moved = false
    if input.up and state.cursor >= 7:
      state.cursor -= 7
      moved = true
    elif input.down and state.cursor + 7 < CalendarDays:
      state.cursor += 7
      moved = true
    elif input.left and state.cursor mod 7 != 0:
      dec state.cursor
      moved = true
    elif input.right and state.cursor mod 7 != 6:
      inc state.cursor
      moved = true
    if moved: bbaChanged else: bbaNone
  of bmDailyQuest:
    if input.confirm and not state.dailyAccepted and
       state.daily.kind != dqkNone:
      return bbaAccept
    bbaNone

proc dailyQuestKind*(daysPlayed: int, uniqueIdForThisGame: uint64,
                     deepestMineLevel: int, dayOfMonth: int,
                     hasSocializeQuest: bool): DailyQuestKind =
  ## Utility.getQuestOfTheDay's type roll (Utility.cs:3197-3245). The RNG is
  ## CreateDaySaveRandom(100.0, DaysPlayed * 777) and every threshold is
  ## checked in the same order.
  if daysPlayed <= 1:
    return dqkNone
  var rng = createDaySaveRandom(uint32(daysPlayed), uniqueIdForThisGame,
                                100.0, float64(daysPlayed * 777))
  let roll = rng.nextDouble()
  if roll < 0.08:
    return dqkResourceCollection
  if roll < 0.2 and deepestMineLevel > 0 and daysPlayed > 5:
    return dqkSlayMonster
  if roll < 0.5:
    return dqkNone
  if roll < 0.6:
    return dqkFishing
  # Game1.shortDayNameFromDayOfSeason is "Mon" exactly when day mod 7 == 1
  # (Game1.cs:10401-10414, .NET Sunday = 0).
  if roll < 0.66 and dayOfMonth mod 7 == 1:
    if hasSocializeQuest:
      return dqkItemDelivery
    return dqkSocialize
  dqkItemDelivery

proc wrapText*(text: string, columns: int): seq[string] =
  ## Greedy word wrap used by the daily-quest page; a word longer than the
  ## column count is hard-split so it can never overflow the panel.
  let width = max(1, columns)
  for raw in text.splitLines():
    var remaining = raw
    if remaining.len == 0:
      result.add ""
      continue
    while remaining.len > width:
      var cut = remaining.rfind(' ', 0, width)
      if cut <= 0:
        cut = width
      result.add remaining[0 ..< cut].strip(leading = false, trailing = true)
      remaining = remaining[cut .. ^1].strip(leading = true, trailing = false)
    result.add remaining
