## Lane P+N-core (Wave 2) — grid A* pathfinding and living-NPC schedule tick.
##
## Exercises sim/pathfind.nim and sim/npc.nim together against synthetic
## passability grids so the behavior is verifiable without loading real Town
## map JSON or the PS3 toolchain. Run host-only:
##   nim c -r --hints:off --warnings:off --path:src tests/test_pathfind_npc.nim

import std/[tables, unittest]
import stardew_ps3/sim/[npc, pathfind]
import stardew_ps3/content/[npc as npcdata]

proc makeGrid(width, height: int, blocked: seq[(int, int)]): proc(tx, ty: int): bool =
  ## Build a closure over an explicit blocked-tile set. Tiles outside the
  ## rectangle are impassable, matching GameMap.isTileOnMap semantics used by
  ## collision.isTilePassable.
  var blockSet = initTable[int, bool]()
  for b in blocked:
    blockSet[b[0] * width + b[1]] = true
  result = proc(tx, ty: int): bool =
    if tx < 0 or ty < 0 or tx >= width or ty >= height:
      return false
    not blockSet.hasKey(tx * width + ty)

suite "grid A* pathfinding":
  test "straight horizontal line yields every intermediate tile":
    let passable = makeGrid(10, 10, @[])
    let route = findPath(passable, Point(x: 1, y: 5), Point(x: 6, y: 5))
    check route.len == 5
    check route[0] == Point(x: 2, y: 5)
    check route[^1] == Point(x: 6, y: 5)
    # Travel order: consecutive tiles differ by exactly one axis step.
    for i in 1 ..< route.len:
      let dx = abs(route[i].x - route[i-1].x)
      let dy = abs(route[i].y - route[i-1].y)
      check dx + dy == 1

  test "wall forces detour around obstacle":
    # Vertical wall at x=4 spanning rows 3..7; start left, goal right.
    var wall: seq[(int,int)] = @[]
    for y in 3..7:
      wall.add((4, y))
    let passable = makeGrid(10, 10, wall)
    let route = findPath(passable, Point(x: 2, y: 5), Point(x: 6, y: 5))
    check route.len > 4              # longer than the straight-line distance
    check route[^1] == Point(x: 6, y: 5)
    # No waypoint may sit on a blocked tile.
    for p in route:
      check passable(p.x, p.y)

  test "unreachable target returns empty route":
    # Fully enclosed goal at (8,8) by a ring of blocked tiles.
    var ring: seq[(int,int)] = @[]
    for d in [(7,8),(9,8),(8,7),(8,9)]:
      ring.add(d)
    let passable = makeGrid(10, 10, ring)
    let route = findPath(passable, Point(x: 1, y: 1), Point(x: 8, y: 8))
    check route.len == 0

  test "start equals goal returns empty route":
    let passable = makeGrid(10, 10, @[])
    let route = findPath(passable, Point(x: 3, y: 3), Point(x: 3, y: 3))
    check route.len == 0

  test "straight-line tie-break keeps the route single-turn":
    ## PathFindController.cs:465-467 adds -2 to a candidate's priority when
    ## it continues a straight line through the current node and its parent.
    ## On an open diagonal run every 8-tile route costs the same, so this is
    ## the only thing stopping the A* from zig-zagging (removing the term
    ## turns this route into (3,5),(3,6),(4,6),(4,7),(4,8),(5,8),(5,9)). The
    ## exact tile list is pinned; changing the tie-break must update it.
    let passable = makeGrid(10, 10, @[])
    let route = findPath(passable, Point(x: 2, y: 5), Point(x: 6, y: 9))
    const expected = [
      Point(x: 3, y: 5), Point(x: 4, y: 5), Point(x: 5, y: 5),
      Point(x: 6, y: 5), Point(x: 6, y: 6), Point(x: 6, y: 7),
      Point(x: 6, y: 8), Point(x: 6, y: 9)]
    check route == @expected

  test "a zero bonus does not perturb the pinned route":
    ## getPreferenceValueForTerrainType contributes 0 when the Back layer
    ## carries no Type property, so threading the hook in must not move the
    ## route (PathFindController.cs:463-467 with a 0-everywhere map).
    let passable = makeGrid(10, 10, @[])
    let bonus = proc(tx, ty: int): int = 0
    let route = findPath(passable, Point(x: 2, y: 5), Point(x: 6, y: 9),
                         bonus)
    const expected = [
      Point(x: 3, y: 5), Point(x: 4, y: 5), Point(x: 5, y: 5),
      Point(x: 6, y: 5), Point(x: 6, y: 6), Point(x: 6, y: 7),
      Point(x: 6, y: 8), Point(x: 6, y: 9)]
    check route == @expected

  test "terrain bonus steers the route onto cheaper tiles":
    ## A Stone column should win over the pinned open-grid route when the
    ## bonus (-7) outweighs the straight-line -2 per step
    ## (PathFindController.cs:463-467 with :539-548's preference values).
    let passable = makeGrid(10, 10, @[])
    var stoneColumn = initTable[int, bool]()
    for y in 0 ..< 10:
      stoneColumn[5 * 10 + y] = true
    let bonus = proc(tx, ty: int): int =
      if stoneColumn.hasKey(tx * 10 + ty): -7 else: 0
    let route = findPath(passable, Point(x: 2, y: 5), Point(x: 6, y: 9),
                         bonus)
    check route.len == 8
    check route[^1] == Point(x: 6, y: 9)
    for p in route:
      check passable(p.x, p.y)
    # The route must actually detour through the stone column.
    var crosses = false
    for p in route:
      if stoneColumn.hasKey(p.x * 10 + p.y):
        crosses = true
    check crosses

suite "living NPC schedule tick":
  proc pierreLikeEntity(): tuple[npc: NpcEntity, passable: proc(tx,ty:int):bool] =
    ## A character shaped like Pierre's default schedule but confined to a
    ## small open grid so movement is deterministic and quick to assert.
    var scripts = initTable[string, string]()
    scripts["default"] = "610 Town 2 2 / 900 Town 6 2 faceDirection \"Working\" / 1800 Town 2 2 sleep"
    let parsed = parseScheduleScript("default", scripts["default"], scripts)
    var character = CharacterData(name: "PierreTest", homeLocation: "Town",
                                  defaultTileX: 2, defaultTileY: 2,
                                  scheduleRaw: scripts)
    let entity = newNpcEntity(character, parsed)
    (entity, makeGrid(10, 10, @[]))

  test "spawn sits on the first entry position":
    let (npc, _) = pierreLikeEntity()
    check npc.locationName == "Town"
    check npc.tileX == 2
    check npc.tileY == 2
    check not npc.finished

  test "early clock idles until the 900 departure time":
    let (npc, passable) = pierreLikeEntity()
    # Before 900 nothing should move: pullNextEntry gates on entry.time.
    updateNpc(npc, passable, 610)
    check npc.tileX == 2
    check npc.tileY == 2
    check npc.activeRoute.len == 0

  test "at departure time the NPC walks toward the next waypoint":
    let (npc, passable) = pierreLikeEntity()
    updateNpc(npc, passable, 900)
    # Route computed from (2,2) toward (6,2); first tick consumes one tile.
    check npc.tileX > 2 or npc.activeRoute.len > 0
    # Tick repeatedly until arrival at the scheduled target tile.
    var guard = 0
    while (npc.activeRoute.len > 0 or npc.entryIndex < npc.schedule.entries.len) and guard < 100:
      updateNpc(npc, passable, 900)
      inc guard
    check npc.tileX == 6
    check npc.tileY == 2
    # End-of-route facing/behavior applied: entry said faceDirection + message.
    check npc.facing == 2   # Down is the vanilla default when unspecified here

  test "cross-map entry teleports instead of walking":
    var scripts = initTable[string, string]()
    scripts["default"] = "610 Town 2 2 / 900 Mountain 5 5"
    let parsed = parseScheduleScript("default", scripts["default"], scripts)
    var character = CharacterData(name: "Teleporter", homeLocation: "Town",
                                  defaultTileX: 2, defaultTileY: 2,
                                  scheduleRaw: scripts)
    let npc = newNpcEntity(character, parsed)
    let passable = makeGrid(10, 10, @[])
    updateNpc(npc, passable, 900)
    # Different location => instant teleport, no walk segment built.
    check npc.locationName == "Mountain"
    check npc.tileX == 5
    check npc.tileY == 5
    check npc.activeRoute.len == 0

  test "finished flag set after last entry consumed":
    let (npc, passable) = pierreLikeEntity()
    var guard = 0
    while not npc.finished and guard < 200:
      updateNpc(npc, passable, 1800)
      inc guard
    check npc.finished
    check npc.tileX == 2
    check npc.tileY == 2
