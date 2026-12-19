## Pure state for the port's title screen: four vanilla rows (New, Load,
## Co-op, Exit) plus the entrance animation between splash and menu.
##
## Entrance timeline (vanilla TitleMenu.cs, full duration on purpose; skip
## exists for impatience):
## - white fade 4000 ms (fadeFromWhiteTimer), alpha 255 -> 0;
## - 3500 ms pause before the viewport rises;
## - viewportY moves by -0.05 on the first 60 Hz update and -0.006 more on each
##   following update until -1000 (570 updates = 9500 ms). Logo parallax is
##   -viewportY / 3;
## - logo swipe 1000 ms; the renderer pops the logo +5% at the middle;
## - buttons: 4 pops, one every 200 ms (800 ms total); button i appears when
##   `floor(buttonsDX * 4) >= i + 1`. The whole entrance is 18800 ms;
## - titleReady only after the fourth pop; input is ignored before that.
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
    tpWhiteFade ## fadeFromWhiteTimer 0 -> 4000 ms
    tpRise      ## pause plus the viewport rise
    tpSwipe     ## logo swipe / leaf gusts after the viewport lands
    tpButtons   ## four button pops, 200 ms apart
    tpReady     ## interactive menu

  TitleMode* = enum
    ## Which page of the title stack owns the pad. TitleMenu.subMenu in
    ## vanilla (TitleMenu.cs:192-224) has the same role.
    tmMain
    tmCustomize  ## New Game -> CharacterCustomization
    tmLoad       ## Load Game -> LoadGameMenu

  TitleState* = object
    open*: bool
    cursor*: int
    phase*: TitlePhase
    entranceMs*: int
    mode*: TitleMode

const
  ## Vanilla display order; the enum order matches so `TitleItems[i]` is
  ## stable and `ord` can index the labels.
  TitleItems* = [tiNew, tiLoad, tiCoop, tiExit]
  TitleItemCount* = TitleItems.len
  TitleLabels*: array[TitleItem, string] = ["New", "Load", "Co-op", "Exit"]
  TitleDefaultCursor* = ord(tiLoad) ## snap to Load when a save exists

  ## Vanilla entrance timings.
  TitleWhiteFadeMs* = 4000
  TitlePauseMs* = 3500
  TitleSwipeMs* = 1000
  TitleButtonPopMs* = 200
  TitleButtonCount* = 4
  TitleButtonsMs* = TitleButtonPopMs * TitleButtonCount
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
  TitleRiseStartMs* = TitleWhiteFadeMs + TitlePauseMs
  TitleSwipeStartMs* = TitleRiseStartMs + TitleRiseMs
  TitleButtonsStartMs* = TitleSwipeStartMs + TitleSwipeMs
  TitleEntranceTotalMs* = TitleButtonsStartMs + TitleButtonsMs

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
  if t < TitleWhiteFadeMs:
    return tpWhiteFade
  if t < TitleRiseStartMs + TitleRiseMs:
    return tpRise
  if t < TitleSwipeStartMs + TitleSwipeMs:
    return tpSwipe
  if t < TitleEntranceTotalMs:
    return tpButtons
  tpReady

proc startTitleEntrance*(state: var TitleState) =
  ## Restart the animated entrance. openTitle calls this; the host may call it
  ## to replay the transition.
  state.entranceMs = 0
  state.phase = tpWhiteFade

proc initTitle*(): TitleState =
  ## Closed, highlight on Load, entrance not started.
  TitleState(open: false, cursor: TitleDefaultCursor, phase: tpWhiteFade,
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
  state.mode = tmMain
  state.cursor = TitleDefaultCursor
  state.startTitleEntrance()

proc closeTitle*(state: var TitleState) =
  ## Leaves the screen and resets the highlight/entrance for the next opening.
  state.open = false
  state.mode = tmMain
  state.cursor = TitleDefaultCursor
  state.startTitleEntrance()

proc openTitleMode*(state: var TitleState, mode: TitleMode) =
  ## Enters a submenu (customize/load) without replaying the entrance.
  state.mode = mode

proc titleBackToMain*(state: var TitleState) =
  state.mode = tmMain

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
  ## Input unlocks only after the fourth button pop.
  state.open and state.phase == tpReady

proc entranceWhiteAlpha*(state: TitleState): int =
  ## Vanilla alpha = fadeFromWhiteTimer / 2000 saturating at 1.0
  ## (TitleMenu.cs:1974): fully opaque for the first 2000 ms, then a linear
  ## fall from 255 to 0 over the remaining 2000 ms, and 0 afterwards.
  let t = max(0, state.entranceMs)
  if t >= TitleWhiteFadeMs:
    return 0
  if t <= TitleWhiteFadeMs div 2:
    return 255
  int(round(255.0 * float(TitleWhiteFadeMs - t) /
            float(TitleWhiteFadeMs div 2)))

proc entranceCloudPhaseMs*(state: TitleState): int =
  ## Milliseconds since the entrance started. The view animates the big cloud
  ## at -0.1 px/update and the small one at -0.3 with wrap from this clock.
  max(0, state.entranceMs)

proc entranceViewportY*(state: TitleState): int =
  ## 0 (parked) down to -1000 (landed).
  if state.entranceMs >= TitleSwipeStartMs:
    return int(TitleViewportTarget)
  if state.entranceMs <= TitleRiseStartMs:
    return 0
  let updates = (state.entranceMs - TitleRiseStartMs) * 60 div 1000
  int(viewportYAfter(min(updates, TitleRiseUpdates)))

proc entranceLogoOffsetY*(state: TitleState): float =
  ## Logo parallax: -viewportY / 3, per the vanilla rise.
  -float(state.entranceViewportY()) / 3.0

proc entranceLogoSwipe*(state: TitleState): float =
  ## 0..1 swipe progress. The renderer turns the midpoint into the +5% pop;
  ## there is no alpha animation.
  if state.entranceMs <= TitleSwipeStartMs:
    return 0.0
  if state.entranceMs >= TitleSwipeStartMs + TitleSwipeMs:
    return 1.0
  float(state.entranceMs - TitleSwipeStartMs) / float(TitleSwipeMs)

proc entranceLogoScalePct*(state: TitleState): int =
  ## Convenience for hosts that prefer percent to the raw swipe: 100% at the
  ## ends and 105% at the swipe midpoint.
  if state.entranceMs <= TitleSwipeStartMs or
     state.entranceMs >= TitleSwipeStartMs + TitleSwipeMs:
    return 100
  let p = float(state.entranceMs - TitleSwipeStartMs) / float(TitleSwipeMs)
  int(round(100.0 + 5.0 * sin(PI * p)))

proc entranceButtonsDX*(state: TitleState): float =
  ## 0..1 pop progress over the 800 ms button phase. The view shows button i
  ## when floor(dx*4) >= i+1; buttons pop, they do not slide.
  if state.entranceMs <= TitleButtonsStartMs:
    return 0.0
  if state.entranceMs >= TitleEntranceTotalMs:
    return 1.0
  float(state.entranceMs - TitleButtonsStartMs) / float(TitleButtonsMs)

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
