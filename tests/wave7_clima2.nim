## Wave 7 climate lane (CLIMA2): HUD weather-icon variants and the real
## TileSheets/rain particle path. Pure host tests, no assets required; the
## sprite path is exercised with an explicit rain slot so the device binding
## can be validated separately.

import std/unittest
import stardew_ps3/sim/[calendar, climate_visual, lighting]
import stardew_ps3/render/[climate_view, scene]
import stardew_ps3/ui/hud

const
  FrameMs = 16
  RealMsPerTen = 7000.0
  CursorsSlot = 9
  RainSlot = 13
  RainTexW = 64
  RainTexH = 32

suite "HUD weather icon variants (updateWeatherIcon)":
  proc icon(snowing = false, raining = false, lightning = false,
            debris = false, greenRain = false, wedding = false,
            festival = false, season = 0): int =
    weatherIcon(WeatherIconState(
      snowing: snowing, raining: raining, lightning: lightning,
      debris: debris, greenRain: greenRain, wedding: wedding,
      festival: festival, season: season))

  test "precipitation cells match Game1.cs:9068-9080":
    check icon(snowing = true) == 7
    check icon(raining = true) == 4
    # Winter rain converts to snow before this point, but if both flags are set
    # snow wins (the first branch).
    check icon(snowing = true, raining = true) == 7

  test "debris cells depend on the season (Game1.cs:9084-9092)":
    check icon(debris = true, season = 0) == 3   # Spring
    check icon(debris = true, season = 1) == 2   # Summer has no debris cell
    check icon(debris = true, season = 2) == 6   # Fall
    check icon(debris = true, season = 3) == 7   # Winter

  test "wedding, plain sun, lightning override":
    check icon(wedding = true) == 0
    check icon() == 2
    check icon(lightning = true) == 5
    # Lightning overrides every earlier cell (Game1.cs:9094-9097).
    check icon(snowing = true, lightning = true) == 5

  test "festival and green rain override in vanilla order":
    check icon(festival = true) == 1
    check icon(festival = true, wedding = true) == 1
    # Green rain is tested last, so it wins over the festival.
    check icon(greenRain = true, festival = true) == GreenRainIcon
    check GreenRainIcon == 999

  test "legacy two-bool overload keeps the old reduction":
    check weatherIcon(true, false) == 4
    check weatherIcon(false, true) == 5
    check weatherIcon(false, false) == 2
    check weatherIcon(true, true) == 5

  test "icon source rectangles stay on the Cursors grid":
    check weatherIconSrc(0) == (317, 421, 12, 8)
    check weatherIconSrc(2) == (341, 421, 12, 8)
    check weatherIconSrc(4) == (365, 421, 12, 8)
    check weatherIconSrc(7) == (401, 421, 12, 8)

suite "rain particles: real TileSheets/rain sprites":
  proc raining(sky: SkyKind): seq[SceneQuad] =
    var s: ClimateState
    initClimate(s, 7)
    updateClimate(s, sky, Spring, 1280, 720, FrameMs)
    buildClimateQuads(s, result, 1280, 720, LightWhite, true, true, false,
                      CursorsSlot, 1024, 1024, RainSlot, RainTexW, RainTexH)

  test "one 64x64 sprite per drop when the atlas is bound":
    let quads = raining(skyRain)
    check quads.len == 1 + MaxRainDrops   # rain wash + drops
    for i in 1 ..< quads.len:
      check quads[i].kind == quadSprite
      check quads[i].slot == RainSlot
      check quads[i].dstW == RainCell * RainScale
      check quads[i].dstH == RainCell * RainScale
      check quads[i].srcW == RainCell
      check quads[i].srcH == RainCell
      check quads[i].srcX mod RainCell == 0
      check quads[i].srcY == 0            # normal rain lives in row 0
      check quads[i].color == RainSpriteColor

  test "green rain draws twice from the green frame row in LimeGreen":
    let quads = raining(skyGreenRain)
    check quads.len == 1 + MaxRainDrops * 2
    for i in 1 ..< quads.len:
      check quads[i].kind == quadSprite
      check quads[i].srcY == RainCell   # frames 4..7
      check quads[i].color == GreenRainSpriteColor

  test "unbound atlas keeps the streak fallback":
    var s: ClimateState
    initClimate(s, 7)
    updateClimate(s, skyRain, Spring, 1280, 720, FrameMs)
    var quads: seq[SceneQuad]
    buildClimateQuads(s, quads, 1280, 720, LightWhite, true, true, false,
                      CursorsSlot, 1024, 1024)
    check quads.len == 1 + MaxRainDrops
    for i in 1 ..< quads.len:
      check quads[i].kind == quadFill
      check quads[i].color == RainTint

  test "sprite path stays inside the command budget at 1080p":
    check climateQuadBudget(1920, 1080) < 6000
    check climateQuadBudget(1920, 1080) < 8192
    # Worst real sky is green rain at 2 sprites per drop.
    check 4 + MaxRainDrops * 2 < 6000

suite "lighting still tracks the clock at 1080p":
  test "night cap and rain wash are resolution independent":
    let night = outdoorLight(2600, 0.0, RealMsPerTen, Spring, false)
    check night == LightRgb(r: 237, g: 237, b: 0)
    let rain = outdoorLight(1200, 0.0, RealMsPerTen, Spring, true,
                            RainAmbientLight)
    check rain == LightRgb(r: 76, g: 60, b: 24)
