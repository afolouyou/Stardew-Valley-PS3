## Profession helpers on top of content/professions_data.nim.
##
## Vanilla stores the chosen ids in Farmer.professions (a set-like NetIntList,
## Farmer.cs:229) and checks `professions.Contains(id)` all over the game. The
## pure formulas and every id live in sim/profession_effects.nim; this module
## wraps them for callers that hold a FarmerState and owns choosing a
## profession.

import std/[algorithm, options, sets]
import ../content/professions_data
import ./[items, model, profession_effects]

export profession_effects

proc chooseProfession*(farmer: var FarmerState, id: int): bool =
  ## Adds one profession id. A fresh set is assigned so SaveDocument's
  ## initialState (a shallow FarmerState copy) keeps the old set and the save
  ## layer still sees the change. Immediate perks mirror
  ## LevelUpMenu.getImmediateProfessionPerk (LevelUpMenu.cs:344-363): Fighter
  ## (+15 max health) and Defender (+25).
  if farmer.professions.contains(id):
    return false
  var updated = farmer.professions
  updated.incl id
  farmer.professions = updated
  case id
  of PrFighter: farmer.maxHealth += 15
  of PrDefender: farmer.maxHealth += 25
  else: discard
  farmer.health = farmer.maxHealth
  true

proc choicesFor*(farmer: FarmerState, skill, level: int): (int, int) =
  ## The two LevelUpMenu options, resolved against the level-5 pick.
  professionChoices(skill, level,
                    firstPick = farmer.professions.contains(skill * 6))

proc hasAny*(farmer: FarmerState, ids: openArray[int]): bool =
  for id in ids:
    if farmer.professions.contains(id):
      return true
  false

proc cropValueMultiplier*(farmer: FarmerState): float64 =
  ## Tiller (1) +10% on crop sale price (Object.cs:7292-7300).
  if farmer.professions.contains(PrTiller): 1.10 else: 1.0

proc fishValueMultiplier*(farmer: FarmerState): float64 =
  ## Fisher (6) +25%, Angler (8) +50% (Object.cs:7304-7307).
  if farmer.professions.contains(PrAngler): 1.50
  elif farmer.professions.contains(PrFisher): 1.25
  else: 1.0

proc extraOrePerNode*(farmer: FarmerState): int =
  ## Miner (18): one extra ore per node (GameLocation.cs:14887).
  farmer.professions.extraOrePerNode()

proc geologist*(farmer: FarmerState): bool =
  ## Geologist (19): stone nodes may drop gems, gems may drop in pairs
  ## (GameLocation.cs:15040-15080).
  farmer.professions.hasGeologist()

proc forageQuality*(farmer: FarmerState): int =
  ## Botanist (16): forage is always iridium quality (GameLocation.cs:7973).
  if farmer.professions.hasBotanist(): 4 else: 0

proc attackMultiplier*(farmer: FarmerState): float64 =
  ## Fighter (24) +10%, Brute (26) +15% (GameLocation.cs:4732-4738).
  farmer.professions.attackDamageMultiplier()

proc saleMultiplier*(farmer: FarmerState, item: ItemStack): float64 =
  ## Object.getPriceAfterMultipliers for one farmer (Object.cs:7261-7318).
  farmer.professions.saleMultiplier(item)

proc professionNames*(farmer: FarmerState): seq[string] =
  ## Sorted display names, used by the Skills page.
  var ids: seq[int]
  for id in farmer.professions:
    ids.add id
  ids.sort()
  for id in ids:
    result.add professionName(id)

const
  TrackerProfession* = 17
    ## Foraging level-10 "Tracker" (Farmer.cs:8324, Game1.cs:14569 draws the
    ## off-screen arrows for it).

