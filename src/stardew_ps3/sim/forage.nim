## Seasonal forage spawning and pickup on the Farm.
##
## Vanilla sources:
##   Utility.getRandomBasicSeasonalForageItem  Utility.cs:2777-2797
##   Farm.DayUpdate forest-farm forage loop      Farm.cs:465-536
##   Object.isSpawnedObject / CanBeSetDown        Object.cs (spawned forage)
##
## The standard Farm does not spawn forage (Farm.ShouldSpawnForestFarmForage
## is false); the loop below is the Forest Farm's, gated on a FarmState flag so
## the standard map keeps vanilla behavior. Runtime state only: the port's save
## loader keeps untyped objects in the DOM, so spawned forage is not written
## back yet (documented in the lane report).

import ./[calendar, rng]

type
  ForageState* = object
    tileX*, tileY*: int
    itemId*: string
    quality*: int

proc basicSeasonalForageItem*(season: Season, uniqueId: uint64,
                              daysPlayed: int): string =
  ## Utility.getRandomBasicSeasonalForageItem (Utility.cs:2777-2797): its own
  ## Random seeded from (uniqueIDForThisGame, daysPlayed) and ChooseFrom over
  ## the season's short list.
  var rng = createRandom(float64(uniqueId), float64(daysPlayed))
  case season
  of Spring: rng.choose(["16", "18", "20", "22"])
  of Summer: rng.choose(["396", "398", "402"])
  of Fall: rng.choose(["404", "406", "408", "410"])
  of Winter: rng.choose(["412", "414", "416", "418"])

proc forestFarmForageItem*(season: Season, rng: var CompatRandom): string =
  ## The inline season switch in Farm.DayUpdate (Farm.cs:495-515) used by the
  ## Forest Farm. Each branch draws exactly one Next(4) from Game1.random.
  case season
  of Spring:
    case rng.nextInt(4)
    of 0: "16"
    of 1: "22"
    of 2: "20"
    else: "257"
  of Summer:
    case rng.nextInt(4)
    of 0: "402"
    of 1: "396"
    of 2: "398"
    else: "404"
  of Fall:
    case rng.nextInt(4)
    of 0: "281"
    of 1: "420"
    of 2: "422"
    else: "404"
  of Winter: "792"

proc spawnFarmForage*(forage: var seq[ForageState], season: Season,
                      width, height: int,
                      canPlace: proc(x, y: int): bool,
                      rng: var CompatRandom): int =
  ## Farm.DayUpdate's Forest Farm forage loop (Farm.cs:465-490):
  ##   while (Game1.random.NextDouble() < 0.75) { random tile; if placeable and
  ##   not AlwaysFront and Type == Grass -> drop one seasonal object }
  ## The caller supplies the tile predicate because it owns the map. Winter is
  ## excluded by the caller (Farm.cs:465 `!Game1.IsWinter`).
  ## Occupancy is checked against the forage list itself.
  if season == Winter:
    return
  if width <= 0 or height <= 0:
    return
  while rng.nextDouble() < 0.75:
    let x = int(rng.nextInt(int32(width)))
    let y = int(rng.nextInt(int32(height)))
    if not canPlace(x, y):
      continue
    var occupied = false
    for f in forage:
      if f.tileX == x and f.tileY == y:
        occupied = true
        break
    if occupied:
      continue
    forage.add ForageState(tileX: x, tileY: y,
                            itemId: forestFarmForageItem(season, rng))
    inc result

proc forageAt*(forage: seq[ForageState], x, y: int): int =
  for i, f in forage:
    if f.tileX == x and f.tileY == y:
      return i
  -1

type
  ForageSpawnRule* = object
    ## One Data/Locations SpawnForageData row (SpawnForageData.cs), the fields
    ## GameLocation.spawnObjects reads (GameLocation.cs:15166-15172).
    id*: string
    itemId*: string
    chance*: float64
    season*: int          ## -1 when the row has no Season
    condition*: string

proc forageSpawnEligible*(rule: ForageSpawnRule, season: Season,
                          passesCondition: proc(condition: string): bool): bool =
  ## The candidate filter at GameLocation.cs:15168-15171: condition first,
  ## then the optional Season.
  if rule.condition.len > 0 and not passesCondition(rule.condition):
    return false
  rule.season < 0 or rule.season == ord(season)

type
  ArtifactSpotRule* = object
    ## One Data/Locations ArtifactSpotDropData row (GameLocation.digUpArtifactSpot,
    ## GameLocation.cs:14297-14345). Only the fields the port resolves are
    ## typed.
    id*: string
    itemId*: string
    chance*: float64
    precedence*: int
    condition*: string
    continueOnDrop*: bool

  LocationForageSettings* = object
    ## The Data/Locations fields GameLocation.spawnObjects needs, carried on
    ## FarmState so the overnight pass can spawn without re-reading content.
    rules*: seq[ForageSpawnRule]
    maxSpawnedAtOnce*: int
    minDaily*: int
    maxDaily*: int

proc digArtifactSpot*(rules: openArray[ArtifactSpotRule],
                      rng: var CompatRandom,
                      passesCondition: proc(condition: string): bool = nil): seq[string] =
  ## GameLocation.digUpArtifactSpot (GameLocation.cs:14297-14345): stable
  ## sort by Precedence, roll Chance, check Condition, resolve the item and
  ## stop unless ContinueOnDrop. `rng` is the day-save random the vanilla code
  ## creates from the tile (Utility.CreateDaySaveRandom(x*2000, y, ...)), so the
  ## caller owns the seed. Item queries and the rare-object/mystery-box rolls
  ## are not modelled; a row without a plain ItemId is skipped.
  var ordered = @rules
  for i in 1 ..< ordered.len:          # stable insertion sort on Precedence
    let key = ordered[i]
    var j = i - 1
    while j >= 0 and ordered[j].precedence > key.precedence:
      ordered[j + 1] = ordered[j]
      dec j
    ordered[j + 1] = key
  for rule in ordered:
    if not rng.nextBool(rule.chance):
      continue
    if rule.condition.len > 0:
      if passesCondition.isNil or not passesCondition(rule.condition):
        continue
    if rule.itemId.len == 0:
      continue
    result.add rule.itemId
    if not rule.continueOnDrop:
      break

proc spawnLocationForage*(forage: var seq[ForageState],
                          rules: openArray[ForageSpawnRule],
                          season: Season, width, height: int,
                          maxSpawnedAtOnce, minDaily, maxDaily: int,
                          existingOnMap: int,
                          canPlace: proc(x, y: int): bool,
                          rng: var CompatRandom,
                          passesCondition: proc(condition: string): bool = nil): int =
  ## GameLocation.spawnObjects forage loop (GameLocation.cs:15162-15225) for a
  ## map whose objects are tracked by the caller:
  ##   * build the eligible list from Default + location rows;
  ##   * Next(minDaily, maxDaily + 1), capped by MaxSpawnedForageAtOnce;
  ##   * for each attempt, 11 tries: random tile, caller tile checks, ChooseFrom
  ##     over the list, Chance roll, then place.
  ## `canPlace` owns the map/occupancy checks (objects, NoSpawn, Spawnable,
  ## CanItemBePlacedHere, AlwaysFront/Front, behind bush/tree); the port only
  ## tracks types forage, so it also rejects tiles already in `forage`.
  ## `existingOnMap` is vanilla's numberOfSpawnedObjectsOnMap (loaded spawned
  ## objects included).
  var eligible: seq[ForageSpawnRule]
  var check: proc(condition: string): bool
  if passesCondition.isNil:
    check = proc(condition: string): bool = condition.len == 0
  else:
    check = passesCondition
  for rule in rules:
    if rule.forageSpawnEligible(season, check):
      eligible.add rule
  if eligible.len == 0 or width <= 0 or height <= 0:
    return
  let remaining = maxSpawnedAtOnce - existingOnMap
  if remaining <= 0:
    return
  var attempts = int(rng.nextInt(int32(minDaily), int32(maxDaily + 1)))
  attempts = min(attempts, remaining)
  for _ in 0 ..< attempts:
    for _ in 0 ..< 11:
      let x = int(rng.nextInt(int32(width)))
      let y = int(rng.nextInt(int32(height)))
      var occupied = false
      for entry in forage:
        if entry.tileX == x and entry.tileY == y:
          occupied = true
          break
      if occupied:
        continue
      if not canPlace(x, y):
        continue
      let rule = rng.choose(eligible)
      if not rng.nextBool(rule.chance):
        continue
      forage.add ForageState(tileX: x, tileY: y, itemId: rule.itemId)
      inc result
      break

proc seasonUpdate*(forage: var seq[ForageState], oldSeason,
                   newSeason: Season): int =
  ## GameLocation.seasonUpdate (GameLocation.cs:16324-16340): on a real
  ## outdoor season change every spawned object is removed. The port types
  ## spawned forage separately from the DOM objects, so this clears the typed
  ## runtime list; the retained DOM nodes are dropped by syncFarmObjects.
  ## Returns the number of removed entries.
  if oldSeason == newSeason:
    return 0
  result = forage.len
  forage.setLen(0)
