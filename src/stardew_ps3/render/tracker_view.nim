## Tracker profession edge arrows (Game1.cs:14569-14645).
##
## With profession 17 (Tracker) and an outdoor location, every spawned forage
## object (or `(O)590`) and the ore pan point that is OFF screen gets a small
## arrow pinned to the screen edge pointing at it. Vanilla rotates a 5x4
## Cursors arrow; the port renderer has no rotated quads, so the arrow is
## drawn as a tiny stair-step triangle of fills (documented deviation) at the
## exact vanilla position.
##
## Pure layout here; the HUD emits the quads.

type
  TrackerDirection* = enum
    tdUp, tdDown, tdLeft, tdRight, tdUpLeft, tdUpRight, tdDownLeft, tdDownRight

  TrackerArrow* = object
    ## 720p UI-space position of the arrow's top-left and its direction.
    x*, y*: int
    direction*: TrackerDirection

const
  TrackerMargin* = 8
    ## Game1.cs:14582+: the arrow is pinned 8 px from the screen edge.
  TrackerSize* = 20
  TrackerIconSize* = 64
    ## Utility.isOnScreen(position, 64) for the tracked object.

proc isOnScreen(tileX, tileY, cameraX, cameraY, viewportW, viewportH: int): bool =
  ## Utility.isOnScreen (Utility.cs:7667-7678) for a tile's centre with a 64 px
  ## tolerance.
  let px = tileX * 64 + 32 - cameraX
  let py = tileY * 64 + 32 - cameraY
  px > -TrackerIconSize and px < viewportW + TrackerIconSize and
    py > -TrackerIconSize and py < viewportH + TrackerIconSize

proc trackerArrows*(targets: openArray[tuple[x, y: int]],
                    cameraX, cameraY, viewportW, viewportH: int):
    seq[TrackerArrow] =
  ## One edge arrow per off-screen target, mirroring Game1.cs:14580-14645:
  ## clamp to the edge, combine both axes into a diagonal direction, and nudge
  ## corners by 45 degrees.
  for target in targets:
    if isOnScreen(target.x, target.y, cameraX, cameraY, viewportW, viewportH):
      continue
    var arrow = TrackerArrow()
    let sx = target.x * 64 - cameraX
    let sy = target.y * 64 - cameraY
    if sx > viewportW - 64:
      arrow.x = viewportW - TrackerMargin
    elif sx < 0:
      arrow.x = TrackerMargin
    else:
      arrow.x = sx
    if sy > viewportH - 64:
      arrow.y = viewportH - TrackerMargin
    elif sy < 0:
      arrow.y = TrackerMargin
    else:
      arrow.y = sy
    let left = sx < 0
    let right = sx > viewportW - 64
    let up = sy < 0
    let down = sy > viewportH - 64
    arrow.direction =
      if left and up: tdUpLeft
      elif left and down: tdDownLeft
      elif right and up: tdUpRight
      elif right and down: tdDownRight
      elif left: tdLeft
      elif right: tdRight
      elif up: tdUp
      else: tdDown
    result.add arrow

proc trackerTriangle*(arrow: TrackerArrow): seq[tuple[x, y, w, h: int]] =
  ## The arrow as stair-step fills (a stand-in for the rotated 5x4 Cursors
  ## cell). Each row is one 4 px step, widest at the base.
  const Step = 4
  for row in 0 ..< 5:
    let width = (row + 1) * Step
    case arrow.direction
    of tdUp:
      result.add (x: arrow.x + (2 * Step - width) div 2,
                  y: arrow.y + row * Step, w: width, h: Step)
    of tdDown:
      result.add (x: arrow.x + (2 * Step - width) div 2,
                  y: arrow.y + (4 - row) * Step, w: width, h: Step)
    of tdLeft:
      result.add (x: arrow.x + row * Step,
                  y: arrow.y + (2 * Step - width) div 2,
                  w: Step, h: width)
    of tdRight:
      result.add (x: arrow.x + (4 - row) * Step,
                  y: arrow.y + (2 * Step - width) div 2,
                  w: Step, h: width)
    of tdUpLeft, tdUpRight, tdDownLeft, tdDownRight:
      # Diagonal corners point both ways: a short horizontal and a short
      # vertical step, matching the vanilla 45-degree nudge.
      let horiz = arrow.direction in {tdUpLeft, tdDownLeft}
      let vert = arrow.direction in {tdUpLeft, tdUpRight}
      result.add (x: (if horiz: arrow.x + row * Step else: arrow.x + (4 - row) * Step),
                  y: (if vert: arrow.y + (4 - row) * Step else: arrow.y + row * Step),
                  w: Step, h: Step)
