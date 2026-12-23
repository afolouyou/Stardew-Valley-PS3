## Wave 16: Town bulletin board (Billboard.cs) state machine and action parse.

import std/[strutils, unittest]

import bones_rhi
import stardew_ps3/content/actions
import stardew_ps3/render/billboard_view
import stardew_ps3/sim/calendar
import stardew_ps3/ui/billboard_ui

suite "wave16 billboard":
  test "Town Billboard tile action parses both pages":
    # GameLocation.cs:9810-9811: "Billboard 1" is the calendar and
    # "Billboard 3" the daily quest board.
    let calendar = parseMapAction("Billboard 1")
    check calendar.kind == mapActionBillboard
    check calendar.targetName == "1"
    let daily = parseMapAction("Billboard 3")
    check daily.kind == mapActionBillboard
    check daily.targetName == "3"
    # A bare action argument defaults to the calendar.
    check parseMapAction("Billboard").targetName == "1"

  test "calendar collects events per day and builds hover text":
    var state: BillboardState
    state.openCalendar(Spring, 1, 7)
    state.addEvent(7, birthdayEvent("Lewis"))
    state.addEvent(7, festivalEvent("Egg Festival"))
    state.addEvent(14, birthdayEvent("Haley"))
    check state.days[6].events.len == 2
    check state.days[13].events.len == 1
    check state.days[0].events.len == 0
    check state.hoverText(7) == "Lewis' Birthday\nEgg Festival"
    check state.hoverText(14) == "Haley's Birthday"
    check state.hoverText(1) == ""
    check state.hasEvent(7, bekFestival)
    check not state.hasEvent(7, bekWedding)
    # Out-of-month days are ignored, never crash.
    state.addEvent(0, festivalEvent("x"))
    state.addEvent(29, festivalEvent("x"))
    check state.days[0].events.len == 0
    check state.days[27].events.len == 0

  test "calendar cursor starts on today and clamps at the grid edges":
    var state: BillboardState
    state.openCalendar(Fall, 2, 5)
    check state.cursor == 4
    discard handle(state, BillboardInput(up: true))
    check state.cursor == 4           # top row has no up neighbour
    discard handle(state, BillboardInput(down: true))
    check state.cursor == 11
    discard handle(state, BillboardInput(right: true))
    check state.cursor == 12
    discard handle(state, BillboardInput(left: true))
    check state.cursor == 11
    discard handle(state, BillboardInput(up: true))
    check state.cursor == 4
    # Walk to the first column and check the left clamp.
    discard handle(state, BillboardInput(left: true))
    discard handle(state, BillboardInput(left: true))
    discard handle(state, BillboardInput(left: true))
    discard handle(state, BillboardInput(left: true))
    check state.cursor == 0
    discard handle(state, BillboardInput(left: true))
    check state.cursor == 0
    # Bottom row has no down neighbour.
    for _ in 0 ..< 4:
      discard handle(state, BillboardInput(down: true))
    check state.cursor == 21
    discard handle(state, BillboardInput(down: true))
    check state.cursor == 21

  test "calendar closes on back":
    var state: BillboardState
    state.openCalendar(Spring, 1, 1)
    check handle(state, BillboardInput(back: true)) == bbaClose
    check not state.open

  test "daily quest page accepts once":
    var state: BillboardState
    state.openDailyQuest(DailyQuest(kind: dqkFishing, title: "Fishing",
                                    objective: "0/3 Fish caught"),
                         accepted = false)
    check handle(state, BillboardInput(confirm: true)) == bbaAccept
    # The host marks it accepted after adding the journal entry.
    state.dailyAccepted = true
    check handle(state, BillboardInput(confirm: true)) == bbaNone
    check handle(state, BillboardInput(back: true)) == bbaClose
    check not state.open
    # An empty board has nothing to accept.
    state.openDailyQuest(DailyQuest(kind: dqkNone), accepted = false)
    check handle(state, BillboardInput(confirm: true)) == bbaNone

  test "quest of the day type roll is deterministic":
    # Regression vectors for Utility.getQuestOfTheDay's
    # CreateDaySaveRandom(100.0, DaysPlayed * 777) roll
    # (Utility.cs:3197-3245).
    check dailyQuestKind(1, 1, 120, 15, false) == dqkNone  # DaysPlayed <= 1
    check dailyQuestKind(2, 1, 120, 15, false) == dqkSocialize
    check dailyQuestKind(2, 12345, 120, 15, false) == dqkFishing
    check dailyQuestKind(2, 987654321, 120, 15, false) == dqkItemDelivery
    check dailyQuestKind(10, 987654321, 120, 15, false) == dqkFishing
    check dailyQuestKind(50, 987654321, 120, 15, false) == dqkResourceCollection
    check dailyQuestKind(100, 987654321, 120, 15, false) == dqkSlayMonster
    # A Monday with a SocializeQuest already in the journal posts a delivery
    # quest instead (Utility.cs:3222-3240). Day 15 is Monday (15 mod 7 = 1).
    let monday = dailyQuestKind(2, 1, 120, 15, true)
    check monday == dqkItemDelivery or monday == dqkNone

  test "wrapText keeps every line inside the column limit":
    let lines = wrapText("the quick brown fox jumps over the lazy dog", 12)
    check lines.len > 1
    for line in lines:
      check line.len <= 12
    # A single long word is hard-split instead of overflowing.
    let long = wrapText("abcdefghijklmnop", 5)
    check long == @["abcde", "fghij", "klmno", "p"]
    check wrapText("a\nb", 5) == @["a", "b"]

  test "calendar and daily pages stay inside the command budget":
    var cmds: array[256, RhiCmd]
    var calendarView = BillboardView(
      screenWidth: 1280, screenHeight: 720, mode: bmCalendar,
      seasonLabel: "Spring", year: 1, dayOfMonth: 5, cursor: 4,
      detail: @["Lewis' Birthday"])
    calendarView.days[4].events.add birthdayEvent("Lewis")
    let drawn = drawBillboard(addr cmds[0], 0, 256, calendarView)
    check drawn > 0
    check drawn <= 256
    # A full buffer must never be overrun: the returned count is capped.
    let tiny = drawBillboard(addr cmds[0], 0, 4, calendarView)
    check tiny <= 4
    # The daily page emits too, even with no posted quest.
    let daily = drawBillboard(addr cmds[0], 0, 256, BillboardView(
      screenWidth: 1280, screenHeight: 720, mode: bmDailyQuest,
      daily: DailyQuest(kind: dqkNone)))
    check daily > 0
    check daily <= 256
