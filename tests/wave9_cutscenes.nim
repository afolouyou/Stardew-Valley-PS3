## Wave 9 cutscenes: the pure Intro / GrandpaStory / BoatJourney state machines,
## the shared math and the presentation command stream. No device, no assets.

import std/unittest

import bones_rhi

import stardew_ps3/sim/rng
import stardew_ps3/sim/cutscenes
import stardew_ps3/render/[cutscene_view, texture]
import stardew_ps3/ui/cutscene_ui

const StepMs = 16

proc runIntro(rng: var CompatRandom; maxTicks = 5000): IntroCutsceneState =
  result = initIntroCutscene(rng)
  var ev: CutsceneEvents
  var ticks = 0
  while not result.finished and ticks < maxTicks:
    stepIntroCutscene(result, StepMs, rng, CutsceneInput(), ev)
    inc ticks

suite "cutscene framework":
  test "kind names match the C# classes":
    check $ckIntro == "Intro"
    check $ckGrandpaStory == "GrandpaStory"
    check $ckBoatJourney == "BoatJourney"

  test "a session opens, ticks and closes":
    var rng = initCompatRandom(1)
    var s = startCutscene(ckIntro, rng)
    check s.open
    check not s.finished
    discard tickCutscene(s, CutsceneInput(), StepMs)
    closeCutscene(s)
    check not s.open

  test "roundToEven-style helpers stay exact":
    check moveTowards(0.0, 0.5, 0.01) == 0.01
    check moveTowards(0.49, 0.5, 0.1) == 0.5
    check clamp01(1.5) == 1.0
    check clamp01(-0.2) == 0.0
    check csMod(-1, 250) == -1

  test "catmull-rom hits its control point":
    let a = (x: 0.0, y: 0.0)
    let b = (x: 10.0, y: 4.0)
    let c = (x: 20.0, y: 0.0)
    let d = (x: 30.0, y: 4.0)
    let mid = catmullRom(a, b, c, d, 0.0)
    check mid.x == b.x
    check mid.y == b.y

suite "cutscene layout":
  test "pixel scale follows the 270-line logical scene":
    check cutscenePixelScale(270) == 1
    check cutscenePixelScale(540) == 2
    check cutscenePixelScale(1080) == 4
    check cutsceneLogicalWidth(1920, 1080) == 480
    check cutsceneLogicalHeight(1920, 1080) == 270

  test "word wrap keeps words whole and honours newlines":
    check wrapText("hello world from the valley", 10) ==
      @["hello", "world from", "the valley"]
    check wrapText("a\n\nb", 10) == @["a", "", "b"]
    check wrapText("supercalifragilistic", 5) == @["supercalifragilistic"]

  test "centering never goes negative":
    check centeredX(100, 40) == 30
    check centeredX(20, 40) == 0

suite "intro cutscene":
  test "the level starts with the vanilla bus position and loops":
    var rng = initCompatRandom(2)
    let s = initIntroCutscene(rng)
    check s.state == IntroPanningFromClouds
    check s.busPositionX == 128.0
    check s.busPositionY == 240.0
    check s.road.len == 480 div 16 + 6
    check s.sky.len == 480 div 112 + 2
    check s.roadsideObjects.len == s.road.len + 3
    check s.roadsideFences.len == s.road.len

  test "the same seed replays the same road":
    var a = initCompatRandom(7)
    var b = initCompatRandom(7)
    var sa = initIntroCutscene(a)
    var sb = initIntroCutscene(b)
    var ev: CutsceneEvents
    for _ in 0 ..< 400:
      stepIntroCutscene(sa, StepMs, a, CutsceneInput(), ev)
      stepIntroCutscene(sb, StepMs, b, CutsceneInput(), ev)
    check sa.road == sb.road
    check sa.sky == sb.sky
    check sa.roadPosition == sb.roadPosition

  test "the ride pans down, drives and reaches the bus stop":
    var rng = initCompatRandom(3)
    let s = runIntro(rng)
    check s.finished
    check s.state == IntroStardewInView

  test "cancel abandons the ride, but not during the cloud pan":
    var rng = initCompatRandom(4)
    var s = initIntroCutscene(rng)
    var ev: CutsceneEvents
    stepIntroCutscene(s, StepMs, rng, CutsceneInput(cancel: true), ev)
    check not s.finished       # currentState == 1 ignores Escape (Intro.cs:568)
    while s.state == IntroPanningFromClouds:
      stepIntroCutscene(s, StepMs, rng, CutsceneInput(), ev)
    stepIntroCutscene(s, StepMs, rng, CutsceneInput(cancel: true), ev)
    check s.finished
    check ev.finished

suite "grandpa story":
  test "the opening fade advances to the speech scene":
    var g = initGrandpaCutscene()
    var ev: CutsceneEvents
    var ticks = 0
    while g.scene == GrandpaSceneBeforeGrandpa and ticks < 5000:
      stepGrandpaCutscene(g, StepMs, CutsceneInput(), ev)
      inc ticks
    check g.scene == GrandpaSceneSpeech
    check g.drawGrandpa

  test "the letter arrives and the pad can open and close it":
    var g = initGrandpaCutscene()
    var ev: CutsceneEvents
    var ticks = 0
    while not g.mouseActive and ticks < 40000:
      stepGrandpaCutscene(g, StepMs, CutsceneInput(), ev)
      inc ticks
    check g.letterReceived
    check g.scene == GrandpaSceneDesk
    check g.mouseActive
    stepGrandpaCutscene(g, StepMs, CutsceneInput(confirm: true), ev)
    check g.letterOpen
    check g.clickedLetter
    stepGrandpaCutscene(g, StepMs, CutsceneInput(confirm: true), ev)
    check not g.letterOpen
    check g.fadingToQuit
    ticks = 0
    while not g.finished and ticks < 5000:
      stepGrandpaCutscene(g, StepMs, CutsceneInput(), ev)
      inc ticks
    check g.finished

  test "scene names follow the C# switch":
    check @[
      grandpaSceneName(GrandpaSceneBeforeGrandpa),
      grandpaSceneName(GrandpaSceneSpeech),
      grandpaSceneName(GrandpaSceneTimePass),
      grandpaSceneName(GrandpaSceneJojaOverhead),
      grandpaSceneName(GrandpaSceneJojaPan),
      grandpaSceneName(GrandpaSceneDesk)] == @[
      "beforeGrandpa", "grandpaSpeech", "timePass", "jojaCorpOverhead",
      "jojaCorpPan", "desk"]

suite "boat journey":
  test "the path is the interpolated vanilla polyline":
    var rng = initCompatRandom(5)
    let b = initBoatJourney(rng, season = 0)
    check b.points.len > BoatPath.len
    check b.totalPathDistance > 0.0
    check b.cumulative.len == b.points.len
    check b.cumulative[0] == 0.0
    check b.boatX == BoatPath[0].x
    check b.boatY == BoatPath[0].y

  test "the boat sails the path and finishes at the dock":
    var rng = initCompatRandom(6)
    var b = initBoatJourney(rng, season = 1)
    var ev: CutsceneEvents
    var ticks = 0
    while not b.finished and ticks < 40000:
      stepBoatJourney(b, StepMs, CutsceneInput(), rng, ev)
      inc ticks
    check b.finished
    check b.traveledBoatDistance >= b.totalPathDistance or b.done

  test "cancel starts the same fade as the dock":
    var rng = initCompatRandom(8)
    var b = initBoatJourney(rng)
    var ev: CutsceneEvents
    stepBoatJourney(b, StepMs, CutsceneInput(cancel: true), rng, ev)
    check b.done
    check not b.finished
    var ticks = 0
    while not b.finished and ticks < 500:
      stepBoatJourney(b, StepMs, CutsceneInput(), rng, ev)
      inc ticks
    check b.finished

  test "the water colour follows the season":
    check boatWaterColor(0) == 0x00314F9B'u32
    check boatWaterColor(1) == 0x00335AAE'u32
    check boatWaterColor(2) == 0x00384680'u32
    check boatWaterColor(3) == 0x002B4AA4'u32

suite "cutscene presentation":
  test "art borrows only overlay-pool slots":
    for kind in CutsceneKind:
      for season in 0 .. 3:
        for item in cutsceneArtFiles(kind, season):
          check item.slot in [CutsceneSlotA, CutsceneSlotB, CutsceneSlotC]
          check item.name.len > 0

  test "every scene draws a bounded command stream":
    var cmds = newSeq[RhiCmd](512)
    var bank: TextureBank
    var rng = initCompatRandom(9)
    for kind in CutsceneKind:
      var s = startCutscene(kind, rng, season = 2)
      discard tickCutscene(s, CutsceneInput(), StepMs)
      let count = int(drawCutscene(addr cmds[0], cint(0), cint(cmds.len), s,
                                   bank, 1920, 1080))
      check count > 0
      check count <= cmds.len
      # A tight budget truncates instead of overrunning.
      let tight = int(drawCutscene(addr cmds[0], cint(0), cint(4), s,
                                   bank, 1920, 1080))
      check tight <= 4
