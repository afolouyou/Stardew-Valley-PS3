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
## warp chain via getLocationRoute (NPC.cs:5343-5446), but the port only has
## five maps loaded at once and Town NPCs rarely leave Town in the Wave 2
## milestone set (Pierre/Lewis stay put; Abigail visits Mountain/Forest/Beach
## which are unimplemented). Teleporting keeps the simulation honest without
## pretending we solved multi-map routing.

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

proc currentTarget(npc: NpcEntity): Option[ScheduleEntry] =
  ## The schedule entry whose target the NPC is currently heading toward, if
  ## any. Entries are consumed in order; entryIndex tracks progress.
  if npc.entryIndex >= npc.schedule.entries.len:
    return none(ScheduleEntry)
  some(npc.schedule.entries[npc.entryIndex])

proc pullNextEntry(npc: NpcEntity,
                   mapIsPassable: proc(tx, ty: int): bool,
                   currentTime: int,
                   tileBonus: proc(tx, ty: int): int = nil) =
  ## Begin pursuing the next schedule entry: either teleport (instant or
  ## cross-map) or compute a walking route. Advances entryIndex so repeated
  ## pulls don't revisit the same target.
  let entryOpt = currentTarget(npc)
  if entryOpt.isNone:
    npc.finished = true
    return
  let entry = entryOpt.get
  if entry.time > currentTime:
    # Not yet scheduled to depart; idle here.
    return
  if entry.instant or entry.locationName != npc.locationName:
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
                tileBonus: proc(tx, ty: int): int = nil) =
  ## Ten-minute schedule tick: pull the next due entry (starting a route or
  ## teleporting). Pixel movement itself is per-frame through walkFrame,
  ## exactly where vanilla's frame loop runs controller.moveCharacter ->
  ## Character.MovePosition; an entry whose route is still being walked holds
  ## the schedule until the NPC arrives, matching a live controller in
  ## vanilla.
  if npc.finished:
    return
  if npc.activeRoute.len == 0:
    npc.pullNextEntry(mapIsPassable, currentTime, tileBonus)
