## Wave 10 lane FEIRINHA: the Stardew Valley Fair games.
##
## Pure-layer checks only (no renderer, no assets): the token wheel
## (WheelSpinGame.cs), the strength meter (StrengthGame.cs) and the fishing
## contest wrapper (FishingGame.cs). Anchors live in
## sim/minigames/{wheelspin,strength,fishinggame}.nim.

import std/[math, strutils, unittest]
import stardew_ps3/sim/rng
import stardew_ps3/sim/minigames
import stardew_ps3/sim/minigames/[wheelspin, strength, fishinggame]

proc runWheel(seed: int32; luck = 0; special = false; wager = 100):
    tuple[g: WheelSpinGame, ev: MinigameEvents, ticks: int] =
  result.g = initWheelSpin(initCompatRandom(seed), wager, luck, special)
  var ticks = 0
  while not result.g.finished and ticks < 60000:
    var ev: MinigameEvents
    tickWheelSpin(result.g, 16, ev)
    result.ev.tokensDelta += ev.tokensDelta
    result.ev.finished = result.ev.finished or ev.finished
    ticks += 1
  result.ticks = ticks

suite "wave10 feirinha: wheel spin":
  test "constructor consumes the same RNG stream for the same seed":
    var a = initWheelSpin(initCompatRandom(7), 100)
    var b = initWheelSpin(initCompatRandom(7), 100)
    check a.arrowRotationVelocity == b.arrowRotationVelocity
    check a.timerBeforeStart == 1000
    check a.arrowRotationDeceleration == -0.0006283185307179586

  test "start velocity is PI/16 plus the random kick":
    var g = initWheelSpin(initCompatRandom(1), 100)
    check g.arrowRotationVelocity >= PI / 16.0
    check g.arrowRotationVelocity <= PI / 16.0 + 14.0 * PI / 256.0 + PI / 64.0

  test "the arrow always stops and the result matches the token delta":
    for seed in int32(1) .. 5:
      let run = runWheel(seed)
      check run.g.doneSpinning
      check run.g.finished
      check run.ev.finished
      check abs(run.ev.tokensDelta) == 100
      check (run.ev.tokensDelta > 0) == run.g.won
      check run.ticks < 1200

  test "the paying half depends on specialEventVariable2":
    var normal = initWheelSpin(initCompatRandom(1), 100)
    normal.timerBeforeStart = 0
    normal.arrowRotation = PI           # inside (PI/2, 3*PI/2]
    normal.arrowRotationVelocity = 0
    normal.arrowRotationDeceleration = 0
    var ev: MinigameEvents
    tickWheelSpin(normal, 16, ev)
    check normal.won
    check ev.tokensDelta == 100

    var flipped = initWheelSpin(initCompatRandom(1), 100,
                                specialEventVariable2 = true)
    flipped.timerBeforeStart = 0
    flipped.arrowRotation = PI
    flipped.arrowRotationVelocity = 0
    flipped.arrowRotationDeceleration = 0
    ev = MinigameEvents()
    tickWheelSpin(flipped, 16, ev)
    check not flipped.won
    check ev.tokensDelta == -100

  test "the opposite half pays when flipped":
    var flipped = initWheelSpin(initCompatRandom(1), 50,
                                specialEventVariable2 = true)
    flipped.timerBeforeStart = 0
    flipped.arrowRotation = 0.0
    flipped.arrowRotationVelocity = 0
    flipped.arrowRotationDeceleration = 0
    var ev: MinigameEvents
    tickWheelSpin(flipped, 16, ev)
    check flipped.won
    check ev.tokensDelta == 50

suite "wave10 feirinha: strength":
  test "power tier table matches StrengthGame.cs:122-303":
    check strengthTier(98) == 11661
    check strengthTier(97) == 11661
    check strengthTier(96) == 11662
    check strengthTier(93) == 11662
    check strengthTier(92) == 11663
    check strengthTier(90) == 11664
    check strengthTier(89) == 11665
    check strengthTier(88) == 11664
    check strengthTier(87) == 11665
    check strengthTier(2) == 11701
    check strengthTier(1) == 0
    check strengthTier(99) == 0

  test "the meter bounces at the ends":
    var g = initStrength(initCompatRandom(3))
    var ev: MinigameEvents
    g.power = 99
    g.changeSpeed = 10
    tickStrength(g, MinigameInput(), 16, ev)
    check g.power == 100
    check g.changeSpeed == -10
    g.power = 1
    g.changeSpeed = -10
    tickStrength(g, MinigameInput(), 16, ev)
    check g.power == 0
    check g.changeSpeed == 10

  test "a swing stops the meter after 640 ms":
    var g = initStrength(initCompatRandom(4))
    var ev: MinigameEvents
    tickStrength(g, MinigameInput(confirm: true), 16, ev)
    check g.clicked
    check g.changeSpeed != 0
    for _ in 0 ..< 40:
      tickStrength(g, MinigameInput(), 16, ev)
    check g.hammerDone
    check g.changeSpeed == 0
    check g.endTimer > 0

  test "a perfect result pays one star token":
    var g = initStrength(initCompatRandom(5))
    g.power = 99
    g.changeSpeed = 0
    g.clicked = true
    g.hammerDone = true
    g.endTimer = 1
    var ev: MinigameEvents
    tickStrength(g, MinigameInput(), 16, ev)
    check g.showedResult
    check ev.tokensDelta == 1
    check g.message.startsWith("PERFECT")

  test "a weak result also pays a token, a middle one does not":
    var weak = initStrength(initCompatRandom(6))
    weak.power = 1
    weak.changeSpeed = 0
    weak.clicked = true
    weak.hammerDone = true
    weak.endTimer = 1
    var ev: MinigameEvents
    tickStrength(weak, MinigameInput(), 16, ev)
    check ev.tokensDelta == 1

    var middle = initStrength(initCompatRandom(6))
    middle.power = 50
    middle.changeSpeed = 0
    middle.clicked = true
    middle.hammerDone = true
    middle.endTimer = 1
    ev = MinigameEvents()
    tickStrength(middle, MinigameInput(), 16, ev)
    check ev.tokensDelta == 0
    check middle.message == "Power 50: GOOD!"

  test "the result is dismissed only by a later confirm":
    var g = initStrength(initCompatRandom(7))
    g.power = 99
    g.changeSpeed = 0
    g.clicked = true
    g.hammerDone = true
    g.endTimer = 1
    var ev: MinigameEvents
    tickStrength(g, MinigameInput(confirm: true), 16, ev)
    check g.showedResult
    check not g.finished
    tickStrength(g, MinigameInput(confirm: true), 16, ev)
    check g.finished
    check ev.finished

suite "wave10 feirinha: fishing contest":
  test "a landed fish scores size + 5 and counts perfection":
    var g = initFairFishing(initCompatRandom(1))
    g.bar.fishSize = 12
    var ev: MinigameEvents
    g.recordFairCatch(true, ev)
    check g.score == 17
    check g.fishCaught == 1
    check g.perfections == 1
    g.bar.fishSize = 8
    g.recordFairCatch(false, ev)
    check g.score == 30
    check g.fishCaught == 2
    check g.perfections == 1

  test "perfection bonus and doubled all-perfect score":
    var g = initFairFishing(initCompatRandom(2))
    g.score = 25
    g.perfections = 3
    g.fishCaught = 3
    g.timerToStart = 0
    g.showResultsTimer = 7001
    var ev: MinigameEvents
    tickFairFishing(g, MinigameInput(), 16, ev)
    check g.score == 110
    check g.perfectionBonus == 85
    g.showResultsTimer = 5001
    ev = MinigameEvents()
    tickFairFishing(g, MinigameInput(), 16, ev)
    check g.starTokensWon == 132
    check ev.tokensDelta == 132

  test "no perfection keeps the score and pays the plain formula":
    var g = initFairFishing(initCompatRandom(3))
    g.score = 25
    g.timerToStart = 0
    g.showResultsTimer = 5001
    var ev: MinigameEvents
    tickFairFishing(g, MinigameInput(), 16, ev)
    check g.perfectionBonus == 0
    check g.starTokensWon == (25 + 5) div 10 * 6 * 2
    check ev.tokensDelta == g.starTokensWon

  test "a score under 10 pays nothing":
    var g = initFairFishing(initCompatRandom(4))
    g.score = 9
    g.timerToStart = 0
    g.showResultsTimer = 5001
    var ev: MinigameEvents
    tickFairFishing(g, MinigameInput(), 16, ev)
    check g.starTokensWon == 0
    check ev.tokensDelta == 0

  test "the 100 s contest clock hands over to the results":
    var g = initFairFishing(initCompatRandom(5))
    var ev: MinigameEvents
    tickFairFishing(g, MinigameInput(), 1000, ev)
    check g.timerToStart <= 0
    check g.phase == ffpReady
    g.gameEndTimer = 1
    tickFairFishing(g, MinigameInput(), 16, ev)
    check g.gameDone
    tickFairFishing(g, MinigameInput(), 1000, ev)
    check g.phase == ffpResults
    check g.showResultsTimer == 11100

  test "results finish after the countdown":
    var g = initFairFishing(initCompatRandom(6))
    g.timerToStart = 0
    g.showResultsTimer = 16
    var ev: MinigameEvents
    tickFairFishing(g, MinigameInput(), 16, ev)
    check g.finished
    check ev.finished
    check g.phase == ffpDone

  test "confirm skips a result milestone":
    var g = initFairFishing(initCompatRandom(7))
    g.timerToStart = 0
    g.showResultsTimer = 11050
    var ev: MinigameEvents
    tickFairFishing(g, MinigameInput(confirm: true), 16, ev)
    check g.showResultsTimer < 11000

suite "wave10 feirinha: session dispatch":
  test "the wheel runs through MinigameSession and pays its tokens":
    var session = startMinigame(mgkWheelSpin, initCompatRandom(1), wager = 25)
    check session.open
    var ticks = 0
    while session.open and ticks < 60000:
      discard tickMinigame(session, MinigameInput(), 16)
      ticks += 1
    check not session.open
    check abs(session.tokens) == 25

  test "strength runs through MinigameSession":
    var session = startMinigame(mgkStrength, initCompatRandom(2))
    check session.kind == mgkStrength
    discard tickMinigame(session, MinigameInput(confirm: true), 16)
    for _ in 0 ..< 50:
      discard tickMinigame(session, MinigameInput(), 16)
    check session.strength.hammerDone
