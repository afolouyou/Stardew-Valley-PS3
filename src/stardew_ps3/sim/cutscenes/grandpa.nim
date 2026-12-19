## GrandpaStory cutscene: the old farmer's farewell and the letter.
##
## Ported from StardewValley.Minigames/GrandpaStory.cs (1.6.15). The C# class is
## a six-scene timeline: grandpa fades in and speaks, time passes, a Joja Corp
## office pan, then the desk where the letter is opened. This module keeps the
## timeline, fades, pan and letter interaction; render/cutscene_view.nim owns
## the jojacorps sprite rectangles (each citing the draw lines).
##
## The localized speech/letter strings are not in the port's asset set yet, so
## the text here is a short English stand-in with the same dequeue cadence. The
## timeline and every numeric constant come from the C# class.
##
## Leaf module: imports ../core only.

import std/math
import ./core

const
  GrandpaSceneBeforeGrandpa* = 0
  GrandpaSceneSpeech* = 1
  GrandpaSceneTimePass* = 3
  GrandpaSceneJojaOverhead* = 4
  GrandpaSceneJojaPan* = 5
  GrandpaSceneDesk* = 6

  GrandpaSceneWidth* = 1294
  GrandpaSceneHeight* = 730
  GrandpaSpeechCount* = 8
  GrandpaLetterDelayMs* = 17000   ## letter arrives mid-speech (GrandpaStory.cs:161)
  GrandpaSpeechFadeMs* = 60000    ## speech starts fading out (:134)

type
  GrandpaCutsceneState* = object
    scene*: int
    totalMs*: int
    speechTimer*: int
    letterOpenTimer*: int
    backgroundFade*: float
    foregroundFade*: float
    backgroundFadeChange*: float
    foregroundFadeChange*: float
    panX*: float
    parallaxPan*: int
    letterScale*: float
    letterPositionX*: float
    letterPositionY*: float
    letterDy*: float
    letterDyDy*: float
    drawGrandpa*: bool
    letterReceived*: bool
    mouseActive*: bool
    clickedLetter*: bool
    letterOpen*: bool
    fadingToQuit*: bool
    quit*: bool
    finished*: bool
    speechIndex*: int
    screenW*, screenH*: int
    pixelScale*: float
    playerName*, farmName*: string

proc initGrandpaCutscene*(screenW = 480, screenH = 270,
                          pixelScale = 4.0,
                          playerName = "Farmer",
                          farmName = "Stardew Farm"): GrandpaCutsceneState =
  ## GrandpaStory constructor (GrandpaStory.cs:77-103).
  GrandpaCutsceneState(
    scene: GrandpaSceneBeforeGrandpa,
    backgroundFadeChange: 0.0003,
    letterScale: 0.5,
    letterPositionX: 477.0, letterPositionY: 345.0,
    screenW: screenW, screenH: screenH, pixelScale: pixelScale,
    playerName: playerName, farmName: farmName)

proc grandpaLetterText*(s: GrandpaCutsceneState): seq[string] =
  ## Stand-in for the LetterViewerMenu contents (GrandpaStory.cs:341-343
  ## build it from Strings\StringsFromCSFiles:GrandpaStory.cs.12051/12055).
  @[
    "My dear " & s.playerName & ",",
    "",
    "If you're reading this, you must be in dire need of a change.",
    "The same thing happened to me, long ago.",
    "",
    "I found my purpose in " & s.farmName & ".",
    "Now I pass it on to you.",
    "",
    "Be good, and you'll do great things.",
    "- Grandpa"
  ]

proc grandpaSceneName*(scene: int): string =
  case scene
  of GrandpaSceneBeforeGrandpa: "beforeGrandpa"
  of GrandpaSceneSpeech: "grandpaSpeech"
  of GrandpaSceneTimePass: "timePass"
  of GrandpaSceneJojaOverhead: "jojaCorpOverhead"
  of GrandpaSceneJojaPan: "jojaCorpPan"
  of GrandpaSceneDesk: "desk"
  else: "unknown"

proc stepGrandpaCutscene*(s: var GrandpaCutsceneState; deltaMs: int;
                          input: CutsceneInput; ev: var CutsceneEvents) =
  ## GrandpaStory.tick (GrandpaStory.cs:105-283), plus the pad stand-ins for
  ## the C# mouse/letter input (:286-403).
  if s.finished or deltaMs <= 0:
    return
  if s.quit:
    s.finished = true
    ev.finished = true
    return
  if s.letterOpen:
    if input.confirm or input.cancel:
      ## GrandpaStory.onLetterExit (GrandpaStory.cs:346-357).
      s.letterOpen = false
      s.mouseActive = false
      s.foregroundFadeChange = 0.0003
      s.fadingToQuit = true
      ev.play("newRecipe")
    s.letterOpenTimer += deltaMs
    return
  if input.cancel:
    ## receiveKeyPress Escape (:383-397).
    s.quit = true
    ev.play("bigDeSelect")
    return
  if s.mouseActive and not s.clickedLetter and input.confirm:
    ## receiveLeftClick on the letter (:315-322).
    s.clickedLetter = true
    s.letterOpen = true
    ev.play("newRecipe")
    ev.music("musicboxsong")
    return

  let dt = float(deltaMs)
  let num = s.speechTimer
  s.totalMs = (s.totalMs + deltaMs) mod 9000000
  s.backgroundFade = clamp01(s.backgroundFade +
                             s.backgroundFadeChange * dt)
  s.foregroundFade = clamp01(s.foregroundFade +
                             s.foregroundFadeChange * dt)
  if s.foregroundFade >= 1.0 and s.fadingToQuit:
    s.finished = true
    ev.finished = true
    return
  case s.scene
  of GrandpaSceneBeforeGrandpa:
    if s.backgroundFade == 1.0:
      if not s.drawGrandpa:
        s.foregroundFade = 1.0
        s.foregroundFadeChange = -0.0005
        s.drawGrandpa = true
      if s.foregroundFade == 0.0:
        s.scene = GrandpaSceneSpeech
        ev.music("grandpas_theme")
  of GrandpaSceneSpeech:
    s.speechTimer += deltaMs
    if s.speechTimer >= GrandpaSpeechFadeMs:
      s.foregroundFadeChange = 0.0005
    if s.foregroundFade >= 1.0:
      s.drawGrandpa = false
      s.scene = GrandpaSceneTimePass
      s.speechTimer = 0
      s.foregroundFade = 0.0
      s.foregroundFadeChange = 0.0
    # Dequeue cadence (GrandpaStory.cs:145-153).
    if num mod 10000 > s.speechTimer mod 10000 and
       s.speechIndex < GrandpaSpeechCount:
      inc s.speechIndex
    if num < 25000 and s.speechTimer > 25000 and
       s.speechIndex < GrandpaSpeechCount:
      inc s.speechIndex
    if num < GrandpaLetterDelayMs and s.speechTimer >= GrandpaLetterDelayMs:
      ev.play("newRecipe")
      s.letterReceived = true
      s.letterDy = -0.6
      s.letterDyDy = 0.001
    if s.letterReceived and s.letterPositionY <= float(s.screenH):
      s.letterDy += s.letterDyDy * dt
      s.letterPositionY += s.letterDy * dt
      s.letterPositionX += 0.01 * dt
      s.letterScale += 0.00125 * dt
      if s.letterPositionY > float(s.screenH):
        ev.play("coin")
  of GrandpaSceneTimePass:
    s.speechTimer += deltaMs
    if s.speechTimer > 2600 and num <= 2600:
      ev.music("jojaOfficeSoundscape")
    elif s.speechTimer > 4000:
      s.speechTimer = 0
      s.scene = GrandpaSceneJojaOverhead
  of GrandpaSceneJojaOverhead:
    s.speechTimer += deltaMs
    if s.speechTimer >= 9000:
      s.speechTimer = 0
      s.scene = GrandpaSceneJojaPan
    if s.speechTimer >= 7000:
      s.panX -= 0.2 * dt / s.pixelScale
  of GrandpaSceneJojaPan:
    let panLimit = (-4800.0 + max(1600.0, float(s.screenW) * s.pixelScale)) /
      s.pixelScale
    if s.panX > panLimit:
      s.panX -= 0.2 * dt / s.pixelScale
    else:
      s.speechTimer += deltaMs
      if num < 2000 and s.speechTimer >= 2000: discard
      if num < 7000 and s.speechTimer >= 7000: discard
      if s.speechTimer >= 10000:
        s.scene = GrandpaSceneDesk
        s.speechTimer = 0
  of GrandpaSceneDesk:
    s.speechTimer += deltaMs
    if s.speechTimer >= 2000:
      s.parallaxPan += int(ceil(0.1 * dt))
      if s.parallaxPan >= 107:
        s.parallaxPan = 107
    if num < 3500 and s.speechTimer >= 3500:
      ev.music("none")
    if num < 5000 and s.speechTimer >= 5000:
      ev.play("doorCreak")
    if num < 6000 and s.speechTimer >= 6000:
      s.mouseActive = true
    if s.clickedLetter:
      s.letterOpenTimer += deltaMs
  else:
    discard
