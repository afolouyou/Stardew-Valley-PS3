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
  MaxPendingEffects* = 8
    ## DelayedAction queue cap for the effects this lane schedules (a small
    ## flash and its thunder). Vanilla's queue is unbounded, but two entries
    ## per strike and one strike per ten-minute step never exceed this.

  BoltSourceW* = 37
  BoltSourceH* = 57
    ## LooseSprites/Cursors cell Utility.drawLightningBolt draws
    ## (Utility.cs:3293 `new Rectangle(644, 1078, 37, 57)`).
  BoltScale* = 4
    ## Drawn at 4x (Utility.cs:3297 `scale: 4f`).
  BoltSegmentPx* = BoltSourceH * BoltScale
    ## 228 px vertical step between stacked bolt segments
    ## (Utility.cs:3304 `position.Y -= sourceRect.Height * 4`).
  BoltDelayMs* = 200
    ## delayBeforeAnimationStart (Utility.cs:3301).
  BoltAlphaFade* = 0.025
    ## alphaFade per update (Utility.cs:3297); the sprite fades over 40 frames.
  MaxBoltSegments* = 24
    ## Stack cap: a 24-segment bolt already reaches 5472 px above the strike,
    ## far past any map the port loads. Vanilla has no cap but adds one sprite
    ## per 228 px.

  FruitTreeLightningCountdown* = 4
    ## Utility.cs:3467 sets struckByLightningCountdown to 4 on a struck
    ## fruit tree; FruitTree.dayUpdate decrements it once per day
    ## (FruitTree.cs:537-543).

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
    blowing*: bool         ## WeatherDebris.blowing: a spring/summer gust.

  LightningStrike* = enum
    ## Utility.performLightningUpdate's outcome (Utility.cs:3427-3507): the
    ## first roll is the big flash (with the farm's bolt effects), the `else
    ## if` second roll is the small flash.
    lsNone, lsSmall, lsBig

  PendingEffectKind* = enum
    ## The DelayedAction behaviors the climate schedules.
    peSmallFlash          ## ApplyScreenFlash (DelayedAction.cs:359-368)
    peThunderSmall        ## playSoundAfterDelay("thunder_small")

  PendingEffect* = object
    kind*: PendingEffectKind
    delayMs*: int
    intensity*: float32

  LightningFarmTargets* = object
    ## The Farm-side candidates Utility.performLightningUpdate walks
    ## (Utility.cs:3437-3500). Kept as plain data so the sim never imports the
    ## host's FarmWorld: the caller snapshots its lightning rods and terrain
    ## count, then applies the returned choice back to the real state.
    rodTiles*: seq[(int, int)]  ## Every (BC)9 rod on the Farm, save order.
    rodAvailable*: seq[bool]    ## heldObject == null at pick time.
    terrainCount*: int
      ## Number of farm.terrainFeatures entries. The port types HoeDirt only;
      ## trees/bushes are not in this count (documented approximation).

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
    ## Last strike outcome, so the host can tell a small flash (delayed
    ## thunder) from a big one (immediate thunder).
    lastStrike*: LightningStrike
    ## DelayedAction queue (screen flash / thunder) drained by updateClimate.
    pending*: array[MaxPendingEffects, PendingEffect]
    pendingCount*: int
    ## Cues fired by this frame's pending effects, drained by the host.
    sounds*: array[MaxPendingEffects, ClimateSound]
    soundCount*: int
    ## Farm-side outcome of the last big strike (Utility.cs:3437-3500).
    ## The host charges this rod / kills this terrain entry. Both stay unset
    ## for a small strike or when the rolls hit nothing.
    struckRodSet*: bool
    struckRodX*, struckRodY*: int
    struckTerrainIndex*: int
    ## --- lightning bolt (Utility.drawLightningBolt, Utility.cs:3291-3306) ---
    ## Vanilla appends one TemporaryAnimatedSprite per 228 px above the strike
    ## position to the Farm's temporarySprites. The port keeps the same data
    ## (world position, segment count, per-segment flip, fade) in the climate
    ## state so it can be tested and drawn without the Farm's sprite list.
    boltActive*: bool
    boltX*, boltY*: float32   ## Strike position in WORLD pixels.
    boltDelayMs*: int        ## Remaining delayBeforeAnimationStart.
    boltAlpha*: float32      ## 1.0 then -0.025 per update once visible.
    boltSegments*: int
    boltFlip*: array[MaxBoltSegments, bool]

  ClimateSound* = enum
    ## Sound requests the pure layer can raise; the host maps them to the
    ## staged Sfx table (sfxRainSound and sfxThunderSmall exist).
    csNone
    csRainStart
    csRainStop
    csThunder
    csThunderSmall

proc initClimate*(state: var ClimateState, seed: uint32 = 0x51ED270B'u32) =
  state = ClimateState(randState: (if seed == 0: 0x51ED270B'u32 else: seed),
                       sky: skyClear, struckTerrainIndex: -1)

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

proc pushPending(state: var ClimateState, kind: PendingEffectKind,
                 delayMs: int, intensity: float32 = 0.0) =
  ## DelayedAction's constructor enqueues one entry with a millisecond
  ## countdown (DelayedAction.cs:38-48). Full queue drops the entry instead of
  ## growing: the visual effect must never allocate or fail.
  if state.pendingCount >= MaxPendingEffects:
    return
  state.pending[state.pendingCount] = PendingEffect(
    kind: kind, delayMs: max(0, delayMs), intensity: intensity)
  inc state.pendingCount

proc pushSound(state: var ClimateState, sound: ClimateSound) =
  ## Queue a cue for the host to play. Fixed array for the same reason.
  if sound == csNone or state.soundCount >= MaxPendingEffects:
    return
  state.sounds[state.soundCount] = sound
  inc state.soundCount

proc popSound*(state: var ClimateState): ClimateSound =
  ## Drain one queued cue (the host loops until csNone).
  if state.soundCount == 0:
    return csNone
  result = state.sounds[0]
  for i in 1 ..< state.soundCount:
    state.sounds[i - 1] = state.sounds[i]
  dec state.soundCount

proc updatePendingEffects(state: var ClimateState, elapsedMs: int) =
  ## DelayedAction.update (DelayedAction.cs:59-93): decrement every timer by
  ## the frame's elapsed time and invoke the ones that reached zero. Invoked
  ## entries are removed while preserving the order of the rest.
  var i = 0
  while i < state.pendingCount:
    state.pending[i].delayMs -= elapsedMs
    if state.pending[i].delayMs > 0:
      inc i
      continue
    let effect = state.pending[i]
    case effect.kind
    of peSmallFlash:
      # ApplyScreenFlash: Game1.flashAlpha = intensity (DelayedAction.cs:359).
      state.flash = min(1.0, effect.intensity)
    of peThunderSmall:
      state.pushSound(csThunderSmall)
    for j in i + 1 ..< state.pendingCount:
      state.pending[j - 1] = state.pending[j]
    dec state.pendingCount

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

proc updateDebris(state: var ClimateState, season: Season, viewportW,
                  viewportH: int) =
  ## WeatherDebris.update (WeatherDebris.cs:76-160) for the particles the port
  ## spawns: gravity, global wind, spring/summer gusts, wrap-around and the
  ## 100 ms animation strip. Vanilla draws the random branches from
  ## Game1.random; the port uses its private xorshift so a visual effect never
  ## shifts the gameplay stream (documented divergence, same distribution).
  for i in 0 ..< state.debrisCount:
    var p = state.debris[i]
    p.x += p.dx + DebrisGlobalWind
    p.y += p.dy + 0.5
    if p.dy < 0.0 and not p.blowing:
      p.dy += 0.01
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
    if p.blowing:
      p.dy -= 0.01
      if state.nextFloat() < 0.006 or p.dy < -2.0:
        p.blowing = false
    elif season in {Spring, Summer} and state.nextFloat() < 0.001:
      p.blowing = true
    p.animationTimer -= 16
    if p.animationTimer <= 0:
      p.animationTimer = DebrisAnimationInterval + p.animationIntervalOffset
      p.animationIndex += p.animationDirection
      if p.animationDirection == 0:
        p.animationDirection = (if p.animationIndex >= 9: -1 else: 1)
      if p.animationIndex > 10:
        if state.nextFloat() < 0.82:
          dec p.animationIndex
          p.animationDirection = 0
          p.dx += 0.1
          p.dy -= 0.2
        else:
          p.animationIndex = 0
      elif p.animationIndex == 4 and p.animationDirection == -1:
        inc p.animationIndex
        p.animationDirection = 0
        p.dx -= 0.1
        p.dy -= 0.1
    state.debris[i] = p

proc updateRain(state: var ClimateState, elapsedMs: int, viewportW,
                viewportH: int) =
  ## Game1.updateWeather's rain loop (Game1.cs:6588-6634). The per-drop vector
  ## uses C# integer arithmetic (`i * 8 / rainDrops.Length`), which is why it
  ## goes through `div` here. Camera scrolling is a separate pass
  ## (updateRaindropPosition, Game1.cs:7114-7145), exactly like vanilla.
  for i in 0 ..< MaxRainDrops:
    var drop = state.rain[i]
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
    else:
      drop.accumulator += elapsedMs
      if drop.accumulator > 70:
        drop.frame = (drop.frame + 1) mod 4
        drop.accumulator = 0
        if drop.frame == 0:
          drop.x = state.nextFloat() * float32(max(1, viewportW))
          drop.y = state.nextFloat() * float32(max(1, viewportH))
    state.rain[i] = drop

proc updateRaindropPosition*(state: var ClimateState, viewportW, viewportH,
                             cameraDX, cameraDY: int) =
  ## Game1.updateRaindropPosition (Game1.cs:7114-7145): drops live in viewport
  ## space, so scrolling moves them by the negated camera delta and wraps on
  ## all four edges. Runs every frame while it rains here, even with a still
  ## camera: the wraps are what keep drops on screen as they drift.
  for i in 0 ..< MaxRainDrops:
    var drop = state.rain[i]
    drop.x -= float32(cameraDX)
    drop.y -= float32(cameraDY)
    if drop.y > float32(viewportH + 64):
      drop.y = -64.0
    elif drop.x < -64.0:
      drop.x = float32(viewportW)
    elif drop.y < -64.0:
      drop.y = float32(viewportH)
    elif drop.x > float32(viewportW + 64):
      drop.x = -64.0
    state.rain[i] = drop

proc updateBolt*(state: var ClimateState, elapsedMs: int)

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
    # updateWeather first, then updateRaindropPosition (Game1.cs:6508 and
    # :14802), so the camera pass sees this frame's drop positions.
    state.updateRain(elapsedMs, viewportW, viewportH)
    state.updateRaindropPosition(viewportW, viewportH, cameraDX, cameraDY)
  if sky == skyDebris:
    state.updateDebris(season, viewportW, viewportH)
  if state.flash > 0.0:
    # Game1.cs:14196: one tenth per drawn frame.
    state.flash = max(0.0, state.flash - 0.1)
  # DelayedAction.update runs after the flash decay so a flash that fires this
  # frame is not immediately halved.
  state.updatePendingEffects(elapsedMs)
  state.updateBolt(elapsedMs)

type LightningTargetKind* = enum
  ## Which branch of Utility.performLightningUpdate created the bolt. The
  ## bolt position differs per branch (Utility.cs:3454, :3471, :3482, :3487).
  ltRod             ## charged lightning rod: tile * 64 + (32, 0)
  ltFruitTree       ## struck fruit tree: tile * 64 + (32, -128)
  ltCrop            ## killed crop: tile * 64 + (32, 0)
  ltDestroyedTerrain ## removed terrain feature: tile * 64 + (32, -128)

proc lightningBoltPosition*(kind: LightningTargetKind,
                            tileX, tileY: int): tuple[x, y: float32] =
  ## Farm.LightningStrikeEvent boltPosition per branch. The rod and killed-crop
  ## bolts sit on the tile (Y offset 0); a fruit tree or destroyed terrain
  ## feature draws from 128 px above the tile so the bolt reaches the canopy.
  let baseX = float32(tileX * 64 + 32)
  let baseY = float32(tileY * 64)
  case kind
  of ltRod, ltCrop: (baseX, baseY)
  of ltFruitTree, ltDestroyedTerrain: (baseX, baseY - 128.0'f32)

proc boltSegmentCount*(strikeY: float32): int =
  ## Utility.drawLightningBolt's while loop (Utility.cs:3294-3305): start at
  ## strikeY - 228 and keep stacking while the segment's top is still above
  ## -228. Equivalent to ceil(strikeY / 228) clamped to [0, MaxBoltSegments].
  if strikeY <= 0.0'f32:
    return 0
  var count = 0
  var y = strikeY - float32(BoltSegmentPx)
  while y > -float32(BoltSegmentPx) and count < MaxBoltSegments:
    inc count
    y -= float32(BoltSegmentPx)
  count

proc spawnLightningBolt*(state: var ClimateState, worldX, worldY: float32) =
  ## Queue the bolt sprites drawLightningBolt would add. Each sprite is flipped
  ## from Game1.random.NextBool() at creation (Utility.cs:3297); the port draws
  ## from its private visual stream so the gameplay RNG is never shifted.
  state.boltActive = true
  state.boltX = worldX
  state.boltY = worldY
  state.boltDelayMs = BoltDelayMs
  state.boltAlpha = 1.0'f32
  state.boltSegments = boltSegmentCount(worldY)
  for i in 0 ..< state.boltSegments:
    state.boltFlip[i] = state.nextFloat() < 0.5'f32

proc updateBolt*(state: var ClimateState, elapsedMs: int) =
  ## One update of the bolt sprites: the shared delay counts down in real
  ## milliseconds, then alpha drops by alphaFade per update (TemporaryAnimated
  ## Sprite.update, TemporaryAnimatedSprite.cs:1733). When alpha reaches zero
  ## every segment is invisible and the state deactivates.
  if not state.boltActive:
    return
  if state.boltDelayMs > 0:
    state.boltDelayMs -= elapsedMs
    return
  state.boltAlpha -= BoltAlphaFade
  if state.boltAlpha <= 0.0'f32:
    state.boltAlpha = 0.0'f32
    state.boltActive = false

proc fruitTreeLightningDayUpdate*(countdown: var int, fruitCount: var int) =
  ## FruitTree.dayUpdate's struck branch (FruitTree.cs:537-543): a positive
  ## countdown decrements once per day and clears the tree's fruit when it
  ## reaches zero. A fruit tree is hit with countdown = 4 (Utility.cs:3467),
  ## so the fruit is gone four in-game days later. Kept as a pure helper until
  ## the port's world model grows FruitTree terrain features; nothing in
  ## sim/ represents a fruit tree today, so this rule has no world to attach
  ## to yet (the lightning roll only reaches HoeDirt crops).
  if countdown > 0:
    dec countdown
    if countdown <= 0:
      fruitCount = 0

proc rollLightningStrike*(state: var ClimateState, uniqueId: uint64,
                          daysPlayed: int, timeOfDay: int,
                          averageDailyLuck: float64,
                          averageLuckLevel: float64 = 0.0,
                          farm = LightningFarmTargets(),
                          globalRng: ptr CompatRandom = nil): LightningStrike =
  ## Utility.performLightningUpdate (Utility.cs:3427-3507):
  ##   var random = CreateRandom(uniqueIDForThisGame, DaysPlayed, time_of_day)
  ##   if random.NextDouble() < 0.125 + AverageDailyLuck + AverageLuckLevel/100:
  ##       big flash
  ##   else if random.NextDouble() < 0.1:
  ##       small flash
  ## The big flash sets flashAlpha = 0.5 + NextDouble() and plays "thunder"
  ## immediately (Farm.cs:1616-1619). The small flash sets the same alpha, then
  ## optionally queues a second screen flash (0.3..1.3 after 500..1000 ms) and
  ## "thunder_small" after 500..1500 ms (Farm.cs:1605-1613). The second roll is
  ## consumed only when the first fails, exactly like the C# else-if, so the
  ## stream stays aligned with vanilla.
  ##
  ## `farm` adds the Farm-side branch (:3437-3500): two ChooseFrom picks over
  ## the rod list charge the first rod with no held object (and return before
  ## the terrain roll), otherwise a lucky second roll picks one terrain entry.
  ## The terrain pick uses Game1.random in vanilla (Utility.TryGetRandom defaults
  ## to it), so `globalRng` is the world stream; nil falls back to the local one
  ## for standalone tests. Vanilla draws the flash alpha from Game1.random too;
  ## the port keeps the deterministic local stream for reproducibility, and the
  ## rod picks happen before that draw so their sequence matches.
  var rng = createRandom(float64(uniqueId), float64(daysPlayed),
                         float64(timeOfDay))
  state.struckRodSet = false
  state.struckTerrainIndex = -1
  let chance = 0.125 + averageDailyLuck + averageLuckLevel / 100.0
  if rng.nextDouble() < chance:
    result = lsBig
    if farm.rodTiles.len > 0:
      var available = farm.rodAvailable
      for i in 0 ..< 2:
        let pick = int(rng.nextInt(int32(farm.rodTiles.len)))
        if pick < available.len and available[pick]:
          state.struckRodSet = true
          state.struckRodX = farm.rodTiles[pick][0]
          state.struckRodY = farm.rodTiles[pick][1]
          # Utility.performLightningUpdate returns right after Fire() when a
          # rod was charged, so the terrain roll never consumes its draw.
          state.flash = min(1.0, float32(0.5 + rng.nextDouble()))
          state.lastStrike = result
          return
        # The same rod can be picked twice; vanilla re-checks heldObject at
        # pick time, and a rod charged on iteration 0 is occupied on 1.
        if pick < available.len:
          available[pick] = false
    if rng.nextDouble() < 0.25 - averageDailyLuck - averageLuckLevel / 100.0:
      if farm.terrainCount > 0:
        if globalRng != nil:
          state.struckTerrainIndex =
            int(globalRng[].nextInt(int32(farm.terrainCount)))
        else:
          state.struckTerrainIndex = int(rng.nextInt(int32(farm.terrainCount)))
    state.flash = min(1.0, float32(0.5 + rng.nextDouble()))
  elif rng.nextDouble() < 0.1:
    state.flash = min(1.0, float32(0.5 + rng.nextDouble()))
    if rng.nextBool():
      # screenFlashAfterDelay(0.3 + NextDouble(), Next(500, 1000))
      state.pushPending(peSmallFlash, int(rng.nextInt(500'i32, 1000'i32)),
                        float32(0.3 + rng.nextDouble()))
    # playSoundAfterDelay("thunder_small", Next(500, 1500))
    state.pushPending(peThunderSmall, int(rng.nextInt(500'i32, 1500'i32)))
    result = lsSmall
  else:
    result = lsNone
  state.lastStrike = result

proc strikeLightning*(state: var ClimateState, uniqueId: uint64,
                      daysPlayed: int, timeOfDay: int,
                      averageDailyLuck: float64,
                      averageLuckLevel: float64 = 0.0): bool =
  ## Bool wrapper kept for the existing callers: true when either flash fired.
  let strike = rollLightningStrike(state, uniqueId, daysPlayed, timeOfDay,
                                   averageDailyLuck, averageLuckLevel)
  strike != lsNone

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
