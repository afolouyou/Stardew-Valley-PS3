## Wave 18 lane SEATS-OVERLAY: the occupied-chair overlay, port of
## MapSeat.Draw (MapSeat.cs:271-309), plus its overlay-slot planner.
##
## Pure geometry only: no game assets, no Session. The ChairTiles sheet shape
## (240x256, SDVTEX1) comes from the coordinator's extraction and is used only
## to pin the bounds check.

import std/unittest

import stardew_ps3/sim/map_seat
import stardew_ps3/render/seat_view

proc occupied(data: string, x = 5, y = 7): MapSeat =
  result = parseMapSeat(data, x, y)
  result.sittingFarmers = @[(id: 1'i64, index: 0)]

proc close(a, b: float64): bool =
  abs(a - b) < 0.000001

suite "wave18 seat overlay - num":
  test "plain chairs do not shift the source":
    check occupied("1/1/down/chair/2/3/false").seatOverlayNum == 0.0'f32
    check occupied("1/1/down/stool/2/3/false").seatOverlayNum == 0.0'f32
    check occupied("2/1/down/bench/2/3/false").seatOverlayNum == 0.0'f32

  test "highback chairs and the community-center desk shift by one tile":
    check occupied("1/1/down/highback_chair/2/3/false").seatOverlayNum == 1.0'f32
    check occupied("1/1/down/highback_chair2/2/3/false").seatOverlayNum == 1.0'f32
    check occupied("1/1/down/ccdesk/2/3/false").seatOverlayNum == 1.0'f32

  test "customDrawValues.Z wins over the seat type":
    var seat = occupied("1/1/down/highback_chair/2/3/false")
    seat.hasCustom = true
    seat.customZ = 0.5'f32
    check seat.seatOverlayNum == 0.5'f32

suite "wave18 seat overlay - source rect":
  test "plain chair uses drawTilePosition and size directly":
    # (drawX*16, (drawY-num)*16, sizeX*16, (sizeY+num)*16)
    let seat = occupied("1/1/down/chair/2/3/false")
    let src = seat.seatOverlaySource(seasonIndex = 0)
    check src.x == 32
    check src.y == 48
    check src.w == 16
    check src.h == 16

  test "highback chair grows the source upward by one tile":
    let seat = occupied("1/1/down/highback_chair/2/3/false")
    let src = seat.seatOverlaySource(seasonIndex = 0)
    check src.x == 32
    check src.y == 32
    check src.w == 16
    check src.h == 32

  test "multi-tile seat scales width and height":
    let seat = occupied("2/2/down/highback_chair/1/4/false")
    let src = seat.seatOverlaySource(seasonIndex = 0)
    check src.x == 16
    check src.y == 48
    check src.w == 32
    check src.h == 48

  test "seasonal seats shift one sheet width per season":
    let seat = occupied("1/1/down/chair/2/3/true")
    check seat.seatOverlaySource(seasonIndex = 0).x == 32
    check seat.seatOverlaySource(seasonIndex = 1).x == 48
    check seat.seatOverlaySource(seasonIndex = 2).x == 64
    check seat.seatOverlaySource(seasonIndex = 3).x == 80

  test "non-seasonal seats ignore the season index":
    let seat = occupied("1/1/down/chair/2/3/false")
    check seat.seatOverlaySource(seasonIndex = 2).x == 32

suite "wave18 seat overlay - position and depth":
  test "world position is (tileX*64, (tileY-num)*64)":
    let plain = occupied("1/1/down/chair/2/3/false", x = 5, y = 7)
    let overlay = buildSeatOverlay(plain, seasonIndex = 0, slot = 12)
    check overlay.worldX == 320
    check overlay.worldY == 448

    let highback = occupied("1/1/down/highback_chair/2/3/false", x = 5, y = 7)
    let shifted = buildSeatOverlay(highback, seasonIndex = 0, slot = 12)
    check shifted.worldX == 320
    check shifted.worldY == 384

  test "layer depth is ((tileY + sizeY) + 0.1) * 64 / 10000":
    let seat = occupied("1/2/down/bench/0/0/false", x = 5, y = 7)
    check seat.seatOverlayLayerDepth.close(9.1 * 64.0 / 10000.0)
    let overlay = buildSeatOverlay(seat, seasonIndex = 0, slot = 12)
    check overlay.layerDepth.close(0.05824)

suite "wave18 seat overlay - draw guards":
  test "no overlay without a sitting farmer":
    let seat = parseMapSeat("1/1/down/chair/2/3/false", 5, 7)
    let overlay = buildSeatOverlay(seat, seasonIndex = 0, slot = 12)
    check not overlay.draw

  test "drawTilePosition.X < 0 skips the overlay":
    let seat = occupied("1/1/down/chair/-1/-1/false")
    check not buildSeatOverlay(seat, seasonIndex = 0, slot = 12).draw

  test "occupied seat draws with the given slot":
    let overlay = buildSeatOverlay(occupied("1/1/down/chair/2/3/false"),
                                   seasonIndex = 0, slot = 12)
    check overlay.draw
    check overlay.slot == 12

  test "custom non-chair texture sheets are not drawn from ChairTiles":
    check seatOverlayUsesChairSheet(occupied("1/1/down/chair/2/3/false"))
    check seatOverlayUsesChairSheet(
      occupied("1/1/down/chair/2/3/false/ChairTiles"))
    check not seatOverlayUsesChairSheet(
      occupied("1/1/down/chair/2/3/false/custom_chairs"))

suite "wave18 seat overlay - texture bounds":
  const ChairSheetW = 240
  const ChairSheetH = 256

  test "a normal occupied chair fits the 240x256 ChairTiles sheet":
    let overlay = buildSeatOverlay(occupied("1/1/down/chair/2/3/false"),
                                   seasonIndex = 0, slot = 12)
    check seatOverlayInBounds(overlay, ChairSheetW, ChairSheetH)

  test "a negative source Y is rejected":
    # drawY -1 stays -1 when num is 0: (int)(-1 - 0) * 16.
    let overlay = buildSeatOverlay(occupied("1/1/down/chair/0/-1/false"),
                                   seasonIndex = 0, slot = 12)
    check overlay.srcY == -16
    check not seatOverlayInBounds(overlay, ChairSheetW, ChairSheetH)

  test "a source past the sheet width is rejected":
    let overlay = buildSeatOverlay(occupied("1/1/down/chair/20/0/false"),
                                   seasonIndex = 0, slot = 12)
    check overlay.srcX == 320
    check not seatOverlayInBounds(overlay, ChairSheetW, ChairSheetH)

  test "an unoccupied overlay reports no bounds":
    let overlay = buildSeatOverlay(
      parseMapSeat("1/1/down/chair/2/3/false", 5, 7),
      seasonIndex = 0, slot = 12)
    check not seatOverlayInBounds(overlay, ChairSheetW, ChairSheetH)

suite "wave18 seat overlay - slot planner":
  test "no seat owner while the farmer is not seated":
    check planSeatOverlaySlot(
      seatedFarmer = false, menuOpen = false, shopOpen = false,
      festival = false, titleScreen = false, rainPass = false,
      buffIcons = false, cinemaOpen = false, eventOpen = false,
      dialogueOpen = false) == -1

  test "borrows the overlay slot when every other owner is idle":
    check planSeatOverlaySlot(
      seatedFarmer = true, menuOpen = false, shopOpen = false,
      festival = false, titleScreen = false, rainPass = false,
      buffIcons = false, cinemaOpen = false, eventOpen = false,
      dialogueOpen = false) == 12

  test "yields to every other overlay owner":
    for owner in ["menu", "shop", "festival", "title", "rain", "buff",
                  "cinema", "event", "dialogue"]:
      let slot = planSeatOverlaySlot(
        seatedFarmer = true,
        menuOpen = owner == "menu",
        shopOpen = owner == "shop",
        festival = owner == "festival",
        titleScreen = owner == "title",
        rainPass = owner == "rain",
        buffIcons = owner == "buff",
        cinemaOpen = owner == "cinema",
        eventOpen = owner == "event",
        dialogueOpen = owner == "dialogue")
      check slot == -1

  test "the preferred slot is parameterised":
    check planSeatOverlaySlot(
      seatedFarmer = true, menuOpen = false, shopOpen = false,
      festival = false, titleScreen = false, rainPass = false,
      buffIcons = false, cinemaOpen = false, eventOpen = false,
      dialogueOpen = false, slot = 14) == 14
