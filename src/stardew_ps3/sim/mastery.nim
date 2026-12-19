## Mastery progression. Pure: no render, host or platform imports.
##
## Vanilla tracks mastery XP in the global stats counter "MasteryExp"
## (Farmer.cs:3036-3043, MasteryTrackerMenu.cs:455-465). Once the farmer's
## combined Level reaches 25 every skill XP gain also feeds mastery XP:
##   * Level = (farming + fishing + foraging + combat + mining + luck) / 2
##     (Farmer.cs:1597);
##   * mastery XP = max(1, howMuch) for every skill except farming, which
##     contributes max(1, howMuch / 2) (Farmer.cs:3041);
##   * the five levels unlock at 10k / 25k / 45k / 70k / 100k
##     (MasteryTrackerMenu.cs:441-453);
##   * each level is spent by claiming one skill's reward track
##     (MasteryTrackerMenu.cs:251-309).
##
## The claimed tracks and the spent counter are ordinary stats keys
## ("mastery_<skill>", "masteryLevelsSpent", "trinketSlots"), so the generic
## <stats><Values> round-trip in save_xml already preserves them; this module
## only owns the rules. Reward tables mirror MasteryTrackerMenu's constructor
## (MasteryTrackerMenu.cs:38-148) and claimReward (:251-309).

import std/tables

type
  MasterySkill* = enum
    ## Ordinals are StatKeys.Mastery(skill)'s argument and the five
    ## experiencePoints entries the reward tracks belong to.
    msFarming = 0
    msFishing = 1
    msForaging = 2
    msMining = 3
    msCombat = 4

  MasteryRewardKind* = enum
    mrItem              ## ItemRegistry.Create(id) into the inventory
    mrCraftingRecipe    ## craftingRecipes.TryAdd(id, 0)
    mrPerk              ## passive mastery effect, no item

  MasteryReward* = object
    kind*: MasteryRewardKind
    id*: string          ## qualified item id or recipe name, "" for a perk
    name*: string
    description*: string

  MasteryClaim* = object
    ## Result of spending one mastery level on a skill.
    ok*: bool
    skill*: MasterySkill
    rewards*: seq[MasteryReward]
    trinketSlots*: int   ## new value, only nonzero for the combat track

  MasteryState* = object
    ## Snapshot of the stats keys the HUD and the menu read. Kept as a value
    ## object so render code never touches the mutable stats table.
    exp*: int
    levelsSpent*: int
    claimed*: set[MasterySkill]
    trinketSlots*: int

const
  MasteryExpPerLevel* = 10000
    ## MasteryTrackerMenu.MASTERY_EXP_PER_LEVEL (MasteryTrackerMenu.cs:12).
  MasteryMaxLevel* = 5
  MasteryLevelExp* = [0, 10000, 25000, 45000, 70000, 100000]
    ## getMasteryExpNeededForLevel (MasteryTrackerMenu.cs:441-453), index =
    ## level. Above five the C# switch returns int.MaxValue.
  MasteryRequiredFarmerLevel* = 25
    ## Farmer.cs:3038 `if (Level >= 25)`.

  MasteryExpKey* = "MasteryExp"
  MasteryLevelsSpentKey* = "masteryLevelsSpent"
  TrinketSlotsKey* = "trinketSlots"

proc masteryStatKey*(skill: MasterySkill): string =
  ## StatKeys.Mastery(skill) (StatKeys.cs:186-189).
  "mastery_" & $ord(skill)

proc masteryExpNeededForLevel*(level: int): int =
  ## MasteryTrackerMenu.getMasteryExpNeededForLevel (MasteryTrackerMenu.cs:
  ## 441-453). Negative levels behave like level 0; above five is MaxValue.
  if level <= 0: 0
  elif level <= MasteryMaxLevel: MasteryLevelExp[level]
  else: high(int)

proc currentMasteryLevel*(exp: int): int =
  ## MasteryTrackerMenu.getCurrentMasteryLevel (MasteryTrackerMenu.cs:
  ## 455-465): count how many thresholds the XP reached.
  for level in 1 .. MasteryMaxLevel:
    if exp >= masteryExpNeededForLevel(level):
      inc result

proc masteryLevelsAvailable*(exp, levelsSpent: int): int =
  ## `getCurrentMasteryLevel() - masteryLevelsSpent` (MasteryTrackerMenu.cs:
  ## 177, :284, :528). Negative when a save spent more than it earned.
  currentMasteryLevel(exp) - levelsSpent

proc masteryProgress*(exp: int):
    tuple[current, intoLevel, span: int, ratio: float64] =
  ## The bar's numbers (MasteryTrackerMenu.drawBar, MasteryTrackerMenu.cs:
  ## 469-513): XP inside the current level over the level's span. At level 5
  ## the bar is full.
  result.current = currentMasteryLevel(exp)
  if result.current >= MasteryMaxLevel:
    result.intoLevel = 0
    result.span = 0
    result.ratio = 1.0
    return
  let base = masteryExpNeededForLevel(result.current)
  let next = masteryExpNeededForLevel(result.current + 1)
  result.intoLevel = max(0, exp - base)
  result.span = next - base
  result.ratio =
    if result.span <= 0: 1.0
    else: float64(result.intoLevel) / float64(result.span)

proc masteryXpGain*(which, howMuch: int): int =
  ## Farmer.gainExperience's mastery branch (Farmer.cs:3036-3043). `which` is
  ## the experiencePoints index: 5 (mastery itself) and non-positive gains do
  ## nothing, farming (0) contributes half, everything else in full, and the
  ## Math.Max(1, ...) keeps a 1 XP floor.
  if which == 5 or howMuch <= 0:
    return 0
  if which == 0:
    max(1, howMuch div 2)
  else:
    max(1, howMuch)

proc farmerLevel*(farming, fishing, foraging, combat, mining,
                  luck: int): int =
  ## Farmer.Level (Farmer.cs:1597): the six levels summed and halved with C#
  ## integer division. Negative inputs are not expected but truncate toward
  ## zero exactly like C# (Nim's div does the same for negative values).
  (farming + fishing + foraging + combat + mining + luck) div 2

proc canGainMastery*(farmerLevel: int): bool =
  farmerLevel >= MasteryRequiredFarmerLevel

proc hasMastery*(stats: Table[string, int], skill: MasterySkill): bool =
  ## `who.stats.Get(StatKeys.Mastery(skill)) != 0` (e.g. FishingRod.cs:935).
  stats.getOrDefault(masteryStatKey(skill), 0) != 0

proc masteryState*(stats: Table[string, int]): MasteryState =
  ## Snapshot for the HUD/menu.
  result.exp = stats.getOrDefault(MasteryExpKey, 0)
  result.levelsSpent = stats.getOrDefault(MasteryLevelsSpentKey, 0)
  result.trinketSlots = stats.getOrDefault(TrinketSlotsKey, 0)
  for skill in MasterySkill:
    if hasMastery(stats, skill):
      result.claimed.incl skill

proc addMasteryExp*(stats: var Table[string, int], which, howMuch,
                    farmerLevel: int): bool =
  ## Farmer.gainExperience's mastery branch (Farmer.cs:3036-3043). Returns
  ## true when this gain pushed the player to a new mastery level, which
  ## vanilla answers with the "Mastery_newlevel" toast and "newArtifact"
  ## sound. Does nothing below level 25.
  if not canGainMastery(farmerLevel):
    return false
  let gain = masteryXpGain(which, howMuch)
  if gain <= 0:
    return false
  let before = currentMasteryLevel(stats.getOrDefault(MasteryExpKey, 0))
  stats[MasteryExpKey] = stats.getOrDefault(MasteryExpKey, 0) + gain
  currentMasteryLevel(stats[MasteryExpKey]) > before

proc masteryRewards*(skill: MasterySkill): seq[MasteryReward] =
  ## The reward list built by MasteryTrackerMenu's constructor
  ## (MasteryTrackerMenu.cs:38-148), in the same order. `mrCraftingRecipe`
  ## entries are the rows with myAlternateID == 1 (learned as recipes), the
  ## others are items granted through the inventory, and the final entry is
  ## the passive skill perk (:251-309).
  case skill
  of msFarming:
    @[MasteryReward(kind: mrItem, id: "(W)66", name: "Iridium Scythe",
                    description: "Can harvest any crop."),
      MasteryReward(kind: mrCraftingRecipe, id: "Statue Of Blessings",
                    name: "Statue Of Blessings",
                    description: "A statue that grants a blessing."),
      MasteryReward(kind: mrPerk, name: "Farming Mastery",
                    description: "Golden Animal Crackers can appear.")]
  of msFishing:
    @[MasteryReward(kind: mrItem, id: "(T)AdvancedIridiumRod",
                    name: "Advanced Iridium Rod",
                    description: "An improved iridium rod."),
      MasteryReward(kind: mrItem, id: "(O)ChallengeBait",
                    name: "Challenge Bait",
                    description: "Catch three fish at once."),
      MasteryReward(kind: mrPerk, name: "Fishing Mastery",
                    description: "Golden treasure chests can appear.")]
  of msForaging:
    @[MasteryReward(kind: mrItem, id: "(O)MysticTreeSeed",
                    name: "Mystic Tree Seed",
                    description: "Grows a Mystic Tree."),
      MasteryReward(kind: mrItem, id: "(O)TreasureTotem",
                    name: "Treasure Totem",
                    description: "Digs up treasure."),
      MasteryReward(kind: mrPerk, name: "Foraging Mastery",
                    description: "Mystery Boxes become Golden.")]
  of msMining:
    @[MasteryReward(kind: mrCraftingRecipe, id: "Statue Of The Dwarf King",
                    name: "Statue Of The Dwarf King",
                    description: "A statue that grants a blessing."),
      MasteryReward(kind: mrCraftingRecipe, id: "Heavy Furnace",
                    name: "Heavy Furnace",
                    description: "Smelts faster."),
      MasteryReward(kind: mrPerk, name: "Mining Mastery",
                    description: "Ore nodes drop twice as much.")]
  of msCombat:
    @[MasteryReward(kind: mrCraftingRecipe, id: "Anvil",
                    name: "Anvil", description: "Forge trinkets."),
      MasteryReward(kind: mrCraftingRecipe, id: "Mini-Forge",
                    name: "Mini-Forge", description: "Forge anywhere."),
      MasteryReward(kind: mrPerk, name: "Trinkets",
                    description: "Unlocks a trinket slot.")]

proc claimMastery*(stats: var Table[string, int],
                   skill: MasterySkill): MasteryClaim =
  ## MasteryTrackerMenu.claimReward (MasteryTrackerMenu.cs:251-309) without
  ## the presentation half (sounds, plaques, candles). Requires one unspent
  ## mastery level; the caller grants result.rewards to the inventory or the
  ## recipe book. Combat also sets trinketSlots to 1 (:278).
  result = MasteryClaim(skill: skill, rewards: @[])
  let exp = stats.getOrDefault(MasteryExpKey, 0)
  let spent = stats.getOrDefault(MasteryLevelsSpentKey, 0)
  if masteryLevelsAvailable(exp, spent) <= 0:
    return
  if hasMastery(stats, skill):
    return
  stats[masteryStatKey(skill)] = 1
  stats[MasteryLevelsSpentKey] = spent + 1
  if skill == msCombat:
    stats[TrinketSlotsKey] = 1
    result.trinketSlots = 1
  result.ok = true
  result.rewards = masteryRewards(skill)

# --- Mastery perks consumed by the other systems ---------------------------
#
# Every helper returns the vanilla-neutral value when the track is unclaimed,
# so a caller can fold it in unconditionally.

proc farmingMasteryForageCrackerChance*(stats: Table[string, int],
                                        chanceModifier, luckMultiplier: float64): float64 =
  ## Utility.cs:6444: 0.001 * chanceModifier * luckMultiplier when farming
  ## mastery is claimed, 0 otherwise.
  if hasMastery(stats, msFarming):
    0.001 * chanceModifier * luckMultiplier
  else:
    0.0

proc farmingMasteryMysteryBoxCrackerChance*(stats: Table[string, int]): float64 =
  ## Utility.cs:6634: farming mastery gives a 0.005 chance of a Golden Animal
  ## Cracker from any Mystery Box.
  if hasMastery(stats, msFarming): 0.005 else: 0.0

proc farmingMasteryTreasureCrackerChance*(stats: Table[string, int]): float64 =
  ## FishingRod.cs:2579-2582: 0.05 in fishing treasure.
  if hasMastery(stats, msFarming): 0.05 else: 0.0

proc fishingMasteryGoldenTreasureChance*(stats: Table[string, int],
                                         averageDailyLuck: float64): float64 =
  ## FishingRod.cs:935: golden treasure chance is 0.25 + average daily luck
  ## when fishing mastery is claimed, else 0.
  if hasMastery(stats, msFishing):
    0.25 + averageDailyLuck
  else:
    0.0

proc mysteryBoxId*(stats: Table[string, int]): string =
  ## FishingRod.cs:2577, Pan.cs:232, Tree.cs:702, BreakableContainer.cs:252:
  ## foraging mastery upgrades every Mystery Box drop to a Golden one.
  if hasMastery(stats, msForaging): "(O)GoldenMysteryBox"
  else: "(O)MysteryBox"

proc miningMasteryDropCount*(stats: Table[string, int]): int =
  ## GameLocation.cs:14957-14981: each ore node drops 1, or 2 with mining
  ## mastery.
  if hasMastery(stats, msMining): 2 else: 1

proc combatMasteryTrinketSlots*(stats: Table[string, int]): int =
  ## MasteryTrackerMenu.cs:278: the combat track unlocks one trinket slot.
  if hasMastery(stats, msCombat): 1 else: 0
