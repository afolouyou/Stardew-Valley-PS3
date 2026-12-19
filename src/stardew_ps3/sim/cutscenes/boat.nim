## BoatJourney cutscene: the boat ride to Ginger Island.
##
## Ported from StardewValley.Minigames/BoatJourney.cs (1.6.15). The C# class
## interpolates a nine-point Catmull-Rom path through the seasonal
## `Minigames\<season>_boatJourneyMap` sheet, moves the boat along it, and
## fades out at the dock. This module keeps the path, speed, camera and fade;
## render/cutscene_view.nim owns the sprite rectangles.
##
## Season is 0 spring, 1 summer, 2 fall, 3 winter (StardewValley.Season order).
##
## Leaf module: imports ./core and ../../rng only.

import ../rng
import ./core

const
  BoatMapWidth* = 640
  BoatMapHeight* = 849
  BoatSpeed* = 0.5          ## BoatJourney.boatSpeed (:305)
  BoatDockSpeed* = 0.1      ## BoatJourney.dockSpeed (:306)
  BoatDepartureDelay* = 1.5 ## BoatJourney.departureDelay (:332)
  BoatZoom* = 4.0           ## changeScreenSize floor (:715)

type
  BoatPoint* = tuple[x, y: float]

  BoatJourneyState* = object
    season*: int
    age*: float
    boatX*, boatY*: float
    currentBoatSpeed*: float
    traveledBoatDistance*: float
    totalPathDistance*: float
    points*: seq[BoatPoint]          ## remaining interpolated path
    cumulative*: seq[float]
    departureDelay*: float
    cameraX*, cameraY*: float
    upperLeftX*, upperLeftY*: float
    zoom*: float
    screenW*, screenH*: int
    boatFrameX*, boatFrameY*: int
    nextSlosh*, nextSmoke*: float
    waves*: seq[BoatPoint]
    sparkles*: seq[BoatPoint]
    seagulls*: seq[BoatPoint]
    otherBoats*: seq[BoatPoint]
    smoke*: seq[BoatPoint]
    fade*: float
    fadeComplete*: bool
    finished*: bool
    done*: bool

const
  ## BoatJourney.points (:310-320), map-texture pixels.
  BoatPath*: array[9, BoatPoint] = [
    (286.0, 53.0), (286.0, 60.0), (287.0, 88.0), (340.0, 121.0),
    (357.0, 215.0), (204.0, 633.0), (274.0, 750.0), (352.0, 720.0),
    (352.0, 700.0)]

proc buildBoatPath(): seq[BoatPoint] =
  ## BoatJourney constructor (:338-358): one Catmull-Rom segment per gap,
  ## sampled at ten steps, with the control points themselves duplicated.
  result.add BoatPath[0]
  for i in 0 ..< BoatPath.len - 3:
    result.add BoatPath[i + 1]
    for j in 0 ..< 10:
      result.add catmullRom(BoatPath[i], BoatPath[i + 1], BoatPath[i + 2],
                            BoatPath[i + 3], float(j) / 10.0)
    result.add BoatPath[i + 2]
  result.add BoatPath[BoatPath.len - 1]

proc initBoatJourney*(rng: var CompatRandom; season = 0; screenW = 480,
                      screenH = 270): BoatJourneyState =
  ## BoatJourney constructor (:317-405), minus the sprite entities the view
  ## derives from the same state.
  result = BoatJourneyState(
    season: season, zoom: BoatZoom, screenW: screenW, screenH: screenH,
    boatX: BoatPath[0].x, boatY: BoatPath[0].y,
    departureDelay: BoatDepartureDelay, nextSlosh: 0.75, nextSmoke: 0.75,
    boatFrameX: 640, boatFrameY: 352)
  result.points = buildBoatPath()
  var last: BoatPoint = result.points[0]
  result.totalPathDistance = 0.0
  for point in result.points:
    result.totalPathDistance += distance(last, point)
    last = point
    result.cumulative.add result.totalPathDistance
  # Decorative entities: eight flecks, sixteen waves, eight sparkles, one
  # seagull flock and up to four other boats, all seeded from `rng` so the
  # sequence is reproducible (BoatJourney.cs:360-404).
  for _ in 0 ..< 8:
    result.sparkles.add (float(rng.nextInt(640)), float(rng.nextInt(112, 640)))
  for _ in 0 ..< 16:
    result.waves.add (float(rng.nextInt(640)), float(rng.nextInt(112, 640)))
  let gullX = float(rng.nextInt(640))
  let gullY = float(rng.nextInt(112, 640))
  for i in 0 ..< rng.nextInt(4, 8):
    result.seagulls.add (gullX - float(i) * 7.0, gullY + float(i) * 8.0)
  for _ in 0 ..< 3:
    if rng.nextDouble() < 0.3:
      result.otherBoats.add (float(rng.nextInt(640)),
                             float(rng.nextInt(112, 640)))

proc boatBoatFrame*(s: BoatJourneyState): tuple[x, y: int] =
  ## Direction-based source rect from tick (:556-578).
  (s.boatFrameX, s.boatFrameY)

proc boatWaterColor*(season: int): uint32 =
  ## BoatJourney.getWaterColorForSeason (:691-701), 0x00RRGGBB.
  case season
  of 1: 0x00335AAE'u32   # summer (51, 90, 174)
  of 2: 0x00384680'u32   # fall   (56, 70, 128)
  of 3: 0x002B4AA4'u32   # winter (43, 74, 164)
  else: 0x00314F9B'u32   # spring (49, 79, 155)

proc stepBoatJourney*(s: var BoatJourneyState; deltaMs: int;
                      input: CutsceneInput; rng: var CompatRandom;
                      ev: var CutsceneEvents) =
  ## BoatJourney.tick (:509-661). A cancel press is a port addition that
  ## starts the same fade the dock triggers; the C# Escape does nothing
  ## because forceQuit returns false (:663-666).
  if s.finished or deltaMs <= 0:
    return
  let dt = float(deltaMs) / 1000.0
  if input.cancel and not s.done:
    s.done = true
  if s.fadeComplete:
    s.finished = true
    ev.finished = true
    return
  s.age += dt
  if s.departureDelay > 0.0:
    s.departureDelay -= dt
  elif not s.done:
    let target = if s.points.len <= 2: BoatDockSpeed else: BoatSpeed
    s.currentBoatSpeed = moveTowards(s.currentBoatSpeed, target, 0.01)
    s.traveledBoatDistance += s.currentBoatSpeed
    if s.traveledBoatDistance > s.totalPathDistance:
      s.traveledBoatDistance = s.totalPathDistance
    s.nextSlosh -= dt
    if s.nextSlosh <= 0.0:
      s.nextSlosh = 0.75
      ev.play("waterSlosh")
  if not s.done:
    while s.points.len >= 2 and s.traveledBoatDistance >= s.cumulative[1]:
      s.points.delete(0)
      s.cumulative.delete(0)
    if s.points.len <= 1:
      s.points.setLen(0)
      s.cumulative.setLen(0)
      s.done = true
    else:
      let direction = (s.points[1].x - s.points[0].x,
                       s.points[1].y - s.points[0].y)
      if abs(direction[0]) > abs(direction[1]):
        if direction[0] < 0.0:
          s.boatFrameX = 704
          s.boatFrameY = 384
        else:
          s.boatFrameX = 704
          s.boatFrameY = 352
      elif direction[1] > 0.0:
        s.boatFrameX = 640
        s.boatFrameY = 384
      else:
        s.boatFrameX = 640
        s.boatFrameY = 352
      let t = (s.traveledBoatDistance - s.cumulative[0]) /
              (s.cumulative[1] - s.cumulative[0])
      s.boatX = lerp(s.points[0].x, s.points[1].x, t)
      s.boatY = lerp(s.points[0].y, s.points[1].y, t)
  else:
    s.fade = min(1.0, s.fade + dt * 2.0)
    if s.fade >= 1.0:
      s.fadeComplete = true
  s.cameraX = s.boatX
  s.cameraY = s.boatY
  s.upperLeftX = s.cameraX * s.zoom - float(s.screenW) / 2.0
  s.upperLeftY = s.cameraY * s.zoom - float(s.screenH) / 2.0
  if s.upperLeftY < 0.0:
    s.upperLeftY = 0.0
  if s.upperLeftY + float(s.screenH) > float(BoatMapHeight) * s.zoom:
    s.upperLeftY = float(BoatMapHeight) * s.zoom - float(s.screenH)
  # Seagull chatter when the boat catches up to the flock (:520-528).
  if s.seagulls.len > 0 and s.boatY > s.seagulls[0].y:
    if abs(s.boatX - s.seagulls[0].x) < 128.0 and rng.nextDouble() < 0.25:
      ev.play("seagulls")
    s.seagulls.delete(0)
  s.nextSmoke -= dt
  if s.nextSmoke <= 0.0:
    s.nextSmoke = 0.75
    s.smoke.add (350.0, 665.0)

proc boatTransformX*(s: BoatJourneyState; worldX: float): float =
  ## BoatJourney.TransformDraw (:436-448) in logical pixels.
  worldX * s.zoom - s.upperLeftX

proc boatTransformY*(s: BoatJourneyState; worldY: float): float =
  worldY * s.zoom - s.upperLeftY
