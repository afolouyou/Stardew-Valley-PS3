## Wave 16 - combat fidelity closure (FIDELITY_GAPS M6).
##
## Pins the two GameLocation.damageMonster inputs the port was missing:
## the Statue of Blessings crit bonus (GameLocation.cs:4707-4710) and the
## Slipperiness == -1 knockback cancel (GameLocation.cs:4698-4701).

import std/[sets, unittest]

import stardew_ps3/sim/[buffs, combat, mine_monsters, monster, monster_data,
                       profession_effects, rng, weapon_data]

proc swordFixture(): WeaponData =
  WeaponData(minDamage: 2, maxDamage: 5, kind: wtStabbingSword,
             knockback: 1.0, critChance: 0.05, critMultiplier: 3.0)

proc critRoll(seed: int, weapon: WeaponData): float64 =
  ## Replays the draws before the crit roll: two trajectory jitters
  ## (Utility.getAwayFromPlayerTrajectory) and the damage roll.
  var probe = initCompatRandom(int32(seed))
  discard probe.nextInt(-20, 20)
  discard probe.nextInt(-20, 20)
  discard probe.nextInt(int32(weapon.minDamage), int32(weapon.maxDamage + 1))
  probe.nextDouble()

proc expectedCritChance(weapon: WeaponData, statueBlessing: bool,
                        scout: bool, luckLevel: int,
                        critChanceMultiplier = 0.0'f32): float64 =
  ## MeleeWeapon.DoDamage buffs the weapon chance, then damageMonster adds the
  ## blessing, applies Scout and finally derives the luck bonus.
  var chance = weapon.critChance * float64(1.0'f32 + critChanceMultiplier)
  if statueBlessing:
    chance += 0.1
  if scout:
    chance *= 1.5
  chance + float64(luckLevel) * (chance / 40.0)

proc scoutProfessions(): Professions =
  result.incl PrScout

suite "wave16 combat - damageMonster inputs":
  test "Slipperiness -1 zeroes the trajectory without changing the RNG stream":
    var normalRng = initCompatRandom(11)
    var normalHealth = 100
    let normal = resolveWeaponHit(
      normalRng, swordFixture(), normalHealth, 0, 0.0,
      monsterX = 200, monsterY = 100, playerX = 100, playerY = 100,
      facing = 1, monsterSlipperiness = 2)
    var slipperyRng = initCompatRandom(11)
    var slipperyHealth = 100
    let slippery = resolveWeaponHit(
      slipperyRng, swordFixture(), slipperyHealth, 0, 0.0,
      monsterX = 200, monsterY = 100, playerX = 100, playerY = 100,
      facing = 1, monsterSlipperiness = -1)
    # The away-from-player jitter still ran, so damage, crit and miss match.
    check normal.trajectoryX != 0.0'f32
    check slippery.trajectoryX == 0.0'f32
    check slippery.trajectoryY == 0.0'f32
    check slippery.knockbackX == 0.0'f32
    check slippery.knockbackY == 0.0'f32
    check slippery.appliedDamage == normal.appliedDamage
    check slippery.critical == normal.critical
    check slippery.missed == normal.missed
    check slipperyHealth == normalHealth

  test "statue blessing adds exactly 0.1 crit chance before Scout":
    var blessingChangedOutcome = false
    var scoutOrderingChangedOutcome = false
    for seed in 1 .. 400:
      let weapon = swordFixture()
      let roll = critRoll(seed, weapon)
      let plainChance = expectedCritChance(weapon, false, false, 0)
      let blessedChance = expectedCritChance(weapon, true, false, 0)
      let scoutChance = expectedCritChance(weapon, true, true, 0)
      let wrongScoutOrder = plainChance * 1.5 + 0.1
      if roll >= plainChance and roll < blessedChance:
        blessingChangedOutcome = true
      if roll >= wrongScoutOrder and roll < scoutChance:
        scoutOrderingChangedOutcome = true
      var plainRng = initCompatRandom(int32(seed))
      var plainHealth = 100
      let plain = resolveWeaponHit(
        plainRng, weapon, plainHealth, 0, 0.0,
        monsterX = 200, monsterY = 100, playerX = 100, playerY = 100,
        facing = 1)
      var blessedRng = initCompatRandom(int32(seed))
      var blessedHealth = 100
      let blessed = resolveWeaponHit(
        blessedRng, weapon, blessedHealth, 0, 0.0,
        monsterX = 200, monsterY = 100, playerX = 100, playerY = 100,
        facing = 1, statueBlessing = true)
      var scoutRng = initCompatRandom(int32(seed))
      var scoutHealth = 100
      let scout = resolveWeaponHit(
        scoutRng, weapon, scoutHealth, 0, 0.0,
        monsterX = 200, monsterY = 100, playerX = 100, playerY = 100,
        facing = 1, statueBlessing = true,
        professions = scoutProfessions())
      check plain.critical == (roll < plainChance)
      check blessed.critical == (roll < blessedChance)
      check scout.critical == (roll < scoutChance)
    check blessingChangedOutcome
    check scoutOrderingChangedOutcome

  test "BuffManager exposes the fifth Statue of Blessings buff":
    var manager = initBuffManager()
    check not manager.hasStatueOfBlessingsCrit()
    discard manager.applyBuff(Buff(id: StatueOfBlessingsCritBuff,
                                   durationMs: BuffEndless))
    check manager.hasStatueOfBlessingsCrit()
    var other = initBuffManager()
    discard other.applyBuff(Buff(id: "statue_of_blessings_4",
                                 durationMs: BuffEndless))
    check not other.hasStatueOfBlessingsCrit()

  test "MonsterState carries Slipperiness with the vanilla default":
    var rng = initCompatRandom(1)
    let monster = initMonster(mkBug, MonsterData(health: 10), 1, 0, 0, rng)
    check monster.slipperiness == 2
    var armored = monster
    armored.slipperiness = -1
    check armored.slipperiness == -1
