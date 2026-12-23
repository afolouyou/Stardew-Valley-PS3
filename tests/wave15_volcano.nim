## Wave 15: Volcano presentation/runtime closing work.
##
## Covers the pure pieces added this wave:
##   - monster_sprite.monsterFrameRect geometry (shared by mine and volcano);
##   - VolcanoMonsterState.animMs advancing on the AI tick;
##   - Spiker initial direction from the Back-layer dungeon tile
##     (VolcanoDungeon.cs:1504-1513);
##   - Hot Head bomb blast against other monsters, with Spiker and a submerged
##     Lava Lurk immune through the damage path (HotHead.cs:86-97,
##     Spiker.cs:92-95, LavaLurk.cs:250-256).

import std/[math, unittest]
import stardew_ps3/sim/[monster, monster_data, monster_sprite, rng, volcano]
import stardew_ps3/render/volcano_view

const Width = 64
const Height = 64

proc floorLayout(): VolcanoLayout =
  var colors = newSeq[Rgb](Width * Height)
  for i in 0 ..< colors.len:
    colors[i] = (r: 255, g: 255, b: 255)
  decodeLayout(Width, Height, colors)

proc slimeData(): MonsterData =
  parseMonsterData("40/9/0/0/false/0/766 1/2/0.0/3/2/0.0/false/15/Tiger Slime")

proc spikerData(): MonsterData =
  parseMonsterData("20/6/0/0/false/0/378 1/0/0.0/3/2/0.0/false/4/Spiker")

proc lurkData(): MonsterData =
  parseMonsterData("20/5/0/0/false/0/378 1/1/0.0/3/2/0.0/false/7/Lava Lurk")

proc batData(): MonsterData =
  parseMonsterData("20/5/0/0/false/0/378 1/1/0.0/3/2/0.0/false/7/Bat")

suite "wave15 volcano: monster frame geometry":
  test "column clamps to four frames and row clamps to the sheet":
    # A 16 px-wide sheet has four frame columns; column 5 wraps to 1.
    let wrapped = monsterFrameRect(spriteX = 100, spriteY = 200, spriteH = 32,
                                   frameH = 16, column = 5, row = 0)
    check wrapped.x == 100 + 16
    check wrapped.y == 200
    check wrapped.w == MonsterFrameWidth
    check wrapped.h == 16
    # Two rows fit in 32 px; row 9 clamps to row 1.
    let clamped = monsterFrameRect(0, 0, 32, 16, 0, 9)
    check clamped.y == 16
    # A one-row sheet keeps row 0 for every requested row.
    let single = monsterFrameRect(0, 0, 16, 16, 0, 3)
    check single.y == 0

suite "wave15 volcano: animation timer":
  test "the AI tick advances animMs":
    var rng = initCompatRandom(1)
    var m = initVolcanoMonster(vmBat, batData(), 10, 10, rng)
    let before = m.animMs
    var projectiles: seq[MonsterProjectile]
    discard updateVolcanoMonsterAI(m, 16, 20 * 64, 10 * 64, floorLayout(),
                                   rng, projectiles)
    check m.animMs == before + 16

  test "a dead monster does not animate":
    var rng = initCompatRandom(2)
    var m = initVolcanoMonster(vmBat, batData(), 10, 10, rng)
    m.dead = true
    var projectiles: seq[MonsterProjectile]
    discard updateVolcanoMonsterAI(m, 16, 20 * 64, 10 * 64, floorLayout(),
                                   rng, projectiles)
    check m.animMs == 0

suite "wave15 volcano: Spiker initial direction":
  test "Back tile 537/538 -> down, 552/569 -> left, 553/570 -> up, else right":
    check spikerDirectionFromBackTile(volcanoTileIndex(9, 33)) == 2
    check spikerDirectionFromBackTile(volcanoTileIndex(10, 33)) == 2
    check spikerDirectionFromBackTile(volcanoTileIndex(8, 34)) == 3
    check spikerDirectionFromBackTile(volcanoTileIndex(9, 35)) == 3
    check spikerDirectionFromBackTile(volcanoTileIndex(9, 34)) == 0
    check spikerDirectionFromBackTile(volcanoTileIndex(10, 35)) == 0
    check spikerDirectionFromBackTile(0) == 1
    check spikerDirectionFromBackTile(volcanoTileIndex(1, 0)) == 1

suite "wave15 volcano: Hot Head bomb vs monsters":
  test "the blast reaches two tiles and skips dead targets":
    var rng = initCompatRandom(3)
    let bomb = initVolcanoMonster(vmHotHead, batData(), 10, 10, rng)
    var near = initVolcanoMonster(vmTigerSlime, slimeData(), 12, 10, rng)
    var far = initVolcanoMonster(vmTigerSlime, slimeData(), 13, 10, rng)
    check hotHeadBombHitsMonster(bomb, near)
    check not hotHeadBombHitsMonster(bomb, far)
    near.dead = true
    check not hotHeadBombHitsMonster(bomb, near)

  test "Spiker and a submerged Lava Lurk ignore the blast":
    var rng = initCompatRandom(4)
    var spiker = initVolcanoMonster(vmSpiker, spikerData(), 11, 10, rng)
    var lurk = initVolcanoMonster(vmLavaLurk, lurkData(), 11, 10, rng)
    check lurk.submerged
    check takeVolcanoMonsterDamage(spiker, 100, true, 0.0, rng) == -1
    check takeVolcanoMonsterDamage(lurk, 100, true, 0.0, rng) == -1
    check spiker.health == 20

  test "an ordinary monster takes the blast damage":
    var rng = initCompatRandom(5)
    var slime = initVolcanoMonster(vmTigerSlime, slimeData(), 11, 10, rng)
    let before = slime.health
    let dealt = takeVolcanoMonsterDamage(slime, 10, true, 0.0, rng)
    check dealt >= 1
    check slime.health < before

suite "wave15 volcano: sprite frame selection":
  test "frame heights follow the decompiled SpriteHeight":
    check volcanoMonsterFrameHeight(vmLavaLurk) == 16
    check volcanoMonsterFrameHeight(vmHotHead) == 16
    check volcanoMonsterFrameHeight(vmSpiker) == 16
    check volcanoMonsterFrameHeight(vmDwarvishSentry) == 16
    check volcanoMonsterFrameHeight(vmTigerSlime) == 24
    check volcanoMonsterFrameHeight(vmBat) == 24

  test "Lava Lurk shows the emerged row once it leaves the water":
    var m = VolcanoMonsterState(kind: vmLavaLurk, submerged: true,
                                lurkState: vlsSubmerged)
    check volcanoMonsterFrameRow(m) == 0
    m.submerged = false
    m.lurkState = vlsFiring
    check volcanoMonsterFrameRow(m) == 1
    m.lurkState = vlsDiving
    check volcanoMonsterFrameRow(m) == 0

  test "an angry Hot Head uses row 5 (draw adds 80 px)":
    var m = VolcanoMonsterState(kind: vmHotHead)
    check volcanoMonsterFrameRow(m) == 0
    m.angry = true
    check volcanoMonsterFrameRow(m) == 5

  test "a moving Spiker uses row 1":
    var m = VolcanoMonsterState(kind: vmSpiker)
    check volcanoMonsterFrameRow(m) == 0
    m.spikerMoving = true
    check volcanoMonsterFrameRow(m) == 1
