# Town and Bus Stop expansion

This document records the parts of the 1.6.15 map pipeline that the port uses
for the Farm -> Bus Stop -> Town route.

## Map conversion

`tools/assetdump` converts xTile maps to `sdv-map-1` JSON. Each layer keeps:

- its id, dimensions, and layer properties;
- the tile index array;
- sparse `tileProperties` overrides stored directly on the layer tiles.

Stardew checks both the shared tile-sheet properties and the per-layer tile
properties for collision. `GameLocation.isTilePassable` blocks a Back tile
when it has `Passable`, and blocks a Buildings tile unless it has `Shadow` or
`Passable`. The port implements the same rules. `Action` and `TouchAction`
use the same precedence: a property stored on the layer tile wins over the
shared tile-sheet property.

`Buildings.Action` is evaluated on Cross/use against the tile in front of the
farmer. The currently supported vanilla forms are `Warp x y Location` and
`LockedDoorWarp x y Location openTime closeTime [npc] [friendship]`.
`Back.TouchAction.Warp` uses the distinct vanilla layout
`Warp Location x y`; it is edge-triggered after stepping onto a tile, matching
`GameLocation.lastTouchActionLocation`.

Interior maps list door tiles in the `Doors` property as `x y type` groups
(`InteriorDoorDictionary.cs:144-157`). An open door removes the opaque
Buildings tile (`InteriorDoor.cs:146-156`); the port has no door-open state
yet, so the listed tiles are always walkable. That opens the SeedShop's
interior room doors at `(13,11)`, `(20,11)` and `(14,16)`.

The SeedShop sales counter is `Buy General` at `(4,18)`/`(5,18)`; the farmer
stands at `(4,19)` or `(5,19)` facing up. `BuyBackpack` is at `(7,18)`. From
the entry tile `(6,29)` the counter is ten steps north and one or two steps
west, and the route does not cross an interior door.

## Draw groups

Layers are not drawn by their id. The effective group is the layer's `Draw`
property, or its id when there is no override. The port draws:

1. `Back`
2. `Buildings`
3. terrain features, crops, buildings, furniture, and the farmer, sorted by
   their world Y
4. `Front`
5. `AlwaysFront`
6. HUD

This covers Town's `Back2`/`Back3`, `Buildings2`, and `AlwaysFront2`/`3`
layers. `Paths` is data-only and is never drawn.

## Seasonal sheets

Outdoor locations use `GameLocation.GetSeasonalTilesheetName`: any sheet whose
file name starts with `spring_`, `summer_`, `fall_`, or `winter_` is replaced
by the current season. The port performs the same substitution when loading
the texture bank, so the Farm, Bus Stop, and Town use the save's season. All
four variants are staged locally from the user's own installation.

## Texture slots

| Location | Slot 0 | Other slots |
| --- | --- | --- |
| Farm | farmer atlas | crop 1, map sheets 2-5, dirt 6, buildings 7 |
| FarmHouse | farmer atlas | map sheets 2-4, furniture 7 |
| Bus Stop | farmer atlas | map sheets 1-4 |
| Town | farmer atlas | map sheets 1-6 |
| SeedShop | farmer atlas | map sheets 1-3 |

Town has six map sheets and therefore exactly fills slots 1-6. Bus Stop has
four. The Farm uses slots 2-5 because slot 1 is the crop atlas and slots 6-7
are the dirt and building atlases. Beyond the table: slot 7 also carries the
NPC atlas on Town/Bus Stop, slot 9 carries Cursors (HUD and menus) everywhere,
and slot 11 carries the UI font atlas (see `render/slots.nim` for the full map).

## Warps

Warps are read from the map `Warp` property. A source inside the map fires
when the farmer's standing tile equals the source tile. A source outside the
map is an edge warp: the farmer must be against that edge, on one of the
source rows or columns, and hold the outward direction.

Implemented targets:

- Farm east edge (80, 15-18) -> Bus Stop (11, 23/24).
- Bus Stop (9, 22-25) -> Farm (79, 17).
- Bus Stop (44, 22-25) -> Town (0, 54).
- Town west edge (-1, 53-55) -> Bus Stop (42, 23).
- Town Buildings `(43,56)`/`(44,56)`: `LockedDoorWarp 6 29 SeedShop 900 2100`.
- SeedShop map warp `(6,30)` -> Town `(43,57)`.

Unsupported targets (Forest, Backwoods, FarmCave, Desert, Mountain, Beach)
are ignored instead of warping to a missing map.

The SeedShop route (Town door -> SeedShop -> counter) was smoke-tested in
RPCS3 (`docs/ROADMAP.md`, "Semana 2").

The farmer must release the direction keys after a transition before the same
edge can fire again. A short black fade covers the texture-bank swap.

## Debug starts

`debug_start.txt` in the runtime directory accepts:

- `farm`, `shipping`, `door`
- `farmgate` (Farm at 79, 17)
- `busstop`, `busgate` (Bus Stop at 11, 23 or 43, 23)
- `town` (Town at 0, 54)
- `townbridge` (Town at the north end of the river bridge, 54, 99)
- `townwater` (Town beside the bridge, 58, 99)
- `townpierre` (Town in front of Pierre's door at 09:00)
- `seedshop` (Pierre's SeedShop at its vanilla entry tile)

The R2 debug key cycles Farm -> FarmHouse -> Bus Stop -> Town -> Pierre's ->
Farm without using the map warps. It exists only in `--debug` builds
(`-DSDV_DEBUG`, `tools/build_ps3.sh --debug`); release builds leave it at zero.
It is a test aid, not a gameplay feature.

## Known limitations

- NPCs spawn, walk their dumped schedules, block movement and draw
  (`sim/npc_runtime`); dialogue resolves through the vanilla season/day/heart
  ladder (`sim/dialogue`) and the first talk of the day grants friendship; the
  SeedShop counter opens the `Data/Shops` buy/sell overlay (`sim/shop`).
  Gifting, marriage and heart events, and festival NPC placement are NOT
  implemented.
- Other Town doors/interiors are unsupported.
- `LockedDoorWarp` currently enforces its open/close times only. The vanilla
  Wednesday SeedShop closure and the festival, Town Key, weather and
  friendship overrides are not applied.
- The mine entrance, beach, mountain, forest, and desert routes are not
  implemented.
- Water tiles are rejected through the vanilla `Water` property before the
  normal Back/Buildings passability checks. Bridge tiles are ordinary
  non-water tiles, so their walkable centers stay open while the river is
  blocked.
- RPCS3 may compile shaders for a new dense scene for several seconds on the
  first visit; after warm-up the tested Town and Bus Stop scenes run at
  presentation rate on this host. A real PS3 is the final performance target.
