## Pure state for the port's title screen, matching the vanilla 1.6 menu:
## four rows in order New, Load, Co-op, Exit, plus the animated entrance that
## plays between the splash and the interactive menu.
##
## Entrance timeline (TitleMenu.cs):
## - 3500 ms pause before the viewport starts to rise;
## - the viewport then moves by -0.05 px on its first update and -0.006 px more
##   on every following update until it reaches -1000 (60 updates/s);
## - at -1000 the logo swipe runs for 1000 ms;
## - the buttons then slide in for 200 ms, after which the menu is ready.
##
## All of this is derived from an accumulated millisecond count, so it is
## deterministic and testable without a frame loop. The host calls
## openTitle()/startTitleEntrance(), feeds elapsed milliseconds and reads the
## viewport/logo/button queries. Input only works once titleReady() is true.
##
## The cursor starts on Load because the port only reaches the title with a
## save already loaded; vanilla snaps to Load in that case. Navigation wraps:
## four rows form a closed loop, so a pad press never dead-ends.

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
    tpRise     ## includes the initial pause and the viewport climb
    tpSwipe    ## logo swipe / leaf gusts after the viewport lands
    tpButtons  ## buttons sliding in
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

  ## Entrance timings from TitleMenu.cs.
  TitlePauseMs* = 3500
  TitleSwipeMs* = 1000
  TitleButtonsMs* = 200
  TitleViewportTarget* = -1000.0
  TitleFirstViewportDy* = -0.05
  TitleViewportDyStep* = -0.006

func titleRiseUpdates(): int =
  ## Number of 60 Hz updates needed by the vanilla -0.05/-0.006 recurrence to
  ## reach -1000. Evaluated at compile time; 570 updates.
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
  ## Closed-form query used by the renderer: replay the vanilla recurrence up
  ## to `updates` and clamp at the target. Never allocates.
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
  if t < TitlePauseMs + TitleRiseMs: tpRise
  elif t < TitlePauseMs + TitleRiseMs + TitleSwipeMs: tpSwipe
  elif t < TitleEntranceTotalMs: tpButtons
  else: tpReady

proc startTitleEntrance*(state: var TitleState) =
  ## Restart the animated entrance. openTitle calls this; the host may also
  ## call it to replay the transition.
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

proc titleReady*(state: TitleState): bool =
  ## Input unlocks only after the buttons have finished sliding in.
  state.open and state.phase == tpReady

proc entranceViewportY*(state: TitleState): int =
  ## 0 (parked) down to -1000 (landed). Zero during the initial pause, then
  ## one vanilla update every ~16.7 ms.
  if state.phase != tpRise or state.entranceMs <= TitlePauseMs:
    return if state.phase == tpRise: 0 else: int(TitleViewportTarget)
  let updates = (state.entranceMs - TitlePauseMs) * 60 div 1000
  int(viewportYAfter(min(updates, TitleRiseUpdates)))

proc entranceLogoSwipe*(state: TitleState): float =
  ## 0..1 progress of the logo swipe (and leaf gusts). 1 once it has finished.
  if state.entranceMs < TitlePauseMs + TitleRiseMs:
    return 0.0
  if state.entranceMs >= TitlePauseMs + TitleRiseMs + TitleSwipeMs:
    return 1.0
  float(state.entranceMs - (TitlePauseMs + TitleRiseMs)) / float(TitleSwipeMs)

proc entranceButtonsDX*(state: TitleState): float =
  ## 0..1 slide of the button column. Stays 0 until the swipe completes and is
  ## 1 when the menu is ready.
  if state.entranceMs < TitlePauseMs + TitleRiseMs + TitleSwipeMs:
    return 0.0
  if state.entranceMs >= TitleEntranceTotalMs:
    return 1.0
  float(state.entranceMs -
        (TitlePauseMs + TitleRiseMs + TitleSwipeMs)) / float(TitleButtonsMs)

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
