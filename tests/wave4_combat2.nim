## Wave 4 combat lane: monster atlas geometry, frost/lava roster, and mine
## container loot. Host-only, no assets required.

import std/[json, os, tables, unittest]
from stardew_ps3/content/monster_data import
  MonsterAtlas, loadMonsterAtlas, parseMonsterAtlas
import stardew_ps3/content/map
import stardew_ps3/sim/[mine_loot, mine_monsters, mines, model, monster,
                       monster_data, monster_sprite, rng]
import stardew_ps3/render/[mine_view, scene, slots, texture]

proc slimeFixture(): MonsterData =
  parseMonsterData("24/5/0/0/false/1000/766 .75/1/.01/4/2/.00/true/3/Green Slime")

suite "wave 4 combat: monster sprite atlas":
  test "atlas JSON indexes each packed sheet rect":
    let atlas = parseMonsterAtlas("""
      {"texture":"Monsters_atlas","width":512,"height":280,
       "sprites":{"Characters/Monsters/Bat":{"x":320,"y":0,"w":64,"h":112},
                  "Characters/Monsters/Bug":{"x":448,"y":0,"w":64,"h":80}}}""")
    check atlas.width == 512
    check atlas.height == 280
    check atlas.sprites.len == 2
    check atlas.sprites["Characters/Monsters/Bat"].x == 320
    check atlas.sprites["Characters/Monsters/Bug"].h == 80

  test "missing atlas file is an empty index, not an error":
    let atlas = loadMonsterAtlas("/nonexistent/monster_atlas.json")
    check atlas.sprites.len == 0

  test "frame height follows each class's SpriteHeight":
    check monsterFrameHeight(mkBug) == 16          # Bug.cs:38
    check monsterFrameHeight(mkGreenSlime) == 24   # GreenSlime.cs:338
    check monsterFrameHeight(mkBat) == 24          # AnimatedSprite default

  test "four-frame column cycles and trims to the packed rows":
    check monsterFrameColumn(0) == 0
    check monsterFrameColumn(99) == 0
    check monsterFrameColumn(100) == 1
    check monsterFrameColumn(450) == 0
    # A one-row Bug sheet clamps the attack row to row 0.
    let bug = monsterFrame(448, 0, 16, mkBug, masAttack, 200)
    check bug.x == 448 + 2 * 16
    check bug.y == 0
    check bug.w == 16
    check bug.h == 16
    # The slime sheet has more than one row, so attack selects row 1.
    let slime = monsterFrame(0, 0, 280, mkGreenSlime, masAttack, 100)
    check slime.y == 24

  test "flash blinks and death fades":
    check flashVisible(0, 0)
    check flashVisible(450, 0)
    check not flashVisible(450, 80)
    check flashVisible(450, 160)
    check deathAlpha(0) == 255
    check deathAlpha(500) == 255
    check deathAlpha(250) == 127
    check deathAlpha(1) == 0
    check deathAlpha(900) == 255  # clamped to the first frame

suite "wave 4 combat: monster animation timers":
  test "anim, attack and death timers tick on the fixed step":
    var rng = initCompatRandom(1)
    var slime = initMonster(mkGreenSlime, slimeFixture(), 10, 3, 3, rng)
    check slime.animState == masWalk
    slime.updateMonster(100, 200, 200, rng)
    check slime.animMs == 100
    slime.beginAttack()
    check slime.animState == masAttack
    slime.updateMonster(400, 200, 200, rng)
    check slime.animState == masWalk
    slime.beginDeath()
    check slime.animState == masDeath
    let frozenX = slime.positionX
    slime.updateMonster(100, 999, 999, rng)
    check slime.positionX == frozenX

suite "wave 4 combat: frost/lava monster roster":
  test "same seed spawns the same area-40 sequence":
    var first = initCompatRandom(77)
    var second = initCompatRandom(77)
    var ghostA, ghostB = false
    var a, b: seq[MonsterKind]
    for _ in 0 ..< 40:
      a.add monsterKindTracked(first, 60, 20.0, 40, ghostA)
      b.add monsterKindTracked(second, 60, 20.0, 40, ghostB)
    check a == b
    check ghostA == ghostB

  test "ghostAdded allows at most one Ghost per level":
    var rng = initCompatRandom(5)
    var ghostAdded = false
    var ghostCount = 0
    for _ in 0 ..< 400:
      if monsterKindTracked(rng, 60, 20.0, 40, ghostAdded) == mkGhost:
        inc ghostCount
    check ghostAdded
    check ghostCount <= 1

  test "area 80 only returns the lava roster or the shared slime fallback":
    var rng = initCompatRandom(9)
    var ghostAdded = false
    for _ in 0 ..< 80:
      let kind = monsterKindTracked(rng, 95, 20.0, 80, ghostAdded)
      check kind in {mkGreenSlime, mkBat, mkMetalHead, mkShadowBrute,
                     mkShadowShaman, mkLavaCrab, mkSquidKid}

suite "wave 4 combat: mine container loot":
  test "barrel loot is deterministic for a tile/level/day":
    let a = rollBarrelLoot(3, 4, 5, 1, BarrelId)
    let b = rollBarrelLoot(3, 4, 5, 1, BarrelId)
    check a == b

  test "barrel id follows the mine area":
    check barrelIdForArea(0) == BarrelId
    check barrelIdForArea(40) == FrostBarrelId
    check barrelIdForArea(80) == DarkBarrelId

  test "at least one barrel in a run of levels yields loot":
    var anyLoot = false
    for level in 1 .. 20:
      if rollBarrelLoot(1, 2, level, 3).len > 0:
        anyLoot = true
    check anyLoot

  test "a pickaxe hit opens a barrel exactly once":
    var floor = MineFloor(level: 5, containers: @[
      MineContainer(x: 1, y: 1, kind: mcBarrel, itemId: BarrelId, health: 1)])
    let first = floor.breakStoneAt(1, 1, 1'u32, 12345'u64)
    check first.containerBroken
    check floor.containers[0].opened
    let second = floor.breakStoneAt(1, 1, 1'u32, 12345'u64)
    check not second.containerBroken

  test "a chest opens once and returns its contents":
    var floor = MineFloor(level: 10, containers: @[
      MineContainer(x: 2, y: 3, kind: mcChest, itemId: "130")])
    check floor.containerAt(2, 3) == 0
    let loot = floor.openChestAt(2, 3, 1)
    check loot.len > 0
    check floor.openChestAt(2, 3, 1).len == 0

suite "wave 4 combat: mine scene budget":
  test "a full monster floor stays under the 8192 command budget":
    const mapPath = "build/ps3/run/assets/maps/Mine.json"
    const atlasPath = "build/ps3/run/assets/data/monster_atlas.json"
    if not fileExists(mapPath) or not fileExists(atlasPath):
      echo "  [SKIP] staged Mine map or monster atlas missing"
    else:
      let map = loadMap(mapPath)
      let atlas = loadMonsterAtlas(atlasPath)
      # Slot proof: the Mine map uses slots 1..1+sheets-1 and the monster atlas
      # takes slot 7; a generated floor has no NPC list, so NpcSlot is unused.
      check 1 + map.tileSheets.len <= MonsterSlot
      check MonsterSlot == NpcSlot
      var view: FarmView
      for _ in 0 ..< map.tileSheets.len:
        view.mapSlots.add 1
      # Fake resident textures: width/height is all addSprite reads.
      view.bank[1] = Texture(width: 512, height: 512)
      view.bank[ObjectsSlot] = Texture(width: 384, height: 624)
      view.bank[MonsterSlot] = Texture(width: atlas.width,
                                       height: atlas.height)
      var floor = MineFloor(level: 40, area: 40,
                            width: map.width, height: map.height)
      floor.containers.add MineContainer(x: 2, y: 2, kind: mcBarrel,
                                         itemId: BarrelId, health: 3)
      var monsters: seq[MonsterState]
      for i in 0 ..< 30:
        monsters.add MonsterState(
          kind: mkGreenSlime, dataName: "Green Slime", health: 24,
          positionX: float32(3 + (i mod 10) * 2) * 64.0'f32,
          positionY: float32(3 + (i div 10) * 2) * 64.0'f32)
      view.buildMineScene(map, floor, FarmerState(), monsters, atlas)
      echo "  mine floor quads: ", view.quads.len
      check view.quads.len < 8192
