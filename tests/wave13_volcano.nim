## Wave 13: Volcano runtime monsters, combat, node/barrel loot and transitions.

import std/[options, sets, tables, unittest]
import stardew_ps3/sim/[mine_loot, monster_data, rng, volcano]

const Width = 64
const Height = 64

proc makeLayout(): VolcanoLayout =
  ## 64x64 walled room with start/exit, a lava pool, switch and spawn markers.
  var colors = newSeq[Rgb](Width * Height)
  for y in 0 ..< Height:
    for x in 0 ..< Width:
      let border = x == 0 or y == 0 or x == Width - 1 or y == Height - 1
      colors[y * Width + x] =
        if border: (r: 0, g: 0, b: 0) else: (r: 255, g: 255, b: 255)
  colors[50 * Width + 10] = (r: 0, g: 255, b: 0)
  colors[10 * Width + 50] = (r: 255, g: 0, b: 0)
  for x in 40 .. 45:
    colors[40 * Width + x] = (r: 0, g: 0, b: 255)
  colors[30 * Width + 30] = (r: 128, g: 128, b: 128)
  colors[35 * Width + 35] = (r: 0, g: 255, b: 255)
  colors[36 * Width + 36] = (r: 0, g: 128, b: 255)
  decodeLayout(Width, Height, colors)

proc lavaLurkData(): MonsterData =
  ## health/damage/drops(resilience)/miss/xp/name in parseMonsterInfo order.
  parseMonsterData("20/5/0/0/false/0/378 1 382 0.5/1/0.0/3/2/0.0/false/7/Lava Lurk")

proc hotHeadData(): MonsterData =
  parseMonsterData("30/4/0/0/false/0/72 1/0/0.0/3/2/0.0/false/9/Hot Head")

proc tigerData(): MonsterData =
  parseMonsterData("40/9/0/0/false/0/766 1/2/0.0/3/2/0.0/false/15/Tiger Slime")

suite "wave13 volcano: monster runtime":
  test "data names follow the Volcano spawn roster":
    check volcanoMonsterDataName(vmBat) == "Bat"
    check volcanoMonsterDataName(vmDuggy) == "Duggy"
    check volcanoMonsterDataName(vmRockCrab) == "Rock Crab"
    check volcanoMonsterDataName(vmLavaLurk) == "Lava Lurk"
    check volcanoMonsterDataName(vmHotHead) == "Hot Head"
    check volcanoMonsterDataName(vmTigerSlime) == "Tiger Slime"
    check volcanoMonsterDataName(vmSpiker) == "Spiker"

  test "init copies Data/Monsters stats and rolls drops deterministically":
    var rngA = initCompatRandom(123)
    var rngB = initCompatRandom(123)
    let a = initVolcanoMonster(vmLavaLurk, lavaLurkData(), 5, 6, rngA)
    let b = initVolcanoMonster(vmLavaLurk, lavaLurkData(), 5, 6, rngB)
    check a.health == 20 and a.maxHealth == 20
    check a.damageToFarmer == 5
    check a.experience == 7
    check a.dataName == "Lava Lurk"
    check a.submerged
    check a.drops == b.drops
    # 378 always drops (chance 1), 382 is a coin flip.
    check "378" in a.drops

  test "submerged Lava Lurk ignores hits":
    var rng = initCompatRandom(1)
    var m = initVolcanoMonster(vmLavaLurk, lavaLurkData(), 1, 2, rng)
    check takeVolcanoMonsterDamage(m, 50, false, 0.0, rng) == -1
    check m.health == 20
    m.submerged = false
    check takeVolcanoMonsterDamage(m, 50, false, 0.0, rng) == 49
    check m.dead

  test "resilience is subtracted and damage never drops below one":
    var rng = initCompatRandom(2)
    var m = initVolcanoMonster(vmTigerSlime, tigerData(), 1, 2, rng)
    check m.resilience == 2
    check takeVolcanoMonsterDamage(m, 10, false, 0.0, rng) == 8
    check takeVolcanoMonsterDamage(m, 1, false, 0.0, rng) == 1
    check m.health == 40 - 9

  test "a miss is a full missChance roll":
    let data = parseMonsterData(
      "20/5/0/0/false/0/378 1/0/0.0/3/2/1.0/false/7/Ghostly")
    var rng = initCompatRandom(3)
    var m = initVolcanoMonster(vmBat, data, 1, 2, rng)
    check m.missChance == 1.0
    check takeVolcanoMonsterDamage(m, 10, false, 0.0, rng) == -1
    check m.health == 20

  test "Hot Head arms a 2.4 s fuse below 25 HP and explodes":
    var rng = initCompatRandom(4)
    var m = initVolcanoMonster(vmHotHead, hotHeadData(), 1, 2, rng)
    check m.hotHeadFuseMs == -1
    discard takeVolcanoMonsterDamage(m, 10, false, 0.0, rng)
    check m.hotHeadFuseMs == 2400
    check not updateVolcanoMonster(m, 2399)
    check updateVolcanoMonster(m, 1)
    check m.dead
    check m.health == -9999
    check volcanoMonsterExplosionDamage(m) == 4

  test "contact damage stays inside the +-25% band":
    var rng = initCompatRandom(5)
    let m = initVolcanoMonster(vmLavaLurk, lavaLurkData(), 1, 2, rng)
    for _ in 0 ..< 40:
      let damage = volcanoMonsterContactDamage(m, rng)
      check damage >= 4 and damage <= 6
    var dead = m
    dead.dead = true
    check volcanoMonsterContactDamage(dead, rng) == 0

  test "death hands out XP, data drops and Tiger Slime extras":
    var rng = initCompatRandom(11)
    let m = initVolcanoMonster(vmTigerSlime, tigerData(), 1, 2, rng)
    var deathRng = initCompatRandom(99)
    let death = volcanoMonsterDeath(m, deathRng)
    check death.xp == 15
    check death.drops.len >= 1
    check death.drops[0].itemId == "766"
    # Repeating with the same stream is deterministic.
    var deathRng2 = initCompatRandom(99)
    check volcanoMonsterDeath(m, deathRng2).drops == death.drops

  test "negative drop ids become money debris":
    var rng = initCompatRandom(6)
    let data = parseMonsterData(
      "10/1/0/0/false/0/-2 1/0/0.0/3/2/0.0/false/2/Bat")
    let m = initVolcanoMonster(vmBat, data, 1, 2, rng)
    var deathRng = initCompatRandom(7)
    let death = volcanoMonsterDeath(m, deathRng)
    check death.drops.len == 1
    check death.drops[0].kind == mlkMoney
    check death.drops[0].count >= 1 and death.drops[0].count <= 3

suite "wave13 volcano: node and barrel loot":
  test "volcano stone ids use the breakStone table":
    var rng = initCompatRandom(10)
    let coal = breakVolcanoStone("845", rng, 1)
    check coal.loot.len >= 1 and coal.loot[0].itemId == "390"
    check coal.xp >= 3
    var rng2 = initCompatRandom(10)
    let ore = breakVolcanoStone("843", rng2, 1)
    check ore.loot.len >= 1 and ore.loot[0].itemId == "848"
    check ore.xp == 12
    var rng3 = initCompatRandom(10)
    let gold = breakVolcanoStone("VolcanoGoldNode", rng3, 1)
    check gold.loot[0].itemId == "384"
    check gold.xp == 18
    var rng4 = initCompatRandom(10)
    let coalNode = breakVolcanoStone("VolcanoCoalNode0", rng4, 1)
    check coalNode.loot[0].itemId == "382"
    check coalNode.xp == 10

  test "stone 44 is rerolled into an even gem id first":
    for seed in 0'i32 .. 20'i32:
      var rng = initCompatRandom(seed)
      let drops = breakVolcanoStone("44", rng, 1)
      # Every possible reroll is a gem handled by the local table.
      check drops.xp > 0

  test "professions add ore like vanilla":
    var rng = initCompatRandom(21)
    let plain = breakVolcanoStone("849", rng, 1)
    var rng2 = initCompatRandom(21)
    let miner = breakVolcanoStone("849", rng2, 1, professions = [18])
    var plainCount = 0
    for entry in plain.loot:
      if entry.itemId == "378": plainCount += entry.count
    var minerCount = 0
    for entry in miner.loot:
      if entry.itemId == "378": minerCount += entry.count
    check minerCount == plainCount + 1

  test "volcano barrel loot is deterministic and well barrel is special":
    let a = rollVolcanoBarrelLoot(10, 12, 3)
    let b = rollVolcanoBarrelLoot(10, 12, 3)
    check a.loot == b.loot
    check a.spawnDwarvishSentry == b.spawnDwarvishSentry
    check a.requestLimitedNuts == b.requestLimitedNuts
    let well = rollVolcanoBarrelLoot(34, 20, 3, wellLevel5 = true)
    check well.special851Quality2
    check well.loot.len == 0

  test "breaking an object removes it and returns its loot":
    var floor = VolcanoFloor(state: initVolcanoState(1))
    floor.entities.objects = @[
      VolcanoObject(x: 3, y: 4, kind: vokStone, id: "845"),
      VolcanoObject(x: 5, y: 6, kind: vokBarrel, id: "VolcanoBarrel")]
    var rng = initCompatRandom(31)
    let stone = breakVolcanoObject(floor, 3, 4, rng)
    check stone.broke and stone.itemId == "845"
    check stone.loot.len >= 1
    check floor.entities.objects.len == 1
    let barrel = breakVolcanoObject(floor, 5, 6, rng, daysPlayed = 2)
    check barrel.broke and barrel.itemId == "VolcanoBarrel"
    check floor.entities.objects.len == 0
    # Nothing left on that tile.
    check not breakVolcanoObject(floor, 5, 6, rng).broke

suite "wave13 volcano: lava and transitions":
  test "lava is impassable water, cooled lava is walkable":
    check not volcanoLavaIsPassable(vpLava, cooled = false)
    check volcanoLavaIsPassable(vpLava, cooled = true)
    check volcanoLavaIsPassable(vpFloor, cooled = false)

  test "floor entry/exit targets":
    check volcanoEntryTarget(0) == "IslandNorth"
    check volcanoEntryTarget(4) == "VolcanoDungeon3"
    check volcanoExitTarget(4) == "VolcanoDungeon5"
    check volcanoExitTarget(9) == "Caldera"
    check volcanoNextLevel(4) == some(5)
    check volcanoNextLevel(9).isNone
    check volcanoPreviousLevel(4) == some(3)
    check volcanoPreviousLevel(0).isNone

suite "wave13 volcano: full floor without out-of-bounds":
  test "generated monsters and objects stay addressable":
    let layout = makeLayout()
    var floor = generateVolcanoContents(layout, 3, 777, averageDailyLuck = 0.1)
    var rng = initCompatRandom(42)
    for monster in floor.entities.monsters:
      # Lava Lurks may be nudged up to 10 tiles from their spawn marker
      # (VolcanoDungeon.cs:1459-1473); nothing should crash reading the map.
      discard layout.pixelKindAt(monster.x, monster.y)
      let data = parseMonsterData(
        "10/2/0/0/false/0/378 1/0/0.0/3/2/0.0/false/3/Monster")
      var m = initVolcanoMonster(monster.kind, data, monster.x, monster.y, rng)
      discard takeVolcanoMonsterDamage(m, 5, false, 0.0, rng)
    # Break every generated object at its own tile.
    let objects = floor.entities.objects
    for obj in objects:
      discard breakVolcanoObject(floor, obj.x, obj.y, rng)
    check floor.entities.objects.len == 0

  test "a floor still fits the command budget":
    let layout = makeLayout()
    let floor = generateVolcanoContents(layout, 3, 777)
    check volcanoDrawStats(floor).totalQuads < 8192
