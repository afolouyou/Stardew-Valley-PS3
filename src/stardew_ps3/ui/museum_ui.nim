## Pure state for the museum panel.
##
## Vanilla has two menus: MuseumMenu for donating/rearranging pieces
## (MuseumMenu.cs:13-50) and the Gunther dialogue plus ItemGrabMenu for
## rewards (LibraryMuseum.cs:352-430). The port keeps both in one console
## panel with three pages so the host needs a single route, like the
## progression panel (ui/quest_log). Geometry and painting live in
## render/museum_view.
##
## This module never touches the world, the save or RSX: the host passes the
## current row counts and applies the returned action.

type
  MuseumPage* = enum
    mpDonate      ## wall pieces + the selected hotbar item
    mpRewards     ## collectable Data/MuseumRewards rewards
    mpCollection  ## artifacts/minerals and whether each was donated

  MuseumMenuInput* = object
    up*, down*, left*, right*: bool
    confirm*, back*: bool
    prevPage*, nextPage*: bool

  MuseumMenuAction* = enum
    mmaNone
    mmaChanged
    mmaClose
    mmaDonate   ## host donates the selected hotbar item
    mmaClaim    ## host grants the reward under the cursor

  MuseumMenuState* = object
    open*: bool
    page*: MuseumPage
    cursor*: int
    scroll*: int
    ## Transient result line (donation accepted, reward collected, ...).
    notice*: string
    noticeTicks*: int

const MuseumVisibleRows* = 8

proc pageCount*(): int = ord(high(MuseumPage)) + 1

proc shiftPage*(page: MuseumPage, delta: int): MuseumPage =
  ## L1/R1 clamp at both ends, like the GameMenu tab strip
  ## (GameMenu.cs:250-264).
  MuseumPage(max(0, min(ord(page) + delta, pageCount() - 1)))

proc openMuseumMenu*(state: var MuseumMenuState, page = mpDonate) =
  state.open = true
  state.page = page
  state.cursor = 0
  state.scroll = 0
  state.notice = ""
  state.noticeTicks = 0

proc closeMuseumMenu*(state: var MuseumMenuState) =
  state.open = false

proc rowCount*(page: MuseumPage, donateRows, rewardRows,
               collectionRows: int): int =
  case page
  of mpDonate: donateRows
  of mpRewards: rewardRows
  of mpCollection: collectionRows

proc clampCursor*(state: var MuseumMenuState, rows: int) =
  if rows <= 0:
    state.cursor = 0
  else:
    state.cursor = max(0, min(state.cursor, rows - 1))
  if state.cursor < state.scroll:
    state.scroll = state.cursor
  elif state.cursor >= state.scroll + MuseumVisibleRows:
    state.scroll = state.cursor - MuseumVisibleRows + 1
  if state.scroll < 0:
    state.scroll = 0

proc handle*(state: var MuseumMenuState, input: MuseumMenuInput,
             donateRows, rewardRows, collectionRows: int): MuseumMenuAction =
  ## One input edge. The host decides what a donation/claim does.
  if not state.open:
    return mmaNone
  if input.back:
    state.closeMuseumMenu()
    return mmaClose
  var changed = false
  if input.prevPage or input.nextPage:
    let delta = if input.nextPage: 1 else: -1
    state.page = shiftPage(state.page, delta)
    state.cursor = 0
    state.scroll = 0
    changed = true
  let rows = rowCount(state.page, donateRows, rewardRows, collectionRows)
  if input.up and state.cursor > 0:
    dec state.cursor
    changed = true
  if input.down and state.cursor + 1 < rows:
    inc state.cursor
    changed = true
  state.clampCursor(rows)
  if input.confirm:
    case state.page
    of mpDonate: return mmaDonate
    of mpRewards:
      if state.cursor < rewardRows: return mmaClaim
    of mpCollection: discard
  if changed:
    return mmaChanged
  mmaNone

proc tickNotice*(state: var MuseumMenuState) =
  if state.noticeTicks > 0:
    dec state.noticeTicks
    if state.noticeTicks == 0:
      state.notice = ""
