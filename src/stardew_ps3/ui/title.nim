## Pure state for the port's title screen, matching the vanilla 1.6 menu:
## four rows in order New, Load, Co-op, Exit. No renderer, platform or world
## imports: the host owns the logo, the dimmed world backdrop and the exit
## request, and only asks this module what the D-pad/Cross/Circle mean.
##
## The cursor starts on Load because the port only reaches the title with a
## save already loaded; vanilla snaps to Load in that case. Navigation wraps:
## four rows form a closed loop, so Up on New reaches Exit and Down on Exit
## returns to New, and a pad press never dead-ends.
##
## Scope: the four rows are state only. The host decides what New/Load/Co-op
## do when they are wired; Exit maps to sdv_exit_requested.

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

  TitleState* = object
    open*: bool
    cursor*: int

const
  ## Vanilla display order; the enum order matches so `TitleItems[i]` is
  ## stable and `ord` can index the labels.
  TitleItems* = [tiNew, tiLoad, tiCoop, tiExit]
  TitleItemCount* = TitleItems.len
  TitleLabels*: array[TitleItem, string] = ["New", "Load", "Co-op", "Exit"]
  TitleDefaultCursor* = ord(tiLoad) ## snap to Load when a save exists

proc initTitle*(): TitleState =
  ## Closed, highlight on Load. The host calls openTitle after the splash.
  TitleState(open: false, cursor: TitleDefaultCursor)

proc normalisedCursor*(cursor: int): int =
  ## Single source of bounds safety. Out-of-range values wrap into the list,
  ## matching the closed-loop navigation.
  if TitleItemCount <= 0:
    return 0
  ((cursor mod TitleItemCount) + TitleItemCount) mod TitleItemCount

proc openTitle*(state: var TitleState) =
  ## Always starts on Load, like a freshly built title menu with a save.
  state.open = true
  state.cursor = TitleDefaultCursor

proc closeTitle*(state: var TitleState) =
  ## Leaves the screen and resets the highlight for the next opening.
  state.open = false
  state.cursor = TitleDefaultCursor

proc moveTitleCursor*(state: var TitleState, delta: int) =
  ## D-pad up/down. Ignored while closed. Wraps at the ends; any delta works.
  if not state.open:
    return
  state.cursor = normalisedCursor(state.cursor + delta)

proc selectedItem*(state: TitleState): TitleItem =
  ## Row under the highlight. Safe even if `cursor` was set out of range.
  TitleItems[normalisedCursor(state.cursor)]

proc activate*(state: TitleState): TitleAction =
  ## Cross/Start on the highlighted row. Pure: the caller closes the title and
  ## performs the action. A closed title activates nothing.
  if not state.open:
    return taNone
  case selectedItem(state)
  of tiNew: taNew
  of tiLoad: taLoad
  of tiCoop: taCoop
  of tiExit: taExit
