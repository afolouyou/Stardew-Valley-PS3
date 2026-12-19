## Wave 12 events lane: precondition coverage and event-VM fidelity.
##
## Fixtures are real scripts and real precondition keys copied from the staged
## data/events.json (each test names the location and event id), so the VM is
## exercised on the shapes the game actually ships instead of toy commands.
##
## Pure host tests: no PS3 toolchain, renderer or game assets required.

import std/[options, sets, strutils, tables, unittest]

import stardew_ps3/content/events_data
import stardew_ps3/sim/[event_commands, event_script]

proc newVm(script: string): EventVm =
  initEventVm("none/-1000 -1000/farmer 1 1 2/" & script,
              farmerTileX = 1, farmerTileY = 1)

proc newVmWithAbigail(script: string): EventVm =
  initEventVm("none/-1000 -1000/farmer 1 1 2 Abigail 3 3 2/" & script,
              farmerTileX = 1, farmerTileY = 1)

proc farmerTile(vm: EventVm): tuple[x, y: int] =
  let index = vm.findActor("farmer")
  (vm.actors[index].actorTileX, vm.actors[index].actorTileY)

proc pre(text: string): EventPrecondition =
  parseEventPrecondition(text)

proc eval(precondition: string, ctx: EventContext,
          rolls: openArray[float] = []): bool =
  var index = 0
  evaluatePrecondition(pre(precondition), ctx, rolls, index)

suite "wave12 event preconditions":
  test "host mail aliases Hn and Hl (Preconditions.cs:60-90)":
    var ctx = EventContext()
    ctx.mailReceived.incl "ccPantry"
    # Real key: Town 900553/.../Hn ccPantry/...
    check eval("Hn ccPantry", ctx)
    check not eval("Hn willyBoatFixed", ctx)
    # Real key: BusStop 9348571/Hl willyBoatFixed
    check eval("Hl willyBoatFixed", ctx)
    check not eval("Hl ccPantry", ctx)

  test "Skill compares the unmodified level (Preconditions.cs:757-770)":
    var ctx = EventContext()
    ctx.skills["Fishing"] = 2
    # Real key: Farm 980559/.../!Skill Fishing 1
    check eval("Skill Fishing 1", ctx)
    check not eval("Skill Fishing 3", ctx)
    check not eval("!Skill Fishing 1", ctx)

  test "X is !CommunityCenterOrWarehouseDone (Preconditions.cs:171-181)":
    var ctx = EventContext()
    # Real key: Forest 16253595/j 29/X
    check eval("X", ctx)
    ctx.communityCenterDone = true
    check not eval("X", ctx)
    check eval("C", ctx)

  test "C is also true once a finale event was seen (Preconditions.cs:155-170)":
    var ctx = EventContext()
    ctx.eventsSeen.incl "191393"
    check eval("C", ctx)
    check not eval("X", ctx)

  test "J and B answer the joja route and spouse bed":
    var ctx = EventContext()
    # Real key: Mountain 502261/J/w sunny/H (J after the CC finale).
    check not eval("J", ctx)
    ctx.jojaBundlesDone = true
    check eval("J", ctx)
    # Real key: Forest 3912132/.../B
    check not eval("B", ctx)
    ctx.spouseBed = true
    check eval("B", ctx)

  test "WorldState reads the active world-state ids (Preconditions.cs:93-105)":
    var ctx = EventContext()
    ctx.worldStates.incl "cc_Greenhouse"
    check eval("* cc_Greenhouse", ctx)
    check not eval("* cc_BoilerRoom", ctx)

  test "G forwards the whole query to the host engine":
    var ctx = EventContext()
    var received = ""
    ctx.gameStateQuery = proc (query: string): bool =
      received = query
      query.startsWith("!IS_PASSIVE_FESTIVAL_TODAY")
    # Real key: Beach 288847/.../G !IS_PASSIVE_FESTIVAL_TODAY SquidFest
    check eval("G !IS_PASSIVE_FESTIVAL_TODAY SquidFest", ctx)
    check received == "!IS_PASSIVE_FESTIVAL_TODAY SquidFest"
    ctx.gameStateQuery = nil
    check not eval("G !IS_PASSIVE_FESTIVAL_TODAY SquidFest", ctx)

  test "a real row key parses and its preconditions decide":
    let row = parseEventKey("3910974/f Shane 1700/e 3910975/p Shane")
    check row.eventId == "3910974"
    check row.preconditions.len == 3
    var ctx = EventContext()
    ctx.friendship["Shane"] = 1700
    ctx.npcsHere.incl "Shane"
    ctx.npcsVisible.incl "Shane"
    ctx.eventsSeen.incl "3910975"
    check preconditionsMet(row, ctx)
    ctx.friendship["Shane"] = 1699
    check not preconditionsMet(row, ctx)

suite "wave12 event VM command fidelity":
  test "showFrame with one argument targets the farmer (Event.cs:801-865)":
    # Real line from the Abigail mountain heart event.
    var vm = newVm("showFrame 98/message after")
    discard vm.stepEvent(16)
    let farmer = vm.actors[vm.findActor("farmer")]
    check farmer.frame == 98

  test "jump advances immediately instead of blocking (Event.cs:3089-3121)":
    var vm = newVm("jump farmer/message after")
    let effects = vm.stepEvent(16)
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
    check line == "after"
    check vm.phase == epWaitingDialogue

  test "positionOffset skips the following pause, as vanilla does":
    # Event.cs:2913-2945 increments CurrentCommand twice.
    var vm = newVm("positionOffset farmer 0 16/pause 99999/message after")
    let effects = vm.stepEvent(16)
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
    check line == "after"

  test "emote blocks until the emote animation ends":
    var vm = newVmWithAbigail("emote Abigail 16/message after")
    discard vm.stepEvent(16)
    check vm.phase == epWaitingPause
    var line = ""
    for effect in vm.stepEvent(1080):
      if effect.kind == efDialogue:
        line = effect.text
    check line == "after"

  test "emote with nextCommandImmediate does not wait":
    var vm = newVmWithAbigail("emote Abigail 16 true/message after")
    let effects = vm.stepEvent(16)
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
    check line == "after"

  test "a move naming an unknown actor is skipped, not a stall":
    # EventContext.LogErrorAndSkip (EventContext.cs:44-47).
    var vm = newVm("move Ghost 1 0 2/message after")
    let effects = vm.stepEvent(16)
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
    check line == "after"
    check vm.errors.len == 1

  test "end dialogue shows the final line before exiting":
    # Real line: FarmHouse 8675611/.../end dialogue Emily "No peeking!..."
    var vm = newVm("""end dialogue Emily "No peeking! You'll see the end result soon."""")
    let effects = vm.stepEvent(16)
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
    check line == "No peeking! You'll see the end result soon."
    check vm.phase == epWaitingDialogue
    vm.closeDialogue()
    check vm.phase == epAwaitingEnd

  test "end position moves the farmer before exiting":
    var vm = newVm("end position 12 9")
    discard vm.stepEvent(16)
    check vm.farmerTile == (12, 9)
    check vm.phase == epAwaitingEnd

  test "fork <key> is gated on specialEventVariable1 (Event.cs:1798-1830)":
    var vm = newVm("fork sub/message after")
    let effects = vm.stepEvent(16)
    check vm.requestScriptPending == false
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue:
        line = effect.text
    check line == "after"
    var gated = newVm("fork sub")
    gated.specialEventVariable1 = true
    discard gated.stepEvent(16)
    check gated.requestScriptPending

  test "answering a forkN question opens the matching fork":
    # Event.answerDialogue toggles specialEventVariable1 (Event.cs:12810-12817).
    var vm = newVm("""question fork1 "Pick#A#B"/fork branch/message after""")
    discard vm.stepEvent(16)
    check vm.phase == epWaitingQuestion
    vm.answerQuestion(1)
    check vm.specialEventVariable1
    discard vm.stepEvent(16)
    check vm.requestScriptPending
    var skipped = newVm("""question fork1 "Pick#A#B"/fork branch/message after""")
    discard skipped.stepEvent(16)
    skipped.answerQuestion(0)
    check not skipped.specialEventVariable1
    var line = ""
    for effect in skipped.stepEvent(16):
      if effect.kind == efDialogue:
        line = effect.text
    check line == "after"

  test "move with continueAfterMove still waits for the walk":
    var vm = newVm("move farmer 2 0 2 true/message after")
    let first = vm.stepEvent(16)
    var earlyLine = ""
    for effect in first:
      if effect.kind == efDialogue:
        earlyLine = effect.text
    check earlyLine == ""
    check vm.phase == epWaitingMove
    var lateLine = ""
    for effect in vm.stepEvent(2000):
      if effect.kind == efDialogue:
        lateLine = effect.text
    check lateLine == "after"
    check vm.farmerTile == (3, 1)

  test "doAction reports the script tile for the host action lookup":
    var vm = newVm("doAction 5 7")
    let effects = vm.stepEvent(16)
    check effects.len == 1
    check effects[0].kind == efDoAction
    check (effects[0].x, effects[0].y) == (5, 7)

suite "wave12 real event end to end":
  test "Abigail's rainy-lake heart event runs to its end command":
    ## Mountain "2/f Abigail 1000/w rainy/t 1200 1900/z winter" verbatim from
    ## data/events.json. Drives the VM like Event.Update: close every dialogue,
    ## answer questions, feed a full second per step so the long pauses finish.
    let script = """AbigailFlute/-1000 -1000/farmer 34 32 1 Abigail 47 31 2/skippable/ambientLight 160 140 10/specificTemporarySprite abbyAtLake/animate Abigail false true 612 16 17 18 19/viewport 46 31 clamp true/pause 17900/move farmer 13 0 0/stopMusic/playMusic rain/pause 500/stopAnimation Abigail/faceDirection Abigail 2/emote Abigail 16/speak Abigail "$q 32 null#@! Why are you out here in the rain?$7#$r 32 0 Event_Rain_1#Just doing some work#$r 32 50 Event_Rain_2#Enjoying the weather#$r 32 10 Event_Rain_3#I could ask you the same question"/faceDirection Abigail 1/pause 1250/speak Abigail "...I came here to spend some time alone.$8"/pause 1000/faceDirection farmer 1/pause 1600/faceDirection Abigail 2/speak Abigail "But I don't mind your company!"/pause 500/emote Abigail 40/speak Abigail "You're getting soaked... come stand under the tree."/move farmer -1 0 0/move farmer 0 -1 2/faceDirection Abigail 1/pause 3000/speak Abigail "It's impossible to describe this feeling... watching the curtains of rain whisper above a silent lake.$8"/pause 650/faceDirection farmer 1/pause 500/faceDirection farmer 2/pause 600/playSound dwop/showFrame 98/pause 500/faceDirection Abigail 3/emote Abigail 16/pause 800/speak Abigail "Hey! A mini-harp!$h#$b#You're full of surprises, @. I'm impressed."/faceDirection farmer 1/pause 900/emote farmer 56/faceDirection Abigail 3/pause 700/faceDirection Abigail 2/faceDirection farmer 2/pause 500/showFrame Abigail 16/pause 500/showFrame 98/pause 2000/playMusic AbigailFluteDuet/pause 1250/animate Abigail false true 612 16 17 18 19/animate farmer false true 308 99 98 98 99 100 100/pause 10000/viewport move 1 0 18000/pause 20000/globalFade/viewport -1000 -1000/pause 2000/end"""
    var vm = initEventVm(script, farmerTileX = 34, farmerTileY = 32,
                         farmerFacing = 1)
    var guard = 0
    while vm.phase notin {epAwaitingEnd, epDone} and guard < 2000:
      inc guard
      let effects = vm.stepEvent(1000)
      for effect in effects:
        case effect.kind
        of efDialogue:
          if vm.phase == epWaitingDialogue:
            vm.closeDialogue()
        of efQuestion:
          vm.answerQuestion(0)
        of efScriptRequest:
          vm.declineScriptRequest()
        else:
          discard
    check guard < 2000
    check vm.phase == epAwaitingEnd
    check vm.endBehavior == ""
    check vm.music == "AbigailFluteDuet"
    check vm.farmerTile == (46, 31)
    check vm.fadeAlpha == 255
    check vm.errors.len == 0
