## Map seats (benches, chairs, stools, ...) placed by a map's Buildings layer.
##
## Port of StardewValley/MapSeat.cs and GameLocation.UpdateMapSeats
## (GameLocation.cs:1871-1920). A seat is not a map property: vanilla walks the
## Buildings layer, maps each tile's tilesheet/index through Data/ChairTiles
## and builds a MapSeat from the matched data string. The `mapSeats` save node
## is a NetList serialized by the game, but every behaviour-bearing field is
## [XmlIgnore] and occupancy is runtime-only, so the port keeps the generic DOM
## round-trip and models seats purely at runtime.
##
## Presentation-free: this module imports content/map and the shared collision
## rectangles only. Sprite drawing stays in render/.

import std/[algorithm, json, math, options, strutils, tables]
import ../content/map
import ./collision

type
  SeatPos* = object
    ## MapSeat seat positions are tile-space floats (Vector2 in vanilla).
    x*, y*: float32

  MapSeat* = object
    tileX*, tileY*: int
    sizeX*, sizeY*: int
    ## -2 means "opposite" (MapSeat.cs:77-80); otherwise 0 up, 1 right,
    ## 2 down, 3 left.
    direction*: int
    drawX*, drawY*: int
    seasonal*: bool
    seatType*: string
    textureFile*: string
    ## Runtime occupancy, MapSeat.sittingFarmers (MapSeat.cs:18): a list of
    ## (farmer id, seat position index) pairs. Not persisted.
    sittingFarmers*: seq[tuple[id: int64, index: int]]
    ## MapSeat.localSittingDirection (MapSeat.cs:48), resolved when sitting.
    localSittingDirection*: int
    ## MapSeat.customDrawValues (MapSeat.cs:51), set by GetSeatPositions for
    ## `custom` seats.
    customX*, customY*, customZ*: float32
    hasCustom*: bool

const
  SeatTileSize* = 64
  ## Farmer.getStandingPosition() to seat-position distance gate in
  ## AddSittingFarmer (MapSeat.cs:346).
  MaxSeatSearchDistance* = 96.0'f32

proc oppositeFacing*(facing: int): int =
  ## Utility.GetOppositeFacingDirection (Utility.cs:7820-7833).
  case facing
  of 0: 2
  of 1: 3
  of 2: 0
  of 3: 1
  else: 0

proc parseDirection*(text: string): Option[int] =
  ## Utility.TryParseDirection (Utility.cs:6244-6272).
  let value = text.strip
  if value.len == 0:
    return none(int)
  case value.toLowerAscii
  of "up": return some(0)
  of "down": return some(2)
  of "left": return some(3)
  of "right": return some(1)
  else: discard
  try:
    let parsed = parseInt(value)
    if parsed >= 0 and parsed <= 3:
      return some(parsed)
  except ValueError:
    discard
  none(int)

proc parseMapSeat*(data: string, tileX, tileY: int): MapSeat =
  ## MapSeat.FromData (MapSeat.cs:67-104). Vanilla wraps the whole parse in a
  ## try/catch and still returns the partially filled seat, so a malformed
  ## string is not dropped here either.
  result = MapSeat(tileX: tileX, tileY: tileY, drawX: -1, drawY: -1,
                   localSittingDirection: 2)
  try:
    let fields = data.split('/')
    result.sizeX = parseInt(fields[0])
    result.sizeY = parseInt(fields[1])
    # Vanilla indexes fields[3..6] inside one try/catch, so a short array keeps
    # every field assigned before the out-of-range access and drops the rest.
    if fields.len < 4:
      return
    result.seatType = fields[3]
    if fields[2] == "opposite":
      result.direction = -2
    else:
      let parsed = parseDirection(fields[2])
      result.direction = parsed.get(2)
    if fields.len < 5:
      return
    result.drawX = parseInt(fields[4])
    if fields.len < 6:
      return
    result.drawY = parseInt(fields[5])
    if fields.len < 7:
      return
    result.seasonal = fields[6] == "true"
    if fields.len > 7:
      result.textureFile = fields[7]
    else:
      result.textureFile = ""
  except CatchableError:
    discard

proc getSeatBounds*(seat: MapSeat): Rect =
  ## MapSeat.GetSeatBounds (MapSeat.cs:386-393). The `chair`/up branch builds a
  ## Rectangle but never returns it (the decompiled method always falls
  ## through to the default), so the effective rule is the plain tile box.
  # if seat.seatType == "chair" and seat.direction == 0:
  #   discard rect(seat.tileX, seat.tileY + 1, seat.sizeX, seat.sizeY - 1)
  rect(seat.tileX, seat.tileY, seat.sizeX, seat.sizeY)

proc occupiesTile*(seat: MapSeat, x, y: int): bool =
  ## MapSeat.OccupiesTile (MapSeat.cs:311-314). Rectangle.Contains is a half
  ## open box: x in [X, X+Width), y in [Y, Y+Height).
  let bounds = seat.getSeatBounds
  x >= bounds.x and x < bounds.right and y >= bounds.y and y < bounds.bottom

proc getSeatPositions*(seat: var MapSeat, ignoreOffsets = false): seq[SeatPos] =
  ## MapSeat.GetSeatPositions (MapSeat.cs:156-269).
  seat.hasCustom = false
  seat.customX = 0
  seat.customY = 0
  seat.customZ = 0
  let tileX = float32(seat.tileX)
  let tileY = float32(seat.tileY)
  if seat.seatType == "playground":
    var y = tileY
    if not ignoreOffsets:
      y -= 0.1'f32
    return @[SeatPos(x: tileX + 0.75'f32, y: y)]
  if seat.seatType == "ccdesk":
    var y = tileY
    if not ignoreOffsets:
      y -= 0.4'f32
    return @[SeatPos(x: tileX + 0.5'f32, y: y)]
  if seat.seatType.startsWith("custom "):
    var cx = 0.0'f32
    var cy = 0.0'f32
    var cz = 0.0'f32
    let parts = seat.seatType.splitWhitespace
    try:
      if parts.len > 1: cx = parseFloat(parts[1])
      if parts.len > 2: cy = parseFloat(parts[2])
      if parts.len > 3: cz = parseFloat(parts[3])
    except ValueError:
      discard
    seat.hasCustom = true
    seat.customX = cx
    seat.customY = cy
    seat.customZ = cz
    var y = tileY
    if not ignoreOffsets:
      y += cy
    return @[SeatPos(x: tileX + cx, y: y)]

  var positions: seq[SeatPos]
  var i = 0
  while float32(i) < float32(seat.sizeX):
    var j = 0
    while float32(j) < float32(seat.sizeY):
      var vx = 0.0'f32
      var vy = 0.0'f32
      if seat.seatType.startsWith("bench"):
        if seat.direction == 2:
          vy += 0.25'f32
        elif (seat.direction == 3 or seat.direction == 1) and j == 0:
          vy += 0.5'f32
      if seat.seatType.startsWith("picnic"):
        case seat.direction
        of 2: vy -= 0.25'f32
        of 0: vy += 0.25'f32
        else: discard
      if seat.seatType.endsWith("swings"):
        vy -= 0.5'f32
      elif seat.seatType.endsWith("summitbench"):
        vy -= 0.2'f32
      elif seat.seatType.endsWith("tall"):
        vy -= 0.3'f32
      elif seat.seatType.endsWith("short"):
        vy += 0.3'f32
      if ignoreOffsets:
        vx = 0
        vy = 0
      positions.add SeatPos(x: tileX + float32(i) + vx,
                            y: tileY + float32(j) + vy)
      inc j
    inc i
  positions

proc intersects(a, b: Rect): bool =
  a.x < b.right and b.x < a.right and a.y < b.bottom and b.y < a.bottom

proc isBlocked*(seat: MapSeat, npcBounds: openArray[Rect],
                npcMovingOnPath: openArray[bool] = []): bool =
  ## MapSeat.IsBlocked (MapSeat.cs:106-144). `npcBounds` are the NPC bounding
  ## boxes for the current event actors or location characters; `npcMovingOnPath`
  ## mirrors NPC.isMovingOnPathFindPath for the second, direction-expanded test.
  var seatBounds = seat.getSeatBounds
  seatBounds.x *= SeatTileSize
  seatBounds.y *= SeatTileSize
  seatBounds.w *= SeatTileSize
  seatBounds.h *= SeatTileSize
  var expanded = seatBounds
  case seat.direction
  of 0:
    expanded.y -= 32
    expanded.h += 32
  of 2:
    expanded.h += 32
  of 3:
    expanded.x -= 32
    expanded.w += 32
  of 1:
    expanded.w += 32
  else: discard
  for i in 0 ..< npcBounds.len:
    if intersects(npcBounds[i], seatBounds):
      return true
    let moving = i < npcMovingOnPath.len and npcMovingOnPath[i]
    if not moving and intersects(npcBounds[i], expanded):
      return true
  false

proc isSittingHere*(seat: MapSeat, farmerId: int64): bool =
  for entry in seat.sittingFarmers:
    if entry.id == farmerId:
      return true
  false

proc hasSittingFarmers*(seat: MapSeat): bool =
  seat.sittingFarmers.len > 0

proc sittingFarmerCount*(seat: MapSeat): int =
  seat.sittingFarmers.len

proc getSittingDirection*(seat: MapSeat): int =
  seat.localSittingDirection

proc addSittingFarmer*(seat: var MapSeat, farmerId: int64, playerFacing: int,
                       standingX, standingY: float64): Option[SeatPos] =
  ## MapSeat.AddSittingFarmer (MapSeat.cs:316-365) for the local player.
  seat.localSittingDirection = seat.direction
  if seat.seatType.startsWith("stool"):
    seat.localSittingDirection = playerFacing
  if seat.direction == -2:
    seat.localSittingDirection = oppositeFacing(playerFacing)
  if seat.seatType.startsWith("bathchair") and seat.localSittingDirection == 0:
    seat.localSittingDirection = 2
  let positions = seat.getSeatPositions()
  if positions.len == 0:
    return none(SeatPos)
  # CheckSeatOccupancyIfTemporaryMap only matters for multiplayer temporary
  # maps (MapSeat.cs:409-463); the port is single-player, and vanilla itself
  # returns immediately when the location's farmer collection has <= 1 member.
  var best = -1
  var bestDistance = MaxSeatSearchDistance
  for index in 0 ..< positions.len:
    var occupied = false
    for entry in seat.sittingFarmers:
      if entry.index == index:
        occupied = true
        break
    if occupied:
      continue
    let dx = (float64(positions[index].x) + 0.5) * 64.0 - standingX
    let dy = (float64(positions[index].y) + 0.5) * 64.0 - standingY
    let distance = float32(sqrt(dx * dx + dy * dy))
    if distance < bestDistance:
      bestDistance = distance
      best = index
  if best < 0:
    return none(SeatPos)
  seat.sittingFarmers.add (id: farmerId, index: best)
  some(positions[best])

proc getSittingPosition*(seat: MapSeat, farmerId: int64,
                         ignoreOffsets = false): Option[SeatPos] =
  ## MapSeat.GetSittingPosition (MapSeat.cs:377-384).
  var index = -1
  for entry in seat.sittingFarmers:
    if entry.id == farmerId:
      index = entry.index
      break
  if index < 0:
    return none(SeatPos)
  var mutable = seat
  let positions = mutable.getSeatPositions(ignoreOffsets)
  if index >= positions.len:
    return none(SeatPos)
  some(positions[index])

proc removeSittingFarmer*(seat: var MapSeat, farmerId: int64) =
  ## MapSeat.RemoveSittingFarmer (MapSeat.cs:395-398).
  var kept: seq[tuple[id: int64, index: int]]
  for entry in seat.sittingFarmers:
    if entry.id != farmerId:
      kept.add entry
  seat.sittingFarmers = kept

proc exitCandidates*(seat: MapSeat, sittingDirection: int,
                     targetX, targetY: float32): seq[tuple[x, y: int]] =
  ## The ordered stand-up tiles from Farmer.StopSitting (Farmer.cs:4565-4660):
  ## the tile in front of the seat first, then the three neighbours sorted by
  ## distance to the target (SortSeatExitPositions, Farmer.cs:4671-4721), then
  ## the inflated seat border. The caller picks the first passable one.
  let bounds = seat.getSeatBounds
  var originX = float32(bounds.x)
  var originY = float32(bounds.y)
  # StopSitting uses the sitting position (ignore offsets) when occupied.
  for entry in seat.sittingFarmers:
    var mutable = seat
    let positions = mutable.getSeatPositions(ignoreOffsets = true)
    if entry.index >= 0 and entry.index < positions.len:
      originX = positions[entry.index].x
      originY = positions[entry.index].y
      break
  var front, a, b, c: tuple[x, y: int]
  case sittingDirection
  of 2:
    front = (int(originX), int(originY) + 1)
    a = (int(originX) + 1, int(originY))
    b = (int(originX) - 1, int(originY))
    c = (int(originX), int(originY) - 1)
  of 1:
    front = (int(originX) + 1, int(originY))
    a = (int(originX), int(originY) - 1)
    b = (int(originX), int(originY) + 1)
    c = (int(originX) - 1, int(originY))
  of 3:
    front = (int(originX) - 1, int(originY))
    a = (int(originX), int(originY) + 1)
    b = (int(originX), int(originY) - 1)
    c = (int(originX) + 1, int(originY))
  of 0:
    front = (int(originX), int(originY) - 1)
    a = (int(originX) - 1, int(originY))
    b = (int(originX) + 1, int(originY))
    c = (int(originX), int(originY) + 1)
  else:
    front = (int(originX), int(originY) + 1)
    a = (int(originX) + 1, int(originY))
    b = (int(originX) - 1, int(originY))
    c = (int(originX), int(originY) - 1)
  result.add front
  var sorted = @[a, b, c]
  sorted.sort(proc (p, q: tuple[x, y: int]): int =
    let pd = (float32(p.x) + 0.5 - targetX) * (float32(p.x) + 0.5 - targetX) +
             (float32(p.y) + 0.5 - targetY) * (float32(p.y) + 0.5 - targetY)
    let qd = (float32(q.x) + 0.5 - targetX) * (float32(q.x) + 0.5 - targetX) +
             (float32(q.y) + 0.5 - targetY) * (float32(q.y) + 0.5 - targetY)
    cmp(pd, qd))
  result.add sorted
  # Utility.getBorderOfThisRectangle over the seat bounds inflated by one
  # (Utility.cs:1902-1922), in the same clockwise order.
  let bx = bounds.x - 1
  let by = bounds.y - 1
  let bRight = bounds.right + 1
  let bBottom = bounds.bottom + 1
  for x in bx ..< bRight:
    result.add (x, by)
  for y in by + 1 ..< bBottom:
    result.add (bRight - 1, y)
  for x in countdown(bRight - 2, bx):
    result.add (x, bBottom - 1)
  for y in countdown(bBottom - 2, by + 1):
    result.add (bx, y)

proc chairSheetName*(image: string): string =
  ## Path.GetFileNameWithoutExtension(tile.TileSheet.ImageSource), followed by
  ## the seasonal fallback in GameLocation.UpdateMapSeats (GameLocation.cs:
  ## 1893-1908). spring_ is the canonical prefix; the other seasons map to it.
  var name = image
  let slash = name.rfind('/')
  if slash >= 0:
    name = name[slash + 1 .. ^1]
  let dot = name.rfind('.')
  if dot > 0:
    name = name[0 ..< dot]
  if name.startsWith("summer_") or name.startsWith("winter_") or
     name.startsWith("fall_"):
    let underscore = name.find('_')
    if underscore >= 0:
      name = "spring_" & name[underscore + 1 .. ^1]
  name

proc parseChairTiles*(jsonText: string): Table[string, string] =
  ## Data/ChairTiles: "sheet/tileX/tileY" -> seat data string.
  result = initTable[string, string]()
  let root = parseJson(jsonText)
  if root.kind != JObject:
    return
  for key, value in root:
    if value.kind == JString:
      result[key] = value.getStr

proc buildMapSeats*(map: GameMap, chairTiles: Table[string, string]): seq[MapSeat] =
  ## GameLocation.UpdateMapSeats (GameLocation.cs:1871-1920).
  let layerIndex = map.findLayer("Buildings")
  if layerIndex < 0:
    return
  let layer = map.layers[layerIndex]
  for x in 0 ..< layer.width:
    for y in 0 ..< layer.height:
      let tile = map.tileAt("Buildings", x, y)
      if not tile.present or tile.sheet < 0 or tile.sheet >= map.tileSheets.len:
        continue
      let sheet = map.tileSheets[tile.sheet]
      if sheet.sheetWidth <= 0:
        continue
      let name = chairSheetName(sheet.image)
      let key = name & "/" & $(tile.index mod sheet.sheetWidth) & "/" &
                $(tile.index div sheet.sheetWidth)
      if chairTiles.hasKey(key):
        result.add parseMapSeat(chairTiles[key], x, y)

proc seatAtIndex*(seats: seq[MapSeat], x, y: int): int =
  ## GameLocation.checkAction's map-seat loop (GameLocation.cs:7917-7924),
  ## minus the IsBlocked test which the caller supplies NPC boxes for.
  for index in 0 ..< seats.len:
    if seats[index].occupiesTile(x, y):
      return index
  -1
