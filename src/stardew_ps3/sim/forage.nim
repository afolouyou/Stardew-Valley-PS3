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
