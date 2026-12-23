## Powers page (StardewValley.Menus/PowersTab.cs).
##
## Vanilla draws Data/Powers entries in a 9-column grid, shadowed until their
## UnlockedCondition passes, with a hover description (PowersTab.cs:55-110).
## The port has no Data/Powers dump; it shows the special items whose vanilla
## properties are mail flags (Farmer.cs:1324-1450) and marks the ones the save
## actually owns. That is a subset, labelled as such in the renderer.

import ./pages_common

type
  PowersPageState* = object
    nav*: PageNav

proc handlePowers*(state: var PowersPageState, input: GameMenuInput,
                   data: MenuData): bool =
  if input.up or input.down or input.left or input.right:
    let before = state.nav.cursor
    let dCol = (if input.right: 1 else: 0) - (if input.left: 1 else: 0)
    let dRow = (if input.down: 1 else: 0) - (if input.up: 1 else: 0)
    state.nav.moveGridCursor(data.powers.len, PowersGridColumns, dCol, dRow, 9)
    return state.nav.cursor != before
  false

proc focusedPower*(state: PowersPageState, data: MenuData): int =
  if data.powers.len == 0: -1
  else: max(0, min(state.nav.cursor, data.powers.len - 1))

type
  PowerCell* = object
    ## One grid cell in page-local 720p UI space. The icon is 64x64 at the
    ## cell origin; the pitch is 76 so neighbours never touch
    ## (PowersTab.cs:71-73).
    x*, y*, w*, h*: int

proc powerCell*(index: int): PowerCell =
  ## Grid position of `index` in the vanilla 9-column layout. Shared by the
  ## renderer and the tests so the icon pitch cannot drift from the input grid.
  if index < 0:
    return
  result = PowerCell(
    x: (index mod PowersGridColumns) * PowersCellPitch,
    y: (index div PowersGridColumns) * PowersCellPitch,
    w: PowersIconSize, h: PowersIconSize)

proc powerGridRows*(count: int): int =
  ## Rows the grid needs for `count` powers, at least one so the detail line
  ## below an empty grid still has a place.
  if count <= 0: 1
  else: (count + PowersGridColumns - 1) div PowersGridColumns
