## Fair slingshot range, ported from StardewValley.Minigames/TargetGame.cs.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   TargetGame.cs:35-122      Target lanes, speeds, types
##   TargetGame.cs:127-180     Target.update movement and pause/return
##   TargetGame.cs:182-209     Target.shatter points (basic 1, bonus 2, deluxe 5)
##   TargetGame.cs:279-420     tick timers and the results milestones
##   TargetGame.cs:570-641     addTargets schedule
##   TargetGame.cs:297-302     star token formula
##
## The vanilla game runs on a temporary map with the farmer's slingshot and
## real projectiles. This port keeps the range's rules -- target spawn
## schedule, per-tick movement, hit points, timers, accuracy, score modifier
## and star tokens -- and replaces the projectile object with a cursor shot:
## confirm fires once at the cursor and hits the first spawned target whose
## rectangle contains it. That simplification is documented, not hidden.
##
## Leaf module: imports only ../rng and ./core.

import ../rng
import ./core

const
  TargetWidth* = 56             ## TargetGame.cs:35
  TargetSpawnRight* = 960       ## TargetGame.cs:36
  TargetBasic* = 0              ## TargetGame.cs:38
  TargetBonus* = 1              ## TargetGame.cs:40
  TargetDeluxe* = 2             ## TargetGame.cs:42
  TargetMediumSpeed* = 4        ## TargetGame.cs:44
  TargetSlowSpeed* = 2          ## TargetGame.cs:46
  TargetFastSpeed* = 5          ## TargetGame.cs:48
  TargetNearLane* = 448         ## TargetGame.cs:50
  TargetMiddleLane* = 320      ## TargetGame.cs:52
  TargetFarLane* = 128         ## TargetGame.cs:54
  TargetSuperNearLane* = 576   ## TargetGame.cs:56
  TargetBehindLane* = 832      ## TargetGame.cs:58
  TargetPauseFarRight* = 832    ## TargetGame.cs:60
  TargetPauseRight* = 704      ## TargetGame.cs:62
  TargetPauseMiddleRight* = 576 ## TargetGame.cs:64
  TargetPauseMiddleLeft* = 384 ## TargetGame.cs:66
  TargetPauseLeft* = 256       ## TargetGame.cs:68
  TargetPauseFarLeft* = 128    ## TargetGame.cs:70
  TargetStartDelay* = 1000     ## timerToStart (:253)
  TargetRoundLength* = 50000   ## gameEndTimer (:276)
  TargetResultsLength* = 16100 ## showResultsTimer after the fade (:392)
  TargetCursorSpeed* = 320.0   ## port input adaptation, pixels per second

type
  MovingTarget* = object
    positionX*, positionY*: int
    targetType*: int
    countdown*: int
    pauseX*: int
    pauseTime*: int
    speed*: int
    spawned*: bool
    atPause*: bool

  TargetGame* = object
    targets*: seq[MovingTarget]
    timerToStart*: int
    gameEndTimer*: int
    showResultsTimer*: int
    gameDone*: bool
    score*: int
    shotsFired*: int
    successShots*: int
    accuracy*: int
    starTokensWon*: int
    modifierBonus*: float64
    cursorX*, cursorY*: int
    finished*: bool
    rng*: CompatRandom

proc newTarget*(countdown, lane, targetType, speed: int;
               spawnFromRight = true; pauseAndReturn = -1;
               pauseTime = -1): MovingTarget =
  ## Target constructor (TargetGame.cs:84-95). Speed is per update, not per
  ## second: the C# moves Position.X by `speed` on every tick.
  result.countdown = countdown
  result.targetType = targetType
  result.speed = speed * (if spawnFromRight: -1 else: 1)
  result.positionX = if spawnFromRight: TargetSpawnRight else: 0
  result.positionY = lane
  result.pauseX = pauseAndReturn
  result.pauseTime = pauseTime

proc addRowOfTargets(g: var TargetGame; initialDelay, lane, delayBetween,
                     numberOfTargets, speed: int; spawnFromRight = true;
                     targetType = TargetBasic) =
  ## addRowOfTargetsOnLane (TargetGame.cs:620-633).
  for i in 0 ..< numberOfTargets:
    g.targets.add newTarget(initialDelay + i * delayBetween, lane, targetType,
                            speed, spawnFromRight)

proc addTwinPausers(g: var TargetGame; initialDelay, lane, pauseArea, speed,
                    pauseTime, targetType: int) =
  ## addTwinPausers (TargetGame.cs:604-618): one target pauses at pauseArea,
  ## its twin pauses at the mirrored spot, so they bounce between them.
  var pauseAndReturn = -1
  var spawnRight = false
  case pauseArea
  of TargetPauseFarLeft:
    pauseAndReturn = TargetPauseFarRight
    spawnRight = true
  of TargetPauseLeft:
    pauseAndReturn = TargetPauseRight
    spawnRight = true
  of TargetPauseMiddleLeft:
    pauseAndReturn = TargetPauseMiddleRight
    spawnRight = true
  of TargetPauseMiddleRight:
    pauseAndReturn = TargetPauseMiddleLeft
  of TargetPauseRight:
    pauseAndReturn = TargetPauseLeft
  of TargetPauseFarRight:
    pauseAndReturn = TargetPauseFarLeft
  else:
    discard
  g.targets.add newTarget(initialDelay, lane, targetType, speed, not spawnRight,
                          pauseArea, pauseTime)
  g.targets.add newTarget(initialDelay, lane, targetType, speed, spawnRight,
                          pauseAndReturn, pauseTime)

proc addTargets(g: var TargetGame) =
  ## TargetGame.addTargets (TargetGame.cs:570-601), in the original order.
  g.addRowOfTargets(0, TargetMiddleLane, 1500, 5, TargetMediumSpeed,
                    spawnFromRight = false)
  g.addRowOfTargets(4000, TargetNearLane, 1000, 5, TargetMediumSpeed)
  g.addRowOfTargets(8000, TargetFarLane, 2000, 5, TargetMediumSpeed,
                    spawnFromRight = false, targetType = TargetBonus)
  g.addTwinPausers(8000, TargetSuperNearLane, TargetPauseMiddleLeft,
                   TargetFastSpeed, 2000, TargetBonus)
  g.addTwinPausers(15000, TargetSuperNearLane, TargetPauseFarLeft,
                   TargetMediumSpeed, 4000, TargetBonus)
  g.addRowOfTargets(18000, TargetMiddleLane, 1500, 5, TargetMediumSpeed,
                    spawnFromRight = false)
  g.addRowOfTargets(21000, TargetNearLane, 1000, 5, TargetMediumSpeed)
  g.addTwinPausers(25000, TargetBehindLane, TargetPauseFarLeft,
                   TargetFastSpeed, 1500, TargetDeluxe)
  g.addRowOfTargets(27000, TargetSuperNearLane, 500, 8, TargetSlowSpeed)
  g.addRowOfTargets(28000, TargetNearLane, 500, 8, TargetSlowSpeed)
  g.addRowOfTargets(29000, TargetMiddleLane, 500, 8, TargetSlowSpeed)
  g.addRowOfTargets(30000, TargetFarLane, 500, 8, TargetSlowSpeed)
  g.addTwinPausers(36000, TargetBehindLane, TargetPauseFarLeft,
                   TargetFastSpeed, 2000, TargetDeluxe)
  g.addRowOfTargets(41000, TargetMiddleLane, 1500, 5, TargetMediumSpeed,
                    spawnFromRight = false)
  g.addRowOfTargets(42000, TargetNearLane, 1000, 5, TargetMediumSpeed)
  g.addRowOfTargets(43000, TargetFarLane, 1000, 4, TargetMediumSpeed,
                    spawnFromRight = false)

proc initTargetGame*(rng: CompatRandom): TargetGame =
  ## TargetGame() constructor (TargetGame.cs:248-280).
  result.rng = rng
  result.timerToStart = TargetStartDelay
  result.gameEndTimer = TargetRoundLength
  result.showResultsTimer = -1
  result.cursorX = TargetSpawnRight div 2
  result.cursorY = TargetNearLane
  result.accuracy = -1
  result.addTargets()

proc updateTarget*(t: var MovingTarget; dtMs: int): bool =
  ## Target.update (TargetGame.cs:127-180) without the projectile list. The
  ## caller handles hits. Returns true when the target leaves the range.
  if t.countdown > 0:
    t.countdown -= dtMs
    if t.countdown <= 0:
      t.spawned = true
  if t.spawned:
    if t.atPause:
      t.pauseTime -= dtMs
      if t.pauseTime <= 0:
        t.speed = -t.speed
        t.atPause = false
        t.pauseX = -1
    else:
      t.positionX += t.speed
      if t.pauseX != -1 and abs(t.pauseX - t.positionX) <= abs(t.speed):
        t.atPause = true
    if t.positionX < 0 or t.positionX + TargetWidth > TargetSpawnRight + 64:
      return true
  false

proc shatter*(g: var TargetGame; t: var MovingTarget;
              ev: var MinigameEvents) =
  ## Target.shatter points and cues (TargetGame.cs:182-209).
  var points = 0
  case t.targetType
  of TargetBasic:
    ev.play("breakingGlass")
    points = 1
  of TargetBonus:
    ev.play("potterySmash")
    points = 2
  of TargetDeluxe:
    ev.play("potterySmash")
    points = 5
  else:
    discard
  g.score += points
  inc g.successShots

proc fireTarget*(g: var TargetGame; ev: var MinigameEvents) =
  ## One slingshot shot at the cursor. Counts every shot, hits the first
  ## spawned target under the cursor, and removes non-basic targets on hit
  ## (TargetGame.cs:150-178).
  if g.showResultsTimer >= 0 or g.gameDone or g.timerToStart > 0:
    return
  inc g.shotsFired
  ev.play("slingshot")
  for i in 0 ..< g.targets.len:
    let t = g.targets[i]
    if not t.spawned:
      continue
    if g.cursorX >= t.positionX and g.cursorX < t.positionX + TargetWidth and
       g.cursorY >= t.positionY and g.cursorY < t.positionY + TargetWidth:
      var hit = g.targets[i]
      g.shatter(hit, ev)
      if hit.targetType != TargetBasic:
        g.targets[i] = hit
        g.targets.delete(i)
      else:
        g.targets[i] = hit
      return

proc tickTarget*(g: var TargetGame; dtMs: int; input: MinigameInput;
                 ev: var MinigameEvents) =
  ## TargetGame.tick (TargetGame.cs:279-420) plus the pad cursor.
  let dt = float64(dtMs) / 1000.0
  var dx = 0.0
  var dy = 0.0
  if input.heldLeft: dx -= 1.0
  if input.heldRight: dx += 1.0
  if input.heldUp: dy -= 1.0
  if input.heldDown: dy += 1.0
  if g.showResultsTimer < 0 and not g.gameDone:
    g.cursorX = min(TargetSpawnRight,
                    max(0, g.cursorX + int(dx * TargetCursorSpeed * dt)))
    g.cursorY = min(720, max(0, g.cursorY + int(dy * TargetCursorSpeed * dt)))
    if input.confirm:
      fireTarget(g, ev)

  if g.timerToStart > 0:
    g.timerToStart -= dtMs
    if g.timerToStart <= 0:
      ev.play("whistle")
  elif g.showResultsTimer >= 0:
    let before = g.showResultsTimer
    g.showResultsTimer -= dtMs
    if before > 16000 and g.showResultsTimer <= 16000:
      ev.play("smallSelect")
    if before > 14000 and g.showResultsTimer <= 14000:
      ev.play("smallSelect")
      ## Math.Max(0, Math.Round(successShots/(shotsFired-1), 2)*100). The
      ## vanilla division by zero when only one shot was fired is undefined
      ## in C#; the port reports 0 instead.
      if g.shotsFired > 1:
        g.accuracy = int(max(0.0,
          roundToEven(float64(g.successShots) / float64(g.shotsFired - 1), 2) *
          100.0))
      else:
        g.accuracy = 0
    if before > 11000 and g.showResultsTimer <= 11000:
      if g.accuracy >= 75:
        ev.play("newArtifact")
        var bonus = 1.5
        if g.accuracy >= 85: bonus = 2.0
        if g.accuracy >= 90: bonus = 2.5
        if g.accuracy >= 95: bonus = 3.0
        if g.accuracy >= 100: bonus = 4.0
        g.score = int(float32(g.score) * float32(bonus))
        g.modifierBonus = bonus
      else:
        ev.play("smallSelect")
    if before > 9000 and g.showResultsTimer <= 9000:
      if g.score >= 40:
        ev.play("reward")
        ## (int)((float)((score*2-30)/10) * 2.5f), doubled, cap 280 -> 500
        ## (TargetGame.cs:297-302).
        var tokens = int(float32((g.score * 2 - 30) div 10) * 2.5'f32)
        tokens *= 2
        if tokens > 280:
          tokens = 500
        g.starTokensWon = tokens
        ev.tokensDelta += tokens
      else:
        ev.play("fishEscape")
    if g.showResultsTimer <= 0:
      g.finished = true
  elif not g.gameDone:
    g.gameEndTimer -= dtMs
    if g.gameEndTimer <= 0:
      ev.play("whistle")
      g.gameEndTimer = 1000
      g.gameDone = true
    var i = 0
    while i < g.targets.len:
      var t = g.targets[i]
      if updateTarget(t, dtMs):
        g.targets.delete(i)
      else:
        g.targets[i] = t
        inc i
  elif g.gameDone and g.gameEndTimer > 0:
    g.gameEndTimer -= dtMs
    if g.gameEndTimer <= 0:
      g.showResultsTimer = TargetResultsLength
