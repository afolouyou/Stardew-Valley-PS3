## Combined farmer stats: the save's base values plus active buffs and
## equipped gear. Pure: no render, host or platform imports.
##
## Vanilla folds equipment effects into the same BuffEffects object the food
## buffs write to (BuffManager.GetValues, BuffManager.cs:117-149), then exposes
## derived properties on Farmer:
##   * MaxStamina     = max(maxStamina + buffs.MaxStamina, 0)  (Farmer.cs:1842)
##   * MagneticRadius = max(128 + buffs.MagneticRadius, 0)     (Farmer.cs:647, :1650)
##   * LuckLevel      = max(luckLevel + buffs.LuckLevel, 0)    (Farmer.cs:1615)
##   * Attack         = buffs.Attack                           (Farmer.cs:1845)
##   * Immunity       = buffs.Immunity                         (Farmer.cs:1848)
##   * CombatLevel    = max(combatLevel + buffs.CombatLevel, 0)(Farmer.cs:1604)
##   * addedSpeed     = buffs.Speed + Book_Speed/Book_Speed2   (Farmer.cs:1851-1862)
## Defense has no Farmer property; takeDamage reads buffs.Defense directly
## (Farmer.cs:7313). The port keeps these helpers here so movement, food and
## combat share one definition instead of re-deriving the sums.

import std/tables
import ./[buffs, equipment, model]

const
  BaseMagneticRadius* = 128
    ## Farmer.BaseMagneticRadius (Farmer.cs:647).

proc farmerEffects*(farmer: FarmerState): BuffAttributes =
  ## BuffManager.GetValues' sum: every applied buff, then every equipped item
  ## (BuffManager.cs:117-149). Equipment order is Farmer.GetEquippedItems'
  ## (Farmer.cs:4196-4199): hat, shirt, pants, boots, left ring, right ring.
  farmer.buffs.combinedEffects(farmer.equipment.equipmentEffects().attributes)

proc effectiveMaxStamina*(farmer: FarmerState): int =
  ## Farmer.MaxStamina (Farmer.cs:1842); the cast truncates like C#.
  max(0, farmer.maxStamina + int(farmer.farmerEffects().maxStamina))

proc effectiveMagneticRadius*(farmer: FarmerState): int =
  ## Farmer.MagneticRadius (Farmer.cs:647, :1650).
  max(0, BaseMagneticRadius + int(farmer.farmerEffects().magneticRadius))

proc effectiveLuckLevel*(farmer: FarmerState): int =
  ## Farmer.LuckLevel (Farmer.cs:1615).
  max(0, farmer.luckLevel + int(farmer.farmerEffects().luckLevel))

proc effectiveCombatLevel*(farmer: FarmerState): int =
  ## Farmer.CombatLevel (Farmer.cs:1604).
  max(0, farmer.combatLevel + int(farmer.farmerEffects().combatLevel))

proc effectiveAttack*(farmer: FarmerState): int =
  ## Farmer.Attack (Farmer.cs:1845).
  int(farmer.farmerEffects().attack)

proc effectiveDefense*(farmer: FarmerState): int =
  ## Farmer.takeDamage's `buffs.Defense` (Farmer.cs:7313).
  int(farmer.farmerEffects().defense)

proc effectiveImmunity*(farmer: FarmerState): int =
  ## Farmer.Immunity (Farmer.cs:1848).
  int(farmer.farmerEffects().immunity)

proc effectiveSpeedBonus*(farmer: FarmerState): float32 =
  ## Farmer.addedSpeed (Farmer.cs:1851-1862). The port has no horse, so the
  ## riding-horse guard is always true and both speed books count in full.
  result = farmer.farmerEffects().speed
  if farmer.playerStats.getOrDefault("Book_Speed") != 0:
    result += 0.25'f32
  if farmer.playerStats.getOrDefault("Book_Speed2") != 0:
    result += 0.25'f32

proc isFrozen*(farmer: FarmerState): bool =
  ## getMovementSpeed zeroes the step while buff 19 ("Frozen") is applied and
  ## no event is running (Farmer.cs:8078-8081).
  farmer.buffs.isApplied(BuffFrozen)

proc effectiveCritChanceMultiplier*(farmer: FarmerState): float32 =
  ## BuffEffects.CriticalChanceMultiplier (BuffEffects.cs:13-70), consumed by
  ## the weapon critical roll.
  farmer.farmerEffects().criticalChanceMultiplier

proc effectiveCritPowerMultiplier*(farmer: FarmerState): float32 =
  ## BuffEffects.CriticalPowerMultiplier.
  farmer.farmerEffects().criticalPowerMultiplier
