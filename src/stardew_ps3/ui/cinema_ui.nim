## Pure state for the movie theater panel.
##
## Vanilla spreads this over MovieTheater's lobby, the BoxOffice and
## Concessions shops, and the MovieTheaterScreeningEvent cutscene. The port
## keeps one console panel with the same steps so the host needs one route:
## lobby -> guest -> concessions -> screening -> reactions.
##
## This module never touches the world, the wallet or RSX: the host supplies
## the rows and applies the returned action.

type
  CinemaPage* = enum
    cipLobby
    cipGuest
    cipConcessions
    cipScreening
    cipAfter

  CinemaMenuInput* = object
    up*, down*, left*, right*: bool
    confirm*, back*: bool

  CinemaMenuAction* = enum
    cmaNone
    cmaChanged
    cmaClose
    cmaBuyTicket     ## host charges MovieTicketPrice
    cmaInvite        ## host sets the guest to the cursor row
    cmaBuyConcession ## host buys the concession under the cursor
    cmaWatch         ## host starts the screening with the current guest
    cmaAdvance       ## next scene (or leave the screening)
    cmaCrane         ## host opens the crane game (or reports it)

  CinemaMenuState* = object
    open*: bool
    page*: CinemaPage
    cursor*: int
    scroll*: int
    notice*: string
    noticeTicks*: int

const
  LobbyRows* = 6
  CinemaVisibleRows* = 8

proc openCinemaMenu*(state: var CinemaMenuState) =
  state.open = true
  state.page = cipLobby
  state.cursor = 0
  state.scroll = 0
  state.notice = ""
  state.noticeTicks = 0

proc closeCinemaMenu*(state: var CinemaMenuState) =
  state.open = false

proc rowCount*(page: CinemaPage, guestRows, concessionRows,
               sceneRows, afterRows: int): int =
  case page
  of cipLobby: LobbyRows
  of cipGuest: guestRows
  of cipConcessions: concessionRows
  of cipScreening: sceneRows
  of cipAfter: afterRows

proc clampCursor*(state: var CinemaMenuState, rows: int) =
  if rows <= 0:
    state.cursor = 0
  else:
    state.cursor = max(0, min(state.cursor, rows - 1))
  if state.cursor < state.scroll:
    state.scroll = state.cursor
  elif state.cursor >= state.scroll + CinemaVisibleRows:
    state.scroll = state.cursor - CinemaVisibleRows + 1
  if state.scroll < 0:
    state.scroll = 0

proc tickNotice*(state: var CinemaMenuState) =
  if state.noticeTicks > 0:
    dec state.noticeTicks
    if state.noticeTicks == 0:
      state.notice = ""

proc setNotice*(state: var CinemaMenuState, text: string, ticks = 180) =
  state.notice = text
  state.noticeTicks = ticks

proc handle*(state: var CinemaMenuState, input: CinemaMenuInput,
             guestRows, concessionRows, sceneRows, afterRows: int): CinemaMenuAction =
  ## One tick of the panel. The host calls rowCount/clampCursor whenever the
  ## underlying lists change, then applies the returned action.
  if not state.open:
    return cmaNone
  let rows = rowCount(state.page, guestRows, concessionRows, sceneRows,
                      afterRows)
  var moved = false
  if input.up:
    dec state.cursor
    moved = true
  elif input.down:
    inc state.cursor
    moved = true
  if moved:
    clampCursor(state, rows)
    return cmaChanged
  if input.back:
    case state.page
    of cipLobby:
      state.open = false
      return cmaClose
    of cipGuest, cipConcessions:
      state.page = cipLobby
      state.cursor = 0
      state.scroll = 0
      return cmaChanged
    of cipScreening:
      state.page = cipAfter
      state.cursor = 0
      state.scroll = 0
      return cmaAdvance
    of cipAfter:
      state.open = false
      return cmaClose
  if not input.confirm:
    return cmaNone
  case state.page
  of cipLobby:
    case state.cursor
    of 0: cmaBuyTicket
    of 1:
      state.page = cipGuest
      state.cursor = 0
      state.scroll = 0
      cmaChanged
    of 2:
      state.page = cipConcessions
      state.cursor = 0
      state.scroll = 0
      cmaChanged
    of 3: cmaWatch
    of 4: cmaCrane
    else:
      state.open = false
      cmaClose
  of cipGuest:
    cmaInvite
  of cipConcessions:
    cmaBuyConcession
  of cipScreening:
    inc state.cursor
    if state.cursor >= rows:
      state.page = cipAfter
      state.cursor = 0
      state.scroll = 0
    cmaAdvance
  of cipAfter:
    state.open = false
    cmaClose
