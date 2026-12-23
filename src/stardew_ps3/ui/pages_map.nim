## Map page (StardewValley.Menus/MapPage.cs).
##
## Vanilla draws the world-map bitmap, a marker where the player stands and a
## clickable tooltip per map area (MapPage.cs:299-345, :126-170). The port now
## has the real LooseSprites/map artwork staged plus Data/WorldMap, so this page
## keeps the cursor over the same tooltips, the player's resolved map position
## and the warp list of the loaded location.
##
## Pure state only: no renderer, no texture slots. `worldMap` is a snapshot the
## host fills when the menu opens (host/session).

import std/options
import ../content/world_map_data
import ./pages_common

type
  MapNpcMarker* = object
    ## One NPC standing in the loaded location. The map page resolves its
    ## tile through the same WorldMap positions as the player marker.
    name*: string
    tileX*, tileY*: int

  MapPageState* = object
    nav*: PageNav
    ## Index into WorldMapData.regions. 0 is the Valley; Ginger Island is 1.
    region*: int
    ## Data/WorldMap snapshot. Empty when the asset is not staged, in which
    ## case the page keeps the old location/warp list.
    worldMap*: WorldMapData
    ## Player location and tile, used for the "you are here" marker
    ## (MapPage.GetNormalizedPlayerTile, MapPage.cs:372-380).
    playerLocation*: string
    playerTileX*, playerTileY*: int
    ## NPCs currently in the location (host fills from the NPC runtime).
    npcs*: seq[MapNpcMarker]
    ## Cross on the map toggles the warp list without leaving the tab.
    showExits*: bool

const
  ## drawMiniPortraits draws a 16x16 farmer sprite at 4x (64 px) with its
  ## top-left at the map pixel minus 32, so the portrait is centred on the
  ## point (MapPage.cs:271, :278).
  PlayerMarkerSize* = 64
  PlayerMarkerHalf* = 32

proc markerOffset*(duplicate: int): tuple[dx, dy: int] =
  ## When several markers share one map pixel vanilla shifts each one by
  ## 48 px: x by (value % 2), y by (value / 2) (MapPage.cs:276). Kept here so
  ## the renderer and the tests share one rule.
  (dx: 48 * (duplicate mod 2), dy: 48 * (duplicate div 2))

proc regionCount*(state: MapPageState): int =
  state.worldMap.regionCount

proc currentRegion*(state: MapPageState): WorldMapRegion =
  state.worldMap.regionAt(state.region)

proc tooltips*(state: MapPageState): seq[MapTooltipRef] =
  state.worldMap.tooltipRefs(state.region)

proc focusedTooltip*(state: MapPageState): MapTooltipRef =
  let refs = state.tooltips
  if refs.len == 0:
    return MapTooltipRef()
  refs[max(0, min(state.nav.cursor, refs.len - 1))]

proc playerPoint*(state: MapPageState,
                  mapWidth = 0, mapHeight = 0): MapPoint =
  ## The marker for the player, or a zeroed point when no WorldPosition
  ## matches the location (the caller then draws no marker rather than a
  ## guessed one).
  let found = state.worldMap.playerPoint(state.playerLocation,
                                         state.playerTileX, state.playerTileY,
                                         mapWidth, mapHeight)
  if found.isSome: found.get
  else: MapPoint(region: -1)

proc handleMap*(state: var MapPageState, input: GameMenuInput,
                data: MenuData): bool =
  ## Left/Right change region when more than one exists (the port exposes
  ## both Valley and Ginger Island from one tab), Up/Down move over the
  ## tooltips and Cross toggles the warp list.
  if input.left or input.right:
    let count = state.regionCount
    if count > 1:
      let delta = (if input.right: 1 else: 0) - (if input.left: 1 else: 0)
      let next = max(0, min(state.region + delta, count - 1))
      if next != state.region:
        state.region = next
        state.nav = PageNav()
        return true
    return false
  if input.up or input.down:
    let before = state.nav.cursor
    let count = if state.tooltips.len > 0: state.tooltips.len
                else: data.mapExits.len
    state.nav.moveCursor(count, (if input.down: 1 else: -1), 7)
    return state.nav.cursor != before
  if input.confirm:
    state.showExits = not state.showExits
    return true
  false

proc exitCount*(data: MenuData): int =
  data.mapExits.len

proc visibleExits*(state: MapPageState, data: MenuData): seq[string] =
  ## Warp list the map page paints. Cross toggles `showExits` (handleMap), and
  ## the renderer must read the same rule or the toggle is a no-op.
  if state.showExits:
    data.mapExits
  else:
    @[]
