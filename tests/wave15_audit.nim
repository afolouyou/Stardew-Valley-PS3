## Wave 15 - final fidelity audit lane.
##
## Regression pins for the small combat fixes made while checking the port
## against the 1.6.15 decompilation.

import std/unittest

import stardew_ps3/sim/[combat, rng, weapon_data]

proc swordFixture(): WeaponData =
  WeaponData(minDamage: 2, maxDamage: 5, kind: wtStabbingSword,
             knockback: 1.0, critChance: 0.1, critMultiplier: 3.0)

proc expectedCrit(seed: int, weapon: WeaponData, luckLevel: int): bool =
  ## Replays the RNG draws resolveWeaponHit makes before the crit roll:
  ## two trajectory jitters (Utility.getAwayFromPlayerTrajectory), the damage
  ## roll, then the crit NextDouble.
  var probe = initCompatRandom(int32(seed))
  discard probe.nextInt(-20, 20)
  discard probe.nextInt(-20, 20)
  discard probe.nextInt(int32(weapon.minDamage), int32(weapon.maxDamage + 1))
  let roll = probe.nextDouble()
  var critChance = weapon.critChance
  if weapon.kind == wtDagger:
    # MeleeWeapon.DoDamage (MeleeWeapon.cs:1367-1377).
    critChance = (critChance + 0.005) * 1.12
  # critChanceMultiplier = 1.0, no Scout.
  critChance *= 2.0
  # GameLocation.damageMonster (GameLocation.cs:4716-4720): the luck bonus is
  # derived from the already-modified chance.
  critChance += float64(luckLevel) * (critChance / 40.0)
  roll < critChance

suite "wave15 audit - combat fidelity":
  test "dagger crit bonus and luck ordering match the decompilation":
    var daggerOnlySeed = false
    for seed in 1 .. 200:
      var sword = swordFixture()
      var dagger = sword
      dagger.kind = wtDagger
      let expectSword = expectedCrit(seed, sword, 20)
      let expectDagger = expectedCrit(seed, dagger, 20)
      var health = 100
      var swordRng = initCompatRandom(int32(seed))
      let hit = resolveWeaponHit(
        swordRng, sword, health, 0, 0.0,
        monsterX = 200, monsterY = 100, playerX = 100, playerY = 100,
        facing = 1, luckLevel = 20, critChanceMultiplier = 1.0)
      check hit.critical == expectSword
      var healthDagger = 100
      var daggerRng = initCompatRandom(int32(seed))
      let hitDagger = resolveWeaponHit(
        daggerRng, dagger, healthDagger, 0, 0.0,
        monsterX = 200, monsterY = 100, playerX = 100, playerY = 100,
        facing = 1, luckLevel = 20, critChanceMultiplier = 1.0)
      check hitDagger.critical == expectDagger
      if expectDagger and not expectSword:
        daggerOnlySeed = true
    # The dagger bonus must actually change an outcome somewhere in the
    # sampled seeds, otherwise the test would pass with the old formula too.
    check daggerOnlySeed
