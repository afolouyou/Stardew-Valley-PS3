## Wave 17: Map, Powers and Collections visual fidelity.
##
## The coordinator compares screenshots; this suite pins the numbers that the
## renderer and the input handlers must share so the drawn grid cannot drift
## from the one the cursor walks. Every constant cites the decompilation:
## PowersTab.cs:65-77 and CollectionsPage.cs:180/290-305, MapPage.cs:271-278.

import std/unittest
import stardew_ps3/ui/[pages_collections, pages_common, pages_map,
                      pages_powers]

suite "wave17 powers grid matches PowersTab":
  test "9 columns, 76 px pitch, 64 px icons":
    # PowersTab.cs:66 `int num = 9`; :71-73 `76` spacing; :72 `64x64`.
    check PowersGridColumns == 9
    check PowersCellPitch == 76
    check PowersIconSize == 64

  test "cell positions walk the vanilla grid":
    check powerCell(0) == PowerCell(x: 0, y: 0, w: 64, h: 64)
    check powerCell(8) == PowerCell(x: 8 * 76, y: 0, w: 64, h: 64)
    # The tenth icon wraps to the next row's first column.
    check powerCell(9) == PowerCell(x: 0, y: 76, w: 64, h: 64)
    check powerCell(17) == PowerCell(x: 8 * 76, y: 76, w: 64, h: 64)
    # A negative index draws nothing rather than a bogus cell.
    check powerCell(-1) == PowerCell()

  test "rows round up and an empty grid still has one row":
    check powerGridRows(0) == 1
    check powerGridRows(1) == 1
    check powerGridRows(9) == 1
    check powerGridRows(10) == 2
    check powerGridRows(18) == 2
    check powerGridRows(19) == 3

suite "wave17 collections grid matches CollectionsPage":
  test "10 columns, 68 px pitch, 64 px icons":
    # CollectionsPage.cs:180 `int num4 = 10`; :290-291 `* 68`;
    # :305 `new Rectangle(x2, num7, 64, 64)`.
    check CollectionsGridColumns == 10
    check CollectionsCellPitch == 68
    check CollectionsIconSize == 64
    # The list view still fits under the tab strip and progress line.
    check CollectionsVisibleRows == 6

suite "wave17 map markers match drawMiniPortraits":
  test "the player marker is a centred 64 px portrait footprint":
    # MapPage.cs:271 subtracts 32 from the map pixel; :278 draws at 4x.
    check PlayerMarkerSize == 64
    check PlayerMarkerHalf == 32
    check PlayerMarkerSize == PlayerMarkerHalf * 2

  test "duplicate markers shift by 48 px, x then y":
    # MapPage.cs:276 `48 * (value % 2)`, `48 * (value / 2)`.
    check markerOffset(0) == (dx: 0, dy: 0)
    check markerOffset(1) == (dx: 48, dy: 0)
    check markerOffset(2) == (dx: 0, dy: 48)
    check markerOffset(3) == (dx: 48, dy: 48)
    check markerOffset(4) == (dx: 0, dy: 96)
