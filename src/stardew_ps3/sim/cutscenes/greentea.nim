## GreenTea: Caroline's tea-room custom event script.
##
## Ported from StardewValley/EventScript_GreenTea.cs (1.6.15), an
## ICustomEventScript started by the `cutscene greenTea` event command
## (Event.cs:1973). It fades in a tea-house painting, types three captions,
## then animates a little "buddy" that crawls up, drinks the tea and bursts
## into steam. The C# class both updates and draws; the port keeps the update
## state machine here and leaves the painting to render/cutscene_view.nim.
##
## The update is stepped by the event VM while the script owns the screen: it
## returns finished = true at the same point the C# `update` returns true
## (EventScript_GreenTea.cs:457-462), which advances the event command.
##
## Leaf module: imports ../rng only.

import ../rng

const
  GreenTeaPhaseIntro* = 0
  GreenTeaPhaseText1* = 1
  GreenTeaPhaseText2* = 2
  GreenTeaPhaseText3* = 3
  GreenTeaPhaseBuddy* = 4
  GreenTeaPhaseEnd* = 5

  GreenTeaW* = 1920
  GreenTeaH* = 1080
  GreenTeaStartTimer* = 5000     ## phaseTimer = 5000 (:30, :83)
  GreenTeaSteamTimer* = 100      ## (:32)
  GreenTeaCharDelayMs* = 80      ## e.float_useMeForAnything > 80 (:436)
  GreenTeaTextHoldMs* = 2500     ## (:440)

  ## Strings\Locations:Caroline_Tea_Event1..3 (real 1.6.15 entries).
  GreenTeaTexts*: array[3, string] = [
    "When I'm alone with relaxing tea...",
    "My mind is empty and free to wander...",
    "Who knows what might appear?"]

type
  GreenTeaBuddy* = object
    ## The temporary sprite the C# class calls `buddy` (:58).
    active*: bool
    x*, y*: float
    motionX*, motionY*: float
    accelerationY*: float
    layerDepth*: float
    frame*: int

  GreenTeaState* = object
    width*, height*, topLeftX*, topLeftY*: int
    phaseTimer*, steamTimer*, cupTimer*: int
    currentPhase*: int
    buddyPhase*, buddyTimer*: int
    textColor*: int
    text*: string                 ## The full caption being typed.
    textCharsShown*: int
    textCharTimer*: float
    spriteTextToDraw*: string     ## e.spriteTextToDraw
    globalCenterX*, globalCenterY*: float
    buddy*: GreenTeaBuddy
    steamCount*: int
    sparkleActive*: bool          ## TAS id 777 present
    burstParticles*: int          ## 30-particle burst at the end
    starCount*: int
    ## DelayedAction sounds queued by the buddy animation.
    pendingSounds*: seq[tuple[ms: int, name: string]]
    finished*: bool

  GreenTeaEvents* = object
    ## Cues requested this step; the host maps them to its Sfx table.
    sounds*: seq[string]
    finished*: bool

proc setBuddyFrame(s: var GreenTeaState; frame: int) =
  ## EventScript_GreenTea.setBuddyFrame (:465-473): the frame selects the
  ## source rect, kept as the frame index here.
  s.buddy.frame = frame

proc initGreenTea*(rng: var CompatRandom; screenW = 1920,
                   screenH = 1080): GreenTeaState =
  ## EventScript_GreenTea constructor (:60-84). The nine stars each draw
  ## Next(-20, 21) for their interval, so the generator is consumed the same
  ## number of times even though the stars are drawn by the view.
  result = GreenTeaState(
    width: GreenTeaW, height: GreenTeaH,
    topLeftX: screenW div 2 - GreenTeaW div 2,
    topLeftY: screenH div 2 - GreenTeaH div 2,
    phaseTimer: GreenTeaStartTimer,
    steamTimer: GreenTeaSteamTimer,
    cupTimer: 500,
    globalCenterX: -64000.0, globalCenterY: -64000.0)
  for _ in 0 ..< 9:
    discard rng.nextInt(-20, 21)
  result.starCount = 9

proc emit(ev: var GreenTeaEvents; name: string) =
  ev.sounds.add name

proc stepBuddy(s: var GreenTeaState; deltaMs: int; rng: var CompatRandom;
               ev: var GreenTeaEvents) =
  ## TemporaryAnimatedSprite.update for the buddy plus the buddyPhase switch
  ## (EventScript_GreenTea.cs:296-431). The sprite moves once per 16 ms tick
  ## (timeBasedMotion is false, TemporaryAnimatedSprite.cs:1753-1795).
  let dt = deltaMs
  let steps = max(1, dt div 16)
  for _ in 0 ..< steps:
    s.buddy.x += s.buddy.motionX
    s.buddy.y += s.buddy.motionY
    s.buddy.motionY += s.buddy.accelerationY
    if s.buddy.motionY > 0.0 and s.buddy.layerDepth < 0.161:
      s.buddy.layerDepth = 0.161
  if s.buddy.motionY > 0.0 and s.buddy.y >= float(s.topLeftY + 608):
    s.buddy.motionY = 0.0
    s.buddy.accelerationY = 0.0
    s.buddy.y = float(s.topLeftY + 608)
    s.setBuddyFrame(0)
    ev.emit "coin"
    s.buddyPhase = 1
    s.buddyTimer = 2500
  if s.buddyTimer >= 0:
    s.buddyTimer -= dt
  case s.buddyPhase
  of 1:
    ## (:320-345): bobbing frames, then a sparkle and "dwop".
    s.setBuddyFrame((s.buddyTimer mod 1000) div 500)
    if s.buddyTimer <= 0:
      s.buddyPhase = 2
      s.buddyTimer = 1500
      s.setBuddyFrame(5)
      ev.emit "dwop"
      s.sparkleActive = true
  of 2:
    ## (:346-355): sip the tea and drop the sparkle.
    if s.buddyTimer <= 0:
      s.setBuddyFrame(6)
      s.buddyPhase = 3
      ev.emit "sipTea"
      s.buddyTimer = 1000
      s.sparkleActive = false
  of 3:
    ## (:356-364).
    if s.buddyTimer <= 0:
      s.setBuddyFrame(8)
      ev.emit "gulp"
      s.buddyPhase = 4
      s.buddyTimer = 1500
  of 4:
    ## (:365-379): the four delayed "dustMeep" cues.
    if s.buddyTimer < 1000:
      s.setBuddyFrame(9)
    if s.buddyTimer <= 0:
      s.buddyPhase = 5
      s.buddyTimer = 2400
      ev.emit "dustMeep"
      for delay in [400, 800, 1200]:
        s.pendingSounds.add (ms: delay, name: "dustMeep")
  of 5:
    ## (:380-422): the final burst.
    if s.buddyTimer > 1000:
      s.setBuddyFrame(2 + (s.buddyTimer mod 400) div 200)
    else:
      s.setBuddyFrame(4)
    if s.buddyTimer <= 0:
      s.buddyTimer = 2000
      s.buddyPhase = 6
      ## Thirty steam particles: each draws two rectangle picks and two
      ## NextDouble values (getRandomPositionInThisRectangle + Lerp). The
      ## positions themselves are drawn by the view from the same stream.
      for _ in 0 ..< 30:
        discard rng.nextInt(-8, -8 + 27)   # Rectangle(-8,-8,27,32).X
        discard rng.nextInt(-8, -8 + 32)   # .Y
        discard rng.nextDouble()           # motion.X Lerp(-2, 2)
        discard rng.nextDouble()           # rotationChange Lerp(-0.01, 0.01)
      s.burstParticles = 30
      s.buddy.active = false
      s.phaseTimer = 1
      ev.emit "fireball"
  of 6:
    ## (:423-428).
    if s.buddyTimer <= 0:
      s.phaseTimer = 1
  else:
    discard

proc stepGreenTea*(s: var GreenTeaState; deltaMs: int; rng: var CompatRandom;
                   screenW = 1920, screenH = 1080): GreenTeaEvents =
  ## EventScript_GreenTea.update (:214-463).
  if s.finished or deltaMs <= 0:
    return
  if s.width == 0:
    s.width = GreenTeaW
    s.height = GreenTeaH
    s.topLeftX = screenW div 2 - s.width div 2
    s.topLeftY = screenH div 2 - s.height div 2
  let dt = deltaMs
  s.phaseTimer -= dt
  s.steamTimer -= dt
  s.cupTimer -= dt
  if s.steamTimer <= 0:
    ## Steam puff: Next(-48, 64) offset and NextDouble rotation (:225-246).
    discard rng.nextInt(-48, 64)
    discard rng.nextDouble()
    inc s.steamCount
    s.steamTimer = GreenTeaSteamTimer
  if s.phaseTimer <= 0:
    inc s.currentPhase
    s.phaseTimer = 99999
    case s.currentPhase
    of GreenTeaPhaseText1:
      s.text = GreenTeaTexts[0]
      s.textColor = 6
    of GreenTeaPhaseText2:
      s.text = GreenTeaTexts[1]
      s.textColor = 6
    of GreenTeaPhaseText3:
      s.text = GreenTeaTexts[2]
      s.textColor = 6
    of GreenTeaPhaseBuddy:
      ## (:266-287).
      s.buddy = GreenTeaBuddy(active: true,
        x: float(s.topLeftX) + 213.0 * 4.0,
        y: float(s.topLeftY) + 170.0 * 4.0,
        motionY: -9.0, accelerationY: 0.2, layerDepth: 0.158)
      s.setBuddyFrame(7)
      result.emit "pullItemFromWater"
      s.buddyPhase = 0
    of GreenTeaPhaseEnd:
      s.phaseTimer = 3000
    else:
      s.phaseTimer = 5000
  if s.buddy.active:
    s.stepBuddy(dt, rng, result)
  # DelayedAction sounds (:375-377).
  var remaining: seq[tuple[ms: int, name: string]] = @[]
  for item in s.pendingSounds:
    if item.ms - dt <= 0:
      result.emit item.name
    else:
      remaining.add (ms: item.ms - dt, name: item.name)
  s.pendingSounds = remaining
  # Typewriter (:432-456).
  if s.text.len > 0:
    s.textCharTimer += float(dt)
    if s.textCharTimer > float(GreenTeaCharDelayMs):
      if s.textCharsShown >= s.text.len:
        if s.textCharTimer >= float(GreenTeaTextHoldMs):
          s.textCharsShown = 0
          s.textCharTimer = 0.0
          s.spriteTextToDraw = ""
          s.text = ""
          s.phaseTimer = 1
      else:
        inc s.textCharsShown
        s.textCharTimer = 0.0
    s.spriteTextToDraw = s.text
  # (:457-462): the closing fade is the view's job; the logic is done.
  if s.currentPhase == GreenTeaPhaseEnd and s.phaseTimer <= 20:
    s.finished = true
    result.finished = true
