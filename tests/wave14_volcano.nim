## Wave 14: Volcano monster AI (Lava Lurk, Hot Head, Tiger Slime, Spiker,
## Dwarvish Sentry), their projectiles and the hutch special drop.

import std/[math, options, sets, tables, unittest]
import stardew_ps3/sim/[island, monster, monster_data, rng, volcano]

const Width = 64
const Height = 64

proc floorLayout(): VolcanoLayout =
  ## Every pixel walkable, so movement/collision tests have no walls.
  var colors = newSeq[Rgb](Width * Height)
  for i in 0 ..< colors.len:
    colors[i] = (r: 255, g: 255, b: 255)
  decodeLayout(Width, Height, colors)

proc lavaLayout(): VolcanoLayout =
  ## A wide lava pool from (8,8) to (32,32); the rest is wall.
  var colors = newSeq[Rgb](Width * Height)
  for y in 0 ..< Height:
    for x in 0 ..< Width:
      colors[y * Width + x] =
        if x in 8 .. 32 and y in 8 .. 32: (r: 0, g: 0, b: 255)
        else: (r: 0, g: 0, b: 0)
  decodeLayout(Width, Height, colors)

proc lazyData(): MonsterData =
  parseMonsterData("20/5/0/0/false/0/378 1/1/0.0/3/2/0.0/false/7/Lava Lurk")

proc hotData(): MonsterData =
  parseMonsterData("30/4/0/0/false/0/72 1/0/0.0/3/2/0.0/false/9/Hot Head")

proc tigerData(): MonsterData =
  parseMonsterData("40/9/0/0/false/0/766 1/2/0.0/3/2/0.0/false/15/Tiger Slime")

proc spikerData(): MonsterData =
  parseMonsterData("20/6/0/0/false/0/378 1/0/0.0/3/2/0.0/false/4/Spiker")

proc sentryData(): MonsterData =
  parseMonsterData("50/8/0/0/false/0/386 1/0/0.0/3/2/0.0/false/20/Dwarvish Sentry")

suite "wave14 volcano: Lava Lurk state machine":
  test "submerged -> lurking -> emerged -> firing -> diving -> submerged":
    var rng = initCompatRandom(1)
    var m = initVolcanoMonster(vmLavaLurk, lazyData(), 20, 20, rng)
    let layout = lavaLayout()
    var projectiles: seq[MonsterProjectile]
    check m.lurkState == vlsSubmerged
    check m.submerged
    # Timer runs out: LavaLurk.cs:276-283.
    discard updateVolcanoMonsterAI(m, m.stateTimerMs, 20 * 64, 20 * 64,
                                   layout, rng, projectiles)
    check m.lurkState == vlsLurking
    # Farmer in range: emerge (LavaLurk.cs:284-299).
    discard updateVolcanoMonsterAI(m, 1000, 20 * 64, 20 * 64,
                                   layout, rng, projectiles)
    check m.lurkState == vlsEmerged
    check not m.submerged
    # Emerged -> Firing arms the 250 ms fire timer (:301-307).
    discard updateVolcanoMonsterAI(m, 1000, 20 * 64, 20 * 64,
                                   layout, rng, projectiles)
    check m.lurkState == vlsFiring
    check m.fireTimerMs == 250
    let tick = updateVolcanoMonsterAI(m, 250, 25 * 64, 20 * 64,
                                      layout, rng, projectiles)
    check tick.fired
    check projectiles.len == 1
    check projectiles[0].damage == LavaLurkFireballDamage
    check projectiles[0].maxDistance == 640.0'f32
    let speed = sqrt(projectiles[0].vx * projectiles[0].vx +
                     projectiles[0].vy * projectiles[0].vy)
    check abs(speed - 7.0'f32) < 0.01'f32
    # Firing -> Diving -> Submerged with a fresh 3-5 s timer (:309-350).
    discard updateVolcanoMonsterAI(m, 1000, 20 * 64, 20 * 64,
                                   layout, rng, projectiles)
    check m.lurkState == vlsDiving
    discard updateVolcanoMonsterAI(m, 1000, 20 * 64, 20 * 64,
                                   layout, rng, projectiles)
    check m.lurkState == vlsSubmerged
    check m.submerged
    check m.stateTimerMs >= 3000 and m.stateTimerMs <= 5000

  test "without a target in range it dives instead of emerging":
    var rng = initCompatRandom(2)
    var m = initVolcanoMonster(vmLavaLurk, lazyData(), 20, 20, rng)
    let layout = lavaLayout()
    var projectiles: seq[MonsterProjectile]
    discard updateVolcanoMonsterAI(m, m.stateTimerMs, 20 * 64, 20 * 64,
                                   layout, rng, projectiles)
    # Farmer far outside the 640 px box (LavaLurk.cs:234).
    discard updateVolcanoMonsterAI(m, 1000, 63 * 64, 63 * 64,
                                   layout, rng, projectiles)
    check m.lurkState == vlsDiving

  test "swims only inside lava and reverses at the shore":
    var rng = initCompatRandom(3)
    # Tile 8 is the pool's left edge: a further left step leaves the lava, so
    # the X velocity flips (LavaLurk.cs:373-385).
    var m = initVolcanoMonster(vmLavaLurk, lazyData(), 8, 10, rng)
    let layout = lavaLayout()
    m.approachFarmer = true
    m.velocityX = -1
    m.velocityY = 0
    let before = m.positionX
    var projectiles: seq[MonsterProjectile]
    discard updateVolcanoMonsterAI(m, 16, 5 * 64, 10 * 64, layout, rng,
                                   projectiles)
    check m.positionX >= before
    check m.velocityX == 1

suite "wave14 volcano: Hot Head":
  test "fuse arms below 25 HP, speed 5 and the bomb radius is two tiles":
    var rng = initCompatRandom(4)
    var m = initVolcanoMonster(vmHotHead, hotData(), 10, 10, rng)
    let layout = floorLayout()
    var projectiles: seq[MonsterProjectile]
    check m.hotHeadFuseMs == -1
    discard takeVolcanoMonsterDamage(m, 10, false, 0.0, rng)
    check m.hotHeadFuseMs == 2400
    check m.angry
    check m.speed == 5
    check m.hotHeadBombHits(11 * 64, 11 * 64)
    check not m.hotHeadBombHits(13 * 64, 10 * 64)
    # Chases the farmer while the fuse burns (HotHead.cs:66).
    let startX = m.positionX
    discard updateVolcanoMonsterAI(m, 16, 20 * 64, 10 * 64, layout, rng,
                                   projectiles)
    check m.positionX > startX
    let tick = updateVolcanoMonsterAI(m, 2400, 20 * 64, 10 * 64, layout, rng,
                                      projectiles)
    check tick.exploded
    check m.dead
    check m.health == -9999
    check volcanoMonsterExplosionDamage(m) == 4

suite "wave14 volcano: Tiger Slime":
  test "the 800 ms jump sets a decaying velocity away from the farmer":
    var rng = initCompatRandom(5)
    var m = initVolcanoMonster(vmTigerSlime, tigerData(), 10, 10, rng)
    let layout = floorLayout()
    var projectiles: seq[MonsterProjectile]
    check m.jumpTimerMs == TigerSlimeJumpMs
    discard updateVolcanoMonsterAI(m, TigerSlimeJumpMs, 11 * 64, 10 * 64,
                                   layout, rng, projectiles)
    check m.jumpTimerMs == TigerSlimeJumpMs
    check m.velocityX > 0          # jump heads toward a farmer on the right
    let firstVelocity = m.velocityX
    discard updateVolcanoMonsterAI(m, 16, 11 * 64, 10 * 64, layout, rng,
                                   projectiles)
    check abs(m.velocityX) < abs(firstVelocity)  # decays

  test "the hutch drop only fires for specialNumber 1":
    var rng = initCompatRandom(6)
    var m = initVolcanoMonster(vmTigerSlime, tigerData(), 10, 10, rng)
    m.specialNumber = 1
    var deathRng = initCompatRandom(7)
    let death = volcanoMonsterDeath(m, deathRng, slimeHutchBuilt = true)
    var hutch = false
    for entry in death.drops:
      if entry.itemId == "(O)857":
        hutch = true
    check hutch
    m.specialNumber = 2
    var deathRng2 = initCompatRandom(7)
    for entry in volcanoMonsterDeath(m, deathRng2, slimeHutchBuilt = true).drops:
      check entry.itemId != "(O)857"

suite "wave14 volcano: Spiker":
  test "takes no damage from anything":
    var rng = initCompatRandom(8)
    var m = initVolcanoMonster(vmSpiker, spikerData(), 10, 10, rng)
    check takeVolcanoMonsterDamage(m, 100, false, 0.0, rng) == -1
    check takeVolcanoMonsterDamage(m, 100, true, 1.0, rng) == -1
    check m.health == 20

  test "moves toward an aligned farmer and reverses at a wall":
    var rng = initCompatRandom(9)
    var m = initVolcanoMonster(vmSpiker, spikerData(), 10, 10, rng)
    let layout = floorLayout()
    var projectiles: seq[MonsterProjectile]
    m.spikerDirection = 0
    discard updateVolcanoMonsterAI(m, 250, 10 * 64, 5 * 64, layout, rng,
                                   projectiles)
    check m.spikerMoving
    let startY = m.positionY
    discard updateVolcanoMonsterAI(m, 16, 10 * 64, 5 * 64, layout, rng,
                                   projectiles)
    check m.positionY < startY
    # Put a wall directly above: Spiker.collide reverses direction.
    var colors = newSeq[Rgb](Width * Height)
    for i in 0 ..< colors.len: colors[i] = (r: 255, g: 255, b: 255)
    colors[9 * Width + 10] = (r: 0, g: 0, b: 0)
    let walled = decodeLayout(Width, Height, colors)
    m.positionY = 9 * 64 + 20
    m.spikerMoving = true
    discard updateVolcanoMonsterAI(m, 16, 10 * 64, 5 * 64, walled, rng,
                                   projectiles)
    check not m.spikerMoving
    check m.spikerDirection == 2

suite "wave14 volcano: Dwarvish Sentry":
  test "hovers toward the farmer inside its pause window":
    var rng = initCompatRandom(10)
    var m = initVolcanoMonster(vmDwarvishSentry, sentryData(), 10, 10, rng)
    let layout = floorLayout()
    var projectiles: seq[MonsterProjectile]
    check m.sentryPauseMs == 10000
    m.sentryPauseMs = 9000
    let startX = m.positionX
    discard updateVolcanoMonsterAI(m, 100, 20 * 64, 10 * 64, layout, rng,
                                   projectiles)
    check m.positionX > startX

  test "data name is the hutch/shop key":
    check volcanoMonsterDataName(vmDwarvishSentry) == "Dwarvish Sentry"

suite "wave14 volcano: limited nuts":
  test "the Volcano barrel pool caps at five nuts":
    var islandState = initIslandState()
    var granted = 0
    for _ in 0 ..< 8:
      let drop = islandState.requestLimitedNutDrops("VolcanoBarrel", 5)
      if drop.dropped:
        granted += drop.amount
    check granted == 5
    check islandState.limitedNutDrops["VolcanoBarrel"] == 5
