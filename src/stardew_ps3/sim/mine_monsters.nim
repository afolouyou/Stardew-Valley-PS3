## Mine monster roster and spawn selection for the regular mine.
##
## Reference decompilation (read-only):
##   SV/StardewValley.Locations/MineShaft.cs  getMonsterForThisLevel (:4029-4260)
## The MVP covers the area 0/10 branch (:4080-4142) used by levels 1-40.
## additional_difficulty is always 0 in the MVP (MinesDifficulty default), but
## it stays a parameter so the unreachable BlueSquid branch is explicit.

import ./rng

type
  MonsterKind* = enum
    mkGreenSlime
    mkBat
    mkDuggy
    mkBug
    mkGrub
    mkFly
    mkRockCrab
    mkRockGolem
    mkBlueSquid

  MonsterSpawn* = object
    ## One monster placed on a generated mine floor.
    kind*: MonsterKind
    tileX*, tileY*: int
    level*: int

proc slimeDataName*(level: int): string =
  ## GreenSlime constructor (GreenSlime.cs:130-222): the Data/Monsters key
  ## changes with the mine level.
  if level < 40: "Green Slime"
  elif level < 80: "Frost Jelly"
  else: "Sludge"

proc monsterDataName*(kind: MonsterKind, level: int): string =
  ## Data/Monsters key each constructor reads through parseMonsterInfo.
  case kind
  of mkGreenSlime: slimeDataName(level)
  of mkBat: "Bat"
  of mkDuggy: "Duggy"
  of mkBug: "Bug"
  of mkGrub: "Grub"
  of mkFly: "Fly"
  of mkRockCrab: "Rock Crab"
  of mkRockGolem: "Stone Golem"
  of mkBlueSquid: "Blue Squid"

proc monsterKindForThisLevel*(rng: var CompatRandom, level: int,
                              distanceFromStart: float64,
                              diggable = false,
                              additionalDifficulty = 0,
                              mustKillAllMonsters = false): MonsterKind =
  ## MineShaft.getMonsterForThisLevel (:4080-4142), area 0/10 branch, in the
  ## exact draw order. Every `nextDouble` below is a mineRandom draw in vanilla;
  ## the one `nextInt(4)` is the Bug constructor argument (:4082), which is
  ## evaluated before the constructor.
  if rng.nextDouble() < 0.25 and not mustKillAllMonsters:
    discard rng.nextInt(4)             # new Bug(vector, mineRandom.Next(4), this)
    return mkBug
  if level < 15:
    if diggable:
      return mkDuggy
    if rng.nextDouble() < 0.15:
      return mkRockCrab
    return mkGreenSlime
  if level <= 30:
    if diggable:
      return mkDuggy
    if rng.nextDouble() < 0.15:
      return mkRockCrab
    if rng.nextDouble() < 0.05 and distanceFromStart > 10.0 and
       additionalDifficulty <= 0:
      return mkFly
    if rng.nextDouble() < 0.45:
      return mkGreenSlime
    if additionalDifficulty <= 0:
      return mkGrub
    if distanceFromStart > 9.0:
      return mkBlueSquid
    if rng.nextDouble() < 0.01:
      return mkRockGolem
    return mkGreenSlime
  # level <= 40 (levels above 40 belong to the frost area and are out of MVP).
  if rng.nextDouble() < 0.1 and distanceFromStart > 10.0:
    return mkBat
  mkRockGolem
