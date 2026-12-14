# Expansion workflow and budget

How new game content gets added, and the limits that decide what is feasible.
The port is faithful to Stardew Valley 1.6.15.24356, so every rule cites the
decompilation rather than being invented.

## 1. Who does what

| Step | Lane | Output |
| --- | --- | --- |
| Research | a catadora | `.opencode/plan/EXPANSION_<TOPIC>.md`: vanilla state machine with `file:line`, data/assets needed, sim/render breakdown, PS3 cost, and 6-12 ordered tasks |
| Implementation | one lane per topic | code plus tests; explicit-path commits |
| Host gate | the lane, then the coordinator | `nimble test`, `nimble uicap`, `tools/verify_migration.sh` |
| Device gate | coordinator only | RPCS3 run with save snapshot/restore (`tools/gate/rpcs3_run.sh`) |

A spec that does not answer §3 is not implementable: the texture and command
budgets decide the design, not the other way round.

## 2. What exists today

- Five maps are staged: `Farm`, `FarmHouse`, `BusStop`, `Town`, `SeedShop`
  (`tools/assetdump/Program.cs:590`), and the comment at `:305` says the
  festival rows already carry the other locations verbatim so a later dump
  lights them up without a re-extract.
- Warps are parsed for four locations (`src/ps3_main.nim:1378-1381`).
- Map sheets are not fixed assets: each location binds its own sheet list into
  the bank starting at `mapSlotStart` (`render/scene.nim:176-185`), so a new
  location reuses the same slots and only pays an upload on warp.

## 3. Budgets (measure before designing)

| Limit | Value | Why it matters |
| --- | --- | --- |
| Texture slots | 15, indices 0..14, owners in `render/slots.nim` | All 15 are assigned. A new atlas needs a repack, a split, or a free slot |
| Commands per frame | 8192 (`RhiMaxCommands`) | Overflow truncates silently; town + NPCs + particles already compete |
| RSX buffer memory at 1080p | 19,78 MiB (2 x XRGB + Z16) | Up from 8,79 MiB at 720p; comes out of the RSX's 256 MiB |
| Host arena | 16 MiB | Holds the command buffer and the texture bank, plus an RGBA staging copy during upload (~2x the sheet) |
| Upload cost per warp | one sheet list | New locations rebind slots on warp; a warp that uploads several megabytes is a visible stall |

## 4. Phase order

| Phase | Content | Why here |
| --- | --- | --- |
| 1 | Missing locations: Forest, Backwoods, FarmCave, Desert | The maps already exist in the game data. Work is assetdump plus warps plus collision/draw groups, reusing everything that already runs |
| 2 | Fishing | Self-contained minigame; mostly sim state plus one UI screen |
| 3 | Mines | Real progression, but pulls monsters, loot and several atlases |
| 4 | Animals and festival days | Depend on new interiors and per-day events; the most expensive |

## 5. Phase 1 concrete steps

How a new location travels from the game data to the console runtime:

1. **assetdump** (`tools/assetdump/Program.cs`): add the map name to the fixed
   list. For each map it writes `maps/<Name>.json` (the `sdv-map-1` document)
   and every texture the map's `tileSheets[].image` names, as
   `textures/<ImageSource with / replaced by _>.rgba`. Seasonal sheets
   (`spring_*`, `summer_*`, `fall_*`, `winter_*`) are emitted for all four
   seasons. Do not hand-copy textures: the dump is the source.
2. **staging** (`tools/build_ps3.sh --stage DIR`, the `STAGE_ASSETS` block):
   - `data/*.json`, `maps/*.json` and `fonts/*.json` are copied wholesale;
   - every `Maps_*.rgba` is copied by glob, which covers seasonal variants and
     the expansion families (`Maps_Mines_mine`, `Maps_DesertTiles`,
     `Maps_DesertTiles_Extended`, `Maps_<season>_monsterGraveTiles`); the log
     names the count and each expansion sheet it finds;
   - the fixed non-map atlases (farmer, NPCs, crops, furniture, craftables,
     hoeDirt, buildings, cursors, logo, intro/title/clouds, fonts) are copied
     by name and a missing one is warned by name;
   - after copying, every sheet referenced by every staged map is checked
     against the staged textures (seasonal sheets must have all four
     variants). A missing one prints
     `build_ps3: warning <Map>.json references missing texture <file>` and a
     final `WARNING N map texture(s) missing`. This is a warning, not a
     failure: the map still loads but draws an empty slot, so treat it as a
     broken dump.
   - audio is local-only: with `SDV_AUDIO_DIR` (or an `audio/` beside the
     dump) it is re-staged; without it the existing `assets/audio` survives.
3. **runtime**: register the location and route its warps (`host/locations.nim`
   `LocationKind`/`mapFor`, `ps3_main.nim` `locationFromName`, `debug_start`).
   The Farm map already carries the warp targets for Forest, Backwoods and
   FarmCave; an unknown target is ignored today.
4. Collision and draw groups come from the map JSON; no per-location code is
   expected.
5. **Gate**: `nimble test`, a `farm_preview` render of the new map, the PS3
   build compiling, and a device run that walks the warp both ways. Check the
   build log for the map-sheet count and for the missing-texture warning.

## 6. What the research must settle

- Which atlas each feature needs, its size, and where it fits in the 15 slots.
- Whether the feature changes the per-frame command count in a way that needs
  culling or batching.
- Which state must be saved, and how it extends the typed save serializer
  without dropping unknown XML.
- The minimum faithful slice, and what is deliberately out of scope.
