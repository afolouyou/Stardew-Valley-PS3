## Wave 9 lane PRAIRIEKING: Journey of the Prairie King (AbigailGame.cs) rules.
##
## Every check exercises the pure layer only (no renderer, no assets). The
## anchors live in sim/minigames/prairieking.nim.

import std/[tables, unittest]
import stardew_ps3/sim/rng
import stardew_ps3/sim/minigames
import stardew_ps3/sim/minigames/prairieking

proc readyGame(seed: int32 = 1): PrairieKingGame =
  ## A game past the attract screen, so tick does the real update.
  result = initPrairieKing(initCompatRandom(seed))
  result.onStartMenu = false
  result.shotTimer = 0

proc held(up = false, down = false, left = false, right = false;
          confirmHeld = false, confirm = false, cancel = false,
          secondary = false): MinigameInput =
  MinigameInput(up: up, down: down, left: left, right: right,
                confirm: confirm, cancel: cancel, secondary: secondary,
                confirmHeld: confirmHeld,
                heldUp: up, heldDown: down, heldLeft: left, heldRight: right)

suite "wave9 prairiek: map and collision":
  test "map legend passability matches AbigailGame.cs:4271-4287":
    check not isMapTilePassable(0)
    check not isMapTilePassable(1)
    check isMapTilePassable(2)
    check isMapTilePassable(4)
    for t in 5 .. 9:
      check not isMapTilePassable(t)
    check isMapTilePassable(10)
    check not isMapTilePassableForMonsters(5)
    check isMapTilePassableForMonsters(6)
    check not isMapTilePassableForMonsters(7)

  test "getMap(1) adds the four rock corners (:3832-3870)":
    var g = initPrairieKing(initCompatRandom(7))
    let m = g.getMap(1)
    check m[4][4] == 7
    check m[4][5] == 7
    check m[5][4] == 7
    check m[12][12] == 7

  test "getMap(12) draws the shootout arena border":
    var g = initPrairieKing(initCompatRandom(7))
    let m = g.getMap(12)
    for x in 1 .. 14:
      check m[x][1] == 10
      check m[1][x] == 10
    check m[8][2] == 2

  test "getMap is deterministic for the same seed":
    var a = initPrairieKing(initCompatRandom(42))
    var b = initPrairieKing(initCompatRandom(42))
    check a.getMap(4) == b.getMap(4)

  test "out-of-bounds counts as a collision":
    var g = initPrairieKing(initCompatRandom(1))
    check g.collidesMap(rect(-4, 100, 24, 24))
    check g.collidesMap(rect(100, 100, 24, 24)) == false

suite "wave9 prairiek: movement and shooting":
  test "getMovementSpeed matches AbigailGame.cs:1884-1892":
    check getMovementSpeed(3.0, 1) == 3.0
    check getMovementSpeed(3.0, 2) == 2.0
    check getMovementSpeed(8.0, 2) == 5.0

  test "held direction moves the player":
    var g = readyGame()
    let x0 = g.playerX
    var ev: MinigameEvents
    g.tickPrairieKing(16, held(right = true), ev)
    check g.playerX > x0

  test "CROSS held shoots in the held direction":
    var g = readyGame()
    g.shotTimer = 0
    var ev: MinigameEvents
    g.tickPrairieKing(16, held(up = true, confirmHeld = true), ev)
    check g.bullets.len > 0
    var found = false
    for b in g.bullets:
      if b.motion.x == 0 and b.motion.y == -8:
        found = true
    check found
    check g.shotTimer > 0

  test "spawnBullets uses the direction table (:117-152)":
    var g = readyGame()
    g.spawnBullets([2])
    check g.bullets[^1].motion.x == 0
    check g.bullets[^1].motion.y == 8
    g.bullets.setLen(0)
    g.spawnBullets([3])
    check g.bullets[^1].motion.x == -8
    check g.bullets[^1].motion.y == 0

  test "diagonal shot moves the bullet on both axes":
    var g = readyGame()
    g.spawnBullets([0, 1])
    check g.bullets[^1].motion.x > 0
    check g.bullets[^1].motion.y < 0

suite "wave9 prairiek: monsters and bullets":
  test "monster constructors match the vanilla stats (:208-270)":
    var g = initPrairieKing(initCompatRandom(3))
    check g.initMonster(0, PkPoint(x: 96, y: 96)).health == 1
    check g.initMonster(2, PkPoint(x: 96, y: 96)).health == 3
    check g.initMonster(5, PkPoint(x: 96, y: 96)).speed == 3
    check g.initMonster(1, PkPoint(x: 96, y: 96)).flyer
    check g.initMonster(3, PkPoint(x: 96, y: 96)).health == 6
    check g.initMonster(4, PkPoint(x: 96, y: 96)).health == 3
    check g.initMonster(6, PkPoint(x: 96, y: 96)).health == 2

  test "takeDamage clamps health and reports death":
    var g = initPrairieKing(initCompatRandom(5))
    var m = g.initMonster(2, PkPoint(x: 0, y: 0))
    check not m.takeDamage(2)
    check m.health == 1
    check m.takeDamage(5)
    check m.health == 0

  test "a bullet kills a 1 hp monster and is consumed":
    var g = readyGame()
    g.monsters = @[g.initMonster(0, PkPoint(x: 384, y: 384))]
    g.monsters[0].health = 1
    g.bullets = @[PkBullet(position: PkPoint(x: 376, y: 384),
                          motion: PkPoint(x: 8, y: 0), damage: 1)]
    var ev: MinigameEvents
    g.updateBullets(ev)
    check g.monsters.len == 0
    check g.bullets.len == 0

  test "an enemy bullet kills the player and costs a life":
    var g = readyGame()
    g.playerBox = rect(100, 100, 24, 24)
    g.playerInvincibleTimer = 0
    g.enemyBullets = @[PkBullet(position: PkPoint(x: 104, y: 104),
                               motion: PkPoint(x: 0, y: 0), damage: 1)]
    let lives = g.lives
    var ev: MinigameEvents
    g.updateBullets(ev)
    check g.lives == lives - 1
    check g.deathTimer > 0

suite "wave9 prairiek: powerups and progress":
  test "nuke clears every monster":
    var g = readyGame()
    for i in 0 .. 4:
      g.monsters.add g.initMonster(0, PkPoint(x: i * 96, y: 96))
    var ev: MinigameEvents
    g.usePowerup(PkPowerupNuke, ev)
    check g.monsters.len == 0

  test "life powerup adds a life":
    var g = readyGame()
    let lives = g.lives
    var ev: MinigameEvents
    g.usePowerup(PkPowerupLife, ev)
    check g.lives == lives + 1

  test "rapid fire registers an active powerup":
    var g = readyGame()
    var ev: MinigameEvents
    g.usePowerup(PkPowerupRapidFire, ev)
    check g.activePowerups.contains(PkPowerupRapidFire)
    check g.activePowerups[PkPowerupRapidFire] == PkPowerupDuration + 2000

  test "JOTPK progress round-trips through capture/apply":
    var g = readyGame()
    g.coins = 37
    g.lives = 4
    g.whichWave = 3
    g.whichRound = 1
    g.ammoLevel = 2
    g.fireSpeedLevel = 1
    g.runSpeedLevel = 2
    g.spreadPistol = true
    g.waveTimer = 12345
    let progress = g.captureProgress()
    var h = readyGame(seed = 99)
    discard h.applyProgress(progress)
    check h.coins == 37
    check h.lives == 4
    check h.whichWave == 3
    check h.whichRound == 1
    check h.ammoLevel == 2
    check h.spreadPistol
    check h.waveTimer == 12345

suite "wave9 prairiek: waves and session wiring":
  test "growMonsterChances follows the wave table":
    var g = readyGame()
    g.whichWave = 1
    let before = g.monsterChances[0].x
    g.growMonsterChances()
    check g.monsterChances[0].x > before

  test "wave 12 is the Dracula shootout":
    var g = readyGame()
    g.whichWave = 12
    g.applyLevelSpecificStates()
    check g.shootoutLevel
    check g.monsters.len == 1
    check g.monsters[0].kind == -2
    check g.monsters[0].health == 350

  test "wave 4 is the Outlaw shootout":
    var g = readyGame()
    g.whichWave = 4
    g.applyLevelSpecificStates()
    check g.shootoutLevel
    check g.monsters.len == 1
    check g.monsters[0].kind == -1
    check g.monsters[0].health == 50

  test "the minigame registry dispatches Prairie King":
    var s = startMinigame(mgkPrairieKing, initCompatRandom(1))
    check s.open
    check s.kind == mgkPrairieKing
    var ev: MinigameEvents
    # Attract screen first, then the game starts.
    discard tickMinigame(s, MinigameInput(), 16)
    s.prairie.startTimer = 1
    discard tickMinigame(s, MinigameInput(), 16)
    check not s.prairie.onStartMenu

  test "CIRCLE quits the game":
    var g = readyGame()
    var ev: MinigameEvents
    g.tickPrairieKing(16, held(cancel = true), ev)
    check g.quit
