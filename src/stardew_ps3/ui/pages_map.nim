## Map page (StardewValley.Menus/MapPage.cs).
##
## Vanilla draws the world-map bitmap and a marker where the player stands
## (MapPage.cs). The port has no world-map texture staged, so it shows the real
## data it does have: the current location name and the warp destinations of
## the loaded map. Nothing is drawn that would pretend to be geography.

import ./pages_common

type
  MapPageState* = object
    nav*: PageNav

proc handleMap*(state: var MapPageState, input: GameMenuInput,
                data: MenuData): bool =
  if input.up or input.down:
    let before = state.nav.cursor
    state.nav.moveCursor(data.mapExits.len, (if input.down: 1 else: -1), 10)
    return state.nav.cursor != before
  false

proc exitCount*(data: MenuData): int =
  data.mapExits.len
