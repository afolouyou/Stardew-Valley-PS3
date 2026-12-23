## Wave 18: trinket shots inside the Volcano.
##
## tickTrinketEffects used to target only the mine's monster list, so the
## Magic Quiver / Ice Orb never fired on a Volcano floor even though the
## VolcanoDungeon is the active location there (Utility.findClosestMonsterWithinRange
## walks Game1.currentLocation.monsters). These tests drive the host glue
## directly with the exported globals: a trinket projectile in gMinePlayerProjectiles
## must damage a Volcano monster and an Ice Orb must freeze it (stunMs).

import std/[unittest]

import stardew_ps3/host/locations
import stardew_ps3/sim/[projectiles_player, volcano]

suite "wave18 volcano trinket projectiles":
  test "a Magic Quiver arrow damages a Volcano monster":
    gVolcanoMonsters = @[VolcanoMonsterState(
      kind: vmTigerSlime, health: 20, maxHealth: 20, resilience: 2,
      positionX: 100, positionY: 100, invincibleMs: 0)]
    let box = gVolcanoMonsters[0].volcanoMonsterBox
    gMinePlayerProjectiles = @[PlayerProjectile(
      kind: ppkMagicQuiver, x: float32(box.x + 4), y: float32(box.y + 4),
      damage: 6, pierceLeft: 1, maxDistance: -1, alive: true)]
    updateVolcanoTrinketProjectiles(nil, 16)
    check gVolcanoMonsters.len == 1
    # 6 damage - 2 resilience = 4.
    check gVolcanoMonsters[0].health == 16

  test "an Ice Orb freezes instead of damaging":
    gVolcanoMonsters = @[VolcanoMonsterState(
      kind: vmTigerSlime, health: 20, maxHealth: 20, resilience: 0,
      positionX: 100, positionY: 100)]
    let box = gVolcanoMonsters[0].volcanoMonsterBox
    gMinePlayerProjectiles = @[PlayerProjectile(
      kind: ppkIceOrb, x: float32(box.x + 4), y: float32(box.y + 4),
      damage: 0, freezeMs: 3000, pierceLeft: 1, maxDistance: -1, alive: true)]
    updateVolcanoTrinketProjectiles(nil, 16)
    check gVolcanoMonsters[0].health == 20
    check gVolcanoMonsters[0].stunMs == 3000

  test "a Spiker ignores trinket shots":
    gVolcanoMonsters = @[VolcanoMonsterState(
      kind: vmSpiker, health: 20, maxHealth: 20, resilience: 0,
      positionX: 100, positionY: 100)]
    let box = gVolcanoMonsters[0].volcanoMonsterBox
    gMinePlayerProjectiles = @[PlayerProjectile(
      kind: ppkMagicQuiver, x: float32(box.x + 4), y: float32(box.y + 4),
      damage: 9, pierceLeft: 1, maxDistance: -1, alive: true)]
    updateVolcanoTrinketProjectiles(nil, 16)
    check gVolcanoMonsters[0].health == 20
    gVolcanoMonsters = @[]
