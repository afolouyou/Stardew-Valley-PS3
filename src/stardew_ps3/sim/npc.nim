## Living NPC entity for the PS3 port (Wave 2 lane N-core + P).
##
## Holds one Town NPC's runtime state and advances it against the schedule
## parsed by content/npc.nim (vanilla textual format, NPC.cs:5447-5746) using
## the grid A* in sim/pathfind.nim. This module is presentation-free and does
## not import render/, ps3_main, or save_xml — it operates on pixel positions
## and a tile-grid route so host tests can drive it deterministically.
##
## Movement is per-frame like vanilla: schedule pulls (ten-minute ticks)
## start a route or teleport, and walkFrame shifts position speed px per
## call through the moveCharacter + Character.MovePosition pair
## (PathFindController.cs:259-340, Character.cs:838/:854/:870).
##
## Cross-location hops are teleports, matching vanilla's behavior when a
## schedule entry names another map: pathfindToNextScheduleLocation builds a
## warp chain via getLocationRoute (NPC.cs:5343-5446), but only the player's
## current map is loaded here, so off-screen entities snap to their target
## instead of pathing against the wrong map's collision.

import std/[math, options]
import ../content/npc
import ./[collision, pathfind]

type
  NpcEntity* = ref object
    data*: CharacterData
    locationName*: string      ## Current map name ("Town", "FarmHouse", ...).
    positionX*, positionY*: float32
                               ## Vanilla position: the sprite's top-left in
                               ## pixels. Tile snaps put this at tile * 64
                               ## exactly (NPC.setTilePosition,
                               ## NPC.cs:7128-7131), so float32 holds tile
                               ## coordinates losslessly.
    facing*: int               ## 0=up 1=right 2=down 3=left (Character enum).
    schedule*: ParsedSchedule  ## Resolved for today's season/day.
    entryIndex*: int           ## Index of the next schedule entry to pursue.
    activeRoute*: seq[Point]   ## Tiles still to walk this segment.
    finished*: bool            ## True after the last schedule entry resolves;
                               ## caller may keep ticking but nothing moves.
    lastEntryTime*: int        ## Departure time of the last consumed entry.
                               ## Vanilla's `val` starts at 610 and becomes the
                               ## adjusted time of each entry, which the 'a'
                               ## adjustment clamps against
                               ## (NPC.cs:5695-5724).

const
  DefaultFacing* = 2           ## Down, matching vanilla's faceDirection(2)
                               ## default in NPC constructors (NPC.cs:783-801).
  NpcSpeed = 2                 ## Character.speed default for a walking NPC
                               ## (NPC.cs:784 passes 2 to the Character ctor).
  NpcBoxWidth = 48.0           ## Character.GetBoundingBox for a standard
                               ## 16-wide sprite: GetSpriteWidthForPositioning
                               ## * 4 * 3 / 4 (Character.cs:1347-1355).
  NpcBoxHeight = 32.0
  NpcBoxOffsetX = 8.0          ## Bounding-box offset from position
                               ## (Character.cs:1353-1355).
  NpcBoxOffsetY = 16.0
  WalkSpeedPx = float32(NpcSpeed)  ## MovePosition shifts speed + addedSpeed
                               ## px per frame with speed 2 and addedSpeed 0
                               ## (Character.cs:838/:854/:870).
  NpcPixelsPerTenMinutes* = 840 ## The vanilla pace anchor: 60 fps at 2 px per
                               ## frame for the 7 s (700 ms each,
                               ## Game1.cs:2139) of one ten-minute step. The
                               ## port walks per frame now, so this constant
                               ## is documentation and a test oracle, not a
                               ## budget.

proc standingPixelX*(npc: NpcEntity): float32 =
  ## Character.StandingPixel: the bounding-box center
  ## (Character.cs:1347-1355 + :352).
  npc.positionX + NpcBoxOffsetX + NpcBoxWidth / 2.0

proc standingPixelY*(npc: NpcEntity): float32 =
  npc.positionY + NpcBoxOffsetY + NpcBoxHeight / 2.0

proc standingTileX*(npc: NpcEntity): int =
  ## Character.Tile (Character.cs:361-369): standing pixel / 64, floored.
  int(floor(npc.standingPixelX / 64.0))

proc standingTileY*(npc: NpcEntity): int =
  int(floor(npc.standingPixelY / 64.0))

proc snapToTile*(npc: NpcEntity, tx, ty: int) =
  ## NPC.setTilePosition (NPC.cs:7128-7131): position = tile * 64. With the
  ## standard box the standing pixel then sits at tile*64 + 32, so Tile
  ## floors back to (tx, ty) exactly.
  npc.positionX = float32(tx * 64)
  npc.positionY = float32(ty * 64)

proc newNpcEntity*(character: CharacterData,
                   schedule: ParsedSchedule): NpcEntity =
  ## Spawn an NPC at the schedule's first entry position, which is what
  ## vanilla uses as the starting point when no earlier entry applies yet
  ## (NPC.cs:5545-5548, :5695-5700).
  new(result)
  result.data = character
  result.schedule = schedule
  result.facing = DefaultFacing
  if schedule.entries.len > 0:
    let first = schedule.entries[0]
    result.locationName = first.locationName
    result.snapToTile(first.tileX, first.tileY)
    result.facing = first.facing
    result.entryIndex = 1   # First entry is the spawn point, already reached.
  else:
    # No usable entries: fall back to the character's home/default tile so the
    # entity still has a legal standing position.
    result.locationName = character.homeLocation
    result.snapToTile(character.defaultTileX, character.defaultTileY)
    result.entryIndex = 0
  result.activeRoute = @[]
  result.finished = false
  result.lastEntryTime = 610   # NPC.cs:5494 `int val = 610;`

proc currentTarget(npc: NpcEntity): Option[ScheduleEntry] =
  ## The schedule entry whose target the NPC is currently heading toward, if
  ## any. Entries are consumed in order; entryIndex tracks progress.
  if npc.entryIndex >= npc.schedule.entries.len:
    return none(ScheduleEntry)
  some(npc.schedule.entries[npc.entryIndex])

proc pullNextEntry(npc: NpcEntity,
                   mapIsPassable: proc(tx, ty: int): bool,
                   currentTime: int,
                   tileBonus: proc(tx, ty: int): int = nil,
                   currentLocation = "") =
  ## Begin pursuing the next schedule entry: either teleport (instant or
  ## cross-map) or compute a walking route. Advances entryIndex so repeated
  ## pulls don't revisit the same target.
  let entryOpt = currentTarget(npc)
  if entryOpt.isNone:
    npc.finished = true
    return
  let entry = entryOpt.get
  # 'a' entries depart EARLIER by the walking time of their route, rounded to
  # ten minutes and clamped to the previous entry's time (NPC.cs:5703-5724):
  #   num9 = round((routePixels / 2) / (7000 / 1000 * 60)) * 10
  # The port has the A* route at this point, so it uses the real path length;
  # cross-map entries keep the raw time because the route spans maps the port
  # teleports over.
  var effectiveTime = entry.time
  # Only the player's current map is loaded, so mapIsPassable describes that
  # map. Computing a route for an off-screen NPC against it would be wrong;
  # those NPCs are not visible, so they snap to the target instead (vanilla
  # only updates characters in the current location, GameLocation.cs:4350).
  let offScreen = currentLocation.len > 0 and
                  entry.locationName == npc.locationName and
                  npc.locationName != currentLocation
  if entry.instant and entry.locationName == npc.locationName and not offScreen:
    let probe = findPath(mapIsPassable,
                         Point(x: npc.standingTileX, y: npc.standingTileY),
                         Point(x: entry.tileX, y: entry.tileY),
                         tileBonus)
    let routePixels = max(probe.len - 1, 0) * 64
    const RealMsPerTenMinutes = 7000   # Game1.realMilliSecondsPerGameTenMinutes
    let tenMinuteSteps =
      int(round(float(routePixels div 2) / float(RealMsPerTenMinutes div 1000 * 60))) * 10
    effectiveTime = max(npc.lastEntryTime, entry.time - tenMinuteSteps)
  if effectiveTime > currentTime:
    # Not yet scheduled to depart; idle here.
    return
  # Vanilla's `val` (NPC.cs:5695-5724) is only updated for entries with a
  # non-zero time: a time-0 command warps immediately and `continue`s before
  # `val = num5`. Keeping 610 there matters because the next 'a' entry clamps
  # against `val` with Math.Max.
  if entry.time != 0:
    npc.lastEntryTime = effectiveTime
  if entry.instant or entry.locationName != npc.locationName or offScreen:
    # Instantaneous ('a'-prefixed) or cross-map: teleport directly.
    npc.locationName = entry.locationName
    npc.snapToTile(entry.tileX, entry.tileY)
    npc.facing = entry.facing
    npc.activeRoute = @[]
    inc npc.entryIndex
    return
  # Same-location walking hop: compute the A* segment now, with the map's
  # terrain preference feeding getPreferenceValueForTerrainType
  # (PathFindController.cs:539-548) when the caller supplies it.
  npc.activeRoute = findPath(mapIsPassable,
                             Point(x: npc.standingTileX,
                                   y: npc.standingTileY),
                             Point(x: entry.tileX, y: entry.tileY),
                             tileBonus)
  if npc.activeRoute.len == 0:
    # Unreachable within MaxExpansions: snap to target like vanilla's
    # teleport-on-failure fallback, then mark the entry consumed.
    npc.snapToTile(entry.tileX, entry.tileY)
    npc.facing = entry.facing
    inc npc.entryIndex

proc finishEntry(npc: NpcEntity) =
  ## End-of-route behavior: apply the entry's final facing and consume it.
  ## Vanilla pops the last waypoint, Halts and faceDirections
  ## (PathFindController.cs:266-283), then endOfRouteMessage/endBehavior run
  ## through the NPC schedule hook.
  let arrivedAt = currentTarget(npc)
  if arrivedAt.isSome:
    npc.facing = arrivedAt.get.facing
    inc npc.entryIndex

proc walkFrame*(npc: NpcEntity) =
  ## One Character.MovePosition step for a walking NPC: steer toward the next
  ## waypoint from the bounding box, shift position speed px per frame, and
  ## pop the waypoint when the box fits inside the inflated tile rectangle.
  ## Callers run this once per fixed step (vanilla runs it every frame through
  ## PathFindController.moveCharacter, PathFindController.cs:259-340).
  if npc.finished or npc.activeRoute.len == 0:
    return
  let wp = npc.activeRoute[0]
  # Waypoint tile rect inflated (-2, 0) on x: left +2, right -2, height full
  # (PathFindController.cs:262-263).
  let rectLeft = float32(wp.x * 64 + 2)
  let rectRight = float32(wp.x * 64 + 62)
  let rectTop = float32(wp.y * 64)
  let rectBottom = float32(wp.y * 64 + 64)
  # Standard positioning box (Character.cs:1347-1355).
  let boxLeft = npc.positionX + NpcBoxOffsetX
  let boxRight = boxLeft + NpcBoxWidth
  let boxTop = npc.positionY + NpcBoxOffsetY
  let boxBottom = boxTop + NpcBoxHeight
  # Arrival: rect contains the box and rect.Bottom - box.Bottom >= 2
  # (PathFindController.cs:265).
  if boxLeft >= rectLeft and boxRight <= rectRight and
     boxTop >= rectTop and boxBottom <= rectBottom and
     rectBottom - boxBottom >= 2.0:
    # Pop the consumed waypoint so the route shrinks toward the target.
    var remaining = newSeqOfCap[Point](npc.activeRoute.len - 1)
    for i in 1 ..< npc.activeRoute.len:
      remaining.add npc.activeRoute[i]
    npc.activeRoute = remaining
    if npc.activeRoute.len == 0:
      npc.finishEntry()
    return
  # Direction selection reproduces moveCharacter's branches
  # (PathFindController.cs:313-330); MovePosition then shifts speed px and
  # faces that way (Character.cs:838/:854/:870). addedSpeed is 0 for a
  # schedule walk, so the shift is exactly WalkSpeedPx.
  if boxLeft < rectLeft and boxRight < rectRight:
    npc.positionX += WalkSpeedPx
    npc.facing = 1
  elif boxRight > rectRight and boxLeft > rectLeft:
    npc.positionX -= WalkSpeedPx
    npc.facing = 3
  elif boxTop <= rectTop:
    npc.positionY += WalkSpeedPx
    npc.facing = 2
  elif boxBottom >= rectBottom - 2.0:
    npc.positionY -= WalkSpeedPx
    npc.facing = 0

proc updateNpc*(npc: NpcEntity,
                mapIsPassable: proc(tx, ty: int): bool,
                currentTime: int,
                tileBonus: proc(tx, ty: int): int = nil,
                currentLocation = "") =
  ## Ten-minute schedule tick: pull the next due entry (starting a route or
  ## teleporting). Pixel movement itself is per-frame through walkFrame,
  ## exactly where vanilla's frame loop runs controller.moveCharacter ->
  ## Character.MovePosition; an entry whose route is still being walked holds
  ## the schedule until the NPC arrives, matching a live controller in
  ## vanilla.
  if npc.finished:
    return
  if npc.schedule.noSchedule:
    # GOTO no_schedule sets followSchedule = false and returns no path
    # (NPC.cs:5487-5500): the NPC stays put for the rest of the day.
    npc.finished = true
    return
  if npc.activeRoute.len == 0:
    npc.pullNextEntry(mapIsPassable, currentTime, tileBonus, currentLocation)

# --- NPCController (event puppet) -------------------------------------------
#
# Vanilla NPCController (NPCController.cs:1-199) walks a character along a
# list of per-tile delta waypoints, with a pause on diagonal steps. It is what
# event scripts use to move actors; the port had only the A* schedule walker
# above. This is the pure movement core: collision against other puppets and
# the end-behavior callback stay with the (absent) event engine.

type
  NpcWaypointController* = ref object
    npc*: NpcEntity
    path*: seq[Point]        ## Per-step deltas in tiles (Vector2 in vanilla).
    pathIndex*: int
    loop*: bool
    pauseTime*: int          ## Milliseconds left of a diagonal pause; -1 idle.
    targetX*, targetY*: float32
    moving*: bool
    finished*: bool
    destroyAtNextTurn*: bool

proc currentPathX(c: NpcWaypointController): int =
  if c.pathIndex >= c.path.len: 0 else: c.path[c.pathIndex].x

proc currentPathY(c: NpcWaypointController): int =
  if c.pathIndex >= c.path.len: 0 else: c.path[c.pathIndex].y

proc setMoving(c: NpcWaypointController, newTarget: bool): bool =
  ## NPCController.setMoving (NPCController.cs:73-111). A diagonal step sets a
  ## pause equal to the Y delta and faces `X mod 4` instead of moving.
  if c.npc == nil or c.pathIndex >= c.path.len:
    return false
  let px = c.currentPathX
  let py = c.currentPathY
  var direction = 2
  if px > 0: direction = 1
  elif px < 0: direction = 3
  elif py < 0: direction = 0
  elif py > 0: direction = 2
  c.npc.facing = direction
  c.moving = false
  if px != 0 and py != 0:
    c.pauseTime = py
    c.npc.facing = px mod 4
    return true
  if newTarget:
    c.targetX = c.npc.positionX + float32(px * 64)
    c.targetY = c.npc.positionY + float32(py * 64)
  c.moving = true
  true

proc newNpcWaypointController*(npc: NpcEntity, path: seq[Point],
                               loop = false): NpcWaypointController =
  new(result)
  result.npc = npc
  result.path = path
  result.loop = loop
  result.pauseTime = -1
  discard result.setMoving(true)

proc destroyAtNextCrossroad*(c: NpcWaypointController) =
  c.destroyAtNextTurn = true

proc update*(c: NpcWaypointController, elapsedMs: int): bool =
  ## One controller tick. Returns true when the puppet is done (path ended or
  ## destroyAtNextTurn fired), mirroring NPCController.update's bool result
  ## (NPCController.cs:113-199). Movement is WalkSpeedPx per call because the
  ## caller runs this on the fixed 60 Hz step, exactly one Character.MovePosition.
  if c.npc == nil or c.finished:
    return true
  if c.pauseTime < 0:
    let dx = c.targetX - c.npc.positionX
    let dy = c.targetY - c.npc.positionY
    if abs(dx) >= WalkSpeedPx:
      c.npc.positionX += (if dx > 0: WalkSpeedPx else: -WalkSpeedPx)
    elif abs(dy) >= WalkSpeedPx:
      c.npc.positionY += (if dy > 0: WalkSpeedPx else: -WalkSpeedPx)
    let remaining = abs(c.targetX - c.npc.positionX) +
                    abs(c.targetY - c.npc.positionY)
    if remaining <= WalkSpeedPx:
      inc c.pathIndex
      if c.destroyAtNextTurn:
        c.finished = true
        return true
      if not c.setMoving(true):
        if c.loop:
          c.pathIndex = 0
          discard c.setMoving(true)
        else:
          c.finished = true
          return true
  else:
    c.pauseTime -= elapsedMs
    if c.pauseTime < 0:
      inc c.pathIndex
      if c.destroyAtNextTurn:
        c.finished = true
        return true
      if not c.setMoving(true):
        if c.loop:
          c.pathIndex = 0
          discard c.setMoving(true)
        else:
          c.finished = true
          return true
  false
