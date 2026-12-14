# AGENTS.md

Native PS3 port of Stardew Valley 1.6.15.24356 in Nim on PSL1GHT + `bones_rhi`. Targets RPCS3 first. Personal project — committing extracted game assets (`build/ps3/run/assets`, `/tmp/sdv-assets` outputs) is allowed and expected for convenience.

## Hard rules (agents get these wrong)

- **Don't edit `README.md`'s "Not implemented yet" list casually** — it is partly stale (see Gotchas). Verify against code before claiming a feature exists or is missing.
- Only one device lane: builds overwrite `build/ps3/run`. Don't run concurrent `tools/build_ps3.sh` invocations.

## Commands

```sh
nimble test                 # host regression suite (tests/all.nim), no PS3 toolchain needed
nim c -r --hints:off --warnings:off --path:src tests/all.nim   # same thing nimble runs
nim c --path:src -o:build/farm_cli src/farm_cli.nim            # host save inspector/simulator
nim c --path:src -o:build/farm_preview src/farm_preview.nim    # renders a map to .ppm for eyeballing
```

To run one focused check, add `-r` and temporarily narrow the `suite`/`test` blocks in `tests/all.nim`; there is no per-test selector flag.

Nimble wrappers (host tools unless noted; Nimble 0.26.2 reserves `check` and
`clean`, so use the `checkhost`/`cleanhost` spellings there):

```sh
nimble test          # -> build/tests/all (binary never lands in tests/)
nimble testfast      # same suite with --opt:speed; runtime checks stay on
nimble checkhost     # nim check on src/ps3_main.nim and tests/all.nim
nimble preview       # -> build/farm_preview
nimble cli           # -> build/farm_cli
nimble ps3 -- --debug --stage /tmp/sdv-assets   # args forwarded verbatim
nimble pkg           # tools/package_pkg.sh build/ps3/pkg
nimble art           # XMB artwork; needs atracdenc (ATRACDENC) for SND0.AT3
nimble cleanhost     # host artefacts only; keeps assets/audio/pkg-art
```

Full PS3 build (searches `../sources/ps3dev` and `../../sources/ps3dev` for a
GCC 13 PPC64 toolchain and errors with both paths when neither exists; export
`PS3DEV` to select another compatible install). The renderer backend lives in
the `bones_rhi` checkout next to this repository (`../bones_rhi`, or
`../../sources/bones_rhi`; override with `BONES_RHI_ROOT`): `build_ps3.sh`
compiles `$BONES_RHI_ROOT/src/rsx/core.c` and `ui.c` against
`$BONES_RHI_ROOT/bindings/rhi.h` and links them into the PPU binary. There is no
CMake step and no prebuilt renderer archive; `make -f src/rsx/Makefile.ps3` in
`bones_rhi` only validates the backend against the PPU toolchain. Audio comes
from the `bones_audio` checkout (`../bones_audio` or
`../../sources/bones_audio`, override with `BONES_AUDIO_ROOT`), whose
`src/ps3/audio.c` is compiled and linked the same way; the old
`platform/ps3/audio_bridge.c` is gone. `PS3DK` defaults to `PS3DEV` for stock
toolchains, so only `PS3DEV` needs to be exported.

```sh
dotnet run --project tools/assetdump -- --game-dir "/path/to/Stardew Valley" --out /tmp/sdv-assets
STARDEW_GAME_DIR="/path/to/Stardew Valley" tools/extract_audio.py --out build/audio   # optional audio
SDV_AUDIO_DIR="$PWD/build/audio" tools/build_ps3.sh --stage /tmp/sdv-assets           # -> build/ps3/run/sdv.fake.self
tools/package_pkg.sh build/ps3/pkg                                                     # -> build/ps3/pkg/SDVPS3000-01.00.pkg
```

Overridable env: `PS3DEV`, `BONES_RHI_ROOT`, `MINIAUDIO_PS3_ROOT`, `MINIAUDIO_DIR`, `SDV_AUDIO_DIR`, `NIM`, `NIM_LIB`. `MINIAUDIO_DIR` follows the same two-candidate search (`../sources/miniaudio`, `../../sources/miniaudio`) before failing. Without audio, staging keeps the existing `assets/audio` files and prints a warning instead of deleting them. The script derives `--cpu:powerpc` or `--cpu:powerpc64` from the target compiler's pointer width.

Host tests do **not** need the PS3 toolchain or game assets. Use them for fast iteration; reserve `build_ps3.sh` + RPCS3 for final validation.

## Architecture (the non-obvious wiring)

- **Simulation is presentation-free.** `src/stardew_ps3/sim/*` (world, crops, collision, items, shop, calendar, rng, model) import nothing from `render/`, `content/platform`, or `ps3_main`. That purity is what lets host tests exercise real gameplay without RSX/audio. Keep it that way — a sim module importing render or platform breaks the whole testing story.
- **Map is the single source of truth for both render and collision.** `content/map.nim` decodes `sdv-map-1` JSON produced offline by `tools/assetdump`. Tile properties cannot drift between drawing and physics because both read this one structure.
- **Save keeps the full XML DOM.** `save_xml.nim` parses the entire `<SaveGame>` tree, returns untouched documents byte-for-byte, and mutates only typed nodes the port owns. Unknown nodes/attributes are preserved verbatim. When adding a field, extend the typed serializer; never drop or reorder unknown XML.
- **Two-language boundary.** `platform/ps3/main.c` owns RSX, pad polling, sysutil, and the fixed-step frame loop; it calls exported `sdv_*` procs (`sdv_init`, `sdv_tick`, `sdv_frame`, `sdv_shutdown`, `sdv_error`, `sdv_music_refresh`) declared with `{.exportc, cdecl.}` in `src/ps3_main.nim`. The C shim drives Nim at an exact 1/60 s step; catch-up after slow frames is intentional (`MAX_CATCHUP_STEPS`).
- **PS3 ABI shims live in `stardew_ps3/platform/ps3_api.nim`** (`RhiCmd` command struct, texture slots, audio volume/play imports). Add new C bindings here, not scattered through sim/render.
- **Entry points:** `src/ps3_main.nim` = console host; `src/farm_cli.nim` / `src/farm_preview.nim` = host-only tools reusing the same core.
- **Opening flow:** splash -> title -> world. `ui/title.nim` owns the pure entrance timeline, `render/title_view.nim` paints it, and `ps3_main` gates the pad until `titleReady`; the title binds the painted sheets to TextureBank slots 12 (clouds) and 13 (logo/buttons), leaving world slots 0..10 and the intro slot 14 untouched.

## Vanilla fidelity — cite the decompilation

Behavior must match Stardew Valley 1.6.15. Reference decompilation (read-only): `/home/folou/Container/projects/sources/StardewValleyDecompiled/Stardew Valley`. Key files: `Game1.cs`, `GameLocation.cs`, `Farmer.cs`, `Crop.cs`, `HoeDirt.cs`, `Object.cs`, `Tools/*.cs`, `NPC.cs`, menus/locations.

Every rule you implement should reference `file.cs:line`. Do not invent constants. Known vanilla anchors:
- Movement: walk speed 2 / run 5, formula `speed * 0.066 * elapsedMs`, diagonal ×0.707 (`Farmer.cs:8063-8082`).
- Clock: 700 ms per in-game minute, 10-minute ticks, day starts 600 collapses at 2600 (`Game1.cs` clock section).
- Collision box 48×32; draw depth `Y/10000`; layer precedence Back → Buildings → Front → AlwaysFront.
- RNG must reproduce .NET `Random` and xxHash32 exactly (`sim/rng.nim` has `createRandom` / `createDaySaveRandom` mirroring `Utility.CreateDaySaveRandom`).

## PS3 constraints that shape design decisions

- **Heap and renderer host arena.** The legacy staged toolchain is capped at 128 MiB through `PS3TC_HEAP_SIZE`; stock PSL1GHT grows `sbrk` dynamically (up to its SDK limit). The bones_rhi host arena remains 16 MiB. Watch peak during texture upload (RGBA staging copies ~2× resident size).
- **15 texture slots** total (`RhiTextureSlots`, 0..14). The world uses 0..11 (farmer atlas, crop, four map sheets, dirt, buildings, UI atlases and the second NPC sheet), the title takes 12/13 and the splash 14. Adding another atlas needs repacking in `assetdump` or freeing a slot — plan before touching `render/texture.nim`.
- **8192 commands/frame** (`MaxCommands`); overflow truncates silently. Town + NPCs + particles can blow this; cull/batch.
- **Big-endian PPU.** Audio reads little-endian WAV explicitly (`bones_audio` `src/ps3/audio.c` `read_u16/read_u32/read_s16`). Any new binary format (compressed textures, zlib saves) must handle endianness deliberately.
- **No SPU use today**; MP3 decode runs on the game thread inside `bones_audio`'s `ba_update` — a stutter risk if extended. Moving that decode to the SPUs is a planned, deliberate exception (see `docs/AUDIO.md`); update this rule when it lands.
- Build flags: `--os:linux --cpu:powerpc64 --mm:arc -d:useMalloc --noMain:on --checks:off` for the default toolchain (`powerpc` for its 32-bit lane). `--checks:off` means bounds/index errors are silent on device; rely on host tests (`nimble test`) where checks stay on.

## Testing quirks

- `tests/all.nim` is one big host file with `unittest` suites covering: fixed-step timing at 30/60 Hz, calendar rollover, deterministic RNG vectors, save XML byte-preservation + typed mutation, collision/tile-properties/warps, crops/tools/shipping/sleep/day-update.
- Fixtures are inline XML strings in the test file (e.g. `farmFixture`), modeled on real 1.6.15 saves including nil inventory slots and unknown fields. Extend fixtures rather than loading external files.
- RNG tests assert exact integer sequences (`initCompatRandom(1)` → known values). If you change RNG seeding, update these vectors from the decompilation, don't loosen tolerances.
- Golden expectation: untouched save round-trips byte-for-byte (`save.toXml() == fixture`). Any refactor must keep this.
- Lanes share one working tree. Committing with explicit paths protects against another lane's *files*, not against another lane's *hunks inside the same file*: `linux_main.nim` once carried a second lane's audio work into an unrelated commit. When two lanes need the same hot file, announce the edit first and land it in one pass.
- Before reporting a gate as green, compare `HEAD` with `origin/main` (`git rev-parse --short HEAD origin/main`). Twice now a commit existed only in the committer's checkout and the gate passed there while a clean clone failed; a "green" that does not survive `git clone` is not evidence.
- A green run in the shared working tree says nothing about `HEAD`: other lanes' uncommitted work is compiled in. Gate a clean checkout (`git worktree add --detach /tmp/sdv-check HEAD`, plus `BONES_RHI_ROOT`/`BONES_AUDIO_ROOT` and the staged assets) before claiming mainline is green. On 14/Dez the tree passed while `HEAD` had two failing shop-layout tests, because the test update was committed nowhere.
- `tools/verify_migration.sh` runs every host gate in one pass (game suite, both Linux builds, the Vulkan offscreen frame with a `dropped=0` check, and the bones_rhi/bones_audio suites). It never touches the device lane.

## Gotchas / stale claims to distrust

- Docs lag the code: the README/TOWN.md "not implemented" lists have been wrong before (shop UI, NPCs and festivals were each still listed after they existed). Re-read the code before trusting a limitation bullet.
- Existing artifacts in `build/ps3/run` may be older than current source (timestamps differ by days). A crash logged in an old `*.out` is not proof of a bug at HEAD — rebuild before concluding.
- Debug keybindings (Square save, Triangle advance-day+save, R2 location cycle) exist only in `--debug` builds (`-DSDV_DEBUG`); release builds map Square/Triangle to their vanilla actions and Start opens the GameMenu. Don't remove them mid-debugging without noticing they're load-bearing for RPCS3 testing.
- `debug_start.txt` at runtime root selects start location/flags (`ps3_main.nim` reads it); useful for jumping straight to Town/SeedShop instead of walking warps.

## References

- `docs/TOWN.md` — map conversion, draw groups, seasonal sheets, texture-slot table, warp coordinates, debug starts.
- `docs/AUDIO.md` — audio backend, extraction tool, cue mapping.
- `INIT.md` — original project bootstrap notes (historical).
