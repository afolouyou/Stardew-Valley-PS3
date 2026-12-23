## Pure melee combat and farmer damage rules for the mine MVP.
##
## Reference decompilation (read-only):
##   SV/StardewValley/GameLocation.cs  damageMonster (:4660-4851)
##   SV/StardewValley.Monsters/Monster.cs  takeDamage (:596-635)
##   SV/StardewValley/Farmer.cs  takeDamage/checkDamage (:7300-7441)
##   SV/StardewValley/Event.cs  MineDeath/HospitalDeath (:216-245)
## No render/ui/platform imports: the host tests drive this module with a
## CompatRandom and plain integers.

import std/[math, options]
import ./[items, profession_effects, rng, weapon_data]

type
  HitResult* = object
    ## One weapon hit against one monster.
    appliedDamage*: int     ## what takeDamage returned; -1 on a miss
    critical*: bool
    missed*: bool
    trajectoryX*, trajectoryY*: float32 ## full away-from-player vector
    knockbackX*, knockbackY*: float32   ## delivered vector (trajectory / 3)

  PlayerDamageResult* = object
    damage*: int
    died*: bool

const
  PlayerInvulnerabilityMs* = 1200  ## Farmer.cs:7357, :7391-7394
  InitialHealth* = 100            ## Farmer.cs:662-664
  InitialMaxHealth* = 100
  DefaultMaxPassOutCost* = 1000    ## LocationContexts.Default.maxPassOutCost

proc awayFromPlayerTrajectory*(rng: var CompatRandom,
                              monsterX, monsterY, playerX, playerY,
                              facing: int): tuple[x, y: float32] =
  ## Utility.getAwayFromPlayerTrajectory (Utility.cs:3953-3980). Facing uses
  ## vanilla's 0=up, 1=right, 2=down, 3=left. The two Next(-20,20) draws are
  ## part of the shared RNG stream and must happen even when the vector is
  ## already non-zero.
  var dx = -(playerX - monsterX)
  var dy = playerY - monsterY
  var x = float32(dx)
  var y = float32(dy)
  if x * x + y * y <= 0.0'f32:
    case facing
    of 3: (x, y) = (-1.0'f32, 0.0'f32)
    of 1: (x, y) = (1.0'f32, 0.0'f32)
    of 0: (x, y) = (0.0'f32, 1.0'f32)
    else: (x, y) = (0.0'f32, -1.0'f32)
  let length = sqrt(x * x + y * y)
  x /= length
  y /= length
  x *= float32(50 + int(rng.nextInt(-20, 20)))
  y *= float32(50 + int(rng.nextInt(-20, 20)))
  (x: x, y: y)

proc resolveWeaponHit*(rng: var CompatRandom, weapon: WeaponData,
                       monsterHealth: var int, monsterResilience: int,
                       monsterMissChance: float64,
                       monsterX, monsterY, playerX, playerY, facing: int,
                       attack = 0, luckLevel = 0,
                       addedPrecision = 0.0,
                       attackMultiplier = 0.0'f32,
                       critChanceMultiplier = 0.0'f32,
                       critPowerMultiplier = 0.0'f32,
                       knockbackMultiplier = 0.0'f32,
                       weaponPrecisionMultiplier = 0.0'f32,
                       professions: Professions = default(Professions),
                       statueBlessing = false,
                       monsterSlipperiness = 2): HitResult =
  ## GameLocation.damageMonster followed by Monster.takeDamage. Draw order is
  ## the vanilla one: trajectory jitter, base damage, critical, then the
  ## monster's miss roll. The caller owns invulnerability and hitbox checks.
  ## The multipliers come from BuffEffects through Farmer's gear/buffs
  ## (MeleeWeapon.cs:1377: min/max * (1 + AttackMultiplier), critChance *
  ## (1 + CriticalChanceMultiplier), critMultiplier * (1 +
  ## CriticalPowerMultiplier), knockback * (1 + KnockbackMultiplier),
  ## precision * (1 + WeaponPrecisionMultiplier)).
  ## statueBlessing is Farmer.hasBuff("statue_of_blessings_5") and
  ## monsterSlipperiness is Monster.Slipperiness (default NetInt(2),
  ## Monster.cs:89); -1 means the monster ignores knockback.
  var trajectory = awayFromPlayerTrajectory(rng, monsterX, monsterY,
                                            playerX, playerY, facing)
  if knockbackMultiplier > 0:
    trajectory.x *= 1.0'f32 + knockbackMultiplier
    trajectory.y *= 1.0'f32 + knockbackMultiplier
  # GameLocation.cs:4698-4701: a monster with Slipperiness == -1 (the armored
  # Bug, Bug.cs:51) is not knocked back. The trajectory jitter above already
  # consumed its RNG draws, exactly like vanilla, so only the vector is zeroed.
  if monsterSlipperiness == -1:
    trajectory = (x: 0.0'f32, y: 0.0'f32)
  result.trajectoryX = trajectory.x
  result.trajectoryY = trajectory.y
  result.appliedDamage = 0

  let minDamage = int(float32(weapon.minDamage) * (1.0'f32 + attackMultiplier))
  let maxDamage = int(float32(weapon.maxDamage) * (1.0'f32 + attackMultiplier))
  var damage = int(rng.nextInt(int32(minDamage), int32(maxDamage + 1)))
  # MeleeWeapon.DoDamage (:1367-1377): daggers add 0.005 and then scale the
  # whole crit chance by 1.12 before buffs are folded in. GameLocation.
  # damageMonster (:4702-4720) then applies the Scout perk and derives the
  # LuckLevel bonus from the already-modified chance, not the raw weapon one.
  var weaponCrit = weapon.critChance
  if weapon.kind == wtDagger:
    weaponCrit += 0.005
    weaponCrit *= 1.12
  # GameLocation.cs:4707-4714: the statue blessing adds a flat 0.1 to the
  # crit chance the weapon already buffed, then Scout scales the total by 1.5.
  # GameLocation.cs:4716-4720 derives the luck bonus from that final value.
  var modifiedCritChance =
    weaponCrit * float64(1.0'f32 + critChanceMultiplier)
  if statueBlessing:
    modifiedCritChance += 0.1
  modifiedCritChance *= professions.critChanceMultiplier()
  let effectiveCritChance =
    modifiedCritChance + float64(luckLevel) * (modifiedCritChance / 40.0)
  result.critical = rng.nextDouble() < effectiveCritChance
  if result.critical:
    damage = int(float64(damage) * weapon.critMultiplier *
                 float64(1.0'f32 + critPowerMultiplier))
  damage = max(1, damage + attack * 3)
  # Fighter/Brute then Desperado (GameLocation.cs:4732-4743), each rounded up
  # for the attack perks and applied only to a critical hit for Desperado.
  let attackPerk = professions.attackDamageMultiplier()
  if attackPerk != 1.0:
    damage = int(ceil(float64(damage) * attackPerk))
  if result.critical:
    damage = int(float64(damage) * professions.critDamageMultiplier())

  var reduced = max(1, damage - monsterResilience)
  let precision = addedPrecision * float64(1.0'f32 + weaponPrecisionMultiplier)
  if rng.nextDouble() < monsterMissChance -
       monsterMissChance * precision:
    result.missed = true
    result.appliedDamage = -1
    return
  monsterHealth -= reduced
  result.appliedDamage = reduced
  result.knockbackX = trajectory.x / 3.0'f32
  result.knockbackY = trajectory.y / 3.0'f32

proc farmerTakeDamage*(rng: var CompatRandom, health: var int,
                       rawDamage: int, defense = 0,
                       invulnerabilityMs: var int,
                       bookDefense = 0): PlayerDamageResult =
  ## Farmer.takeDamage (Farmer.cs:7312-7394). It adds the +-12.5% jitter,
  ## folds in buffs.Defense plus the Book_Defense stat, rolls vanilla's
  ## high-defense reduction, clamps health at 0 and starts the 1200 ms
  ## temporary invulnerability.
  if invulnerabilityMs > 0 or rawDamage <= 0:
    return
  var damage = rawDamage
  damage += int(rng.nextInt(int32(min(-1, -(damage div 8))),
                            int32(max(1, damage div 8))))
  var effectiveDefense = defense + bookDefense
  if float32(effectiveDefense) >= float32(damage) * 0.5'f32:
    # Farmer.cs:7315-7318: defense >= half the damage gets a random 0-20%
    # haircut. The Next(3) draw is part of the shared stream.
    effectiveDefense -= int(float32(effectiveDefense) *
                            float32(rng.nextInt(3)) / 10.0'f32)
  damage = max(1, damage - effectiveDefense)
  health = max(0, health - damage)
  invulnerabilityMs = PlayerInvulnerabilityMs
  result.damage = damage
  result.died = health <= 0

proc contactDamage*(rng: var CompatRandom, damageToFarmer: int): int =
  ## Farmer.checkDamage (Farmer.cs:7416-7441): the monster's damage +-25%,
  ## minimum 1, before takeDamage's own jitter.
  max(1, damageToFarmer +
      int(rng.nextInt(int32(-(damageToFarmer div 4)),
                      int32(damageToFarmer div 4))))

proc tickInvulnerability*(invulnerabilityMs: var int, elapsedMs: int) =
  ## Farmer.cs:8465-8488 decrements the timer on update.
  if invulnerabilityMs > 0:
    invulnerabilityMs = max(0, invulnerabilityMs - elapsedMs)

proc mineDeathMoneyLoss*(rng: var CompatRandom, money: int,
                         luckLevel = 0): int =
  ## Event.MineDeath (Event.cs:216-231): Next(money/40, money/8), cap 15000,
  ## luck reduction, then truncate to hundreds.
  var loss = int(rng.nextInt(int32(money div 40), int32(money div 8)))
  loss = min(loss, 15000)
  loss -= int(float64(luckLevel) * 0.01 * float64(loss))
  loss -= loss mod 100
  max(0, loss)

proc hospitalDeathCost*(money: int): int =
  ## Event.HospitalDeath (Event.cs:234-245): up to 1000.
  min(1000, money)

proc loseItemsOnDeath*(inventory: var Inventory, rng: var CompatRandom,
                       luckLevel = 0, dailyLuck = 0.0): int =
  ## Farmer.LoseItemsOnDeath (Farmer.cs:3272-3296). Iterates from the last
  ## slot down, drops at most three. Tool/weapon loss flags are not modelled;
  ## tools are treated as not losable, ordinary items as losable.
  let chance = 0.22 - float64(luckLevel) * 0.04 - dailyLuck
  for index in countdown(inventory.slots.high, 0):
    if inventory.slots[index].isSome:
      let item = inventory.slots[index].get
      let losable = item.itemType notin
        ["Hoe", "Axe", "Pickaxe", "WateringCan", "FishingRod", "Pan",
         "Shears", "MilkPail", "Wand"]
      if losable and rng.nextDouble() < chance:
        inventory.slots[index] = none(ItemStack)
        inc result
        if result == 3:
          break

proc passOutCost*(money, maxPassOutCost = DefaultMaxPassOutCost): int =
  ## Farmer.performPassoutWarp (Farmer.cs:5871-5918): min(context cap,
  ## money/10).
  max(0, min(maxPassOutCost, money div 10))

proc combatLevelForXp*(xp: int): int =
  ## Farmer.getBaseExperienceForLevel (Farmer.cs:3109-3135): level N needs
  ## the cumulative table below. Levels are 0-based here; the mine MVP caps at
  ## level 10 like the vanilla skill.
  const thresholds = [100, 380, 770, 1300, 2150, 3300, 4800, 6900, 10000,
                      15000]
  result = 0
  for threshold in thresholds:
    if xp >= threshold:
      inc result

proc maxHealthForCombatLevel*(combatLevel: int): int =
  ## LevelUpMenu.cs:382-409 for the mine MVP: 100 + 5 per combat level except
  ## 5 and 10, which grant 15 and 25 through professions instead. Professions
  ## are out of scope, so those two levels add nothing here.
  result = InitialMaxHealth
  for level in 1 .. max(0, combatLevel):
    if level == 5:
      continue
    elif level == 10:
      continue
    result += 5
