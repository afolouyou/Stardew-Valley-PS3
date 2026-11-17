## Grid A* pathfinding for NPC schedule routes.
##
## Mirrors the role of PathFindController.findPathForNPCSchedules
## (StardewValley.Pathfinding/*.cs) for the single-location case the port
## needs in Wave 2: an NPC walking inside Town from one tile to another.
## Cross-location routing (getLocationRoute / warp chains) is deferred;
## when a schedule entry names a location other than the NPC's current one,
## callers teleport instead of pathing, matching vanilla's fallback behavior
## for unreachable or cross-map hops.
##
## Leaf module with zero sim dependencies: callers inject a passability
## predicate (typically wrapping collision.isTilePassable) so this file stays
## presentation-free and allocation-light, able to run per-NPC per-tick on the
## PS3 PPU without stressing the 128 MiB heap. Keep it that way.

import std/[heapqueue, tables]

type
  Point* = object
    x*, y*: int

  NodeKey = int   # packed (y shl 16) or x, bounded by map dimensions well
                  # under 65536 tiles per axis.

proc packKey(x, y: int): NodeKey =
  (y shl 16) or x

const
  MaxExpansions* = 4096   ## Hard ceiling per search. Vanilla caps schedule
                          ## pathfinding at 30000 ms of work
                          ## (NPC.cs:5378); 4096 tile expansions is far more
                          ## than any Town-sized hop needs and bounds worst-case
                          ## cost if a target is unreachable.

iterator neighbors(p: Point): Point =
  ## Four-connected grid movement, matching vanilla's NPC scheduling which
  ## never diagonals between waypoints (Character.MovePosition handles smooth
  ## motion separately from discrete route steps).
  yield Point(x: p.x, y: p.y - 1)      # up
  yield Point(x: p.x + 1, y: p.y)      # right
  yield Point(x: p.x, y: p.y + 1)      # down
  yield Point(x: p.x - 1, y: p.y)      # left

proc manhattan(a, b: Point): int =
  abs(a.x - b.x) + abs(a.y - b.y)

type QueueItem = object
  fScore*: int
  key*: NodeKey

proc `<`(a, b: QueueItem): bool =
  a.fScore < b.fScore

proc findPath*(mapIsPassable: proc(tx, ty: int): bool,
               start, goal: Point,
               tileBonus: proc(tx, ty: int): int = nil): seq[Point] =
  ## Returns the list of tiles from start (exclusive) to goal (inclusive),
  ## in travel order, or an empty seq when no path exists within
  ## MaxExpansions. Uses a binary heap keyed on fScore with lazy deletion via
  ## the closed set, avoiding decrease-key bookkeeping.
  ##
  ## `tileBonus` reproduces getPreferenceValueForTerrainType
  ## (PathFindController.cs:539-548): lower values win ties, so paths prefer
  ## Stone over Wood over Dirt over Grass when the map marks Back Type.
  ## Nil keeps plain g + Manhattan ordering for the generic caller.
  result = newSeq[Point]()
  if start == goal:
    return
  var open = initHeapQueue[QueueItem]()
  var cameFrom = initTable[NodeKey, NodeKey]()
  var gScore = initTable[NodeKey, int]()
  var closed = initTable[NodeKey, bool]()

  let startKey = packKey(start.x, start.y)
  let goalKey = packKey(goal.x, goal.y)
  gScore[startKey] = 0
  var startBonus = 0
  if tileBonus != nil:
    startBonus = tileBonus(start.x, start.y)
  open.push(QueueItem(fScore: manhattan(start, goal) + startBonus,
                      key: startKey))

  var expansions = 0
  while open.len > 0 and expansions < MaxExpansions:
    let current = open.pop()
    if closed.hasKey(current.key):
      continue
    closed[current.key] = true
    inc expansions

    let cx = current.key and 0xFFFF
    let cy = current.key shr 16
    if current.key == goalKey:
      # Reconstruct backwards then reverse into travel order.
      var node = current.key
      while node != startKey:
        let nx = node and 0xFFFF
        let ny = node shr 16
        result.add(Point(x: nx, y: ny))
        node = cameFrom[node]
      # Reverse in place manually: std/sequtils' reverse template does not
      # resolve reliably on a proc's implicit `result` variable across all
      # Nim versions used by this project's toolchains.
      var lo = 0
      var hi = result.len - 1
      while lo < hi:
        let tmp = result[lo]
        result[lo] = result[hi]
        result[hi] = tmp
        inc lo
        dec hi
      return

    # Vanilla adds -2 to a candidate's priority when it continues a straight
    # line through the current node and its parent
    # (PathFindController.cs:465-467), which keeps routes from zig-zagging
    # when two directions tie.
    var prevX = -1
    var prevY = -1
    let prevKey = cameFrom.getOrDefault(current.key, 0)
    if cameFrom.hasKey(current.key):
      prevX = prevKey and 0xFFFF
      prevY = prevKey shr 16

    for nb in neighbors(Point(x: cx, y: cy)):
      let nk = packKey(nb.x, nb.y)
      if closed.hasKey(nk):
        continue
      if not mapIsPassable(nb.x, nb.y):
        continue
      let tentativeG = gScore.getOrDefault(current.key, int.high) + 1
      if tentativeG < gScore.getOrDefault(nk, int.high):
        cameFrom[nk] = current.key
        gScore[nk] = tentativeG
        var f = tentativeG + manhattan(nb, goal)
        if tileBonus != nil:
          f += tileBonus(nb.x, nb.y)
        if (nb.x == cx and nb.x == prevX) or (nb.y == cy and nb.y == prevY):
          f -= 2
        open.push(QueueItem(fScore: f, key: nk))
  # Unreachable within budget: caller decides whether to teleport or idle.
  result.setLen(0)
