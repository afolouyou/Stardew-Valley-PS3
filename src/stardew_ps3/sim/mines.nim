## Pure mine rules for the regular Stardew Valley mine (levels 1-120).
##
## Reference decompilation: SV/StardewValley.Locations/MineShaft.cs (read-only).
## This module is presentation-free: it imports only ./rng, never render/ui/
## platform, so host tests can exercise the whole mine core without RSX/audio.
##
## MVP scope: no monsters, no combat, no special chests, no Skull Cavern
## (121+), no Quarry, no "dangerous" mode and no dark-area lighting. Levels that
## vanilla would turn into "must kill all monsters" are treated as ordinary
## levels, exactly as the MVP cut in docs says (MineShaft.cs:1248-1258 is
## deliberately not applied).
##
## Determinism note (engineering decision): vanilla's populateLevel draws from
## `mineRandom`, which is an unseeded `new Random()` (MineShaft.cs:77), so its
## stone placement is not reproducible from a save. The port seeds a
## CompatRandom from the save's day-save stream plus the level, using the same
## Utility.CreateDaySaveRandom material already used per level at
## MineShaft.cs:2790. Every other rule below keeps vanilla's constants and draw
## order; only the source of the unseeded stream is defined by the port.

import std/[math, options, strutils, tables]
import ./rng
import ./mine_monsters
import ./mine_loot
import ./skull_cavern
export mine_monsters, mine_loot

const
  MineFrostLevel* = 40       ## first frost area level (MineShaft.cs:3787-3858)
  MineLavaLevel* = 80        ## first lava area level
  DesertArea* = 121          ## Skull Cavern area
  MineBottomLevel* = 120     ## bottom of the regular mine
  MineMaxLevel* = 220        ## shaft fall clamp (MineShaft.cs:3017)
  QuarryArea* = 77377        ## Quarry side branch
  MineEntryRoom* = "Mine"    ## lobby location name
  MineShaftPrefix* = "UndergroundMine"

type
  MineTile* = tuple[x, y: int]

  LadderKind* = enum
    lkLadder   ## buildings tile 173
    lkShaft    ## buildings tile 174

  MineObjectKind* = enum
    moStone    ## breakable stone litter (counts toward stonesLeftOnThisLevel)
    moOre      ## ore node placed by getAppropriateOre
    moGem      ## gem/coal node

  MineObject* = object
    x*, y*: int
    itemId*: string
    kind*: MineObjectKind

  GeneratedMineLevel* = object
    ## Pure result of populateLevel's Back-layer core for one level.
    level*: int
    area*: int
    objects*: seq[MineObject]
    stonesLeft*: int
    ladder*: Option[MineTile]
    ladderKind*: LadderKind
    monsters*: seq[MonsterSpawn]

  MineInfo* = object
    ## Saveable per-level counters (MineInfo.cs:3-12).
    platformContainersLeft*: int
    chestsLeft*: int
    coalCartsLeft*: int
    elevator*: int

  MineState* = object
    ## Fields that persist in SaveGame / Farmer.
    mineLevel*: int               ## current shaft level; 0 = lobby (location name is authoritative, MineShaft.cs:364)
    lowestLevelReached*: int      ## SaveGame.mine_lowestLevelReached (SaveGame.cs:179)
    permanentMineChanges*: Table[int, MineInfo] ## SaveGame.mine_permanentMineChanges (SaveGame.cs:177)
    deepestMineLevel*: int        ## Farmer.deepestMineLevel (Farmer.cs:1230-1240)
    timesReachedMineBottom*: int   ## Farmer.timesReachedMineBottom (Farmer.cs:1507-1512)
    chestConsumedLevels*: Table[int, bool] ## Farmer.chestConsumedMineLevels (Farmer.cs:893-894)
    elevatorOpen*: bool           ## MineElevatorMenu is up (runtime only)
    elevatorCursor*: int          ## highlighted row in elevatorFloors

  MineAction* = enum
    maNone
    maElevator        ## tile 112
    maExit            ## tile 115
    maLadderDown      ## tile 173
    maShaftPrompt     ## tile 174
    maCoalCart        ## tile 194
    maChallengeStatue ## tile 284 (Skull Cavern only)

# ---------------------------------------------------------------------------
# Level identity and layout
# ---------------------------------------------------------------------------

proc mineAreaForLevel*(level: int): int =
  ## MineShaft.getMineArea (:3787-3858). The queried level is treated as the
  ## shaft's own mineLevel; :3850 reads the field `mineLevel` rather than the
  ## parameter, which is why 11-29 report area 10 while 30-39 report area 0.
  if level == QuarryArea:
    return QuarryArea
  if level >= 80 and level <= 120:
    return 80
  if level > 120:
    return DesertArea
  if level >= 40:
    return 40
  if level > 10 and level < 30:
    return 10
  0

proc mineLayoutForLevel*(level: int): int =
  ## MineShaft.loadLevel map choice (:2714-2719), regular mine.
  ##   num = (level%40%20 == 0 && level%40 != 0) ? 20 : (level%10 == 0 ? 10 : level)
  ##   num %= 40
  ##   level 120 forces 120
  ## Level 30 does not exist as an asset; the formula never produces it.
  if level == MineBottomLevel:
    return 120
  var num =
    if level mod 40 mod 20 == 0 and level mod 40 != 0:
      20
    elif level mod 10 == 0:
      10
    else:
      level
  num mod 40

proc mineLevelName*(level: int, layout = -1): string =
  ## MineShaft.GetLevelName (:4864-4870).
  if layout >= 0:
    MineShaftPrefix & $level & ":" & $layout
  else:
    MineShaftPrefix & $level

proc parseMineLevelName*(name: string): Option[int] =
  ## Inverse of GetLevelName (:4864-4870), tolerant of the ":layout" suffix
  ## and of case (GetMine uses StartsWithIgnoreCase, :4932).
  let lower = name.toLowerAscii
  if not lower.startsWith(MineShaftPrefix.toLowerAscii):
    return none(int)
  let rest = name.substr(MineShaftPrefix.len)
  let levelPart = rest.split(':')[0]
  try:
    some(parseInt(levelPart))
  except ValueError:
    none(int)

proc isGeneratedLevel*(level: int): bool =
  ## Regular-mine shaft levels generated by `UndergroundMine<level>`. The
  ## Skull Cavern (121+) picks a random layout (:2720-2750) and is out of MVP.
  level >= 1 and level <= MineBottomLevel

# ---------------------------------------------------------------------------
# Tile actions and progression
# ---------------------------------------------------------------------------

proc mineActionForTile*(tileIndex: int, mineLevel: int): MineAction =
  ## MineShaft.checkAction tile switch (:3053-3123).
  case tileIndex
  of 112:
    if mineLevel <= MineBottomLevel: maElevator else: maNone  # :3066-3071
  of 115: maExit                                              # :3073-3081
  of 173: maLadderDown                                        # :3083-3086
  of 174: maShaftPrompt                                       # :3087-3095
  of 194: maCoalCart                                          # :3097-3104
  of 284:
    if mineLevel > MineBottomLevel and mineLevel != QuarryArea: maChallengeStatue
    else: maNone                                             # :3059-3065
  else: maNone

proc initMineInfo*(): MineInfo =
  ## MineInfo field initializers (MineInfo.cs:7-9).
  MineInfo(chestsLeft: 1, coalCartsLeft: 1)

proc initMineState*(): MineState =
  MineState(permanentMineChanges: initTable[int, MineInfo](),
            chestConsumedLevels: initTable[int, bool]())

proc mineInfoAt*(state: MineState, level: int): MineInfo =
  ## Existing entry, or the vanilla default when the level was never touched
  ## (MineShaft.canAdd falls back to `true` for unknown levels, :767-784).
  state.permanentMineChanges.getOrDefault(level, initMineInfo())

proc canAdd*(state: MineState, level, feature, numberSoFar: int): bool =
  ## MineShaft.canAdd (:767-784). feature: 0 platform containers, 1 chests,
  ## 2 coal carts, 3 elevator.
  if state.permanentMineChanges.hasKey(level):
    let info = state.permanentMineChanges[level]
    case feature
    of 0: return info.platformContainersLeft > numberSoFar
    of 1: return info.chestsLeft > numberSoFar
    of 2: return info.coalCartsLeft > numberSoFar
    of 3: return info.elevator == 0
    else: return true
  true

proc updateMineLevelData*(state: var MineState, level, feature: int, amount = 1) =
  ## MineShaft.updateMineLevelData (:786-811).
  if not state.permanentMineChanges.hasKey(level):
    state.permanentMineChanges[level] = initMineInfo()
  case feature
  of 0: state.permanentMineChanges[level].platformContainersLeft += amount
  of 1: state.permanentMineChanges[level].chestsLeft += amount
  of 2: state.permanentMineChanges[level].coalCartsLeft += amount
  of 3: state.permanentMineChanges[level].elevator += amount
  else: discard

const CoalCartItemId* = "382"
  ## Object 382 is Coal; the cart's radial debris is that item.

proc openCoalCart*(state: var MineState, level: int):
    tuple[opened: bool, loot: seq[string]] =
  ## MineShaft tile 194 (MineShaft.cs:3097-3105): play the open/ship sounds,
  ## bump the cart tile, drop six coal debris and consume one cart. A level
  ## whose carts are exhausted (canAdd(2, 0) false) leaves the cart alone.
  if not state.canAdd(level, 2, 0):
    return
  state.updateMineLevelData(level, 2, -1)
  result.opened = true
  for _ in 0 ..< 6:
    result.loot.add CoalCartItemId

proc reachMineLevel*(state: var MineState, level: int) =
  ## loadLevel's bookkeeping (:2936-2943): lowestLevelReached = max(...), and
  ## the elevator is prepared on every 5th level outside Skull Cavern.
  if level == QuarryArea:
    return                       # isSideBranch, :2936/3860-3867
  state.lowestLevelReached = max(state.lowestLevelReached, level)
  state.deepestMineLevel = max(state.deepestMineLevel, level)
  if level mod 5 == 0 and mineAreaForLevel(level) != DesertArea:
    if canAdd(state, level, 3, 0):
      updateMineLevelData(state, level, 3)   # prepareElevator, :2990-2999

proc yearUpdateMineChanges*(state: var MineState) =
  ## MineShaft.yearUpdate (:750-765): drop non-elevator levels and refresh the
  ## platform containers of 5/45/85 every year.
  var kept: Table[int, MineInfo]
  for level, info in state.permanentMineChanges:
    if level <= MineBottomLevel and level mod 5 == 0:
      kept[level] = info
  state.permanentMineChanges = kept
  for level in [5, 45, 85]:
    if state.permanentMineChanges.hasKey(level):
      state.permanentMineChanges[level].platformContainersLeft = 6

proc elevatorFloors*(lowestLevelReached: int): seq[int] =
  ## MineElevatorMenu (:16, :37-53): floor 0 plus every 5 up to
  ## min(lowestLevelReached, 120).
  result = @[0]
  let count = min(lowestLevelReached, MineBottomLevel) div 5
  for i in 1 .. count:
    result.add i * 5

proc elevatorUnlocked*(state: MineState, target: int): bool =
  ## A floor is selectable when it is in the menu list. Floor 0 always exists;
  ## in a shaft it warps back to the lobby (MineElevatorMenu.cs:80-96).
  target in elevatorFloors(state.lowestLevelReached)

proc openElevatorMenu*(state: var MineState) =
  ## Tile 112 opens MineElevatorMenu (MineShaft.cs:3066-3071). The cursor
  ## starts on the shaft's current floor when it is listed, otherwise on 0.
  state.elevatorOpen = true
  state.elevatorCursor = 0
  let floors = elevatorFloors(state.lowestLevelReached)
  for i, floor in floors:
    if floor == state.mineLevel:
      state.elevatorCursor = i
      break

proc closeElevatorMenu*(state: var MineState) =
  state.elevatorOpen = false

proc moveElevatorCursor*(state: var MineState, delta: int) =
  ## D-pad navigation; MineElevatorMenu lays floors out in a grid
  ## (MineElevatorMenu.cs:124-138), one linear row order here.
  if not state.elevatorOpen:
    return
  let floors = elevatorFloors(state.lowestLevelReached)
  if floors.len == 0:
    state.elevatorCursor = 0
    return
  state.elevatorCursor = clamp(state.elevatorCursor + delta, 0, floors.len - 1)

proc selectedElevatorFloor*(state: MineState): Option[int] =
  ## The highlighted floor, when the menu is open and the row still exists.
  if not state.elevatorOpen:
    return none(int)
  let floors = elevatorFloors(state.lowestLevelReached)
  if state.elevatorCursor < 0 or state.elevatorCursor >= floors.len:
    return none(int)
  some(floors[state.elevatorCursor])

proc chooseElevatorFloor*(state: var MineState): Option[int] =
  ## Cross on a row (MineElevatorMenu.cs:80-96): closes the menu and returns
  ## the floor to enter. Rows only ever come from elevatorFloors, so the
  ## lowestLevelReached gate is already applied.
  result = state.selectedElevatorFloor()
  if result.isSome:
    state.elevatorOpen = false

# ---------------------------------------------------------------------------
# Ladder / shaft / fall
# ---------------------------------------------------------------------------

proc shouldCreateLadderOnThisLevel*(level: int): bool =
  ## MineShaft.shouldCreateLadderOnThisLevel (:1974-1981).
  level != MineBottomLevel and level != QuarryArea

proc ladderChance*(stonesLeftAfterBreak: int, luckLevel: int, dailyLuck: float64,
                   noMonsters: bool, dwarfStatueBuff: bool): float64 =
  ## MineShaft.checkStoneForItems (:3625-3633). `stonesLeftAfterBreak` is the
  ## counter AFTER the decrement at :3624. `dailyLuck` is Farmer.DailyLuck.
  result = 0.02 + 1.0 / float64(max(1, stonesLeftAfterBreak)) +
           float64(luckLevel) / 100.0 + dailyLuck / 5.0
  if noMonsters:
    result += 0.04
  if dwarfStatueBuff:
    result *= 1.25

proc rollLadderFromStone*(daysPlayed: uint32, uniqueIdForThisGame: uint64,
                          x, y, level, stonesLeftAfterBreak: int,
                          luckLevel: int, dailyLuck: float64,
                          noMonsters: bool, dwarfStatueBuff: bool,
                          ladderHasSpawned = false,
                          mustKillAllMonsters = false): bool =
  ## MineShaft.checkStoneForItems (:3621-3637). RNG is
  ## CreateDaySaveRandom(x*1000, y, mineLevel) with one NextDouble discarded
  ## before the chance roll.
  if ladderHasSpawned or mustKillAllMonsters or
     not shouldCreateLadderOnThisLevel(level):
    return false
  var rng = createDaySaveRandom(daysPlayed, uniqueIdForThisGame,
                                float64(x * 1000), float64(y), float64(level))
  discard rng.nextDouble()  # :3622
  if stonesLeftAfterBreak != 0:
    if rng.nextDouble() >= ladderChance(stonesLeftAfterBreak, luckLevel,
                                       dailyLuck, noMonsters, dwarfStatueBuff):
      return false
  true

proc rollLadderKind*(rng: var CompatRandom, area: int,
                     mustKillAllMonsters = false): LadderKind =
  ## MineShaft.createLadderDown (:3587-3590): a shaft only in Skull Cavern,
  ## 20% of the time, and only when the level is not a kill-all level.
  if area == DesertArea and not mustKillAllMonsters and rng.nextDouble() < 0.2:
    lkShaft
  else:
    lkLadder

proc rollShaftFall*(mineLevel: int, uniqueIdForThisGame: uint64,
                    totalDays: int): tuple[levelsDown: int, healthCost: int] =
  ## MineShaft.enterMineShaft (:3007-3034): Next(3,9), a 10% chance to double
  ## to 2n-1, a clamp so the fall never passes level 220, and 3 HP per level.
  ## Game1.enterMine(mineLevel + levelsDown) happens after the fall (:3041).
  var rng = createRandom(float64(mineLevel), float64(uniqueIdForThisGame),
                         float64(totalDays))
  var levelsDown = int(rng.nextInt(3, 9))
  if rng.nextDouble() < 0.1:
    levelsDown = levelsDown * 2 - 1
  if mineLevel < MineMaxLevel and mineLevel + levelsDown > MineMaxLevel:
    levelsDown = MineMaxLevel - mineLevel
  result.levelsDown = levelsDown
  result.healthCost = levelsDown * 3

proc healthAfterShaftFall*(health, healthCost: int): int =
  ## Game1.player.health = Math.Max(1, health - num * 3) (:3022).
  max(1, health - healthCost)

# ---------------------------------------------------------------------------
# Deterministic level generation (populateLevel core, Back layer)
# ---------------------------------------------------------------------------

proc rollLitter(rng: var CompatRandom, level, area: int):
    tuple[itemId: string, kind: MineObjectKind] =
  ## MineShaft.createLitterObject (:4351-4501) for the MVP branches
  ## (no additional difficulty, no rainbow lights, no dino/desert festival).
  ## Keeps vanilla's draw order; the returned id is the vanilla object id.
  var num = 0
  case area
  of 0, 10:                                   # :4363-4414
    num = int(rng.nextInt(31, 42))
    if level mod 40 < 30 and num >= 33 and num < 38:
      num = int(rng.choose([32, 38]))
    elif level mod 40 >= 30:
      num = int(rng.choose([34, 36]))
    if level != 1 and level mod 5 != 0 and rng.nextDouble() < 0.029:
      return ("751", moOre)                   # :4407-4413
  of 40:                                      # :4415-4463
    num = int(rng.nextInt(47, 54))
    if level mod 5 != 0 and rng.nextDouble() < 0.029:
      return ("290", moOre)                   # :4456-4462
  of 80:                                      # :4464-4501
    if rng.nextDouble() < 0.3:
      num = if rng.nextBool(): 38 else: 32
    elif rng.nextDouble() < 0.3:
      num = int(rng.nextInt(55, 58))
    else:
      num = if rng.nextBool(): 760 else: 762
    if level mod 5 != 0 and rng.nextDouble() < 0.029:
      return ("764", moOre)                   # :4494-4500
  of DesertArea:
    # Skull Cavern is outside the MVP; keep a plain stone so the caller still
    # gets a deterministic object without pretending to port :4502+.
    num = 32
  else:
    num = 32
  ($num, moStone)

proc rollAppropriateOre(rng: var CompatRandom, area: int): string =
  ## MineShaft.getAppropriateOre (:1733-1808), MVP areas only.
  result = "751"
  case area
  of 0, 10: discard
  of 40:
    if rng.nextDouble() < 0.8:
      result = "290"                          # :1761-1767
  of 80:
    if rng.nextDouble() < 0.8:
      result = "764"                          # :1770-1776
  of DesertArea:
    result = "764"
    if rng.nextDouble() < 0.02:
      result = "765"
  else: discard
  if rng.nextDouble() < 0.25 and area != 40:
    result = if rng.nextInt(2) == 0: "668" else: "670"  # :1800-1806

proc isBreakableStone(itemId: string): bool =
  ## Object.IsBreakableStone (:6082-6089) is true only for the "Stone"
  ## category. MVP litter returns stones plus these ore ids.
  itemId notin ["751", "290", "764", "765", "668", "670"]

proc generateMineLevel*(level: int, width, height: int, clear: openArray[bool],
                        daysPlayed: uint32, uniqueIdForThisGame: uint64,
                        luckLevel = 0, dailyLuck = 0.0,
                        dwarfStatueBuff = false, spawnMonsters = false,
                        diggable: openArray[bool] = [],
                        startX = 0, startY = 0): GeneratedMineLevel =
  ## Deterministic port of populateLevel's Back-layer core (:1321-1722).
  ## `clear` is indexed y*width+x and means isTileClearForMineObjects. The
  ## caller supplies the map-derived mask; this proc owns no map data.
  ##
  ## `spawnMonsters` defaults to false so the existing mine goldens keep their
  ## exact RNG sequence. With true, a monster-chance hit calls
  ## getMonsterForThisLevel (mine_monsters), which consumes the same extra
  ## draws vanilla does for the type selection. `diggable` is the optional
  ## Back-layer Diggable mask and `startX/startY` the ladder tile used by
  ## getDistanceFromStart.
  # Skull Cavern levels (121+) use the same generator; the Quarry is a
  # hand-authored map, not a generated floor (MineShaft.cs:2714-2719).
  doAssert level >= 1 and level != QuarryArea
  doAssert clear.len == width * height
  result.level = level
  result.area = mineAreaForLevel(level)

  var rng = createDaySaveRandom(daysPlayed, uniqueIdForThisGame, float64(level))
  var stoneChance = float64(rng.nextInt(10, 30)) / 100.0      # :1335
  var monsterChance = 0.002 + float64(rng.nextInt(200)) / 10000.0  # :1336
  var itemChance = 0.0025                                     # :1337
  var gemStoneChance = 0.003                                  # :1338
  # adjustLevelChances (:1231-1279), MVP subset.
  if level == 1:
    monsterChance = 0.0
    itemChance = 0.0
    gemStoneChance = 0.0
  elif level mod 5 == 0 and result.area != DesertArea:
    itemChance = 0.0
    gemStoneChance = 0.0
    if level mod 10 == 0:
      monsterChance = 0.0
  gemStoneChance /= 2.0                                      # :1273

  # The Back-layer pass is skipped on every 10th level (:1404).
  var ghostAdded = false                                   # :94, :1328
  if level mod 10 != 0:
    for j in 0 ..< width:                                     # :1407 x outer
      for k in 0 ..< height:                                  # :1409 y inner
        if not clear[k * width + j]:
          continue
        if rng.nextDouble() <= stoneChance:                  # :1414
          let litter = rollLitter(rng, level, result.area)
          result.objects.add MineObject(x: j, y: k, itemId: litter.itemId,
                                        kind: litter.kind)
          if isBreakableStone(litter.itemId):
            inc result.stonesLeft                           # :1450-1453
        else:
          # One draw for the monster chance (:1456). Without spawnMonsters the
          # hit consumes nothing further, preserving the legacy RNG stream.
          let monsterRoll = rng.nextDouble()
          if monsterRoll <= monsterChance and spawnMonsters:
            let distance = sqrt(float64((j - startX) * (j - startX) +
                                        (k - startY) * (k - startY)))
            let isDiggable = diggable.len > k * width + j and
              diggable[k * width + j]
            var kind: MonsterKind
            var dataName = ""
            if result.area == DesertArea:
              # Skull Cavern roster (MineShaft.cs:4222-4260). The layout is
              # deterministic from the port seed, so the dark-area flag is
              # reproducible here and matches enterMineLevel's map choice.
              let layout = skullCavernLayout(level, daysPlayed,
                                             uniqueIdForThisGame,
                                             dailyLuck = dailyLuck)
              let pick = skullCavernMonsterTracked(
                rng, level, distance,
                loadedDarkArea = skullCavernDarkArea(layout),
                hasBackTile = true, hasFrontTile = false)
              kind = pick.kind
              dataName = pick.dataName
            else:
              kind = monsterKindTracked(rng, level, distance,
                                        result.area, ghostAdded,
                                        diggable = isDiggable)
            # MineShaft caps a level at 30 monsters (:68). The kind draw above
            # still runs so the RNG stream does not depend on the cap.
            if result.monsters.len < 30:
              result.monsters.add MonsterSpawn(kind: kind, dataName: dataName,
                                               tileX: j, tileY: k,
                                               level: level)
          if monsterRoll > monsterChance:
            let itemRoll = rng.nextDouble()                  # :1593
            if itemRoll > itemChance:
              let clumpRoll = rng.nextDouble()               # :1598
              if clumpRoll <= 0.005:
                discard                                     # resource clump

    # Initial ladder, 95% of levels that are not 1, a multiple of 5 or 120
    # (:1702-1708).
    if rng.nextDouble() < 0.95 and level > 1 and level mod 5 != 0 and
       shouldCreateLadderOnThisLevel(level):
      let x = int(rng.nextInt(int32(width)))                 # :1704
      let y = int(rng.nextInt(int32(height)))
      if clear[y * width + x]:
        result.ladderKind = rollLadderKind(rng, result.area)
        result.ladder = some((x: x, y: y))

  # Ore clumps (:1715-1721 -> tryToAddOreClumps :1810-1838).
  if level mod 5 != 0 and level > 2:
    if rng.nextDouble() < 0.55 + dailyLuck:                   # :1812
      proc randomTile(): MineTile =
        (x: int(rng.nextInt(int32(width))),
         y: int(rng.nextInt(int32(height))))                  # getRandomTile
      var tile = randomTile()                                # :1816
      var i = 0
      while i == 0 or rng.nextDouble() < 0.25 + dailyLuck:    # :1817
        if clear[tile.y * width + tile.x]:
          let ore = rollAppropriateOre(rng, result.area)      # :1821
          result.objects.add MineObject(x: tile.x, y: tile.y, itemId: ore,
                                        kind: moOre)
        tile = randomTile()                                  # :1836
        inc i

# ---------------------------------------------------------------------------
# Floor state (one generated level over a mine map)
# ---------------------------------------------------------------------------

type
  MineFloor* = object
    ## Runtime state of one `UndergroundMine<level>` floor. `width`/`height`
    ## and the object list come from the mine map plus generateMineLevel.
    level*: int
    area*: int
    layout*: int
    width*, height*: int
    objects*: seq[MineObject]
    stonesLeft*: int
    ladder*: Option[MineTile]
    ladderKind*: LadderKind
    monsters*: seq[MonsterSpawn]
    containers*: seq[MineContainer]
    ## Special Buildings tiles carried by the real level map. The lobby
    ## stand-in map also has ladder/exit tiles, so these are filled for both.
    mapLadder*: Option[MineTile]        ## 173 (down)
    mapShaft*: Option[MineTile]         ## 174 (shaft prompt)
    exitTile*: Option[MineTile]         ## 115 (leave)
    elevatorTile*: Option[MineTile]     ## 112 (elevator)
    coalCartTile*: Option[MineTile]     ## 194
    challengeStatueTile*: Option[MineTile] ## 284

  MineBreakResult* = object
    ## Outcome of breaking one breakable stone or mine container.
    broke*: bool
    itemId*: string
    ladderSpawned*: bool
    containerBroken*: bool
    loot*: seq[MineLoot]
    xp*: int              ## Mining experience for the hit (num in breakStone)

proc createMineFloor*(level, width, height: int, clear: openArray[bool],
                      daysPlayed: uint32, uniqueIdForThisGame: uint64,
                      luckLevel = 0, dailyLuck = 0.0,
                      spawnMonsters = false,
                      diggable: openArray[bool] = [],
                      startX = 0, startY = 0): MineFloor =
  ## Builds the runtime state for one generated floor. The caller supplies the
  ## map-derived clear mask (content/mine_data does that for a GameMap), so
  ## this module stays free of content/ imports like the rest of sim/.
  doAssert width > 0 and height > 0
  doAssert clear.len >= width * height
  result.level = level
  result.area = mineAreaForLevel(level)
  result.layout = mineLayoutForLevel(level)
  result.width = width
  result.height = height
  let generated = generateMineLevel(level, width, height, clear,
                                    daysPlayed, uniqueIdForThisGame,
                                    luckLevel, dailyLuck,
                                    spawnMonsters = spawnMonsters,
                                    diggable = diggable,
                                    startX = startX, startY = startY)
  result.objects = generated.objects
  result.stonesLeft = generated.stonesLeft
  result.ladder = generated.ladder
  result.ladderKind = generated.ladderKind
  result.monsters = generated.monsters

proc containerAt*(floor: MineFloor, x, y: int): int =
  ## Index of the live container on a tile, or -1. Chests stay in the list
  ## after opening (`opened`), barrels are removed when destroyed.
  for i, container in floor.containers:
    if container.x == x and container.y == y and not container.opened:
      return i
  -1

proc openChestAt*(floor: var MineFloor, x, y: int,
                  daysPlayed: int): seq[MineLoot] =
  ## Opens a basic chest once. Returns its rolled contents, or an empty seq
  ## when the tile has no unopened chest.
  let index = floor.containerAt(x, y)
  if index < 0 or floor.containers[index].kind != mcChest:
    return
  floor.containers[index].opened = true
  result = rollChestLoot(x, y, floor.level, daysPlayed)

proc hasId(ids: openArray[int], id: int): bool =
  for value in ids:
    if value == id:
      return true
  false

proc isDarkMineLevel*(mineLevel, area: int, loadedDarkArea = false): bool =
  ## MineShaft.isDarkArea (MineShaft.cs:2601-2609): the loaded dark room or
  ## the last nine levels of every 40-level band, except area 40 (the Desert /
  ## Skull Cavern area).
  if loadedDarkArea or mineLevel mod 40 > 30:
    return area != 40
  false

proc isMineLightingDark*(mineLevel, area: int,
                         loadedDarkArea = false): bool =
  ## MineShaft.loadLevel's lighting gate (MineShaft.cs:718-727): dark areas
  ## below level 120 render with dim lighting.
  mineLevel < 120 and isDarkMineLevel(mineLevel, area, loadedDarkArea)

proc specialChestLoot*(level: int,
                       consumed: Table[int, bool]): tuple[itemId: string,
                                                          consume: bool] =
  ## Treasure-room specials the port can express. MineShaft.getTreasureRoomItem
  ## (:2213-2215) puts an Object("434") - a Stardrop - in the level-100 chest,
  ## and the chest is consumed once via Farmer.chestConsumedMineLevels
  ## (MineShaft.chestConsumed, :814-817; Utility.cs:6080 reads it back).
  if level == 100 and not consumed.getOrDefault(100):
    return (itemId: "434", consume: true)
  ("", false)

proc oreIdForLevel*(mineLevel: int, rng: var CompatRandom): string =
  ## MineShaft.getOreIdForLevel (:3690-3750) for the regular mine and the
  ## Skull Cavern. The Desert Festival CalicoEgg branch is left out (no
  ## passive-festival state here); every other draw keeps vanilla's order.
  if mineAreaForLevel(mineLevel) == QuarryArea:
    return "380"                                         # :3693-3696
  if mineLevel < 40:
    if mineLevel >= 20 and rng.nextDouble() < 0.1:
      return "380"                                       # :3698-3701
    return "378"
  if mineLevel < 80:
    if mineLevel >= 60 and rng.nextDouble() < 0.1:
      return "384"                                       # :3705-3708
    if not (rng.nextDouble() < 0.75):
      return "378"
    return "380"
  if mineLevel < 120:
    if not (rng.nextDouble() < 0.75):
      if not (rng.nextDouble() < 0.75):
        return "378"
      return "380"
    return "384"                                         # :3718-3731
  if rng.nextDouble() < 0.01 + float64(mineLevel - 120) / 2000.0:
    return "386"                                         # :3739-3742
  if not (rng.nextDouble() < 0.75):
    if not (rng.nextDouble() < 0.75):
      return "378"
    return "380"
  "384"

proc addLoot(loot: var seq[MineLoot], itemId: string, count: int) =
  if count > 0:
    loot.add MineLoot(kind: mlkObject, itemId: itemId, count: count)

proc rollStoneDrops*(rng: var CompatRandom, stoneId: string, mineLevel: int,
                     miningLevel = 0, luckLevel = 0, dailyLuck = 0.0,
                     professions: openArray[int] = [],
                     dwarfStatueBuffs: openArray[int] = []):
    tuple[loot: seq[MineLoot], xp: int] =
  ## Drops for one broken mine stone: the breakStone switch
  ## (GameLocation.cs:14884-15114) followed by checkStoneForItems
  ## (MineShaft.cs:3614-3689) when breakStone did not handle the id.
  ## `rng` is the shared CreateDaySaveRandom(x*1000, y, mineLevel) stream after
  ## the leading NextDouble the ladder roll consumed, exactly as vanilla.
  let miner = if hasId(professions, 18): 1 else: 0
  let dwarf0 = if hasId(dwarfStatueBuffs, 0): 1 else: 0
  let extra = miner + dwarf0
  let luckRoll = float64(luckLevel) / 100.0
  let miningRoll = float64(miningLevel) / 100.0
  var num = 0

  case stoneId
  of "751":                                              # :14989-14996
    result.loot.addLoot("378", extra + int(rng.nextInt(1, 4)) +
      (if rng.nextDouble() < luckRoll: 1 else: 0) +
      (if rng.nextDouble() < miningRoll: 1 else: 0))
    num = 5
  of "290":                                              # :14997-15005
    result.loot.addLoot("380", extra + int(rng.nextInt(1, 4)) +
      (if rng.nextDouble() < luckRoll: 1 else: 0) +
      (if rng.nextDouble() < miningRoll: 1 else: 0))
    num = 12
  of "764":                                              # :15006-15013
    result.loot.addLoot("384", extra + int(rng.nextInt(1, 4)) +
      (if rng.nextDouble() < luckRoll: 1 else: 0) +
      (if rng.nextDouble() < miningRoll: 1 else: 0))
    num = 18
  of "765":                                              # :15014-15022
    result.loot.addLoot("386", extra + int(rng.nextInt(1, 4)) +
      (if rng.nextDouble() < luckRoll: 1 else: 0) +
      (if rng.nextDouble() < miningRoll: 1 else: 0))
    if rng.nextDouble() < 0.035:
      result.loot.addLoot("74", 1)
    num = 50
  of "668", "670":                                       # :14966-14975
    result.loot.addLoot("390", extra + int(rng.nextInt(1, 3)) +
      (if rng.nextDouble() < luckRoll: 1 else: 0) +
      (if rng.nextDouble() < miningRoll: 1 else: 0))
    num = 3
    if rng.nextDouble() < 0.08:
      result.loot.addLoot("382", 1 + extra)
      num = 4
  else:
    discard

  # Geologist (19) gem duplication (GameLocation.cs:15064-15100). The
  # NextBool draw happens whenever the profession is owned, even when the id
  # has no case in the inner switch.
  if hasId(professions, 19) and rng.nextBool():
    case stoneId
    of "8": result.loot.addLoot("66", 1); num = 8
    of "10": result.loot.addLoot("68", 1); num = 8
    of "12": result.loot.addLoot("60", 1); num = 50
    of "14": result.loot.addLoot("62", 1); num = 20
    of "6": result.loot.addLoot("70", 1); num = 20
    of "4": result.loot.addLoot("64", 1); num = 50
    of "2": result.loot.addLoot("72", 1); num = 100
    else: discard

  result.xp = num
  if num > 0:
    return

  # checkStoneForItems generic drops (:3638-3689). MineShaft is not outdoors,
  # so the outdoor-only coal branch inside breakStone is skipped.
  let luckBonus = dailyLuck / 2.0 + float64(miningLevel) * 0.005 +
                  float64(luckLevel) * 0.001
  let excavator = if hasId(professions, 22): 2 else: 1
  let buff4 = if hasId(dwarfStatueBuffs, 4): 1.25 else: 1.0
  let area = mineAreaForLevel(mineLevel)

  if rng.nextDouble() < 0.022 * (1.0 + luckBonus) * float64(excavator) * buff4:
    var id = $(535 + (if area == 40: 1 elif area == 80: 2 else: 0))
    if area == DesertArea:
      id = "749"
    if hasId(professions, 19) and rng.nextBool():
      result.loot.addLoot(id, 1)
    result.loot.addLoot(id, 1)
    result.xp += 20 * area

  if mineLevel > 20 and
     rng.nextDouble() < 0.005 * (1.0 + luckBonus) * float64(excavator) * buff4:
    if hasId(professions, 19) and rng.nextBool():
      result.loot.addLoot("749", 1)
    result.loot.addLoot("749", 1)
    result.xp += 40 * area

  let stoneFactor = if stoneId == "40" or stoneId == "42": 1.2 else: 0.8
  if rng.nextDouble() < 0.05 * (1.0 + luckBonus) * stoneFactor:
    let prospector = if hasId(professions, 21): 2 else: 1
    let buff2 = if hasId(dwarfStatueBuffs, 2): 0.1 else: 0.0
    if rng.nextDouble() < 0.25 * float64(prospector) + buff2:
      result.loot.addLoot("382", 1)
    result.loot.addLoot(oreIdForLevel(mineLevel, rng), 1)
    result.xp += 5
  else:
    discard rng.nextBool()   # Game1.createDebris(14, ...): visual only

proc breakStoneAt*(floor: var MineFloor, x, y: int, daysPlayed: uint32,
                   uniqueIdForThisGame: uint64, luckLevel = 0,
                   dailyLuck = 0.0, noMonsters = true,
                   dwarfStatueBuff = false, miningLevel = 0,
                   professions: openArray[int] = [],
                   dwarfStatueBuffs: openArray[int] = []): MineBreakResult =
  ## Pickaxe hits one breakable stone or barrel. Mirrors checkStoneForItems
  ## (MineShaft.cs:3614-3637): the counter is decremented first, then the
  ## ladder roll uses the remaining count. Barrels use BreakableContainer's
  ## own loot roll and never affect the ladder.
  var index = -1
  for i, obj in floor.objects:
    if obj.x == x and obj.y == y:
      index = i
      break
  if index < 0:
    let containerIndex = floor.containerAt(x, y)
    if containerIndex < 0 or floor.containers[containerIndex].kind == mcChest:
      return
    var container = floor.containers[containerIndex]
    dec container.health
    result.containerBroken = true
    if container.health <= 0:
      container.opened = true
      result.loot = rollBarrelLoot(x, y, floor.level, int(daysPlayed),
                                   container.itemId)
    floor.containers[containerIndex] = container
    return
  result.broke = true
  result.itemId = floor.objects[index].itemId
  floor.objects.delete(index)
  # One CreateDaySaveRandom stream for the ladder roll and the drops, exactly
  # like checkStoneForItems (:3621-3622). stonesLeftOnThisLevel is decremented
  # for every breakable object, ore nodes included (vanilla quirk, :3624).
  var rng = createDaySaveRandom(daysPlayed, uniqueIdForThisGame,
                                float64(x * 1000), float64(y),
                                float64(floor.level))
  discard rng.nextDouble()                                  # :3622
  dec floor.stonesLeft
  if floor.ladder.isNone and
     (floor.stonesLeft == 0 or
      rng.nextDouble() < ladderChance(floor.stonesLeft, luckLevel, dailyLuck,
                                      noMonsters, dwarfStatueBuff)) and
     shouldCreateLadderOnThisLevel(floor.level):             # :3634
    floor.ladder = some((x: x, y: y))
    # MineShaft.createLadderDown uses the unseeded mineRandom for the shaft
    # chance (:3589); the port derives it from the day-save stream instead.
    var kindRng = createDaySaveRandom(daysPlayed, uniqueIdForThisGame,
                                      float64(x * 1000), float64(y),
                                      float64(floor.level))
    floor.ladderKind = rollLadderKind(kindRng, floor.area)
    result.ladderSpawned = true
  let drops = rollStoneDrops(rng, result.itemId, floor.level, miningLevel,
                             luckLevel, dailyLuck, professions,
                             dwarfStatueBuffs)
  result.loot = drops.loot
  result.xp = drops.xp

proc descendMine*(state: var MineState): int =
  ## Ladder (173): Game1.enterMine(mineLevel + 1) (MineShaft.cs:3083-3086).
  inc state.mineLevel
  state.reachMineLevel(state.mineLevel)
  state.mineLevel

proc exitMine*(state: var MineState) =
  ## Exit (115) / return to the lobby. The current shaft level is runtime
  ## state; vanilla stores it as the player's location name, not a save field
  ## (SaveGame.cs:177-185).
  state.mineLevel = 0

proc useElevator*(state: var MineState, target: int): bool =
  ## MineElevatorMenu click (:80-96): only floors in the unlocked list.
  if not elevatorUnlocked(state, target):
    return false
  state.mineLevel = target
  if target >= 1:
    state.reachMineLevel(target)
  true
