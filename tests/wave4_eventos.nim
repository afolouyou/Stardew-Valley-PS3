## Wave 4 lane EVENTOS: expanded event-command VM and structural festival
## data. Host-only regression tests, no PS3 toolchain or game assets needed.

import std/[json, options, os, tables, unittest]

import stardew_ps3/sim/[event_commands, event_script]
import stardew_ps3/content/festival_data
import stardew_ps3/content/map

suite "wave4 event command parsing":
  test "extended command names map to their kinds":
    check parseEventCommand("move farmer 1 0 1").kind == ecMove
    check parseEventCommand("warp farmer 5 6").kind == ecWarp
    check parseEventCommand("faceDirection farmer 2").kind == ecFaceDirection
    check parseEventCommand("pause 500").kind == ecPause
    check parseEventCommand("fade").kind == ecFade
    check parseEventCommand("message Hello").kind == ecMessage
    check parseEventCommand("speak Lewis Hi").kind == ecSpeak
    check parseEventCommand("question key Q?#A#B").kind == ecQuestion
    check parseEventCommand("playSound dwop").kind == ecPlaySound
    check parseEventCommand("temporarySprite 1 2 3 4 5").kind == ecTemporarySprite
    check parseEventCommand("globalFadeViewport").kind == ecGlobalFadeViewport
    check parseEventCommand("notARealCommand x").kind == ecOther

  test "festival parser keeps the header and starts commands at index 3":
    let script = parseFestivalScript(
      "music/-1000 -1000/farmer 4 5 2/pause 100/move farmer 1 0 1/end")
    check script.music == "music"
    check script.characters == "farmer 4 5 2"
    check script.commands.len == 3
    check script.commands[0].kind == ecPause
    check script.commands[1].kind == ecMove
    check script.commands[2].kind == ecEnd

suite "wave4 event VM actors and movement":
  proc freshVm(script: string): EventVm =
    initEventVm(script, farmerTileX = 5, farmerTileY = 5, farmerFacing = 2)

  test "header places the farmer and initializes CurrentCommand at 3":
    let vm = freshVm("none/-1000 -1000/farmer 7 8 1/null")
    check vm.commandIndex == 3
    let index = vm.findActor("farmer")
    check index >= 0
    check vm.actors[index].actorTileX == 7
    check vm.actors[index].actorTileY == 8
    check vm.actors[index].facing == 1

  test "setUpCharacters understands spouse and pet groups":
    var vm = freshVm("none/-1000 -1000/farmer 1 1 2 spouse 4 4 0 cat 6 7 3/null")
    check vm.findActor("spouse") >= 0
    check vm.findActor("cat") >= 0
    check vm.actors[vm.findActor("spouse")].actorTileX == 4
    check vm.actors[vm.findActor("cat")].actorTileY == 7

  test "x = -1 skips a non-current actor instead of placing it":
    var vm = freshVm("none/-1000 -1000/farmer 1 1 2 Lewis -1 -1 0/null")
    check vm.findActor("Lewis") < 0

  test "move walks to the relative target before advancing":
    var vm = freshVm("none/-1000 -1000/farmer 5 5 2/move farmer 2 0 1")
    discard vm.stepEvent(16)
    check vm.phase == epWaitingMove
    check vm.commandIndex == 3
    # speed 2 px per 16 ms tick: 128 px needs 64 ticks.
    for _ in 0 ..< 40:
      discard vm.stepEvent(16)
    check vm.phase == epWaitingMove
    for _ in 0 ..< 30:
      discard vm.stepEvent(16)
    check vm.isDone
    check vm.actors[vm.findActor("farmer")].actorTileX == 7

  test "move with continueAfterMove advances but still waits for the walk":
    # Event.cs:108-130 advances CurrentCommand itself, but UpdateBeforeNextCommand
    # (Event.cs:5240-5275) keeps blocking on actorPositionsAfterMove.
    var vm = freshVm("none/-1000 -1000/farmer 5 5 2/move farmer 1 0 1 true/message hi")
    let effects = vm.stepEvent(16)
    check vm.commandIndex == 4
    check effects.len == 0
    check vm.phase == epWaitingMove
    check vm.actors[vm.findActor("farmer")].hasTarget
    var line = ""
    for effect in vm.stepEvent(1000):
      if effect.kind == efDialogue:
        line = effect.text
    check line == "hi"
    check not vm.actors[vm.findActor("farmer")].hasTarget

  test "warp places an actor immediately and emits an effect":
    var vm = freshVm("none/-1000 -1000/farmer 5 5 2/warp farmer 9 3 1/null")
    let effects = vm.stepEvent(16)
    check vm.actors[vm.findActor("farmer")].actorTileX == 9
    check vm.actors[vm.findActor("farmer")].actorTileY == 3
    check effects.len == 1
    check effects[0].kind == efWarp
    check effects[0].x == 9

  test "loadActors replaces actors with the map Set-Up layer":
    let layer = @[EventActor(name: "actor3", kind: akNpc, px: 128, py: 64,
                             facing: 1, speed: 2, visible: true)]
    var vm = initEventVm("none/-1000 -1000/farmer 1 1 2/loadActors Set-Up/null",
                         farmerTileX = 1, farmerTileY = 1,
                         actorLayer = layer)
    discard vm.stepEvent(16)
    check vm.findActor("actor3") >= 0
    check vm.findActor("farmer") >= 0

suite "wave4 event VM fades, viewport and pauses":
  proc freshVm(script: string): EventVm =
    initEventVm(script)

  test "globalFade waits for the fade then advances":
    var vm = freshVm("none/-1000 -1000/farmer 1 1 2/globalFade")
    let first = vm.stepEvent(16)
    check first.len == 1
    check first[0].kind == efGlobalFade
    check vm.phase == epWaitingFade
    var guard = 0
    while not vm.isDone and guard < 1000:
      discard vm.stepEvent(16)
      inc guard
    check vm.fadeLevel == 1.0'f32
    check vm.isDone

  test "globalFadeToClear from black is immediate":
    var vm = freshVm("none/-1000 -1000/farmer 1 1 2/globalFadeToClear")
    vm.fadeLevel = 1.0'f32
    let effects = vm.stepEvent(16)
    check effects.len == 1
    check effects[0].kind == efGlobalFadeToClear
    var guard = 0
    while not vm.isDone and guard < 1000:
      discard vm.stepEvent(16)
      inc guard
    check vm.isDone
    check vm.fadeLevel == 0.0'f32

  test "fade unfade clears immediately":
    var vm = freshVm("none/-1000 -1000/farmer 1 1 2/fade unfade")
    vm.fadeLevel = 1.0'f32
    discard vm.stepEvent(16)
    check vm.fadeLevel == 0.0'f32
    check vm.isDone

  test "continue-during-fade advances without waiting":
    var vm = freshVm("none/-1000 -1000/farmer 1 1 2/globalFade 0.01 true/pause 1000")
    discard vm.stepEvent(16)
    check vm.commandIndex == 4
    check vm.phase == epWaitingPause
    check vm.fadeTarget == 1.0'f32

  test "viewport player records follow, clamp and unfreeze":
    var vm = freshVm("none/-1000 -1000/farmer 3 4 2/viewport player clamp true unfreeze/null")
    let effects = vm.stepEvent(16)
    check effects[0].kind == efViewport
    check effects[0].x == 3 and effects[0].y == 4
    check effects[0].clampViewport
    check effects[0].unfreezeViewport
    check effects[0].fadeViewport
    check vm.viewportFollowsPlayer
    check not vm.viewportFrozen

  test "viewport move animates the camera over its duration":
    var vm = freshVm("none/-1000 -1000/farmer 1 1 2/viewport move 4 -2 200/pause 1000")
    discard vm.stepEvent(16)   # command starts, no movement yet
    discard vm.stepEvent(16)
    discard vm.stepEvent(16)
    discard vm.stepEvent(16)
    check vm.viewportX == 12
    check vm.viewportY == -6
    check vm.viewportDurationMs == 152

  test "pause blocks for its duration":
    var vm = freshVm("none/-1000 -1000/farmer 1 1 2/pause 100")
    discard vm.stepEvent(16)
    check vm.phase == epWaitingPause
    check vm.waitMs == 100
    for _ in 0 ..< 7:
      discard vm.stepEvent(16)
    check vm.isDone

  test "faceDirection without continueImmediate waits 500 ms":
    var vm = freshVm("none/-1000 -1000/farmer 1 1 2/faceDirection farmer 3")
    discard vm.stepEvent(16)
    check vm.actors[vm.findActor("farmer")].facing == 3
    check vm.phase == epWaitingPause
    check vm.waitMs == 500

suite "wave4 event VM dialogue and questions":
  test "message waits for the host to close the dialogue":
    var vm = initEventVm("none/-1000 -1000/farmer 1 1 2/message Hello world")
    let effects = vm.stepEvent(16)
    check effects.len == 1
    check effects[0].kind == efDialogue
    check effects[0].text == "Hello world"
    check vm.phase == epWaitingDialogue
    check vm.dialogueUp
    vm.closeDialogue()
    check not vm.dialogueUp
    discard vm.stepEvent(16)
    check vm.isDone

  test "speak waits 500 ms before showing the line":
    var vm = initEventVm("none/-1000 -1000/farmer 1 1 2/speak Lewis Hi there")
    let first = vm.stepEvent(16)
    check first.len == 0
    check vm.phase == epWaitingSpeak
    var effects: seq[EventEffect]
    var guard = 0
    while effects.len == 0 and guard < 100:
      effects = vm.stepEvent(16)
      inc guard
    check effects.len == 1
    check effects[0].kind == efDialogue
    check effects[0].text == "Hi there"
    check vm.phase == epWaitingDialogue

  test "question splits # answers and closes on an answer":
    var vm = initEventVm("none/-1000 -1000/farmer 1 1 2/question qkey What now?#Yes#No")
    let effects = vm.stepEvent(16)
    check effects.len == 1
    check effects[0].kind == efQuestion
    check effects[0].text == "What now?"
    check effects[0].choices == @["Yes", "No"]
    check vm.phase == epWaitingQuestion
    vm.answerQuestion(1)
    check vm.phase == epRunning
    discard vm.stepEvent(16)
    check vm.isDone

  test "quickQuestion ignores the (break) logic tail":
    var vm = initEventVm("none/-1000 -1000/farmer 1 1 2/quickQuestion Pick one?#A#B(break)if A then B")
    let effects = vm.stepEvent(16)
    check effects[0].text == "Pick one?"
    check effects[0].choices == @["A", "B"]

suite "wave4 event VM music, sprites and control":
  test "playMusic, playSound and temporarySprite emit effects":
    var vm = initEventVm("none/-1000 -1000/farmer 1 1 2/" &
      "playMusic christmasTheme/playSound dwop/temporarySprite 2 3 4 5 300 true 0.5")
    let effects = vm.stepEvent(16)
    check effects.len == 3
    check effects[0].kind == efMusic
    check effects[0].text == "christmasTheme"
    check effects[1].kind == efSound
    check effects[1].text == "dwop"
    check effects[2].kind == efTemporarySprite
    check effects[2].x == 2 and effects[2].y == 3
    # temporarySprite <x> <y> <row> <length> [interval] [flipped] [layerDepth]
    # (Event.cs:1264-1275): the effect carries the row and the lifetime.
    check effects[2].text == "4"
    check effects[2].durationMs == 1500
    check effects[2].flipped
    check vm.music == "christmasTheme"

  test "plain playerControl holds until the host ends the sequence":
    var vm = initEventVm("none/-1000 -1000/farmer 1 1 2/playerControl christmas")
    let effects = vm.stepEvent(16)
    check effects[0].kind == efPlayerControl
    check effects[0].text == "christmas"
    check vm.phase == epPlayerControl
    check vm.isBlocking
    vm.endPlayerControl()
    discard vm.stepEvent(16)
    check vm.isDone

  test "eggHunt starts the 52 s timer and can be scored":
    var vm = initEventVm("none/-1000 -1000/farmer 1 1 2/playerControl eggHunt",
                         isFestival = true, festivalId = "spring13")
    discard vm.stepEvent(16)
    check vm.festivalTimerMs == EggHuntDurationMs
    discard vm.stepEvent(16)
    check vm.festivalTimerMs == EggHuntDurationMs - 16
    vm.addFestivalScore(12000)
    check vm.festivalScore == 9999
    var expired = false
    var guard = 0
    while not expired and guard < 4000:
      for effect in vm.stepEvent(16):
        if effect.kind == efFestivalSequenceEnd:
          expired = true
          check effect.text == "afterEggHunt"
      inc guard
    check expired

suite "wave4 festival exit and data":
  test "end on a festival schedules the vanilla exit warp":
    var vm = initEventVm("none/-1000 -1000/farmer 1 1 2/end",
                         isFestival = true, festivalId = "winter25")
    let effects = vm.stepEvent(16)
    check effects[0].kind == efEnd
    check vm.phase == epAwaitingEnd
    check vm.timeOfDayAfterFade == 2200
    check vm.exitLocation == "Farm"
    check vm.exitTileX == 64 and vm.exitTileY == 15
    check vm.exitFreezeMs == 1500

  test "Spirit's Eve and Moonlight Jellies end at midnight":
    check festivalTimeAfterFade("winter25") == 2200
    check festivalTimeAfterFade("fall27") == 2400
    check festivalTimeAfterFade("summer28") == 2400
    check festivalExitTile() == (x: 64, y: 15)

  test "legacy festival state records the faithful exit":
    let script = parseFestivalScript("music/-1000 -1000/farmer 1 1 2/globalFade/end")
    var state = initFestivalEvent(script, "Town", 320, 320, 2,
                                 none(MapLayer), festivalId = "fall27")
    check state.timeOfDayAfterFade == 2400
    check state.exitLocation == "Farm"
    check state.exitTileX == 64 and state.exitTileY == 15
    check state.exitFreezeMs == 1500

  test "festival data resolves _yN variants by modular year":
    let path = "/tmp/opencode/wave4_festivals.json"
    let root = %*[
      {"id": "winter25", "displayName": "Feast of the Winter Star",
       "locationName": "Town", "startTime": 900, "endTime": 1400,
       "structural": {"set-up": "s1", "set-up_y2": "s2",
                      "secretSanta": "gift1"},
       "dialogueRows": {"Lewis": "Hello"}},
      {"id": "fall27", "displayName": "Spirit's Eve",
       "locationName": "Town", "startTime": 2200, "endTime": 2350,
       "structural": {"set-up": "h1"},
       "dialogueRows": {}}
    ]
    writeFile(path, $root)
    let dataset = loadFestivalData(path)
    check dataset.allFestivalIds() == @["winter25", "fall27"]
    let winter = dataset.festivalData("winter25").get
    check winter.displayName == "Feast of the Winter Star"
    check winter.startTime == 900
    check winter.dialogueRows["Lewis"] == "Hello"
    check variantCount(winter.structural, "set-up") == 2
    check winter.setUpForYear(1).get == "s1"
    check winter.setUpForYear(2).get == "s2"
    check winter.setUpForYear(3).get == "s1"
    check winter.secretSantaForYear(2).get == "gift1"
    check winter.mainEventForYear(1).isNone
    check dataset.festivalData("fall27").get.endsAtMidnight
    check dataset.festivalData("fall27").get.timeOfDayAfterFade == 2400
    check not dataset.festivalData("winter25").get.endsAtMidnight
    removeFile(path)

  test "festival data is optional at runtime":
    let dataset = loadFestivalData("/tmp/opencode/no-such-wave4-festivals.json")
    check dataset.allFestivalIds().len == 0
    check dataset.festivalData("winter25").isNone
