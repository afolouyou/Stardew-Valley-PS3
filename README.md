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
`docs/ACCEPTANCE.md`. The list below is checked against the code. The detailed
1:1 audit (37 reports against the 1.6.15 decompilation, with an older baseline
noting what has since been closed) lives in `.opencode/plan/AUDIT/SUMMARY.md`,
and the per-wave history in `docs/ACCEPTANCE.md` / `docs/WAVE_TRACKING.md`.

- **One shared session, two hosts.** `host/session.nim` owns the world, save
  document, clock, renderer bank and screen state machines. `src/ps3_main.nim`
  is the PS3 ABI shim (init, pad adapter, install-root resolution) and
  `src/linux_main.nim` drives the same session on desktop Linux with
  keyboard/gamepad input and headless, X11 or SDL3/Vulkan hosts.
- **World and locations.** 107 `LocationKind` rows over 259 staged map JSONs,
  80 data tables and 589 `.rgba` texture sheets (plus `.png` previews): Farm,
  FarmHouse upgrades/Cellar/Greenhouse, BusStop, Town and its shops/interiors,
  Community Center variants, JojaMart, Forest/Backwoods/Mountain/Railroad,
  Sewer/WitchHut/WitchSwamp/WitchWarpCave/BugLand/Summit, Desert, SkullCave
  and SkullCaveAltar, Mines lobby/elevator/generated floors (the Quarry is not
  registered), Skull Cavern floors 121+, generated VolcanoDungeon0..9 with
  Caldera, DwarfShop and Well, Ginger Island (FarmHouse, huts, caves,
  FieldOffice, Shrine, Resort, bridges, obelisk, trader, secret),
  MovieTheater and MovieTheaterScreen, BathHouse, Club, Submarine,
  MermaidHouse, AnimalShop, SlimeHutch, MasteryCave, QiNutRoom,
  RaccoonHouse/Stump, SandyHouse, BeachNightMarket, and the remaining staged
  interiors. xTile draw groups, per-layer tile properties, collision, warps,
  seasonal sheets and map actions are handled from the converted maps.
  Submarine (ticket/submerge/curtain fishing), MermaidHouse (tone sequence and
  pearl), BeachNightMarket (passive-festival stalls, warper, magic boat) are
  wired; the Quarry runs on Mountain's north-east region and minecart
  transport reads `Data/Minecarts`.
- **Save, new game and options.** Multi-save folders under
  `saves/slotN/save.xml` with `info.txt`/`active.txt`; a legacy root
  `save.xml` is migrated into the first free slot on first save/load. Full
  CharacterCustomization (farmer/farm name, favorite, gender, appearance, farm
  type, pet, difficulty, seed) with an on-screen keyboard; clean vanilla New
  Game state; GrandpaStory -> Intro chain; paginated LoadGameMenu with version
  check and two-step deletion; zlib-compressed 1.6 save reading (pure-Nim
  inflate), 1.4/1.6 save migrators for older documents, plus a pure-Nim
  writer with stored and fixed-Huffman deflate
  (`toXml(compress=true)`, ~26x smaller on the test save; `saveNow` still
  writes plain XML by default); `save.xml_old` backup. The parsed save tree
  is released between saves (`releaseDom`/`ensureDom`) and the map cache is
  bounded to six locations, see `docs/MEMORY_BUDGET.md`.
  The full XML DOM is preserved byte-for-byte (round-trip test) and typed
  mutation covers inventory/equipment, quests, mail, friendships, eventsSeen,
  skills/professions, mastery, qiGems, grandpa score, containers, buildings,
  animals, shippables, `chestConsumedMineLevels`, slime balls and player-sold
  shop stock while unknown nodes stay untouched. UI scale, audio volumes and
  auto-run persist in `startup_preferences` at the install root.
- **Farming, animals and world simulation.** Crops (growth, harvest, forage
  crops, scythe, double harvest, sunflower/seeds rules), tools including
  charged hoe/watering-can AoE, pickaxe/axe/fishing rod/pan/milk pail/shears/
  return scepter/slingshot/weapons, sprinklers, fences, torches, chests,
  shipping bin and placement; data-driven machines with outputs, invalid
  messages, working effects, tokens, quality/color rules, plus books
  (SkillBook, Queen of Sauce, Purple Book); buildings and Carpenter menu;
  chickens/coops/barns, AnimalHouse incubator/auto-feed/limits, pets,
  AnimalShop flow, SlimeHutch day update and interactions; deep Farm.DayUpdate
  (crows, autumn mushroom tree, ore by farm type, Beach Farm forage, grass
  growth, animal door/night mood/deluxe divisor), weather/season/daylight
  simulation (including early-day guarantees, green rain, special charm luck
  and `@addDailyLuck`), fish ponds (occupants, requests, produce, pond
  fishing and typed persistence), fish splash points/frenzy, map seats
  (sitting with per-seat occupancy/collision) and the eight festival dates,
  plus terrain collision speed changes (tall grass and grown crops,
  Book_Grass; Grass.cs:214-220, HoeDirt.cs:353-365).
- **Mining, combat and dungeons.** Generated Mines floors (stones, ores,
  ladders/shafts, elevators), mine monsters, combat/slingshot/projectiles,
  rings/trinkets/enchantments/forge, geodes, books; mine-node loot with
  profession rolls (Miner/Geologist/Excavator/Prospector) and charged tool
  power, coal carts that spill six coal and consume the level's cart count
  (MineShaft.cs:3097-3105); Skull Cavern area-121+ floors and SkullDoor/altar state; Volcano
  Dungeon floors built from the extracted `VolcanoLayouts` texture with set
  pieces, lava cooling, chests/barrels/nodes, monster AI/damage/drops/XP
  (LavaLurk, HotHead, Tiger Slime, Spiker, Dwarvish Sentry), projectiles,
  sentry/limited-nut drops, Well and DwarfShop, and Caldera forge/day update.
- **NPCs, social and story.** The full 48-character 1.6 roster (44 characters
  packed into the 256x3008 NPC atlas; 4 sheet-less actors: ???, Gil, Welwick,
  Grandpa), `canBeRomanced`/`canSocialize`/`perfectionScore` metadata, home
  tiles and condition-gated homes (broad GameStateQuery subset, fail-closed),
  season/weather/day/hearts/marriage/bus/passive-festival schedule selection,
  `preferRain2`, pathfinding and live `dayContext` updates. Dialogue supports
  `$c/$d/$v/$y/$q/$r/$p/$t/$1/$action/$query` commands (delegated to the
  shared trigger-action registry), gender blocks, `%spouse/%kid/%pet/%favorite/
  %adj/%noun/%place/%name/%band/%book/%season/...` tokens, `%revealtaste`,
  `$b` continuations and event VM interaction. Portrait/emotion sheets stream
  into slot 13 outside festivals and slot 14 inside festivals (never stealing
  the festival NPC atlas), with `_Beach` and event-suffix variants; full
  Social/Profile detail includes birthday and the categorized gift log;
  EngagementDialogue is loaded; gifting follows vanilla taste/reaction order
  including birthday, divorce refusal, spouse kiss and stardrop; friendship
  fields round-trip. Marriage/wedding ceremony, spouse rooms, children and
  pets are playable. The Event VM runs heart/local/seasonal events (movement,
  actors, camera, fades, dialogue commands, map actions, quests, items, end
  behaviors) and full-screen Intro, GrandpaStory, four-season BoatJourney,
  MaruComet and GreenTea scripts; the event overlay draws temporary messages/
  emotes/text-above-head, real scene shake and `TemporaryAnimatedSprite`
  row/static sprites from the staged `TileSheets_animations` sheet (slot
  planner 14/13/12, released at event end).
- **Quests, economy and progression.** Billboard/calendar and the daily
  help-wanted board in Town (birthdays, festivals, weddings, quest roll),
  Quest log, mail/letters, Community
  Center bundles/rewards/restore variants, Joja route, special orders, TV,
  Collections/achievements, shipping, cooking and crafting, 1.6 held-item shop
  flow, buyback, ShopWallet currencies/trades (Qi coins, Qi gems, festival
  tokens, golden walnuts), floor refill, museum/forage/geode/tailoring/forge
  stations; six skills with vanilla XP tables, 30 professions and their perks,
  LevelUpMenu, Mastery thresholds/rewards/claim menu and HUD bar; Grandpa
  score/candles/shrine evaluation and perfection percentages; Collections has
  a live perfection/Grandpa tracker, mastery claim has presentation animation
  and buff icons use a slot manager with text fallback. Shops include the
  1.6 held-item flow, buyback, wallet currencies/trades, the ClubSeller
  million-gold item and nightly player-sold stock updates with persistence.
- **Cinema, minigames and fair.** Real MovieTheater/MovieTheaterScreen maps,
  film rotation by season/week, screenings drawn from `LooseSprites_Movies`,
  audience reactions, concessions and friendship, weekly rule, CraneGame,
  and the West/Clint console stations wired to the menus. Minigames: Journey
  of the Prairie King, Junimo Kart, Slots, CalicoJack, Darts, Target,
  Fair WheelSpin/Strength/Fair FishingGame and CraneGame, with saved
  `clubCoins`/`jotpkProgress` where vanilla saves them.
- **Audio.** Staged wave-8 source set inside the 64-cue backend budget, SFX
  and positional half-gain duplicates, monster-family cues, lightning
  big/small delayed thunder, music director with vanilla fades and ambience
  selection for seasons/locations/weather, master/music/SFX volumes persisted
  in `startup_preferences`, and effect cues for machines/tools/combat/menus.
  The backend currently exposes a single music stream and no per-voice gain;
  those limits are documented in `docs/AUDIO.md`.
- **UI and presentation.** 720p-authored UI mapped through one scale point;
  Auto is vanilla's 100% default at every video height (including 1080p) with
  explicit 100%/150% modes and a Linux `--ui-scale` override. All ten GameMenu
  tabs render real pages; HUD clock/money/energy/health/buffs/mastery (toolbar
  follows the farmer and can be pinned, `pin_toolbar` persisted), hotbar above
  night shading, dialogue box with portraits (right-hand vanilla layout), the
  graphic inventory page (equipment slots, farmer portrait, working trash,
  close button), skills page with XP bars and profession badges, social page
  with portrait strip/hearts/gift pips, animals page with real animal portraits,
  crafting grid with item icons, shops, shipping summary/sleep prompt,
  title/customization/load menus, cinema/mastery/levelup/forge/museum/
  item-grab overlays, the vanilla PondQueryMenu (fish grid, needs, buttons and
  confirmation), the museum donation grid, the cinema panel's poster and
  concession icons, the health gauge from the Cursors frame cells, and
  cutscene/minigame views. One shared cursor tooltip (`render/tooltip.nim`)
  serves the inventory and can be reused by any menu; the dialogue box draws
  the vanilla page arrow and friendship jewel. One icon resolver serves
  the hotbar, inventory and shop for objects, tools and weapons
  (`Maps/itemIcons` + `TileSheets/tools`). `nimble uicap` captures 720p/1080p
  references.
- **Debug and test affordances.** `debug_start.txt` at the install root opens a
  location/minigame/cutscene/submenu directly (any non-empty value skips the
  splash/title); `-DSDV_DEBUG` builds add the debug bindings (Square save,
  Triangle advance-day+save, R2 location cycle). Host Linux flags include
  `--title`, `--size`, `--window`, `--ui-scale`, `--menu-at`, `--shop`,
  `--fishing`, `--clock`, `--spawn`, `--pad-script`, `--screenshot` and
  `--write-save` (`docs/LINUX.md`).

Not implemented yet / known limitations (verified against the code; the audit
has the long form):

- **Out of scope by design:** online multiplayer/co-op, netcode, Steam
  integration, mods, chat/emotes, and non-English localized asset variants /
  language switching.
- **World leftovers:** Stadium and Forest_RaccoonHouse/Stump remain debug
  views because vanilla reaches them via events/overrides (the raccoon stump's
  repair action and map override are wired); Submarine/Mermaid/NightMarket and
  ClubSeller have their Yes/No confirmations; seasonal stock limits and the
  pure 4% NPC-buyer branch are implemented, but the NPC buyer's dialogue line
  is not displayed yet. The Animal Catalogue is sold in the AnimalShop stock
  (year 2) and its book effect is handled by `sim/books.nim`.
- **Simulation depth:** dynamic MineShaft/VolcanoDungeon objects are not saved
  by vanilla (only mine stats are persisted); SlimeHutch slime balls/interior
  objects, AnimalHouse floor items and player-sold shop stock persist, while
  Beach/Forest/FarmCave objects remain runtime-only/DOM-only. Some profession
  perks are partial (Acrobat special cooldown; the Tracker arrows are drawn as
  stair-step fills because rotated quads are not supported); the Trapper
  profession now rewrites the Crab Pot recipe to 25 wood + 2 iron bars
  (CraftingRecipe.cs:140-148). Volcano monsters draw real atlas sprites,
  Spiker's initial
  direction comes from the Back tile, HotHead bombs hurt other monsters, and
  slingshot plus trinket projectiles resolve in the volcano. Every
  `ActionsOnApply` verb present in the staged Data/Buffs is supported by the
  shared trigger-action engine; unknown verbs are reported, not dropped.
- **Events/story:** `TemporaryAnimatedSprite` row sprites and real scene shake
  are implemented; MaruComet/GreenTea have dedicated (simplified) artwork and
  credits a paged viewer. BoatTunnel is absent, the spouse reset at the wedding
  is not modeled, a subset of `specificTemporarySprite` ids is resolved, and
  some complex scripted sequences remain partial; `changePortrait` now exposes
  the suffix but the event dialogue box does not draw portraits, and `$r` uses
  a next-page fallback when no speaker lines exist.
- **Dialogue/NPC edges:** four sheet-less actors are not spawned; unsupported
  home conditions fail closed; `preferRain2` uses one draw per rainy day
  instead of vanilla's in-schedule order; `$action` aliases/registry are
  shared with events/shops; the kiss/blessing latch is session/day-scoped
  (no per-NPC block in the save).
- **Progression edges:** buff icons fall back to the text list whenever
  slot 12 is busy; some minor model variants remain simplified (the item
  quality-2 case is typed).
- **Saves/audio/visuals:** the real deflate-fixed zlib writer is opt-in via
  `toXml(compress=true)` and `saveNow` still writes plain XML by default;
  `lightLevel`, farm lightning rods/crop strikes, the animated bolt sprite
  (Cursors 644,1078,37,57) and the fruit-tree 4-day lightning countdown
  (`FruitTree.cs:537-543`, now that `FruitTree` is typed terrain) are wired, but
  a true rain loop/`csRainStop`
  (bones_audio ABI) is not implemented; thunder flash alpha uses a
  deterministic stream. Heap in
  Town is ~90 MB at 1080p (85.8 MiB; TAS animation upload can peak higher
  during events, still inside 128 MiB); `docs/MEMORY_BUDGET.md` records the
  host composition, the save-tree release between saves and the six-map LRU
  cache. Scene command budgets have a headless harness
  (`tests/wave15_performance.nim`); physical PS3 hardware has not been tested
  (validation is on RPCS3).
- **Positioned/layered audio:** distance maths and positional duplicates exist,
  but the backend has no per-voice gain and only one music ring/track; several
  location/season tracks and layered ambience remain unsupported.
- **Visual parity/polish:** a number of sprites, particles and menu/menu-tooltip
  details remain simplified relative to vanilla; this port is not yet a
  complete 1:1 reproduction.

## Requirements

- Linux build host; PSL1GHT toolchain for the PS3 build. The build searches
  `../sources/ps3dev` and `../../sources/ps3dev` for the GCC 13 PPC64
  toolchain and lists both when neither exists; set `$PS3DEV` to use another
  compatible install.
- Nim 2.2+ and Nimble.
- The `bones_rhi` checkout next to this repository, by default
  `../bones_rhi` (or `../../sources/bones_rhi`; override with
  `BONES_RHI_ROOT`). Its RSX backend is compiled directly into the game build.
- The `bones_audio` checkout, by default `../bones_audio` (or
  `../../sources/bones_audio`; override with `BONES_AUDIO_ROOT`), and the
  miniaudio checkouts (`MINIAUDIO_PS3_ROOT`, `MINIAUDIO_DIR`; see `AGENTS.md`).
- A C compiler and Vulkan loader/device (`maxImageDimension2D >= 4096`) for
  the desktop Vulkan hosts; SDL3 development files for `buildlinuxsdl`, or
  X11 development files for `buildlinuxvk` (`docs/LINUX.md`).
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
  --out build/sdv-assets
```

Optionally extract the local sound effects and music (requires `ffmpeg`):

```sh
STARDEW_GAME_DIR="/path/to/Stardew Valley" \
  tools/extract_audio.py --out build/audio
```

Build the PS3 binary and stage the generated assets locally:

```sh
SDV_AUDIO_DIR="$PWD/build/audio" \
  tools/build_ps3.sh --stage build/sdv-assets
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
save (it is not written next to the EBOOT: that directory can be read-only
on hardware). The first in-game save writes `saves/slotN/save.xml` (and legacy
`save.xml` is migrated into the first free slot), keeping `save.xml_old` as a
backup; the package seed is never overwritten, so a fresh install boots instead
of exiting and a package update never overwrites the player's save.

Host tests and the host tools:

```sh
nimble test          # -> build/tests/all, never writes tests/
nimble testfast      # same suite with --opt:speed, checks stay on
nimble checkhost     # nim --check on ps3_main + tests/all (Nimble 0.26.2 shadows `check`)
nimble buildlinux    # headless null RHI/audio host -> build/linux/sdv_linux
nimble buildlinuxvk  # Vulkan/X11 host with sound -> build/linux/sdv_linuxvk
nimble buildlinuxsdl # Vulkan/SDL3 host with gamepad -> build/linux/sdv_linuxsdl
nimble uicap         # capture UI screens/PPM contact sheet under build/ui-capture
nimble preview       # -> build/farm_preview
nimble cli           # -> build/farm_cli
nimble cleanhost     # host artefacts only; assets/audio/pkg-art are kept
./build/farm_preview build/save.xml build/sdv-assets build/town.ppm \
  3840 3520 --town
```

`tools/verify_migration.sh` runs every host gate in one pass (host suite,
Linux builds, Vulkan offscreen frame, `bones_rhi`/`bones_audio` suites and
extra suites). See `docs/LINUX.md` for desktop run modes and keys.

PS3 build/package wrappers forward arguments as-is:

```sh
nimble ps3 -- --debug --stage build/sdv-assets   # -> build/ps3/run/sdv.fake.self
nimble pkg                                      # -> build/ps3/pkg/*.pkg
nimble art                                      # needs atracdenc for SND0.AT3
```

`nimble check` and `nimble clean` are Nimble 0.26.2 built-ins that shadow
same-named package tasks; use `checkhost`/`cleanhost` here.

## Running in RPCS3

The application expects this layout under its `/app_home` directory:

```text
sdv.fake.self
save.xml                 # legacy single save (migrated to a slot on use)
save_default.xml         # packaged seed, adopted in memory if no save exists
startup_preferences      # optional persisted UI/audio/auto-run settings
saves/
  active.txt
  slot1/{save.xml, save.xml_old, info.txt}
  slot2/...
assets/
  audio/      # optional, local-only WAVs
    music/    # optional, local-only MP3s
  data/
  maps/
  textures/
  fonts/
```

Documents describing the current state of the port: `docs/LINUX.md` covers the
desktop build (tasks, run modes, keys, save contract, troubleshooting),
`docs/ACCEPTANCE.md` is the definition of done ("equal to the original and
runs on a PS3") with the device budget ledger, and the renderer/audio migration
notes live in `docs/RHI_MIGRATION.md` and `docs/AUDIO.md`. Further references:
`docs/TOWN.md` (maps/warps/texture slots), `docs/CINEMA.md`,
`docs/MINIGAMES.md`, `docs/UI_FIDELITY.md`, `docs/HARDWARE.md`,
`docs/MEMORY_BUDGET.md` and `docs/FIDELITY_GAPS.md` (the newest verified gap
list, including MapSeat and FishPond as the high items). The older audit in
`.opencode/plan/AUDIT/SUMMARY.md` lists remaining gaps.

`save.xml` is a normal Stardew Valley save file. Back it up before testing;
the port writes saves through the slot layout when the in-game save action is
used and on shutdown. A `debug_start.txt` file at the runtime root selects a
location/debug screen and bypasses the title when non-empty.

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

The R2 debug cycle walks the registered debug locations in registry order
(normal play uses map warps). Debug-only key bindings (Square save, Triangle
advance-day+save, R2 cycle) exist only in `-DSDV_DEBUG` builds; release builds
map them to vanilla actions and Start opens the GameMenu. The Town/Bus Stop
conversion and collision details are in `docs/TOWN.md`; audio is in
`docs/AUDIO.md`.

## Save compatibility

The parser keeps the complete XML DOM. When no typed field is changed, the
original bytes are returned. When the port changes mapped state (farm,
inventory, money, crops, shipping bin, quests, mail, friendships, skills,
professions, mastery, containers, animals, grandpa score, etc.), it serializes
the retained tree and edits only the matching nodes. Unknown nodes and
attributes stay verbatim. Compressed 1.6 saves are detected and inflated by a
pure-Nim zlib reader; the default writer emits plain XML (an opt-in stored
zlib writer is available in `save_zlib.nim`), and `save.xml_old` preserves the
previous file. A legacy single `save.xml` is migrated into `saves/slotN/` on
first use. The port does not emulate every PC subsystem or the PC save menu.

## Tests

`nimble test` runs the host-side regression suite; current count and device
measurements are recorded in `docs/ACCEPTANCE.md` (2774 checks at the wave-18
milestone). It covers:

- fixed-step timing at 30 and 60 presentation Hz, calendar rollover,
  deterministic RNG, weather/lightning and clock behavior;
- save XML byte-preservation, typed mutations, compressed saves, round-trip
  fixtures and slot migration;
- collision, per-layer tile properties, warps, map actions and location
  registry invariants;
- crops, tools, panning, resources, animals, farming day-update, machines,
  buffs, mastery, cooking, crafting, shops, containers, recipes and books;
- NPC schedules/homes/gifting/friendship, dialogue commands/tokens, events VM
  and real event fixtures, quests, Community Center/Joja, grandpa score and
  perfection;
- minigames, cinema, casino/bathhouse, island puzzles, volcano/mine loot,
  audio cues, UI layout/budgets, golden command lists and staged asset checks.

`nimble checkhost` checks both entry points, `nimble uicap` captures the UI,
and `tools/verify_migration.sh` runs every host gate including the Vulkan
offscreen frame and the `bones_rhi`/`bones_audio` suites. Run these on a clean
checkout of the commit being validated.

## License and assets

The source is licensed under GPL-3.0-or-later; see `LICENSE`.

Stardew Valley and its assets are property of ConcernedApe. This project does
not grant any right to redistribute the game or its extracted assets.
Users must supply their own installation. Do not publish generated `.rgba`
textures, map JSON, WAV sound effects extracted from the game, or personal
saves.
