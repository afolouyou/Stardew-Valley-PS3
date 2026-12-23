## Skill progression shared by every skill (Farmer.cs:3027-3137).
##
## Vanilla keeps the five skill XP values in `experiencePoints`
## (NetArray<int, NetInt>(6), Farmer.cs:211): index 0 farming, 1 fishing,
## 2 foraging, 3 mining, 4 combat, 5 mastery. Each skill has its own level
## NetInt and the same cumulative threshold table
## (Farmer.getBaseExperienceForLevel, Farmer.cs:3121-3137). Luck has no XP:
## its level only comes from professions, rings and buffs (Farmer.cs:1615).
##
## This module is pure (model + stdlib only). The save layer maps the XP to the
## XML array and the host wires real actions to `gainExperience`.

import std/[math, sets, strutils]
import ./[mastery, model]

type
  SkillKind* = enum
    skFarming, skFishing, skForaging, skMining, skCombat, skLuck

const
  MaxSkillLevel* = 10
  ## Farmer.getBaseExperienceForLevel (Farmer.cs:3121-3137), index = level-1.
  SkillLevelXp* = [100, 380, 770, 1300, 2150, 3300, 4800, 6900, 10000, 15000]
  SkillNames* = ["Farming", "Fishing", "Foraging", "Mining", "Combat", "Luck"]

proc skillName*(kind: SkillKind): string =
  SkillNames[ord(kind)]

proc xpIndex*(kind: SkillKind): int =
  ## Position in Farmer.experiencePoints, or -1 for luck (no XP slot).
  case kind
  of skFarming: 0
  of skFishing: 1
  of skForaging: 2
  of skMining: 3
  of skCombat: 4
  of skLuck: -1

proc skillFromIndex*(index: int): SkillKind =
  ## Inverse of xpIndex; index 5 (mastery) and out-of-range map to skLuck,
  ## the slot that never gains XP.
  case index
  of 0: skFarming
  of 1: skFishing
  of 2: skForaging
  of 3: skMining
  of 4: skCombat
  else: skLuck

proc levelForXp*(xp: int): int =
  ## Highest level whose threshold the XP reached (0 below level 1).
  result = 0
  for level, threshold in SkillLevelXp:
    if xp >= threshold:
      result = level + 1

proc xpForLevel*(level: int): int =
  ## Farmer.getBaseExperienceForLevel: cumulative XP needed for `level`, or
  ## -1 above level 10 (Farmer.cs:3121-3137).
  if level >= 1 and level <= MaxSkillLevel:
    SkillLevelXp[level - 1]
  else:
    -1

proc xpForNextLevel*(xp: int): int =
  ## XP still missing for the next level, 0 at level 10.
  let level = levelForXp(xp)
  if level >= MaxSkillLevel: 0
  else: SkillLevelXp[level] - xp

proc levelProgress*(xp: int): tuple[intoLevel, span: int] =
  ## XP earned inside the current level and the width of that level's band,
  ## both measured against Farmer.getBaseExperienceForLevel's cumulative
  ## table (Farmer.cs:3121-3137). At level 10 the band is (0, 0): the caller
  ## shows MAX instead of a bar. Level 0 starts at 0 XP.
  let level = levelForXp(xp)
  if level >= MaxSkillLevel:
    return (0, 0)
  let base = if level == 0: 0 else: SkillLevelXp[level - 1]
  (xp - base, SkillLevelXp[level] - base)

proc xpOf*(farmer: FarmerState, kind: SkillKind): int =
  case kind
  of skFarming: farmer.farmingXp
  of skFishing: farmer.fishingExperience
  of skForaging: farmer.foragingXp
  of skMining: farmer.miningXp
  of skCombat: farmer.combatXp
  of skLuck: 0

proc setXp*(farmer: var FarmerState, kind: SkillKind, value: int) =
  case kind
  of skFarming: farmer.farmingXp = value
  of skFishing: farmer.fishingExperience = value
  of skForaging: farmer.foragingXp = value
  of skMining: farmer.miningXp = value
  of skCombat: farmer.combatXp = value
  of skLuck: discard

proc levelOf*(farmer: FarmerState, kind: SkillKind): int =
  case kind
  of skFarming: farmer.farmingLevel
  of skFishing: farmer.fishingLevel
  of skForaging: farmer.foragingLevel
  of skMining: farmer.miningLevel
  of skCombat: farmer.combatLevel
  of skLuck: farmer.luckLevel

proc unlockConditionMet*(condition: string, farmer: FarmerState): bool =
  ## Data/CraftingRecipes / CookingRecipes unlock conditions the port can
  ## evaluate: "s <skill> <level>" (a skill level) and "p <professionId>"
  ## (a chosen profession). Empty means always unlocked; anything else
  ## (mail, events, ...) stays locked, the same fail-closed rule as vanilla's
  ## GameStateQuery.
  let parts = condition.splitWhitespace()
  if parts.len == 0 or condition == "null":
    return true
  case parts[0].toLowerAscii
  of "s":
    if parts.len < 3:
      return false
    let skill = case parts[1].toLowerAscii
      of "farming": skFarming
      of "fishing": skFishing
      of "foraging": skForaging
      of "mining": skMining
      of "combat": skCombat
      else: skLuck
    if skill == skLuck:
      return false
    var required = 0
    try:
      required = parseInt(parts[2])
    except ValueError:
      return false
    levelOf(farmer, skill) >= required
  of "p":
    if parts.len < 2:
      return false
    try:
      parseInt(parts[1]) in farmer.professions
    except ValueError:
      false
  else:
    false

proc setLevel*(farmer: var FarmerState, kind: SkillKind, value: int) =
  case kind
  of skFarming: farmer.farmingLevel = value
  of skFishing: farmer.fishingLevel = value
  of skForaging: farmer.foragingLevel = value
  of skMining: farmer.miningLevel = value
  of skCombat: farmer.combatLevel = value
  of skLuck: farmer.luckLevel = value

proc gainExperience*(farmer: var FarmerState, kind: SkillKind,
                     amount: int): seq[int] =
  ## Farmer.gainExperience (Farmer.cs:3027-3095) for one skill. Returns every
  ## level newly reached, in order, and queues the 5/10 milestones for the
  ## end-of-night LevelUpMenu (Farmer.newLevels, Farmer.cs:203, :3087).
  ## Luck and the mastery slot never gain XP (which == 5 returns early).
  if kind == skLuck or amount <= 0:
    return
  let oldLevel = farmer.levelOf(kind)
  let newXp = farmer.xpOf(kind) + amount
  farmer.setXp(kind, newXp)
  let newLevel = levelForXp(newXp)
  # Farmer.gainExperience feeds mastery XP before the regular level check
  # (Farmer.cs:3036-3043), from the pre-gain Level. The mastery counter lives
  # in the generic stats table, so the save layer round-trips it unchanged.
  discard farmer.playerStats.addMasteryExp(ord(kind), amount,
    farmerLevel(farmer.farmingLevel, farmer.fishingLevel, farmer.foragingLevel,
                farmer.combatLevel, farmer.miningLevel, farmer.luckLevel))
  if newLevel <= oldLevel:
    return
  farmer.setLevel(kind, newLevel)
  for level in oldLevel + 1 .. newLevel:
    result.add level
    if level == 5 or level == 10:
      farmer.pendingLevelUps.add (skill: ord(kind), level: level)

proc takePendingLevelUp*(farmer: var FarmerState):
    tuple[skill, level: int] =
  ## Pops the oldest queued level-up, or (-1, 0) when none is waiting.
  if farmer.pendingLevelUps.len == 0:
    return (skill: -1, level: 0)
  result = farmer.pendingLevelUps[0]
  farmer.pendingLevelUps.delete(0)

proc skillXpSummary*(farmer: FarmerState): string =
  ## Compact "Farming 3 (120 XP)" style line used by tests and debug text.
  result = ""
  for kind in SkillKind:
    if kind == skLuck:
      continue
    if result.len > 0:
      result.add "  "
    result.add kind.skillName & " " & $farmer.levelOf(kind) & " (" &
      $farmer.xpOf(kind) & " XP)"

proc farmingXpForHarvest*(price: int): int =
  ## Crop.cs:693: (int)Math.Round(16 * ln(0.018 * price + 1)).
  if price <= 0:
    return 0
  int(round(16.0 * ln(0.018 * float64(price) + 1.0)))
