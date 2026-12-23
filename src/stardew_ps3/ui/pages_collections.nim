## Collections page (StardewValley.Menus/CollectionsPage.cs).
##
## Vanilla keeps one tab per collection (shipped, fish, minerals, artifacts,
## cooking, crafting, achievements, letters) and pages through the entries
## (CollectionsPage.cs tab list, :104-160). The port fills the tabs whose data
## the save actually carries and leaves the others empty with an explicit note
## in the renderer.
##
## Cross toggles a "missing only" filter so a nearly complete collection can
## be checked without scrolling past every caught fish.

import ./[pages_common, perfection_ui]

const
  ## Entries that fit under the tab strip and the progress line in the 470 px
  ## page body: (470 - 84 header - 52 footer) div 48 pitch = 6. The renderer and
  ## the input handler must share it, or the focused row scrolls off-screen.
  CollectionsVisibleRows* = 6

type
  CollectionsPageState* = object
    nav*: PageNav
    tab*: CollectionTab
    missingOnly*: bool
    ## Square opens the read-only perfection tracker over the collection tabs
    ## (Qi's walnut-room tracker and Grandpa's candles on one page). It keeps
    ## the tab state untouched so Square returns exactly where the player was.
    showPerfection*: bool
    ## Focused requirement row inside the tracker. Up/Down walk it and
    ## Left/Right hop by one column; the renderer highlights and scrolls it.
    perfectionCursor*: int

proc entriesFor*(state: CollectionsPageState,
                 data: MenuData): seq[CollectionEntry] =
  ## The current tab's entries, optionally filtered to the ones not yet got.
  let all = entriesFor(data.collections, state.tab)
  if not state.missingOnly:
    return all
  for entry in all:
    if not entry.got:
      result.add entry

proc currentEntries*(state: CollectionsPageState,
                     data: MenuData): seq[CollectionEntry] =
  state.entriesFor(data)

proc tabProgress*(data: MenuData,
                  tab: CollectionTab): tuple[got, total: int] =
  let entries = entriesFor(data.collections, tab)
  (got: gotCount(entries), total: entries.len)

proc totalProgress*(data: MenuData): tuple[got, total: int] =
  for i in 0 ..< collectionTabCount():
    let progress = data.tabProgress(CollectionTab(i))
    result.got += progress.got
    result.total += progress.total

proc handleCollections*(state: var CollectionsPageState, input: GameMenuInput,
                        data: MenuData): bool =
  ## Left/right switch the collection tab (the shoulder-button behaviour in
  ## vanilla), up/down move inside the list and Cross filters missing entries.
  ## Square (secondary) toggles the perfection tracker; while it is open the
  ## list keys are ignored so the tabs cannot change underneath it.
  if input.secondary:
    state.showPerfection = not state.showPerfection
    if state.showPerfection:
      state.perfectionCursor = 0
    return true
  if state.showPerfection:
    # The tracker is a read-only list: Up/Down walk one row, Left/Right hop a
    # whole column (column-major layout from perfection_ui).
    let rowCount = data.perfectionRows.len
    let layout = perfectionLayout(rowCount, PerfectionBodyHeight)
    let before = state.perfectionCursor
    let delta =
      if input.down: 1
      elif input.up: -1
      elif input.right: layout.perColumn
      elif input.left: -layout.perColumn
      else: 0
    state.perfectionCursor = clampPerfectionCursor(before + delta, rowCount)
    return state.perfectionCursor != before
  
  if input.left or input.right:
    let delta = (if input.right: 1 else: 0) - (if input.left: 1 else: 0)
    let count = collectionTabCount()
    let next = ((ord(state.tab) + delta) mod count + count) mod count
    if next != ord(state.tab):
      state.tab = CollectionTab(next)
      state.nav = PageNav()
      return true
    return false
  if input.confirm:
    state.missingOnly = not state.missingOnly
    state.nav = PageNav()
    return true
  if input.up or input.down:
    let before = state.nav.cursor
    state.nav.moveCursor(state.currentEntries(data).len,
                         (if input.down: 1 else: -1),
                         CollectionsVisibleRows)
    return state.nav.cursor != before
  false

proc focusedEntry*(state: CollectionsPageState,
                   data: MenuData): CollectionEntry =
  let entries = state.currentEntries(data)
  if entries.len == 0:
    return CollectionEntry()
  entries[max(0, min(state.nav.cursor, entries.len - 1))]
