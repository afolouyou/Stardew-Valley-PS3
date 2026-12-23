## Wave 16 - map seats (MapSeat.cs / GameLocation.UpdateMapSeats).
##
## The pure seat model is exercised with real chair data shapes taken from the
## staged Data/ChairTiles dump (spring_town benches, townInterior stools,
## bathhouse chairs) and a synthetic sdv-map-1 map whose Buildings layer uses
## the same tilesheet/index keys. No game assets are needed.

import std/[json, options, strutils, tables, unittest]

import stardew_ps3/content/map
import stardew_ps3/sim/[collision, map_seat]

proc close(a, b: float32): bool =
  abs(a - b) < 0.00001'f32

proc seatFixture(data: string, x = 5, y = 7): MapSeat =
  parseMapSeat(data, x, y)

suite "wave16 map seats - parsing":
  test "bench data parses every field":
    let seat = seatFixture("1/2/right/bench/0/0/true")
    check seat.sizeX == 1
    check seat.sizeY == 2
    check seat.direction == 1
    check seat.seatType == "bench"
    check seat.drawX == 0
    check seat.drawY == 0
    check seat.seasonal
    check seat.textureFile == ""

  test "optional texture file is field 7":
    let seat = seatFixture("1/1/down/stool/-1/-1/false/ChairTiles")
    check seat.textureFile == "ChairTiles"
    check not seat.seasonal

  test "opposite direction is -2":
    check seatFixture("1/1/opposite/bathchair tall/-1/-1/false").direction == -2

  test "direction names and numbers match Utility.TryParseDirection":
    check seatFixture("1/1/up/chair/-1/-1/false").direction == 0
    check seatFixture("1/1/down/chair/-1/-1/false").direction == 2
    check seatFixture("1/1/left/chair/-1/-1/false").direction == 3
    check seatFixture("1/1/right/chair/-1/-1/false").direction == 1
    check seatFixture("1/1/3/chair/-1/-1/false").direction == 3
    # Unknown direction falls back to down (MapSeat.cs:85-88).
    check seatFixture("1/1/sideways/chair/-1/-1/false").direction == 2

  test "seasonal flag is the exact lowercase true":
    check seatFixture("1/1/down/chair/-1/-1/true").seasonal
    check not seatFixture("1/1/down/chair/-1/-1/True").seasonal

  test "malformed data keeps the fields parsed before the failure":
    let seat = seatFixture("1/2")
    check seat.sizeX == 1
    check seat.sizeY == 2
    check seat.direction == 0
    check seat.drawX == -1
    check seat.drawY == -1
    check seat.seatType == ""

  test "parseDirection rejects empty and out-of-range":
    check parseDirection("").isNone
    check parseDirection("4").isNone
    check parseDirection(" 2 ").get == 2

suite "wave16 map seats - bounds and positions":
  test "seat bounds are the tile box":
    let bounds = seatFixture("2/1/down/bench/-1/-1/false").getSeatBounds
    check bounds.x == 5
    check bounds.y == 7
    check bounds.w == 2
    check bounds.h == 1

  test "chair facing up still uses the plain box (dead vanilla branch)":
    # MapSeat.cs:388-392 constructs a shifted Rectangle but never returns it.
    let bounds = seatFixture("1/1/up/chair/-1/-1/false").getSeatBounds
    check bounds.x == 5
    check bounds.y == 7
    check bounds.w == 1
    check bounds.h == 1

  test "occupies tile is half-open":
    let seat = seatFixture("2/1/down/bench/-1/-1/false", 5, 7)
    check seat.occupiesTile(5, 7)
    check seat.occupiesTile(6, 7)
    check not seat.occupiesTile(7, 7)
    check not seat.occupiesTile(6, 8)

  test "bench positions carry the vanilla per-direction offsets":
    var down = seatFixture("2/1/down/bench/-1/-1/false")
    var positions = down.getSeatPositions()
    check positions.len == 2
    check positions[0].x.close(5)
    check positions[0].y.close(7.25)
    check positions[1].x.close(6)
    check positions[1].y.close(7.25)

    var left = seatFixture("1/2/left/bench/-1/-1/false")
    positions = left.getSeatPositions()
    check positions[0].y.close(7.5)   # j == 0 gets the +0.5 offset
    check positions[1].y.close(8.0)

    var ignored = seatFixture("2/1/down/bench/-1/-1/false")
    positions = ignored.getSeatPositions(ignoreOffsets = true)
    check positions[0].y.close(7)
    check positions[1].y.close(7)

  test "picnic, swings, summitbench, tall and short suffixes":
    var picnicDown = seatFixture("3/1/down/picnic/0/4/true")
    check picnicDown.getSeatPositions()[0].y.close(6.75)
    var picnicUp = seatFixture("3/1/up/picnic/0/4/true")
    check picnicUp.getSeatPositions()[0].y.close(7.25)
    var swings = seatFixture("1/1/down/swings/-1/-1/true")
    check swings.getSeatPositions()[0].y.close(6.5)
    var summit = seatFixture("3/1/up/bench/2/6/true")
    check summit.getSeatPositions()[0].y.close(7)
    var summitBench = seatFixture("1/1/down/summitbench/-1/-1/false")
    check summitBench.getSeatPositions()[0].y.close(6.8)
    var tall = seatFixture("1/1/down/chair tall/-1/-1/false")
    check tall.getSeatPositions()[0].y.close(6.7)
    var short = seatFixture("1/1/down/stool short/-1/-1/false")
    check short.getSeatPositions()[0].y.close(7.3)

  test "playground and ccdesk are single special positions":
    var playground = seatFixture("2/1/left/playground/-1/-1/true")
    var positions = playground.getSeatPositions()
    check positions.len == 1
    check positions[0].x.close(5.75)
    check positions[0].y.close(6.9)
    positions = playground.getSeatPositions(ignoreOffsets = true)
    check positions[0].y.close(7)

    var desk = seatFixture("2/1/down/ccdesk/0/7/false")
    positions = desk.getSeatPositions()
    check positions[0].x.close(5.5)
    check positions[0].y.close(6.6)

  test "custom seat parses offsets and records draw values":
    var custom = seatFixture("1/1/down/custom 0.5 0.25 2/-1/-1/false")
    let positions = custom.getSeatPositions()
    check positions.len == 1
    check positions[0].x.close(5.5)
    check positions[0].y.close(7.25)
    check custom.hasCustom
    check custom.customZ.close(2)

suite "wave16 map seats - occupancy":
  test "nearest free seat is chosen":
    var seat = seatFixture("2/1/down/bench/-1/-1/false")
    # Standing near the right-hand seat (tile 6,7 centre is 6.5,7.5).
    let pos = seat.addSittingFarmer(1, 2, 6.5 * 64.0, 7.5 * 64.0)
    check pos.isSome
    check pos.get.x.close(6)
    check seat.isSittingHere(1)
    check seat.hasSittingFarmers
    check seat.sittingFarmerCount == 1

  test "second farmer takes the other seat and a third is refused":
    var seat = seatFixture("2/1/down/bench/-1/-1/false")
    check seat.addSittingFarmer(1, 2, 5.5 * 64.0, 7.5 * 64.0).get.x.close(5)
    check seat.addSittingFarmer(2, 2, 5.5 * 64.0, 7.5 * 64.0).get.x.close(6)
    check seat.addSittingFarmer(3, 2, 5.5 * 64.0, 7.5 * 64.0).isNone
    check seat.sittingFarmerCount == 2

  test "seats farther than 96 px are not taken":
    var seat = seatFixture("1/1/down/chair/-1/-1/false")
    check seat.addSittingFarmer(1, 2, 0, 0).isNone

  test "sitting position ignores offsets on demand":
    var seat = seatFixture("1/1/down/bench/-1/-1/false")
    discard seat.addSittingFarmer(1, 2, 5.5 * 64.0, 7.5 * 64.0)
    check seat.getSittingPosition(1).get.y.close(7.25)
    check seat.getSittingPosition(1, ignoreOffsets = true).get.y.close(7)

  test "removing a farmer frees the seat":
    var seat = seatFixture("1/1/down/chair/-1/-1/false")
    discard seat.addSittingFarmer(1, 2, 5.5 * 64.0, 7.5 * 64.0)
    seat.removeSittingFarmer(1)
    check not seat.isSittingHere(1)
    check not seat.hasSittingFarmers
    check seat.getSittingPosition(1).isNone

  test "sitting direction resolves stool, opposite and bathchair":
    var stool = seatFixture("1/1/down/stool/-1/-1/false")
    discard stool.addSittingFarmer(1, 3, 5.5 * 64.0, 7.5 * 64.0)
    check stool.getSittingDirection == 3       # stool keeps player facing
    var opposite = seatFixture("1/1/opposite/bench/-1/-1/false")
    discard opposite.addSittingFarmer(1, 1, 5.5 * 64.0, 7.5 * 64.0)
    check opposite.getSittingDirection == 3    # opposite of right
    var bath = seatFixture("1/1/up/bathchair/-1/-1/false")
    discard bath.addSittingFarmer(1, 0, 5.5 * 64.0, 7.5 * 64.0)
    check bath.getSittingDirection == 2        # up is forced to down

  test "exit candidates put the front tile first and sort the rest":
    var seat = seatFixture("1/1/down/chair/-1/-1/false")
    discard seat.addSittingFarmer(1, 2, 5.5 * 64.0, 7.5 * 64.0)
    let candidates = seat.exitCandidates(seat.getSittingDirection, 5.5, 5.5)
    check candidates[0] == (5, 8)
    # Target is above the seat, so the upper neighbour must sort first.
    check candidates[1] == (5, 6)

suite "wave16 map seats - blocked":
  test "an NPC on the seat blocks it":
    let seat = seatFixture("1/1/down/chair/-1/-1/false", 5, 5)
    check seat.isBlocked([rect(5 * 64 + 8, 5 * 64, 48, 32)])

  test "direction expands the moving-path box":
    let seat = seatFixture("1/1/down/chair/-1/-1/false", 5, 5)
    # Below the seat box (y 5*64 .. 5*64+64) but inside the +32 expansion.
    let below = rect(5 * 64 + 8, 5 * 64 + 70, 48, 32)
    check seat.isBlocked([below])
    check not seat.isBlocked([below], npcMovingOnPath = [true])
    # The plain seat box still blocks even when the NPC is path-finding.
    check seat.isBlocked([rect(5 * 64 + 8, 5 * 64, 48, 32)],
                         npcMovingOnPath = [true])

  test "no NPCs means not blocked":
    check not seatFixture("1/1/down/chair/-1/-1/false").isBlocked([])

suite "wave16 map seats - building seats from the Buildings layer":
  proc mapFixture(image: string, tileIndex: int): GameMap =
    let code = encodeTile(0, tileIndex)
    let root = %*{
      "format": "sdv-map-1",
      "width": 3,
      "height": 3,
      "tileWidth": 64,
      "tileHeight": 64,
      "tileSheets": [{
        "id": "Town",
        "image": image,
        "sheetWidth": 32,
        "sheetHeight": 32,
        "tileWidth": 16,
        "tileHeight": 16,
        "tileCount": 1024
      }],
      "layers": [{
        "id": "Buildings",
        "width": 3,
        "height": 3,
        "tiles": @[0, 0, 0, 0, int(code), 0, 0, 0, 0]
      }]
    }
    parseMap(root, "Fixture")

  let chairTiles = parseChairTiles(
    """{"spring_town/8/1": "1/2/right/bench/0/0/true",
        "townInterior/9/16": "1/1/down/chair/-1/-1/false"}""")

  test "a matching Buildings tile becomes a seat at that tile":
    let seats = buildMapSeats(mapFixture("Maps/spring_town", 8 + 1 * 32),
                              chairTiles)
    check seats.len == 1
    check seats[0].tileX == 1
    check seats[0].tileY == 1
    check seats[0].direction == 1
    check seats[0].sizeY == 2
    check seats[0].seasonal
    check seatAtIndex(seats, 1, 1) == 0
    check seatAtIndex(seats, 2, 1) == -1

  test "seasonal tilesheet names normalise to spring":
    for image in ["Maps/summer_town", "Maps/winter_town", "Maps/fall_town"]:
      let seats = buildMapSeats(mapFixture(image, 8 + 1 * 32), chairTiles)
      check seats.len == 1
      check seats[0].seatType == "bench"

  test "non-matching tile index yields no seat":
    check buildMapSeats(mapFixture("Maps/spring_town", 9 + 1 * 32),
                        chairTiles).len == 0

  test "chair sheet name strips folder and extension":
    check chairSheetName("Maps/spring_town") == "spring_town"
    check chairSheetName("spring_town") == "spring_town"
    check chairSheetName("Maps/fall_town") == "spring_town"
    check chairSheetName("Maps/spring_town.png") == "spring_town"

  test "chair tiles JSON keeps only string values":
    let parsed = parseChairTiles("""{"a/1/2": "x", "b/3/4": 5}""")
    check parsed.hasKey("a/1/2")
    check not parsed.hasKey("b/3/4")
