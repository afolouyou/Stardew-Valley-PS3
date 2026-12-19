## Wave 13 weather FX lane: the lightning small/big split, its DelayedAction
## queue (thunder_small + second screen flash), faithful rain camera wrapping
## and the debris gust/gravity branches. Pure host tests, no assets.

import std/[math, unittest]
import stardew_ps3/sim/[calendar, climate_visual]
import stardew_ps3/render/[climate_view, scene]

const
  FrameMs = 16

proc findStrike(want: LightningStrike, luck = 0.0'f64):
    tuple[state: ClimateState, time: int] =
  ## Deterministically search the ten-minute time axis for an outcome. The
  ## roll is CreateRandom(uniqueId, daysPlayed, timeOfDay), so a fixed
  ## id/day/time always reproduces the same strike.
  for t in 0 ..< 5000:
    var s: ClimateState
    initClimate(s, 1)
    if rollLightningStrike(s, 42'u64, 7, t, luck) == want:
      return (s, t)
  raise newException(ValueError, "no strike of the requested kind in range")

proc countPending(state: ClimateState, kind: PendingEffectKind): int =
  for i in 0 ..< state.pendingCount:
    if state.pending[i].kind == kind:
      inc result

suite "wave13 lightning split and delayed actions":
  test "both flash kinds and a miss occur on the deterministic axis":
    var bigs = 0
    var smalls = 0
    var misses = 0
    for t in 0 ..< 500:
      var s: ClimateState
      initClimate(s, 1)
      case rollLightningStrike(s, 42'u64, 7, t, 0.0)
      of lsBig: inc bigs
      of lsSmall: inc smalls
      of lsNone: inc misses
    check bigs > 0
    check smalls > 0
    check misses > 0

  test "overwhelming luck forces the big flash with no delayed cue":
    var s: ClimateState
    initClimate(s, 1)
    check rollLightningStrike(s, 42'u64, 7, 2100, 2.0) == lsBig
    check s.flash >= 0.5
    check s.pendingCount == 0
    check s.lastStrike == lsBig

  test "a small flash always queues thunder_small in 500..1499 ms":
    let found = findStrike(lsSmall)
    check found.state.lastStrike == lsSmall
    check found.state.flash >= 0.5
    check countPending(found.state, peThunderSmall) == 1
    for i in 0 ..< found.state.pendingCount:
      if found.state.pending[i].kind == peThunderSmall:
        check found.state.pending[i].delayMs >= 500
        check found.state.pending[i].delayMs < 1500

  test "the second screen flash only exists when the roll says so":
    var withFlash = 0
    var withoutFlash = 0
    for t in 0 ..< 500:
      var s: ClimateState
      initClimate(s, 1)
      if rollLightningStrike(s, 42'u64, 7, t, 0.0) == lsSmall:
        if countPending(s, peSmallFlash) == 1:
          inc withFlash
          for i in 0 ..< s.pendingCount:
            if s.pending[i].kind == peSmallFlash:
              check s.pending[i].delayMs >= 500
              check s.pending[i].delayMs < 1000
              check s.pending[i].intensity >= 0.3
              check s.pending[i].intensity < 1.4
        else:
          inc withoutFlash
    check withFlash > 0
    check withoutFlash > 0

  test "thunder_small fires once, on the first frame at or after its delay":
    let found = findStrike(lsSmall)
    var s = found.state
    var delay = -1
    for i in 0 ..< s.pendingCount:
      if s.pending[i].kind == peThunderSmall:
        delay = s.pending[i].delayMs
    check delay >= 500

    var elapsed = 0
    var fired = false
    var pops = 0
    for _ in 0 ..< 200:
      updateClimate(s, skyStorm, Spring, 1280, 720, FrameMs)
      elapsed += FrameMs
      var cue = s.popSound()
      while cue != csNone:
        if cue == csThunderSmall:
          inc pops
          if not fired:
            fired = true
            check elapsed >= delay
            check elapsed < delay + FrameMs
        cue = s.popSound()
      if fired:
        break
    check fired
    check pops == 1
    # Nothing is left queued after the single thunder.
    check s.popSound() == csNone

  test "the delayed screen flash sets Game1.flashAlpha when it fires":
    var s: ClimateState
    var intensity = -1.0'f32
    var delay = -1
    for t in 0 ..< 5000:
      var candidate: ClimateState
      initClimate(candidate, 1)
      if rollLightningStrike(candidate, 42'u64, 7, t, 0.0) == lsSmall:
        for i in 0 ..< candidate.pendingCount:
          if candidate.pending[i].kind == peSmallFlash:
            s = candidate
            intensity = candidate.pending[i].intensity
            delay = candidate.pending[i].delayMs
            break
      if delay >= 0:
        break
    check delay >= 0

    var elapsed = 0
    var seen = false
    for _ in 0 ..< 200:
      updateClimate(s, skyStorm, Spring, 1280, 720, FrameMs)
      elapsed += FrameMs
      if elapsed >= delay:
        # Vanilla's flashAlpha may exceed 1; the draw clamps with Math.Min
        # (Game1.cs:14192), and the state stores the clamped value.
        check s.flash == min(1.0'f32, intensity)
        seen = true
        break
    check seen

  test "the pending queue is capped and never overflows the array":
    var s: ClimateState
    initClimate(s, 1)
    for _ in 0 ..< 100:
      # Every small strike pushes at least one entry; the array must not grow.
      discard rollLightningStrike(s, 42'u64, 7, 100, 0.0)
    check s.pendingCount <= MaxPendingEffects

suite "wave13 rain camera and debris fidelity":
  test "rain drops wrap on all four viewport edges like vanilla":
    var s: ClimateState
    initClimate(s, 5)
    updateClimate(s, skyRain, Spring, 1280, 720, FrameMs)

    s.rain[0] = RainDrop(x: -70.0'f32, y: 10.0'f32, frame: 0, accumulator: 0)
    updateRaindropPosition(s, 1280, 720, cameraDX = 10, cameraDY = 0)
    check s.rain[0].x == 1280.0'f32

    s.rain[0] = RainDrop(x: 2000.0'f32, y: 10.0'f32, frame: 0, accumulator: 0)
    updateRaindropPosition(s, 1280, 720, cameraDX = -10, cameraDY = 0)
    check s.rain[0].x == -64.0'f32

    s.rain[0] = RainDrop(x: 10.0'f32, y: 800.0'f32, frame: 0, accumulator: 0)
    updateRaindropPosition(s, 1280, 720, cameraDX = 0, cameraDY = -10)
    check s.rain[0].y == -64.0'f32

    s.rain[0] = RainDrop(x: 10.0'f32, y: -70.0'f32, frame: 0, accumulator: 0)
    updateRaindropPosition(s, 1280, 720, cameraDX = 0, cameraDY = 10)
    check s.rain[0].y == 720.0'f32

  test "debris updates are deterministic across the new random branches":
    var a, b: ClimateState
    initClimate(a, 77)
    initClimate(b, 77)
    for _ in 0 ..< 800:
      updateClimate(a, skyDebris, Fall, 1280, 720, FrameMs)
      updateClimate(b, skyDebris, Fall, 1280, 720, FrameMs)
    check a.debrisCount == b.debrisCount
    for i in 0 ..< a.debrisCount:
      check a.debris[i].x == b.debris[i].x
      check a.debris[i].y == b.debris[i].y
      check a.debris[i].dy == b.debris[i].dy
      check a.debris[i].animationIndex == b.debris[i].animationIndex

  test "a falling leaf's gravity pulls dy up by 0.01 per frame":
    var s: ClimateState
    initClimate(s, 3)
    updateClimate(s, skyDebris, Winter, 1280, 720, FrameMs)
    check s.debrisCount >= 1
    s.debris[0].dy = -1.0'f32
    s.debris[0].blowing = false
    updateClimate(s, skyDebris, Winter, 1280, 720, FrameMs)
    check abs(s.debris[0].dy - (-0.99'f32)) < 1e-5

  test "spring gusts eventually set blowing":
    var s: ClimateState
    initClimate(s, 21)
    updateClimate(s, skyDebris, Spring, 1280, 720, FrameMs)
    var seen = false
    for _ in 0 ..< 3000:
      updateClimate(s, skyDebris, Spring, 1280, 720, FrameMs)
      for i in 0 ..< s.debrisCount:
        if s.debris[i].blowing:
          seen = true
    check seen

  test "the climate pass stays inside the command budget at 1080p":
    check climateQuadBudget(1920, 1080) < 6000
    check climateQuadBudget(1920, 1080) < 8192

  test "rain sound transitions cover start, stop and storm":
    check climateSoundEvent(skyClear, skyRain, true) == csRainStart
    check climateSoundEvent(skyRain, skyStorm, true) == csNone
    check climateSoundEvent(skyStorm, skyClear, true) == csRainStop
    check climateSoundEvent(skyClear, skyRain, false) == csNone
