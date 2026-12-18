## Wave 5 climate lane: lighting formulas, weather particles and the climate
## render pass. Pure host tests, no assets required.

import std/[tables, unittest]
import stardew_ps3/sim/[calendar, climate_visual, lighting, rng, weather]
import stardew_ps3/render/[climate_view, scene]

const
  RealMsPerTen = 7000.0
  FrameMs = 16

suite "lighting: vanilla clock formulas":
  test "dusk anchors follow season and island context":
    check startingToGetDarkTime(Spring) == 1800
    check startingToGetDarkTime(Summer) == 1800
    check startingToGetDarkTime(Fall) == 1700
    check startingToGetDarkTime(Winter) == 1500
    check startingToGetDarkTime(Winter, inIslandContext = true) == 1800
    check trulyDarkTime(Spring) == 2000
    check moderatelyDarkTime(Spring) == 1900
    check isStartingToGetDarkOut(1800, Spring)
    check not isStartingToGetDarkOut(1750, Spring)
    check isDarkOut(2000, Spring)
    check not isDarkOut(1950, Spring)

  test "evening colour is yellow except the warmer winter cream":
    check eveningColor(Spring) == LightRgb(r: 255, g: 255, b: 0)
    check eveningColor(Summer) == LightRgb(r: 255, g: 255, b: 0)
    check eveningColor(Fall) == LightRgb(r: 255, g: 255, b: 0)
    check eveningColor(Winter) == LightRgb(r: 245, g: 225, b: 170)

  test "outdoorLight reproduces both dusk branches":
    # Noon, clear: ambient.
    check outdoorLight(1200, 0.0, RealMsPerTen, Spring, false) ==
      LightRgb(r: 255, g: 255, b: 255)
    # Exactly at dusk: 0.3 * eveningColor = 76.5 -> 76.
    check outdoorLight(1800, 0.0, RealMsPerTen, Spring, false) ==
      LightRgb(r: 76, g: 76, b: 0)
    # Exactly truly dark: 0.75 * eveningColor = 191.25 -> 191.
    check outdoorLight(2000, 0.0, RealMsPerTen, Spring, false) ==
      LightRgb(r: 191, g: 191, b: 0)
    # 22:00: 0.75 + 200 * 0.000625 = 0.875.
    check outdoorLight(2200, 0.0, RealMsPerTen, Spring, false) ==
      LightRgb(r: 223, g: 223, b: 0)
    # Cap at 0.93.
    check outdoorLight(2600, 0.0, RealMsPerTen, Spring, false) ==
      LightRgb(r: 237, g: 237, b: 0)

  test "outdoorLight uses ambient while raining":
    let rain = RainAmbientLight
    check outdoorLight(1200, 0.0, RealMsPerTen, Spring, true, rain) ==
      LightRgb(r: 76, g: 60, b: 24)   # 0.3 * (255,200,80)
    check outdoorLight(1800, 0.0, RealMsPerTen, Spring, true, rain) ==
      LightRgb(r: 76, g: 60, b: 24)   # 0.3 * ambient, like vanilla's base

  test "the elapsed ten-minute fraction advances the dusk ramp":
    let base = outdoorLight(1810, 0.0, RealMsPerTen, Spring, false)
    let later = outdoorLight(1810, 3500.0, RealMsPerTen, Spring, false)
    check later.r > base.r or later.g > base.g

  test "ambient light outdoors is white or rain-orange, indoors the palette":
    check ambientLight(true, false, false, 1200, 0.0, Spring) == LightWhite
    check ambientLight(true, false, true, 1200, 0.0, Spring) ==
      RainAmbientLight
    check ambientLight(false, false, false, 1200, 0.0, Spring) == IndoorLight
    # At truly dark the indoor blend reaches the night colour.
    check ambientLight(false, false, false, 2000, 0.0, Spring) ==
      IndoorNightLight
    # Ignoring outdoor light (mine entrance) uses the indoor branch.
    check ambientLight(true, true, false, 1200, 0.0, Spring) == IndoorLight

  test "composited light prefers outdoorLight when raining outdoors":
    let outdoor = LightRgb(r: 10, g: 20, b: 30)
    let ambient = LightRgb(r: 40, g: 50, b: 60)
    check compositedLight(outdoor, LightWhite, true, false) == outdoor
    check compositedLight(outdoor, ambient, true, true) == outdoor
    check compositedLight(outdoor, ambient, false, false) == ambient

  test "overlay approximation is empty at day and darkest at the night cap":
    let day = overlayFor(LightWhite)
    check day.shade.alpha == 0
    check day.tint.alpha == 0
    let night = overlayFor(LightRgb(r: 237, g: 237, b: 0))
    check night.shade.alpha == 237
    check night.shade.color == 0x000000'u32
    check night.tint.color == 0x1212FF'u32
    check night.tint.alpha > 0
    let indoor = overlayFor(IndoorLight)
    check indoor.shade.alpha == 120
    check indoor.tint.color == 0x9B87E1'u32  # complement of (100,120,30)

suite "weather: green rain and deterministic anchors":
  test "isGreenRainDay picks exactly one summer day and none elsewhere":
    var hits = 0
    var picked = 0
    for day in 1 .. 28:
      if isGreenRainDay(day, Summer, 1, 123456'u64):
        inc hits
        picked = day
    check hits == 1
    check picked in GreenRainDays
    for season in [Spring, Fall, Winter]:
      check not isGreenRainDay(picked, season, 1, 123456'u64)

  test "IS_GREEN_RAIN_DAY honors the enabled flag":
    var greenDay = 0
    for day in 1 .. 28:
      if isGreenRainDay(day, Summer, 1, 123456'u64):
        greenDay = day
    var yesterday = initGameDate(max(1, greenDay - 1), Summer, 1)
    let contexts = {"Default": LocationContext(conditions: @[
      WeatherCondition(weather: "GreenRain", condition: "IS_GREEN_RAIN_DAY")])
      }.toTable
    var enabled = WeatherContext(date: yesterday, daysPlayed: 10,
                                 uniqueIdForThisGame: 123456'u64,
                                 greenRainEnabled: true)
    var disabled = enabled
    disabled.greenRainEnabled = false
    var rng = createRandom(7.0)
    check rollForecastRng(contexts, "Default", enabled, rng) == "GreenRain"
    var rng2 = createRandom(7.0)
    check rollForecastRng(contexts, "Default", disabled, rng2) == "Sun"

  test "forecast maps to the persisted sky flags":
    check skyFlagsFor("Sun", Spring) ==
      (raining: false, snowing: false, lightning: false, debris: false)
    check skyFlagsFor("Rain", Spring) ==
      (raining: true, snowing: false, lightning: false, debris: false)
    check skyFlagsFor("Storm", Summer) ==
      (raining: true, snowing: false, lightning: true, debris: false)
    check skyFlagsFor("Snow", Winter) ==
      (raining: false, snowing: true, lightning: false, debris: false)
    check skyFlagsFor("Wind", Fall) ==
      (raining: false, snowing: false, lightning: false, debris: true)
    check skyFlagsFor("GreenRain", Summer) ==
      (raining: true, snowing: false, lightning: false, debris: false)
    # Winter precipitation keeps raining true and also raises snow (the HUD
    # icon checks snow first, Game1.cs:9068).
    check skyFlagsFor("Rain", Winter) ==
      (raining: true, snowing: true, lightning: false, debris: false)

  test "getWeatherModificationsForDate anchors, in vanilla order":
    let spring1 = initGameDate(1, Spring, 1)
    check weatherOverridesForDate(spring1, 20, 1'u64, "Rain") == "Sun"
    check weatherOverridesForDate(initGameDate(10, Spring, 1), 3, 1'u64,
                                  "Sun") == "Rain"
    check weatherOverridesForDate(initGameDate(26, Summer, 1), 30, 1'u64,
                                  "Sun") == "Storm"
    check weatherOverridesForDate(initGameDate(13, Summer, 1), 30, 1'u64,
                                  "Sun") == "Storm"
    check weatherOverridesForDate(initGameDate(10, Fall, 1), 30, 1'u64,
                                  "Rain", isFestivalDay = true) == "Festival"

suite "climate particles: deterministic update":
  test "same seed and input give the same rain positions":
    var a, b: ClimateState
    initClimate(a, 99)
    initClimate(b, 99)
    for _ in 0 ..< 120:
      updateClimate(a, skyRain, Spring, 1280, 720, FrameMs)
      updateClimate(b, skyRain, Spring, 1280, 720, FrameMs)
    for i in 0 ..< MaxRainDrops:
      check a.rain[i].x == b.rain[i].x
      check a.rain[i].y == b.rain[i].y
      check a.rain[i].frame == b.rain[i].frame

  test "rain drops stay on (or just around) the screen":
    var s: ClimateState
    initClimate(s, 5)
    for _ in 0 ..< 600:
      updateClimate(s, skyRain, Spring, 1280, 720, FrameMs)
    for i in 0 ..< MaxRainDrops:
      check s.rain[i].y >= -64.0
      check s.rain[i].y <= 720.0 + 64.0
      check s.rain[i].x >= -64.0
      check s.rain[i].x <= 1280.0

  test "debris spawns only for debris weather and stays bounded":
    var s: ClimateState
    initClimate(s, 3)
    updateClimate(s, skyDebris, Fall, 1280, 720, FrameMs)
    check s.debrisCount in 16 .. MaxDebris
    for i in 0 ..< s.debrisCount:
      check s.debris[i].which == 2   # fall leaves in Fall
    for _ in 0 ..< 300:
      updateClimate(s, skyDebris, Fall, 1280, 720, FrameMs)
    for i in 0 ..< s.debrisCount:
      check s.debris[i].x >= -80.0
      check s.debris[i].y >= -64.0

  test "snow grid follows the camera modulo 64":
    var s: ClimateState
    initClimate(s, 11)
    updateClimate(s, skySnow, Winter, 1280, 720, FrameMs, cameraDX = 100,
                  cameraDY = 7)
    check s.snowPhaseX >= 0.0 and s.snowPhaseX < 64.0
    check s.snowPhaseY >= 0.0 and s.snowPhaseY < 64.0
    let x = s.snowPhaseX
    updateClimate(s, skySnow, Winter, 1280, 720, FrameMs, cameraDX = 64,
                  cameraDY = 0)
    check s.snowPhaseX == x

  test "debris kind matches the season":
    check debrisKindFor(Spring) == 0
    check debrisKindFor(Summer) == 1
    check debrisKindFor(Fall) == 2
    check debrisKindFor(Winter) == 3

  test "lightning strike is deterministic and certain at overwhelming luck":
    var a, b: ClimateState
    initClimate(a, 1)
    initClimate(b, 1)
    let hitA = strikeLightning(a, 42'u64, 7, 2100, 0.0)
    let hitB = strikeLightning(b, 42'u64, 7, 2100, 0.0)
    check hitA == hitB
    check a.flash == b.flash
    # chance = 0.125 + 2.0 > 1, so NextDouble() always passes.
    var lucky: ClimateState
    initClimate(lucky, 1)
    check strikeLightning(lucky, 42'u64, 7, 2100, 2.0)
    check lucky.flash >= 0.5

  test "flash decays by a tenth per frame":
    var s: ClimateState
    initClimate(s, 1)
    s.flash = 0.5
    updateClimate(s, skyStorm, Spring, 1280, 720, FrameMs)
    check s.flash < 0.5
    check s.flash >= 0.39

  test "rain sound transitions only outdoors":
    check climateSoundEvent(skyClear, skyRain, true) == csRainStart
    check climateSoundEvent(skyClear, skyRain, false) == csNone
    check climateSoundEvent(skyRain, skyClear, true) == csRainStop
    check climateSoundEvent(skyRain, skyStorm, true) == csNone

suite "climate render pass":
  proc fresh(sky: SkyKind, light: LightRgb,
             outdoors = true, raining = false): seq[scene.SceneQuad] =
    var s: ClimateState
    initClimate(s, 7)
    updateClimate(s, sky, Spring, 1280, 720, FrameMs)
    buildClimateQuads(s, result, 1280, 720, light, outdoors, raining, false,
                      CursorsSlot, 1024, 1024)

  test "a clear noon emits nothing":
    check fresh(skyClear, LightWhite).len == 0

  test "night emits the shade and tint layers":
    let quads = fresh(skyClear, LightRgb(r: 237, g: 237, b: 0))
    check quads.len == 2
    check quads[0].kind == quadBlend
    check quads[0].color == (237'u32 shl 24)
    check quads[1].color == ((55'u32 shl 24) or 0x1212FF'u32)

  test "rain emits one streak per drop plus the rain wash":
    let quads = fresh(skyRain, LightWhite, raining = true)
    # 2 zero-alpha lighting layers are skipped, the rain wash is not.
    check quads.len == 1 + MaxRainDrops
    for i in 1 ..< quads.len:
      check quads[i].kind == quadFill
      check quads[i].color == RainTint

  test "green rain doubles the drops in green":
    let quads = fresh(skyGreenRain, LightWhite, raining = true)
    check quads.len == 1 + MaxRainDrops * 2
    check quads[1].color == GreenRainTint

  test "snow fills the 64 px grid":
    var s: ClimateState
    initClimate(s, 7)
    updateClimate(s, skySnow, Spring, 1280, 720, FrameMs)
    var quads: seq[SceneQuad]
    buildClimateQuads(s, quads, 1280, 720, LightWhite, true, false, false,
                      CursorsSlot, 1024, 1024)
    var expected = 0
    var y = -64.0 + s.snowPhaseY
    while y < 720.0:
      var x = -64.0 + s.snowPhaseX
      while x < 1280.0:
        inc expected
        x += 64.0
      y += 64.0
    check expected > 200          # ~20 x 12 flakes at 720p
    check quads.len == expected
    for q in quads:
      check q.kind == quadSprite
      check q.dstW == 64 and q.dstH == 64
      check q.srcY == SnowFlakeSrcY
      check q.alpha == SnowAlpha

  test "debris draws one sprite per particle":
    let quads = fresh(skyDebris, LightWhite)
    check quads.len in 16 .. MaxDebris
    for q in quads:
      check q.kind == quadSprite

  test "lightning flash adds one white layer":
    var s: ClimateState
    initClimate(s, 7)
    s.flash = 0.5
    var quads: seq[scene.SceneQuad]
    buildClimateQuads(s, quads, 1280, 720, LightWhite, true, false, false,
                      CursorsSlot, 1024, 1024)
    check quads.len == 1
    check quads[0].color == ((127'u32 shl 24) or 0xFFFFFF'u32)

  test "indoor scenes keep the light but drop the particles":
    let quads = fresh(skyRain, LightRgb(r: 120, g: 120, b: 30),
                      outdoors = false)
    check quads.len == 2   # shade + tint, no rain streaks

  test "mine floors skip the pass entirely":
    var s: ClimateState
    initClimate(s, 7)
    var quads: seq[scene.SceneQuad]
    buildClimateQuads(s, quads, 1280, 720, LightRgb(r: 10, g: 10, b: 10),
                      true, true, true, CursorsSlot, 1024, 1024)
    check quads.len == 0

  test "worst case fits the command budget":
    check climateQuadBudget(1280, 720) < 6000
    check climateQuadBudget(1280, 720) < 8192
