## Pure state for the port's title screen: four vanilla rows (New, Load,
## Co-op, Exit) plus the entrance animation between splash and menu.
##
## Entrance timeline (Catadora B, TitleMenu.cs). The port keeps the vanilla
## durations: the skip exists so an impatient player is not held for ~14 s.
##
## - 3500 ms pause before the viewport rises;
## - viewportY moves by -0.05 on the first 60 Hz update and -0.006 more on each
##   following update until -1000 (570 updates = 9500 ms). The logo parallax is
##   -viewportY / 3;
## - logo swipe 1000 ms; the renderer pops the logo +5% at the middle, no alpha;
## - buttons: TitleButtonsMs = 200 ms gives the 0..1 slide; button i appears
##   when `buttonsDX * 4 >= i + 1` (pop, not a slide). The whole entrance is
##   14200 ms;
## - titleReady only after the buttons finish; input is ignored before that.
##
## Skip (Cross/Start during any phase) jumps straight to the finished entrance,
## like the vanilla click.
##
## The cursor starts on Load because the port only reaches the title with a
## save already loaded; vanilla snaps to Load in that case. Navigation wraps:
## four rows form a closed loop, so a pad press never dead-ends.

import std/math

type
  TitleItem* = enum
    tiNew = 0
    tiLoad
    tiCoop
    tiExit

  TitleAction* = enum
    taNone
    taNew
    taLoad
    taCoop
    taExit

  TitlePhase* = enum
    tpRise     ## pause plus the viewport rise
    tpSwipe    ## logo swipe / leaf gusts after the viewport lands
    tpButtons  ## buttons appearing one by one
    tpReady    ## interactive menu

  TitleState* = object
    open*: bool
    cursor*: int
    phase*: TitlePhase
    entranceMs*: int

const
  ## Vanilla display order; the enum order matches so `TitleItems[i]` is
  ## stable and `ord` can index the labels.
  TitleItems* = [tiNew, tiLoad, tiCoop, tiExit]
  TitleItemCount* = TitleItems.len
  TitleLabels*: array[TitleItem, string] = ["New", "Load", "Co-op", "Exit"]
  TitleDefaultCursor* = ord(tiLoad) ## snap to Load when a save exists

  ## Vanilla entrance timings.
  TitlePauseMs* = 3500
  TitleSwipeMs* = 1000
  TitleButtonsMs* = 200
  TitleButtonCount* = 4
  TitleViewportTarget* = -1000.0
  TitleFirstViewportDy* = -0.05
  TitleViewportDyStep* = -0.006

func titleRiseUpdates(): int =
  ## 60 Hz updates needed by the vanilla -0.05/-0.006 recurrence to reach
  ## -1000; evaluated at compile time (570).
  var y = 0.0
  var dy = 0.0
  while y > TitleViewportTarget:
    dy = if dy == 0.0: TitleFirstViewportDy
         else: dy + TitleViewportDyStep
    y += dy
    inc result

const
  TitleRiseUpdates* = titleRiseUpdates()
  TitleRiseMs* = TitleRiseUpdates * 1000 div 60
  TitleEntranceTotalMs* = TitlePauseMs + TitleRiseMs + TitleSwipeMs +
                          TitleButtonsMs

func viewportYAfter(updates: int): float =
  ## Replays the vanilla per-update recurrence up to `updates`, clamped at the
  ## target. Never allocates.
  var y = 0.0
  var dy = 0.0
  var i = 0
  while i < updates and y > TitleViewportTarget:
    dy = if dy == 0.0: TitleFirstViewportDy
         else: dy + TitleViewportDyStep
    y += dy
    inc i
  if y < TitleViewportTarget: TitleViewportTarget else: y

func phaseFor(elapsedMs: int): TitlePhase =
  let t = max(0, elapsedMs)
  if t < TitlePauseMs + TitleRiseMs:
    return tpRise
  if t < TitlePauseMs + TitleRiseMs + TitleSwipeMs:
    return tpSwipe
  if t < TitleEntranceTotalMs:
    return tpButtons
  tpReady

proc startTitleEntrance*(state: var TitleState) =
  ## Restart the animated entrance. openTitle calls this; the host may call it
  ## to replay the transition.
  state.entranceMs = 0
  state.phase = tpRise

proc initTitle*(): TitleState =
  ## Closed, highlight on Load, entrance not started.
  TitleState(open: false, cursor: TitleDefaultCursor, phase: tpRise,
             entranceMs: 0)

proc normalisedCursor*(cursor: int): int =
  ## Single source of bounds safety. Out-of-range values wrap into the list,
  ## matching the closed-loop navigation.
  if TitleItemCount <= 0:
    return 0
  ((cursor mod TitleItemCount) + TitleItemCount) mod TitleItemCount

proc openTitle*(state: var TitleState) =
  ## Starts the entrance and highlights Load, like a freshly built title menu.
  state.open = true
  state.cursor = TitleDefaultCursor
  state.startTitleEntrance()

proc closeTitle*(state: var TitleState) =
  ## Leaves the screen and resets the highlight/entrance for the next opening.
  state.open = false
  state.cursor = TitleDefaultCursor
  state.startTitleEntrance()

proc stepTitleEntrance*(state: var TitleState, elapsedMs: int) =
  ## Advances the entrance clock. Chunks are additive and clamp at the total,
  ## so late frames cannot push the phase backwards or overflow.
  if not state.open or elapsedMs <= 0:
    return
  state.entranceMs = min(state.entranceMs + elapsedMs, TitleEntranceTotalMs)
  state.phase = phaseFor(state.entranceMs)

proc skipTitleEntrance*(state: var TitleState) =
  ## Cross/Start during any phase: jump to the finished entrance, like the
  ## vanilla click. Ignored while the title is closed.
  if not state.open:
    return
  state.entranceMs = TitleEntranceTotalMs
  state.phase = tpReady

proc titleReady*(state: TitleState): bool =
  ## Input unlocks only after the buttons have appeared.
  state.open and state.phase == tpReady

proc entranceViewportY*(state: TitleState): int =
  ## 0 (parked) down to -1000 (landed).
  if state.entranceMs >= TitlePauseMs + TitleRiseMs:
    return int(TitleViewportTarget)
  if state.entranceMs <= TitlePauseMs:
    return 0
  let updates = (state.entranceMs - TitlePauseMs) * 60 div 1000
  int(viewportYAfter(min(updates, TitleRiseUpdates)))

proc entranceLogoOffsetY*(state: TitleState): float =
  ## Logo parallax: -viewportY / 3, per the vanilla rise.
  -float(state.entranceViewportY()) / 3.0

proc entranceLogoSwipe*(state: TitleState): float =
  ## 0..1 swipe progress. The renderer turns the midpoint into the +5% pop;
  ## there is no alpha animation.
  let swipeStart = TitlePauseMs + TitleRiseMs
  if state.entranceMs <= swipeStart:
    return 0.0
  if state.entranceMs >= swipeStart + TitleSwipeMs:
    return 1.0
  float(state.entranceMs - swipeStart) / float(TitleSwipeMs)

proc entranceLogoScalePct*(state: TitleState): int =
  ## Convenience for hosts that prefer percent to the raw swipe: 100% at the
  ## ends and 105% at the swipe midpoint.
  let swipeStart = TitlePauseMs + TitleRiseMs
  if state.entranceMs <= swipeStart or
     state.entranceMs >= swipeStart + TitleSwipeMs:
    return 100
  let p = float(state.entranceMs - swipeStart) / float(TitleSwipeMs)
  # sin(pi*p) peaks at 1 in the middle; keep it integer-free here.
  int(round(100.0 + 5.0 * sin(PI * p)))

proc entranceButtonsDX*(state: TitleState): float =
  ## 0..1 pop progress. Button i is visible when dx*4 >= i+1; the buttons pop,
  ## they do not slide horizontally.
  let buttonsStart = TitlePauseMs + TitleRiseMs + TitleSwipeMs
  if state.entranceMs <= buttonsStart:
    return 0.0
  if state.entranceMs >= TitleEntranceTotalMs:
    return 1.0
  float(state.entranceMs - buttonsStart) / float(TitleButtonsMs)

proc moveTitleCursor*(state: var TitleState, delta: int) =
  ## D-pad up/down. Ignored while closed or until the entrance is ready.
  ## Wraps at the ends; any delta works.
  if not state.titleReady():
    return
  state.cursor = normalisedCursor(state.cursor + delta)

proc selectedItem*(state: TitleState): TitleItem =
  ## Row under the highlight. Safe even if `cursor` was set out of range.
  TitleItems[normalisedCursor(state.cursor)]

proc activate*(state: TitleState): TitleAction =
  ## Cross/Start on the highlighted row. Pure: the caller closes the title and
  ## performs the action. Nothing activates before the entrance is ready.
  if not state.titleReady():
    return taNone
  case selectedItem(state)
  of tiNew: taNew
  of tiLoad: taLoad
  of tiCoop: taCoop
  of tiExit: taExit
