## Pure achievement definitions and unlock checks.
##
## Data/Achievements stores one `^`-separated row per achievement index
## (`name^description^secret^prerequisite^sortOrder`, Game1.loadData). The
## actual condition lives in Game1's code, not in the data, so this module
## keeps a small table of the conditions the port can derive from the stats it
## already tracks and leaves the rest locked until something explicit unlocks
## them. No presentation, platform or save dependency: the save layer already
## owns Farmer.achievements as a HashSet[int].

import std/[sets, strutils]

type
  AchievementDef* = object
    index*: int
    name*: string
    description*: string
    secret*: bool
    prerequisite*: int   ## -1 when none
    sortOrder*: int

  AchievementStats* = object
    ## Everything the evaluator may read. Counters that the port does not
    ## track yet stay 0, which keeps their achievements locked.
    totalMoneyEarned*: int64
    maxFriendshipHearts*: int
    friendsAtFiveHearts*: int
    friendsAtTenHearts*: int
    cookingRecipes*: int
    craftingRecipes*: int
    distinctFishCaught*: int
    totalFishCaught*: int
    museumDonations*: int
    museumTotal*: int
    helpWantedCompleted*: int
    houseUpgradeLevel*: int
    bestCropShipped*: int
    moviesSeen*: int
    deepestMineLevel*: int

  AchievementProgress* = object
    index*: int
    name*: string
    description*: string
    unlocked*: bool

proc parseAchievementDef*(index: int, row: string): AchievementDef =
  ## Splits one Data/Achievements row. Missing fields keep their defaults.
  result.index = index
  let parts = row.split('^')
  if parts.len > 0: result.name = parts[0]
  if parts.len > 1: result.description = parts[1]
  if parts.len > 2: result.secret = parts[2].toLowerAscii == "true"
  if parts.len > 3:
    try: result.prerequisite = parseInt(parts[3].strip)
    except ValueError: result.prerequisite = -1
  else:
    result.prerequisite = -1
  if parts.len > 4:
    try: result.sortOrder = parseInt(parts[4].strip)
    except ValueError: result.sortOrder = index
  else:
    result.sortOrder = index

proc requirementMet*(index: int, stats: AchievementStats): bool =
  ## The subset of Game1's achievement checks this port can answer. Anything
  ## not listed returns false (it needs a system the port does not have yet).
  case index
  # Money milestones (Game1.cs achievement checks on totalMoneyEarned).
  of 0: stats.totalMoneyEarned >= 15_000
  of 1: stats.totalMoneyEarned >= 50_000
  of 2: stats.totalMoneyEarned >= 250_000
  of 3: stats.totalMoneyEarned >= 1_000_000
  of 4: stats.totalMoneyEarned >= 10_000_000
  # Friendship milestones.
  of 6: stats.maxFriendshipHearts >= 5
  of 7: stats.maxFriendshipHearts >= 10
  of 9: stats.friendsAtTenHearts >= 8
  of 11: stats.friendsAtFiveHearts >= 4
  of 12: stats.friendsAtFiveHearts >= 10
  of 13: stats.friendsAtFiveHearts >= 20
  # Cooking milestones.
  of 15: stats.cookingRecipes >= 10
  of 16: stats.cookingRecipes >= 25
  # Crafting milestones.
  of 20: stats.craftingRecipes >= 15
  of 21: stats.craftingRecipes >= 30
  # Fishing.
  of 24: stats.distinctFishCaught >= 10
  of 25: stats.distinctFishCaught >= 24
  of 27: stats.totalFishCaught >= 100
  # Museum. Index 5 is "A Complete Collection", 28 the 40-piece milestone
  # (Stats.checkForArchaeologyAchievements, Stats.cs:1127-1139).
  of 5: stats.museumTotal > 0 and stats.museumDonations >= stats.museumTotal
  of 28: stats.museumDonations >= 40
  # Help Wanted.
  of 29: stats.helpWantedCompleted >= 10
  of 30: stats.helpWantedCompleted >= 40
  # House upgrades.
  of 18: stats.houseUpgradeLevel >= 1
  of 19: stats.houseUpgradeLevel >= 2
  # Shipping.
  of 32: stats.bestCropShipped >= 300
  # Movies and mines.
  of 36: stats.moviesSeen >= 1
  of 41: stats.deepestMineLevel >= 120
  else: false

proc prerequisiteMet*(def: AchievementDef, earned: HashSet[int]): bool =
  def.prerequisite < 0 or def.prerequisite in earned

proc evaluate*(defs: seq[AchievementDef], earned: HashSet[int],
               stats: AchievementStats): seq[int] =
  ## Returns the indices that should unlock now, in sort order. An achievement
  ## whose prerequisite is still locked stays locked, matching the chain in
  ## Data/Achievements. The caller adds them to the farmer's set and reports
  ## them; this proc never mutates its inputs.
  var ordered = defs
  for i in 1 ..< ordered.len:
    var j = i
    while j > 0 and (ordered[j].sortOrder < ordered[j - 1].sortOrder or
                     (ordered[j].sortOrder == ordered[j - 1].sortOrder and
                      ordered[j].index < ordered[j - 1].index)):
      swap ordered[j], ordered[j - 1]
      dec j
  var have = earned
  for def in ordered:
    if def.index in have:
      continue
    if not def.prerequisiteMet(have):
      continue
    if requirementMet(def.index, stats):
      have.incl def.index
      result.add def.index

proc progressList*(defs: seq[AchievementDef], earned: HashSet[int]): seq[AchievementProgress] =
  ## Menu rows. Secret achievements that are locked keep their name hidden,
  ## like CollectionsPage: a locked secret row reads "???".
  for def in defs:
    let unlocked = def.index in earned
    result.add AchievementProgress(
      index: def.index,
      name: if def.secret and not unlocked: "???" else: def.name,
      description: if def.secret and not unlocked: "Secret achievement"
                   else: def.description,
      unlocked: unlocked)

proc countUnlocked*(defs: seq[AchievementDef], earned: HashSet[int]): int =
  for def in defs:
    if def.index in earned:
      inc result
