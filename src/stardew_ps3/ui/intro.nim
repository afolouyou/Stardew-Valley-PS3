## Pure timeline for the ConcernedApe splash, host-testable and free of any
## renderer or PS3 ABI.
##
## Vanilla runs the logo off `logoFadeTimer`, set to 5000 in the TitleMenu
## constructor (TitleMenu.cs:263) and decremented by the elapsed milliseconds
## each update (TitleMenu.cs:1364-1366). The draw pass paints a full-screen
## white staminaRect first, with `Color.White * (fadeFromWhiteTimer / 2000f)`
## (TitleMenu.cs:1974); `fadeFromWhiteTimer` starts at 4000 (:262) but only
## begins decreasing after the intro (:1384-1391), so that multiplier is 2.0
## and the splash background is opaque white for its whole lifetime.
##
## The logo fades in over the top 500 ms, holds, and fades out over the bottom
## 500 ms: alpha is `logoFadeTimer / 500f` below 500, `1 - (logoFadeTimer -
## 4500) / 500f` above 4500, and 1 in between (TitleMenu.cs:1977, :1981). The
## two frames swap every 100 ms because the x offset is picked with
## `logoFadeTimer / 100 % 2` (:1977, :1981).
##
## Port deviation: the splash ends early on Cross or Start. Vanilla's intro
## only reacts to a pointer click on the skip button (TitleMenu.cs:912-943),
## which has no PS3 pad equivalent; the pad skip is a deliberate addition, not
## a vanilla rule.
##
## Logo poke (TitleMenu.cs:912-945, :1975-2004): a poke during the splash sets
## a 1500 ms surprise and plays Duck or fishSlap (50/50, pitch 0/1200); 2% of
## pokes are the special surprise (moss_cut, green background, plaque/monkey
## swap and the leaf checker, fadeFromWhiteTimer 3000). Repeated pokes while
## surprised subtract 500 ms with a floor of 1 ms, as in vanilla. The title
## white fade lives in ui/title, so only the surprise clock is modelled here.

const
  IntroDurationMs* = 5000   ## logoFadeTimer's starting value (TitleMenu.cs:263).
  IntroSurpriseMs* = 1500   ## logoSurprisedTimer on the first poke.
  IntroSurpriseStepMs* = 500 ## each repeat while surprised subtracts this.
  IntroSpecialChance* = 0.02 ## moss_cut / green special surprise.
  IntroDuckChance* = 0.51   ## Duck below this, fishSlap above (2% special).
  IntroFadeInMs* = 500      ## top 500 ms of logoFadeTimer.
  IntroFadeOutMs* = 500     ## bottom 500 ms of logoFadeTimer.
  IntroFrameSwapMs* = 100   ## `logoFadeTimer / 100 % 2` (TitleMenu.cs:1977).

type
  IntroPoke* = enum
    ipNone
    ipDuck
    ipFishSlap
    ipSpecial

  IntroState* = object
    elapsedMs*: int
    skipped*: bool          ## ended through the port's pad skip
    surprisedMs*: int       ## logoSurprisedTimer, 0 when not surprised
    special*: bool          ## specialSurprised latch for the 2% easter egg
    pokes*: int             ## successful pokes this splash

proc initIntro*(): IntroState =
  IntroState(elapsedMs: 0)

proc introDone*(state: IntroState): bool =
  ## True once the full timeline ran or the player skipped it.
  state.elapsedMs >= IntroDurationMs

proc introStep*(state: var IntroState, deltaMs: int) =
  ## Advance the splash by one frame. Non-positive deltas and steps after the
  ## end are no-ops, and the timer clamps at the timeline length so `introDone`
  ## never misses the terminal state.
  if state.introDone or deltaMs <= 0:
    return
  state.elapsedMs = min(state.elapsedMs + deltaMs, IntroDurationMs)
  if state.surprisedMs > 0:
    state.surprisedMs = max(0, state.surprisedMs - deltaMs)
  if state.introDone:
    # The surprise belongs to the splash; the title screen owns what follows.
    state.surprisedMs = 0

proc introSkip*(state: var IntroState) =
  ## Pad skip: end the splash immediately. The caller still draws the current
  ## frame this tick and switches to the title screen on the next one, so the
  ## cut is one tick, not a stall. Any active surprise is dropped with it.
  state.elapsedMs = IntroDurationMs
  state.skipped = true
  state.surprisedMs = 0
  state.special = false

proc introPoke*(state: var IntroState, roll: float): IntroPoke =
  ## Register a logo poke. Ignored once the splash ended. The first poke sets
  ## the 1500 ms surprise; repeats while surprised subtract 500 ms with the
  ## vanilla floor of 1 ms. `roll` in [0,1) picks the special (2%), Duck
  ## (<0.51) or fishSlap; the special flag latches for the rest of the splash.
  if state.introDone:
    return ipNone
  inc state.pokes
  if state.surprisedMs > 0:
    state.surprisedMs = max(1, state.surprisedMs - IntroSurpriseStepMs)
  else:
    state.surprisedMs = IntroSurpriseMs
  if roll < IntroSpecialChance:
    state.special = true
    return ipSpecial
  if roll < IntroDuckChance:
    ipDuck
  else:
    ipFishSlap

proc introSurprised*(state: IntroState): bool =
  ## True while the surprise pose is active.
  state.surprisedMs > 0

proc introSpecial*(state: IntroState): bool =
  ## True when the 2% special surprise is latched (only during the splash).
  state.special and not state.introDone

proc introSurprisedFrame*(state: IntroState): int =
  ## Monkey face selector for the normal surprise: 0 above 800 ms, 1 below
  ## 400 ms, holding 0 between the thresholds (vanilla swaps the faces there).
  if state.surprisedMs > 800:
    0
  elif state.surprisedMs < 400:
    1
  else:
    0

proc introRemainingMs*(state: IntroState): int =
  ## Milliseconds left on `logoFadeTimer`, never negative.
  max(0, IntroDurationMs - state.elapsedMs)

proc introLogoAlpha*(state: IntroState): float =
  ## Logo opacity in 0..1 using the vanilla branches on the remaining timer
  ## (TitleMenu.cs:1977). At the first sampled frame the remaining time is the
  ## full 5000, so the logo starts fully transparent over the white background.
  let remaining = state.introRemainingMs
  if remaining <= 0:
    0.0
  elif remaining < IntroFadeOutMs:
    float(remaining) / float(IntroFadeOutMs)
  elif remaining > IntroDurationMs - IntroFadeInMs:
    1.0 - float(remaining - (IntroDurationMs - IntroFadeInMs)) /
      float(IntroFadeInMs)
  else:
    1.0

proc introFrameVariant*(state: IntroState): int =
  ## Alternating frame selector, `(logoFadeTimer / 100) % 2`. Variant 0 picks
  ## the even atlas cells (monkey x 85, plaque x 282); variant 1 the odd cells
  ## (monkey x 0, plaque x 171). The first millisecond already flips to
  ## variant 1 because the timer counts down from 5000, exactly like vanilla's
  ## integer division.
  (state.introRemainingMs div IntroFrameSwapMs) mod 2
