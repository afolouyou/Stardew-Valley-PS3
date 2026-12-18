## Wave 5 combat depth lane: per-type monster specials/projectiles, corpse
## fade, expanded mine loot and the slime-variant sprite fallback.
## Host-only, no assets required (the map-backed checks skip themselves).

import std/[json, os, sets, tables, unittest]
from stardew_ps3/content/monster_data import
  MonsterAtlas, loadMonsterAtlas, parseMonsterAtlas
import stardew_ps3/content/[map, mine_data]
import stardew_ps3/sim/[mine_loot, mine_monsters, mines, model, monster,
                       monster_data, monster_sprite, rng]
import stardew_ps3/render/[mine_view, scene, slots, texture]

proc monsterFixture(name: string, health = 100, damage = 10, speed = 2,
                    threshold = 8): MonsterData =
  parseMonsterData($health & "/" & $damage & "/0/0/false/1000/766 .75/0/.01/" &
                   $threshold & "/" & $speed & "/.0/true/3/" & name)

proc runUntilProjectile(kind: MonsterKind, dataName: string, ticks: int,
                        health = 100, damage = 10): seq[MonsterProjectile] =
  var rng = initCompatRandom(1234)
  var monster = initMonster(kind, monsterFixture(dataName, health, damage),
                            60, 10, 10, rng)
  var projectiles: seq[MonsterProjectile]
  for _ in 0 ..< ticks:
    monster.updateMonster(16, 10 * 64 + 80, 10 * 64, rng, projectiles)
    if projectiles.len > 0:
      break
  projectiles

suite "wave 5 combat: monster sprite fallbacks":
  test "slime colour variants reuse the Green Slime sheet":
    check monsterSpriteKey("Green Slime") == "Green Slime"
    check monsterSpriteKey("Frost Jelly") == "Green Slime"
    check monsterSpriteKey("Sludge") == "Green Slime"

  test "unpacked monsters keep their own key (silhouette fallback)":
    check monsterSpriteKey("Shadow Guy") == "Shadow Guy"
    check monsterSpriteKey("Skeleton Warrior") == "Skeleton Warrior"
    check monsterSpriteKey("Bat") == "Bat"

  test "fallback still produces an in-rect frame":
    let frame = monsterFrame(0, 0, 280, mkGreenSlime, masWalk, 0)
    check frame.w == MonsterFrameWidth
    check frame.h == 24

suite "wave 5 combat: special attacks":
  test "Shadow Shaman casts a debuff projectile at the farmer":
    let shots = runUntilProjectile(mkShadowShaman, "Shadow Shaman", 600)
    check shots.len >= 1
    check shots[0].kind == mpkDebuff
    check shots[0].debuffId == "14"
    check shots[0].damage == ShadowShamanProjectileDamage

  test "Skeleton throws a bone projectile":
    let shots = runUntilProjectile(mkSkeleton, "Skeleton", 4000)
    check shots.len >= 1
    check shots[0].kind == mpkBasic
    check shots[0].damage == 10

  test "Skeleton Warrior throws a stronger flame spell":
    # The regular mine roster never spawns the hard-mode warrior, so the mage
    # branch is exercised by naming the monster like the constructor does.
    var rng = initCompatRandom(1234)
    var monster = initMonster(mkSkeleton, monsterFixture("Skeleton", 100, 10),
                              60, 10, 10, rng)
    monster.dataName = "Skeleton Warrior"
    var shots: seq[MonsterProjectile]
    for _ in 0 ..< 2000:
      monster.updateMonster(16, 10 * 64 + 80, 10 * 64, rng, shots)
      if shots.len > 0:
        break
    check shots.len >= 1
    check shots[0].kind == mpkDebuff
    check shots[0].debuffId == "19"
    check shots[0].damage == 20   # DamageToFarmer * 2

  test "Squid Kid launches a fireball":
    let shots = runUntilProjectile(mkSquidKid, "Squid Kid", 2000)
    check shots.len >= 1
    check shots[0].damage == SquidKidFireballDamage

  test "Leaper interpolates a leap toward the farmer":
    var rng = initCompatRandom(7)
    var leaper = initMonster(mkLeaper, monsterFixture("Leaper"), 60, 10, 10, rng)
    let startX = leaper.positionX
    for _ in 0 ..< 120:
      leaper.updateMonster(16, 10 * 64 + 64, 10 * 64, rng)
    check leaper.positionX != startX

  test "Dust Spirit charges after spotting the farmer":
    var rng = initCompatRandom(9)
    var spirit = initMonster(mkDustSpirit, monsterFixture("Dust Spirit"),
                             60, 10, 10, rng)
    for _ in 0 ..< 20:
      spirit.updateMonster(16, 10 * 64 + 80, 10 * 64, rng)
    check spirit.spottedPlayer
    check spirit.charging

suite "wave 5 combat: projectiles":
  test "projectiles advance and expire at max distance":
    var projectiles = @[MonsterProjectile(
      kind: mpkBasic, x: 0, y: 0, vx: 4, vy: 0, damage: 5,
      maxDistance: 16, alive: true)]
    updateProjectiles(projectiles, 16)
    check projectiles.len == 1
    check projectiles[0].x == 4
    for _ in 0 ..< 3:
      updateProjectiles(projectiles, 16)
    check projectiles.len == 0

  test "projectile hit box overlaps the farmer box":
    let projectile = MonsterProjectile(x: 100, y: 100, alive: true)
    check projectile.projectileHitsFarmer(90, 90)
    check not projectile.projectileHitsFarmer(200, 200)

suite "wave 5 combat: corpse fade":
  test "a dead monster fades out instead of vanishing at once":
    var rng = initCompatRandom(3)
    var monster = initMonster(mkGreenSlime, monsterFixture("Green Slime"),
                              10, 3, 3, rng)
    monster.health = 0
    monster.beginDeath()
    check monster.deathMs == MonsterDeathMs
    check monster.damageToFarmer == 0
    let frozenX = monster.positionX
    var elapsed = 0
    while monster.deathMs > 0 and elapsed < 2000:
      monster.updateMonster(16, 999, 999, rng)
      elapsed += 16
    check monster.deathMs == 0
    check monster.positionX == frozenX
    check monster.isDead     # health stays <= 0, so the host removes it

suite "wave 5 combat: expanded mine loot":
  test "chest loot is deterministic and can contain geodes":
    var sawGeode = false
    for x in 0 ..< 40:
      let a = rollChestLoot(x, 2, 20, 4)
      let b = rollChestLoot(x, 2, 20, 4)
      check a == b
      for entry in a:
        if entry.kind == mlkObject and entry.itemId == "535":
          sawGeode = true
    check sawGeode

  test "barrel loot honours the mine-bottom quartz branch":
    var differed = false
    for x in 0 ..< 30:
      let before = rollBarrelLoot(x, 3, 10, 1, BarrelId, 0)
      let after = rollBarrelLoot(x, 3, 10, 1, BarrelId, 1)
      if before != after:
        differed = true
    check differed

  test "frost and dark barrels stay deterministic":
    check rollBarrelLoot(4, 5, 55, 2, FrostBarrelId) ==
          rollBarrelLoot(4, 5, 55, 2, FrostBarrelId)
    check rollBarrelLoot(4, 5, 95, 2, DarkBarrelId) ==
          rollBarrelLoot(4, 5, 95, 2, DarkBarrelId)

suite "wave 5 combat: mine floor containers":
  test "a generated floor carries barrels and treasure floors a chest":
    const mapPath = "build/ps3/run/assets/maps/Mine.json"
    if not fileExists(mapPath):
      echo "  [SKIP] staged Mine map missing"
    else:
      let map = loadMap(mapPath)
      var floor = createMineFloorForMap(5, map, 1'u32, 12345'u64)
      var barrels = 0
      var chests = 0
      for container in floor.containers:
        if container.kind == mcBarrel: inc barrels
        elif container.kind == mcChest: inc chests
      check barrels >= 3
      check chests == 1   # platform room on level 5
      # Every container sits on a distinct tile.
      var tiles = initHashSet[int]()
      for container in floor.containers:
        let key = container.y * map.width + container.x
        check not tiles.contains(key)
        tiles.incl(key)

suite "wave 5 combat: mine scene budget with projectiles":
  test "a full floor with projectiles stays under the command budget":
    const mapPath = "build/ps3/run/assets/maps/Mine.json"
    const atlasPath = "build/ps3/run/assets/data/monster_atlas.json"
    if not fileExists(mapPath) or not fileExists(atlasPath):
      echo "  [SKIP] staged Mine map or monster atlas missing"
    else:
      let map = loadMap(mapPath)
      let atlas = loadMonsterAtlas(atlasPath)
      var view: FarmView
      for _ in 0 ..< map.tileSheets.len:
        view.mapSlots.add 1
      view.bank[1] = Texture(width: 512, height: 512)
      view.bank[ObjectsSlot] = Texture(width: 384, height: 624)
      view.bank[MonsterSlot] = Texture(width: atlas.width, height: atlas.height)
      var floor = MineFloor(level: 40, area: 40,
                            width: map.width, height: map.height)
      var monsters: seq[MonsterState]
      for i in 0 ..< 30:
        monsters.add MonsterState(
          kind: mkGreenSlime, dataName: "Frost Jelly", health: 24,
          positionX: float32(3 + (i mod 10) * 2) * 64.0'f32,
          positionY: float32(3 + (i div 10) * 2) * 64.0'f32)
      var projectiles: seq[MonsterProjectile]
      for i in 0 ..< 40:
        projectiles.add MonsterProjectile(
          kind: (if i mod 2 == 0: mpkDebuff else: mpkBasic),
          x: float32(64 + i), y: float32(96 + i), alive: true)
      view.buildMineScene(map, floor, FarmerState(), monsters, atlas,
                          projectiles = projectiles)
      echo "  mine floor quads with projectiles: ", view.quads.len
      check view.quads.len < 8192
