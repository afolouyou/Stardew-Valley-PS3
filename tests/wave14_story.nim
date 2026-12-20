## Wave 14 story: MaruComet telescope show, Caroline's GreenTea custom event
## script, and their `cutscene` integration in the event VM. Pure host tests.

import std/[strutils, unittest]

import stardew_ps3/sim/rng
import stardew_ps3/sim/cutscenes
import stardew_ps3/sim/cutscenes/[marucomet, greentea]
import stardew_ps3/sim/[event_commands, event_script]

const StepMs = 16

# --- MaruComet ---------------------------------------------------------------

suite "marucomet":
  test "constructor centres the telescope and places the comet origin":
    ## MaruComet.cs:54-61 with zoomLevel 1: center = viewport/2, origin =
    ## center + (-71*zoom, 71*zoom), zoom = 4.
    let s = initMaruComet(1920, 1080)
    check s.zoom == 4
    check s.centerX == 960
    check s.centerY == 540
    check s.cometOriginX == 960 - 284
    check s.cometOriginY == 540 + 284
    check s.fade == 1.0

  test "fade starts at one and drains in the first second":
    ## MaruComet.cs:71-74: fade -= ms * 0.001 while fade > 0, without a clamp.
    var s = initMaruComet()
    var rng = initCompatRandom(1)
    discard stepMaruComet(s, 500, rng)
    check s.fade == 0.5
    discard stepMaruComet(s, 600, rng)
    check abs(s.fade - (-0.1)) < 1e-9

  test "captions switch at the vanilla thresholds":
    ## MaruComet.cs:108-144.
    var s = initMaruComet()
    var rng = initCompatRandom(2)
    var elapsed = 0
    var seen: seq[string] = @[]
    while elapsed < 30000:
      discard stepMaruComet(s, StepMs, rng)
      elapsed += StepMs
      if s.currentString.len > 0 and
         (seen.len == 0 or seen[^1] != s.currentString):
        seen.add s.currentString
    check seen == @[MaruCometStrings[0], MaruCometStrings[1],
                    MaruCometStrings[2], MaruCometStrings[3],
                    MaruCometStrings[4]]

  test "flybys spawn every 200 ms and stay bounded":
    ## MaruComet.cs:75-106: one entry per list per repeater.
    var s = initMaruComet()
    var rng = initCompatRandom(3)
    discard stepMaruComet(s, 200, rng)
    check s.flybys.len == 1
    check s.flybysClose.len == 1
    check s.flybysFar.len == 1
    for _ in 0 ..< 4000:
      discard stepMaruComet(s, StepMs, rng)
    check s.flybys.len < 4000
    check s.flybysClose.len < 4000
    check s.flybysFar.len < 4000

  test "the show ends after 35 s plus the fade-out":
    ## MaruComet.cs:151-163.
    var s = initMaruComet()
    var rng = initCompatRandom(4)
    var ticks = 0
    while not s.finished and ticks < 4000:
      discard stepMaruComet(s, StepMs, rng)
      inc ticks
    check s.finished
    check s.totalTimer >= MaruCometEndMs
    check s.fade >= 1.0

  test "same seed reproduces the same flyby stream":
    var a = initMaruComet()
    var b = initMaruComet()
    var ra = initCompatRandom(9)
    var rb = initCompatRandom(9)
    for _ in 0 ..< 300:
      discard stepMaruComet(a, StepMs, ra)
      discard stepMaruComet(b, StepMs, rb)
    check a.flybys == b.flybys
    check a.flybysClose == b.flybysClose
    check a.flybysFar == b.flybysFar

# --- GreenTea ----------------------------------------------------------------

proc runGreenTea(s: var GreenTeaState; rng: var CompatRandom;
                 maxTicks = 6000): seq[string] =
  var ticks = 0
  while not s.finished and ticks < maxTicks:
    let evOut = stepGreenTea(s, StepMs, rng)
    for sound in evOut.sounds:
      result.add sound
    inc ticks

suite "greentea":
  test "constructor sizes the painting and seeds nine stars":
    ## EventScript_GreenTea.cs:60-84.
    var rng = initCompatRandom(1)
    let s = initGreenTea(rng)
    check s.width == 1920
    check s.height == 1080
    check s.topLeftX == 0
    check s.topLeftY == 0
    check s.starCount == 9
    check s.phaseTimer == 5000
    check s.currentPhase == GreenTeaPhaseIntro

  test "the captions are the real Strings\\Locations entries":
    var rng = initCompatRandom(2)
    var s = initGreenTea(rng)
    var texts: seq[string] = @[]
    var ticks = 0
    while ticks < 2000:
      discard stepGreenTea(s, StepMs, rng)
      inc ticks
      if s.text.len > 0 and (texts.len == 0 or texts[^1] != s.text):
        texts.add s.text
    check texts == @[GreenTeaTexts[0], GreenTeaTexts[1], GreenTeaTexts[2]]

  test "the full show finishes and plays every cue":
    var rng = initCompatRandom(3)
    var s = initGreenTea(rng)
    let sounds = runGreenTea(s, rng)
    check s.finished
    for cue in ["pullItemFromWater", "coin", "dwop", "sipTea", "gulp",
                "dustMeep", "fireball"]:
      check cue in sounds
    check s.burstParticles == 30
    check not s.buddy.active

  test "the buddy lands before drinking":
    ## EventScript_GreenTea.cs:304-313.
    var rng = initCompatRandom(4)
    var s = initGreenTea(rng)
    var ticks = 0
    while s.buddyPhase < 1 and ticks < 6000:
      discard stepGreenTea(s, StepMs, rng)
      inc ticks
    check s.buddy.y == float(s.topLeftY + 608)

  test "same seed reproduces the same timeline":
    var ra = initCompatRandom(7)
    var rb = initCompatRandom(7)
    var a = initGreenTea(ra)
    var b = initGreenTea(rb)
    let sa = runGreenTea(a, ra)
    let sb = runGreenTea(b, rb)
    check sa == sb
    check a.finished == b.finished

  test "a finished script is a no-op":
    var rng = initCompatRandom(5)
    var s = initGreenTea(rng)
    s.finished = true
    let evOut = stepGreenTea(s, StepMs, rng)
    check not evOut.finished
    check evOut.sounds.len == 0

# --- event VM integration ----------------------------------------------------

proc runEvent(vm: var EventVm; maxTicks = 6000): int =
  var ticks = 0
  while not vm.isDone and ticks < maxTicks:
    discard stepEvent(vm, StepMs)
    inc ticks
  ticks

suite "cutscene command integration":
  test "marucomet keeps the command current until the show ends":
    ## Event.cs:1955-2010 -> MaruComet owns CurrentCommand advancement.
    var vm = initEventVm("none/0/farmer 5 5 2/cutscene marucomet/end")
    check vm.commandIndex == 3
    discard stepEvent(vm, StepMs)
    check vm.commandIndex == 3
    check vm.customName == "marucomet"
    for _ in 0 ..< 10:
      discard stepEvent(vm, StepMs)
    check vm.commandIndex == 3
    discard runEvent(vm, 4000)
    check vm.customName == ""
    check vm.commandIndex > 3

  test "greenTea runs as a custom script then advances":
    ## Event.cs:1973 sets currentCustomEventScript; :1968 advances on done.
    var vm = initEventVm("none/0/farmer 5 5 2/cutscene greenTea/end")
    discard stepEvent(vm, StepMs)
    check vm.customName == "greentea"
    var ticks = 0
    while not vm.isDone and ticks < 6000:
      discard stepEvent(vm, StepMs)
      inc ticks
    check vm.customName == ""
    check vm.commandIndex > 3

  test "an unknown cutscene id is announced and skipped":
    var vm = initEventVm("none/0/farmer 5 5 2/cutscene someOtherScene/end")
    let effects = stepEvent(vm, StepMs)
    var announced = false
    for effect in effects:
      if effect.kind == efCutscene and effect.text == "someOtherScene":
        announced = true
    check announced
    check vm.commandIndex == 4
    check vm.customName == ""

# --- string fidelity ---------------------------------------------------------

suite "story strings":
  test "intro and grandpa strings are the real entries":
    ## Intro.cs:596 draws StringsFromCSFiles:Game1.cs.3689.
    check IntroLoadingString == "Loading..."
    check GrandpaTimePassString == "XX Years later"
    var g = initGrandpaCutscene()
    check g.grandpaSpeechLines().len == GrandpaSpeechCount
    check g.grandpaLetterText()[0].startsWith("Dear Farmer,")

  test "maru captions keep the vanilla order":
    check MaruCometStrings[0] == "Beautiful, isn't it?"
    check MaruCometStrings[4].contains("vibrant world")

  test "tea captions keep the vanilla order":
    check GreenTeaTexts[0] == "When I'm alone with relaxing tea..."
    check GreenTeaTexts[2] == "Who knows what might appear?"
