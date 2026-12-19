## Pure Skull Cavern rules: level layout choice and the area-121 monster
## roster. Presentation-free (imports only rng and mine_monsters), so the host
## tests can exercise it without RSX/audio, like the rest of sim/.
##
## Reference decompilation (read-only):
##   SV/StardewValley.Locations/MineShaft.cs
##     loadLevel layout choice .............. :2714-2760
##     getMonsterForThisLevel area 121 ...... :4222-4260
##
## Determinism note (same engineering decision as sim/mines): vanilla's
## layout pick draws from `mineRandom`, an unseeded `new Random()`
## (MineShaft.cs:77), so the layout of a Skull Cavern floor is not
## reproducible from a save. The port seeds a CompatRandom from the day-save
## stream (Utility.CreateDaySaveRandom) plus the level, and keeps vanilla's
## draw order and rejection rules (no layout shared with the previous floor,
## no multiple of 5, forced treasure room on lucky deep levels).

import ./[rng, mine_monsters]

type
  SkullMonsterPick* = object
    ## One area-121 monster draw. `kind` selects the ported AI/sprite path;
    ## `dataName` is the vanilla Data/Monsters key, so stats and the packed
    ## atlas sheet stay the real creature even when the AI is a proxy.
    kind*: MonsterKind
    dataName*: string

const
  SkullCavernFirstLevel* = 121
    ## MineShaft.getMineArea returns 121 from this level on (:3787-3858).

proc skullCavernLayout*(level: int, daysPlayed: uint32,
                        uniqueIdForThisGame: uint64, previousLayout = -1,
                        dailyLuck = 0.0, luckLevel = 0): int =
  ## MineShaft.loadLevel's Skull Cavern branch (:2720-2750), seeded by the
  ## port. `previousLayout` is the layout of the floor above (-1 at the first
  ## floor); vanilla redraws while it matches. Layouts that are multiples of 5
  ## are redrawn, and levels >= 130 can force the treasure-room layout 10.
  var rng = createDaySaveRandom(daysPlayed, uniqueIdForThisGame,
                                float64(level))
  result = int(rng.nextInt(40))
  var guard = 0
  while result == previousLayout:
    result = int(rng.nextInt(40))
    inc guard
    if guard > 64:
      result = 1
      break
  guard = 0
  while result mod 5 == 0:
    result = int(rng.nextInt(40))
    inc guard
    if guard > 64:
      result = 1
      break
  if level >= 130:
    # num2 = 0.01 + AverageDailyLuck/10 + AverageLuckLevel/100 (:2742-2749).
    let chance = 0.01 + dailyLuck / 10.0 + float64(luckLevel) / 100.0
    if rng.nextDouble() < chance:
      result = 10

proc skullCavernDarkArea*(layout: int): bool =
  ## loadLevel marks the floor dark when the layout is 30-39
  ## (MineShaft.cs:2845-2869, `num % 40 >= 30`).
  layout mod 40 >= 30

proc skullCavernMonsterTracked*(rng: var CompatRandom, level: int,
                                distanceFromStart: float64,
                                mustKillAllMonsters = false,
                                loadedDarkArea = false,
                                hasBackTile = true,
                                hasFrontTile = false,
                                additionalDifficulty = 0): SkullMonsterPick =
  ## MineShaft.getMonsterForThisLevel, area 121 branch (:4222-4260). Every
  ## nextDouble/nextInt is one `mineRandom` draw in the same order as vanilla,
  ## including draws whose branch returns nothing. DesertFestival statue
  ## effects are not modelled (no festival team state in the port) and the
  ## `hard` variant is driven by `additionalDifficulty`.
  if loadedDarkArea:
    if rng.nextDouble() < 0.18 and distanceFromStart > 8.0:
      return SkullMonsterPick(kind: mkGhost, dataName: "Carbon Ghost")
    return SkullMonsterPick(kind: mkShadowBrute, dataName: "Mummy")
  if level mod 20 == 0 and distanceFromStart > 10.0:
    return SkullMonsterPick(kind: mkBat, dataName: "Bat")
  if level mod 16 == 0 and not mustKillAllMonsters:
    discard rng.nextInt(4)          # new Bug(vector, mineRandom.Next(4), this)
    return SkullMonsterPick(kind: mkBug, dataName: "Bug")
  if rng.nextDouble() < 0.33 and distanceFromStart > 10.0:
    if additionalDifficulty <= 0:
      return SkullMonsterPick(kind: mkBat, dataName: "Serpent")
    return SkullMonsterPick(kind: mkBat, dataName: "Royal Serpent")
  if rng.nextDouble() < 0.33 and distanceFromStart > 10.0 and level >= 171:
    return SkullMonsterPick(kind: mkBat, dataName: "Bat")
  if level >= 126 and distanceFromStart > 10.0 and rng.nextDouble() < 0.04 and
     not mustKillAllMonsters:
    return SkullMonsterPick(kind: mkSquidKid, dataName: "Pepper Rex")
  if rng.nextDouble() < 0.33 and not mustKillAllMonsters:
    discard rng.nextInt(4)          # new Bug(vector, mineRandom.Next(4), this)
    return SkullMonsterPick(kind: mkBug, dataName: "Bug")
  if rng.nextDouble() < 0.25:
    return SkullMonsterPick(kind: mkGreenSlime, dataName: slimeDataName(level))
  if level >= 146 and rng.nextDouble() < 0.25:
    return SkullMonsterPick(kind: mkRockCrab, dataName: "Iridium Crab")
  if additionalDifficulty > 0 and rng.nextDouble() < 0.2 and
     distanceFromStart > 8.0 and hasBackTile and not hasFrontTile:
    return SkullMonsterPick(kind: mkSquidKid, dataName: "Squid Kid")
  SkullMonsterPick(kind: mkGreenSlime, dataName: "Big Slime")
