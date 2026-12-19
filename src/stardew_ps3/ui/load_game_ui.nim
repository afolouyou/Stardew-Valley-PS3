## Pure state for the Load Game screen: a paged list of save slots, a cursor,
## and the two-step delete confirmation.
##
## Vanilla reference (1.6.15): LoadGameMenu.cs
## - four saves per page (:214), each slot a quarter of the menu height
##   (:338-363);
## - saves are discovered in the saves folder (:441-526);
## - a save made by a newer game version blinks red and refuses to load
##   (:154-171, :854-859) - the port compares strings only, no version maths;
## - deleting asks first and then removes the save folder (:736-807).
##
## The host fills `slots` from save_store (filesystem lives there), this module
## only decides selection and the requested action. No renderer, no IO.

import std/strutils

type
  SaveSlotInfo* = object
    ## One discovered save. `slot` is the numeric folder id; 0 is the adopted
    ## legacy <installRoot>/save.xml save that has not been migrated yet.
    slot*: int
    path*: string
    farmerName*: string
    farmName*: string
    season*: string
    day*: int
    year*: int
    money*: int64
    gameVersion*: string
    valid*: bool
    ## True when the save's version is newer than this build (read-only row).
    tooNew*: bool

  LoadAction* = enum
    laNone
    laPlay
    laDelete
    laBack

  LoadMenuState* = object
    open*: bool
    slots*: seq[SaveSlotInfo]
    cursor*: int
    page*: int
    ## Two-step delete: Cross on a row arms it, then Yes/No confirms.
    confirmDelete*: bool
    confirmYes*: bool
    notice*: string

const
  LoadItemsPerPage* = 4   ## LoadGameMenu.cs:214 (4 slots per page)
  PortGameVersion* = "1.6.15"

proc isNewerVersion*(candidate, current: string): bool =
  ## True when `candidate` is a later dotted version than `current`. Mirrors
  ## LoadGameMenu's versionComparison < 0 gate (:154-171) without a Version
  ## type: missing/garbled parts compare as 0.
  if candidate.len == 0:
    return false
  let a = candidate.split('.')
  let b = current.split('.')
  for i in 0 ..< max(a.len, b.len):
    let av = if i < a.len: (try: parseInt(a[i]) except ValueError: 0) else: 0
    let bv = if i < b.len: (try: parseInt(b[i]) except ValueError: 0) else: 0
    if av != bv:
      return av > bv
  false

func slotCount*(state: LoadMenuState): int = state.slots.len
func pageCount*(state: LoadMenuState): int =
  max(1, (state.slots.len + LoadItemsPerPage - 1) div LoadItemsPerPage)

proc initLoadMenu*(): LoadMenuState =
  LoadMenuState(open: false, cursor: 0, page: 0, confirmYes: true)

proc clampCursor*(state: var LoadMenuState) =
  if state.slots.len == 0:
    state.cursor = 0
    state.page = 0
    return
  state.cursor = max(0, min(state.slots.high, state.cursor))
  state.page = state.cursor div LoadItemsPerPage

proc openLoadMenu*(state: var LoadMenuState, slots: seq[SaveSlotInfo]) =
  state = initLoadMenu()
  state.open = true
  state.slots = slots
  state.clampCursor()

proc closeLoadMenu*(state: var LoadMenuState) =
  state.open = false
  state.confirmDelete = false
  state.notice = ""


func selected*(state: LoadMenuState): SaveSlotInfo =
  if state.slots.len == 0:
    return SaveSlotInfo()
  state.slots[max(0, min(state.slots.high, state.cursor))]

func pageSlots*(state: LoadMenuState): seq[SaveSlotInfo] =
  ## The rows of the current page in display order.
  let first = state.page * LoadItemsPerPage
  for i in first ..< min(state.slots.len, first + LoadItemsPerPage):
    result.add state.slots[i]

proc moveCursor*(state: var LoadMenuState, delta: int) =
  ## Up/down moves one row and wraps across the whole list (the title's own
  ## navigation wraps too). Ignored while the delete prompt is open.
  if delta == 0 or state.confirmDelete or state.slots.len == 0:
    return
  state.cursor = (state.cursor + delta + state.slots.len) mod state.slots.len
  state.page = state.cursor div LoadItemsPerPage
  state.notice = ""

proc toggleConfirm*(state: var LoadMenuState) =
  if state.confirmDelete:
    state.confirmYes = not state.confirmYes

proc activate*(state: var LoadMenuState): LoadAction =
  ## Cross. Empty list: nothing. Otherwise arm delete on the second press
  ## pattern: Cross on a row starts play; the Delete row is a separate cursor
  ## action handled by requestDelete.
  if not state.open or state.slots.len == 0:
    return laNone
  if state.confirmDelete:
    let yes = state.confirmYes
    state.confirmDelete = false
    if yes:
      return laDelete
    state.notice = "Delete cancelled"
    return laNone
  let slot = state.selected()
  if not slot.valid or slot.tooNew:
    state.notice = if slot.tooNew: "Save made by a newer version"
                  else: "Save is unreadable"
    return laNone
  laPlay

proc requestDelete*(state: var LoadMenuState) =
  ## Square on a row arms the confirmation (LoadGameMenu.cs:765-807).
  if state.slots.len == 0 or state.confirmDelete:
    return
  state.confirmDelete = true
  state.confirmYes = false
  state.notice = ""

proc cancel*(state: var LoadMenuState): LoadAction =
  ## Circle: first closes the delete prompt, then the menu itself.
  if state.confirmDelete:
    state.confirmDelete = false
    return laNone
  state.closeLoadMenu()
  laBack

proc removeSelected*(state: var LoadMenuState) =
  ## After the host deleted the folder: drop the row and keep the cursor on a
  ## neighbour. LoadGameMenu refreshes its list the same way.
  if state.slots.len == 0:
    return
  state.slots.delete(max(0, min(state.slots.high, state.cursor)))
  state.confirmDelete = false
  state.clampCursor()
