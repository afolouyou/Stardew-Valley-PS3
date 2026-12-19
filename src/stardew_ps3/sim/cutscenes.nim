## Cutscene framework facade.
##
## One session owns exactly one scene at a time. The host hook in
## host/session.nim calls startCutscene / tickCutscene / drawCutscene, the same
## way it drives sim/minigames. The pure layer never imports the host, the
## renderer or the PS3 ABI.
##
## Anchors: StardewValley.Minigames/Intro.cs, GrandpaStory.cs, BoatJourney.cs.

import ./rng
import ./cutscenes/[core, intro, grandpa, boat]
export core, intro, grandpa, boat

type
  CutsceneSession* = object
    open*: bool
    kind*: CutsceneKind
    elapsedMs*: int
    message*: string
    rng*: CompatRandom
    season*: int
    screenW*, screenH*: int
    intro*: IntroCutsceneState
    grandpa*: GrandpaCutsceneState
    boat*: BoatJourneyState
    finished*: bool

proc startCutscene*(kind: CutsceneKind; rng: CompatRandom; season = 0;
                    playerMale = true; playerName = "Farmer";
                    farmName = "Stardew Farm";
                    screenW = 480; screenH = 270): CutsceneSession =
  ## Open one scene with a deterministic generator. The caller keeps the
  ## returned session and feeds it the fixed-step delta.
  result = CutsceneSession(open: true, kind: kind, rng: rng,
                           season: season, screenW: screenW,
                           screenH: screenH)
  case kind
  of ckIntro:
    result.intro = initIntroCutscene(result.rng, screenW, screenH)
  of ckGrandpaStory:
    result.grandpa = initGrandpaCutscene(screenW, screenH, 4.0,
                                        playerName, farmName, playerMale)
  of ckBoatJourney:
    result.boat = initBoatJourney(result.rng, season, screenW, screenH)

proc tickCutscene*(s: var CutsceneSession; input: CutsceneInput;
                   deltaMs: int): CutsceneEvents =
  ## Advance the open scene. Returns the cues it requested this step.
  if not s.open or s.finished:
    return
  s.elapsedMs += deltaMs
  case s.kind
  of ckIntro:
    stepIntroCutscene(s.intro, deltaMs, s.rng, input, result)
  of ckGrandpaStory:
    stepGrandpaCutscene(s.grandpa, deltaMs, input, result)
  of ckBoatJourney:
    stepBoatJourney(s.boat, deltaMs, input, s.rng, result)
  s.message = result.message
  if result.finished:
    s.finished = true

proc cutsceneFinished*(s: CutsceneSession): bool =
  s.finished

proc closeCutscene*(s: var CutsceneSession) =
  s.open = false
  s.finished = false
