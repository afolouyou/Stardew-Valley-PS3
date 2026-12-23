## Wave 18: the Tracker profession edge arrows.
##
## Game1.cs:14569-14645 pins a small arrow to the screen edge for every
## off-screen spawned object and the ore pan point when profession 17 is
## active and the location is outdoors.

import std/[unittest]

import stardew_ps3/render/tracker_view

suite "wave18 tracker arrows":
  test "on-screen targets get no arrow":
    # Tile (5,5) centre is 352,352 with the camera at 0: inside 1280x720.
    check trackerArrows(@[(x: 5, y: 5)], 0, 0, 1280, 720).len == 0

  test "an off-screen target on the left pins to the left margin":
    let arrows = trackerArrows(@[(x: -20, y: 5)], 0, 0, 1280, 720)
    check arrows.len == 1
    check arrows[0].direction == tdLeft
    check arrows[0].x == TrackerMargin

  test "a bottom-right target is a diagonal at the corner":
    let arrows = trackerArrows(@[(x: 200, y: 200)], 0, 0, 1280, 720)
    check arrows.len == 1
    check arrows[0].direction == tdDownRight
    check arrows[0].x == 1280 - TrackerMargin
    check arrows[0].y == 720 - TrackerMargin

  test "above the viewport points up":
    let arrows = trackerArrows(@[(x: 5, y: -20)], 0, 0, 1280, 720)
    check arrows[0].direction == tdUp
    check arrows[0].y == TrackerMargin

  test "the triangle is five bounded steps":
    let arrows = trackerArrows(@[(x: -20, y: 5)], 0, 0, 1280, 720)
    let steps = trackerTriangle(arrows[0])
    check steps.len == 5
    for step in steps:
      check step.w > 0 and step.h > 0
      check abs(step.x - arrows[0].x) <= 16
      check abs(step.y - arrows[0].y) <= 16
