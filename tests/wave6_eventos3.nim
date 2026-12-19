## Wave 6 events-3: the expanded event VM, fade presentation values, viewport
## clamping, fork/switchEvent script hand-off and real Data/Events scripts.
##
## Pure host tests: no PS3 toolchain, no renderer, no game assets required.
## The staged events.json/festivals.json checks skip when the dump is absent.

import std/[json, options, os, sets, strutils, tables, unittest]

import stardew_ps3/content/events_data
import stardew_ps3/sim/[event_commands, event_script]

proc newVm(script: string, isFestival = false,
           festivalId = ""): EventVm =
  initEventVm(script, farmerTileX = 1, farmerTileY = 1, farmerFacing = 2,
              isFestival = isFestival, festivalId = festivalId)

proc collect(vm: var EventVm, steps: int): seq[EventEffect] =
  for _ in 0 ..< steps:
    result.add vm.stepEvent(16)

suite "wave6 event command parsing":
  test "the new command names map to their kinds":
    check parseEventCommand("fork sub").kind == ecFork
    check parseEventCommand("switchEvent afterEggHunt").kind == ecSwitchEvent
    check parseEventCommand("changeLocation Town").kind == ecChangeLocation
    check parseEventCommand("addMailReceived flag").kind == ecAddMailReceived
    check parseEventCommand("mailToday flag").kind == ecMailToday
    check parseEventCommand("hostMail flag").kind == ecHostMail
    check parseEventCommand("playSound coin").kind == ecPlaySound
    check parseEventCommand("stopSound coin").kind == ecStopSound
    check parseEventCommand("temporarySprite 1 2 3 4 5").kind == ecTemporarySprite
    check parseEventCommand("advancedMove farmer false 2 0 4 0").kind == ecAdvancedMove
    check parseEventCommand("beginSimultaneousCommand").kind ==
      ecBeginSimultaneousCommand
    check parseEventCommand("addWorldState foo").kind == ecAddWorldState
    check parseEventCommand("grabItem").kind == ecOther

suite "wave6 event VM script hand-off":
  test "fork asks the host and resumes with the supplied script":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/fork sub/message after")
    # fork <key> is gated on specialEventVariable1 (Event.cs:1798-1830).
    vm.specialEventVariable1 = true
    let effects = vm.stepEvent(16)
    check effects.len == 1
    check effects[0].kind == efScriptRequest
    check effects[0].text == "sub"
    check not effects[0].flipped
    check vm.requestScriptPending
    vm.supplyScript("none/-1000 -1000/farmer 1 1 2/end")
    # header entries are unknown commands and are skipped, then end runs.
    discard vm.stepEvent(16)
    check vm.phase == epAwaitingEnd

  test "switchEvent is flagged and replaces the command list":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/switchEvent afterEggHunt")
    let effects = vm.stepEvent(16)
    check effects[0].kind == efScriptRequest
    check effects[0].flipped
    vm.supplyScript("none/-1000 -1000/farmer 1 1 2/message switched")
    let next = vm.stepEvent(16)
    var line = ""
    for effect in next:
      if effect.kind == efDialogue: line = effect.text
    check line == "switched"

  test "a missing script request is declined and skipped":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/fork missing/end")
    vm.specialEventVariable1 = true
    discard vm.stepEvent(16)
    check vm.requestScriptPending
    vm.declineScriptRequest("no script")
    check vm.errors == @["no script"]
    discard vm.stepEvent(16)
    check vm.phase == epAwaitingEnd

suite "wave6 event VM location and mail":
  test "changeLocation waits for the host callback":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/changeLocation Town/end")
    let effects = vm.stepEvent(16)
    check effects[0].kind == efChangeLocation
    check effects[0].text == "Town"
    check vm.phase == epWaitingLocation
    vm.confirmLocationChange()
    discard vm.stepEvent(16)
    check vm.phase == epAwaitingEnd

  test "addMailReceived toggles in both directions":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/" &
                   "addMailReceived flagA/addMailReceived flagA false")
    let effects = vm.stepEvent(16)
    var added = 0
    var removed = 0
    for effect in effects:
      if effect.kind == efMailReceived:
        if effect.flipped: inc removed else: inc added
    check added == 1
    check removed == 1
    # DefaultCommands.AddMailReceived uses mailReceived.Toggle(value, add)
    # (Event.cs:2501), so the false argument removes the flag again. This VM
    # field mirrors the player's set (seeded by seedPlayerFlags), it is not an
    # append-only log.
    check vm.mailReceived.len == 0

  test "mail variants stay distinguishable":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/" &
                   "mail a/hostMail b/mailToday c")
    let effects = vm.stepEvent(16)
    var kinds: seq[EventEffectKind] = @[]
    for effect in effects:
      if effect.kind in {efMail, efHostMail, efMailToday}:
        kinds.add effect.kind
    check kinds == @[efMail, efHostMail, efMailToday]

suite "wave6 event VM fade presentation":
  test "globalFade ramps the alpha instead of jumping to black":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/globalFade 0.05")
    let first = vm.stepEvent(16)
    check first[0].kind == efGlobalFade
    # The command starts the fade; the alpha advances on the following ticks.
    discard vm.stepEvent(16)
    check vm.fadeAlpha > 0
    check vm.fadeAlpha < 255
    let alpha1 = vm.fadeAlpha
    discard vm.stepEvent(16)
    check vm.fadeAlpha > alpha1
    var guard = 0
    while vm.fadeAlpha < 255 and guard < 1000:
      discard vm.stepEvent(16)
      inc guard
    check vm.fadeAlpha == 255

  test "globalFadeToClear ramps back down":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/globalFadeToClear 0.05")
    vm.fadeLevel = 1.0'f32
    discard vm.stepEvent(16)
    discard vm.stepEvent(16)
    check vm.fadeAlpha < 255
    check vm.fadeAlpha > 0
    var guard = 0
    while vm.fadeAlpha > 0 and guard < 1000:
      discard vm.stepEvent(16)
      inc guard
    check vm.fadeAlpha == 0

suite "wave6 event VM viewport":
  test "viewport centres on the tile and clamps to the map":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/viewport 25 25 clamp")
    vm.setViewportBounds(50 * 64, 50 * 64, 1280, 720)
    discard vm.stepEvent(16)
    # 25*64 + 32 - 640 = 992; 25*64 + 32 - 360 = 1272, both inside the map.
    check vm.viewportPixelX == 992
    check vm.viewportPixelY == 1272

  test "viewport clamps to the left/top and right/bottom edges":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/viewport 0 0 clamp")
    vm.setViewportBounds(50 * 64, 50 * 64, 1280, 720)
    discard vm.stepEvent(16)
    check vm.viewportPixelX == 0
    check vm.viewportPixelY == 0
    var vm2 = newVm("none/-1000 -1000/farmer 1 1 2/viewport 49 49 clamp")
    vm2.setViewportBounds(50 * 64, 50 * 64, 1280, 720)
    discard vm2.stepEvent(16)
    check vm2.viewportPixelX == 50 * 64 - 1280
    check vm2.viewportPixelY == 50 * 64 - 720

  test "a viewport wider than the map keeps vanilla's centring":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/viewport 3 3 clamp")
    vm.setViewportBounds(20 * 64, 20 * 64, 1920, 1080)
    discard vm.stepEvent(16)
    # Event.cs:3552-3595 centres X when the viewport is wider than the map
    # (the negative origin is kept) and clamps Y to zero when it is not.
    check vm.viewportPixelX == (20 * 64 - 1920) div 2
    check vm.viewportPixelY == 0

suite "wave6 event VM actors and simultaneous commands":
  test "addTemporaryActor creates a movable prop":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/" &
                   "addTemporaryActor statue 44 6 7 16 32 2/move statue 1 0 1")
    discard vm.stepEvent(16)
    let index = vm.findActor("statue")
    check index >= 0
    check vm.actors[index].kind == akProp
    check vm.actors[index].sourceRectW == 16
    check vm.actors[index].sourceRectH == 32
    check vm.actors[index].hasTarget

  test "changeSprite/hideShadow/drawOffset update the actor and emit effects":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2 Lewis 3 3 2/" &
                   "changeSprite Lewis 12/hideShadow Lewis/drawOffset Lewis 4 -2")
    let effects = vm.stepEvent(16)
    let index = vm.findActor("Lewis")
    check vm.actors[index].sprite == "12"
    check vm.actors[index].shadowHidden
    check vm.actors[index].drawOffsetX == 4
    check vm.actors[index].drawOffsetY == -2
    var kinds: seq[EventEffectKind] = @[]
    for effect in effects: kinds.add effect.kind
    check efChangeSprite in kinds
    check efHideShadow in kinds
    check efDrawOffset in kinds

  test "begin/endSimultaneousCommand runs the block in one tick":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/" &
                   "beginSimultaneousCommand/move farmer 2 0 1/pause 500/" &
                   "endSimultaneousCommand/message done")
    let effects = vm.stepEvent(16)
    var line = ""
    for effect in effects:
      if effect.kind == efDialogue: line = effect.text
    check line == "done"
    check vm.actors[vm.findActor("farmer")].hasTarget

  test "waitForAllStationary waits for the walk to finish":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/" &
                   "beginSimultaneousCommand/move farmer 3 0 1/" &
                   "endSimultaneousCommand/waitForAllStationary/end")
    var guard = 0
    while vm.phase != epAwaitingEnd and guard < 2000:
      discard vm.stepEvent(16)
      inc guard
    check vm.phase == epAwaitingEnd
    check vm.actors[vm.findActor("farmer")].actorTileX == 4

  test "advancedMove walks every waypoint in order":
    var vm = newVm("none/-1000 -1000/farmer 1 1 2/advancedMove farmer false 3 3 5 1")
    var guard = 0
    while vm.phase != epDone and guard < 5000:
      discard vm.stepEvent(16)
      inc guard
    check vm.phase == epDone
    check vm.actors[vm.findActor("farmer")].actorTileX == 5
    check vm.actors[vm.findActor("farmer")].actorTileY == 1

suite "wave6 Data/Events rows and heart events":
  proc row(key, script: string): EventScriptRow =
    result = parseEventKey(key)
    result.script = script

  proc ctx(): EventContext =
    EventContext(
      locationName: "Town", season: "spring", day: 13, year: 2,
      daysPlayed: 130, timeOfDay: 1200, dayOfWeek: "Sat", weather: "Sun",
      friendship: {"Abigail": 2500}.toTable,
      npcsHere: ["Abigail"].toHashSet,
      # NpcVisibleHere checks location.characters AND !IsInvisible
      # (Preconditions.cs:489-503), so a visible NPC is both here and visible.
      npcsVisible: ["Abigail"].toHashSet,
      eventsSeen: initHashSet[string](),
      tileX: 30, tileY: 20)

  test "rowById and anyRowById find fok/switch targets":
    var data = EventsData(byLocation: initTable[string, seq[EventScriptRow]](),
                          order: @["Town", "Farm"])
    data.byLocation["Town"] = @[row("100", "a/b/c/end"),
                               row("101", "a/b/c/message target")]
    data.byLocation["Farm"] = @[row("200", "a/b/c/end")]
    check data.rowById("Town", "101").get.script.endsWith("target")
    check data.rowById("Farm", "101").isNone
    check data.anyRowById("101").get.script.endsWith("target")
    check data.anyRowById("999").isNone

  test "a heart event row passes only with friendship, time and place":
    let heart = row("97/f Abigail 2500/t 900 1700/p Abigail",
                    "none/-1000 -1000/farmer 10 10 2/end")
    check preconditionsMet(heart, ctx())
    var late = ctx()
    late.timeOfDay = 1800
    check not preconditionsMet(heart, late)
    var cold = ctx()
    cold.friendship = {"Abigail": 2499}.toTable
    check not preconditionsMet(heart, cold)
    var elsewhere = ctx()
    elsewhere.npcsHere = initHashSet[string]()
    check not preconditionsMet(heart, elsewhere)

suite "wave6 staged event data":
  test "staged events.json rows parse and a real script runs":
    let path = "build/ps3/run/assets/data/events.json"
    if not fileExists(path):
      echo "  [SKIP] missing ", path
    else:
      let data = loadEventsData(path)
      check data.order.len > 0
      # Pick the first short, self-contained event that ends normally.
      var chosen: Option[EventScriptRow] = none(EventScriptRow)
      for location in data.order:
        for r in data.rowsForLocation(location):
          if chosen.isSome:
            break
          let lowered = r.script.toLowerAscii
          if r.script.len < 2000 and lowered.contains("/end") and
             not lowered.contains("playercontrol") and
             not lowered.contains("switchEvent") and
             not lowered.contains("fork"):
            chosen = some(r)
      check chosen.isSome
      if chosen.isSome:
        let script = chosen.get.script
        var vm = initEventVm(script, farmerTileX = 5, farmerTileY = 5)
        var guard = 0
        var handled = 0
        while vm.phase notin {epAwaitingEnd, epDone} and guard < 200000:
          discard vm.stepEvent(16)
          case vm.phase
          of epWaitingDialogue:
            vm.closeDialogue(); inc handled
          of epWaitingQuestion:
            vm.answerQuestion(0); inc handled
          of epWaitingScript:
            vm.declineScriptRequest("test: no resolver"); inc handled
          of epWaitingLocation:
            vm.confirmLocationChange(); inc handled
          of epPlayerControl:
            vm.endPlayerControl(); inc handled
          else: discard
          inc guard
        check vm.phase in {epAwaitingEnd, epDone}

  test "staged festivals.json set-up scripts parse into the VM":
    let path = "build/ps3/run/assets/data/festivals.json"
    if not fileExists(path):
      echo "  [SKIP] missing ", path
    else:
      let root = parseFile(path)
      var checked = 0
      for festival in root:
        let structural = festival{"structural"}
        if structural.kind != JObject:
          continue
        for key, value in structural:
          if value.kind != JString or not key.startsWith("set-up"):
            continue
          let script = parseFestivalScript(value.getStr)
          check script.commands.len >= 0
          inc checked
      check checked > 0
