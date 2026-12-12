## Pure state for the port's title screen, matching the vanilla 1.6 menu:
## four rows in order New, Load, Co-op, Exit, plus the entrance animation that
## plays between the splash and the interactive menu.
##
## Vanilla sequence (Catadora B, TitleMenu.cs): splash 5 s, white fade 4 s,
## 3.5 s pause, accelerating pan of viewportY from 0 to -1000 (~9.5 s), 1000 ms
## logo swipe with a +5% pop at the middle, then one button pop every 200 ms
## (Cowboy_gunshot); the whole thing lasts ~23 s. The port keeps the SAME
## sequence but compacts it so a player is not held for that long:
##
## - pause: 350 ms (vanilla 3500);
## - pan: viewportY 0 -> -1000 in 1400 ms with ease-in, matching the vanilla
##   acceleration; the logo offset is -viewportY / 3;
## - swipe: 700 ms with the +5% logo pop at the midpoint (no alpha);
## - buttons: 4 pops, one every 150 ms, drawn while index < buttonsToShow;
## - titleReady: only after the fourth pop unlocks input.
##
## The port has no fade here (the host owns it). Skip (Cross/Start during any
## phase) jumps straight to the ready state, like the vanilla click.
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
    tpRise     ## pause plus the viewport pan
    tpSwipe    ## logo pop after the pan lands
    tpButtons  ## one button pop every TitleButtonPopMs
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

  ## Port timings (vanilla numbers in the module doc).
  TitlePauseMs* = 350
  TitlePanMs* = 1400
  TitleSwipeMs* = 700
  TitleButtonPopMs* = 150
  TitleButtonCount* = 4
  TitleViewportTarget* = -1000.0
  TitleEntranceTotalMs* = TitlePauseMs + TitlePanMs + TitleSwipeMs +
                          TitleButtonPopMs * TitleButtonCount

func panViewportY(elapsedMs: int): float =
  ## Ease-in pan: quadratic progress is the compact equivalent of the vanilla
  ## per-update acceleration (-0.05, then -0.006 more each update). Monotonic,
  ## 0 at the pause end and exactly -1000 when the pan completes.
  if elapsedMs <= TitlePauseMs:
    return 0.0
  let p = min(1.0, float(elapsedMs - TitlePauseMs) / float(TitlePanMs))
  -1000.0 * p * p

func phaseFor(elapsedMs: int): TitlePhase =
  let t = max(0, elapsedMs)
  if t < TitlePauseMs + TitlePanMs:
    return tpRise
  if t < TitlePauseMs + TitlePanMs + TitleSwipeMs:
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
  ## Input unlocks only after the fourth button pop.
  state.open and state.phase == tpReady

proc entranceViewportY*(state: TitleState): int =
  ## 0 (parked) down to -1000 (landed), following the ease-in pan.
  if state.entranceMs >= TitlePauseMs + TitlePanMs:
    return int(TitleViewportTarget)
  int(panViewportY(state.entranceMs))

proc entranceLogoOffsetY*(state: TitleState): float =
  ## Logo parallax: -viewportY / 3, per the vanilla pan.
  -float(state.entranceViewportY()) / 3.0

proc entranceLogoScalePct*(state: TitleState): int =
  ## 100% normally, rising to 105% at the swipe midpoint and back to 100%.
  ## No alpha animation.
  let swipeStart = TitlePauseMs + TitlePanMs
  if state.entranceMs <= swipeStart:
    return 100
  if state.entranceMs >= swipeStart + TitleSwipeMs:
    return 100
  let p = float(state.entranceMs - swipeStart) / float(TitleSwipeMs)
  int(round(100.0 + 5.0 * sin(PI * p)))

proc entranceButtonsToShow*(state: TitleState): int =
  ## 0 during pause/pan/swipe, then 1 every TitleButtonPopMs up to 4.
  let buttonsStart = TitlePauseMs + TitlePanMs + TitleSwipeMs
  if state.entranceMs < buttonsStart:
    return 0
  min(TitleButtonCount,
      (state.entranceMs - buttonsStart) div TitleButtonPopMs)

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
