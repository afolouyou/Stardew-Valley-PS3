## Wave 7 minigames: pure rules for Slots, Calico Jack, Darts and the
## slingshot range, plus the session dispatcher. No renderer or assets needed.

import std/[math, unittest]

import stardew_ps3/sim/rng
import stardew_ps3/sim/minigames
import stardew_ps3/sim/minigames/[slots, calicojack, darts, target]

suite "minigame framework":
  test "roundToEven matches C# MidpointRounding.ToEven":
    check roundToEven(2.5, 0) == 2.0
    check roundToEven(3.5, 0) == 4.0
    check roundToEven(0.125, 2) == 0.12
    check roundToEven(0.375, 2) == 0.38
    check roundToEven(1.4, 0) == 1.0

  test "csMod keeps the C# sign of the dividend":
    check csMod(1000, 250) == 0
    check csMod(-1, 250) == -1
    check csMod(249, 250) == 249

  test "cursor stays inside the rows":
    check moveCursor(3, 0, -1) == 0
    check moveCursor(3, 0, 1) == 1
    check moveCursor(3, 2, 1) == 2
    check moveCursor(0, 4, 1) == 0

  test "debug session dispatches to slots and closes on done":
    var seed = initCompatRandom(7)
    var session = startMinigame(mgkSlots, seed, clubCoins = 100)
    check session.open
    check session.kind == mgkSlots
    discard tickMinigame(session, MinigameInput(), 16)
    # Move the cursor to DONE (last row) and confirm.
    session.cursor = 2
    let events = tickMinigame(session,
      MinigameInput(confirm: true, confirmHeld: true), 16)
    check not session.open
    check events.finished

suite "slots":
  test "a spin is refused without enough coins":
    var rng = initCompatRandom(11)
    var g = initSlots(rng, 0.0, 0)
    var ev: MinigameEvents
    check not spin(g, 10, 5, rng, 0.0, 0, ev)

  test "a spin takes the bet and a payout is credited when the reels stop":
    var rng = initCompatRandom(12)
    var g = initSlots(rng, 0.0, 0)
    var ev: MinigameEvents
    check spin(g, 10, 100, rng, 0.0, 0, ev)
    check ev.coinsDelta == -10
    # Force a known outcome so the animation terminal state is exact.
    g.results = [0.0, 0.0, 0.0]
    g.reels = [0.0, 0.0, 0.0]
    g.payoutModifier = 5.0
    var ticks = 0
    while g.spinning and ticks < 5000:
      tickSlots(g, 16, ev)
      inc ticks
    check not g.spinning
    check g.slotsFinished == 0
    check g.spinsCount == 0
    check ev.coinsDelta == -10 + 50

  test "payout branches agree with the reel symbols":
    var rng = initCompatRandom(1234)
    var g: SlotsGame
    var sawZero = false
    for _ in 0 ..< 400:
      var target: array[3, float64]
      drawResults(g, target, rng, 0.05, 3)
      case int(g.payoutModifier)
      of 2500: check target == [5.0, 5.0, 5.0]
      of 1000: check target == [6.0, 6.0, 6.0]
      of 500: check target == [7.0, 7.0, 7.0]
      of 200: check target == [4.0, 4.0, 4.0]
      of 120: check target == [3.0, 3.0, 3.0]
      of 80: check target == [2.0, 2.0, 2.0]
      of 30: check target == [1.0, 1.0, 1.0]
      of 5: check target == [0.0, 0.0, 0.0]
      of 3:
        var sevens = 0
        for value in target:
          if value == 7.0: inc sevens
        check sevens == 2
      of 2:
        var sevens = 0
        for value in target:
          if value == 7.0: inc sevens
        check sevens == 1
      of 0:
        sawZero = true
      else:
        check false
    check sawZero

  test "icon table is the vanilla springobjects mapping":
    check iconIndex(0) == 24
    check iconIndex(5) == 434
    check iconIndex(7) == 638
    check iconIndex(99) == 24

suite "calico jack":
  test "the four opening cards are dealt on the 250 ms beats":
    var g = initCalicoJack(1, 1, 42'i32)
    var ev: MinigameEvents
    for _ in 0 ..< 63:
      tickCalicoJack(g, 16, ev)
    check g.startTimer <= 0
    check g.dealerCards.len == 2
    check g.playerCards.len == 2
    check g.dealerCards[0].state == CardStateFlipped
    for card in g.dealerCards:
      check card.value >= 1 and card.value <= 11
    for card in g.playerCards:
      check card.value >= 1 and card.value <= 11

  test "endGame pays a win, charges a loss and returns a tie":
    var g = initCalicoJack(1, 1, 5'i32, 100)
    g.playerCards = @[CalicoCard(value: 10, state: 0),
                      CalicoCard(value: 11, state: 0)]
    g.dealerCards = @[CalicoCard(value: 10, state: 0),
                      CalicoCard(value: 9, state: 0)]
    var ev: MinigameEvents
    endGame(g, ev)
    check g.playerWon
    check ev.coinsDelta == 100

    g = initCalicoJack(1, 1, 5'i32, 100)
    g.playerCards = @[CalicoCard(value: 10, state: 0),
                      CalicoCard(value: 9, state: 0),
                      CalicoCard(value: 7, state: 0)]
    var evLoss: MinigameEvents
    endGame(g, evLoss)
    check not g.playerWon
    check evLoss.coinsDelta == -100

    g = initCalicoJack(1, 1, 5'i32, 100)
    g.playerCards = @[CalicoCard(value: 10, state: 0)]
    g.dealerCards = @[CalicoCard(value: 10, state: 0)]
    var evTie: MinigameEvents
    endGame(g, evTie)
    check evTie.coinsDelta == 0

  test "restart increments the play counter and doubles the bet":
    var g = initCalicoJack(3, 2, 9'i32, 100)
    restart(g, 200)
    check g.timesPlayed == 4
    check g.currentBet == 200

suite "darts":
  test "board scoring follows the vanilla radii and sector order":
    var rng = initCompatRandom(3)
    var g = initDarts(rng)
    var ev: MinigameEvents
    g.aimX = DartBoardCenter
    g.aimY = DartBoardCenter
    check pointsForAim(g, ev) == 50
    g.aimX = DartBoardCenter
    g.aimY = DartBoardCenter + 8.0
    check pointsForAim(g, ev) == 25
    g.aimX = 0.0
    g.aimY = 0.0
    check pointsForAim(g, ev) == 0
    # Sector 20 at 81 degrees, triple ring (distance 50).
    let angle = 81.0 * PI / 180.0
    g.aimX = DartBoardCenter - cos(angle) * 50.0
    g.aimY = DartBoardCenter - sin(angle) * 50.0
    check pointsForAim(g, ev) == 20 * 3
    # Same sector, double ring (distance 82).
    g.aimX = DartBoardCenter - cos(angle) * 82.0
    g.aimY = DartBoardCenter - sin(angle) * 82.0
    check pointsForAim(g, ev) == 20 * 2

  test "a charged throw consumes a dart and reduces the score":
    var rng = initCompatRandom(77)
    var g = initDarts(rng)
    var ev: MinigameEvents
    # Press to start charging, hold well past the 0.8 cancel window, release.
    var input = MinigameInput(confirm: true, confirmHeld: true)
    tickDarts(g, 16, input, ev)
    check g.phase == dpCharging
    input = MinigameInput(confirmHeld: true)
    for _ in 0 ..< 40:
      tickDarts(g, 16, input, ev)
    input = MinigameInput()
    tickDarts(g, 16, input, ev)
    check g.phase == dpFiring
    check g.dartCount == 19
    check g.throwsCount == 1
    # 250 ms hang time then the 750 ms flight.
    for _ in 0 ..< 64:
      tickDarts(g, 16, MinigameInput(), ev)
    check g.phase in {dpShowScore, dpScoring}
    check g.lastHitAmount > 0
    # One second of show score, then the point transfer.
    for _ in 0 ..< 200:
      tickDarts(g, 16, MinigameInput(), ev)
    check g.points < DartStartPoints

  test "perfect victory needs zero points in six throws":
    var rng = initCompatRandom(4)
    var g = initDarts(rng)
    g.points = 0
    g.throwsCount = 6
    check isPerfectVictory(g)
    g.throwsCount = 7
    check not isPerfectVictory(g)

suite "target range":
  test "the spawn schedule adds every vanilla target":
    var rng = initCompatRandom(8)
    let g = initTargetGame(rng)
    # 5+5+5 rows, 2+2 twins, 5+5 rows, 2 twins, 8*4 rows, 2 twins, 5+5+4.
    check g.targets.len == 79
    check g.timerToStart == TargetStartDelay
    check g.gameEndTimer == TargetRoundLength

  test "targets move one speed step per update and expire off the edge":
    var t = newTarget(16, TargetNearLane, TargetBasic, TargetMediumSpeed)
    check not t.spawned
    check t.positionX == TargetSpawnRight
    check t.speed == -TargetMediumSpeed
    discard updateTarget(t, 16)
    check t.spawned
    check t.positionX == TargetSpawnRight - TargetMediumSpeed
    t.positionX = 0
    t.speed = -TargetMediumSpeed
    check updateTarget(t, 16)

  test "a shot scores by target type and counts accuracy":
    var rng = initCompatRandom(9)
    var g = initTargetGame(rng)
    g.timerToStart = 0
    g.targets = @[MovingTarget(spawned: true, positionX: 100, positionY: 100,
                               targetType: TargetBonus)]
    g.cursorX = 110
    g.cursorY = 110
    var ev: MinigameEvents
    fireTarget(g, ev)
    check g.shotsFired == 1
    check g.successShots == 1
    check g.score == 2
    check g.targets.len == 0

  test "accuracy, score modifier and star tokens land on their milestones":
    var rng = initCompatRandom(10)
    var g = initTargetGame(rng)
    g.timerToStart = 0
    g.shotsFired = 11
    g.successShots = 5
    g.showResultsTimer = 14001
    var ev: MinigameEvents
    tickTarget(g, 1, MinigameInput(), ev)
    check g.accuracy == 50

    g.accuracy = 90
    g.score = 40
    g.showResultsTimer = 11001
    tickTarget(g, 1, MinigameInput(), ev)
    check g.modifierBonus == 2.5
    check g.score == 100

    g.score = 50
    g.showResultsTimer = 9001
    ev = MinigameEvents()
    tickTarget(g, 1, MinigameInput(), ev)
    # ((50*2-30)/10) = 7, 7*2.5 = 17, doubled = 34.
    check g.starTokensWon == 34
    check ev.tokensDelta == 34
