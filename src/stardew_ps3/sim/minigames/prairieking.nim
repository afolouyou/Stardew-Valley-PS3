## Journey of the Prairie King, ported from
## StardewValley.Minigames/AbigailGame.cs.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   AbigailGame.cs:1390-1520  map/pixel constants, powerup and item ids
##   AbigailGame.cs:64-115     JOTPKProgress (fields persisted by vanilla)
##   AbigailGame.cs:117-152    CowboyBullet (direction -> motion table)
##   AbigailGame.cs:154-589    CowboyMonster base movement (types 0-6)
##   AbigailGame.cs:3832-4128  getMap: the 16x16 arena per wave
##   AbigailGame.cs:4271-4345  isMapTilePassable / collision with map/monsters
##   AbigailGame.cs:1784-1890  reset: base map, player box, wave timers
##   AbigailGame.cs:1891-2117  getPowerUp / usePowerup
##   AbigailGame.cs:2153-2284  updateBullets: player and enemy bullets
##   AbigailGame.cs:2285-2350  playerDie: lives, death timer, respawn
##   AbigailGame.cs:2946-3674  tick: movement, shooting, waves, spawns, monsters
##   AbigailGame.cs:4157-4258  spawnBullets: the eight aim directions
##   AbigailGame.cs:4346-4397  addPlayerMovement/ShootingDirection
##
## The port keeps the vanilla *rules*: the 768x768 pixel arena with 48 px
## tiles, the 16x16 map legend, wave timers (80000 ms per wave, 5000 between),
## monster spawn chances and their per-wave growth, loot tables, powerup
## durations, lives/death handling and the bullet/monster collision maths.
## Presentation lives in render/minigame_view.nim; this module imports only
## the standard library, ../rng and ./core.
##
## Documented simplifications (not hidden):
##   * One update call is one vanilla frame. Vanilla movement constants are
##     per-tick, not per-second, so the port assumes the device's fixed 60 Hz
##     step (as the C# game does). Timers still use the millisecond delta.
##   * The pad has one stick: while CROSS is held the player shoots in the
##     held direction (or the last facing direction). Vanilla maps movement
##     and shooting to separate sticks/buttons (AbigailGame.cs:2394-2600).
##   * The merchant shop, gopher train, Abigail co-op player and the ending
##     cutscene are not simulated; the wave transition scrolls straight to
##     the next map and the boss wave restarts the run with New Game+.
##   * Bosses (Outlaw type -1, Dracula type -2) keep their health, health bar
##     and a simplified phase AI that chases and fires aimed/spread shots.
##   * Score is kept as vanilla's field; AbigailGame never increments it in
##     1.6.15 (grep of the decompilation only finds the field/save lines), so
##     the port does not invent increments. Coins are the real currency.
##   * jotpkProgress is not written to the save XML yet (save_xml.nim is not
##     in this lane). `captureProgress`/`applyProgress` expose the exact fields
##     so a later lane can persist them; the session keeps a high score.

import std/[math, sequtils, tables]
import ../rng
import ./core

const
  PkTileSize* = 48              ## AbigailGame.cs:1673 TileSize
  PkMapWidth* = 16             ## AbigailGame.cs:1325 mapWidth
  PkMapHeight* = 16            ## AbigailGame.cs:1327 mapHeight
  PkPixelZoom* = 3             ## AbigailGame.cs:1329 pixelZoom
  PkFieldSize* = 16 * 48       ## 768, the pixel arena (mapWidth * TileSize)
  PkBulletSpeed* = 8           ## AbigailGame.cs:1331 bulletSpeed
  PkLootChance* = 0.05        ## AbigailGame.cs:1333 lootChance
  PkCoinChance* = 0.05        ## AbigailGame.cs:1335 coinChance
  PkLootDuration* = 7500       ## AbigailGame.cs:1337 lootDuration
  PkPowerupDuration* = 10000  ## AbigailGame.cs:1339 powerupDuration
  PkPlayerSpeed* = 3.0        ## AbigailGame.cs:1341 playerSpeed
  PkShootingDelay* = 300      ## AbigailGame.cs:1523 shootingDelay
  PkWaveDuration* = 80000     ## AbigailGame.cs:1443 waveDuration
  PkBetweenWaveDuration* = 5000 ## AbigailGame.cs:1445 betweenWaveDuration

  # Powerup ids (AbigailGame.cs:1407-1427).
  PkPowerupLog* = -1
  PkPowerupSkull* = -2
  PkPowerupHeart* = -3
  PkCoin1* = 0
  PkCoin5* = 1
  PkPowerupSpread* = 2
  PkPowerupRapidFire* = 3
  PkPowerupNuke* = 4
  PkPowerupZombie* = 5
  PkPowerupSpeed* = 6
  PkPowerupShotgun* = 7
  PkPowerupLife* = 8
  PkPowerupTeleport* = 9
  PkPowerupSheriff* = 10

  # Permanent item ids (AbigailGame.cs:1429-1441), the shop's stock.
  PkItemFireSpeed1* = 0
  PkItemFireSpeed2* = 1
  PkItemFireSpeed3* = 2
  PkItemRunSpeed1* = 3
  PkItemRunSpeed2* = 4
  PkItemLife* = 5
  PkItemAmmo1* = 6
  PkItemAmmo2* = 7
  PkItemAmmo3* = 8
  PkItemSpreadPistol* = 9
  PkItemStar* = 10
  PkItemSkull* = 11
  PkItemLog* = 12

  PkOptionRetry* = 0          ## AbigailGame.cs:1443-1445
  PkOptionQuit* = 1

type
  PkPoint* = object
    x*, y*: int

  PkRect* = object
    x*, y*, w*, h*: int

  PkVec2* = object
    x*, y*: float64

  PkBullet* = object
    position*: PkPoint
    motion*: PkPoint
    damage*: int

  PkPowerup* = object
    which*: int
    position*: PkPoint
    duration*: int

  PkMonster* = object
    ## CowboyMonster (AbigailGame.cs:154-589) plus the boss extras.
    kind*: int                  ## `type` in C#
    health*: int
    speed*: int
    position*: PkRect
    movementDirection*: int
    movedLastTurn*: bool
    oppositeMotionGuy*: bool
    invisible*: bool
    special*: bool
    uninterested*: bool
    flyer*: bool
    flashColorTimer*: float
    ticksSinceLastMovement*: int
    target*: PkPoint
    movementAnimationTimer*: float
    accelerationX*, accelerationY*: float
    # Boss state (Outlaw/Dracula share these fields).
    boss*: bool
    phase*: int
    phaseTimer*: int
    phaseCounter*: int
    shootTimer*: int
    fullHealth*: int
    home*: PkPoint

  PkProgress* = object
    ## The fields of JOTPKProgress (AbigailGame.cs:64-115) the port models.
    bulletDamage*: int
    fireSpeedLevel*: int
    ammoLevel*: int
    spreadPistol*: bool
    runSpeedLevel*: int
    lives*: int
    coins*: int
    score*: int
    died*: bool
    whichRound*: int
    whichWave*: int
    heldItem*: int
    world*: int
    waveTimer*: int
    monsterChances*: array[7, PkVec2]

  PrairieKingGame* = object
    rng*: CompatRandom
    map*: array[PkMapWidth, array[PkMapHeight, int]]
    nextMap*: array[PkMapWidth, array[PkMapHeight, int]]
    playerX*, playerY*: float64
    playerBox*: PkRect
    playerMovementDirections*: seq[int]
    playerShootingDirections*: seq[int]
    facing*: int
    shotTimer*: int
    shootingDelay*: int
    motionPause*: int
    bulletDamage*: int
    fireSpeedLevel*: int
    ammoLevel*: int
    runSpeedLevel*: int
    spreadPistol*: bool
    lives*: int
    coins*: int
    score*: int
    bullets*: seq[PkBullet]
    enemyBullets*: seq[PkBullet]
    monsters*: seq[PkMonster]
    powerups*: seq[PkPowerup]
    heldItem*: PkPowerup
    hasHeldItem*: bool
    activePowerups*: OrderedTable[int, int]
    waveTimer*: int
    betweenWaveTimer*: int
    whichWave*: int
    whichRound*: int
    monsterChances*: array[7, PkVec2]
    spawnQueue*: array[4, seq[PkPoint]]
    playerInvincibleTimer*: int
    monsterConfusionTimer*: int
    zombieModeTimer*: int
    deathTimer*: int
    gameOver*: bool
    died*: bool
    quit*: bool
    finished*: bool
    onStartMenu*: bool
    startTimer*: int
    gamerestartTimer*: int
    waitingForPlayerToMoveDownAMap*: bool
    scrollingMap*: bool
    newMapPosition*: int
    world*: int
    shootoutLevel*: bool
    screenFlash*: int
    playerMotionAnimationTimer*: float
    playerFootstepSoundTimer*: float
    cactusDanceTimer*: float
    gameOverOption*: int
    kills*: int
    highScore*: int
    savedProgress*: PkProgress
    hasSavedProgress*: bool

# Forward declarations for the mutually referenced pieces of the frame loop.
proc captureProgress*(g: PrairieKingGame): PkProgress
proc spawnQueueEmpty*(g: PrairieKingGame): bool
proc spawnQueuedMonsters*(g: var PrairieKingGame)
proc growMonsterChances*(g: var PrairieKingGame)
proc playerDie*(g: var PrairieKingGame; ev: var MinigameEvents)

# --- small geometry helpers -------------------------------------------------

proc rect*(x, y, w, h: int): PkRect = PkRect(x: x, y: y, w: w, h: h)

proc intersects*(a, b: PkRect): bool =
  a.x < b.x + b.w and b.x < a.x + a.w and
    a.y < b.y + b.h and b.y < a.y + a.h

proc contains*(r: PkRect; x, y: int): bool =
  x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h

proc center*(r: PkRect): PkPoint =
  PkPoint(x: r.x + r.w div 2, y: r.y + r.h div 2)

proc corners*(r: PkRect): array[4, PkPoint] =
  ## Utility.getCornersOfThisRectangle.
  [PkPoint(x: r.x, y: r.y), PkPoint(x: r.x + r.w, y: r.y),
   PkPoint(x: r.x, y: r.y + r.h), PkPoint(x: r.x + r.w, y: r.y + r.h)]

proc eq*(a: PkPoint; b: PkPoint): bool = a.x == b.x and a.y == b.y

proc `+`*(a, b: PkVec2): PkVec2 = PkVec2(x: a.x + b.x, y: a.y + b.y)

# --- map and collision (AbigailGame.cs:3832-4345) ---------------------------

proc isMapTilePassable*(tileType: int): bool =
  ## AbigailGame.cs:4271-4278: 0,1 and 5..9 block the player.
  not (tileType in {0, 1, 5, 6, 7, 8, 9})

proc isMapTilePassableForMonsters*(tileType: int): bool =
  ## AbigailGame.cs:4280-4287: 5 and 7..9 also block monsters.
  not (tileType == 5 or tileType in {7, 8, 9})

proc tileAt*(g: PrairieKingGame; x, y: int): int =
  ## `map[x / 16 / 3, y / 16 / 3]` (pixel -> 16 px map cell -> tile).
  let mx = x div 16 div PkPixelZoom
  let my = y div 16 div PkPixelZoom
  if mx < 0 or my < 0 or mx >= PkMapWidth or my >= PkMapHeight:
    return 0
  g.map[mx][my]

proc collidesMap*(g: PrairieKingGame; r: PkRect; forMonster = false): bool =
  ## AbigailGame.cs:4306-4330. Out of bounds counts as a collision.
  for corner in r.corners:
    if corner.x < 0 or corner.y < 0 or corner.x >= PkFieldSize or
       corner.y >= PkFieldSize:
      return true
    let t = g.map[corner.x div 16 div PkPixelZoom][corner.y div 16 div PkPixelZoom]
    if forMonster:
      if not isMapTilePassableForMonsters(t):
        return true
    else:
      if not isMapTilePassable(t):
        return true

proc collidesMonster*(g: PrairieKingGame; r: PkRect; skip = -1): bool =
  ## AbigailGame.cs:4289-4299: proximity (< 48 px) plus a real intersection.
  for i, m in g.monsters:
    if i == skip:
      continue
    if abs(m.position.x - r.x) < PkTileSize and
       abs(m.position.y - r.y) < PkTileSize and r.intersects(m.position):
      return true

# --- map generation (AbigailGame.cs:1784-1890 and 3832-4128) ---------------

proc baseMap(g: var PrairieKingGame): array[PkMapWidth, array[PkMapHeight, int]] =
  ## The shared nested loop of reset() and getMap() (:1809-1836).
  for i in 0 ..< 16:
    for j in 0 ..< 16:
      if (i == 0 or i == 15 or j == 0 or j == 15) and
         (i <= 6 or i >= 10) and (j <= 6 or j >= 10):
        result[i][j] = 5
      elif i == 0 or i == 15 or j == 0 or j == 15:
        result[i][j] = (if g.rng.nextDouble() < 0.15: 1 else: 0)
      elif i == 1 or i == 14 or j == 1 or j == 14:
        result[i][j] = 2
      else:
        result[i][j] = (if g.rng.nextDouble() < 0.1: 4 else: 3)

proc choose2(g: var PrairieKingGame; a, b: int): int =
  ## Game1.random.Choose(a, b): Next(length) over the two values.
  if g.rng.nextInt(2'i32) == 0: a else: b

proc getMap*(g: var PrairieKingGame; wave: int): array[PkMapWidth, array[PkMapHeight, int]] =
  ## AbigailGame.cs:3832-4128, including every RNG draw.
  result = g.baseMap()
  case wave
  of -1:
    for i in 0 ..< 16:
      for j in 0 ..< 16:
        if result[i][j] in {0, 1, 2, 5}:
          result[i][j] = 3
    result[3][1] = 5
    result[8][2] = 5
    result[13][1] = 5
    result[5][0] = 0
    result[10][2] = 2
    result[15][2] = 1
    result[14][12] = 5
    for k in 6 .. 13: result[14][k] = 7
    for k in 10 .. 13: result[k][6] = 7
    for n in 0 ..< 16:
      result[n][3] = (if n mod 2 == 0: 9 else: 8)
    result[3][3] = 10
    result[7][8] = 2
    result[8][8] = 2
    result[4][11] = 2
    result[11][12] = 2
    result[9][11] = 2
    result[3][9] = 2
    result[2][12] = 5
    result[8][13] = 5
    result[12][11] = 5
    result[7][14] = 0
    result[6][14] = 2
    result[8][14] = 2
    result[7][13] = 2
    result[7][15] = 2
  of 1:
    result[4][4] = 7; result[4][5] = 7; result[5][4] = 7
    result[12][4] = 7; result[11][4] = 7; result[12][5] = 7
    result[4][12] = 7; result[5][12] = 7; result[4][11] = 7
    result[12][12] = 7; result[11][12] = 7; result[12][11] = 7
  of 2:
    result[8][4] = 7
    result[12][8] = 7
    result[8][12] = 7
    result[4][8] = 7
    for (x, y) in [(1, 1), (14, 1), (14, 14), (1, 14), (2, 1), (13, 1),
                   (13, 14), (2, 14), (1, 2), (14, 2), (14, 13), (1, 13)]:
      result[x][y] = 5
  of 3:
    for x in [5, 6, 7, 9, 10, 11]:
      result[x][5] = 7
      result[x][11] = 7
    for y in [6, 7, 9, 10]:
      result[5][y] = 7
      result[11][y] = 7
  of 4, 8:
    for x in 0 ..< 16:
      for y in 0 ..< 16:
        if result[x][y] == 5:
          result[x][y] = g.choose2(0, 1)
    for x in 0 ..< 16:
      result[x][8] = g.choose2(8, 9)
    result[8][4] = 7
    result[8][12] = 7
    result[9][12] = 7
    result[7][12] = 7
    result[5][6] = 5
    result[10][6] = 5
  of 5:
    for (x, y) in [(1, 1), (14, 1), (14, 14), (1, 14), (2, 1), (13, 1),
                   (13, 14), (2, 14), (1, 2), (14, 2), (14, 13), (1, 13),
                   (3, 1), (13, 1), (13, 13), (1, 13), (1, 3), (13, 3),
                   (12, 13), (3, 14), (3, 3), (13, 12), (13, 12), (3, 12)]:
      result[x][y] = 5
  of 6:
    result[4][5] = 2
    result[12][10] = 5
    result[10][9] = 5
    result[5][12] = 2
    result[5][9] = 5
    result[12][12] = 5
    result[3][4] = 5
    result[2][3] = 5
    result[11][3] = 5
    result[10][6] = 5
    result[5][9] = 7
    result[10][12] = 7
    result[3][12] = 7
    result[10][8] = 7
  of 7:
    for n in 0 ..< 16:
      result[n][5] = (if n mod 2 == 0: 9 else: 8)
      result[n][10] = (if n mod 2 == 0: 9 else: 8)
    for x in [4, 8, 12]:
      result[x][5] = 10
      result[x][10] = 10
  of 9:
    for (x, y) in [(4, 4), (5, 4), (10, 4), (12, 4), (4, 5), (5, 5),
                   (10, 5), (12, 5), (4, 10), (5, 10), (10, 10), (12, 10),
                   (4, 12), (5, 12), (10, 12), (12, 12)]:
      result[x][y] = 5
  of 10:
    for n in 0 ..< 16:
      result[n][1] = (if n mod 2 == 0: 9 else: 8)
      result[n][14] = (if n mod 2 == 0: 9 else: 8)
    for x in [8, 7, 9]:
      result[x][1] = 10
      result[x][14] = 10
    result[6][8] = 5
    result[10][8] = 5
    result[8][6] = 5
    result[8][9] = 5
  of 11:
    for n in 0 ..< 16:
      result[n][0] = 7
      result[n][15] = 7
      if n mod 2 == 0:
        result[n][1] = 5
        result[n][14] = 5
  of 12:
    for x in 0 ..< 16:
      for y in 0 ..< 16:
        if result[x][y] in {0, 1}:
          result[x][y] = 5
    for m in 0 ..< 16:
      result[m][0] = (if m mod 2 == 0: 9 else: 8)
      result[m][15] = (if m mod 2 == 0: 9 else: 8)
    for x in 1 .. 14:
      result[x][1] = 10
      result[x][14] = 10
      result[1][x] = 10
      result[14][x] = 10
    for x in 2 .. 13:
      result[x][2] = 2
      result[x][13] = 2
      result[2][x] = 2
      result[13][x] = 2
  else:
    result[4][4] = 5
    result[12][4] = 5
    result[4][12] = 5
    result[12][12] = 5

# --- movement helpers -------------------------------------------------------

proc getMovementSpeed*(speed: float64; directions: int): float64 =
  ## AbigailGame.cs:1884-1892.
  if directions > 1:
    ## `Math.Max(1, (int)Math.Sqrt(2f*(num*num)) / 2)` is integer division.
    max(1.0, float64(int(sqrt(2.0 * speed * speed)) div 2))
  else:
    speed

proc removeDir(s: var seq[int]; direction: int) =
  let i = s.find(direction)
  if i >= 0:
    s.delete(i)

proc addPlayerMovementDirection*(g: var PrairieKingGame; direction: int) =
  ## AbigailGame.cs:4362-4372 (the vanilla has no 2-cap for the player).
  if not g.playerMovementDirections.contains(direction):
    g.playerMovementDirections.add direction

proc addPlayerShootingDirection*(g: var PrairieKingGame; direction: int) =
  ## AbigailGame.cs:4390-4396.
  if not g.playerShootingDirections.contains(direction):
    g.playerShootingDirections.add direction

# --- monsters ---------------------------------------------------------------

proc initMonster*(g: var PrairieKingGame; kind: int; position: PkPoint): PkMonster =
  ## CowboyMonster(int which, Point position) (AbigailGame.cs:208-270).
  result.kind = kind
  result.position = rect(position.x, position.y, PkTileSize, PkTileSize)
  result.target = PkPoint(x: 0, y: 0)
  case kind
  of 0:
    result.speed = 2
    result.health = 1
    result.uninterested = g.rng.nextDouble() < 0.25
    if result.uninterested:
      result.target = PkPoint(x: g.rng.nextInt(2'i32, 14'i32) * PkTileSize,
                              y: g.rng.nextInt(2'i32, 14'i32) * PkTileSize)
  of 2:
    result.speed = 1
    result.health = 3
  of 5:
    result.speed = 3
    result.health = 2
  of 1:
    result.speed = 2
    result.health = 1
    result.flyer = true
  of 3:
    result.health = 6
    result.speed = 1
    result.uninterested = g.rng.nextDouble() < 0.25
    if result.uninterested:
      result.target = PkPoint(x: g.rng.nextInt(2'i32, 14'i32) * PkTileSize,
                              y: g.rng.nextInt(2'i32, 14'i32) * PkTileSize)
  of 4:
    result.health = 3
    result.speed = 3
    result.flyer = true
  of 6:
    result.speed = 3
    result.health = 2
    var tries = 0
    while true:
      result.target = PkPoint(x: g.rng.nextInt(2'i32, 14'i32) * PkTileSize,
                              y: g.rng.nextInt(2'i32, 14'i32) * PkTileSize)
      inc tries
      let t = result.target
      if not g.collidesMap(rect(t.x, t.y, PkTileSize, PkTileSize)) or tries >= 10:
        break
  else:
    discard
  result.oppositeMotionGuy = g.rng.nextBool()

proc initBoss*(g: var PrairieKingGame; kind: int; position: PkPoint; health: int): PkMonster =
  ## Outlaw/Dracula constructors (AbigailGame.cs:597-625, 985-1017).
  result = initMonster(g, kind, position)
  result.boss = true
  result.home = position
  result.health = health
  result.fullHealth = health
  result.phase = -1
  result.phaseTimer = (if kind == -2: 4000 else: 4000)
  result.speed = (if kind == -2: 2 else: 2)
  result.oppositeMotionGuy = false

proc takeDamage*(m: var PkMonster; damage: int): bool =
  ## CowboyMonster.takeDamage (AbigailGame.cs:283-300).
  if m.boss and m.kind == -2 and m.phase == -1:
    return false
  m.health -= damage
  m.health = max(0, m.health)
  if m.health <= 0:
    return true
  m.flashColorTimer = (if m.boss: 150.0 else: 100.0)
  false

proc getLootDrop*(g: var PrairieKingGame; m: PkMonster): int =
  ## CowboyMonster.getLootDrop (AbigailGame.cs:306-350).
  if m.boss:
    return -1
  if m.kind == 6 and m.special:
    return -1
  if g.rng.nextDouble() < PkLootChance:
    if m.kind != 0 and g.rng.nextDouble() < 0.1:
      return 1
    if g.rng.nextDouble() < 0.01:
      return 1
    return 0
  if g.rng.nextDouble() < PkCoinChance:
    if g.rng.nextDouble() < 0.15:
      return g.rng.nextInt(6'i32, 8'i32)
    if g.rng.nextDouble() < 0.07:
      return 10
    var n = g.rng.nextInt(2'i32, 10'i32)
    if n == 5 and g.rng.nextDouble() < 0.4:
      n = g.rng.nextInt(2'i32, 10'i32)
    return n
  -1

proc moveMonster*(g: var PrairieKingGame; index: int; dtMs: int) =
  ## CowboyMonster.move (AbigailGame.cs:352-589), including the boss AI.
  var m = g.monsters[index]
  m.movementAnimationTimer -= float64(dtMs)
  if m.movementAnimationTimer <= 0:
    m.movementAnimationTimer = max(100.0, 500.0 - float64(m.speed) * 50.0)
  if m.flashColorTimer > 0:
    m.flashColorTimer -= float64(dtMs)
    g.monsters[index] = m
    return
  if g.monsterConfusionTimer > 0:
    g.monsters[index] = m
    return
  inc m.ticksSinceLastMovement

  if m.boss:
    # Simplified boss AI: hover, then fire at the player. Outlaw stays near
    # home; Dracula drifts around the arena centre.
    m.phaseTimer -= dtMs
    m.shootTimer -= dtMs
    if m.phase < 0 and m.phaseTimer <= 0:
      m.phase = 0
      m.phaseTimer = 5000
    if m.phase >= 0:
      let targetX = if m.kind == -1: m.home.x else: (PkFieldSize div 2) + int(sin(float64(m.phaseCounter) / 30.0) * 120.0)
      let targetY = if m.kind == -1: m.home.y else: (PkFieldSize div 2) + int(cos(float64(m.phaseCounter) / 40.0) * 100.0)
      if m.position.x < targetX: m.position.x = min(targetX, m.position.x + m.speed)
      elif m.position.x > targetX: m.position.x = max(targetX, m.position.x - m.speed)
      if m.position.y < targetY: m.position.y = min(targetY, m.position.y + m.speed)
      elif m.position.y > targetY: m.position.y = max(targetY, m.position.y - m.speed)
      inc m.phaseCounter
      if m.shootTimer <= 0:
        m.shootTimer = (if m.kind == -2: 900 else: 1200)
        let cx = m.position.x + PkTileSize div 2
        let cy = m.position.y + PkTileSize div 2
        let px = int(g.playerX) + PkTileSize div 2
        let py = int(g.playerY) + PkTileSize div 2
        let dx = px - cx
        let dy = py - cy
        let steps = max(1, max(abs(dx), abs(dy)) div 4)
        let mx = (dx div steps).clamp(-6, 6)
        let my = (dy div steps).clamp(-6, 6)
        g.enemyBullets.add PkBullet(position: PkPoint(x: cx, y: cy),
                                   motion: PkPoint(x: mx, y: my), damage: 1)
        if m.kind == -2:
          g.enemyBullets.add PkBullet(position: PkPoint(x: cx, y: cy),
                                     motion: PkPoint(x: mx - 2, y: my - 2), damage: 1)
          g.enemyBullets.add PkBullet(position: PkPoint(x: cx, y: cy),
                                     motion: PkPoint(x: mx + 2, y: my + 2), damage: 1)
    g.monsters[index] = m
    return

  case m.kind
  of 0, 2, 3, 5, 6:
    if m.kind == 6:
      if m.special or m.invisible:
        g.monsters[index] = m
        return
      if m.ticksSinceLastMovement > 20:
        var tries = 0
        while true:
          m.target = PkPoint(x: g.rng.nextInt(2'i32, 14'i32) * PkTileSize,
                             y: g.rng.nextInt(2'i32, 14'i32) * PkTileSize)
          inc tries
          if not g.collidesMap(rect(m.target.x, m.target.y, PkTileSize,
                                    PkTileSize)) or tries >= 5:
            break
    elif m.ticksSinceLastMovement > 20:
      var tries = 0
      while true:
        m.oppositeMotionGuy = not m.oppositeMotionGuy
        m.target = PkPoint(
          x: g.rng.nextInt(int32(m.position.x - PkTileSize * 2),
                           int32(m.position.x + PkTileSize * 2)),
          y: g.rng.nextInt(int32(m.position.y - PkTileSize * 2),
                           int32(m.position.y + PkTileSize * 2)))
        inc tries
        if not g.collidesMap(rect(m.target.x, m.target.y, PkTileSize,
                                  PkTileSize)) or tries >= 5:
          break
    let vecX = if not m.target.eq(PkPoint(x: 0, y: 0)): float64(m.target.x)
               else: g.playerX
    let vecY = if not m.target.eq(PkPoint(x: 0, y: 0)): float64(m.target.y)
               else: g.playerY
    if g.rng.nextDouble() < 0.001:
      m.oppositeMotionGuy = not m.oppositeMotionGuy
    let px = float64(m.position.x)
    let py = float64(m.position.y)
    let sp = float64(m.speed)
    if (m.kind == 6 and not m.oppositeMotionGuy) or
       abs(vecX - px) > abs(vecY - py):
      if vecX + sp < px and (m.movedLastTurn or m.movementDirection != 3):
        m.movementDirection = 3
      elif vecX > px + sp and (m.movedLastTurn or m.movementDirection != 1):
        m.movementDirection = 1
      elif vecY > py + sp and (m.movedLastTurn or m.movementDirection != 2):
        m.movementDirection = 2
      elif vecY + sp < py and (m.movedLastTurn or m.movementDirection != 0):
        m.movementDirection = 0
    elif vecY > py + sp and (m.movedLastTurn or m.movementDirection != 2):
      m.movementDirection = 2
    elif vecY + sp < py and (m.movedLastTurn or m.movementDirection != 0):
      m.movementDirection = 0
    elif vecX + sp < px and (m.movedLastTurn or m.movementDirection != 3):
      m.movementDirection = 3
    elif vecX > px + sp and (m.movedLastTurn or m.movementDirection != 1):
      m.movementDirection = 1
    m.movedLastTurn = false
    var r = m.position
    case m.movementDirection
    of 0: r.y -= m.speed
    of 1: r.x += m.speed
    of 2: r.y += m.speed
    of 3: r.x -= m.speed
    else: discard
    if g.zombieModeTimer > 0:
      r.x = m.position.x - (r.x - m.position.x)
      r.y = m.position.y - (r.y - m.position.y)
    if m.kind == 2:
      var i = g.monsters.len - 1
      while i >= 0:
        if g.monsters[i].kind == 6 and g.monsters[i].special and
           g.monsters[i].position.intersects(r):
          g.monsters.delete(i)
        dec i
    if g.collidesMap(r, forMonster = true) or g.collidesMonster(r, index) or
       g.deathTimer > 0:
      g.monsters[index] = m
      return
    m.ticksSinceLastMovement = 0
    m.position = r
    m.movedLastTurn = true
    if m.position.contains(int(vecX) + PkTileSize div 2,
                           int(vecY) + PkTileSize div 2):
      m.target = PkPoint(x: 0, y: 0)
      case m.kind
      of 0, 3:
        if m.uninterested:
          m.target = PkPoint(x: g.rng.nextInt(2'i32, 14'i32) * PkTileSize,
                             y: g.rng.nextInt(2'i32, 14'i32) * PkTileSize)
          if g.rng.nextBool():
            m.uninterested = false
            m.target = PkPoint(x: 0, y: 0)
      of 6:
        if not m.invisible:
          m.invisible = true
      else:
        discard
  of 1, 4:
    if m.ticksSinceLastMovement > 20:
      var tries = 0
      while true:
        m.oppositeMotionGuy = not m.oppositeMotionGuy
        m.target = PkPoint(
          x: g.rng.nextInt(int32(m.position.x - PkTileSize * 2),
                           int32(m.position.x + PkTileSize * 2)),
          y: g.rng.nextInt(int32(m.position.y - PkTileSize * 2),
                           int32(m.position.y + PkTileSize * 2)))
        inc tries
        if not g.collidesMap(rect(m.target.x, m.target.y, PkTileSize,
                                  PkTileSize)) or tries >= 5:
          break
    let vecX = if not m.target.eq(PkPoint(x: 0, y: 0)): float64(m.target.x)
               else: g.playerX
    let vecY = if not m.target.eq(PkPoint(x: 0, y: 0)): float64(m.target.y)
               else: g.playerY
    let dx = vecX + float64(PkTileSize div 2) - float64(m.position.x)
    let dy = vecY + float64(PkTileSize div 2) - float64(m.position.y)
    let dist = max(0.001, sqrt(dx * dx + dy * dy))
    let towardX = dx / dist * float64(m.speed)
    let towardY = dy / dist * float64(m.speed)
    let accel = if towardX != 0 and towardY != 0: 0.15 else: 0.1
    if towardX > m.accelerationX: m.accelerationX += accel
    if towardX < m.accelerationX: m.accelerationX -= accel
    if towardY > m.accelerationY: m.accelerationY += accel
    if towardY < m.accelerationY: m.accelerationY -= accel
    let nx = m.position.x + int(ceil(m.accelerationX))
    let ny = m.position.y + int(ceil(m.accelerationY))
    if not g.collidesMonster(rect(nx, ny, PkTileSize, PkTileSize), index) and
       g.deathTimer <= 0:
      m.ticksSinceLastMovement = 0
      m.position.x = nx
      m.position.y = ny
      if m.position.contains(int(vecX) + PkTileSize div 2,
                             int(vecY) + PkTileSize div 2):
        m.target = PkPoint(x: 0, y: 0)
  else:
    discard
  g.monsters[index] = m

# --- powerups (AbigailGame.cs:1891-2117) ------------------------------------

proc addGuts*(ev: var MinigameEvents; m: PkMonster) =
  ## addGuts only creates particles in vanilla; the port maps the cues.
  case m.kind
  of 0, 2, 5, 6, 7:
    ev.play("Cowboy_monsterDie")
  of 3:
    ev.play("Cowboy_monsterhit")
  of 1, 4:
    ev.play("Cowboy_monsterhit")
  else:
    discard

proc usePowerup*(g: var PrairieKingGame; which: int; ev: var MinigameEvents) =
  ## AbigailGame.cs:1941-2117, minus the audio-cue objects.
  if g.activePowerups.contains(which):
    g.activePowerups[which] = PkPowerupDuration + 2000
    return
  case which
  of PkPowerupHeart:
    ev.play("Cowboy_Secret")
    g.finished = true          # the ending cutscene is not simulated
  of PkPowerupSkull, PkPowerupLog:
    ev.play("Cowboy_Secret")
    if g.monsters.len > 0:
      g.monsters.setLen(0)
  of 10:
    g.usePowerup(PkPowerupShotgun, ev)
    g.usePowerup(PkPowerupRapidFire, ev)
    g.usePowerup(PkPowerupSpeed, ev)
    for k in g.activePowerups.keys.toSeq:
      g.activePowerups[k] = g.activePowerups[k] * 2
  of PkPowerupZombie:
    ev.play("Cowboy_undead")
    g.motionPause = 1800
    g.zombieModeTimer = 10000
  of PkPowerupTeleport:
    var pos = PkPoint(x: 0, y: 0)
    var tries = 0
    while (abs(float64(pos.x) - g.playerX) < 8 or
           abs(float64(pos.y) - g.playerY) < 8 or
           g.collidesMap(rect(pos.x, pos.y, PkTileSize, PkTileSize)) or
           g.collidesMonster(rect(pos.x, pos.y, PkTileSize, PkTileSize))) and
          tries < 10:
      pos = PkPoint(x: g.rng.nextInt(PkTileSize, 16 * PkTileSize - PkTileSize),
                    y: g.rng.nextInt(PkTileSize, 16 * PkTileSize - PkTileSize))
      inc tries
    if tries < 10:
      g.playerX = float64(pos.x)
      g.playerY = float64(pos.y)
      g.monsterConfusionTimer = 4000
      g.playerInvincibleTimer = 4000
      ev.play("cowboy_powerup")
  of PkPowerupLife:
    inc g.lives
    ev.play("cowboy_powerup")
  of PkPowerupNuke:
    ev.play("cowboy_explosion")
    if not g.shootoutLevel:
      g.monsters.setLen(0)
    else:
      for i in 0 ..< g.monsters.len:
        discard takeDamage(g.monsters[i], 30)
        g.bullets.add PkBullet(position: g.monsters[i].position.center,
                              motion: PkPoint(x: 0, y: 8), damage: 1)
  of PkPowerupSpread, PkPowerupRapidFire, PkPowerupShotgun:
    g.shotTimer = 0
    ev.play("cowboy_gunload")
    g.activePowerups[which] = PkPowerupDuration + 2000
  of PkCoin1:
    inc g.coins
    ev.play("Pickup_Coin15")
  of PkCoin5:
    g.coins += 5
    ev.play("Pickup_Coin15")
  else:
    g.activePowerups[which] = PkPowerupDuration
    ev.play("cowboy_powerup")
  if g.whichRound > 0 and g.activePowerups.contains(which):
    g.activePowerups[which] = g.activePowerups[which] div 2

proc getPowerUp*(g: var PrairieKingGame; which: int; pos: PkPoint;
                 ev: var MinigameEvents): bool =
  ## AbigailGame.cs:1898-1938. Returns true when the pickup is consumed.
  case which
  of PkPowerupHeart, PkPowerupSkull, PkPowerupLog:
    g.usePowerup(which, ev)
  of PkCoin1:
    inc g.coins
    ev.play("Pickup_Coin15")
  of PkCoin5:
    g.coins += 5
    ev.play("Pickup_Coin15")
  of PkPowerupLife:
    inc g.lives
    ev.play("cowboy_powerup")
  else:
    if not g.hasHeldItem:
      g.heldItem = PkPowerup(which: which, position: pos, duration: 9999)
      g.hasHeldItem = true
      ev.play("cowboy_powerup")
    else:
      let old = g.heldItem
      g.heldItem = PkPowerup(which: which, position: pos, duration: 9999)
      g.powerups.add PkPowerup(which: old.which, position: pos,
                              duration: old.duration)
      ev.play("cowboy_powerup")
      return true
  true

# --- bullets (AbigailGame.cs:2153-2284 and 4157-4258) ----------------------

proc spawnBullets*(g: var PrairieKingGame; directions: openArray[int]) =
  ## AbigailGame.cs:4157-4258.
  var position = PkPoint(x: int(g.playerX) + 24, y: int(g.playerY) + 24 - 6)
  let num = int(getMovementSpeed(8.0, 2))
  if directions.len == 1:
    let d = directions[0]
    case d
    of 0: position.y -= 22
    of 1:
      position.x += 16
      position.y -= 6
    of 2: position.y += 10
    of 3:
      position.x -= 16
      position.y -= 6
    else: discard
    g.bullets.add PkBullet(position: position,
      motion: PkPoint(x: [0, 8, 0, -8][d], y: [-8, 0, 8, 0][d]),
      damage: g.bulletDamage)
    if g.activePowerups.contains(PkPowerupShotgun) or g.spreadPistol:
      case d
      of 0:
        g.bullets.add PkBullet(position: position, motion: PkPoint(x: -2, y: -8), damage: g.bulletDamage)
        g.bullets.add PkBullet(position: position, motion: PkPoint(x: 2, y: -8), damage: g.bulletDamage)
      of 1:
        g.bullets.add PkBullet(position: position, motion: PkPoint(x: 8, y: -2), damage: g.bulletDamage)
        g.bullets.add PkBullet(position: position, motion: PkPoint(x: 8, y: 2), damage: g.bulletDamage)
      of 2:
        g.bullets.add PkBullet(position: position, motion: PkPoint(x: -2, y: 8), damage: g.bulletDamage)
        g.bullets.add PkBullet(position: position, motion: PkPoint(x: 2, y: 8), damage: g.bulletDamage)
      of 3:
        g.bullets.add PkBullet(position: position, motion: PkPoint(x: -8, y: -2), damage: g.bulletDamage)
        g.bullets.add PkBullet(position: position, motion: PkPoint(x: -8, y: 2), damage: g.bulletDamage)
      else: discard
  elif directions.contains(0) and directions.contains(1):
    position.x += PkTileSize div 2
    position.y -= PkTileSize div 2
    g.bullets.add PkBullet(position: position, motion: PkPoint(x: num, y: -num), damage: g.bulletDamage)
    if g.activePowerups.contains(PkPowerupShotgun) or g.spreadPistol:
      g.bullets.add PkBullet(position: position, motion: PkPoint(x: num - 2, y: -num - 2), damage: g.bulletDamage)
      g.bullets.add PkBullet(position: position, motion: PkPoint(x: num + 2, y: -num + 2), damage: g.bulletDamage)
  elif directions.contains(0) and directions.contains(3):
    position.x -= PkTileSize div 2
    position.y -= PkTileSize div 2
    g.bullets.add PkBullet(position: position, motion: PkPoint(x: -num, y: -num), damage: g.bulletDamage)
    if g.activePowerups.contains(PkPowerupShotgun) or g.spreadPistol:
      g.bullets.add PkBullet(position: position, motion: PkPoint(x: -num - 2, y: -num + 2), damage: g.bulletDamage)
      g.bullets.add PkBullet(position: position, motion: PkPoint(x: -num + 2, y: -num + 2), damage: g.bulletDamage)
  elif directions.contains(2) and directions.contains(1):
    position.x += PkTileSize div 2
    position.y += PkTileSize div 4
    g.bullets.add PkBullet(position: position, motion: PkPoint(x: num, y: num), damage: g.bulletDamage)
    if g.activePowerups.contains(PkPowerupShotgun) or g.spreadPistol:
      g.bullets.add PkBullet(position: position, motion: PkPoint(x: num + 2, y: num - 2), damage: g.bulletDamage)
      g.bullets.add PkBullet(position: position, motion: PkPoint(x: num - 2, y: num + 2), damage: g.bulletDamage)
  elif directions.contains(2) and directions.contains(3):
    position.x -= PkTileSize div 2
    position.y += PkTileSize div 4
    g.bullets.add PkBullet(position: position, motion: PkPoint(x: -num, y: num), damage: g.bulletDamage)
    if g.activePowerups.contains(PkPowerupShotgun) or g.spreadPistol:
      g.bullets.add PkBullet(position: position, motion: PkPoint(x: -num + 2, y: num + 2), damage: g.bulletDamage)
      g.bullets.add PkBullet(position: position, motion: PkPoint(x: -num - 2, y: num + 2), damage: g.bulletDamage)

proc updateBullets*(g: var PrairieKingGame; ev: var MinigameEvents) =
  ## AbigailGame.cs:2153-2284.
  var i = g.bullets.len - 1
  while i >= 0:
    var b = g.bullets[i]
    b.position.x += b.motion.x
    b.position.y += b.motion.y
    var remove = false
    if b.position.x <= 0 or b.position.y <= 0 or
       b.position.x >= PkFieldSize or b.position.y >= PkFieldSize:
      remove = true
    elif g.tileAt(b.position.x, b.position.y) == 7:
      remove = true
    else:
      var j = g.monsters.len - 1
      while j >= 0:
        if g.monsters[j].position.intersects(
             rect(b.position.x, b.position.y, 12, 12)):
          let before = g.monsters[j].health
          if takeDamage(g.monsters[j], b.damage):
            let after = g.monsters[j].health
            b.damage -= before - after
            if b.damage <= 0:
              remove = true
            addGuts(ev, g.monsters[j])
            inc g.kills
            var loot = g.getLootDrop(g.monsters[j])
            if g.whichRound == 1 and g.rng.nextBool():
              loot = -1
            if g.whichRound > 0 and loot in {5, 8} and g.rng.nextDouble() < 0.4:
              loot = -1
            if loot != -1 and g.whichWave != 12:
              g.powerups.add PkPowerup(which: loot,
                position: PkPoint(x: g.monsters[j].position.x,
                                  y: g.monsters[j].position.y),
                duration: PkLootDuration)
            g.monsters.delete(j)
            ev.play("Cowboy_monsterDie")
          else:
            let after = g.monsters[j].health
            b.damage -= before - after
            ev.play("Cowboy_monsterhit")
            if b.damage <= 0:
              remove = true
          break
        dec j
    if remove:
      g.bullets.delete(i)
    else:
      g.bullets[i] = b
    dec i

  i = g.enemyBullets.len - 1
  while i >= 0:
    let b = g.enemyBullets[i]
    g.enemyBullets[i].position.x += b.motion.x
    g.enemyBullets[i].position.y += b.motion.y
    let nb = g.enemyBullets[i]
    var remove = false
    if nb.position.x <= 0 or nb.position.y <= 0 or
       nb.position.x >= 762 or nb.position.y >= 762:
      remove = true
    elif g.tileAt(nb.position.x + 6, nb.position.y + 6) == 7:
      remove = true
    elif g.playerInvincibleTimer <= 0 and g.deathTimer <= 0 and
         g.playerBox.intersects(rect(nb.position.x, nb.position.y, 15, 15)):
      g.playerDie(ev)
      return
    if remove:
      g.enemyBullets.delete(i)
    dec i

proc playerDie*(g: var PrairieKingGame; ev: var MinigameEvents) =
  ## AbigailGame.cs:2285-2350.
  g.enemyBullets.setLen(0)
  if not g.shootoutLevel:
    g.powerups.setLen(0)
    g.monsters.setLen(0)
  g.died = true
  g.activePowerups.clear()
  g.deathTimer = 3000
  g.waveTimer = min(PkWaveDuration, g.waveTimer + 10000)
  g.betweenWaveTimer = 4000
  dec g.lives
  g.playerInvincibleTimer = 5000
  if g.shootoutLevel:
    g.playerX = float64(8 * PkTileSize)
    g.playerY = float64(3 * PkTileSize)
    ev.play("Cowboy_monsterDie")
  else:
    g.playerX = float64(8 * PkTileSize - PkTileSize)
    g.playerY = float64(8 * PkTileSize)
    ev.play("cowboy_dead")
  g.playerBox = rect(int(g.playerX) + PkTileSize div 4,
                     int(g.playerY) + PkTileSize div 4,
                     PkTileSize div 2, PkTileSize div 2)
  if g.lives < 0:
    g.deathTimer *= 3
    g.hasSavedProgress = false
  else:
    g.savedProgress = g.captureProgress()
    g.hasSavedProgress = true

# --- progress ---------------------------------------------------------------

proc defaultMonsterChances(): array[7, PkVec2] =
  ## AbigailGame.cs:1570-1580.
  result[0] = PkVec2(x: 0.014, y: 0.4)
  for i in 1 .. 6:
    result[i] = PkVec2(x: 0.0, y: 0.0)

proc captureProgress*(g: PrairieKingGame): PkProgress =
  ## The fields SaveGame writes (AbigailGame.cs:1714-1748).
  result.bulletDamage = g.bulletDamage
  result.fireSpeedLevel = g.fireSpeedLevel
  result.ammoLevel = g.ammoLevel
  result.spreadPistol = g.spreadPistol
  result.runSpeedLevel = g.runSpeedLevel
  result.lives = g.lives
  result.coins = g.coins
  result.score = g.score
  result.died = g.died
  result.whichRound = g.whichRound
  result.whichWave = g.whichWave
  result.heldItem = if g.hasHeldItem: g.heldItem.which else: -100
  result.world = g.world
  result.waveTimer = g.waveTimer
  result.monsterChances = g.monsterChances

proc applyProgress*(g: var PrairieKingGame; p: PkProgress): bool =
  ## LoadGame (AbigailGame.cs:1677-1713). Returns false when there is no progress.
  g.bulletDamage = p.bulletDamage
  g.fireSpeedLevel = p.fireSpeedLevel
  g.ammoLevel = p.ammoLevel
  g.spreadPistol = p.spreadPistol
  g.runSpeedLevel = p.runSpeedLevel
  g.lives = p.lives
  g.coins = p.coins
  g.score = p.score
  g.died = p.died
  g.whichRound = p.whichRound
  g.whichWave = p.whichWave
  g.waveTimer = p.waveTimer
  g.world = p.world
  g.monsterChances = p.monsterChances
  if p.heldItem != -100:
    g.heldItem = PkPowerup(which: p.heldItem, position: PkPoint(x: 0, y: 0),
                           duration: 9999)
    g.hasHeldItem = true
  true

# --- session lifecycle ------------------------------------------------------

proc resetGame*(g: var PrairieKingGame) =
  ## AbigailGame.cs:1784-1890 (minus the audio and co-op player).
  g.died = false
  g.enemyBullets.setLen(0)
  g.monsters.setLen(0)
  g.powerups.setLen(0)
  g.hasHeldItem = false
  g.activePowerups.clear()
  g.monsterConfusionTimer = 0
  g.newMapPosition = 16 * PkTileSize
  g.scrollingMap = false
  g.waitingForPlayerToMoveDownAMap = false
  g.waveTimer = PkWaveDuration
  g.whichWave = 0
  g.zombieModeTimer = 0
  g.bulletDamage = 1
  g.deathTimer = 0
  g.shootoutLevel = false
  g.betweenWaveTimer = PkBetweenWaveDuration
  g.playerMovementDirections.setLen(0)
  g.playerShootingDirections.setLen(0)
  g.facing = 2
  g.gameOver = false
  g.playerInvincibleTimer = 0
  g.onStartMenu = true
  g.startTimer = 0
  g.world = 0
  g.whichRound = 0
  g.lives = 3
  g.coins = 0
  g.score = 0
  g.map = g.baseMap()
  g.playerX = 384
  g.playerY = 384
  g.playerBox = rect(384 + PkTileSize div 4, 384 + PkTileSize div 4,
                     PkTileSize div 2, PkTileSize div 2)
  for i in 0 .. 3:
    g.spawnQueue[i].setLen(0)
  g.screenFlash = 0
  g.gameOverOption = 0
  g.gamerestartTimer = 0
  g.finished = false

proc initPrairieKing*(rng: CompatRandom): PrairieKingGame =
  ## AbigailGame() constructor (:1749-1776).
  result.rng = rng
  result.monsterChances = defaultMonsterChances()
  result.shootingDelay = PkShootingDelay
  result.resetGame()
  result.playerFootstepSoundTimer = 200
  result.highScore = 0

proc applyLevelSpecificStates*(g: var PrairieKingGame) =
  ## AbigailGame.cs:3646-3674.
  if g.whichWave == 12:
    g.shootoutLevel = true
    g.monsters.add g.initBoss(-2, PkPoint(x: 8 * PkTileSize, y: 8 * PkTileSize), 350)
  elif g.whichWave > 0 and g.whichWave mod 4 == 0:
    g.shootoutLevel = true
    g.monsters.add g.initBoss(-1, PkPoint(x: 8 * PkTileSize, y: 13 * PkTileSize),
                             if g.world == 0: 50 else: 100)

proc applyNewGamePlus*(g: var PrairieKingGame) =
  ## AbigailGame.cs:1778-1782.
  g.monsterChances[0] = PkVec2(x: 0.014 + float64(g.whichRound) * 0.005,
                              y: 0.41 + float64(g.whichRound) * 0.05)
  g.monsterChances[4] = PkVec2(x: 0.002, y: 0.1)

proc restartRun*(g: var PrairieKingGame) =
  ## `new AbigailGame()` after a death: reset then load the saved progress
  ## (:2718-2735, :1749-1776).
  let saved = g.savedProgress
  let had = g.hasSavedProgress
  let hi = g.highScore
  g.resetGame()
  g.highScore = hi
  if had:
    discard g.applyProgress(saved)
    g.map = g.getMap(g.whichWave)
    # LoadGame calls ApplyLevelSpecificStates after loading (AbigailGame.cs:
    # 1703-1710): boss waves must respawn their boss and set shootoutLevel.
    g.applyLevelSpecificStates()
    if g.shootoutLevel:
      g.playerX = float64(8 * PkTileSize)
      g.playerY = float64(3 * PkTileSize)
  g.onStartMenu = false

# --- the frame update -------------------------------------------------------

proc processInputs*(g: var PrairieKingGame; input: MinigameInput;
                    ev: var MinigameEvents) =
  ## _ProcessInputs (AbigailGame.cs:3495-3644), shrunken to the pad.
  if input.up or input.heldUp:
    g.addPlayerMovementDirection(0)
  else:
    g.playerMovementDirections.removeDir(0)
  if input.down or input.heldDown:
    g.addPlayerMovementDirection(2)
  else:
    g.playerMovementDirections.removeDir(2)
  if input.left or input.heldLeft:
    g.addPlayerMovementDirection(3)
  else:
    g.playerMovementDirections.removeDir(3)
  if input.right or input.heldRight:
    g.addPlayerMovementDirection(1)
  else:
    g.playerMovementDirections.removeDir(1)

  # One stick adaptation: CROSS held shoots in the held (or facing) direction.
  g.playerShootingDirections.setLen(0)
  if input.confirmHeld or input.confirm:
    if input.heldUp or input.up: g.addPlayerShootingDirection(0)
    if input.heldDown or input.down: g.addPlayerShootingDirection(2)
    if input.heldLeft or input.left: g.addPlayerShootingDirection(3)
    if input.heldRight or input.right: g.addPlayerShootingDirection(1)
    if g.playerShootingDirections.len == 0:
      g.addPlayerShootingDirection(g.facing)
  if g.playerMovementDirections.len > 0:
    g.facing = g.playerMovementDirections[^1]

  if input.secondary and not g.gameOver and g.hasHeldItem and
     g.deathTimer <= 0 and g.zombieModeTimer <= 0:
    let which = g.heldItem.which
    g.hasHeldItem = false
    g.usePowerup(which, ev)
  if input.cancel and not g.gameOver:
    g.quit = true

proc tickPrairieKing*(g: var PrairieKingGame; dtMs: int;
                      input: MinigameInput; ev: var MinigameEvents) =
  if g.finished:
    ev.finished = true
    return
  if g.onStartMenu:
    if g.startTimer > 0:
      g.startTimer -= dtMs
      if g.startTimer <= 0:
        g.shotTimer = 100
        g.onStartMenu = false
    else:
      ev.play("Pickup_Coin15")
      g.startTimer = 1500
    return

  g.processInputs(input, ev)
  if g.quit:
    ev.finished = true
    return

  if g.gamerestartTimer > 0:
    g.gamerestartTimer -= dtMs
    if g.gamerestartTimer <= 0:
      g.restartRun()
      return

  if g.gameOver:
    if input.up or input.left:
      g.gameOverOption = max(0, g.gameOverOption - 1)
    elif input.down or input.right:
      g.gameOverOption = min(1, g.gameOverOption + 1)
    if input.confirm:
      if g.gameOverOption == PkOptionQuit:
        ev.finished = true
      else:
        g.gamerestartTimer = 1500
        g.gameOver = false
        g.gameOverOption = 0
        ev.play("Pickup_Coin15")
    return

  if g.motionPause > 0:
    g.motionPause -= dtMs
  elif g.monsterConfusionTimer > 0:
    g.monsterConfusionTimer -= dtMs
  if g.zombieModeTimer > 0:
    g.zombieModeTimer -= dtMs
  if g.screenFlash > 0:
    g.screenFlash -= dtMs
  if g.playerInvincibleTimer > 0:
    g.playerInvincibleTimer -= dtMs

  if g.scrollingMap:
    g.newMapPosition -= PkTileSize div 8
    g.playerY -= float64(PkTileSize div 8)
    g.playerY += 3
    g.playerBox = rect(int(g.playerX) + PkTileSize div 4,
                       int(g.playerY) + PkTileSize div 4,
                       PkTileSize div 2, PkTileSize div 2)
    g.playerMotionAnimationTimer += float64(dtMs)
    g.playerMotionAnimationTimer = (g.playerMotionAnimationTimer mod 400.0)
    if g.newMapPosition <= 0:
      g.scrollingMap = false
      g.map = g.nextMap
      g.newMapPosition = 16 * PkTileSize
      g.betweenWaveTimer = PkBetweenWaveDuration
      g.waitingForPlayerToMoveDownAMap = false
      g.applyLevelSpecificStates()

  # Powerup pickup timers and active effects.
  if g.motionPause <= 0:
    var p = g.powerups.len - 1
    while p >= 0:
      g.powerups[p].duration -= dtMs
      if g.powerups[p].duration <= 0:
        g.powerups.delete(p)
      dec p
    var keys = g.activePowerups.keys.toSeq
    for k in keys:
      g.activePowerups[k] = g.activePowerups[k] - dtMs
      if g.activePowerups[k] <= 0:
        g.activePowerups.del(k)

    # Player movement (AbigailGame.cs:2956-3010).
    if g.deathTimer <= 0 and g.playerMovementDirections.len > 0 and
       not g.scrollingMap:
      var count = g.playerMovementDirections.len
      if count >= 2 and g.playerMovementDirections[^1] ==
         (g.playerMovementDirections[^2] + 2) mod 4:
        count = 1
      var speed = getMovementSpeed(PkPlayerSpeed, count)
      if g.activePowerups.contains(PkPowerupSpeed):
        speed *= 1.5
      if g.zombieModeTimer > 0:
        speed *= 1.5
      for _ in 0 ..< g.runSpeedLevel:
        speed *= 1.25
      let first = max(0, g.playerMovementDirections.len - 2)
      for d in first ..< g.playerMovementDirections.len:
        if d == 0 and g.playerMovementDirections.len >= 2 and
           g.playerMovementDirections[^1] ==
           (g.playerMovementDirections[^2] + 2) mod 4:
          continue
        var nx = g.playerX
        var ny = g.playerY
        case g.playerMovementDirections[d]
        of 0: ny -= speed
        of 3: nx -= speed
        of 2: ny += speed
        of 1: nx += speed
        else: discard
        let r = rect(int(nx) + PkTileSize div 4,
                     int(ny) + PkTileSize div 4,
                     PkTileSize div 2, PkTileSize div 2)
        if not g.collidesMap(r):
          g.playerX = nx
          g.playerY = ny
      g.playerBox = rect(int(g.playerX) + PkTileSize div 4,
                         int(g.playerY) + PkTileSize div 4,
                         PkTileSize div 2, PkTileSize div 2)
      g.playerMotionAnimationTimer += float64(dtMs)
      g.playerMotionAnimationTimer = (g.playerMotionAnimationTimer mod 400.0)
      g.playerFootstepSoundTimer -= float64(dtMs)
      if g.playerFootstepSoundTimer <= 0:
        ev.play("Cowboy_Footstep")
        g.playerFootstepSoundTimer = 200

      # Pick up powerups.
      p = g.powerups.len - 1
      while p >= 0:
        let pw = g.powerups[p]
        if g.playerBox.intersects(rect(pw.position.x, pw.position.y,
                                       PkTileSize, PkTileSize)):
          if g.hasHeldItem:
            g.usePowerup(pw.which, ev)
            g.powerups.delete(p)
          elif g.getPowerUp(pw.which, pw.position, ev):
            g.powerups.delete(p)
        dec p

      if g.waitingForPlayerToMoveDownAMap and
         g.playerBox.y + g.playerBox.h >= 16 * PkTileSize - PkTileSize div 2:
        g.savedProgress = g.captureProgress()
        g.hasSavedProgress = true
        g.scrollingMap = true
        g.nextMap = g.getMap(g.whichWave)
        g.newMapPosition = 16 * PkTileSize
        g.powerups.setLen(0)

    g.cactusDanceTimer += float64(dtMs)
    g.cactusDanceTimer = (g.cactusDanceTimer mod 1600.0)
    if g.shotTimer > 0:
      g.shotTimer -= dtMs

    # Shooting (AbigailGame.cs:3122-3165).
    if g.deathTimer <= 0 and g.playerShootingDirections.len > 0 and
       g.shotTimer <= 0:
      if g.activePowerups.contains(PkPowerupSpread):
        for d in 0 .. 3:
          g.spawnBullets([d])
        g.spawnBullets([0, 1])
        g.spawnBullets([1, 2])
        g.spawnBullets([2, 3])
        g.spawnBullets([3, 0])
      elif g.playerShootingDirections.len == 1 or
           g.playerShootingDirections[^1] ==
           (g.playerShootingDirections[^2] + 2) mod 4:
        let d = if g.playerShootingDirections.len == 2 and
                    g.playerShootingDirections[^1] ==
                    (g.playerShootingDirections[^2] + 2) mod 4:
                  g.playerShootingDirections[1]
                else:
                  g.playerShootingDirections[0]
        g.spawnBullets([d])
      else:
        g.spawnBullets(g.playerShootingDirections)
      ev.play("Cowboy_gunshot")
      g.shotTimer = g.shootingDelay
      if g.activePowerups.contains(PkPowerupRapidFire):
        g.shotTimer = g.shotTimer div 4
      for _ in 0 ..< g.fireSpeedLevel:
        g.shotTimer = g.shotTimer * 3 div 4
      if g.activePowerups.contains(PkPowerupShotgun):
        g.shotTimer = g.shotTimer * 3 div 2
      g.shotTimer = max(g.shotTimer, 20)

    g.updateBullets(ev)

    if g.deathTimer > 0:
      g.deathTimer -= dtMs
      if g.deathTimer <= 0 and g.lives < 0:
        g.gameOver = true
        g.died = false
        ev.play("Cowboy_monsterDie")

    # Between-wave countdown.
    if g.betweenWaveTimer > 0 and g.monsters.len == 0 and
       g.spawnQueueEmpty() and not g.waitingForPlayerToMoveDownAMap:
      g.betweenWaveTimer -= dtMs
    elif g.deathTimer <= 0 and not g.waitingForPlayerToMoveDownAMap and
         not g.shootoutLevel:
      if g.waveTimer > 0:
        g.waveTimer -= dtMs
        var kind = 0
        for chance in g.monsterChances:
          if g.rng.nextDouble() < chance.x * (if g.monsters.len != 0: 1.0 else: 2.0):
            var n = 1
            while g.rng.nextDouble() < chance.y and n < 15:
              inc n
            let lane = if g.whichWave == 11: g.rng.nextInt(1'i32, 3'i32) * 2 - 1
                       else: g.rng.nextInt(4'i32)
            g.spawnQueue[lane].add PkPoint(x: kind, y: n)
          inc kind

      g.spawnQueuedMonsters()
      if g.waveTimer <= 0 and g.monsters.len == 0 and g.spawnQueueEmpty():
        g.waveTimer = PkWaveDuration
        g.betweenWaveTimer = 3333
        inc g.whichWave
        g.growMonsterChances()
        if g.whichWave > 0 and g.whichWave mod 2 == 0:
          # Shopping wave: the shop itself is simplified away (see header).
          g.waitingForPlayerToMoveDownAMap = true
        elif g.whichWave > 0:
          g.waitingForPlayerToMoveDownAMap = true
          g.map[8][15] = 3
          g.map[7][15] = 3
          g.map[9][15] = 3

    # Monsters move and can hit the player.
    var i = g.monsters.len - 1
    while i >= 0:
      g.moveMonster(i, dtMs)
      if i < g.monsters.len and g.monsters[i].position.intersects(g.playerBox) and
         g.playerInvincibleTimer <= 0:
        if g.zombieModeTimer <= 0:
          g.playerDie(ev)
          break
        elif g.monsters[i].kind != -2:
          g.monsters.delete(i)
          ev.play("Cowboy_monsterDie")
      dec i

proc spawnQueueEmpty*(g: PrairieKingGame): bool =
  ## AbigailGame.cs:4259-4269.
  for i in 0 .. 3:
    if g.spawnQueue[i].len > 0:
      return false
  true

proc spawnQueuedMonsters*(g: var PrairieKingGame) =
  ## The spawn block of tick (AbigailGame.cs:3258-3389), simplified to the
  ## edge spawns the pure layer needs.
  for lane in 0 .. 3:
    if g.spawnQueue[lane].len == 0:
      continue
    let entry = g.spawnQueue[lane][0]
    var spawnPos = PkPoint(x: 0, y: 0)
    var ok = false
    if entry.x in {1, 4}:
      let bx = g.rng.nextInt(1'i32, 14'i32) * PkTileSize
      let by = g.rng.nextInt(1'i32, 14'i32) * PkTileSize
      spawnPos = PkPoint(x: bx, y: by)
      ok = not g.collidesMonster(rect(bx, by, PkTileSize, PkTileSize))
    else:
      for attempt in 0 ..< 3:
        case lane
        of 0:
          let tx = g.rng.nextInt(7'i32, 10'i32)
          spawnPos = PkPoint(x: tx * PkTileSize, y: 0)
        of 1:
          let ty = g.rng.nextInt(7'i32, 10'i32)
          spawnPos = PkPoint(x: 15 * PkTileSize, y: ty * PkTileSize)
        of 2:
          let tx = g.rng.nextInt(7'i32, 10'i32)
          spawnPos = PkPoint(x: tx * PkTileSize, y: 15 * PkTileSize)
        else:
          let ty = g.rng.nextInt(7'i32, 10'i32)
          spawnPos = PkPoint(x: 0, y: ty * PkTileSize)
        discard attempt
        if g.rng.nextBool() and
           not g.collidesMonster(rect(spawnPos.x, spawnPos.y,
                                      PkTileSize, PkTileSize)):
          ok = true
          break
    if ok:
      var m = g.initMonster(entry.x, spawnPos)
      if g.whichRound > 0:
        m.health += g.whichRound * 2
      g.monsters.add m
      g.spawnQueue[lane][0] = PkPoint(x: entry.x, y: entry.y - 1)
      if g.spawnQueue[lane][0].y <= 0:
        g.spawnQueue[lane].delete(0)

proc growMonsterChances*(g: var PrairieKingGame) =
  ## The per-wave monsterChances mutations (AbigailGame.cs:3418-3512).
  case g.whichWave
  of 1, 2, 3:
    g.monsterChances[0].x += 0.001
    g.monsterChances[0].y += 0.02
    if g.whichWave > 1:
      g.monsterChances[2].x += 0.001
      g.monsterChances[2].y += 0.01
    g.monsterChances[6].x += 0.001
    g.monsterChances[6].y += 0.01
    if g.whichRound > 0:
      g.monsterChances[4] = PkVec2(x: 0.002, y: 0.1)
  of 4, 5, 6, 7:
    if g.monsterChances[5].x == 0 and g.monsterChances[5].y == 0:
      g.monsterChances[5] = PkVec2(x: 0.01, y: 0.15)
      if g.whichRound > 0:
        g.monsterChances[5] = PkVec2(x: 0.01 + float64(g.whichRound) * 0.004,
                                     y: 0.15 + float64(g.whichRound) * 0.04)
    g.monsterChances[0] = PkVec2(x: 0, y: 0)
    g.monsterChances[6] = PkVec2(x: 0, y: 0)
    g.monsterChances[2].x += 0.002
    g.monsterChances[2].y += 0.02
    g.monsterChances[5].x += 0.001
    g.monsterChances[5].y += 0.02
    g.monsterChances[1].x += 0.0018
    g.monsterChances[1].y += 0.08
    if g.whichRound > 0:
      g.monsterChances[4] = PkVec2(x: 0.001, y: 0.1)
  of 8, 9, 10, 11:
    g.monsterChances[5] = PkVec2(x: 0, y: 0)
    g.monsterChances[1] = PkVec2(x: 0, y: 0)
    g.monsterChances[2] = PkVec2(x: 0, y: 0)
    if g.monsterChances[3].x == 0 and g.monsterChances[3].y == 0:
      g.monsterChances[3] = PkVec2(x: 0.012, y: 0.4)
      if g.whichRound > 0:
        g.monsterChances[3] = PkVec2(x: 0.012 + float64(g.whichRound) * 0.005,
                                     y: 0.4 + float64(g.whichRound) * 0.075)
    if g.monsterChances[4].x == 0 and g.monsterChances[4].y == 0:
      g.monsterChances[4] = PkVec2(x: 0.003, y: 0.1)
    g.monsterChances[3].x += 0.002
    g.monsterChances[3].y += 0.05
    g.monsterChances[4].x += 0.0015
    g.monsterChances[4].y += 0.04
    if g.whichWave == 11:
      g.monsterChances[4].x += 0.01
      g.monsterChances[4].y += 0.04
      g.monsterChances[3].x -= 0.01
      g.monsterChances[3].y += 0.04
  else:
    discard
  if g.whichRound > 0:
    for i in 0 ..< g.monsterChances.len:
      g.monsterChances[i].x *= 1.1
      g.monsterChances[i].y *= 1.1
