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

1. `tools/assetdump`: extend the map list at `Program.cs:590` and the seasonal
   texture names it collects; keep the output additive so existing saves and
   map JSON keep their shape.
2. `tools/build_ps3.sh`: map sheets are copied by glob (`Maps_*.rgba`,
   `:322-326`), so a new location's sheets stage by themselves. The fixed list
   below it (`:328-345`) covers the character, terrain and UI atlases: any
   *new* non-map atlas (monster sprites, a new cursor sheet) needs a line
   there, or the console sees a missing texture and `rhiSetTextureSlot` only
   logs the rejection.
3. `src/ps3_main.nim`: parse warps for the new maps and route the warp targets
   that currently fall into "unsupported warp target" (`:1378-1381`).
4. Collision and draw groups come from the map JSON, which `content/map.nim`
   already decodes; no per-location code is expected.
5. Gate: `nimble test`, a `farm_cli`/`farm_preview` render of the new map, the
   PS3 build compiling, and a device run that walks the warp both ways.

## 6. What the research must settle

- Which atlas each feature needs, its size, and where it fits in the 15 slots.
- Whether the feature changes the per-frame command count in a way that needs
  culling or batching.
- Which state must be saved, and how it extends the typed save serializer
  without dropping unknown XML.
- The minimum faithful slice, and what is deliberately out of scope.
