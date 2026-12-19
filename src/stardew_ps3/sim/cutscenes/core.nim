## Shared contract for the pure cutscene layer.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   StardewValley.Minigames/IMinigame.cs   tick/input/draw/unload
##   StardewValley.Minigames/Intro.cs
##   StardewValley.Minigames/GrandpaStory.cs
##   StardewValley.Minigames/BoatJourney.cs
##
## Like sim/minigames, the C# classes mix rules with SpriteBatch drawing and
## mouse input. The port keeps only the rules here: each scene is stepped by an
## integer millisecond delta (the fixed 60 Hz step on device) and every random
## draw comes from an injected .NET-compatible generator (sim/rng.nim), so the
## host suite can assert exact sequences. Drawing lives in
## render/cutscene_view.nim and pad layout in ui/cutscene_ui.nim.
##
## Leaf module: imports only ../rng.

import std/math
import ../rng

proc nextInt*(rng: var CompatRandom; maxValue: int): int =
  ## int overload of Random.Next(maxValue) for the scene code, which works in
  ## platform ints; the .NET semantics live in sim/rng.
  int(rng.nextInt(int32(maxValue)))

proc nextInt*(rng: var CompatRandom; minValue, maxValue: int): int =
  ## int overload of Random.Next(minValue, maxValue).
  int(rng.nextInt(int32(minValue), int32(maxValue)))

type
  CutsceneKind* = enum
    ## The three playable scenes of this wave. The string value matches the
    ## C# class name so debug_start and logs read the same.
    ckIntro = "Intro"
    ckGrandpaStory = "GrandpaStory"
    ckBoatJourney = "BoatJourney"

  CutsceneInput* = object
    ## Edge-triggered pad state folded by the host. Cutscenes act on presses.
    confirm*, cancel*: bool
    confirmHeld*: bool

  CutsceneSound* = object
    ## One requested vanilla cue name. The host maps the names it has onto its
    ## Sfx table and drops the rest, exactly like minigameSfx.
    name*: string

  CutsceneEvents* = object
    ## Everything one update produced that leaves the pure layer.
    sounds*: seq[CutsceneSound]
    music*: string        ## Last requested track ("" = no change).
    finished*: bool
    message*: string

proc play*(ev: var CutsceneEvents; name: string) =
  ## Queue one vanilla cue name; empty names are ignored.
  if name.len > 0:
    ev.sounds.add CutsceneSound(name: name)

proc music*(ev: var CutsceneEvents; track: string) =
  ## Request a music track once. Empty and "none" leave the current track.
  if track.len > 0 and track != "none":
    ev.music = track

proc clamp01*(value: float): float =
  max(0.0, min(1.0, value))

proc dropFront*[T](s: var seq[T]; n: int) =
  ## Remove the first n entries (the C# List.RemoveRange(0, n)).
  if n >= s.len:
    s.setLen(0)
  elif n > 0:
    s = s[n .. ^1]

proc moveTowards*(current, target, maxDelta: float): float =
  ## Utility.MoveTowards (MathUtils): step at most maxDelta toward target.
  if abs(target - current) <= maxDelta:
    target
  elif target > current:
    current + maxDelta
  else:
    current - maxDelta

proc lerp*(a, b, t: float): float =
  a + (b - a) * t

proc catmullRom*(p0, p1, p2, p3: tuple[x, y: float],
                 t: float): tuple[x, y: float] =
  ## Vector2.CatmullRom, kept here so the boat path is host-testable without
  ## the renderer.
  let t2 = t * t
  let t3 = t2 * t
  result.x = 0.5 * ((2.0 * p1.x) + (-p0.x + p2.x) * t +
                   (2.0 * p0.x - 5.0 * p1.x + 4.0 * p2.x - p3.x) * t2 +
                   (-p0.x + 3.0 * p1.x - 3.0 * p2.x + p3.x) * t3)
  result.y = 0.5 * ((2.0 * p1.y) + (-p0.y + p2.y) * t +
                   (2.0 * p0.y - 5.0 * p1.y + 4.0 * p2.y - p3.y) * t2 +
                   (-p0.y + 3.0 * p1.y - 3.0 * p2.y + p3.y) * t3)

proc length*(p: tuple[x, y: float]): float =
  sqrt(p.x * p.x + p.y * p.y)

proc distance*(a, b: tuple[x, y: float]): float =
  sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y))

proc csMod*(x, y: int): int =
  ## C# `%` on ints (sign of the dividend).
  x - (x div y) * y
