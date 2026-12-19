## The fishing contest at the Stardew Valley Fair, ported from
## StardewValley.Minigames/FishingGame.cs.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   FishingGame.cs:41-67     constructor: 100 s timer, results at -1
##   FishingGame.cs:74-165    tick: start whistle, result milestones, timeout
##   FishingGame.cs:167-181   gameDoneAfterFade: results clock starts at 11100
##   FishingGame.cs:303-340   cast/hook/skip input
##   FishingGame.cs:342-415   draw: score, fish, perfection and token lines
##   Event.cs:13137-13156     perfectFishing / caughtFish hooks (+= size + 5)
##
## Vanilla runs this contest on a temporary map with the normal bamboo rod,
## so the actual catch is the ordinary BobberBar minigame. The port reuses the
## pure BobberBar from sim/fishing.nim (initBobberBar/updateBobberBar, which
## already mirror BobberBar.cs) instead of reimplementing it, and keeps the
## Fair-specific wrapper faithful: the 100000 ms contest clock, the 11100 ms
## results sequence and its four milestones, perfection bonuses, the doubled
## all-perfect bonus and the (score + 5) / 10 * 6 * 2 star-token formula.
##
## Documented simplification: the temporary map, walking and rod animation
## are not simulated. CROSS casts, waits for a bite and then holds the bobber
## bar; the chosen fish comes from the port's MvpFish table with the same
## BobberBar parameters the normal fishing flow uses.
##
## Leaf module: imports std only, ../rng, ../fishing (pure) and ./core.

import ../rng
import ../fishing
import ./core

const
  FairFishingStartMs* = 1000       ## FishingGame.cs:19 timerToStart
  FairFishingContestMs* = 100000   ## :63 gameEndTimer
  FairFishingResultsMs* = 11100    ## :169 showResultsTimer
  FairFishingFadeMs* = 1000       ## :150 gameEndTimer after gameDone

type
  FairFishingPhase* = enum
    ffpWaiting       ## before the opening whistle (:82-90)
    ffpReady         ## can cast
    ffpBite          ## cast out, waiting for a bite
    ffpMinigame      ## BobberBar owns the input
    ffpResults       ## the 11100 ms result sequence
    ffpDone

  FairFishingGame* = object
    ## Field names follow FishingGame.cs.
    rng*: CompatRandom
    phase*: FairFishingPhase
    timerToStart*: int
    gameEndTimer*: int
    showResultsTimer*: int
    gameDone*: bool
    finished*: bool
    score*: int
    fishCaught*: int
    starTokensWon*: int
    perfections*: int
    perfectionBonus*: int
    bar*: BobberBar
    fish*: FishEntry
    biteTimer*: int
    castCount*: int
    message*: string

proc initFairFishing*(rng: CompatRandom): FairFishingGame =
  ## FishingGame constructor (:41-67): the contest clock starts at once.
  result.rng = rng
  result.phase = ffpWaiting
  result.timerToStart = FairFishingStartMs
  result.gameEndTimer = FairFishingContestMs
  result.showResultsTimer = -1

proc recordFairCatch*(g: var FairFishingGame; perfect: bool;
                      ev: var MinigameEvents) =
  ## Event.caughtFish / perfectFishing (:13137-13156) for one landed fish.
  ## The BobberBar always knows the fish size, so the `size <= 0` branch
  ## (score += 1, no fishCaught) cannot happen here.
  g.score += g.bar.fishSize + 5
  inc g.fishCaught
  if perfect:
    inc g.perfections
  ev.play "reward"

proc tickFairResults(g: var FairFishingGame; input: MinigameInput;
                     dtMs: int; ev: var MinigameEvents) =
  ## The results countdown (:91-140) and its skip input (:311-331).
  if input.confirm:
    if g.showResultsTimer > 11000:
      g.showResultsTimer = 11001
    elif g.showResultsTimer > 9000:
      g.showResultsTimer = 9001
    elif g.showResultsTimer > 7000:
      g.showResultsTimer = 7001
    elif g.showResultsTimer > 5000:
      g.showResultsTimer = 5001
    elif g.showResultsTimer < 5000 and g.showResultsTimer > 1000:
      g.showResultsTimer = 1500
      ev.play "smallSelect"
  let before = g.showResultsTimer
  g.showResultsTimer -= dtMs
  if before > 11000 and g.showResultsTimer <= 11000:
    ev.play "smallSelect"
  if before > 9000 and g.showResultsTimer <= 9000:
    ev.play "smallSelect"
  if before > 7000 and g.showResultsTimer <= 7000:
    if g.perfections > 0:
      g.score += g.perfections * 10
      g.perfectionBonus = g.perfections * 10
      if g.fishCaught >= 3 and g.perfections >= 3:
        g.perfectionBonus += g.score
        g.score *= 2
      ev.play "newArtifact"
    else:
      ev.play "smallSelect"
  if before > 5000 and g.showResultsTimer <= 5000:
    if g.score >= 10:
      ev.play "reward"
      g.starTokensWon = (g.score + 5) div 10 * 6
      g.starTokensWon *= 2
      ev.tokensDelta += g.starTokensWon
    else:
      ev.play "fishEscape"
  if g.showResultsTimer <= 0:
    g.finished = true
    g.phase = ffpDone
    ev.finished = true

proc tickFairFishing*(g: var FairFishingGame; input: MinigameInput;
                      dtMs: int; ev: var MinigameEvents) =
  ## One update of FishingGame.tick plus the cast input.
  if g.finished:
    return
  if g.timerToStart > 0:
    g.timerToStart -= dtMs
    if g.timerToStart <= 0:
      ev.play "whistle"
      g.phase = ffpReady
    return
  if g.showResultsTimer >= 0:
    tickFairResults(g, input, dtMs, ev)
    return
  if not g.gameDone:
    g.gameEndTimer -= dtMs
    if g.gameEndTimer <= 0 and g.phase != ffpMinigame:
      ## :143-152: stop the rod, whistle, then a 1 s fade.
      g.gameDone = true
      g.gameEndTimer = FairFishingFadeMs
      ev.play "whistle"
  elif g.gameEndTimer > 0:
    g.gameEndTimer -= dtMs
    if g.gameEndTimer <= 0:
      ## gameDoneAfterFade (:167-181).
      g.showResultsTimer = FairFishingResultsMs
      g.phase = ffpResults
      return
  if g.gameDone:
    return
  case g.phase
  of ffpReady:
    if input.confirm:
      g.phase = ffpBite
      g.biteTimer = int(calculateTimeUntilFishingBite(
        g.rng, BiteParams(fishingLevel: 0, isFirstCast: g.castCount == 0)))
      inc g.castCount
      ev.play "cast"
  of ffpBite:
    g.biteTimer -= dtMs
    if g.biteTimer <= 0:
      let index = int(g.rng.nextInt(0, int32(MvpFish.len)))
      g.fish = MvpFish[index]
      g.bar = initBobberBar(
        difficulty = float64(g.fish.difficulty),
        behavior = g.fish.behavior,
        fishingLevel = 0,
        hasCaughtFish = true,
        fishSizeFraction = g.rng.nextDouble(),
        minFishSize = g.fish.minSize,
        maxFishSize = g.fish.maxSize)
      g.phase = ffpMinigame
      ev.play "FishHit"
    elif input.confirm:
      ## Re-cast: vanilla clicks the rod again while it is in the air.
      g.phase = ffpReady
  of ffpMinigame:
    updateBobberBar(g.bar, g.rng, input.confirmHeld, float64(dtMs))
    if g.bar.finished:
      if g.bar.won:
        g.recordFairCatch(g.bar.perfect, ev)
        g.message = "Caught a " & g.fish.name & " (" & $g.bar.fishSize & ")"
      else:
        g.message = "The fish got away..."
        ev.play "fishEscape"
      g.phase = ffpReady
  of ffpWaiting, ffpResults, ffpDone:
    discard
