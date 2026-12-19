## Intro cutscene: the bus driving into the valley.
##
## Ported from StardewValley.Minigames/Intro.cs (1.6.15). This is the pure
## state machine only: the road/sky/tree scroll, the camera pan down from the
## clouds, the bus pulling into the bus stop and the bird that lands on the
## sign. Sprite source rectangles and colours live in render/cutscene_view.nim,
## each citing the draw lines of the C# class.
##
## Coordinates are the C# class's logical pixels (screenWidth/Height are the
## viewport divided by pixelScale = 4, so 480x270 at 1080p). The view multiplies
## by its own scale.
##
## Leaf module: imports ../core and ../../rng only.

import std/math
import ../rng
import ./core

const
  IntroPixelScale* = 4
  IntroTileSize* = 16
  IntroSkyLoopWidth* = 112
  IntroCloudLoopWidth* = 170
  IntroBusYRest* = 240

  ## StringsFromCSFiles:Game1.cs.3689, drawn in state 1 (Intro.cs:596).
  IntroLoadingString* = "Loading..."

  ## Intro.currentState (Intro.cs:39-44).
  IntroPanningFromClouds* = 1
  IntroPanningToRoad* = 2
  IntroDriving* = 3
  IntroStardewInView* = 4

type
  IntroCutsceneState* = object
    state*: int
    screenW*, screenH*: int       ## logical pixels (viewport / pixelScale)
    speed*: float
    valleyPosition*, skyPosition*, roadPosition*: float
    bigCloudPosition*, backCloudPosition*: float
    cloudWidth*: int
    globalYPan*, globalYPanDY*: float
    drivingTimer*: float
    fadeAlpha*: float
    treePosition*: float
    busPositionX*, busPositionY*: float
    carPositionX*, carPositionY*: float
    carColorG*: int
    carColorR*, carColorB*: int
    addedSign*: bool
    birdPositionX*, birdPositionY*: float
    birdTimer*, birdXTimer*: float
    birdFrame*: int
    fenceBuildStatus*: int
    road*, roadsideObjects*, roadsideFences*, sky*: seq[int]
    finished*: bool
    quit*: bool

proc introCreateBeginningOfLevel(s: var IntroCutsceneState;
                                 rng: var CompatRandom) =
  ## Intro.createBeginningOfLevel (Intro.cs:170-212).
  s.road.setLen(0)
  s.sky.setLen(0)
  s.roadsideObjects.setLen(0)
  s.roadsideFences.setLen(0)
  for _ in 0 ..< s.screenW div IntroTileSize + 6:
    s.road.add(if not (rng.nextDouble() < 0.7): rng.nextInt(0, 3) else: 0)
    s.roadsideObjects.add(-1)
    s.roadsideFences.add(-1)
  for _ in 0 ..< s.screenW div IntroSkyLoopWidth + 2:
    ## Game1.random.Choose(0, 1, 1): Next(3) indexes {0, 1, 1}.
    s.sky.add([0, 1, 1][rng.nextInt(3)])
  # backClouds only feed the RNG in the C# class; the cloud positions are the
  # two scroll floats, so the draws are kept (4 entries) without the Points.
  for _ in 0 ..< s.screenW div IntroCloudLoopWidth + 2:
    discard rng.nextInt(3)
    discard rng.nextInt(s.screenH div 2)
  s.roadsideObjects.add(-1)
  s.roadsideObjects.add(-1)
  s.roadsideObjects.add(-1)
  s.busPositionX = float(IntroTileSize * 8)
  s.busPositionY = float(IntroBusYRest)

proc initIntroCutscene*(rng: var CompatRandom; screenW = 480,
                        screenH = 270;
                        startState = IntroPanningFromClouds): IntroCutsceneState =
  ## Intro() constructor (Intro.cs:126-141). `screenW`/`screenH` are logical.
  result = IntroCutsceneState(
    state: startState, screenW: screenW, screenH: screenH,
    speed: 0.1, cloudWidth: 170, fenceBuildStatus: -1)
  result.introCreateBeginningOfLevel(rng)

proc introUpdateRoad(s: var IntroCutsceneState; deltaMs: int;
                     rng: var CompatRandom; ev: var CutsceneEvents) =
  ## Intro.updateRoad (Intro.cs:214-348).
  let dt = float(deltaMs)
  s.roadPosition += dt * s.speed
  if s.roadPosition >= float(IntroTileSize * 3):
    s.roadPosition -= float(IntroTileSize * 3)
    for _ in 0 ..< 3:
      s.road.add(if not (rng.nextDouble() < 0.7): rng.nextInt(0, 3) else: 0)
    s.road.dropFront(3)
    var buildFences = s.fenceBuildStatus != -1
    if not buildFences:
      buildFences = rng.nextDouble() < 0.1
    if buildFences:
      for j in 0 ..< 3:
        case s.fenceBuildStatus
        of -1:
          s.fenceBuildStatus = 0
          s.roadsideFences.add(0)
        of 0:
          s.fenceBuildStatus = 1
          s.roadsideFences.add(rng.nextInt(3))
        of 1:
          if rng.nextDouble() < 0.1:
            s.roadsideFences.add(2)
            s.fenceBuildStatus = 2
          else:
            s.fenceBuildStatus = 1
            s.roadsideFences.add(if rng.nextDouble() < 0.1: 3 else: rng.nextInt(3))
        of 2:
          s.fenceBuildStatus = -1
          for _ in j ..< 3:
            s.roadsideFences.add(-1)
        else:
          discard
        if s.fenceBuildStatus == -1:
          break
    else:
      s.roadsideFences.add(-1)
      s.roadsideFences.add(-1)
      s.roadsideFences.add(-1)
    s.roadsideFences.dropFront(3)
    if not s.addedSign and rng.nextDouble() < 0.25:
      for l in 0 ..< 3:
        if l == 0 and rng.nextDouble() < 0.3:
          s.roadsideObjects.add(rng.nextInt(2))
          for _ in l ..< 3:
            s.roadsideObjects.add(-1)
          break
        if rng.nextBool():
          s.roadsideObjects.add(rng.nextInt(2, 5))
        else:
          s.roadsideObjects.add(-1)
    else:
      s.roadsideObjects.add(-1)
      s.roadsideObjects.add(-1)
      s.roadsideObjects.add(-1)
    s.roadsideObjects.dropFront(3)
  s.skyPosition += dt * (s.speed / 12.0)
  if s.skyPosition >= float(IntroSkyLoopWidth):
    s.skyPosition -= float(IntroSkyLoopWidth)
    s.sky.add(rng.nextInt(2))
    s.sky.delete(0)
  s.treePosition += dt * (s.speed / 2.0)
  if s.treePosition >= 256.0:
    s.treePosition -= 256.0
  s.valleyPosition += dt * (s.speed / 6.0)
  if s.carPositionX == 0.0 and s.carPositionY == 0.0 and
     rng.nextDouble() < 0.002 and not s.addedSign:
    s.carPositionX = float(s.screenW)
    s.carPositionY = 200.0
    ## new Color(Next(100,255), Next(100,255), Next(100,255)) (:344).
    s.carColorR = rng.nextInt(100, 255)
    s.carColorG = rng.nextInt(100, 255)
    s.carColorB = rng.nextInt(100, 255)
  elif not (s.carPositionX == 0.0 and s.carPositionY == 0.0):
    s.carPositionX -= 0.1 * dt * (float(s.carColorG) / 60.0)
    if s.carPositionX < -200.0:
      s.carPositionX = 0.0
      s.carPositionY = 0.0

proc introUpdateUpperClouds(s: var IntroCutsceneState; deltaMs: int;
                            rng: var CompatRandom) =
  ## Intro.updateUpperClouds (Intro.cs:350-409). Balloons are not drawn by
  ## the C# draw pass, so only their RNG draws are reproduced.
  let dt = float(deltaMs)
  s.bigCloudPosition += dt * (s.speed / 24.0)
  if s.bigCloudPosition >= float(s.cloudWidth * 3):
    s.bigCloudPosition -= float(s.cloudWidth * 3)
  s.backCloudPosition += dt * (s.speed / 36.0)
  if s.backCloudPosition > float(IntroCloudLoopWidth):
    s.backCloudPosition -= float(IntroCloudLoopWidth) *
      float(int(s.backCloudPosition / float(IntroCloudLoopWidth)))
    discard rng.nextInt(3)
    discard rng.nextInt(s.screenH div 2)
  if rng.nextDouble() < 0.0002:
    # Balloon constructor: Next(255), Choose(255, 0) = Next(2),
    # Next(screenWidth/5, screenWidth), Next(screenHeight).
    discard rng.nextInt(255)
    discard rng.nextInt(2)
    discard rng.nextInt(max(1, s.screenW div 5), max(2, s.screenW))
    discard rng.nextInt(max(1, s.screenH))
    if rng.nextDouble() < 0.1:
      discard rng.nextInt(max(1, s.screenW div 3), max(2, s.screenW))
      for _ in 0 ..< 5:
        # One more Balloon plus the position offset override.
        discard rng.nextInt(255)
        discard rng.nextInt(2)
        discard rng.nextInt(max(1, s.screenW div 5), max(2, s.screenW))
        discard rng.nextInt(max(1, s.screenH))
        discard rng.nextInt(-16, 16)
        discard rng.nextInt(8)

proc stepIntroCutscene*(s: var IntroCutsceneState; deltaMs: int;
                        rng: var CompatRandom; input: CutsceneInput;
                        ev: var CutsceneEvents) =
  ## Intro.tick (Intro.cs:411-531). `deltaMs` is the fixed step.
  if s.finished or deltaMs <= 0:
    return
  let dt = float(deltaMs)
  if input.cancel and s.state != IntroPanningFromClouds:
    ## Intro.receiveKeyPress (Intro.cs:566-575): Escape abandons the ride.
    s.quit = true
  if s.quit:
    s.finished = true
    ev.finished = true
    return
  case s.state
  of IntroPanningFromClouds:
    ## Intro.cs:432-448 (case 1).
    s.globalYPanDY = min(4.0, s.globalYPanDY + dt * (s.speed / 140.0))
    s.globalYPan -= s.globalYPanDY
    s.introUpdateUpperClouds(deltaMs, rng)
    if s.globalYPan < -1.0:
      s.globalYPan = float(s.screenH * IntroPixelScale)
      s.state = IntroPanningToRoad
  of IntroPanningToRoad:
    ## Intro.cs:449-470 (case 2).
    let viewportHeight = float(s.screenH * IntroPixelScale)
    let num4 = -(240.0 * (540.0 / viewportHeight))
    s.globalYPanDY = max(1.0, s.globalYPan / 100.0)
    s.globalYPan -= s.globalYPanDY
    if s.globalYPan <= num4:
      s.globalYPan = num4
    s.introUpdateRoad(deltaMs, rng, ev)
    if s.globalYPan <= num4:
      s.state = IntroDriving
  of IntroDriving:
    ## Intro.cs:471-480 (case 3).
    s.introUpdateRoad(deltaMs, rng, ev)
    s.drivingTimer += dt
    if s.drivingTimer > 4700.0:
      s.drivingTimer = 0.0
      s.state = IntroStardewInView
  of IntroStardewInView:
    s.introUpdateRoad(deltaMs, rng, ev)
    s.drivingTimer += dt
    if s.drivingTimer > 2000.0:
      s.busPositionX += dt / 8.0
      s.speed = max(0.0, s.speed - dt / 70000.0)
      if not s.addedSign and s.roadsideObjects.len > 0:
        s.addedSign = true
        s.roadsideObjects.delete(s.roadsideObjects.len - 1)
        s.roadsideObjects.add(5)
        ev.play("busDriveOff")
      if s.speed <= 0.0 and s.birdPositionX == 0.0 and s.birdPositionY == 0.0:
        var num = 0
        for i, obj in s.roadsideObjects:
          if obj == 5:
            num = i
            break
        s.birdPositionX = float(num * 16) - s.roadPosition - 32.0 + 16.0
        s.birdPositionY = -16.0
        ev.play("SpringBirds")
        s.fadeAlpha = 0.0
      if (s.birdPositionX != 0.0 or s.birdPositionY != 0.0) and
         s.birdPositionY < 116.0:
        let num2 = max(0.5, (116.0 - s.birdPositionY) / 116.0 * 2.0)
        s.birdPositionY += num2
        s.birdPositionX += sin(s.birdXTimer / (PI * 16.0)) * num2 / 2.0
        s.birdTimer += dt
        s.birdXTimer += dt
        if s.birdTimer >= 100.0:
          s.birdFrame = (s.birdFrame + 1) mod 4
          s.birdTimer = 0.0
      elif s.birdPositionX != 0.0 or s.birdPositionY != 0.0:
        s.birdFrame = (if s.birdTimer > 1500.0: 5 else: 4)
        s.birdTimer += dt
        if s.birdTimer > 2400.0 or
           (s.birdTimer > 1800.0 and rng.nextDouble() < 0.006):
          s.birdTimer = 0.0
          if rng.nextBool():
            ev.play("SpringBirds")
            s.birdPositionY -= 4.0
      if s.drivingTimer > 14000.0:
        s.fadeAlpha += dt * 0.1 / 128.0
        if s.fadeAlpha >= 1.0:
          s.finished = true
          ev.finished = true
  else:
    discard

proc introBusDestinationReached*(s: IntroCutsceneState): bool =
  ## The C# class warps the farmer to BusStop (22, 11) when the ride ends
  ## (Intro.cs:423-430, :523-528).
  s.finished

proc introLoadingText*(s: IntroCutsceneState): string =
  ## The only string Intro.cs draws, and only while panning from the clouds
  ## (state 1, Intro.cs:588-599).
  if s.state == IntroPanningFromClouds: IntroLoadingString else: ""
