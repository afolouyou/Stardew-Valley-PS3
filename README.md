# Stardew Valley PS3

A native PS3 port of Stardew Valley 1.6.15.24356, written in Nim on top of
PSL1GHT and the `bones_rhi` renderer. The project targets RPCS3 first
and real PS3 hardware when it is available.

This repository contains source code and build tools only. It does not
contain Stardew Valley assets or personal save files.

## Current scope

Implemented and validated on the host and in RPCS3:

- Farm and FarmHouse maps, including the farmhouse door, bed, shipping bin,
  crops, dirt, furniture, and the four standard farm buildings.
- Bus Stop and Town map rendering, including all xTile draw groups
  (`Back`, `Buildings`, `Front`, `AlwaysFront`), per-tile collision and action
  properties, water and bridge collision, and seasonal map sheets for spring,
  summer, fall, and winter.
- Generic vanilla map-action parsing for `Action.Warp`, `Action.LockedDoorWarp`
  and `Back.TouchAction.Warp`; Pierre's SeedShop map is extracted and wired
  into the location/warp system.
- Map warps from the `Warp` property: Farm <-> Bus Stop <-> Town. Unsupported
  targets such as Forest, Backwoods, FarmCave, and Desert are ignored.
- Fixed 60 Hz simulation, independent of the 30/60 Hz presentation cadence.
  The frame loop catches up after slow RPCS3 frames instead of slowing the
  game clock.
- Save XML round-trip: unknown nodes and attributes are preserved, untouched
  saves are returned byte-for-byte, and typed mutations edit only the nodes
  the port owns.
- Calendar, clock, inventory, hotbar, tool use, planting, watering, growth,
  harvesting, shipping, sleeping, and HUD.
- Stardew sound effects through the `miniaudio-ps3` cellAudio backend:
  hoeing, watering, planting, harvesting, shipping, doors, map transitions,
  hotbar changes, and terrain-aware footsteps.
- Streamed seasonal music and ambience, with per-map selection and separate
  master, music, and SFX volumes.
- Short black fade transitions between maps.
- Town NPC spawn, schedule walking, collision blocking, and sprite draw from
  the stacked `Characters_NPCs_atlas.rgba`; characters follow their dumped
  routes on ten-minute clock ticks and block the farmer's path.
- NPC dialogue: daily lines resolved through vanilla's season-prefixed /
  bare-day / heart-tier ladder from dumped `Characters/Dialogue/<Name>`
  payloads, rendered in a typewriter modal that owns the pad until dismissed.
- Friendships persisted from the `<friendshipData>` DOM with a once-per-day
  first-talk point grant and untouched-save byte-for-byte round-trip.
- Pierre's SeedShop buy/sell overlay driven by `Data/Shops` stock hints,
  seasonal filtering, and quantity stepping.
- Farm Paths-layer weeds, twigs, and breakable stones: spawned for new
  locations, loaded from `<objects>`, cleared with the axe/pickaxe using
  vanilla stamina and drops, blocking movement, and removed from the save DOM
  when cleared.
- Overnight Farm debris: `Farm.DayUpdate` grows weeds, twigs, and stones on
  Diggable tiles around existing litter using the daily `CreateRandomSeed`
  stream (rain doubles the attempts, day 1 multiplies by five, winter skips);
  new spawns get full `<objects>` nodes, destroyed tilled soil loses its
  terrain node, and trees/chests/machines are preserved rather than
  overwritten. Grass growth (`spawnWeeds`) is not modelled yet.
- Opening sequence and title screen: the ConcernedApe splash (5 s, white fade,
  skippable with Cross/Start) hands over to a painted title menu
  (New/Load/Co-op/Exit) with the animated entrance (viewport pan, logo swipe
  with a +5% pop, four button pops), drifting clouds, birds and leaf gusts.
  UI cues are Cowboy_gunshot (button pops), Cowboy_Footstep (cursor moves),
  bigDeSelect (Exit) and mouseClick (splash logos), with MainTheme taking over
  after the swipe. Deviations: Load continues the save already loaded, New and
  Co-op show a "Not available in this build" notice, there is no save list and
  no About/Language page, and the in-game Exit only quits (no Exit to Title).

Not implemented yet:

- Additional Town interiors and destinations (Forest, Backwoods, FarmCave,
  Desert) are not wired; unsupported warp targets are ignored.
- Mines, fishing, and animals are not implemented. Festivals are calendar
  gates only (`sim/festival.nim`): `Data/Festivals` dates drive tomorrow's
  weather short-circuit and festival dialogue conditions, but the festival-day
  map events, minigames and shops do not exist. Machines cover the Furnace,
  Keg and Preserves Jar through `Data/Machines` rules.
- Time-of-day music transitions, rain music, positional audio, and layered
  night ambience.
- Multiplayer, Steam integration, and mods.
- Full object, furniture, and building behavior outside the MVP set.

## Requirements

- Linux host with PSL1GHT. The build searches `../sources/ps3dev` and
  `../../sources/ps3dev` for the GCC 13 PPC64 toolchain and lists both when
  neither exists; set `$PS3DEV` to use another compatible install.
- Nim and Nimble.
- The `bones_rhi` checkout next to this repository, by default
  `../bones_rhi` (or `../../sources/bones_rhi`; override with
  `BONES_RHI_ROOT`). Its RSX backend is compiled directly into the game build.
- The `bones_audio` checkout, by default `../bones_audio` (or
  `../../sources/bones_audio`; override with `BONES_AUDIO_ROOT`). Its PS3
  backend is compiled into the game build the same way.
- The `miniaudio-ps3` checkout and an upstream miniaudio 0.11.25 checkout,
  by default `../ps3libs/miniaudio-ps3` and whichever of
  `../sources/miniaudio` / `../../sources/miniaudio` exists.
- .NET SDK 8 or newer to run `tools/assetdump`; `ffmpeg` to extract and
  encode the optional audio effects and music.
- A legally owned Stardew Valley 1.6.15.24356 installation.
- RPCS3 for emulator testing, or a homebrew-enabled PS3.

## Build

The renderer backend is part of `bones_rhi` (`bindings/rhi.h` plus
`src/rsx/core.c` and `ui.c`) and the audio backend is part of `bones_audio`
(`bindings/audio.h` plus `src/ps3/audio.c`); `tools/build_ps3.sh` compiles both
into the game binary, so there is no separate backend build step. Only `PS3DEV`
needs to be exported: `PS3DK` defaults to it.

Extract the runtime data from your own game installation:

```sh
dotnet run --project tools/assetdump -- \
  --game-dir "/path/to/Stardew Valley" \
  --out /tmp/sdv-assets
```

Optionally extract the local sound effects and music (requires `ffmpeg`):

```sh
STARDEW_GAME_DIR="/path/to/Stardew Valley" \
  tools/extract_audio.py --out build/audio
```

Build the PS3 binary and stage the generated assets locally:

```sh
SDV_AUDIO_DIR="$PWD/build/audio" \
  tools/build_ps3.sh --stage /tmp/sdv-assets
```

The result is `build/ps3/run/sdv.fake.self` plus `build/ps3/run/assets`.
The staged assets are for local testing only and must not be redistributed.
Audio details and the cue table are in `docs/AUDIO.md`.

Wrap the finished build into an installable PS3 package (fake package, NPDRM
EBOOT, installs on HEN/CFW consoles):

```sh
tools/package_pkg.sh build/ps3/pkg
```

It writes `build/ps3/pkg/SDVPS3000-01.00.pkg` with `PARAM.SFO`, `ICON0.PNG`
and `USRDIR/{EBOOT.BIN,assets}`. The title id and content id are overridable
with `TITLE_ID` / `CONTENT_ID`; the defaults are `SDVPS3000` and
`UP0001-SDVPS3000_00-0000000000000000`.

XMB artwork lives in `build/pkg-art` (`ICON0.PNG`, `PIC1.PNG`, `SND0.AT3`).
`tools/make_pkg_art.sh` regenerates it from local data: the farm render comes
from `build/farm_preview`, the wordmark from
`assets/textures/LooseSprites_logo.rgba`, and the spring theme is encoded to
ATRAC3 with an `ATRACDENC` binary (`atracdenc -e atrac3 --container riff`).
`package_pkg.sh` copies the three files when they exist and otherwise falls
back to the stock PSL1GHT icon.

The package also bundles `USRDIR/save_default.xml`, taken from the versioned
`assets/save_seed.xml` (override with `SEED_SAVE`). Packaging refuses to run
without a seed, because a package with no save cannot boot on a fresh console,
and taking the seed from `build/ps3/run/save.xml` once shipped a test session.
On first launch `sdv_init` **adopts it in memory** when the console has no
`save.xml` (it is not written next to the EBOOT: that directory can be read-only
on hardware). The first in-game save creates `USRDIR/save.xml`, and the seed is
never touched again, so a fresh install boots instead of exiting and a package
update never overwrites the player's save.

Host tests and the host tools:

```sh
nimble test          # -> build/tests/all, never writes tests/
nimble testfast      # same suite with --opt:speed, checks stay on
nimble checkhost     # nim check host + suite (Nimble 0.26.2 shadows `check`)
nimble preview       # -> build/farm_preview
nimble cli           # -> build/farm_cli
nimble cleanhost     # host artefacts only; assets/audio/pkg-art are kept
./build/farm_preview /path/to/save.xml /tmp/sdv-assets /tmp/town.ppm \
  3840 3520 --town
```

PS3 build/package wrappers forward arguments as-is:

```sh
nimble ps3 -- --debug --stage /tmp/sdv-assets   # -> build/ps3/run/sdv.fake.self
nimble pkg                                      # -> build/ps3/pkg/*.pkg
nimble art                                      # needs atracdenc for SND0.AT3
```

`nimble check` and `nimble clean` are Nimble 0.26.2 built-ins that shadow
same-named package tasks; use `checkhost`/`cleanhost` here.

## Running in RPCS3

The application expects this layout under its `/app_home` directory:

```text
sdv.fake.self
save.xml
assets/
  audio/      # optional, local-only WAVs
    music/    # optional, local-only MP3s
  data/
  maps/
  textures/
```

Two documents describe the current state of the port: `docs/LINUX.md` covers the
desktop build (tasks, run modes, keys, save contract, troubleshooting) and
`docs/RHI_MIGRATION.md` maps the old `ps3_rsx2d`/`audio_bridge` semantics onto
`bones_rhi`/`bones_audio`, including the traps of reading the old notes as the
current contract.

`save.xml` is a normal Stardew Valley save file. Back it up before testing;
the port writes it when the in-game save action is used and on shutdown.

A ready-made RPCS3 keyboard profile lives in `tools/rpcs3/Keyboard.yml`. Copy it
to `~/.config/rpcs3/input_configs/global/Keyboard.yml` and select it as the
active configuration (Pads > Player 1 > Keyboard, or set `global: Keyboard` in
`active_input_configurations.yml`). The stock profile ships without bindings, so
the keys below do nothing until that profile is active.

Keyboard controls used by the RPCS3 test setup:

| Key | PS3 control |
| --- | --- |
| Arrow keys | D-pad |
| X | Cross |
| C | Circle |
| Z | Square |
| E | R1 |
| Q | L1 |
| V | Triangle |
| T | R2 (debug location cycle) |
| Return | Start |
| Space | Select |

Hold **Select** (Space) or **L2** with Up/Down for master volume,
Left/Right for music volume, and Cross/Triangle for SFX volume. Select alone
toggles 30/60 Hz presentation.

**Circle** (C) opens the crafting menu: D-pad selects a known recipe, Cross
crafts it when the ingredients are available, L1/R1 page through the list, and
Circle closes it.

The R2 debug cycle is `Farm -> FarmHouse -> Bus Stop -> Town -> Pierre's -> Farm`. It is
only for testing map loading; normal play uses the map warps.

The Town/Bus Stop conversion and collision details are in `docs/TOWN.md`.
The audio backend, extraction tool, and cue mapping are in `docs/AUDIO.md`.

## Save compatibility

The parser keeps the complete XML DOM. When no typed field is changed, the
original bytes are returned. When the port changes the farm, inventory,
money, crops, shipping bin, or time, it serializes the retained tree and
edits only the matching nodes.

The port does not attempt to emulate the PC save menu or every PC subsystem.
A save written in Town still records the farmer position, but the PC game
resumes at `lastSleepLocation`/`lastSleepPoint`, as it does for any PC save.

## Tests

`nimble test` runs the host-side regression suite, including:

- fixed-step timing at 30 and 60 presentation Hz;
- calendar rollover, deterministic RNG, and clock behavior;
- save XML byte-preservation and typed mutations;
- vanilla collision, per-layer tile properties, and warp source matching;
- crop, tool, shipping bin, sleep, and day-update behavior.

## License and assets

The source is licensed under GPL-3.0-or-later; see `LICENSE`.

Stardew Valley and its assets are property of ConcernedApe. This project
does not grant any right to redistribute the game or its extracted assets.
Users must supply their own installation. Do not publish generated `.rgba`
textures, map JSON, WAV sound effects extracted from the game, or personal
saves.
