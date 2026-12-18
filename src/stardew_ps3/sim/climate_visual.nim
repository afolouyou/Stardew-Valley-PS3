## Climate particle state (Wave 5 climate lane): rain drops, snow drift,
## debris-weather leaves and the lightning flash, updated on the fixed step.
##
## Vanilla owns these in Game1 statics:
##   - 70 rain drops, Game1.rainDensity (Game1.cs:121), updated by
##     Game1.updateWeather (Game1.cs:6582-6634) and drawn in drawWeather
##     (Game1.cs:14375-14394).
##   - debrisWeather, 16..64 WeatherDebris spawned by
##     populateDebrisWeatherArray (Game1.cs:7277-7292) and updated by
##     WeatherDebris.update (WeatherDebris.cs:76-141).
##   - snowPos, scrolled by the camera (Game1.cs:6582-6588) and drawn as a
##     64 px grid of Cursors flakes (Game1.cs:14343-14356).
##   - flashAlpha, set to 0.5 + NextDouble() on a lightning strike
##     (Farm.cs:1608, :1618) and decayed by 0.1 per frame (Game1.cs:14188-14196).
##
## The port keeps them in one value object so the state can be saved into the
## Session and unit-tested without any renderer. Particle randomness uses a
## private xorshift: vanilla draws from Game1.random, but the port's daily
## stream is pinned by gameplay tests and a visual effect must never shift it.
##
## Pure sim: imports ./calendar and ./rng only.

import std/math
import ./[calendar, rng]

const
  MaxRainDrops* = 70      ## Game1.rainDensity (Game1.cs:121).
  MaxDebris* = 64        ## populateDebrisWeatherArray's upper bound (:7282).
  DebrisAnimationInterval* = 100
  DebrisGlobalWind* = -0.25

type
  SkyKind* = enum
    ## Today's sky as the renderer needs it. Derived from the persisted
    ## Game1 flags (isRaining/isSnowing/isLightning/isDebrisWeather) plus the
    ## date; GreenRain wins because getWeatherModificationsForDate forces it
    ## (Game1.cs:8801-8804) even when isRaining was not set downstream.
    skyClear
    skyRain
    skyStorm
    skySnow
    skyDebris
    skyGreenRain

  RainDrop* = object
    ## RainDrop struct (RainDrop.cs): viewport-space position, animation frame
    ## 0..3 (0 = falling, 1..3 = splash) and the 70 ms accumulator.
    x*, y*: float32
    frame*: int
    accumulator*: int

  DebrisParticle* = object
    ## The subset of WeatherDebris the port animates (WeatherDebris.cs:55-141).
    x*, y*: float32
    which*: int            ## 0 pink petals, 1 green leaves, 2 fall leaves, 3 snow
    animationIndex*: int
    animationTimer*: int
    animationDirection*: int
    animationIntervalOffset*: int
    dx*, dy*: float32

  ClimateState* = object
    ## Everything the climate pass keeps between frames.
    initialized*: bool
    sky*: SkyKind
    rain*: array[MaxRainDrops, RainDrop]
    debris*: array[MaxDebris, DebrisParticle]
    debrisCount*: int
    snowPhaseX*, snowPhaseY*: float32
    ## White lightning wash, 0..1 (Game1.flashAlpha).
    flash*: float32
    ## Animation clock for the snow flake strip
    ## (Game1.currentGameTime.TotalGameTime, Game1.cs:14353).
    totalMs*: int64
    lastCameraX*, lastCameraY*: int
    ## Last timeOfDay the lightning roll ran for, so the roll happens once per
    ## ten-minute step instead of once per frame.
    lastStrikeTime*: int
    randState*: uint32

  ClimateSound* = enum
    ## Sound requests the pure layer can raise; the host maps them to the
    ## staged Sfx table (sfxRainSound exists, thunder has no staged cue).
    csNone
    csRainStart
    csRainStop
    csThunder

proc initClimate*(state: var ClimateState, seed: uint32 = 0x51ED270B'u32) =
  state = ClimateState(randState: (if seed == 0: 0x51ED270B'u32 else: seed),
                       sky: skyClear)

proc nextFloat(state: var ClimateState): float32 =
  ## xorshift32, uniform in [0, 1). Private to the presentation layer so the
  ## world's CompatRandom stream is never consumed by a visual effect.
  var x = state.randState
  x = x xor (x shl 13)
  x = x xor (x shr 17)
  x = x xor (x shl 5)
  state.randState = x
  float32(x and 0x00FFFFFF'u32) / float32(0x01000000'u32)

proc nextInt(state: var ClimateState, n: int): int =
  if n <= 0: return 0
  let v = int(state.nextFloat() * float32(n))
  min(v, n - 1)

proc nextIntRange(state: var ClimateState, lo, hi: int): int =
  ## [lo, hi)
  lo + state.nextInt(max(0, hi - lo))

proc skyKindFor*(greenRain, snowing, lightning, raining, debris: bool): SkyKind =
  ## Precedence: green rain overrides everything (Game1.isGreenRain also sets
  ## isRaining), snow is winter precipitation, storm is rain + lightning.
  if greenRain: skyGreenRain
  elif snowing: skySnow
  elif lightning: skyStorm
  elif raining: skyRain
  elif debris: skyDebris
  else: skyClear

proc hasPrecipitation*(sky: SkyKind): bool =
  sky in {skyRain, skyStorm, skySnow, skyGreenRain}

proc debrisKindFor*(season: Season): int =
  ## populateDebrisWeatherArray (Game1.cs:7283-7286).
  case season
  of Fall: 2
  of Winter: 3
  of Summer: 1
  else: 0

proc initParticles(state: var ClimateState, sky: SkyKind, season: Season,
                   viewportW, viewportH: int) =
  ## (Re)spawn the arrays for a new sky. Dimensions and formulas follow
  ## randomizeRainPositions (Game1.cs:7190-7193) and
  ## populateDebrisWeatherArray (Game1.cs:7277-7292).
  state.sky = sky
  for i in 0 ..< MaxRainDrops:
    state.rain[i] = RainDrop(
      x: float32(state.nextInt(max(1, viewportW))),
      y: float32(state.nextInt(max(1, viewportH))),
      frame: state.nextInt(4),
      accumulator: state.nextInt(70))
  state.debrisCount = 0
  if sky in {skyDebris}:
    state.debrisCount = state.nextIntRange(16, MaxDebris + 1)
    let which = debrisKindFor(season)
    for i in 0 ..< state.debrisCount:
      state.debris[i] = DebrisParticle(
        x: float32(state.nextInt(max(1, viewportW))),
        y: float32(state.nextInt(max(1, viewportH))),
        which: which,
        animationTimer: DebrisAnimationInterval,
        animationDirection: 1,
        animationIntervalOffset: (state.nextInt(25) - 12) * 2,
        dx: float32(state.nextIntRange(-10, 0)) / 50.0,
        dy: float32(state.nextIntRange(0, 10)) / 50.0)
  state.snowPhaseX = state.nextFloat() * 64.0
  state.snowPhaseY = state.nextFloat() * 64.0

proc updateDebris(state: var ClimateState, viewportW, viewportH: int) =
  ## WeatherDebris.update (WeatherDebris.cs:76-141) for the particles the port
  ## spawns: position drift with global wind, wrap-around and the 100 ms
  ## animation strip. Blowing (random gusts) is left out: it needs the
  ## Game1.random draws the port deliberately keeps out of visuals.
  for i in 0 ..< state.debrisCount:
    var p = state.debris[i]
    p.x += p.dx + DebrisGlobalWind
    p.y += p.dy + 0.5
    if p.x < -80.0:
      p.x = float32(viewportW)
      p.y = float32(state.nextInt(max(1, viewportH - 64)))
    if p.y > float32(viewportH + 16):
      p.x = float32(state.nextInt(max(1, viewportW)))
      p.y = -64.0
      p.dy = float32(state.nextIntRange(-15, 10)) / 50.0
      p.dx = float32(state.nextIntRange(-10, 0)) / 50.0
    elif p.y < -64.0:
      p.y = float32(viewportH)
      p.x = float32(state.nextInt(max(1, viewportW)))
    p.animationTimer -= 16
    if p.animationTimer <= 0:
      p.animationTimer = DebrisAnimationInterval + p.animationIntervalOffset
      p.animationIndex += p.animationDirection
      if p.animationDirection == 0:
        p.animationDirection = (if p.animationIndex >= 9: -1 else: 1)
      if p.animationIndex > 10:
        p.animationIndex = 0
      elif p.animationIndex == 4 and p.animationDirection == -1:
        inc p.animationIndex
        p.animationDirection = 0
    state.debris[i] = p

proc updateRain(state: var ClimateState, elapsedMs: int, viewportW,
                viewportH, cameraDX, cameraDY: int) =
  ## Game1.updateWeather's rain loop (Game1.cs:6588-6634) plus the camera
  ## compensation from updateRaindropPosition (Game1.cs:7112-7135). The
  ## per-drop vector uses C# integer arithmetic (`i * 8 / rainDrops.Length`),
  ## which is why it goes through `div` here.
  for i in 0 ..< MaxRainDrops:
    var drop = state.rain[i]
    drop.x -= float32(cameraDX)
    drop.y -= float32(cameraDY)
    if drop.frame == 0:
      drop.accumulator += elapsedMs
      if drop.accumulator < 70:
        state.rain[i] = drop
        continue
      drop.x += float32(-16 + i * 8 div MaxRainDrops)
      drop.y += float32(32 - i * 8 div MaxRainDrops)
      drop.accumulator = 0
      if state.nextFloat() < 0.1:
        inc drop.frame
      if drop.y > float32(viewportH + 64):
        drop.y = -64.0
      if drop.x < -64.0:
        drop.x = float32(viewportW)
    else:
      drop.accumulator += elapsedMs
      if drop.accumulator > 70:
        drop.frame = (drop.frame + 1) mod 4
        drop.accumulator = 0
        if drop.frame == 0:
          drop.x = state.nextFloat() * float32(max(1, viewportW))
          drop.y = state.nextFloat() * float32(max(1, viewportH))
    state.rain[i] = drop

proc updateClimate*(state: var ClimateState, sky: SkyKind, season: Season,
                    viewportW, viewportH, elapsedMs: int,
                    cameraDX = 0, cameraDY = 0) =
  ## One fixed-step update of every particle system for the current sky.
  ## Re-spawns the arrays when the sky changes (like Game1.randomizeRainPositions
  ## on a weather change) and otherwise advances them in place.
  if not state.initialized:
    state.initialized = true
    state.randState = (if state.randState == 0: 0x51ED270B'u32
                       else: state.randState)
    state.initParticles(sky, season, viewportW, viewportH)
  elif state.sky != sky:
    state.initParticles(sky, season, viewportW, viewportH)
  state.totalMs += int64(elapsedMs)
  # snowPos follows the camera with speed -1 (Game1.cs:6584,
  # updateFloatingObjectPositionForMovement): flakes stay put in world space
  # while the viewport scrolls. Modulo 64 keeps the grid seamless.
  state.snowPhaseX = floormod(state.snowPhaseX - float32(cameraDX), 64.0)
  state.snowPhaseY = floormod(state.snowPhaseY - float32(cameraDY), 64.0)
  if sky in {skyRain, skyStorm, skyGreenRain}:
    state.updateRain(elapsedMs, viewportW, viewportH, cameraDX, cameraDY)
  if sky == skyDebris:
    state.updateDebris(viewportW, viewportH)
  if state.flash > 0.0:
    # Game1.cs:14196: one tenth per drawn frame.
    state.flash = max(0.0, state.flash - 0.1)

proc strikeLightning*(state: var ClimateState, uniqueId: uint64,
                      daysPlayed: int, timeOfDay: int,
                      averageDailyLuck: float64,
                      averageLuckLevel: float64 = 0.0): bool =
  ## Utility.performLightningUpdate's roll (Utility.cs:3429-3430):
  ##   CreateRandom(uniqueIDForThisGame, DaysPlayed, time_of_day)
  ##   NextDouble() < 0.125 + AverageDailyLuck() + AverageLuckLevel() / 100
  ## On a hit, Farm.cs:1608/1618 set flashAlpha = 0.5 + NextDouble(), drawn as
  ## a white screen wash (Game1.cs:14188-14196). The strike's farm effects
  ## (crops, trees, lightning rod) are outside this lane; this is visual only.
  var rng = createRandom(float64(uniqueId), float64(daysPlayed),
                         float64(timeOfDay))
  let chance = 0.125 + averageDailyLuck + averageLuckLevel / 100.0
  result = rng.nextDouble() < chance
  if result:
    state.flash = min(1.0, float32(0.5 + rng.nextDouble()))

proc climateSoundEvent*(previous, current: SkyKind, outdoors: bool): ClimateSound =
  ## Pure transition request for the audio hook. Rain ambience only outdoors,
  ## like Game1's rain track (Game1.cs:6356, :6889-6903). Thunder rides the
  ## strike roll instead (strikeLightning), because a storm already raining
  ## still thunders.
  let wasRain = outdoors and previous in {skyRain, skyStorm, skyGreenRain}
  let isRain = outdoors and current in {skyRain, skyStorm, skyGreenRain}
  if isRain and not wasRain: csRainStart
  elif wasRain and not isRain: csRainStop
  else: csNone
