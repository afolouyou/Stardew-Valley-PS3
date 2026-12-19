## Junimo Kart, ported from StardewValley.Minigames/MineCart.cs.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   MineCart.cs:2901-3005  Track types, GetYAtPoint, CanLandHere
##   MineCart.cs:3209-3586  MineCartCharacter physics (jump, gravity, slopes)
##   MineCart.cs:3007-3120  PlayerMineCartCharacter collision and pickups
##   MineCart.cs:374-1330    StraightAway/SmallGap/RapidHops/BunnyHop/
##                          MushroomBalance/MushroomBunnyHop generators
##   MineCart.cs:1330-1485  BaseTrackGenerator obstacle and pickup hooks
##   MineCart.cs:2706-2864  Obstacle, Pickup, Fruit, Coin bounds
##   MineCart.cs:1980-2560  FallingBoulderSpawner, NoxiousMushroom, MushroomSpring,
##                          WillOWisp, HugeSlime, Roadblock
##   MineCart.cs:3591-3650  screen/tile constants, respawnTime 1400
##   MineCart.cs:5648-6007  distanceToTravel, per-theme speed and generator rolls
##   MineCart.cs:5180-5222  Die: lives, checkpoint respawn, 1400 ms counter
##
## The rules are pure (this module imports only the standard library, ../rng
## and ./core). Presentation
## lives in render/minigame_view.nim. The vanilla game is a sprite-driven
## platformer on a 400x220 virtual screen with 16 px tiles; this port keeps that
## coordinate space and the same tile physics, and replaces the parts that lean
## on the SpriteBatch/audio pipeline with plain state.
##
## Documented simplifications:
##   * The map/cutscene/fruit-summary screens are state values but the flow
##     goes straight to the next level (no map walk, no cutscene movie).
##   * BunnyHop-family generators approximate the vanilla "track builder
##     character" jump simulation with a direct stagger-driven placement. The
##     RNG draws and the produced track shapes stay deterministic.
##   * Debris and spark particles are not simulated; their sounds are queued.
##   * The HugeSlime boss entity is modelled by its fields but not spawned;
##     its theme's tracks and obstacles are.
##   * A game over closes the modal (the host has no title/map screen to
##     return to), and the ending level also ends the run.
##   * lastLevelWasPerfect is cleared by a death, not by leftover coins/fruit
##     at the goal (MineCart.cs:4969-4979).

import std/[math, tables]
import ../rng
import ./core

const
  MineTileSize* = 16            ## MineCart.cs:6420
  MineScreenWidth* = 400       ## MineCart.cs:6411
  MineScreenHeight* = 220      ## MineCart.cs:6412
  MineTopTile* = 4             ## MineCart.cs:3845
  MineBottomTile* = 12         ## screenHeight / tileSize - 1 (:3844)
  MineRespawnTime* = 1400      ## MineCart.cs:3633
  MineJumpStrength* = 300.0    ## MineCart.cs:3213
  MineMaxFallSpeed* = 150.0    ## MineCart.cs:3215
  MineJumpGravity* = 3400.0    ## MineCart.cs:3217
  MineFallGravity* = 3000.0    ## MineCart.cs:3219
  MineJumpFloatDuration* = 0.1 ## MineCart.cs:3221
  MineFollowDistance* = 96     ## MineCart.cs:3591
  MineMaxJumpGraceTime* = 0.1  ## MineCart.cs:3636
  MineInfiniteMode* = 2       ## MineCart.cs:3629
  MineProgressMode* = 3       ## MineCart.cs:3631
  MineLastLevel* = 6          ## MineCart.cs:3621

type
  MineTrackType* = enum
    ## MineCart.cs:2903-2913 (C# None=-1, Straight=0, UpSlope=2, ...).
    mttNone, mttStraight, mttUpSlope, mttDownSlope, mttIceDownSlope,
    mttSlimeUpSlope, mttMushroomLeft, mttMushroomMiddle, mttMushroomRight

  MineGameState* = enum
    ## MineCart.cs:20-27.
    mgsTitle, mgsIngame, mgsFruitsSummary, mgsMap, mgsCutscene

  MineObstacleTypes* = enum
    ## MineCart.cs:59-64.
    motNormal, motAir, motDifficult

  MineEntityKind* = enum
    mekRoadblock, mekSpring, mekNoxiousMushroom, mekNoxiousGas,
    mekBoulderSpawner, mekBoulder, mekWillOWisp, mekCoin, mekFruit,
    mekHugeSlime

  MineEntity* = object
    kind*: MineEntityKind
    x*, y*: float64
    vx*, vy*: float64
    alive*: bool
    age*: float64
    timer*: float64
    frame*: int
    frameTimer*: float64
    trackIdx*: int
    fruitType*: int
    collected*: bool
    afterCollect*: float64
    offsetX*, offsetY*: float64

  MineTrack* = object
    x*, y*: float64
    trackType*: MineTrackType
    showSecondTile*: bool
    obstacle*: int            ## index into entities, or -1
    balanceGroup*: int       ## -1 when not a balance track
    counterGroup*: int
    startY*: float64
    alive*: bool

  MineCartPlayer* = object
    x*, y*: float64
    vx*, vy*: float64
    grounded*, jumping*: bool
    jumpBuffer*, jumpGrace*, jumpFloatAge*, gravity*: float64
    rotation*, cartScaleX*, cartScaleY*, extraHeight*, bumpOffset*: float64
    currentTrackType*: MineTrackType
    hasJustSnapped*: bool
    forcedJumpTime*: float64
    enabled*: bool
    speedMultiplier*: float64

  TrackGenKind* = enum
    tgStraight, tgSmallGap, tgBunnyHop, tgMushroomBalance,
    tgMushroomBunnyHop, tgRapidHops

  GeneratorRoll* = object
    ## One row of MineCart.setUpTheme's generator table (:5673-6007).
    chance*: float64
    kind*: TrackGenKind
    minLen*, maxLen*: int
    minDepth*, maxDepth*: int
    stagger*: seq[int]
    staggerChance*: float64
    minStaggerDistance*: int
    checkpoint*: bool
    hopMin*, hopMax*: int
    hopsMin*, hopsMax*: int
    yStep*: int
    chaotic*: bool
    trackType*: MineTrackType
    releaseJumpChance*: float64
    obstacleType*: int        ## -1 none, else MineObstacleTypes ordinal
    obstaclePos*: int
    obstacleChance*: float64
    pickupAlways*, pickupEveryOther*: bool
    forcedNext*: int         ## index into the theme's roll list, or -1
    condition: int           ## 0 always, 1 upper half, 2 lower half

  MineCartGame* = object
    rng*: CompatRandom
    state*: MineGameState
    mode*: int
    theme*: int
    levelsBeat*: int
    livesLeft*: int
    score*: int
    coinCount*: int
    currentHighScore*: int
    highScores*: seq[string]
    tracks*: seq[MineTrack]
    trackIndex*: Table[int, seq[int]]
    entities*: seq[MineEntity]
    player*: MineCartPlayer
    generatorX*, generatorY*: int
    screenLeftBound*: float64
    distanceToTravel*: int
    totalTime*: float64
    respawnCounter*: int
    deathTimer*: float64
    checkpointPosition*: float64
    checkpointPositions*: seq[int]
    furthestGeneratedCheckpoint*: int
    reachedFinish*, gameOver*: bool
    lastLevelWasPerfect*, completelyPerfect*: bool
    secondsOnThisLevel*: float64
    lastTilePosition*: int
    levelThemesFinished*: seq[int]
    spawnedFruit*, collectedFruit*: int
    fruitEatCount*: int
    stateTimer*: float64
    fadeDelta*, screenDarkness*: float64
    message*: string
    finished*: bool
    isJumpPressed*: bool
    lastGeneratorRoll*: int
    forcedNextRoll*: int
    generatorRolls*: seq[GeneratorRoll]
    validObstacles*: array[MineObstacleTypes, seq[MineEntityKind]]
    staggerDistance*: int
    rapidStartY*: int
    balanceGroupCounter*: int
    slimeBossPosition*, slimeBossSpeed*: float64
    titleTimer*: float64
    goalX*: float64
    shakeMagnitude*: float64

# ---------------------------------------------------------------------------
# Forward declarations (mutual references between the sections below)
# ---------------------------------------------------------------------------

proc getValidCheckpointPosition*(g: MineCartGame; start: int): int
proc addObstacle*(g: var MineCartGame; trackIdx: int;
                  obstacleType: MineObstacleTypes): int
proc die*(g: var MineCartGame; ev: var MinigameEvents)
proc advanceLevel*(g: var MineCartGame; ev: var MinigameEvents)

# ---------------------------------------------------------------------------
# Small math helpers
# ---------------------------------------------------------------------------

proc moveTowards*(current, target, maxDelta: float64): float64 =
  ## Utility.MoveTowards.
  if abs(target - current) <= maxDelta:
    target
  elif target > current:
    current + maxDelta
  else:
    current - maxDelta

proc lerp*(a, b, t: float64): float64 = a + (b - a) * t

proc keepTileInBounds*(g: MineCartGame; y: int): int =
  ## MineCart.cs:6009-6020.
  if y < MineTopTile: 4
  elif y > MineBottomTile: MineBottomTile
  else: y

proc isTileInBounds*(g: MineCartGame; y: int): bool =
  ## MineCart.cs:6022-6033.
  y >= MineTopTile and y <= MineBottomTile

# ---------------------------------------------------------------------------
# Tracks
# ---------------------------------------------------------------------------

proc getYAtPoint*(t: MineTrack; x: float64): float64 =
  ## MineCart.cs:2993-3004. C# casts the result to int; tracks are whole
  ## pixels except moving balance platforms, so the cast is kept.
  let num = x - t.x
  let value = case t.trackType
    of mttUpSlope, mttSlimeUpSlope: t.y - 2.0 - num
    of mttDownSlope, mttIceDownSlope: t.y - 2.0 - 16.0 + num
    else: t.y - 2.0
  float64(int(value))

proc canLandHere*(t: MineTrack; testX, testY: float64): bool =
  ## MineCart.cs:2983-2991: Y within [yAtPoint-2, yAtPoint+8].
  let yAt = t.getYAtPoint(testX)
  testY >= yAt - 2.0 and testY <= yAt + 8.0

proc tracksForX*(g: MineCartGame; x: float64): seq[int] =
  ## MineCart.GetTracksForXPosition (:3961-3965): all tracks at one tile.
  let key = int(x / float64(MineTileSize))
  if g.trackIndex.hasKey(key):
    for idx in g.trackIndex[key]:
      if idx >= 0 and idx < g.tracks.len and g.tracks[idx].alive:
        result.add idx

proc firstTrackForX*(g: MineCartGame; x: float64): int =
  ## MineCart.GetTrackForXPosition (:3935-3943) returns value[0].
  let list = g.tracksForX(x)
  if list.len > 0: list[0] else: -1

proc addTrack*(g: var MineCartGame; x, y: int;
               trackType = mttStraight): int =
  ## MineCart.AddTrack(int,int,TrackType) (:4057-4068). Up slopes store one
  ## tile lower because the sprite rises into the tile above.
  var y = y
  if trackType == mttUpSlope or trackType == mttSlimeUpSlope:
    inc y
  let track = MineTrack(x: float64(x * MineTileSize),
                        y: float64(y * MineTileSize),
                        trackType: trackType, showSecondTile: (g.tracks.len mod 2 == 0),
                        obstacle: -1, balanceGroup: -1, counterGroup: -1,
                        startY: float64(y * MineTileSize), alive: true)
  result = g.tracks.len
  g.tracks.add track
  g.trackIndex.mgetOrPut(x, @[]).add result

proc addTrackObject*(g: var MineCartGame; track: MineTrack): int =
  ## MineCart.AddTrack(Track) (:4070-4081).
  result = g.tracks.len
  g.tracks.add track
  g.trackIndex.mgetOrPut(int(track.x / float64(MineTileSize)), @[]).add result

# ---------------------------------------------------------------------------
# Track builder character (used by the generation tests and by BunnyHop)
# ---------------------------------------------------------------------------

proc getTrackAtPlayer*(g: MineCartGame; p: MineCartPlayer;
                       offsetX, offsetY: float64): int =
  ## MineCartCharacter.GetTrack (:3282-3302): probe the tile under the cart at
  ## x offsets 0, +4 and -4.
  for dx in [0.0, 4.0, -4.0]:
    let testX = p.x + offsetX + dx
    let testY = p.y + offsetY
    for idx in g.tracksForX(testX):
      if g.tracks[idx].canLandHere(testX, testY):
        return idx
  -1

proc snapToFloor*(g: var MineCartGame; p: var MineCartPlayer) =
  ## MineCartCharacter.SnapToFloor (:3262-3280).
  let idx = g.firstTrackForX(p.x)
  if idx >= 0:
    p.y = g.tracks[idx].getYAtPoint(p.x)
    p.grounded = true
    p.gravity = 0
    p.vy = 0
    p.extraHeight = 0
    p.bumpOffset = 0
    p.hasJustSnapped = true

proc queueJump*(p: var MineCartPlayer) = p.jumpBuffer = 0.25

proc jump*(g: var MineCartGame; p: var MineCartPlayer; ev: var MinigameEvents) =
  ## MineCartCharacter.Jump (:3554-3566).
  if p.grounded or p.jumpGrace > 0:
    p.jumping = true
    p.gravity = 0
    p.jumpFloatAge = 0
    p.cartScaleX = 0.5
    p.cartScaleY = 1.5
    ev.play("pickUpItem")
    p.vy = -MineJumpStrength
    p.grounded = false

proc forceGrounded*(p: var MineCartPlayer) =
  ## MineCartCharacter.ForceGrounded (:3568-3573).
  p.grounded = true
  p.gravity = 0
  p.vy = 0

proc bounce*(p: var MineCartPlayer; forcedBounceTime = 0.0) =
  ## MineCartCharacter.Bounce (:3544-3552).
  p.forcedJumpTime = forcedBounceTime
  p.jumping = true
  p.gravity = 0
  p.cartScaleX = 0.5
  p.cartScaleY = 1.5
  p.vy = -MineJumpStrength
  p.grounded = false

proc releaseJump*(p: var MineCartPlayer) =
  ## MineCartCharacter.ReleaseJump (:3521-3532).
  if p.forcedJumpTime <= 0 and p.jumping and p.vy < 0:
    p.jumping = false
    p.gravity = 0
    if p.vy < -30.0:
      p.vy = -30.0

proc maxFallSpeed*(g: MineCartGame): float64 =
  ## MineCartCharacter.GetMaxFallSpeed (:3496-3503): water theme is slower.
  if g.theme == 2: 75.0 else: MineMaxFallSpeed

# ---------------------------------------------------------------------------
# Character physics
# ---------------------------------------------------------------------------

proc updatePlayerPhysics*(g: var MineCartGame; p: var MineCartPlayer;
                          dt: float64; ev: var MinigameEvents) =
  ## MineCartCharacter._Update (:3304-3494) without the pickup/obstacle pass.
  if g.respawnCounter > 0:
    p.extraHeight = 0
    p.rotation = 0
    p.jumpBuffer = 0
    p.jumpGrace = 0
    p.gravity = 0
    p.vy = 0
    p.bumpOffset = 0
    g.snapToFloor(p)
    return
  if p.jumpGrace > 0:
    p.jumpGrace -= dt
  if (p.grounded or p.jumpGrace > 0) and p.jumpBuffer > 0 and g.isJumpPressed:
    p.jumpBuffer = 0
    g.jump(p, ev)
  elif p.jumpBuffer > 0:
    p.jumpBuffer -= dt

  let trackTypeBefore = p.currentTrackType
  var track = g.getTrackAtPlayer(p, 0, 0)
  if track >= 0 and p.grounded:
    let t = g.tracks[track]
    if t.balanceGroup >= 0:
      # BalanceTrack.WhileCartGrounded (:2888-2898): connected tracks rise,
      # counter-balanced tracks fall at 128 px/s.
      for i in 0 ..< g.tracks.len:
        if not g.tracks[i].alive:
          continue
        if g.tracks[i].balanceGroup == t.balanceGroup:
          g.tracks[i].y += 128.0 * dt
        if g.tracks[i].counterGroup == t.counterGroup:
          g.tracks[i].y -= 128.0 * dt

  let wasGrounded = p.grounded
  var landed = false
  if p.vy >= 0 and track >= 0:
    p.y = g.tracks[track].getYAtPoint(p.x)
    p.currentTrackType = g.tracks[track].trackType
    if not p.grounded:
      p.cartScaleX = 1.5
      p.cartScaleY = 0.5
      p.rotation = 0
    landed = true
    p.vy = 0
    p.grounded = true
  elif p.grounded and p.vy >= 0:
    track = g.getTrackAtPlayer(p, 0, 2)
    if track >= 0:
      p.y = g.tracks[track].getYAtPoint(p.x)
      p.currentTrackType = g.tracks[track].trackType
      landed = true
      p.vy = 0
      p.grounded = true

  if not landed:
    if p.grounded:
      p.gravity = 0
      p.vy = g.maxFallSpeed()
      if not p.jumping:
        p.jumpGrace = MineMaxJumpGraceTime
    p.currentTrackType = mttNone
    p.grounded = false

  var slopeRotation = 0.0
  case p.currentTrackType
  of mttUpSlope: slopeRotation = -45.0
  of mttDownSlope: slopeRotation = 30.0
  else: discard

  if p.jumping:
    p.rotation = moveTowards(p.rotation, -45.0, 300.0 * dt)
    p.extraHeight = 0
  elif not p.grounded:
    p.rotation = moveTowards(p.rotation, 0.0, 100.0 * dt)
    p.extraHeight = moveTowards(p.extraHeight, 16.0, 24.0 * dt)
  else:
    p.rotation = moveTowards(p.rotation, slopeRotation, 360.0 * dt)
    p.extraHeight = moveTowards(p.extraHeight, 0.0, 128.0 * dt)
  p.cartScaleX = moveTowards(p.cartScaleX, 1.0, 4.0 * dt)
  p.cartScaleY = moveTowards(p.cartScaleY, 1.0, 4.0 * dt)
  if wasGrounded and trackTypeBefore != p.currentTrackType and p.grounded:
    if (p.rotation < 0 and slopeRotation > 0) or
       (p.rotation > 0 and slopeRotation < 0):
      p.rotation = 0

  if p.forcedJumpTime > 0:
    p.forcedJumpTime -= dt
    if p.grounded:
      p.forcedJumpTime = 0

  if not p.grounded:
    if p.jumping:
      p.jumpFloatAge += dt
      if p.jumpFloatAge < MineJumpFloatDuration:
        p.gravity = 0
        p.vy = lerp(0.0, -MineJumpStrength,
                    p.jumpFloatAge / MineJumpFloatDuration)
      elif p.vy <= -60.0:
        p.gravity += dt * MineJumpGravity
      else:
        p.vy = -30.0
        p.releaseJump()
    else:
      p.gravity += dt * MineFallGravity
    p.vy += dt * p.gravity
  else:
    p.jumping = false

  if g.theme == 5:
    p.speedMultiplier = 1.0
  case p.currentTrackType
  of mttSlimeUpSlope:
    p.speedMultiplier = 0.5
  of mttIceDownSlope:
    p.speedMultiplier = moveTowards(p.speedMultiplier, 3.0, dt * 2.0)
  else:
    if p.grounded:
      p.speedMultiplier = moveTowards(p.speedMultiplier, 1.0, dt * 6.0)

  p.x += dt * p.vx * p.speedMultiplier
  p.y += dt * p.vy
  if p.vy > 0:
    p.jumping = false
  if p.vy > g.maxFallSpeed():
    p.vy = g.maxFallSpeed()
  if p.hasJustSnapped:
    p.hasJustSnapped = false

proc playerBounds*(p: MineCartPlayer): tuple[x, y, w, h: int] =
  ## PlayerMineCartCharacter.GetLocalBounds (:3009-3020): -4,-12,8,12.
  (int(p.x) - 4, int(p.y) - 12, 8, 12)

proc entityBounds*(e: MineEntity): tuple[x, y, w, h: int] =
  ## Obstacle/Pickup bounds (:2722-2733, :2841-2852, :2746-2758).
  var lx, ly, lw, lh: int
  case e.kind
  of mekWillOWisp:
    lx = -5; ly = -5; lw = 10; lh = 10
    lx += int(e.offsetX); ly += int(e.offsetY)
  of mekFruit:
    lx = -6; ly = -6; lw = 12; lh = 12
  of mekCoin:
    lx = -4; ly = -4; lw = 8; lh = 8
  of mekHugeSlime:
    lx = -40; ly = -60; lw = 80; lh = 60
  of mekBoulderSpawner:
    lx = 0; ly = 0; lw = 0; lh = 0
  else:
    lx = -4; ly = -12; lw = 8; lh = 12
  (int(e.x) + lx, int(e.y) + ly, lw, lh)

proc intersects(a, b: tuple[x, y, w, h: int]): bool =
  a.w > 0 and a.h > 0 and b.w > 0 and b.h > 0 and
    a.x < b.x + b.w and b.x < a.x + a.w and
    a.y < b.y + b.h and b.y < a.y + a.h

# ---------------------------------------------------------------------------
# Pickups
# ---------------------------------------------------------------------------

proc collectCoin*(g: var MineCartGame; amount: int) =
  ## MineCart.CollectCoin (:5143-5161).
  if g.mode == MineProgressMode:
    g.coinCount += amount
    if g.coinCount >= 100:
      let extra = g.coinCount div 100
      g.coinCount = g.coinCount mod 100
      g.livesLeft += extra
  else:
    g.score += 30

proc collectFruit*(g: var MineCartGame; fruitType: int) =
  ## MineCart.CollectFruit (:5131-5141).
  g.collectedFruit = g.collectedFruit or (1 shl fruitType)
  if g.mode == MineProgressMode:
    g.collectCoin(10)
  else:
    g.score += 1000

proc createPickup*(g: var MineCartGame; x, y: float64;
                   fruitOnly = false): int =
  ## MineCart.CreatePickup (:6070-6112). Returns the entity index or -1.
  if y < float64(MineTileSize) and not fruitOnly:
    return -1
  var num = 0
  while num < 3 and (g.spawnedFruit and (1 shl num)) != 0:
    inc num
  if num <= 2:
    var threshold = 0.0
    case num
    of 0: threshold = 0.15 * float64(g.distanceToTravel) * float64(MineTileSize)
    of 1: threshold = 0.48 * float64(g.distanceToTravel) * float64(MineTileSize)
    else: threshold = 0.81 * float64(g.distanceToTravel) * float64(MineTileSize)
    if x >= threshold:
      g.spawnedFruit = g.spawnedFruit or (1 shl num)
      result = g.entities.len
      g.entities.add MineEntity(kind: mekFruit, x: x, y: y, alive: true,
                                trackIdx: -1, fruitType: num)
      return
  if not fruitOnly:
    result = g.entities.len
    g.entities.add MineEntity(kind: mekCoin, x: x, y: y, alive: true,
                              trackIdx: -1)

# ---------------------------------------------------------------------------
# Generators
# ---------------------------------------------------------------------------

proc addPickupTrack*(g: var MineCartGame; x, y: int;
                     trackType = mttStraight;
                     pickupAlways = false; pickupEveryOther = false): int =
  ## BaseTrackGenerator.AddPickupTrack (:1415-1436).
  result = g.addTrack(x, y, trackType)
  let track = g.tracks[result]
  var spawn = true
  if pickupEveryOther and int(track.x / float64(MineTileSize)) mod 2 != 0:
    spawn = false
  if pickupAlways:
    spawn = true
  if spawn:
    let px = track.x + 8.0
    var py = track.y - float64(MineTileSize)
    if track.trackType in {mttDownSlope, mttUpSlope, mttIceDownSlope,
                           mttSlimeUpSlope}:
      py -= float64(MineTileSize) * 0.75
    discard g.createPickup(px, py)
  result = result

proc addCheckpoint*(g: var MineCartGame; tileX: int) =
  ## MineCart.AddCheckpoint (:3945-3958) plus GetValidCheckpointPosition.
  if g.mode == MineInfiniteMode:
    return
  let valid = g.getValidCheckpointPosition(tileX)
  if valid != g.furthestGeneratedCheckpoint and
     valid > g.furthestGeneratedCheckpoint + 8:
    let trackIdx = g.firstTrackForX(float64(valid * MineTileSize))
    if trackIdx >= 0 and
       g.isTileInBounds(int(g.tracks[trackIdx].y / float64(MineTileSize))):
      g.furthestGeneratedCheckpoint = valid
      g.checkpointPositions.add valid

proc getValidCheckpointPosition*(g: MineCartGame; start: int): int =
  ## MineCart.GetValidCheckpointPosition (:5077-5129).
  var xPos = start
  var i = 0
  while i < 16:
    if g.firstTrackForX(float64(xPos * MineTileSize)) >= 0:
      break
    dec xPos
    inc i
  while i < 16:
    if g.firstTrackForX(float64(xPos * MineTileSize)) < 0:
      inc xPos
      break
    dec xPos
    inc i
  if g.firstTrackForX(float64(xPos * MineTileSize)) < 0:
    return g.furthestGeneratedCheckpoint
  var checkpointX = xPos
  let firstIdx = g.firstTrackForX(float64(xPos * MineTileSize))
  var num = int(g.tracks[firstIdx].y / float64(MineTileSize))
  inc xPos
  var num2 = 0
  for _ in 0 ..< 16:
    let idx = g.firstTrackForX(float64(xPos * MineTileSize))
    if idx < 0:
      return g.furthestGeneratedCheckpoint
    if abs(int(g.tracks[idx].y / float64(MineTileSize)) - num) <= 1:
      inc num2
      if num2 >= 3:
        return checkpointX
    else:
      num2 = 0
      checkpointX = xPos
      num = int(g.tracks[idx].y / float64(MineTileSize))
    inc xPos
  g.furthestGeneratedCheckpoint

proc runGenerator*(g: var MineCartGame; roll: GeneratorRoll;
                   ev: var MinigameEvents) =
  ## One generator's _GenerateTrack, with the common pickup/obstacle hooks.
  var generated: seq[int] = @[]
  template addPickup(x, y: int; ttype = mttStraight) =
    generated.add g.addPickupTrack(x, y, ttype, roll.pickupAlways,
                                   roll.pickupEveryOther)

  case roll.kind
  of tgStraight:
    let length = g.rng.nextInt(int32(roll.minLen), int32(roll.maxLen + 1))
    var generatedCheckpoint = length <= 3
    for _ in 0 ..< length:
      if g.generatorX >= g.distanceToTravel: break
      let y = g.generatorY
      if g.staggerDistance <= 0:
        if g.rng.nextDouble() < roll.staggerChance:
          g.generatorY += g.rng.choose(roll.stagger)
        g.staggerDistance = roll.minStaggerDistance
      else:
        dec g.staggerDistance
      if not g.isTileInBounds(g.generatorY):
        g.generatorY = y
        break
      g.generatorY = g.keepTileInBounds(g.generatorY)
      var trackType = mttStraight
      if g.generatorY < y: trackType = mttUpSlope
      elif g.generatorY > y: trackType = mttDownSlope
      if trackType == mttDownSlope and g.theme == 1:
        trackType = mttIceDownSlope
      if trackType == mttUpSlope and g.theme == 5:
        trackType = mttSlimeUpSlope
      addPickup(g.generatorX, g.generatorY, trackType)
      inc g.generatorX
    if generated.len > 0 and roll.checkpoint and not generatedCheckpoint:
      g.addCheckpoint(int(g.tracks[generated[0]].x / float64(MineTileSize)))

  of tgSmallGap:
    let depth = g.rng.nextInt(int32(roll.minDepth), int32(roll.maxDepth + 1))
    let length = g.rng.nextInt(int32(roll.minLen), int32(roll.maxLen + 1))
    discard g.addTrack(g.generatorX, g.generatorY)
    inc g.generatorX
    g.generatorY += depth
    for _ in 0 ..< length:
      if g.generatorX >= g.distanceToTravel:
        g.generatorY -= depth
        return
      addPickup(g.generatorX, g.generatorY)
      inc g.generatorX
    g.generatorY -= depth
    if g.generatorX < g.distanceToTravel:
      discard g.addTrack(g.generatorX, g.generatorY)
      inc g.generatorX

  of tgRapidHops:
    if g.rapidStartY == 0:
      g.rapidStartY = g.generatorY
    let num = g.rng.nextInt(int32(roll.minLen), int32(roll.maxLen + 1))
    discard g.addTrack(g.generatorX, g.generatorY)
    inc g.generatorX
    g.generatorY += roll.yStep
    for _ in 0 ..< num:
      if g.generatorY < 3 or g.generatorY > MineScreenHeight div MineTileSize - 2:
        g.generatorY = MineScreenHeight div MineTileSize - 2
        g.rapidStartY = g.generatorY
      if g.generatorX >= g.distanceToTravel:
        g.generatorY -= roll.yStep
        return
      addPickup(g.generatorX, g.generatorY)
      g.generatorX += g.rng.nextInt(2, 4)
      if g.rng.nextDouble() < 0.33:
        discard g.addTrack(g.generatorX - 1,
          min(MineScreenHeight div MineTileSize - 2,
              g.generatorY + int(g.rng.nextInt(5))))
      if roll.chaotic:
        g.generatorY = g.rapidStartY +
          int(g.rng.nextInt(int32(-abs(roll.yStep)), int32(abs(roll.yStep) + 1)))
      else:
        g.generatorY += roll.yStep
    if g.generatorX < g.distanceToTravel:
      g.generatorY -= roll.yStep
      discard g.addTrack(g.generatorX, g.generatorY)
      inc g.generatorX

  of tgBunnyHop, tgMushroomBunnyHop:
    let hops = g.rng.nextInt(int32(roll.hopsMin), int32(roll.hopsMax + 1))
    discard g.addTrack(g.generatorX, g.generatorY)
    inc g.generatorX
    for hop in 0 ..< hops:
      var target = g.generatorY
      if roll.stagger.len > 0:
        target += g.rng.choose(roll.stagger)
      target = g.keepTileInBounds(target)
      let span = g.rng.nextInt(int32(roll.hopMin), int32(roll.hopMax + 1))
      for j in 0 ..< span:
        if g.generatorX >= g.distanceToTravel: return
        g.generatorY = target
        let ttype = if hop >= hops - 1: mttStraight else: roll.trackType
        if ttype == mttMushroomMiddle:
          discard g.addTrack(g.generatorX - 1, g.generatorY, mttMushroomLeft)
          discard g.addTrack(g.generatorX + 1, g.generatorY, mttMushroomRight)
        addPickup(g.generatorX, g.generatorY, ttype)
    inc g.generatorX

  of tgMushroomBalance:
    var group, counter: seq[int] = @[]
    for i in 0 ..< 4:
      if i == 1 and g.rng.nextBool():
        continue
      var y = g.generatorY
      if i != 1:
        if i == 3 and g.rng.nextBool():
          y -= 4
        elif roll.stagger.len > 0:
          y += g.rng.choose(roll.stagger)
      y = g.keepTileInBounds(y)
      if i == 0 or i == 2:
        if g.generatorX >= g.distanceToTravel: return
        let groupId = g.balanceGroupCounter
        inc g.balanceGroupCounter
        var made: seq[int] = @[]
        for ttype in [mttMushroomLeft, mttMushroomMiddle, mttMushroomRight]:
          made.add g.addTrack(g.generatorX, y, ttype)
          inc g.generatorX
        for idx in made:
          g.tracks[idx].balanceGroup = groupId
          g.tracks[idx].startY = g.tracks[idx].y
        if i == 0:
          group = made
        else:
          counter = made
          for idx in group:
            g.tracks[idx].counterGroup = groupId
          for idx in made:
            g.tracks[idx].counterGroup = g.balanceGroupCounter - 2
      else:
        let hops = g.rng.nextInt(int32(roll.hopMin), int32(roll.hopMax + 1))
        for _ in 0 ..< hops:
          if g.generatorX >= g.distanceToTravel: return
          addPickup(g.generatorX, y, roll.trackType)
          inc g.generatorX

  # Obstacles (BaseTrackGenerator.PopulateObstacles, :1449-1479).
  if roll.obstacleType >= 0 and generated.len > 0 and
     g.generatorX < g.distanceToTravel and
     g.rng.nextBool(roll.obstacleChance):
    var index: int
    case roll.obstaclePos
    of -12: index = generated.len - 1
    of -11: index = 0
    of -10: index = (generated.len - 1) div 2
    of -13: index = int(g.rng.nextInt(int32(generated.len)))
    else: index = roll.obstaclePos
    if index >= 0 and index < generated.len:
      let trackIdx = generated[index]
      if int(g.tracks[trackIdx].x / float64(MineTileSize)) < g.distanceToTravel:
        discard g.addObstacle(trackIdx, MineObstacleTypes(roll.obstacleType))

proc addObstacle*(g: var MineCartGame; trackIdx: int;
                  obstacleType: MineObstacleTypes): int =
  ## MineCart.AddObstacle (:3908-3926).
  if trackIdx < 0 or g.validObstacles[obstacleType].len == 0:
    return -1
  let kind = g.rng.choose(g.validObstacles[obstacleType])
  let x = g.tracks[trackIdx].x + float64(MineTileSize div 2)
  let y = g.tracks[trackIdx].getYAtPoint(x)
  # CanSpawnHere: roadblocks, mushrooms and springs need a straight track.
  if kind in {mekRoadblock, mekNoxiousMushroom, mekSpring} and
     g.tracks[trackIdx].trackType != mttStraight:
    return -1
  result = g.entities.len
  g.entities.add MineEntity(kind: kind, x: x, y: y, alive: true,
                            trackIdx: trackIdx,
                            timer: g.rng.nextDouble() * 1.75)
  g.tracks[trackIdx].obstacle = result

proc pickGenerator*(g: var MineCartGame): int =
  ## MineCart._GenerateMoreTrack's roll loop (:3998-4032), two attempts.
  result = -1
  for _ in 0 ..< 2:
    for j in 0 ..< g.generatorRolls.len:
      if g.forcedNextRoll >= 0:
        result = g.forcedNextRoll
        g.forcedNextRoll = g.generatorRolls[result].forcedNext
        return
      let roll = g.generatorRolls[j]
      if j != g.lastGeneratorRoll and g.rng.nextDouble() < roll.chance:
        if roll.condition == 1 and g.generatorY > (MineTopTile + MineBottomTile) div 2:
          continue
        if roll.condition == 2 and g.generatorY < (MineTopTile + MineBottomTile) div 2:
          continue
        result = j
        g.forcedNextRoll = roll.forcedNext
        return
    if g.lastGeneratorRoll >= 0:
      g.lastGeneratorRoll = -1
      continue
    # Fallback StraightAway(2,2), no stagger, no checkpoint (:4026).
    return -2

proc generateMoreTrack*(g: var MineCartGame; ev: var MinigameEvents) =
  ## MineCart._GenerateMoreTrack (:3987-4055).
  while float64(g.generatorX * MineTileSize) <=
      g.screenLeftBound + float64(MineScreenWidth) + 16.0 * float64(MineTileSize):
    if g.generatorX >= g.distanceToTravel:
      break
    let rollIdx = g.pickGenerator()
    if rollIdx == -2:
      let fallback = GeneratorRoll(chance: 1.0, kind: tgStraight,
        minLen: 2, maxLen: 2, checkpoint: false, minStaggerDistance: 0,
        obstacleType: -1, forcedNext: -1)
      g.runGenerator(fallback, ev)
      g.lastGeneratorRoll = -1
    elif rollIdx >= 0:
      let roll = g.generatorRolls[rollIdx]
      g.runGenerator(roll, ev)
      g.lastGeneratorRoll = rollIdx
    else:
      break
  if g.generatorX >= g.distanceToTravel:
    discard g.addTrack(g.generatorX, g.generatorY)
    if g.goalX <= 0:
      g.goalX = (float64(g.generatorX) + 0.5) * float64(MineTileSize)
    else:
      discard g.createPickup((float64(g.generatorX) + 0.5) * float64(MineTileSize),
                             float64(g.generatorY - 1) * float64(MineTileSize),
                             fruitOnly = true)
    inc g.generatorX

# ---------------------------------------------------------------------------
# Theme setup
# ---------------------------------------------------------------------------

proc straightRoll*(chance: float64; minLen, maxLen: int;
                  stagger: seq[int] = @[]; staggerChance = 0.0;
                  minStagger = 1; checkpoint = true): GeneratorRoll =
  GeneratorRoll(chance: chance, kind: tgStraight, minLen: minLen,
    maxLen: maxLen, stagger: stagger, staggerChance: staggerChance,
    minStaggerDistance: minStagger, checkpoint: checkpoint,
    obstacleType: -1, forcedNext: -1, trackType: mttStraight)

proc gapRoll*(chance: float64; minLen, maxLen, minDepth, maxDepth: int;
             pickupAlways = false): GeneratorRoll =
  GeneratorRoll(chance: chance, kind: tgSmallGap, minLen: minLen,
    maxLen: maxLen, minDepth: minDepth, maxDepth: maxDepth,
    pickupAlways: pickupAlways, obstacleType: -1, forcedNext: -1,
    trackType: mttStraight)

proc bunnyRoll*(chance: float64; hopMin, hopMax, hopsMin, hopsMax: int;
               stagger: seq[int]; releaseChance: float64;
               trackType = mttStraight; pickupAlways = false): GeneratorRoll =
  GeneratorRoll(chance: chance, kind: tgBunnyHop, hopMin: hopMin,
    hopMax: hopMax, hopsMin: hopsMin, hopsMax: hopsMax, stagger: stagger,
    releaseJumpChance: releaseChance, trackType: trackType,
    pickupAlways: pickupAlways, obstacleType: -1, forcedNext: -1)

proc mushBunnyRoll*(chance: float64; hopMin, hopMax, hopsMin, hopsMax: int;
                   stagger: seq[int]; releaseChance: float64): GeneratorRoll =
  GeneratorRoll(chance: chance, kind: tgMushroomBunnyHop, hopMin: hopMin,
    hopMax: hopMax, hopsMin: hopsMin, hopsMax: hopsMax, stagger: stagger,
    releaseJumpChance: releaseChance, trackType: mttMushroomMiddle,
    pickupAlways: true, obstacleType: -1, forcedNext: -1)

proc mushBalanceRoll*(chance: float64; hopMin, hopMax: int;
                     stagger: seq[int]; releaseChance: float64;
                     trackType = mttStraight): GeneratorRoll =
  GeneratorRoll(chance: chance, kind: tgMushroomBalance, hopMin: hopMin,
    hopMax: hopMax, stagger: stagger, releaseJumpChance: releaseChance,
    trackType: trackType, obstacleType: -1, forcedNext: -1)

proc rapidRoll*(chance: float64; minLen, maxLen, yStep: int;
               chaotic = false; pickupAlways = false): GeneratorRoll =
  GeneratorRoll(chance: chance, kind: tgRapidHops, minLen: minLen,
    maxLen: maxLen, yStep: yStep, chaotic: chaotic,
    pickupAlways: pickupAlways, obstacleType: -1, forcedNext: -1,
    trackType: mttStraight)

proc withObstacle(r: var GeneratorRoll; obstacleType: int; pos: int;
                  chance: float64) =
  r.obstacleType = obstacleType
  r.obstaclePos = pos
  r.obstacleChance = chance

proc themeSpeed*(theme: int): float64 =
  ## setUpTheme's player.velocity.X per theme (:5673-6007).
  case theme
  of 0: 95.0
  of 1, 2: 85.0
  of 3, 4, 9: 120.0
  of 5: 100.0
  of 6: 110.0
  of 8: 100.0
  else: 95.0   # theme 7 (ending)

proc setupTheme*(g: var MineCartGame; theme: int) =
  ## MineCart.setUpTheme (:5673-6007), keeping the RNG-free visual fields out.
  g.theme = theme
  g.generatorRolls = @[]
  g.forcedNextRoll = -1
  g.lastGeneratorRoll = -1
  g.staggerDistance = 0
  g.rapidStartY = 0
  for i in MineObstacleTypes: g.validObstacles[i] = @[]
  var num = 0.0
  var num2 = 1.0
  if g.state == mgsCutscene:
    discard
  elif g.mode == MineInfiniteMode:
    let cycles = g.levelsBeat div 8
    num = float64(cycles) * 0.25
    num2 = 1.0 + float64(cycles) * 0.25

  case theme
  of 9:
    g.validObstacles[motDifficult] = @[mekNoxiousMushroom]
    g.generatorRolls.add mushBalanceRoll(0.1, 2, 2, @[0, -1, 3], 1.0)
    g.generatorRolls.add mushBalanceRoll(0.15, 1, 1, @[-2, 4], 1.0)
    g.generatorRolls.add straightRoll(0.2, 4, 4, @[-1, 0, 1], 1.0, 1, true)
    g.generatorRolls.add bunnyRoll(0.25, 2, 3, 1, 1, @[4, 3], 0.0)
    var r = straightRoll(0.25, 7, 7, @[], 0.0, 2, false)
    r.withObstacle(int(motDifficult), 3, 1.0)
    g.generatorRolls.add r
    g.generatorRolls.add mushBunnyRoll(0.2, 1, 1, 2, 3, @[-3, -1, 2, 3], 0.25)
    g.generatorRolls.add bunnyRoll(0.05, 1, 1, 2, 3, @[-3, -1, 2, 3], 0.33,
                                  pickupAlways = true)
    g.generatorRolls.add bunnyRoll(0.35, 1, 1, 2, 3, @[-3, -4, 4], 0.33,
                                  mttMushroomMiddle, pickupAlways = true)
    g.generatorRolls.add mushBalanceRoll(0.5, 1, 1, @[-2, 4], 1.0)
    g.generatorRolls.add straightRoll(1.0, 3, 5, @[2, -1, 0, 1, 2], 1.0, 1,
                                     true)
  of 1:
    g.validObstacles[motNormal] = @[mekRoadblock]
    g.validObstacles[motDifficult] = @[mekRoadblock]
    var base = straightRoll(1.0, 4, 4, @[-1, 0, 1], 1.0, 2, true)
    g.generatorRolls.add bunnyRoll(0.3, 1, 1, 2, 4, @[-2, -1], 0.1,
                                  mttUpSlope)
    g.generatorRolls[^1].condition = 2
    g.generatorRolls[^1].forcedNext = 0
    g.generatorRolls.add bunnyRoll(0.15, 1, 1, 2, 4, @[3, 2, 1], 0.1,
                                  mttUpSlope)
    g.generatorRolls[^1].condition = 1
    g.generatorRolls[^1].forcedNext = 0
    g.generatorRolls.add straightRoll(0.5, 3, 5, @[1], 1.0, 0)
    g.generatorRolls[^1].pickupAlways = false
    g.generatorRolls[^1].withObstacle(int(motNormal), -12, 1.0)
    g.generatorRolls.add base
    var r = straightRoll(1.0, 3, 6, @[-1, 0, 1], 1.0, 2)
    r.withObstacle(int(motDifficult), -13, 0.5 + num)
    g.generatorRolls.add r
  of 2:
    g.generatorRolls.add gapRoll(0.1, 2, 5, -7, -3, pickupAlways = true)
    g.generatorRolls.add gapRoll(0.1, 1, 3, 100, 100)
    g.generatorRolls.add straightRoll(1.0, 3, 5, @[2, -1, 0, 1, 2], 1.0, 1,
                                     true)
    if g.mode != MineInfiniteMode:
      g.distanceToTravel = 300
  of 4:
    g.validObstacles[motNormal] = @[mekBoulderSpawner]
    g.generatorRolls.add bunnyRoll(1.0, 1, 1, 3, 5, @[-3, -1, 1, 3], 0.33,
                                  pickupAlways = true)
    var r = straightRoll(1.0, 5, 8, @[-1, 1], 1.0, 0, true)
    r.withObstacle(int(motNormal), -13, 0.5 + num)
    g.generatorRolls.add r
  of 3:
    g.validObstacles[motNormal] = @[mekRoadblock]
    g.validObstacles[motDifficult] = @[mekWillOWisp]
    g.generatorRolls.add gapRoll(0.25, 3, 5, -10, -6)
    g.generatorRolls.add gapRoll(0.1, 1, 3, 3, 3)
    g.generatorRolls.add bunnyRoll(0.25, 2, 3, 1, 1, @[4, 3], 0.0)
    var r = straightRoll(0.25, 7, 9, @[-1, 0, 0, -1], 1.0, 2)
    r.withObstacle(int(motDifficult), -10, 1.0)
    r.withObstacle(int(motNormal), -13, 0.75 + num)
    r.pickupEveryOther = true
    g.generatorRolls.add r
    g.generatorRolls.add straightRoll(1.0, 2, 6, @[4, -1, 0, 1, -4], 1.0, 2)
    g.generatorRolls[^1].pickupEveryOther = true
    if g.mode != MineInfiniteMode:
      g.distanceToTravel = 450
    else:
      g.distanceToTravel = int(float64(g.distanceToTravel) * 1.5)
  of 5:
    g.validObstacles[motAir] = @[mekBoulderSpawner]
    g.validObstacles[motNormal] = @[mekRoadblock]
    g.generatorRolls.add bunnyRoll(0.1, 2, 3, 1, 1, @[10, 10], 0.1)
    g.generatorRolls.add gapRoll(0.1, 2, 5, -7, -3, pickupAlways = true)
    var r = straightRoll(0.25, 3, 5, @[-1], 1.0, 0)
    r.withObstacle(int(motAir), -11, 0.75 + num)
    g.generatorRolls.add r
    g.generatorRolls.add bunnyRoll(0.1, 1, 1, 2, 2, @[1, -2], 0.25,
                                  mttSlimeUpSlope, pickupAlways = true)
    var r2 = straightRoll(1.0, 3, 5, @[-1, -1, 0, 2, 2], 1.0, 1)
    r2.withObstacle(int(motNormal), -10, 0.3 + num)
    g.generatorRolls.add r2
    g.slimeBossSpeed = 100.0
  of 6:
    g.validObstacles[motNormal] = @[mekRoadblock]
    g.generatorRolls.add rapidRoll(0.25, 3, 5, -1, pickupAlways = true)
    g.generatorRolls.add rapidRoll(0.25, 3, 5, 2, chaotic = true,
                                  pickupAlways = true)
    g.generatorRolls.add rapidRoll(0.1, 3, 5, -2)
    g.generatorRolls.add rapidRoll(0.05, 3, 5, 3)
    g.generatorRolls.add bunnyRoll(0.1, 2, 3, 1, 1, @[4, 3], 0.0)
    g.generatorRolls.add bunnyRoll(0.1, 1, 1, 3, 5, @[-3, -1, 1, 3], 0.33,
                                  pickupAlways = true)
    var r = straightRoll(1.0, 3, 8, @[-1, 0, 1, 2], 1.0, 1)
    r.pickupEveryOther = true
    r.withObstacle(int(motNormal), -10, 0.75 + num)
    g.generatorRolls.add r
    g.generatorY = MineScreenHeight div MineTileSize - 2
    if g.mode != MineInfiniteMode:
      g.distanceToTravel = 500
  of 0:
    g.validObstacles[motNormal] = @[mekRoadblock, mekBoulderSpawner]
    g.generatorRolls.add gapRoll(0.1, 1, 3, 2, 2)
    g.generatorRolls.add bunnyRoll(0.25, 2, 3, 2, 2, @[-2, -1, 1, 2], 1.0)
    g.generatorRolls.add gapRoll(0.3, 1, 1, -4, -2, pickupAlways = true)
    g.generatorRolls.add gapRoll(0.1, 1, 4, -3, -3, pickupAlways = true)
    g.generatorRolls.add bunnyRoll(0.1, 1, 1, 2, 2, @[], 1.0,
                                  pickupAlways = true)
    var r = straightRoll(0.5, 2, 4, @[-3, -2, -1, 2], 1.0, 2)
    r.withObstacle(int(motNormal), -11, 0.3 + num)
    g.generatorRolls.add r
    g.generatorRolls.add bunnyRoll(0.015, 2, 3, 1, 1, @[-3, -4, 4, 3], 0.1)
    var r2 = straightRoll(1.0, 3, 5, @[-1, 0, 1], 1.0, 1)
    r2.withObstacle(int(motNormal), -10, 0.3 + num)
    g.generatorRolls.add r2
    g.generatorY = MineScreenHeight div MineTileSize - 3
  of 8:
    g.generatorY = MineScreenHeight div MineTileSize - 4
    g.generatorRolls.add gapRoll(0.1, 1, 3, 2, 2, pickupAlways = true)
    g.generatorRolls.add bunnyRoll(0.25, 2, 3, 2, 2, @[-2, -1, 1, 2], 1.0,
                                  pickupAlways = true)
    g.generatorRolls.add gapRoll(0.3, 1, 1, -4, -2, pickupAlways = true)
    g.generatorRolls.add gapRoll(0.1, 1, 4, -3, -3, pickupAlways = true)
    g.generatorRolls.add bunnyRoll(0.1, 1, 1, 2, 2, @[], 1.0,
                                  pickupAlways = true)
    g.generatorRolls.add straightRoll(0.5, 2, 4, @[-3, -2, -1, 2], 1.0, 2)
    g.generatorRolls[^1].pickupAlways = true
    g.generatorRolls.add bunnyRoll(0.015, 2, 3, 1, 1, @[-3, -4, 4, 3], 0.1,
                                  pickupAlways = true)
    g.generatorRolls.add straightRoll(1.0, 3, 5, @[-1, 0, 1], 1.0, 1)
    g.generatorRolls[^1].pickupAlways = true
    if g.mode != MineInfiniteMode:
      g.distanceToTravel = 200
  of 7:
    discard
  else:
    discard

  g.player.vx = themeSpeed(theme) * num2

# ---------------------------------------------------------------------------
# Level lifecycle
# ---------------------------------------------------------------------------

proc resetState*(g: var MineCartGame) =
  ## MineCart.ResetState (:5281-5309).
  g.gameOver = false
  g.screenLeftBound = 0
  g.respawnCounter = 0
  g.deathTimer = 0
  g.spawnedFruit = 0
  g.checkpointPositions = @[]
  g.tracks = @[]
  g.trackIndex.clear()
  g.entities = @[]
  g.player = MineCartPlayer(x: 0, y: float64(6 * MineTileSize), enabled: true,
                            speedMultiplier: 1, cartScaleX: 1, cartScaleY: 1,
                            currentTrackType: mttNone, grounded: true)
  g.generatorX = 0
  g.generatorY = 6 + 1
  g.lastGeneratorRoll = -1
  g.forcedNextRoll = -1
  g.lastTilePosition = 0
  g.balanceGroupCounter = 0
  g.goalX = 0
  g.reachedFinish = false
  g.slimeBossPosition = -100
  g.fadeDelta = -1
  g.screenDarkness = 1

proc createBeginningOfLevel*(g: var MineCartGame) =
  ## MineCart.createBeginningOfLevel (:5638-5646): 15 straight tracks.
  for _ in 0 ..< 15:
    discard g.addTrack(g.generatorX, g.generatorY)
    inc g.generatorX

proc restartLevel*(g: var MineCartGame; newGame = false;
                   ev: var MinigameEvents) =
  ## MineCart.restartLevel (:5318-5337), skipping the map/summary screens.
  if newGame:
    g.livesLeft = 3
    g.collectedFruit = 0
    g.coinCount = 0
    g.score = 0
    g.levelsBeat = 0
    g.levelThemesFinished = @[]
  g.resetState()
  g.setupTheme(g.theme)
  g.state = mgsIngame
  g.createBeginningOfLevel()
  g.player.x = float64(MineTileSize) * 0.5
  g.snapToFloor(g.player)
  g.checkpointPosition = g.player.x
  g.furthestGeneratedCheckpoint = 0
  g.lastLevelWasPerfect = true
  g.secondsOnThisLevel = 0
  discard ev

proc setGameModeParameters*(g: var MineCartGame) =
  ## MineCart.setGameModeParameters (:5648-5659).
  case g.mode
  of MineProgressMode: g.distanceToTravel = 350
  of MineInfiniteMode: g.distanceToTravel = 150
  else: discard

proc initMineCart*(rng: CompatRandom; mode = MineProgressMode;
                   theme = 0): MineCartGame =
  ## MineCart(int whichTheme, int mode) (:3822-3848), minus the title screen:
  ## the host opens this as a modal game, so it starts playing immediately.
  result.rng = rng
  result.mode = mode
  result.theme = theme
  result.state = mgsIngame
  result.livesLeft = 3
  result.highScores = @["Lewis 50000", "Shane 25000", "Sam 10000",
                        "Abigail 5000", "Vincent 250"]
  result.currentHighScore = 50000
  result.completelyPerfect = true
  result.setGameModeParameters()
  var ev: MinigameEvents
  result.restartLevel(newGame = true, ev = ev)

# ---------------------------------------------------------------------------
# Entity updates and collisions
# ---------------------------------------------------------------------------

proc isObstacle(kind: MineEntityKind): bool =
  kind in {mekRoadblock, mekSpring, mekNoxiousMushroom, mekNoxiousGas,
           mekBoulder, mekWillOWisp, mekHugeSlime}

proc updateEntities*(g: var MineCartGame; dt: float64;
                     ev: var MinigameEvents) =
  for i in 0 ..< g.entities.len:
    if not g.entities[i].alive:
      continue
    var e = g.entities[i]
    e.age += dt
    case e.kind
    of mekCoin:
      if e.collected:
        e.afterCollect += dt
        e.y -= (3.0 - e.afterCollect * 8.0) * dt
        if e.afterCollect > 0.4:
          e.alive = false
    of mekNoxiousMushroom:
      e.timer -= dt
      if e.timer <= 0:
        let tx = g.tracks[e.trackIdx].x
        let ty = g.tracks[e.trackIdx].getYAtPoint(tx + 8) - 12
        g.entities.add MineEntity(kind: mekNoxiousGas, x: e.x, y: ty,
                                  alive: true, trackIdx: e.trackIdx,
                                  vy: 0)
        ev.play("sandyStep")
        e.timer = 1.5
    of mekNoxiousGas:
      if e.vy > -90:
        e.vy -= 40 * dt
        if e.vy < -90: e.vy = -90
      e.y += dt * e.vy
      if e.y < -32: e.alive = false
    of mekBoulderSpawner:
      e.timer += dt
      if e.timer >= 2.33:
        e.timer = 0
        g.entities.add MineEntity(kind: mekBoulder, x: e.x, y: -32,
                                  alive: true, trackIdx: e.trackIdx,
                                  vy: 0)
    of mekBoulder:
      if e.trackIdx >= 0 and e.trackIdx < g.tracks.len and
         g.tracks[e.trackIdx].alive:
        let trackY = g.tracks[e.trackIdx].getYAtPoint(e.x)
        if e.y >= trackY and e.vy >= 0:
          e.vy = -30
          e.trackIdx = -1
          ev.play("hammer")
      if e.vy < 96:
        e.vy += 210 * dt
        if e.vy > 96: e.vy = 96
      e.y += dt * e.vy
      if e.y > float64(MineScreenHeight + 32): e.alive = false
    of mekWillOWisp:
      e.offsetY = (sin(e.age * 15 * PI / 180) - 1.0) * 32
      e.offsetX = cos(e.age * 15 * 3 * PI / 180) * 64
      e.offsetY += sin(e.age * 15 * 6 * PI / 180) * 16
    of mekHugeSlime:
      e.x = g.slimeBossPosition
      if e.y < float64(MineScreenHeight): e.y += 40 * dt
    of mekSpring:
      discard
    of mekRoadblock:
      discard
    of mekFruit:
      discard
    g.entities[i] = e

proc resolveCollisions*(g: var MineCartGame; ev: var MinigameEvents) =
  ## PlayerMineCartCharacter._Update's pickup and obstacle pass (:3055-3063).
  let pb = playerBounds(g.player)
  for i in 0 ..< g.entities.len:
    if not g.entities[i].alive:
      continue
    var e = g.entities[i]
    if not intersects(pb, e.entityBounds()):
      continue
    case e.kind
    of mekCoin:
      if not e.collected:
        g.collectCoin(1)
        ev.play("junimoKart_coin")
        e.collected = true
        e.afterCollect = 0
    of mekFruit:
      g.collectFruit(e.fruitType)
      ev.play("eat")
      e.alive = false
    of mekSpring:
      if e.frame >= 0:
        bounce(g.player, 0.15)
        ev.play("hitEnemy")
        e.frame = 1
    of mekRoadblock:
      if g.player.vy > 0:
        e.alive = false
        ev.play("woodWhack")
      else:
        e.alive = false
        g.die(ev)
    of mekBoulder:
      if g.player.vy > 0:
        bounce(g.player)
        ev.play("hammer")
      else:
        g.die(ev)
    of mekWillOWisp:
      e.alive = false
      ev.play("ghost")
      g.die(ev)
    of mekNoxiousMushroom, mekNoxiousGas, mekHugeSlime:
      g.die(ev)
    else:
      discard
    g.entities[i] = e

proc die*(g: var MineCartGame; ev: var MinigameEvents) =
  ## MineCart.Die (:5180-5222).
  if g.respawnCounter > 0 or g.deathTimer > 0 or g.reachedFinish or
     not g.player.enabled:
    return
  g.player.cartScaleX = 1
  g.player.cartScaleY = 1
  g.player.speedMultiplier = 1
  g.player.y = -1000
  ev.play("fishEscape")
  g.player.enabled = false
  g.lastLevelWasPerfect = false
  g.completelyPerfect = false
  dec g.livesLeft
  if g.mode != MineProgressMode or g.livesLeft < 0:
    g.gameOver = true
    g.fadeDelta = 1
    if g.score > g.currentHighScore:
      g.currentHighScore = g.score
      g.highScores.insert("Player " & $g.score, 0)
    g.message = "GAME OVER - " & $g.score
    return
  g.player.x = g.checkpointPosition
  for i in 0 ..< 6:
    let idx = g.firstTrackForX((g.checkpointPosition / float64(MineTileSize) +
                                float64(i)) * float64(MineTileSize))
    if idx >= 0 and g.tracks[idx].obstacle >= 0:
      g.entities[g.tracks[idx].obstacle].alive = false
      g.tracks[idx].obstacle = -1
  g.snapToFloor(g.player)
  g.deathTimer = 0.25
  g.respawnCounter = MineRespawnTime

proc reapEntities*(g: var MineCartGame) =
  ## MineCart.ReapEntities (:5224-5239).
  let limit = (g.checkpointPosition - 96 - 4 * float64(MineTileSize)) /
             float64(MineTileSize)
  var doomed: seq[int] = @[]
  for key in g.trackIndex.keys:
    if float64(key) < limit:
      doomed.add key
  for key in doomed:
    for idx in g.trackIndex[key]:
      if idx >= 0 and idx < g.tracks.len:
        g.tracks[idx].alive = false
    g.trackIndex.del key

# ---------------------------------------------------------------------------
# Main tick
# ---------------------------------------------------------------------------

proc activateCheckpoints*(g: var MineCartGame) =
  ## MineCart.tick's checkpoint scan (:4872-4891).
  var i = 0
  while i < g.checkpointPositions.len and
        g.player.x >= float64(g.checkpointPositions[i] * MineTileSize):
    g.checkpointPosition = (float64(g.checkpointPositions[i]) + 0.5) *
      float64(MineTileSize)
    g.reapEntities()
    g.checkpointPositions.delete(i)

proc levelTransition*(g: var MineCartGame): int =
  ## MineCart.LEVEL_TRANSITIONS (:3850-3870), in table order. Conditions are
  ## evaluated left to right with the same rng calls as vanilla.
  const rows = [
    (start: -1, dest: 0, cond: 0),
    (start: 0, dest: 8, cond: 1),   # lastLevelWasPerfect
    (start: 0, dest: 1, cond: 0),
    (start: 1, dest: 3, cond: 2),   # secondsOnThisLevel <= 60
    (start: 1, dest: 5, cond: 3),   # rng.NextBool
    (start: 1, dest: 2, cond: 0),
    (start: 8, dest: 5, cond: 3),
    (start: 8, dest: 2, cond: 0),
    (start: 5, dest: 3, cond: 0),
    (start: 2, dest: 3, cond: 0),
    (start: 3, dest: 9, cond: 3),
    (start: 3, dest: 4, cond: 0),
    (start: 4, dest: 6, cond: 0),
    (start: 9, dest: 6, cond: 0),
    (start: 6, dest: 7, cond: 0)]
  for row in rows:
    if row.start != g.theme: continue
    var take = false
    case row.cond
    of 0: take = true
    of 1: take = g.lastLevelWasPerfect
    of 2: take = g.secondsOnThisLevel <= 60.0
    of 3: take = g.rng.nextBool()
    else: discard
    if take:
      return row.dest
  g.theme

proc advanceLevel*(g: var MineCartGame; ev: var MinigameEvents) =
  ## MineCart.tick's reachedFinish block (:4999-5009): pick the next theme,
  ## restart, and end the run at the ending level.
  g.reachedFinish = false
  g.levelThemesFinished.add g.theme
  if g.mode != MineProgressMode:
    g.theme = [0, 1, 2, 3, 5, 9, 4, 6][(g.levelsBeat + 1) mod 8]
  else:
    g.theme = g.levelTransition()
  inc g.levelsBeat
  if g.theme == 7:
    g.message = "JUNIMO KART COMPLETE - " & $g.score
    g.finished = true
    return
  g.restartLevel(newGame = false, ev = ev)

proc tickMineCart*(g: var MineCartGame; dtMs: int; input: MinigameInput;
                   ev: var MinigameEvents) =
  ## MineCart.tick (:4750-5069) focused on the playing field.
  let dt = float64(dtMs) / 1000.0
  g.totalTime += dt
  g.shakeMagnitude = moveTowards(g.shakeMagnitude, 0, dt * 3)

  if input.cancel:
    g.finished = true
    ev.finished = true
    return

  # UpdateInput (:4686-4738): jump is edge-buffered, held for variable height.
  if input.confirm and not g.isJumpPressed:
    queueJump(g.player)
    g.isJumpPressed = true
  elif not input.confirmHeld and g.isJumpPressed:
    releaseJump(g.player)
    g.isJumpPressed = false

  if g.gameOver:
    g.screenDarkness = min(1.0, g.screenDarkness + g.fadeDelta * dt)
    if g.screenDarkness >= 1.0:
      g.finished = true
      ev.finished = true
    return

  if g.state != mgsIngame:
    return

  g.secondsOnThisLevel += dt
  g.updateEntities(dt, ev)

  if g.respawnCounter > 0:
    if g.deathTimer > 0:
      g.deathTimer -= dt
    elif g.screenLeftBound <= max(0.0, g.player.x - float64(MineFollowDistance)):
      g.player.enabled = true
      g.respawnCounter -= dtMs
  else:
    g.updatePlayerPhysics(g.player, dt, ev)
    g.resolveCollisions(ev)

  # Camera (:4853-4926).
  if g.respawnCounter > 0:
    let target = max(g.player.x - float64(MineFollowDistance), 0.0)
    var speed = 300.0
    if g.screenLeftBound - target > 400:
      speed = 1200.0
    elif g.screenLeftBound - target > 200:
      speed = 600.0
    g.screenLeftBound = moveTowards(g.screenLeftBound, target, speed * dt)
  elif not g.reachedFinish:
    g.screenLeftBound = g.player.x - float64(MineFollowDistance)
  if g.screenLeftBound < 0: g.screenLeftBound = 0

  if float64(g.generatorX * MineTileSize) <=
      g.screenLeftBound + float64(MineScreenWidth) + 16.0 * float64(MineTileSize):
    g.generateMoreTrack(ev)

  # Score for advancing tiles (:4931-4943).
  let tile = int(g.player.x) div MineTileSize
  if g.respawnCounter <= 0 and tile > g.lastTilePosition:
    g.score += 10 * (tile - g.lastTilePosition)
    g.lastTilePosition = tile

  g.activateCheckpoints()

  if g.goalX > 0 and g.player.x >= g.goalX and not g.reachedFinish and
     g.fadeDelta < 0:
    ev.play("reward")
    g.reachedFinish = true
    g.fadeDelta = 1
  if g.reachedFinish:
    g.screenDarkness = min(1.0, g.screenDarkness + g.fadeDelta * dt)
    if g.screenDarkness >= 1.0:
      g.advanceLevel(ev)
      return
  else:
    g.screenDarkness = max(0.0, g.screenDarkness + g.fadeDelta * dt)

  if g.player.y > float64(MineScreenHeight) + 3:
    g.die(ev)
