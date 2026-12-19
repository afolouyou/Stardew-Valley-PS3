## Wave 9 event lane 4: typed eventsSeen persistence, per-visit event set and
## the answer-dependent parts of the event VM (quickQuestion logic, fork
## questions, eventSeen/markEventSeen).

import std/[options, sets, strutils, tables, unittest]

from std/private/oscommon import fileExists

import stardew_ps3/save_xml
import stardew_ps3/content/events_data
import stardew_ps3/sim/[event_commands, event_script]

const saveFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Abigail</name><money>1250</money><eventsSeen><string>100</string><string>200</string></eventsSeen><unknownPlayerField keep="yes">x</unknownPlayerField></player><dayOfMonth>5</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""

proc newVm(script: string): EventVm =
  initEventVm("none/-1000 -1000/farmer 1 1 2/" & script, farmerTileX = 1,
              farmerTileY = 1)

proc runUntilQuestion(vm: var EventVm): int =
  var guard = 0
  while vm.phase != epWaitingQuestion and vm.phase != epDone and guard < 2000:
    discard vm.stepEvent(16)
    inc guard
  guard

suite "wave9 eventsSeen persistence":
  test "the saved eventsSeen set loads typed":
    let save = loadSaveXml(saveFixture)
    check save.state.farmer.eventsSeen == ["100", "200"].toHashSet

  test "an untouched save keeps its eventsSeen bytes":
    let save = loadSaveXml(saveFixture)
    check save.toXml() == saveFixture

  test "a new event id is written and reloads":
    let save = loadSaveXml(saveFixture)
    save.state.farmer.eventsSeen.incl "333"
    let written = save.toXml()
    check "<eventsSeen><string>100</string><string>200</string><string>333</string></eventsSeen>" in written
    check loadSaveXml(written).state.farmer.eventsSeen ==
      ["100", "200", "333"].toHashSet

  test "removing an id only touches the eventsSeen node":
    let save = loadSaveXml(saveFixture)
    save.state.farmer.eventsSeen.excl "100"
    let written = save.toXml()
    check "<string>100</string>" notin written
    check "<unknownPlayerField keep=\"yes\">x</unknownPlayerField>" in written
    check loadSaveXml(written).state.farmer.eventsSeen == ["200"].toHashSet

suite "wave9 per-visit event set":
  test "an event seen in this visit is not offered again":
    # GameLocation.checkEventPrecondition tests both sets (GameLocation.cs:16489).
    var ctx = EventContext(eventsSeen: initHashSet[string](),
                           eventsSeenSinceLastLocationChange: ["100"].toHashSet)
    let row = parseEventKey("100")
    check not preconditionsMet(row, ctx)
    ctx.eventsSeenSinceLastLocationChange = initHashSet[string]()
    check preconditionsMet(row, ctx)
    ctx.eventsSeen = ["100"].toHashSet
    check not preconditionsMet(row, ctx)

suite "wave9 event VM answers":
  test "quickQuestion splices the chosen answer logic":
    # Event.answerDialogue (Event.cs:12817-12822): answer logic commands are
    # separated by '\' and inserted after the question.
    var vm = newVm("quickQuestion Question?#Yes#No(break)message yesLogic\\message second(break)message noLogic/end")
    discard runUntilQuestion(vm)
    check vm.phase == epWaitingQuestion
    vm.answerQuestion(0)
    var lines: seq[string] = @[]
    var guard = 0
    while vm.phase != epDone and guard < 2000:
      for effect in vm.stepEvent(16):
        if effect.kind == efDialogue:
          lines.add effect.text
      if vm.phase == epWaitingDialogue:
        vm.closeDialogue()
      inc guard
    check lines == @["yesLogic", "second"]

  test "the other quickQuestion answer runs only its own logic":
    var vm = newVm("quickQuestion Question?#Yes#No(break)message yesLogic(break)message noLogic/end")
    discard runUntilQuestion(vm)
    vm.answerQuestion(1)
    var lines: seq[string] = @[]
    var guard = 0
    while vm.phase != epDone and guard < 2000:
      for effect in vm.stepEvent(16):
        if effect.kind == efDialogue:
          lines.add effect.text
      if vm.phase == epWaitingDialogue:
        vm.closeDialogue()
      inc guard
    check lines == @["noLogic"]

  test "a fork question toggles specialEventVariable1":
    # Event.answerDialogue (Event.cs:12810-12817).
    var vm = newVm("question fork1 Question?#A#B/end")
    discard runUntilQuestion(vm)
    check not vm.specialEventVariable1
    vm.answerQuestion(1)
    check vm.specialEventVariable1

  test "eventSeen naming the running event clears markEventSeen":
    # Event.DefaultCommands.EventSeen (Event.cs:3684-3689) and exitEvent
    # (:4746-4754).
    var vm = newVm("eventSeen 5/eventSeen 6 false/end")
    vm.eventId = "5"
    var guard = 0
    while vm.phase != epDone and guard < 200:
      discard vm.stepEvent(16)
      inc guard
    check not vm.markEventSeen
    check vm.eventId == "5"

suite "wave9 real event data":
  test "a real heart event runs to the end through the VM":
    let path = "build/ps3/run/assets/data/events.json"
    if not fileExists(path):
      echo "  [SKIP] missing ", path
    else:
      let data = loadEventsData(path)
      var chosen: Option[EventScriptRow] = none(EventScriptRow)
      for location in data.order:
        for row in data.rowsForLocation(location):
          if chosen.isSome:
            break
          let lowered = row.script.toLowerAscii
          # A town heart event: friendship precondition, a bounded script and
          # no minigame/cutscene takeover this lane does not run.
          if row.eventId.len > 0 and '/' in row.preconditionText and
             row.preconditionText.contains("/f "):
            if row.script.len < 4000 and lowered.contains("/end") and
               not lowered.contains("cutscene") and
               not lowered.contains("minigame") and
               not lowered.contains("updateminigame"):
              chosen = some(row)
      check chosen.isSome
      if chosen.isSome:
        let row = chosen.get
        var vm = initEventVm(row.script, farmerTileX = 5, farmerTileY = 5)
        vm.eventId = row.eventId
        var guard = 0
        var answers = 0
        while vm.phase notin {epAwaitingEnd, epDone} and guard < 200000:
          let effects = vm.stepEvent(16)
          case vm.phase
          of epWaitingDialogue:
            vm.closeDialogue()
          of epWaitingQuestion:
            vm.answerQuestion(0)
            inc answers
          of epWaitingScript:
            var key = ""
            for effect in effects:
              if effect.kind == efScriptRequest:
                key = effect.text
            let target = data.anyRowById(key)
            if target.isSome:
              vm.supplyScript(target.get.script)
            else:
              vm.declineScriptRequest("test: no row " & key)
          of epWaitingLocation:
            vm.confirmLocationChange()
          of epPlayerControl:
            vm.endPlayerControl()
          else: discard
          inc guard
        check vm.phase in {epAwaitingEnd, epDone}
        check vm.errors.len == 0
