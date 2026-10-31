## Living NPC entity for the PS3 port (Wave 2 lane N-core + P).
##
## Holds one Town NPC's runtime state and advances it against the schedule
## parsed by content/npc.nim (vanilla textual format, NPC.cs:5447-5746) using
## the grid A* in sim/pathfind.nim. This module is presentation-free and does
## not import render/, ps3_main, or save_xml — it operates purely on tile-grid
## positions so host tests can drive it deterministically.
##
## Cross-location hops are teleports, matching vanilla's behavior when a
## schedule entry names another map: pathfindToNextScheduleLocation builds a
## warp chain via getLocationRoute (NPC.cs:5343-5446), but the port only has
## five maps loaded at once and Town NPCs rarely leave Town in the Wave 2
## milestone set (Pierre/Lewis stay put; Abigail visits Mountain/Forest/Beach
## which are unimplemented). Teleporting keeps the simulation honest without
## pretending we solved multi-map routing.

import std/options
import ../content/npc
import ./[collision, pathfind]

type
  NpcEntity* = ref object
    data*: CharacterData
    locationName*: string      ## Current map name ("Town", "FarmHouse", ...).
    tileX*, tileY*: int        ## Standing tile, integer coordinates.
    facing*: int               ## 0=up 1=right 2=down 3=left (Character enum).
    schedule*: ParsedSchedule  ## Resolved for today's season/day.
    entryIndex*: int           ## Index of the next schedule entry to pursue.
    activeRoute*: seq[Point]   ## Tiles still to walk this segment.
    waitingUntilTime*: int     ## In-game minute until which the NPC idles at
                               ## its current waypoint before pulling the next
                               ## schedule entry. Mirrors vanilla's per-entry
                               ## time gate (NPC.cs:4117-4154).
    finished*: bool            ## True after the last schedule entry resolves;
                               ## caller may keep ticking but nothing moves.

const
  DefaultFacing* = 2           ## Down, matching vanilla's faceDirection(2)
                               ## default in NPC constructors (NPC.cs:783-801).
  NpcWalkSpeedTilesPerTick* = 1 ## One tile per schedule-tick step. Vanilla
                               ## interpolates smoothly between tiles inside a
                               ## PathFindController frame budget; the port
                               ## discretizes to keep host tests deterministic
                               ## and avoid sub-pixel drift accumulating across
                               ## many ticks.

proc newNpcEntity*(character: CharacterData,
                   schedule: ParsedSchedule): NpcEntity =
  ## Spawn an NPC at the schedule's first entry position, which is what
  ## vanilla uses as the starting point when no earlier entry applies yet
  ## (NPC.cs:5545-5548, :5695-5700).
  new(result)
  result.data = character
  result.schedule = schedule
  if schedule.entries.len > 0:
    let first = schedule.entries[0]
    result.locationName = first.locationName
    result.tileX = first.tileX
    result.tileY = first.tileY
    result.facing = first.facing
    result.entryIndex = 1   # First entry is the spawn point, already reached.
  else:
    # No usable entries: fall back to the character's home/default tile so the
    # entity still has a legal standing position.
    result.locationName = character.homeLocation
    result.tileX = character.defaultTileX
    result.tileY = character.defaultTileY
    result.facing = DefaultFacing
    result.entryIndex = 0
  result.activeRoute = @[]
  result.waitingUntilTime = 0
  result.finished = false

proc currentTarget(npc: NpcEntity): Option[ScheduleEntry] =
  ## The schedule entry whose target the NPC is currently heading toward, if
  ## any. Entries are consumed in order; entryIndex tracks progress.
  if npc.entryIndex >= npc.schedule.entries.len:
    return none(ScheduleEntry)
  some(npc.schedule.entries[npc.entryIndex])

proc pullNextEntry(npc: NpcEntity,
                   mapIsPassable: proc(tx, ty: int): bool,
                   currentTime: int) =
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
    npc.waitingUntilTime = entry.time
    return
  if entry.instant or entry.locationName != npc.locationName:
    # Instantaneous ('a'-prefixed) or cross-map: teleport directly.
    npc.locationName = entry.locationName
    npc.tileX = entry.tileX
    npc.tileY = entry.tileY
    npc.facing = entry.facing
    npc.activeRoute = @[]
    inc npc.entryIndex
    return
  # Same-location walking hop: compute the A* segment now.
  npc.activeRoute = findPath(mapIsPassable,
                             Point(x: npc.tileX, y: npc.tileY),
                             Point(x: entry.tileX, y: entry.tileY))
  if npc.activeRoute.len == 0:
    # Unreachable within MaxExpansions: snap to target like vanilla's
    # teleport-on-failure fallback, then mark the entry consumed.
    npc.tileX = entry.tileX
    npc.tileY = entry.tileY
    npc.facing = entry.facing
    inc npc.entryIndex

proc advanceOneTile(npc: NpcEntity): bool =
  ## Move the NPC one tile along its active route. Returns true when a step
  ## was taken. Updates facing from the direction of travel, matching how
  ## Character.MovePosition sets FacingDirection per axis (Farmer.cs:8463+).
  if npc.activeRoute.len == 0:
    return false
  let next = npc.activeRoute[0]
  let dx = next.x - npc.tileX
  let dy = next.y - npc.tileY
  # Derive facing from the single-axis delta; routes are four-connected so
  # exactly one component is nonzero.
  if dx > 0: npc.facing = ord(Right)
  elif dx < 0: npc.facing = ord(Left)
  elif dy > 0: npc.facing = ord(Down)
  elif dy < 0: npc.facing = ord(Up)
  npc.tileX = next.x
  npc.tileY = next.y
  # Drop the consumed waypoint so the route shrinks toward the target.
  var remaining = newSeqOfCap[Point](npc.activeRoute.len - 1)
  for i in 1 ..< npc.activeRoute.len:
    remaining.add npc.activeRoute[i]
  npc.activeRoute = remaining
  true

proc updateNpc*(npc: NpcEntity,
                mapIsPassable: proc(tx, ty: int): bool,
                currentTime: int) =
  ## Advance one NPC by a single schedule tick (called once per ten-minute
  ## clock step, mirroring Game1.performTenMinuteClockUpdate -> NPC.update
  ## dispatch in vanilla). Steps along the active route if present; otherwise
  ## pulls the next due entry. Idling NPCs with no pending movement simply
  ## wait until their time arrives.
  if npc.finished:
    return
  if npc.activeRoute.len > 0:
    discard npc.advanceOneTile()
    if npc.activeRoute.len == 0:
      # Arrived at the waypoint; apply end-of-route facing/behavior next tick.
      let arrivedAt = currentTarget(npc)
      if arrivedAt.isSome:
        let entry = arrivedAt.get
        npc.facing = entry.facing
        inc npc.entryIndex
    return
  # No route in flight: try to start the next scheduled move.
  npc.pullNextEntry(mapIsPassable, currentTime)
