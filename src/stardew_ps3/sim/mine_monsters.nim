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
    ## Frost area (40-79) roster, MineShaft.cs:4142-4186.
    mkDustSpirit
    mkSkeleton
    mkGhost
    ## Lava area (80-119) roster, MineShaft.cs:4188-4222.
    mkMetalHead
    mkShadowBrute
    mkShadowShaman
    mkLavaCrab
    mkSquidKid
    ## Shared by the difficulty branch (MineShaft.cs:4178-4186).
    mkLeaper

  MonsterSpawn* = object
    ## One monster placed on a generated mine floor.
    kind*: MonsterKind
    ## Data/Monsters key when it differs from monsterDataName(kind, level).
    ## Skull Cavern reuses a ported AI for creatures whose own AI is not
    ## ported yet (sim/skull_cavern); the host looks stats and the atlas sheet
    ## up by this name. Empty means "derive from kind and level".
    dataName*: string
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
  of mkDustSpirit: "Dust Spirit"
  of mkSkeleton: "Skeleton"
  of mkGhost: "Ghost"
  of mkMetalHead: "Metal Head"
  of mkShadowBrute: "Shadow Brute"
  of mkShadowShaman: "Shadow Shaman"
  of mkLavaCrab: "Lava Crab"
  of mkSquidKid: "Squid Kid"
  of mkLeaper: "Leaper"

proc monsterKindTracked*(rng: var CompatRandom, level: int,
                         distanceFromStart: float64,
                         area: int,
                         ghostAdded: var bool,
                         diggable = false,
                         additionalDifficulty = 0,
                         mustKillAllMonsters = false,
                         isDarkArea = false,
                         hasBackTile = true,
                         hasFrontTile = false): MonsterKind =
  ## MineShaft.getMonsterForThisLevel (:4029-4349), regular-mine branches.
  ##
  ## Every `nextDouble`/`nextInt` below is one `mineRandom` draw in vanilla and
  ## is kept in the same order, including draws whose branch returns nothing.
  ## `area` is MineShaft.getMineArea(): 0/10 for levels 1-39, 40 for 40-79,
  ## 80 for 80-119. Only the 121+ Skull Cavern and Quarry branches are omitted
  ## (out of scope). `ghostAdded` is the per-level field at MineShaft.cs:94,
  ## reset in populateLevel (:1328).
  if area == 40:
    # MineShaft.cs:4142-4186.
    if level >= 70 and (rng.nextDouble() < 0.75 or additionalDifficulty > 0):
      if rng.nextDouble() < 0.75 or additionalDifficulty <= 0:
        if additionalDifficulty > 0:
          discard rng.nextBool()      # Skeleton(vector, hard)
        return mkSkeleton
      return mkBat
    if rng.nextDouble() < 0.3:
      discard rng.nextDouble()        # DustSpirit(vector, hard)
      return mkDustSpirit
    if rng.nextDouble() < 0.3 and distanceFromStart > 10.0:
      return mkBat
    if not ghostAdded and level > 50 and rng.nextDouble() < 0.3 and
       distanceFromStart > 10.0:
      ghostAdded = true
      return mkGhost
    if additionalDifficulty > 0:
      if rng.nextDouble() < 0.01:
        return mkRockCrab
      if level >= 50:
        return mkLeaper
      if rng.nextDouble() < 0.7:
        return mkGrub
      return mkGreenSlime
  elif area == 80:
    # MineShaft.cs:4188-4222.
    if isDarkArea and rng.nextDouble() < 0.25:
      return mkBat
    if rng.nextDouble() < (if additionalDifficulty > 0: 0.05 else: 0.15):
      return mkGreenSlime
    if rng.nextDouble() < 0.15:
      return mkMetalHead
    if rng.nextDouble() < 0.25:
      return mkShadowBrute
    if additionalDifficulty > 0 and rng.nextDouble() < 0.25:
      return mkShadowShaman
    if rng.nextDouble() < 0.25:
      return mkShadowShaman
    if rng.nextDouble() < 0.25:
      return mkLavaCrab
    if rng.nextDouble() < 0.2 and distanceFromStart > 8.0 and level >= 90 and
       hasBackTile and not hasFrontTile:
      return mkSquidKid
  else:
    # MineShaft.cs:4080-4141, area 0/10 branch (levels 1-39).
    if rng.nextDouble() < 0.25 and not mustKillAllMonsters:
      discard rng.nextInt(4)           # new Bug(vector, mineRandom.Next(4), this)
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
    if level <= 40:
      if rng.nextDouble() < 0.1 and distanceFromStart > 10.0:
        return mkBat
      if additionalDifficulty > 0 and rng.nextDouble() < 0.1:
        return mkGhost
      return mkRockGolem
  # Shared fallback after every area branch (MineShaft.cs:4348).
  mkGreenSlime

proc monsterKindForThisLevel*(rng: var CompatRandom, level: int,
                              distanceFromStart: float64,
                              diggable = false,
                              additionalDifficulty = 0,
                              mustKillAllMonsters = false,
                              area = 0,
                              ghostAdded = false,
                              isDarkArea = false,
                              hasBackTile = true,
                              hasFrontTile = false): MonsterKind =
  ## Convenience wrapper without the per-level ghost flag; callers that spawn a
  ## whole floor use monsterKindTracked so at most one Ghost appears.
  var ghost = ghostAdded
  monsterKindTracked(rng, level, distanceFromStart, area, ghost, diggable,
                     additionalDifficulty, mustKillAllMonsters, isDarkArea,
                     hasBackTile, hasFrontTile)
