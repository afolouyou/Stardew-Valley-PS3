## The token wheel at the Stardew Valley Fair, ported from
## StardewValley.Menus/WheelSpinGame.cs.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   WheelSpinGame.cs:30-43    wager, start velocity and deceleration
##   WheelSpinGame.cs:51-131   update: spin, luck nudges, win/lose, result text
##   WheelSpinGame.cs:144-150  draw (the wheel and the arrow)
##
## The C# menu spins the arrow once per update call and only uses the
## GameTime delta for the 1 s start delay and the SparklingText. The port keeps
## that split: rotation physics is per fixed tick (one vanilla frame), while
## the start delay and the 2500 ms result text use the millisecond delta.
##
## The arrow's resting sector decides the prize exactly like vanilla: the
## "win" half is the upper-right half (PI/2, 3*PI/2], flipped by the Fair
## event's specialEventVariable2. LuckLevel can add a last-moment nudge from
## the same .NET RNG stream (short-circuit order preserved).
##
## Leaf module: imports ../rng and ./core only.

import std/math
import ../rng
import ./core

const
  WheelStopVelocity* = PI / 80.0     ## WheelSpinGame.cs:58
  WheelDeceleration* = -0.0006283185307179586 ## :36
  WheelStartDelayMs* = 1000         ## :33
  WheelResultMs* = 2500            ## SparklingText default duration
  WheelLuckStart* = PI / 2.0       ## :61, :82
  WheelLuckEnd* = 4.319689898685965 ## :61, :69
  WheelWinEnd* = 4.71238898038469   ## :82 (3*PI/2)

type
  WheelSpinGame* = object
    ## One spin. Field names follow WheelSpinGame.cs.
    arrowRotation*: float64
    arrowRotationVelocity*: float64
    arrowRotationDeceleration*: float64
    timerBeforeStart*: int
    wager*: int
    doneSpinning*: bool
    ## Event.specialEventVariable2 flips which half pays out (:60, :80).
    specialEventVariable2*: bool
    luckLevel*: int
    ## SparklingText lifetime once the arrow stops.
    resultTimer*: int
    resultText*: string
    won*: bool
    finished*: bool
    rng*: CompatRandom

proc initWheelSpin*(rng: CompatRandom; wager: int; luckLevel = 0;
                    specialEventVariable2 = false): WheelSpinGame =
  ## WheelSpinGame constructor (:30-43), same RNG order: Next(0,15) then
  ## NextBool.
  result.rng = rng
  result.wager = max(0, wager)
  result.luckLevel = luckLevel
  result.specialEventVariable2 = specialEventVariable2
  result.timerBeforeStart = WheelStartDelayMs
  result.arrowRotationDeceleration = WheelDeceleration
  result.arrowRotationVelocity = PI / 16.0
  result.arrowRotationVelocity +=
    float64(result.rng.nextInt(0, 15)) * PI / 256.0
  if result.rng.nextBool():
    result.arrowRotationVelocity += PI / 64.0

proc tickWheelSpin*(g: var WheelSpinGame; dtMs: int;
                    ev: var MinigameEvents) =
  ## One update of WheelSpinGame.update (:51-131).
  if g.timerBeforeStart > 0:
    g.timerBeforeStart -= dtMs
    if g.timerBeforeStart <= 0:
      ev.play "cowboy_monsterhit"
  else:
    let previousVelocity = g.arrowRotationVelocity
    g.arrowRotationVelocity += g.arrowRotationDeceleration
    if g.arrowRotationVelocity <= WheelStopVelocity and
       previousVelocity > WheelStopVelocity:
      ## Faithful short-circuit order: the rotation test guards the RNG
      ## draw, and the special-event test guards its own branch.
      if g.arrowRotation > WheelLuckStart and
         g.arrowRotation <= WheelLuckEnd and
         g.rng.nextDouble() < float64(g.luckLevel) / 15.0:
        if g.specialEventVariable2:
          g.arrowRotationVelocity = PI / 48.0
          ev.play "dwop"
      elif (g.arrowRotation + PI) mod (PI * 2.0) <= WheelLuckEnd and
           not g.specialEventVariable2 and
           g.rng.nextDouble() < float64(g.luckLevel) / 20.0:
        g.arrowRotationVelocity = PI / 48.0
        ev.play "dwop"
    if g.arrowRotationVelocity <= 0.0 and not g.doneSpinning:
      g.doneSpinning = true
      g.arrowRotationDeceleration = 0.0
      g.arrowRotationVelocity = 0.0
      var win = false
      if g.arrowRotation > WheelLuckStart and g.arrowRotation <= WheelWinEnd:
        if not g.specialEventVariable2:
          win = true
      elif g.specialEventVariable2:
        win = true
      g.won = win
      if win:
        ev.play "reward"
        g.resultText = "You won!"
        ev.tokensDelta += g.wager
      else:
        g.resultText = "You lost."
        ev.play "fishEscape"
        ev.tokensDelta -= g.wager
      g.resultTimer = WheelResultMs
    let before = g.arrowRotation
    g.arrowRotation += g.arrowRotationVelocity
    if before mod (PI / 2.0) > g.arrowRotation mod (PI / 2.0):
      ev.play "Cowboy_gunshot"
    g.arrowRotation = g.arrowRotation mod (PI * 2.0)
  if g.resultTimer > 0:
    g.resultTimer -= dtMs
    if g.resultTimer <= 0:
      g.finished = true
      ev.finished = true
