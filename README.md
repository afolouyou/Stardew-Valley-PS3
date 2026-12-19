# Stardew Valley PS3

A native PS3 port of Stardew Valley 1.6.15.24356, written in Nim on top of
PSL1GHT and the `bones_rhi` renderer. The project targets RPCS3 first
and real PS3 hardware when it is available.

This repository contains the port's source code and build tools, and by
design also commits extracted game assets under `build/ps3/run/assets` plus a
seed save at `assets/save_seed.xml` (see `AGENTS.md`). Stardew Valley itself is
not included: you still need a legally owned installation to regenerate or
extend the assets.

## Current scope

Implemented and exercised by the host suite; device validation is tracked in
`docs/ACCEPTANCE.md`. This list is checked against the code; the expansion
specs live in `.opencode/plan/EXPANSION_*.md` and the gap audit in
`.opencode/plan/GAP_ANALYSIS.md`.

- **One shared session, two hosts.** `host/session.nim` owns the world, save
  document, clock, renderer bank and screen state machines
  (`src/stardew_ps3/host/session.nim:63`, `:171`, `:1207`).
  `src/ps3_main.nim` is the PS3 ABI shim (init, pad adapter, install-root
  resolution; 146 lines) and `src/linux_main.nim` drives the same session on
  desktop Linux with keyboard/gamepad input and an optional SDL3/Vulkan window
  (`src/linux_main.nim:1-7`, `:596-606`, `:831`).
- **Locations and maps.** Ten registered locations: Farm, FarmHouse, BusStop,
  Town, SeedShop, FarmCave, Forest, Backwoods, Mine and Mountain
  (`src/stardew_ps3/content/locations_data.nim:24-36`, table at `:49-101`).
  All xTile draw groups, per-tile collision/action properties, seasonal sheets
  and warps between ported locations are handled. The Desert map is staged
  (`build/ps3/run/assets/maps/Desert.json`) but has no `LocationKind` or warp.
- **Mines.** The lobby and generated `UndergroundMine<level>` floors: pure
  floor rules in `sim/mines.nim` (stones, ores, ladder/shaft, elevator floors),
  scene building in `render/mine_view.nim:32`, and host wiring for entering,
  breaking stones and riding the ladder/elevator
  (`src/stardew_ps3/host/locations.nim:360-379`, `:401-457`;
  `src/stardew_ps3/host/session.nim:1711-1714`). No monsters or combat yet.
- **Fishing.** Cast/bite/hook state machine, the BobberBar minigame, fish
  selection by location/season/time/level, catch flow and XP in
  `sim/fishing.nim`, `sim/fishing_flow.nim` and `render/fishing_view.nim`; the
  console draws the bar at `src/stardew_ps3/host/session.nim:1761-1774` and
  `<fishCaught>`/fishing XP persist (`save_xml.nim:59-61`, `:623-658`, `:1117`).
- **NPCs, friendship and gifts.** Spawn, schedules, pathfinding, daily
  dialogue, friendship points and gifting from the real
  `Data/NPCGiftTastes` (`sim/gifting.nim`, `sim/gift_data.nim`,
  `content/data.nim:639`), with `<friendshipData>` round-trip.
- **Festival day (Feast of the Winter Star MVP).** Parsed event-script subset
  in `sim/event_script.nim:1-10` and the day flow in
  `src/stardew_ps3/host/session.nim:1076` (`startFestival`) and `:1151`
  (`tickFestival`); calendar/weather gates remain in `sim/festival.nim`.
- **Farming, crafting, machines and buildings.** Crops/tools/resources,
  crafting, data-driven machine rules from `Data/Machines`
  (`sim/machines.nim:1-25`), and building data from
  `content/building_data.nim` loaded in `content/data.nim:640-641`.
- **Animals (rules and save only).** Pure chicken/coop rules in
  `sim/animals.nim:1-16`, `<animals>` persistence (`save_xml.nim:1186-1205`)
  and the animal tab entry in the GameMenu (the page itself is not drawn).
  There is no coop interaction or animal purchase yet.
- **Audio.** SFX, the music director (location/season/time/rain plus the
  vanilla fade envelope, `sim/music_director.nim:1-25`) and ambience selection
  (`src/stardew_ps3/host/session.nim:587`), with separate master, music and SFX
  volumes. Positional maths exists (`sim/sound.nim:19`, helper at
  `session.nim:575-585`) but the backend has no per-voice gain and no gameplay
  cue calls the positioned helper yet.
- **UI and presentation.** 720p-authored UI mapped to the video mode in one
  place (`ui/ui_scale.nim`; Auto is vanilla's 100% default, with an explicit
  150% option; PS3 call at `src/ps3_main.nim:98-99`, desktop at
  `src/linux_main.nim`, `nimble uicap` for captures), nine-slice vanilla
  menu chrome (`render/menu_box.nim:56`), HUD, inventory/hotbar, crafting,
  dialogue, shipping summary, sleep prompt, shop page against `ShopMenu.cs`
  (portrait, currency, scrolling, welcome lines) and the opening/title screen.
- **Shop engine.** `sim/shop.nim:1-20` plus `ui/shop_page.nim`,
  `ui/shop_session.nim` (welcome lines at `:41-88`) and Pierre's SeedShop
  (`src/stardew_ps3/host/session.nim:627`).
- **Save, time and RNG.** Byte-preserving XML DOM round-trip, fixed 60 Hz
  simulation independent of presentation cadence, calendar/clock, inventory,
  shipping, sleeping and HUD.

Not implemented yet (verified against the code; see `GAP_ANALYSIS.md` for the
long form):

- **Interiors and destinations.** Beyond FarmHouse, SeedShop and FarmCave
  there are no house/shop interiors (no Community Center, museum, guild or
  other shops). The Desert has no warp, and Skull Cavern, the Quarry and the
  Volcano dungeon are absent.
- **Combat and monsters.** Mine floors have no monsters, combat, chests, coal
  carts or challenge statues; `sim/mines.nim:7-9` states the MVP cut.
- **Quests and progression.** No quests, mail (`mailReceived` is not in the
  save), Community Center bundles, Joja, TV, achievements or special orders.
- **GameMenu pages.** The shell has the vanilla ten tabs
  (`ui/game_menu.nim:8`) but only inventory and exit render; the rest show
  "Not implemented yet" (`render/menu_view.nim:306`).
- **Cooking.** `save_xml.nim:409` deliberately does not read
  `<cookingRecipes>`, and there is no stove/fridge UI.
- **Animals and buildings in play.** No Carpenter menu, no building purchase,
  placement or demolition, and no coop/barn interaction despite the pure
  animal rules.
- **Remaining farming/tool content.** Greenhouse, trees, grass, bushes,
  seasonal forage, and the scythe, pan, milk pail, shears, slingshot and
  weapons.
- **Fishing depth.** Bait, tackle, treasure, crab pots and professions.
- **NPC depth.** Heart events, `$q`/`$r` dialogue responses with portraits,
  marriage, children and spouse routines.
- **Festival depth.** Only the Winter Star MVP; other festivals still have
  calendar gates only, and there are no festival minigames or festival shops.
- **Weather visuals.** Rain/snow/lightning particles are not drawn (the HUD
  shows the weather icon).
- **Positioned audio and ambience layers.** The distance maths and helper
  exist, but no cue is played positionally and there are no layered day/night
  ambience tracks.
- **Multiplayer, Steam integration and mods.**
- **Full object, furniture and building behaviour outside the MVP set.**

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
The staged assets are committed in this personal repository for convenience,
but they are still not redistributable. Audio details and the cue table are in
`docs/AUDIO.md`.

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

Documents describing the current state of the port: `docs/LINUX.md` covers the
desktop build (tasks, run modes, keys, save contract, troubleshooting),
`docs/RHI_MIGRATION.md` maps the old `ps3_rsx2d`/`audio_bridge` semantics onto
`bones_rhi`/`bones_audio`, and `docs/ACCEPTANCE.md` is the definition of done
("equal to the original and runs on a PS3") with the device budget ledger. The
expansion specs live in `.opencode/plan/EXPANSION_*.md`, with the gap audit in
`.opencode/plan/GAP_ANALYSIS.md`.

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

The R2 debug cycle is `Farm -> FarmHouse -> Bus Stop -> Town -> SeedShop ->
FarmCave -> Forest -> Backwoods -> Mountain -> Farm` (Mine returns to Farm).
It is only for testing map loading (`src/stardew_ps3/host/locations.nim:281-306`);
normal play uses the map warps.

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
