## Wave 15 weather/climate fidelity: the lightning bolt sprite state
## (Utility.drawLightningBolt), per-target bolt positions, the fruit-tree
## strike countdown and the deterministic flash/bolt timing. Pure host tests.

import std/[options, unittest]

import stardew_ps3/sim/[calendar, climate_visual, lighting, music_director,
                     weather]
import stardew_ps3/render/[climate_view, scene]

const FrameMs = 16

proc boltSpriteCount(quads: seq[SceneQuad]): int =
  for q in quads:
    if q.kind == quadSprite and q.srcX == 644 and q.srcY == 1078:
      inc result

suite "wave15 lightning bolt":
  test "segment count matches drawLightningBolt's stacking loop":
    # ceil(strikeY / 228), clamped at zero.
    check boltSegmentCount(0.0'f32) == 0
    check boltSegmentCount(100.0'f32) == 1
    check boltSegmentCount(228.0'f32) == 1
    check boltSegmentCount(229.0'f32) == 2
    check boltSegmentCount(456.0'f32) == 2
    check boltSegmentCount(457.0'f32) == 3

  test "bolt position per strike branch":
    # tile * 64 + (32, 0) for rods and killed crops (Utility.cs:3454, :3487).
    check lightningBoltPosition(ltRod, 5, 7) == (352.0'f32, 448.0'f32)
    check lightningBoltPosition(ltCrop, 5, 7) == (352.0'f32, 448.0'f32)
    # tile * 64 + (32, -128) for fruit trees and destroyed terrain
    # (Utility.cs:3471, :3482).
    check lightningBoltPosition(ltFruitTree, 5, 7) == (352.0'f32, 320.0'f32)
    check lightningBoltPosition(ltDestroyedTerrain, 5, 7) ==
      (352.0'f32, 320.0'f32)

  test "spawn sets the 200 ms delay, full alpha and rolled segments":
    var s: ClimateState
    initClimate(s, 1)
    spawnLightningBolt(s, 100.0'f32, 500.0'f32)
    check s.boltActive
    check s.boltDelayMs == BoltDelayMs
    check s.boltAlpha == 1.0'f32
    check s.boltSegments == boltSegmentCount(500.0'f32)
    check s.boltSegments == 3

  test "the bolt waits out the delay then fades 0.025 per update":
    var s: ClimateState
    initClimate(s, 1)
    spawnLightningBolt(s, 0.0'f32, 500.0'f32)
    while s.boltDelayMs > 0:
      updateBolt(s, FrameMs)
    # The update that crosses zero still shows full alpha.
    check s.boltAlpha == 1.0'f32
    updateBolt(s, FrameMs)
    check abs(s.boltAlpha - 0.975'f32) < 1e-6
    var updates = 1
    while s.boltActive and updates < 100:
      updateBolt(s, FrameMs)
      inc updates
    # 40 updates of 0.025 reach zero; f32 accumulation can need one more.
    check updates in {40, 41}
    check not s.boltActive
    check s.boltAlpha == 0.0'f32

  test "updateClimate advances the bolt too":
    var s: ClimateState
    initClimate(s, 1)
    spawnLightningBolt(s, 0.0'f32, 500.0'f32)
    for _ in 0 ..< 20:
      updateClimate(s, skyClear, Spring, 1280, 720, FrameMs)
    check s.boltDelayMs <= 0
    check s.boltAlpha < 1.0'f32

suite "wave15 fruit tree strike countdown":
  test "a struck tree loses its fruit four days later":
    # Utility.cs:3467 sets 4; FruitTree.cs:537-543 decrements and clears.
    var countdown = FruitTreeLightningCountdown
    var fruit = 3
    for day in 1 .. 3:
      fruitTreeLightningDayUpdate(countdown, fruit)
      check countdown == 4 - day
      check fruit == 3
    fruitTreeLightningDayUpdate(countdown, fruit)
    check countdown == 0
    check fruit == 0
    # Further days leave an un-struck tree untouched.
    fruitTreeLightningDayUpdate(countdown, fruit)
    check countdown == 0
    check fruit == 0

suite "wave15 bolt rendering":
  test "the bolt draws stacked Cursors segments above the strike point":
    var s: ClimateState
    initClimate(s, 1)
    s.boltActive = true
    s.boltDelayMs = 0
    s.boltAlpha = 1.0'f32
    s.boltX = 100.0'f32
    s.boltY = 500.0'f32
    s.boltSegments = 2
    var quads: seq[SceneQuad]
    buildClimateQuads(s, quads, 1280, 720, LightWhite, true, false, false,
                      9, 1024, 1024, cameraX = 10, cameraY = 20)
    check boltSpriteCount(quads) == 2
    var seen: seq[tuple[x, y: int]]
    for q in quads:
      if q.kind == quadSprite and q.srcX == 644:
        seen.add (q.dstX, q.dstY)
    # baseX = 100 - 74 - 10; first segment top = 500 - 228 - 20.
    check seen[0] == (16, 252)
    check seen[1] == (16, 24)

  test "nothing is drawn during the 200 ms delay":
    var s: ClimateState
    initClimate(s, 1)
    s.boltActive = true
    s.boltDelayMs = BoltDelayMs
    s.boltAlpha = 1.0'f32
    s.boltX = 100.0'f32
    s.boltY = 500.0'f32
    s.boltSegments = 2
    var quads: seq[SceneQuad]
    buildClimateQuads(s, quads, 1280, 720, LightWhite, true, false, false,
                      9, 1024, 1024)
    check boltSpriteCount(quads) == 0

  test "a bolt above tile zero has no segments":
    check boltSegmentCount(0.0'f32) == 0

suite "wave15 music and weather review":
  test "rain keeps the rain track and winter night is silent":
    let rain = MusicInput(place: placeFarm, season: Spring, timeOfDay: 1200,
                          raining: true)
    check chooseTrack(rain) == some("rain")
    let winterNight = MusicInput(place: placeFarm, season: Winter,
                                 timeOfDay: 2200)
    check chooseTrack(winterNight) == some("none")

  test "sky flags follow ApplyWeatherForNewDay":
    let storm = skyFlagsFor("Storm", Spring)
    check storm.raining and storm.lightning
    let winterRain = skyFlagsFor("Rain", Winter)
    check winterRain.raining and winterRain.snowing
