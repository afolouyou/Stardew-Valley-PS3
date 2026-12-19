## Shared contract for the pure minigame layer.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   StardewValley.Minigames/IMinigame.cs   tick/input/draw/unload/forceQuit
##
## The C# interface is presentation-heavy (SpriteBatch, Keys, mouse), so the
## port keeps the *rules* here and pushes drawing to render/minigame_view.nim
## and pad layout to ui/minigame_ui.nim. Every game is step-driven by an
## integer millisecond delta (the fixed 60 Hz step on device), and every random
## draw comes from an injected .NET-compatible generator (sim/rng.nim), so the
## host suite can assert exact sequences.
##
## Leaf module: imports only ../rng.

import std/math
import ../rng

type
  MinigameKind* = enum
    ## The four player-facing games of this wave. `minigameId()` in C#
    ## returns exactly these strings (Slots.cs, CalicoJack.cs, Darts.cs,
    ## TargetGame.cs).
    mgkSlots = "Slots"
    mgkCalicoJack = "CalicoJack"
    mgkDarts = "Darts"
    mgkTargetGame = "TargetGame"
    mgkMineCart = "MineCart"
    mgkPrairieKing = "PrairieKing"
    ## The three Stardew Valley Fair attractions. WheelSpinGame and
    ## StrengthGame are IClickableMenus and FishingGame an IMinigame in
    ## vanilla; the port treats all three as pad-driven full screens.
    mgkWheelSpin = "WheelSpin"
    mgkStrength = "Strength"
    mgkFairFishing = "FishingGame"

  MinigameInput* = object
    ## Edge-triggered pad state, already folded by the host: menus act on
    ## presses, never on held directions (Game1.cs:4885). `confirmHeld` is the
    ## raw held state, which the dart charge needs.
    up*, down*, left*, right*: bool
    confirm*, cancel*, secondary*: bool
    confirmHeld*: bool
    ## Raw held directions, for the aim-driven games (darts and the target
    ## range). Menus keep using the edge fields above.
    heldUp*, heldDown*, heldLeft*, heldRight*: bool

  MinigameSound* = object
    ## One requested cue. The field is the vanilla cue name; the host maps
    ## the ones it has to its Sfx table and drops the rest. Keeping the
    ## vanilla name here means the sim never imports host audio.
    name*: string

  MinigameEvents* = object
    ## Everything one update produced that leaves the pure layer.
    sounds*: seq[MinigameSound]
    coinsDelta*: int
    tokensDelta*: int
    finished*: bool
    message*: string

  MinigameAction* = enum
    ## Menu rows of the casino games, named after what they do.
    maNone
    maSpin10
    maSpin100
    maDone
    maHit
    maStand
    maDoubleOrNothing
    maPlayAgain
    maQuit

proc play*(ev: var MinigameEvents; name: string) =
  ## Queue one vanilla cue name. Empty names are ignored.
  if name.len > 0:
    ev.sounds.add MinigameSound(name: name)

proc randomFloat*(rng: var CompatRandom; minValue, maxValue: float64): float64 =
  ## Utility.RandomFloat: min + (max - min) * NextDouble.
  minValue + (maxValue - minValue) * rng.nextDouble()

proc roundHalfEven*(value: float64): float64 =
  ## C# Math.Round(double) defaults to MidpointRounding.ToEven; Nim's round
  ## is half away from zero, which differs exactly on .5 midpoints.
  let base = floor(value)
  let fraction = value - base
  if fraction > 0.5:
    base + 1.0
  elif fraction < 0.5:
    base
  elif int64(base) mod 2 == 0:
    base
  else:
    base + 1.0

proc roundToEven*(value: float64; digits: int): float64 =
  ## Math.Round(value, digits, MidpointRounding.ToEven).
  var scale = 1.0
  for _ in 0 ..< digits:
    scale *= 10.0
  roundHalfEven(value * scale) / scale

proc csMod*(x, y: int): int =
  ## C# `%` on ints (sign of the dividend). Nim's `mod` already matches for
  ## the positive divisors used here, but spelling it out keeps the port
  ## honest if a negative divisor ever appears.
  x - (x div y) * y
