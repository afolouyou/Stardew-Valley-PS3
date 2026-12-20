## Slime Hutch interior, pure simulation.
##
## Vanilla anchors (StardewValley/SlimeHutch.cs):
##   :22-25   slimeMatingsLeft and the four waterSpots persisted fields
##   :44-49   isFull: characters.Count >= ParentBuilding MaxOccupants (default 20)
##   :51-58   canSlimeMateHere: consumes one mating, refuses when full
##   :60-63   canSlimeHatchHere: !isFull
##   :65-128  DayUpdate: water drain, sprinkler refill, slime balls,
##            mating selection, next day's matings
##   :151-158 performToolAction: a watering can fills the trough at (16, 6..9)
##
## GreenSlime.cs is not part of the read-only decompilation dump, so the
## observable body of mateWith is not available: mateWith here creates a baby
## slime from the two parents and is documented as the port's model, not a
## transcribed vanilla rule. Every other draw order follows SlimeHutch.cs.

import ./[model, rng]

type
  SlimeState* = object
    ## The subset of a GreenSlime the hutch day pass reads. The save keeps
    ## slimes in the interior's <characters> dictionary, which the port does
    ## not type yet: this is runtime state.
    id*: int
    color*: string
    cute*: bool
    ageUntilFullGrown*: int
    tileX*, tileY*: int

  SlimeHutchState* = object
    ## The typed view of a Slime Hutch interior.
    waterSpots*: array[4, bool]  ## SlimeHutch.cs:23
    slimeMatingsLeft*: int      ## SlimeHutch.cs:22
    slimes*: seq[SlimeState]
    ## (BC)56 slime balls the day pass dropped on the floor.
    slimeBalls*: seq[tuple[x, y: int]]

  SlimeHutchDayResult* = object
    waterDrained*: int
    slimeBallsSpawned*: int
    matingsPerformed*: int
    matingsLeft*: int

const
  WaterSpotCount* = 4       ## SlimeHutch.cs:23
  DefaultSlimeCapacity* = 20  ## SlimeHutch.cs:47 (`?? 20`)
  SlimeBallAttempts* = 50   ## SlimeHutch.cs:94

proc isFull*(hutch: SlimeHutchState, capacity = 0): bool =
  ## SlimeHutch.cs:44-49.
  let cap = if capacity > 0: capacity else: DefaultSlimeCapacity
  hutch.slimes.len >= cap

proc canSlimeMateHere*(hutch: var SlimeHutchState, capacity = 0): bool =
  ## SlimeHutch.cs:51-58: the counter is consumed even when the hutch is full.
  let value = hutch.slimeMatingsLeft
  dec hutch.slimeMatingsLeft
  if not hutch.isFull(capacity):
    return value > 0
  false

proc canSlimeHatchHere*(hutch: SlimeHutchState, capacity = 0): bool =
  ## SlimeHutch.cs:60-63.
  not hutch.isFull(capacity)

proc waterWithCan*(hutch: var SlimeHutchState, tileX, tileY: int): bool =
  ## SlimeHutch.performToolAction (SlimeHutch.cs:151-158): a watering can on
  ## the trough column x=16, y=6..9 fills that water spot.
  if tileX == 16 and tileY >= 6 and tileY <= 9:
    hutch.waterSpots[tileY - 6] = true
    return true
  false

proc mateWith*(hutch: var SlimeHutchState, aIndex, bIndex: int,
               rng: var CompatRandom) =
  ## The effect of GreenSlime.mateWith(greenSlime2, this). GreenSlime.cs is not
  ## in the read-only dump, so this is the port's model: a baby inherits one
  ## parent's colour and a random cuteness. No vanilla constant is invented.
  if aIndex < 0 or aIndex >= hutch.slimes.len or
     bIndex < 0 or bIndex >= hutch.slimes.len:
    return
  let a = hutch.slimes[aIndex]
  let b = hutch.slimes[bIndex]
  var nextId = 0
  for slime in hutch.slimes:
    nextId = max(nextId, slime.id)
  hutch.slimes.add SlimeState(
    id: nextId + 1,
    color: (if rng.nextBool(): a.color else: b.color),
    cute: rng.nextBool(),
    ageUntilFullGrown: 0,
    tileX: a.tileX, tileY: a.tileY)

proc dayUpdate*(hutch: var SlimeHutchState, rng: var CompatRandom,
                mapWidth, mapHeight: int,
                canPlaceSlimeBall: proc(x, y: int): bool,
                sprinklerTiles: openArray[tuple[x, y: int]] = [],
                capacity = 0): SlimeHutchDayResult =
  ## SlimeHutch.DayUpdate (SlimeHutch.cs:65-128), in draw order.
  ##
  ## `mapWidth`/`mapHeight` are the interior map size for getRandomTile (one
  ## Next(width) and one Next(height) per call); `canPlaceSlimeBall` is the
  ## loop's tile predicate (CanItemBePlacedHere, no NPCBarrier, y < 12).
  ## `sprinklerTiles` are the tiles watered by sprinklers already placed in
  ## the hutch.
  # SlimeHutch.cs:67-76: a random rotation of the four spots; a spot is
  # emptied while fewer than 1 per 5 slimes have been drained.
  var drained = 0
  let offset = int(rng.nextInt(int32(WaterSpotCount)))
  for i in 0 ..< WaterSpotCount:
    let spot = (i + offset) mod WaterSpotCount
    if hutch.waterSpots[spot] and drained * 5 < hutch.slimes.len:
      inc drained
      hutch.waterSpots[spot] = false
  result.waterDrained = drained
  # SlimeHutch.cs:77-90: sprinklers refill the trough column.
  for tile in sprinklerTiles:
    if tile.x == 16 and tile.y >= 6 and tile.y <= 9:
      hutch.waterSpots[tile.y - 6] = true
  # SlimeHutch.cs:91-105: one slime ball per filled spot, capped at one per
  # five slimes, with up to 50 random tiles per ball.
  var balls = min(hutch.slimes.len div 5, drained)
  while balls > 0:
    var attempts = SlimeBallAttempts
    var tile = (x: int(rng.nextInt(int32(max(1, mapWidth)))),
                y: int(rng.nextInt(int32(max(1, mapHeight)))))
    while (not canPlaceSlimeBall(tile.x, tile.y)) and attempts > 0:
      tile = (x: int(rng.nextInt(int32(max(1, mapWidth)))),
              y: int(rng.nextInt(int32(max(1, mapHeight)))))
      dec attempts
    if attempts > 0:
      hutch.slimeBalls.add tile
      inc result.slimeBallsSpawned
    dec balls
  # SlimeHutch.cs:106-124: mate while matings remain.
  while hutch.slimeMatingsLeft > 0:
    if hutch.slimes.len > 1 and not hutch.isFull(capacity):
      let chosen = int(rng.nextInt(int32(hutch.slimes.len)))
      if hutch.slimes[chosen].ageUntilFullGrown <= 0:
        var target = -1
        for radius in 1 ..< 10:
          for i, other in hutch.slimes:
            if i == chosen or other.ageUntilFullGrown > 0:
              continue
            if other.cute == hutch.slimes[chosen].cute:
              continue
            if max(abs(other.tileX - hutch.slimes[chosen].tileX),
                   abs(other.tileY - hutch.slimes[chosen].tileY)) > radius:
              continue
            target = i
            break
          if target >= 0:
            break
        if target >= 0:
          hutch.mateWith(chosen, target, rng)
          inc result.matingsPerformed
    dec hutch.slimeMatingsLeft
  # SlimeHutch.cs:125: next day's allowance.
  hutch.slimeMatingsLeft = hutch.slimes.len div 5 + 1
  result.matingsLeft = hutch.slimeMatingsLeft
  # GreenSlime.dayUpdate (GreenSlime.cs:779-782), run by base.DayUpdate:
  # a baby's remaining growth time halves every day.
  for slime in hutch.slimes.mitems:
    if slime.ageUntilFullGrown > 0:
      slime.ageUntilFullGrown = slime.ageUntilFullGrown div 2

# --- typed save bridge -----------------------------------------------------

proc hutchFromBuilding*(building: BuildingState): SlimeHutchState =
  ## The typed Building fields are the persisted SlimeHutch interior
  ## (SlimeHutch.cs:14-18); this rebuilds the pure day-pass state from them.
  result.waterSpots = building.slimeWaterSpots
  result.slimeMatingsLeft = building.slimeMatingsLeft
  for i, slime in building.slimes:
    result.slimes.add SlimeState(
      id: (if slime.id > 0: slime.id else: i + 1),
      color: slime.color, cute: slime.cute,
      ageUntilFullGrown: slime.ageUntilFullGrown,
      tileX: slime.tileX, tileY: slime.tileY)

proc writeBack*(hutch: SlimeHutchState, building: var BuildingState) =
  ## Copies the day pass back into the typed building view. The save layer
  ## then rewrites only the XML fields it owns.
  building.slimeWaterSpots = hutch.waterSpots
  building.slimeMatingsLeft = hutch.slimeMatingsLeft
  building.slimes.setLen(0)
  for slime in hutch.slimes:
    building.slimes.add SlimeSaveState(
      id: slime.id, name: "Green Slime", color: slime.color,
      cute: slime.cute, ageUntilFullGrown: slime.ageUntilFullGrown,
      tileX: slime.tileX, tileY: slime.tileY)

type
  SlimeBallHarvest* = object
    ## What breaking one (BC)56 gives.
    slimeCount*: int
    petrifiedSlimeCount*: int

proc harvestSlimeBall*(daysPlayed: int, uniqueGameId: int64,
                       tileX, tileY: int): SlimeBallHarvest =
  ## Object.CheckForActionOnSlimeBall (Object.cs:4273-4316): a fresh
  ## Utility.CreateRandom(daysPlayed, uniqueIDForThisGame, x*77, y*777, 2)
  ## stream gives 10..20 Slime (766) and a Petrified Slime (557) for every
  ## successive 33% roll. Facing only scales debris speed, not the items.
  var rng = createRandom(float(daysPlayed), float(uniqueGameId),
                         float(tileX) * 77.0, float(tileY) * 777.0, 2.0)
  result.slimeCount = int(rng.nextInt(10, 21))
  while rng.nextDouble() < 0.33:
    inc result.petrifiedSlimeCount

proc collectSlimeBall*(balls: var seq[SlimeBall], tileX, tileY: int): bool =
  ## Remove the ball on a tile. Returns true when one was there.
  for i, ball in balls:
    if ball.x == tileX and ball.y == tileY:
      balls.delete(i)
      return true
  false
