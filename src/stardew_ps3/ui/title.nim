## Pure state for the port's title screen. No renderer, platform or world
## imports: the host owns the logo, the dimmed world backdrop and the exit
## request, and only asks this module what the D-pad/Cross/Circle mean.
##
## Scope of this phase (no New/Load/Coop yet): Continue resumes the already
## loaded save, Options opens the GameMenu on its Options tab, Quit asks the
## platform to leave. The menu starts closed so the splash can finish before
## the title is shown.
##
## Navigation wraps instead of clamping: three items form a closed loop, so a
## D-pad press at an edge always moves somewhere (no dead ends on a pad), and
## Up from Continue lands on Quit. The same modulo normalisation keeps a stale
## cursor safe if the host ever restores a state by hand.

type
  TitleItem* = enum
    tiContinue = 0
    tiOptions
    tiQuit

  TitleAction* = enum
    taNone
    taContinue
    taOptions
    taQuit

  TitleState* = object
    open*: bool
    cursor*: int

const
  ## Display order. The enum order matches it so `TitleItems[i]` is stable.
  TitleItems* = [tiContinue, tiOptions, tiQuit]
  TitleItemCount* = TitleItems.len
  TitleLabels*: array[TitleItem, string] = ["Continue", "Options", "Quit"]

proc initTitle*(): TitleState =
  ## Closed, cursor on Continue. The host calls openTitle after the splash.
  TitleState(open: false, cursor: 0)

proc normalisedCursor*(cursor: int): int =
  ## Maps any index into [0, TitleItemCount), the single source of bounds
  ## safety for selection and navigation.
  if TitleItemCount <= 0:
    return 0
  ((cursor mod TitleItemCount) + TitleItemCount) mod TitleItemCount

proc openTitle*(state: var TitleState) =
  ## Always starts on Continue, like a freshly built title menu.
  state.open = true
  state.cursor = 0

proc closeTitle*(state: var TitleState) =
  ## Leaves the screen and resets the highlight for the next opening.
  state.open = false
  state.cursor = 0

proc moveTitleCursor*(state: var TitleState, delta: int) =
  ## D-pad up/down. Ignored while the title is closed. Any delta works; the
  ## modulo keeps the cursor inside the list.
  if not state.open:
    return
  state.cursor = normalisedCursor(state.cursor + delta)

proc selectedItem*(state: TitleState): TitleItem =
  ## Item under the highlight. Safe even if `cursor` was set out of range.
  TitleItems[normalisedCursor(state.cursor)]

proc activate*(state: TitleState): TitleAction =
  ## Cross/Start on the highlighted row. Pure: the caller closes the title and
  ## performs the action. A closed title activates nothing.
  if not state.open:
    return taNone
  case selectedItem(state)
  of tiContinue: taContinue
  of tiOptions: taOptions
  of tiQuit: taQuit
