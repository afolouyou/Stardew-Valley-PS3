## Wave 8 lane JUNIMOKART: Junimo Kart (MineCart.cs) rules.
##
## Anchors are in sim/minigames/minecart.nim; every check here exercises the
## pure layer only (no renderer, no assets).

import std/[strutils, tables, unittest]
import stardew_ps3/sim/rng
import stardew_ps3/sim/minigames
import stardew_ps3/sim/minigames/minecart

proc flatGame(seed: int32 = 1): MineCartGame =
  ## A running game with a 15-tile flat opening and the cart snapped to it.
  result = initMineCart(initCompatRandom(seed))
  result.tracks = @[]
  result.trackIndex.clear()
  result.entities = @[]
  result.generatorX = 0
  result.generatorY = 8
  result.distanceToTravel = 1000
  result.createBeginningOfLevel()
  result.player.x = 8
  result.snapToFloor(result.player)
  result.checkpointPosition = 8
  result.respawnCounter = 0
  result.deathTimer = 0

suite "wave8 junimokart: track geometry":
  test "GetYAtPoint matches the vanilla slope formulas":
    # MineCart.cs:2993-3004.
    let flat = MineTrack(x: 32, y: 96, trackType: mttStraight, alive: true)
    check flat.getYAtPoint(40) == 94.0
    let up = MineTrack(x: 32, y: 96, trackType: mttUpSlope, alive: true)
    check up.getYAtPoint(40) == 96.0 - 2.0 - 8.0
    let down = MineTrack(x: 32, y: 96, trackType: mttDownSlope, alive: true)
    check down.getYAtPoint(40) == 96.0 - 2.0 - 16.0 + 8.0
    let ice = MineTrack(x: 32, y: 96, trackType: mttIceDownSlope, alive: true)
    check ice.getYAtPoint(40) == down.getYAtPoint(40)

  test "CanLandHere accepts yAtPoint-2 .. yAtPoint+8":
    # MineCart.cs:2983-2991.
    let t = MineTrack(x: 0, y: 100, trackType: mttStraight, alive: true)
    let y = t.getYAtPoint(8)          # 98
    check t.canLandHere(8, float64(y - 2))
    check t.canLandHere(8, float64(y + 8))
    check not t.canLandHere(8, float64(y - 3))
    check not t.canLandHere(8, float64(y + 9))

  test "up slopes store one tile lower (AddTrack)":
    # MineCart.cs:4057-4068.
    var g = initMineCart(initCompatRandom(2))
    g.tracks = @[]
    g.trackIndex.clear()
    let straight = g.addTrack(3, 6, mttStraight)
    let up = g.addTrack(4, 6, mttUpSlope)
    check g.tracks[straight].y == 6.0 * MineTileSize
    check g.tracks[up].y == 7.0 * MineTileSize

suite "wave8 junimokart: cart physics":
  test "a queued jump leaves the ground with jumpStrength":
    # MineCart.cs:3251-3254, 3554-3566.
    var g = flatGame()
    var ev: MinigameEvents
    check g.player.grounded
    queueJump(g.player)
    g.isJumpPressed = true
    g.updatePlayerPhysics(g.player, 0.016, ev)
    check not g.player.grounded
    check g.player.vy < 0
    check g.player.jumping

  test "gravity brings the cart back onto the track":
    # jumpGravity 3400 / fallGravity 3000 (MineCart.cs:3217-3219).
    var g = flatGame()
    var ev: MinigameEvents
    let floorY = g.player.y
    queueJump(g.player)
    g.isJumpPressed = true
    g.updatePlayerPhysics(g.player, 0.016, ev)
    releaseJump(g.player)
    g.isJumpPressed = false
    var landed = false
    for _ in 0 ..< 400:
      g.updatePlayerPhysics(g.player, 0.016, ev)
      if g.player.grounded:
        landed = true
        break
    check landed
    check abs(g.player.y - floorY) <= 2.0

  test "slime slopes halve the speed and ice slopes accelerate":
    # MineCart.cs:3461-3475.
    var g = flatGame()
    var ev: MinigameEvents
    g.tracks = @[]
    g.trackIndex.clear()
    discard g.addTrack(0, 8, mttSlimeUpSlope)
    g.player.x = 8
    g.snapToFloor(g.player)
    g.player.vx = 100
    g.updatePlayerPhysics(g.player, 0.016, ev)
    check g.player.currentTrackType == mttSlimeUpSlope
    check g.player.speedMultiplier == 0.5

    g.tracks = @[]
    g.trackIndex.clear()
    discard g.addTrack(0, 8, mttIceDownSlope)
    g.player.x = 8
    g.player.speedMultiplier = 1.0
    g.snapToFloor(g.player)
    g.updatePlayerPhysics(g.player, 0.016, ev)
    check g.player.currentTrackType == mttIceDownSlope
    check g.player.speedMultiplier > 1.0

  test "falling off the track grants the 0.1 s jump grace":
    # maxJumpGraceTime (MineCart.cs:3636).
    var g = flatGame()
    var ev: MinigameEvents
    g.player.x = 5000
    g.player.y = 50
    g.player.grounded = true
    g.player.vy = 0
    g.updatePlayerPhysics(g.player, 0.016, ev)
    check g.player.jumpGrace > 0

suite "wave8 junimokart: generators":
  test "SmallGap drops a gap and rejoins the old height":
    # MineCart.cs:545-572.
    var g = initMineCart(initCompatRandom(4))
    g.tracks = @[]
    g.trackIndex.clear()
    g.generatorX = 0
    g.generatorY = 8
    g.distanceToTravel = 100
    var ev: MinigameEvents
    g.runGenerator(gapRoll(1.0, 2, 2, 3, 3), ev)
    # Track at 0/8, two gap tracks at 9/11, rejoin at 12/8.
    check g.firstTrackForX(0) >= 0
    check g.tracks[g.firstTrackForX(0)].y == 8.0 * MineTileSize
    check g.tracks[g.firstTrackForX(16)].y == 11.0 * MineTileSize
    check g.tracks[g.firstTrackForX(32)].y == 11.0 * MineTileSize
    check g.tracks[g.firstTrackForX(48)].y == 8.0 * MineTileSize

  test "StraightAway keeps every generated track inside the tile bounds":
    # KeepTileInBounds (MineCart.cs:6009-6020).
    var g = initMineCart(initCompatRandom(5))
    g.tracks = @[]
    g.trackIndex.clear()
    g.generatorX = 0
    g.generatorY = 8
    g.distanceToTravel = 300
    var ev: MinigameEvents
    for _ in 0 ..< 20:
      g.runGenerator(straightRoll(1.0, 3, 5, @[-6, 6], 1.0), ev)
    check g.tracks.len > 10
    for track in g.tracks:
      let tile = int(track.y / float64(MineTileSize))
      check tile >= MineTopTile and tile <= MineBottomTile

  test "checkpoints are only planted every >8 tiles":
    # MineCart.cs:3945-3958, 5077-5129: a checkpoint needs a >=3-tile flat
    # run and a track gap within the 16-tile scan behind it.
    var g = initMineCart(initCompatRandom(6))
    g.tracks = @[]
    g.trackIndex.clear()
    g.distanceToTravel = 400
    g.generatorX = 0
    g.generatorY = 8
    for x in 0 .. 5:
      discard g.addTrack(x, 8)
    for x in 20 .. 30:
      discard g.addTrack(x, 8)
    g.addCheckpoint(20)
    check g.checkpointPositions.len == 1
    check g.checkpointPositions[0] == 20
    # A second checkpoint too close is rejected (:3950).
    g.addCheckpoint(24)
    check g.checkpointPositions.len == 1

  test "rapid hops step Y by yStep and stay in bounds":
    # MineCart.cs:611-658.
    var g = initMineCart(initCompatRandom(7))
    g.tracks = @[]
    g.trackIndex.clear()
    g.generatorX = 0
    g.generatorY = 8
    g.distanceToTravel = 60
    var ev: MinigameEvents
    g.runGenerator(rapidRoll(1.0, 3, 5, 2), ev)
    check g.tracks.len > 3
    for track in g.tracks:
      check int(track.y / float64(MineTileSize)) <= MineBottomTile

  test "mushroom balance builds linked three-track platforms":
    # MineCart.cs:902-1037 (BalanceTrack groups).
    var g = initMineCart(initCompatRandom(8))
    g.tracks = @[]
    g.trackIndex.clear()
    g.generatorX = 0
    g.generatorY = 8
    g.distanceToTravel = 200
    var ev: MinigameEvents
    g.runGenerator(mushBalanceRoll(1.0, 1, 1, @[0], 1.0), ev)
    var lefts = 0
    for track in g.tracks:
      if track.trackType == mttMushroomLeft:
        inc lefts
        check track.balanceGroup >= 0
    check lefts >= 1

suite "wave8 junimokart: lives, respawn and score":
  test "a death costs a life and arms the 1400 ms respawn":
    # MineCart.cs:5180-5222.
    var g = flatGame()
    var ev: MinigameEvents
    g.checkpointPosition = 8
    g.livesLeft = 3
    g.die(ev)
    check g.livesLeft == 2
    check g.respawnCounter == MineRespawnTime
    check g.deathTimer == 0.25
    check not g.player.enabled
    check g.player.x == 8

  test "the last death ends the run in progress mode":
    var g = flatGame()
    var ev: MinigameEvents
    g.livesLeft = 0
    g.die(ev)
    check g.livesLeft == -1
    check g.gameOver
    check g.message.startsWith("GAME OVER")

  test "respawn counts down in milliseconds and re-enables the cart":
    var g = flatGame()
    var ev: MinigameEvents
    g.livesLeft = 3
    g.die(ev)
    g.screenLeftBound = 0
    g.player.x = 8
    g.deathTimer = 0
    var ticks = 0
    while g.respawnCounter > 0 and ticks < 200:
      g.tickMineCart(16, MinigameInput(), ev)
      inc ticks
    check g.respawnCounter <= 0
    check g.player.enabled
    check ticks >= 80 and ticks <= 100

  test "advancing a tile is worth 10 points":
    # MineCart.cs:4931-4943.
    var g = flatGame()
    var ev: MinigameEvents
    g.player.vx = 0
    g.player.x = 100
    g.snapToFloor(g.player)
    g.lastTilePosition = 0
    g.score = 0
    g.entities = @[]
    g.tickMineCart(16, MinigameInput(), ev)
    check g.score == 60   # tile 6 * 10

  test "coins feed the progress wallet, fruits feed the collection":
    # MineCart.cs:5131-5161, 6070-6112.
    var g = flatGame()
    var ev: MinigameEvents
    g.player.vx = 0
    g.entities = @[MineEntity(kind: mekCoin, x: g.player.x, y: g.player.y,
                              alive: true, trackIdx: -1),
                   MineEntity(kind: mekFruit, x: g.player.x, y: g.player.y,
                              alive: true, trackIdx: -1, fruitType: 1)]
    g.coinCount = 0
    g.resolveCollisions(ev)
    check g.coinCount == 11          # coin +1, fruit +10 in progress mode
    check (g.collectedFruit and (1 shl 1)) != 0

  test "100 coins turn into one extra life":
    var g = flatGame()
    g.livesLeft = 3
    g.coinCount = 99
    g.collectCoin(1)
    check g.livesLeft == 4
    check g.coinCount == 0

suite "wave8 junimokart: themes and progression":
  test "per-theme cart speeds match setUpTheme":
    # MineCart.cs:5673-6007.
    check themeSpeed(0) == 95.0
    check themeSpeed(1) == 85.0
    check themeSpeed(2) == 85.0
    check themeSpeed(3) == 120.0
    check themeSpeed(4) == 120.0
    check themeSpeed(5) == 100.0
    check themeSpeed(6) == 110.0
    check themeSpeed(8) == 100.0
    check themeSpeed(9) == 120.0

  test "theme distances: 200/300/450/500 in progress, 150 base in infinite":
    # MineCart.cs:5652-5657, 5799, 5856, 5928, 5990.
    for (theme, expected) in [(2, 300), (3, 450), (6, 500), (8, 200)]:
      var g = initMineCart(initCompatRandom(9), MineProgressMode, 0)
      g.setupTheme(theme)
      check g.distanceToTravel == expected
    var inf = initMineCart(initCompatRandom(9), MineInfiniteMode, 0)
    check inf.distanceToTravel == 150

  test "infinite mode scales speed by 1.25 per eight levels":
    # MineCart.cs:5684-5689, 6004.
    var g = initMineCart(initCompatRandom(10), MineInfiniteMode, 0)
    g.levelsBeat = 8
    g.setupTheme(0)
    check g.player.vx == 95.0 * 1.25

  test "the progress transition table maps 0 -> 8 when the level was perfect":
    # MineCart.cs:3850-3870.
    var g = initMineCart(initCompatRandom(11))
    g.theme = 0
    g.lastLevelWasPerfect = true
    check g.levelTransition() == 8
    g.lastLevelWasPerfect = false
    check g.levelTransition() == 1
    g.theme = 2
    check g.levelTransition() == 3
    g.theme = 6
    check g.levelTransition() == 7

  test "a seeded run is deterministic":
    var a = initMineCart(initCompatRandom(1234))
    var b = initMineCart(initCompatRandom(1234))
    var ev: MinigameEvents
    for _ in 0 ..< 240:
      a.tickMineCart(16, MinigameInput(), ev)
      b.tickMineCart(16, MinigameInput(), ev)
    check a.tracks.len == b.tracks.len
    check a.score == b.score
    check a.livesLeft == b.livesLeft
    check a.player.x == b.player.x
    check a.player.y == b.player.y
    for i in 0 ..< min(a.tracks.len, 200):
      check a.tracks[i].x == b.tracks[i].x
      check a.tracks[i].y == b.tracks[i].y
      check a.tracks[i].trackType == b.tracks[i].trackType

suite "wave8 junimokart: registry":
  test "the session dispatches to Junimo Kart and closes on cancel":
    var session = startMinigame(mgkMineCart, initCompatRandom(13))
    check session.open
    check session.kind == mgkMineCart
    discard tickMinigame(session, MinigameInput(), 16)
    check session.open
    let events = tickMinigame(session, MinigameInput(cancel: true), 16)
    check not session.open
    check events.finished
