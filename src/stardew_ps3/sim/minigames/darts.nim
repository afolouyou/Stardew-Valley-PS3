## Pirate-cove darts, ported from StardewValley.Minigames/Darts.cs.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   Darts.cs:74-76,96     starts at 301 points with 20 darts
##   Darts.cs:129-200      SetGameState transitions
##   Darts.cs:226-305      tick: aim wobble, charge, fire, scoring
##   Darts.cs:418-468      board scoring (bullseye/bull/rings/sectors)
##   Darts.cs:654-661      perfect victory = 0 points in <= 6 throws
##
## The C# aims with the mouse. This port aims with the D-pad at
## DartCursorSpeed pixels per second in the 320x320 logical board, which is an
## input adaptation, not a vanilla rule; everything downstream of the aim
## position is the vanilla rule set. Random draws use the injected generator.
##
## Leaf module: imports only std/math, ../rng and ./core.

import std/math
import ../rng
import ./core

const
  DartBoardSize* = 320        ## Darts.cs:923-924 screenWidth/screenHeight
  DartBoardCenter* = 160.0    ## dartBoardCenter (:937)
  DartStartPoints* = 301     ## Darts.cs:74
  DartCount* = 20            ## startingDartCount :96
  DartCursorSpeed* = 160.0   ## port input adaptation, pixels per second
  ## Sector order clockwise from the top, Darts.cs:444-448.
  DartSectors* = [20, 1, 18, 4, 13, 6, 10, 15, 2, 17,
                  3, 19, 7, 16, 8, 11, 14, 9, 12, 5]

type
  DartsPhase* = enum
    dpAiming, dpCharging, dpFiring, dpShowScore, dpScoring, dpGameOver

  DartsGame* = object
    phase*: DartsPhase
    stateTimer*: float64      ## seconds
    elapsed*: float64        ## total seconds, drives the aim wobble
    cursorX*, cursorY*: float64
    aimX*, aimY*: float64
    chargeTime*: float64
    chargeDirection*: float64
    canCancelShot*: bool
    hangTime*: float64
    dartTime*: float64
    throwStartX*, throwStartY*: float64
    dartX*, dartY*: float64
    previousPoints*: int
    points*: int
    nextPointTransferTime*: float64
    lastHitString*: string
    lastHitAmount*: int
    lastHitWasDouble*: bool
    alternateText*: string
    gameOverString*: string
    dartCount*: int
    startingDartCount*: int
    throwsCount*: int
    rng*: CompatRandom

proc initDarts*(rng: CompatRandom; dartCount = DartCount): DartsGame =
  ## Darts(int dart_count = 20) + SetGameState(Aiming) (:74-96, :129-140).
  result.rng = rng
  result.startingDartCount = dartCount
  result.dartCount = dartCount
  result.points = DartStartPoints
  result.phase = dpAiming
  result.cursorX = DartBoardCenter
  result.cursorY = DartBoardCenter
  result.dartTime = -1.0
  result.chargeTime = 1.0

proc isAiming*(g: DartsGame): bool =
  ## Darts.IsAiming (:341-348).
  g.phase == dpAiming and g.cursorX > 0.0 and g.cursorX < 320.0 and
  g.cursorY > 0.0 and g.cursorY < 320.0

proc radiusFromCharge*(g: DartsGame): float64 =
  ## GetRadiusFromCharge: sqrt(charge) (:350-353).
  sqrt(g.chargeTime)

proc setPhase(g: var DartsGame; phase: DartsPhase; ev: var MinigameEvents) =
  ## Darts.SetGameState's exit/enter effects (:105-200).
  case g.phase
  of dpScoring:
    g.previousPoints = g.points
    g.alternateText = ""
  of dpCharging:
    discard  # the charge cue stops; the host drops the cue on phase change
  else:
    discard
  g.phase = phase
  case phase
  of dpAiming:
    g.dartTime = -1.0
  of dpCharging:
    g.chargeTime = 1.0
    g.chargeDirection = -1.0
    g.canCancelShot = true
    ev.play("SinWave")
  of dpFiring:
    g.throwStartX = g.aimX + randomFloat(g.rng, -64.0, 64.0)
    g.throwStartY = g.aimY + 200.0
    ev.play("FishHit")
    g.hangTime = 0.25
  of dpShowScore:
    g.stateTimer = 1.0
  of dpGameOver:
    if g.points == 0:
      g.gameOverString = "You win!"
      ev.play("yoba")
    else:
      g.gameOverString = "You lose"
      ev.play("slimedead")
    g.stateTimer = 3.0
  of dpScoring:
    discard

proc pointsForAim*(g: var DartsGame; ev: var MinigameEvents): int =
  ## Darts.GetPointsForAim (:418-468), exact radii and sector maths.
  let dx = DartBoardCenter - g.aimX
  let dy = DartBoardCenter - g.aimY
  let distance = sqrt(dx * dx + dy * dy)
  if distance < 5.0:
    ev.play("parrot")
    g.lastHitWasDouble = true
    g.lastHitString = "Bullseye"
    return 50
  if distance < 12.0:
    ev.play("parrot")
    g.lastHitString = "Bull"
    return 25
  if distance > 88.0:
    ev.play("fishEscape")
    g.lastHitString = "Off the board"
    return 0
  var angle = arctan2(dy, dx) * (180.0 / PI)
  angle -= 81.0
  if angle < 0.0:
    angle += 360.0
  let sectorIndex = int(angle / 18.0)
  var sector = 0
  if sectorIndex < DartSectors.len:
    sector = DartSectors[sectorIndex]
  if distance >= 46.0 and distance < 55.0:
    ev.play("parrot")
    g.lastHitString = $sector & "x3"
    return sector * 3
  if distance >= 79.0:
    g.lastHitWasDouble = true
    ev.play("parrot")
    g.lastHitString = $sector & "x2"
    return sector * 2
  g.lastHitString = $sector
  sector

proc fireDart(g: var DartsGame; ev: var MinigameEvents) =
  ## FireDart (:470-473): the C# override only changes state; the actual
  ## throw is animated in Firing.
  setPhase(g, dpFiring, ev)

proc tickDarts*(g: var DartsGame; dtMs: int; input: MinigameInput;
                ev: var MinigameEvents) =
  ## Darts.tick (:226-305) plus the pad aim adaptation.
  if g.phase == dpGameOver and input.confirm:
    ev.finished = true
    ev.play("bigDeSelect")
    return
  let dt = float64(dtMs) / 1000.0
  g.elapsed += dt
  if g.stateTimer > 0.0:
    g.stateTimer -= dt
    if g.stateTimer <= 0.0:
      g.stateTimer = 0.0
      case g.phase
      of dpShowScore:
        if g.lastHitAmount == 0:
          if g.dartCount <= 0:
            setPhase(g, dpScoring, ev)
          else:
            setPhase(g, dpAiming, ev)
        else:
          g.nextPointTransferTime = 0.5
          setPhase(g, dpScoring, ev)
      of dpGameOver:
        ev.finished = true
        ev.play("bigDeSelect")
        return
      else:
        discard

  ## Pad aim: held direction at a constant speed, clamped to the board.
  if g.phase == dpAiming or g.phase == dpCharging:
    var dx = 0.0
    var dy = 0.0
    if input.heldLeft: dx -= 1.0
    if input.heldRight: dx += 1.0
    if input.heldUp: dy -= 1.0
    if input.heldDown: dy += 1.0
    if dx != 0.0 and dy != 0.0:
      dx *= 0.707
      dy *= 0.707
    g.cursorX = clamp(g.cursorX + dx * DartCursorSpeed * dt, 0.0, 320.0)
    g.cursorY = clamp(g.cursorY + dy * DartCursorSpeed * dt, 0.0, 320.0)

  case g.phase
  of dpAiming:
    g.chargeTime = 1.0
    g.aimX = g.cursorX + sin(g.elapsed * 0.75) * 32.0
    g.aimY = g.cursorY + sin(g.elapsed * 1.5) * 32.0
    if input.confirm and isAiming(g):
      setPhase(g, dpCharging, ev)
  of dpCharging:
    g.chargeTime += dt * g.chargeDirection
    if g.chargeDirection < 0.0 and g.chargeTime < 0.0:
      g.canCancelShot = false
      g.chargeTime = 0.0
      g.chargeDirection = 1.0
    elif g.chargeDirection > 0.0 and g.chargeTime >= 1.0:
      g.chargeTime = 1.0
      g.chargeDirection = -1.0
    if not input.confirmHeld:
      if g.chargeTime > 0.8 and g.canCancelShot:
        setPhase(g, dpAiming, ev)
        g.chargeTime = 0.0
      else:
        dec g.dartCount
        inc g.throwsCount
        fireDart(g, ev)
  of dpFiring:
    if g.hangTime > 0.0:
      g.hangTime -= dt
      if g.hangTime <= 0.0:
        let angle = randomFloat(g.rng, 0.0, PI * 2.0)
        g.aimX += sin(angle) * randomFloat(g.rng, 0.0, g.radiusFromCharge() * 32.0)
        g.aimY += cos(angle) * randomFloat(g.rng, 0.0, g.radiusFromCharge() * 32.0)
        ev.play("cast")
        g.dartTime = 0.0
        g.dartX = g.throwStartX
        g.dartY = g.throwStartY
    elif g.dartTime >= 0.0:
      g.dartTime += dt / 0.75
      g.dartX = g.throwStartX + (g.aimX - g.throwStartX) * g.dartTime
      g.dartY = g.throwStartY + (g.aimY - g.throwStartY) * g.dartTime
      if g.dartTime >= 1.0:
        ev.play("Cowboy_gunshot")
        g.lastHitAmount = pointsForAim(g, ev)
        setPhase(g, dpShowScore, ev)
  of dpScoring:
    if g.lastHitAmount > 0:
      if g.nextPointTransferTime > 0.0:
        g.nextPointTransferTime -= dt
        if g.nextPointTransferTime < 0.0:
          var step = 1
          if g.lastHitAmount > 10 and g.points > 10:
            step = 10
          g.points -= step
          g.lastHitAmount -= step
          ev.play("moneyDial")
          g.nextPointTransferTime = 0.05
          if g.points < 0:
            g.alternateText = "You went over!"
            ev.play("fishEscape")
            g.nextPointTransferTime = 1.0
            g.lastHitAmount = 0
    else:
      if g.nextPointTransferTime > 0.0:
        g.nextPointTransferTime -= dt
      if g.nextPointTransferTime <= 0.0:
        g.nextPointTransferTime = 0.0
        if g.points == 0:
          setPhase(g, dpGameOver, ev)
        else:
          if g.points < 0:
            g.points = g.previousPoints
          if g.dartCount <= 0:
            setPhase(g, dpGameOver, ev)
          else:
            setPhase(g, dpAiming, ev)
  of dpShowScore, dpGameOver:
    discard

proc isPerfectVictory*(g: DartsGame): bool =
  ## Darts.IsPerfectVictory (:654-661).
  g.points == 0 and g.throwsCount <= 6
