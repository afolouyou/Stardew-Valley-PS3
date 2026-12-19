## Pure state for the quest journal / Community Center panel.
##
## Vanilla splits these screens: QuestLog (QuestLog.cs:13-27) lists the
## journal, JunimoNoteMenu (JunimoNoteMenu.cs) handles bundles and JojaCDMenu
## (JojaCDMenu.cs) the Joja route. The port keeps one small console panel with
## three pages so the host needs a single route; geometry and painting live in
## render/quest_view.nim.
##
## The state machine never touches the world, the save or RSX: the host passes
## the current row counts and applies the returned action.

type
  QuestLogPage* = enum
    qlpQuests
    qlpCommunity
    qlpJoja
    ## Wave 6 progression: the Special Orders board, the TV listings and the
    ## Achievements list share the same panel so the console keeps one route
    ## (Square) and one painter (render/quest_view).
    qlpSpecialOrders
    qlpTv
    qlpAchievements

  QuestLogInput* = object
    up*, down*, left*, right*: bool
    confirm*, back*: bool
    prevPage*, nextPage*: bool

  QuestLogAction* = enum
    qlaNone
    qlaChanged
    qlaClose
    qlaConfirm   ## host decides what Cross means on the current page

  QuestLogState* = object
    open*: bool
    page*: QuestLogPage
    cursor*: int
    scroll*: int
    ## Community Center area opened from a Junimo note, or -1 for every area.
    ## The host filters the bundle rows with it.
    areaFilter*: int
    ## Transient line (deposit result, Joja purchase, ...). Runtime only.
    notice*: string
    noticeTicks*: int

const
  QuestLogVisibleRows* = 8

proc pageCount*(): int = ord(high(QuestLogPage)) + 1

proc shiftPage*(page: QuestLogPage, delta: int): QuestLogPage =
  ## L1/R1 clamp at both ends, like the GameMenu tab strip
  ## (GameMenu.cs:250-264).
  QuestLogPage(max(0, min(ord(page) + delta, pageCount() - 1)))

proc openQuestLog*(state: var QuestLogState, page = qlpQuests,
                   areaFilter = -1) =
  state.open = true
  state.page = page
  state.areaFilter = areaFilter
  state.cursor = 0
  state.scroll = 0
  state.notice = ""
  state.noticeTicks = 0

proc closeQuestLog*(state: var QuestLogState) =
  state.open = false

proc rowCount*(state: QuestLogState, quests, bundles, joja: int,
               specialOrders = 0, tv = 0, achievements = 0): int =
  case state.page
  of qlpQuests: quests
  of qlpCommunity: bundles
  of qlpJoja: joja
  of qlpSpecialOrders: specialOrders
  of qlpTv: tv
  of qlpAchievements: achievements

proc clampCursor*(state: var QuestLogState, rows: int) =
  if rows <= 0:
    state.cursor = 0
    state.scroll = 0
    return
  state.cursor = max(0, min(state.cursor, rows - 1))
  if state.cursor < state.scroll:
    state.scroll = state.cursor
  elif state.cursor >= state.scroll + QuestLogVisibleRows:
    state.scroll = state.cursor - QuestLogVisibleRows + 1

proc handle*(state: var QuestLogState, input: QuestLogInput,
             quests, bundles, joja: int,
             specialOrders = 0, tv = 0, achievements = 0): QuestLogAction =
  ## One tick of panel input. Returns qlaConfirm on Cross so the host can act
  ## on the selected row without the UI knowing about money or bundles.
  if not state.open:
    return qlaNone
  if state.noticeTicks > 0:
    dec state.noticeTicks
    if state.noticeTicks <= 0:
      state.notice = ""
  if input.back:
    state.closeQuestLog()
    return qlaClose
  if input.prevPage or input.nextPage:
    let delta = if input.nextPage: 1 else: -1
    let target = state.page.shiftPage(delta)
    if target != state.page:
      state.page = target
      state.cursor = 0
      state.scroll = 0
      # Leaving Community Center drops the note filter; the Joja page never
      # uses it.
      state.areaFilter = -1
      return qlaChanged
    return qlaNone
  let rows = state.rowCount(quests, bundles, joja, specialOrders, tv,
                            achievements)
  var moved = false
  if input.up:
    dec state.cursor
    moved = true
  elif input.down:
    inc state.cursor
    moved = true
  elif input.left:
    dec state.cursor
    moved = true
  elif input.right:
    inc state.cursor
    moved = true
  if moved:
    state.clampCursor(rows)
    return qlaChanged
  if input.confirm and rows > 0:
    return qlaConfirm
  qlaNone
