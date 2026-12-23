## Quarry day update, kept pure so the host and the tests share it.
##
## The Quarry is not its own map in Stardew Valley 1.6: it is the north-east
## region of Mountain (Mountain.cs:238-321) and the quarry mine shaft is a
## MineShaft side branch entered with `Game1.enterMine(77377)`
## (MineShaft.cs:50, :2752-2820). Mountain.cs:59-61 runs the update ten times
## when the location is constructed, then once per DayUpdate (:219).
##
## The RNG is injected as a CompatRandom because vanilla uses Game1.random, not
## the day-save stream. The tile predicate stands in for
## Mountain.isTileOpenForQuarryStone (:323-330), which needs Diggable + no
## collision/terrain feature/object.

import ./rng
import ./crops
import ./terrain_features
import std/strutils

const
  QuarryRectX* = 106
  QuarryRectY* = 13
  QuarryRectW* = 22
  QuarryRectH* = 22

type
  QuarrySpawnKind* = enum
    qsTree, qsObject

  QuarrySpawn* = object
    ## One thing quarryDayUpdate placed. For qsTree, `treeType` is 1..2 and
    ## `growthStage` is 1 (Tree(string, 1)); for qsObject, `itemId` and
    ## `minutesUntilReady` are the Object fields.
    kind*: QuarrySpawnKind
    x*, y*: int
    itemId*: string
    minutesUntilReady*: int
    treeType*: int
    growthStage*: int

proc quarrySpawnAttempts*(year: int): int =
  ## Mountain.cs:241: Math.Min(16, 5 + year * 2).
  min(16, 5 + year * 2)

proc quarryDayUpdate*(rng: var CompatRandom, year: int,
                      tileOpen: proc(x, y: int): bool): seq[QuarrySpawn] =
  ## Mountain.quarryDayUpdate (Mountain.cs:238-321), branch order preserved.
  ## `tileOpen` is isTileOpenForQuarryStone; it does not consume RNG.
  result = @[]
  let attempts = quarrySpawnAttempts(year)
  for _ in 0 ..< attempts:
    # Utility.getRandomPositionInThisRectangle, Utility.cs:7150-7154.
    let x = int(rng.nextInt(int32(QuarryRectX),
                           int32(QuarryRectX + QuarryRectW)))
    let y = int(rng.nextInt(int32(QuarryRectY),
                           int32(QuarryRectY + QuarryRectH)))
    if not tileOpen(x, y):
      continue
    if rng.nextDouble() < 0.06:
      result.add QuarrySpawn(kind: qsTree, x: x, y: y,
                             treeType: 1 + int(rng.nextInt(2)),
                             growthStage: 1)
    elif rng.nextDouble() < 0.02:
      if rng.nextDouble() < 0.1:
        result.add QuarrySpawn(kind: qsObject, x: x, y: y, itemId: "46",
                               minutesUntilReady: 12)
      else:
        result.add QuarrySpawn(kind: qsObject, x: x, y: y,
                               itemId: $((int(rng.nextInt(7)) + 1) * 2),
                               minutesUntilReady: 5)
    elif rng.nextDouble() < 0.04:
      result.add QuarrySpawn(kind: qsObject, x: x, y: y,
                             itemId: (if rng.nextBool(0.15): "SeedSpot"
                                      else: "590"),
                             minutesUntilReady: 0)
    elif rng.nextDouble() < 0.15:
      if rng.nextDouble() < 0.001:
        result.add QuarrySpawn(kind: qsObject, x: x, y: y, itemId: "765",
                               minutesUntilReady: 16)
      elif rng.nextDouble() < 0.1:
        result.add QuarrySpawn(kind: qsObject, x: x, y: y, itemId: "764",
                               minutesUntilReady: 8)
      elif rng.nextDouble() < 0.33:
        result.add QuarrySpawn(kind: qsObject, x: x, y: y, itemId: "290",
                               minutesUntilReady: 5)
      else:
        result.add QuarrySpawn(kind: qsObject, x: x, y: y, itemId: "751",
                               minutesUntilReady: 3)
    elif rng.nextDouble() < 0.1:
      result.add QuarrySpawn(kind: qsObject, x: x, y: y,
                             itemId: rng.choose(["BasicCoalNode0",
                                                "BasicCoalNode1"]),
                             minutesUntilReady: 5)
    else:
      result.add QuarrySpawn(kind: qsObject, x: x, y: y,
                             itemId: rng.choose(["32", "38", "40", "42",
                                                "668", "670"]),
                             minutesUntilReady: 2)

# ---------------------------------------------------------------------------
# Host runtime
# ---------------------------------------------------------------------------

type
  QuarryState* = object
    ## Runtime view of Mountain's objects/terrainFeatures in the quarry
    ## rectangle. Vanilla persists them in the Mountain GameLocation node; the
    ## port keeps them in memory for now (documented pending), seeded from the
    ## constructor's ten passes.
    spawns*: seq[QuarrySpawn]
    initialized*: bool
    rng*: CompatRandom

proc initQuarryState*(seed: int32): QuarryState =
  QuarryState(rng: initCompatRandom(seed))

proc quarryPasses*(state: var QuarryState, year: int,
                   tileOpen: proc(x, y: int): bool, passes: int) =
  for _ in 0 ..< passes:
    for spawn in quarryDayUpdate(state.rng, year, tileOpen):
      state.spawns.add spawn

proc quarryIndexAt*(state: QuarryState, x, y: int): int =
  for i, spawn in state.spawns:
    if spawn.x == x and spawn.y == y:
      return i
  -1

proc quarryBlocks*(state: QuarryState, x, y: int): bool =
  ## Every quarry stone/ore/tree is an Object or a Tree terrain feature, so it
  ## blocks the tile (Object.isPassable false; Tree.isPassable false while it
  ## is not a stump).
  state.quarryIndexAt(x, y) >= 0

proc takeQuarrySpawn*(state: var QuarryState, x, y: int): QuarrySpawn =
  let index = state.quarryIndexAt(x, y)
  if index < 0:
    return
  result = state.spawns[index]
  state.spawns.delete(index)

proc quarryDisplayItemId*(spawn: QuarrySpawn): string =
  ## The Objects-atlas cell to draw. Coal nodes and seed spots are not plain
  ## Object ids, so they borrow the coal/mixed-seed icon; everything else is
  ## already a numeric Object id.
  if spawn.kind != qsObject:
    return ""
  if spawn.itemId.startsWith("BasicCoalNode"):
    return "382"
  if spawn.itemId == "SeedSpot":
    return "770"
  spawn.itemId

proc quarryTrees*(state: QuarryState): seq[TreeState] =
  ## The stage-1 trees quarryDayUpdate placed, for the scene layer. Mountain
  ## places ordinary Trees (Mountain.cs:238-321), so they draw with the same
  ## terrain atlas as the Farm.
  for spawn in state.spawns:
    if spawn.kind != qsTree:
      continue
    result.add TreeState(tileX: spawn.x, tileY: spawn.y,
                         growthStage: max(1, spawn.growthStage),
                         treeType: $max(1, spawn.treeType), health: 10)

proc quarryObjectStates*(state: QuarryState): seq[MapObjectState] =
  ## Objects for the scene layer. Trees are drawn separately by
  ## quarryTrees (the terrain atlas binds them now).
  for spawn in state.spawns:
    if spawn.kind != qsObject:
      continue
    result.add MapObjectState(tileX: spawn.x, tileY: spawn.y,
                              itemId: spawn.itemId,
                              spriteIndex: quarryDisplayItemId(spawn),
                              name: spawn.itemId,
                              category: -999,
                              health: spawn.minutesUntilReady)

proc quarryLoot*(spawn: QuarrySpawn): tuple[itemId: string, count: int] =
  ## What a broken quarry node yields. Stone/ore/gem objects drop themselves;
  ## the two special Object constructors are resolved to their real items.
  case spawn.kind
  of qsTree:
    ("388", 1)                       # one Wood from a stage-1 tree
  of qsObject:
    if spawn.itemId.startsWith("BasicCoalNode"):
      ("382", 1)                     # Coal
    elif spawn.itemId == "SeedSpot":
      ("770", 1)                     # Mixed Seeds
    else:
      (spawn.itemId, 1)
