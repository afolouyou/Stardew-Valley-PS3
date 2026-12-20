## MaruComet: the telescope comet watch started by `cutscene marucomet`.
##
## Ported from StardewValley.Minigames/MaruComet.cs (1.6.15). The C# class is an
## IMinigame, but it is started from inside an event (Event.cs:1984
## `case "marucomet": Game1.currentMinigame = new MaruComet();`) and returns
## true when the show is over, which advances the event command
## (MaruComet.cs:151-163). The port keeps the rules here next to the other
## event-driven scenes and steps them from the event VM.
##
## The view (the telescope circle, the spinning comet sheet and the purple
## captions) lives in render/cutscene_view.nim; this module only owns the
## timers, the flyby particles and the typewriter state.
##
## Leaf module: imports ../rng only.

import ../rng

const
  MaruCometTelescopeCircleWidth* = 143  ## MaruComet.cs:12
  MaruCometFlybyRepeater* = 200         ## MaruComet.cs:14
  MaruCometFlybySpeed* = 0.8            ## MaruComet.cs:16
  MaruCometZoom* = 4                   ## MaruComet.cs:48
  MaruCometCharAdvanceMs* = 30          ## MaruComet.cs:146
  MaruCometFadeInMs* = 1000             ## fade starts at 1, -0.001/ms (:71-74)
  MaruCometEndMs* = 35000               ## fade-out starts (:151)
  MaruCometFadeOutStep* = 0.002         ## (:153)

  ## Strings\Events:Maru_comet1..5, in index order. Values are the real
  ## 1.6.15 entries staged in strings_all.json.
  MaruCometStrings*: array[5, string] = [
    "Beautiful, isn't it?",
    "A rare wonder of the cosmos...",
    "Here for one fleeting moment on its infinite journey.",
    "So empty, so lonely...",
    "It makes me glad to live on this vibrant world with you!"]

  ## Thresholds that switch the caption (MaruComet.cs:108-144), highest first.
  MaruCometStringAt*: array[5, int] = [10000, 16000, 20000, 25000, 28000]

type
  MaruCometPoint* = tuple[x, y: float]

  MaruCometState* = object
    zoom*: int
    centerX*, centerY*: int          ## centerOfScreen (:20)
    cometOriginX*, cometOriginY*: int ## cometColorOrigin (:22)
    flybys*, flybysClose*, flybysFar*: seq[MaruCometPoint]
    currentString*: string
    currentStringCharacter*: int
    flybyTimer*, totalTimer*: int
    characterAdvanceTimer*: int
    fade*: float
    finished*: bool
    screenW*, screenH*: int

  MaruCometEvents* = object
    ## MaruComet never plays a cue, so the only output is completion.
    finished*: bool

proc initMaruComet*(screenW = 1920, screenH = 1080,
                    zoomLevel = 1.0): MaruCometState =
  ## MaruComet constructor plus changeScreenSize (MaruComet.cs:46-61).
  ## `screenW`/`screenH` are the local multiplayer window in real pixels and
  ## `zoomLevel` mirrors Game1.options.zoomLevel (the port normally runs 1).
  result = MaruCometState(zoom: MaruCometZoom, fade: 1.0,
                          screenW: screenW, screenH: screenH)
  let zoomFactor = 1.0 / zoomLevel
  result.centerX = int(zoomFactor * float(screenW) / 2.0)
  result.centerY = int(zoomFactor * float(screenH) / 2.0)
  result.cometOriginX = result.centerX + int(zoomFactor * float(-71 * result.zoom))
  result.cometOriginY = result.centerY + int(zoomFactor * float(71 * result.zoom))

proc addFlyby(s: MaruCometState; rng: var CompatRandom;
              list: var seq[MaruCometPoint]; flag: bool) =
  ## One list append (MaruComet.cs:79-81). The ternary consumes exactly one
  ## Next(143 * zoom) per list; the flag itself is drawn once by the caller.
  if flag:
    list.add (float(rng.nextInt(int32(MaruCometTelescopeCircleWidth * s.zoom))),
              float(8 * s.zoom))
  else:
    list.add (-float(8 * s.zoom),
              -float(rng.nextInt(int32(MaruCometTelescopeCircleWidth * s.zoom))))

proc moveFlybys(s: MaruCometState; list: var seq[MaruCometPoint];
                deltaMs: int; factor: float) =
  ## Flyby drift and cull (MaruComet.cs:83-106). Removed once the sprite leaves
  ## the top of the telescope circle.
  let dt = float(deltaMs)
  var i = list.len - 1
  while i >= 0:
    list[i].x += MaruCometFlybySpeed * dt * factor
    list[i].y -= MaruCometFlybySpeed * dt * factor
    if float(s.cometOriginY) + list[i].y <
       float(s.centerY - MaruCometTelescopeCircleWidth * s.zoom div 2):
      list.delete(i)
    dec i

proc stepMaruComet*(s: var MaruCometState; deltaMs: int;
                    rng: var CompatRandom): MaruCometEvents =
  ## MaruComet.tick (MaruComet.cs:68-164).
  if s.finished or deltaMs <= 0:
    return
  let dt = deltaMs
  s.flybyTimer -= dt
  if s.fade > 0.0:
    s.fade -= float(dt) * 0.001
  if s.flybyTimer <= 0:
    s.flybyTimer = MaruCometFlybyRepeater
    let flag = rng.nextBool()
    s.addFlyby(rng, s.flybys, flag)
    s.addFlyby(rng, s.flybysClose, flag)
    s.addFlyby(rng, s.flybysFar, flag)
  s.moveFlybys(s.flybys, dt, 1.0)
  s.moveFlybys(s.flybysClose, dt, 1.5)
  s.moveFlybys(s.flybysFar, dt, 0.5)
  s.totalTimer += dt
  var target = ""
  for i in countdown(MaruCometStringAt.len - 1, 0):
    if s.totalTimer >= MaruCometStringAt[i]:
      target = MaruCometStrings[i]
      break
  if target.len > 0 and s.currentString != target:
    s.currentStringCharacter = 0
    s.currentString = target
  s.characterAdvanceTimer += dt
  if s.characterAdvanceTimer > MaruCometCharAdvanceMs:
    inc s.currentStringCharacter
    s.characterAdvanceTimer = 0
  if s.totalTimer >= MaruCometEndMs:
    s.fade += float(dt) * MaruCometFadeOutStep
    if s.fade >= 1.0:
      s.finished = true
      result.finished = true
