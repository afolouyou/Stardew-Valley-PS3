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

const
  IntroDurationMs* = 5000   ## logoFadeTimer's starting value (TitleMenu.cs:263).
  IntroFadeInMs* = 500      ## top 500 ms of logoFadeTimer.
  IntroFadeOutMs* = 500     ## bottom 500 ms of logoFadeTimer.
  IntroFrameSwapMs* = 100   ## `logoFadeTimer / 100 % 2` (TitleMenu.cs:1977).

type
  IntroState* = object
    elapsedMs*: int
    skipped*: bool          ## ended through the port's pad skip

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

proc introSkip*(state: var IntroState) =
  ## Pad skip: end the splash immediately. The caller still draws the current
  ## frame this tick and switches to the title screen on the next one, so the
  ## cut is one tick, not a stall.
  state.elapsedMs = IntroDurationMs
  state.skipped = true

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
