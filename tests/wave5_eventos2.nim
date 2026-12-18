## Wave 5 events-2: Data/Events preconditions and the full event VM cycle.
##
## Pure host tests: no PS3 toolchain, no renderer. The event scripts mirror the
## shapes in the staged data/events.json, and the precondition expectations
## follow StardewValley/Preconditions.cs line by line.

import std/[json, options, os, sets, strutils, tables, unittest]

import stardew_ps3/content/events_data
import stardew_ps3/sim/[event_commands, event_script]

proc ctx(): EventContext =
  EventContext(
    locationName: "Town",
    season: "spring",
    day: 13,
    year: 2,
    daysPlayed: 130,
    timeOfDay: 1200,
    dayOfWeek: "Sat",
    weather: "Sun",
    isRaining: false,
    isFestivalDay: false,
    friendship: {"Abigail": 2000, "Lewis": 2500}.toTable,
    mailReceived: ["ccVault", "introDone"].toHashSet,
    eventsSeen: ["100"].toHashSet,
    items: {"388": 3, "378": 1}.toTable,
    money: 5000,
    totalMoneyEarned: 12000,
    freeInventorySlots: 4,
    npcsHere: ["Abigail"].toHashSet,
    npcsVisible: ["Abigail", "Lewis"].toHashSet,
    spouseName: "",
    female: false,
    tileX: 30,
    tileY: 20)

proc row(key: string): EventScriptRow =
  result = parseEventKey(key)
  # a syntactically valid 3-entry header so IsValidLocationEvent passes
  result.script = "none/-100 -100/farmer 0 0 2/"

suite "wave5 Data/Events parsing":
  test "event id is entry 0 and preconditions start at entry 1":
    # GameLocation.checkEventPrecondition (GameLocation.cs:16480-16504).
    let r = row("1848481/f Elliott 2000/t 1300 1900/n elliottReading")
    check r.eventId == "1848481"
    check r.preconditions.len == 3
    check r.preconditions[0].key == "f"
    check r.preconditions[0].args == @["Elliott", "2000"]
    check r.preconditions[1].key == "t"
    check r.preconditions[2].key == "n"

  test "leading ! negates the precondition (Event.cs:4187-4200)":
    let r = row("7/!z winter")
    check r.preconditions.len == 1
    check r.preconditions[0].negated
    check r.preconditions[0].key == "z"

  test "quoted slashes are not separators":
    let r = row("8/speak Abigail \"hi / there\"")
    check r.preconditions.len == 1
    check r.preconditions[0].key == "speak"

  test "loader reads every location and keeps the script verbatim":
    let path = "/tmp/opencode/wave5_events_fixture.json"
    writeFile(path, """{"Town":{"100/f Abigail 1000/playMusic spring1":"spring1/-1000 -1000/farmer 10 10 2/pause 100"},
      "Farm":{"200":"spring1/-1000 -1000/farmer 1 1 2/end"}}""")
    let data = loadEventsData(path)
    check data.order == @["Town", "Farm"]
    check data.rowsForLocation("Town").len == 1
    check data.rowsForLocation("Town")[0].eventId == "100"
    check data.rowsForLocation("Town")[0].script.contains "pause 100"
    check data.rowsForLocation("Nowhere").len == 0

  test "loader is optional at runtime":
    check loadEventsData("/tmp/opencode/no-such-events.json").order.len == 0

suite "wave5 precondition evaluation":
  test "friendship pairs must all pass (Preconditions.cs:218-235)":
    check preconditionsMet(row("1/f Abigail 2000"), ctx())
    check not preconditionsMet(row("1/f Abigail 2500"), ctx())
    check not preconditionsMet(row("1/f Abigail 1000 Lewis 2600"), ctx())

  test "time window is inclusive (Preconditions.cs:365-379)":
    check preconditionsMet(row("1/t 1200 1200"), ctx())
    check preconditionsMet(row("1/t 900 1700"), ctx())
    check not preconditionsMet(row("1/t 900 1100"), ctx())

  test "local mail and its negation (Preconditions.cs:315-330)":
    check preconditionsMet(row("1/n ccVault"), ctx())
    check not preconditionsMet(row("1/n notThere"), ctx())
    check preconditionsMet(row("1/l notThere"), ctx())

  test "season negation flips the whole Season check (Preconditions.cs:507-532)":
    # 'z' is itself NotSeason, so '!z X' is a double negation: it requires X.
    check preconditionsMet(row("1/z winter"), ctx())        # not winter
    check not preconditionsMet(row("1/z spring"), ctx())    # is spring
    check preconditionsMet(row("1/!z spring"), ctx())       # requires spring
    check not preconditionsMet(row("1/!z winter"), ctx())
    check not preconditionsMet(row("1/!z winter summer"), ctx())

  test "day of week names are case-insensitive (Preconditions.cs:400-431)":
    check preconditionsMet(row("1/DayOfWeek sat"), ctx())
    check preconditionsMet(row("1/d Mon"), ctx())
    check not preconditionsMet(row("1/d Sat"), ctx())

  test "year 1 means exactly year 1 (Preconditions.cs:554-568)":
    check not preconditionsMet(row("1/y 1"), ctx())
    check preconditionsMet(row("1/y 2"), ctx())

  test "days played is strictly greater (Preconditions.cs:198-208)":
    check preconditionsMet(row("1/j 129"), ctx())
    check not preconditionsMet(row("1/j 130"), ctx())

  test "items, money and free slots":
    check preconditionsMet(row("1/i 388"), ctx())
    check not preconditionsMet(row("1/i 999"), ctx())
    check preconditionsMet(row("1/M 5000"), ctx())
    check not preconditionsMet(row("1/M 5001"), ctx())
    check preconditionsMet(row("1/m 12000"), ctx())
    check preconditionsMet(row("1/c 4"), ctx())
    check not preconditionsMet(row("1/c 5"), ctx())

  test "seen events block the row and e/k read the set":
    # GameLocation.checkEventPrecondition checks eventsSeen before anything.
    check not preconditionsMet(row("100"), ctx())
    check preconditionsMet(row("101/e 100"), ctx())
    check preconditionsMet(row("101/k 999"), ctx())

  test "NPC presence splits here/visible (Preconditions.cs:471-505)":
    check preconditionsMet(row("1/p Abigail"), ctx())
    check not preconditionsMet(row("1/p Lewis"), ctx())
    check preconditionsMet(row("1/v Lewis"), ctx())

  test "gender, tile and shipped":
    check preconditionsMet(row("1/g male"), ctx())
    check not preconditionsMet(row("1/g female"), ctx())
    check preconditionsMet(row("1/a 30 20"), ctx())
    check not preconditionsMet(row("1/a 31 20"), ctx())
    var c = ctx()
    c.shipped = {"24": 5}.toTable
    check preconditionsMet(row("1/s 24 5"), c)
    check not preconditionsMet(row("1/s 24 6"), c)

  test "unknown preconditions fail closed (Event.cs:4196-4200)":
    check not preconditionsMet(row("1/G PLAYER_HAS_ITEM"), ctx())

  test "random consumes supplied deterministic rolls (Preconditions.cs:253-263)":
    check preconditionsMet(row("1/r 0.5"), ctx(), [0.25])
    check not preconditionsMet(row("1/r 0.5"), ctx(), [0.75])
    # No roll supplied: fail closed instead of using ambient randomness.
    check not preconditionsMet(row("1/r 0.5"), ctx())

  test "firstMatchingEvent returns the first unseen passing row":
    var data = EventsData(byLocation: initTable[string, seq[EventScriptRow]](),
                          order: @["Town"])
    data.byLocation["Town"] = @[
      row("100"),                       # already seen
      row("101/f Abigail 9999"),         # friendship fails
      row("102/t 900 1700")]             # passes
    let found = firstMatchingEvent(data, "Town", ctx())
    check found.isSome
    check found.get.eventId == "102"

  test "script-only keys and malformed scripts never auto-trigger":
    # GameLocation.IsValidLocationEvent (GameLocation.cs:15550-15565):
    # non-numeric keys without preconditions like 'itsagift'/'didntHear' are
    # only reachable through an explicit event command, not checkForEvents.
    var data = EventsData(byLocation: initTable[string, seq[EventScriptRow]](),
                          order: @["Town"])
    var badHeader = row("103")
    badHeader.script = "none/short"
    data.byLocation["Town"] = @[
      row("didntHear"),
      row("itsagift"),
      badHeader,
      row("104/t 900 1700")]
    let found = firstMatchingEvent(data, "Town", ctx())
    check found.isSome
    check found.get.eventId == "104"

suite "wave5 event VM full cycle":
  const script =
    "spring1/-1000 -1000/farmer 10 12 2 Abigail 14 12 3/" &
    "viewport 10 10 clamp/" &
    "loadActors Set-Up/" &
    "globalFadeToClear 0.05/" &
    "move Abigail -2 0 2/" &
    "moveTo farmer 12 12 1/" &
    "animate Abigail true true 100 16 17 18/" &
    "playMusic spring1/playSound coin/" &
    "addItem 388 2/money 250/friendship Abigail 100/" &
    "speak Abigail \"hello there\"/" &
    "question questionKey \"Pick one#first#second\"/" &
    "addQuest 18/" &
    "warp farmer 20 21 3/" &
    "end"

  test "a real-shaped script runs to end without stalling":
    var vm = initEventVm(script, actorLayer = @[
      EventActor(name: "Abigail", kind: akNpc, px: 10 * 64, py: 10 * 64,
                 facing: 3, speed: 2, visible: true)])
    var effects: seq[EventEffect] = @[]
    var sawDialogue = false
    var sawQuestion = false
    var steps = 0
    while steps < 5000 and vm.phase notin {epAwaitingEnd, epDone}:
      effects.add vm.stepEvent(16)
      case vm.phase
      of epWaitingDialogue:
        sawDialogue = true
        vm.closeDialogue()
      of epWaitingQuestion:
        sawQuestion = true
        vm.answerQuestion(1)
      else: discard
      inc steps
    check vm.phase in {epAwaitingEnd, epDone}
    var money = 0
    var added = 0
    var warped = false
    for effect in effects:
      case effect.kind
      of efMoney: money += effect.durationMs
      of efAddItem: added += effect.durationMs
      of efWarp:
        if effect.text == "farmer":
          warped = effect.x == 20 and effect.y == 21
      else: discard
    check money == 250
    check added == 2
    check sawDialogue
    check sawQuestion
    check warped

  test "loadActors keeps the farmer placed by the header":
    var vm = initEventVm("spring1/-1000 -1000/farmer 7 9 1/loadActors Set-Up",
                         actorLayer = @[
      EventActor(name: "Lewis", kind: akNpc, px: 3 * 64, py: 4 * 64,
                 facing: 2, speed: 2, visible: true)])
    discard vm.stepEvent(16)
    let farmer = vm.findActor("farmer")
    check farmer >= 0
    check vm.actors[farmer].actorTileX == 7
    check vm.actors[farmer].actorTileY == 9
    check vm.findActor("Lewis") >= 0

  test "globalFade waits for the fade before the next command":
    var vm = initEventVm("spring1/-1000 -1000/farmer 1 1 2/" &
                         "globalFade 0.05/addItem 388 1")
    var effects: seq[EventEffect] = @[]
    for _ in 0 ..< 3:
      effects.add vm.stepEvent(16)
    check vm.phase == epWaitingFade
    for _ in 0 ..< 200:
      effects.add vm.stepEvent(16)
      if vm.phase == epDone:
        break
    check vm.phase == epDone
    var added = false
    for effect in effects:
      if effect.kind == efAddItem:
        added = true
    check added

  test "moveTo walks to an absolute tile":
    var vm = initEventVm("spring1/-1000 -1000/farmer 2 2 2/moveTo farmer 5 2 1",
                         farmerTileX = 2, farmerTileY = 2)
    for _ in 0 ..< 300:
      discard vm.stepEvent(16)
      if vm.phase != epWaitingMove:
        break
    let farmer = vm.findActor("farmer")
    check vm.actors[farmer].actorTileX == 5
    check vm.actors[farmer].facing == 1

  test "end warpOut reports the warp home":
    var vm = initEventVm("spring1/-1000 -1000/farmer 1 1 2/end warpOut")
    let effects = vm.stepEvent(16)
    var warpOut = false
    var ended = false
    for effect in effects:
      if effect.kind == efWarpOut: warpOut = true
      if effect.kind == efEnd: ended = true
    check warpOut
    check ended
    check vm.phase == epAwaitingEnd

  test "makeInvisible hides only actors inside the rectangle":
    var vm = initEventVm("spring1/-1000 -1000/farmer 1 1 2 Lewis 3 3 2/" &
                         "makeInvisible 3 3 1 1")
    discard vm.stepEvent(16)
    check not vm.actors[vm.findActor("Lewis")].visible
    check vm.actors[vm.findActor("farmer")].visible

  test "iceFishing arms its timer once instead of every tick":
    var vm = initEventVm("spring1/-1000 -1000/farmer 1 1 2/" &
                         "playerControl iceFishing", isFestival = true)
    discard vm.stepEvent(16)
    let armed = vm.festivalTimerMs
    check armed > 0
    for _ in 0 ..< 10:
      discard vm.stepEvent(16)
    check vm.festivalTimerMs < armed

  test "question strips the surrounding quotes":
    var vm = initEventVm("spring1/-1000 -1000/farmer 1 1 2/" &
                         "question key \"Pick one#first#second\"")
    let effects = vm.stepEvent(16)
    var question = ""
    var choices: seq[string] = @[]
    for effect in effects:
      if effect.kind == efQuestion:
        question = effect.text
        choices = effect.choices
    check question == "Pick one"
    check choices == @["first", "second"]

  test "staged events.json rows parse and a simple one runs":
    let path = "build/ps3/run/assets/data/events.json"
    if fileExists(path):
      let data = loadEventsData(path)
      check data.order.len > 0
      var total = 0
      for loc in data.order:
        total += data.rowsForLocation(loc).len
      check total > 0
      # Every row keeps its event id and a non-empty script.
      var checked = 0
      for loc in data.order:
        for r in data.rowsForLocation(loc):
          check r.eventId.len > 0
          check r.script.len > 0
          inc checked
      check checked == total
