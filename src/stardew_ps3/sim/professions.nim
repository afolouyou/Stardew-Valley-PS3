## Profession helpers on top of content/professions_data.nim.
##
## Vanilla stores the chosen ids in Farmer.professions (a set-like NetIntList,
## Farmer.cs:229) and checks `professions.Contains(id)` all over the game. The
## port already consumes several ids in sim/tools and sim/fishing_flow; this
## module owns choosing a profession and the shared effect helpers so the
## hooks read one place instead of repeating magic numbers.

import std/[algorithm, options, sets]
import ../content/professions_data
import ./model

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
  of 24: farmer.maxHealth += 15
  of 27: farmer.maxHealth += 25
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
  ## Tiller (1) +10% on crop sale price (Object.cs sellToStorePrice).
  if farmer.professions.contains(1): 1.10 else: 1.0

proc fishValueMultiplier*(farmer: FarmerState): float64 =
  ## Fisher (6) +25%, Angler (8) +50% (Object.cs:1099-1120).
  if farmer.professions.contains(8): 1.50
  elif farmer.professions.contains(6): 1.25
  else: 1.0

proc extraOrePerNode*(farmer: FarmerState): int =
  ## Miner (18): one extra ore per node (GameLocation.cs:15060-15090).
  if farmer.professions.contains(18): 1 else: 0

proc geologist*(farmer: FarmerState): bool =
  ## Geologist (19): stone nodes may drop gems, gems may drop in pairs
  ## (GameLocation.cs:15060-15090).
  farmer.professions.contains(19)

proc forageQuality*(farmer: FarmerState): int =
  ## Botanist (16): forage is always iridium quality (GameLocation.cs:7851).
  if farmer.professions.contains(16): 4 else: 0

proc attackMultiplier*(farmer: FarmerState): float64 =
  ## Fighter (24) +10%, Brute (26) +15% (Farmer.cs GetProfessionDamage).
  result = 1.0
  if farmer.professions.contains(24): result += 0.10
  if farmer.professions.contains(26): result += 0.15

proc professionNames*(farmer: FarmerState): seq[string] =
  ## Sorted display names, used by the Skills page.
  var ids: seq[int]
  for id in farmer.professions:
    ids.add id
  ids.sort()
  for id in ids:
    result.add professionName(id)
