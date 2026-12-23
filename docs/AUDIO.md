# Audio

The PS3 port uses the `miniaudio-ps3` cellAudio backend for sound effects and
music. The backend runs on its own worker thread; the game thread queues SFX
events and feeds a music ring buffer.

## Data path

```text
Nim game tick
  -> audioPlayCue(sfx)                 (SFX, bones_audio ba_play)
  -> single-producer/single-consumer queue
  -> cellAudio worker thread

C main loop
  -> ba_update()                       (music)
  -> ma_decoder (MP3 -> f32/2ch/48k)
  -> 131072-frame music ring

cellAudio worker thread
  -> fixed SFX voice pool + music ring
  -> cellAudio 2ch, 48 kHz, 256-frame blocks
```

The callback never calls Nim, allocates, opens files, or takes a lock. MP3
decoding happens on the game thread in `ba_update()`; the callback only mixes
predecoded samples. All SFX WAVs are decoded to interleaved stereo float PCM
during startup, one buffer per registered cue variant.

## Backend

`miniaudio-ps3` is an external local checkout, by default
`../ps3libs/miniaudio-ps3`, using the upstream miniaudio checkout at
`../sources/miniaudio` (0.11.25). The build compiles only:

- `src/miniaudio_impl.c`;
- `src/ma_ps3_cellaudio.c`;
- `src/ma_ps3_sched.c`.

The backend opens one 2ch cellAudio port with an eight-block ring. The game
asks for f32/2ch/48 kHz, matching the hardware port, and uses 24 SFX voices.

## Extracting audio

The game's sounds live in `Content/XACT/Sound Bank.xsb` and
`Content/XACT/Wave Bank.xwb`. `tools/extract_audio.py` reads those banks,
maps the cue names, and writes:

- 48 kHz stereo PCM16 WAVs for short sound effects;
- 48 kHz stereo 160 kbps MP3s for seasonal music and ambience.

```sh
export STARDEW_GAME_DIR="/path/to/Stardew Valley"
tools/extract_audio.py --out build/audio
```

`build/audio` is ignored by git. The files are derived from the user's own
game installation and must never be redistributed. The tool writes a
`manifest.json` beside the WAVs for reference. Pass `--no-music` for an
effects-only extraction.

### Extra cue sets

The curated `CUES`/`MUSIC_CUES` lists stay the default so a staged set is
reproducible. The AUDIO2 audit cues live in `EXTRA_SFX_CUES`/`EXTRA_MUSIC_CUES`
and are extracted with `--set wave8` (or `--set all`):

```sh
tools/extract_audio.py --out /tmp/opencode/audio-wave8 --set wave8
```

| Group | XACT cues | Unlocks |
| --- | --- | --- |
| footstep | `snowyStep` | winter footsteps (`FarmerSprite.cs:916`, `GameLocation.cs:7592`) |
| tool | `axchop`, `hammer`, `waterSlosh` | axe/hammer/watering feedback (`Object.cs:1104,1185`, `GameLocation.cs:7600`) |
| combat | `swordswipe`, `daggerswipe`, `clubswipe`, `hitEnemy`, `monsterdead`, `slimeHit`/`slimedead`, `shadowHit`/`shadowDie`, `skeletonHit`/`skeletonDie`, `serpentHit`/`serpentDie`, `magma_sprite_hit`/`magma_sprite_die`, `rockGolemHit`/`rockGolemDie`, `clubhit`, `dirtyHit`, `cowboy_monsterhit`/`Cowboy_monsterDie` | weapon swings and monster hit/death |
| weather | `thunder`, `thunder_small` | storms (`Farm.cs:1613-1619`) |
| festival | `fallFest`, `christmasTheme`, `FlowerDance`, `moonlightJellies`, `spirits_eve`, `wedding` | festival themes (`DelayedAction.cs:273`, `Event.cs:8587`) |
| mine | `Cavern`, `EarthMine`, `FrostMine`, `LavaMine`, `VolcanoMines{,1,2}`, `Icicles`, `XOR`, `Near The Planet Core`, `Of Dwarves`, `Crystal Bells` | mine playlists (`Utility.cs:2975-2995`) |
| ambience | `ocean`, `woodsTheme`, `Hospital_Ambient`, `pool_ambient`, `Upper_Ambient`, `Frost_Ambient`, `Lava_Ambient`, `jungle_ambience`, `tropical_island_day_ambient`, `Volcano_Ambient`, `darkCaveLoop`, `bugLevelLoop`, `cracklingFire`, `babblingBrook`, `Stadium_ambient` | beach/woods/indoor loops |

`--cues a,b,c` and `--music-cues a,b,c` extract arbitrary cues, and
`--list-cues` prints every name in the sound bank (433 in 1.6.15).

Two requested cues do not exist as separate XACT assets: summer and fall night
ambience reuse `spring_night_ambient`, and winter night is `none`
(`GameLocation.cs:3375-3388`). There is also no `wintertown` cue; winter Town
falls back to `winter_day_ambient`. The extractor warns instead of silently
substituting.

The expanded set adds 27 SFX cues on top of the 28 already in use, and wave 17
adds the two animal-tool cues: 57 named cues plus `sfxNone`. Six positional
half-gain duplicates are registered after the enum (ids 58..63), so every id
the backend allows (0..63, `BA_MAX_CUES`) is accounted for while id 0 stays
unregistered; `platform/audio.nim` has a static assert so a new cue cannot
silently overlap a duplicate. Adding another cue needs a positional-duplicate
cut or a larger `bones_audio` budget.

### Sound effects

| Event | XACT cue | Cue number |
| --- | --- | --- |
| Hoe | `hoeHit` | 1 |
| Watering can / refill | `wateringCan` (3 variants) | 2 |
| Planting | `seeds` | 3 |
| Harvest | `harvest` | 4 |
| Item pickup | `pickUpItem` | 5 |
| Coin | `coin` | 6 |
| Farmhouse door | `doorOpen` | 7 |
| Map transition | `doorClose` | 8 |
| Hotbar change | `toolSwap` | 9 |
| UI select / volume change | `smallSelect` | 10 |
| Shipping | `Ship` (2 variants) | 11 |
| Bus door | `busDoorOpen` | 12 |
| Blocked/cancel | `cancel` | 13 |
| Farm/Bus Stop footsteps | `grassyStep` | 14 |
| FarmHouse footsteps | `woodyStep` | 15 |
| Town footsteps | `stoneStep` | 16 |
| Dirt footsteps | `sandyStep` | 17 |
| Indoor / unknown terrain footsteps | `thudStep` | 18 |
| Winter grass footsteps | `snowyStep` | 29 |
| Water footsteps | `waterSlosh` (3 variants) | 30 |
| Axe on twig/fence | `axchop` | 31 |
| Pickaxe / hammer | `hammer` | 32 |
| Thunder (big flash) | `thunder` | 33 |
| Thunder (small flash) | `thunder_small` (2 variants) | 34 |
| Sword / dagger / club swing | `swordswipe`, `daggerswipe`, `clubswipe` | 35-37 |
| Melee hit / monster death | `hitEnemy`, `monsterdead` | 38-39 |
| Slime hit/death | `slimeHit`, `slimedead` | 40-41 |
| Shadow hit/death | `shadowHit`, `shadowDie` | 42-43 |
| Skeleton hit/death | `skeletonHit`, `skeletonDie` | 44-45 |
| Serpent hit/death | `serpentHit`, `serpentDie` | 46-47 |
| Magma sprite hit/death | `magma_sprite_hit`, `magma_sprite_die` | 48-49 |
| Rock golem hit/death | `rockGolemHit`, `rockGolemDie` | 50-51 |
| Club hit / dirty hit | `clubhit`, `dirtyHit` | 52-53 |
| Cowboy monster hit/death | `cowboy_monsterhit`, `Cowboy_monsterDie` | 54-55 |
| Milk pail | `Milking` (MilkPail.cs:46) | 56 |
| Shears | `scissors` (Shears.cs:51) | 57 |

The farmer's step cue is terrain-aware (FarmerSprite.cs:905-925): the
Buildings layer's `Type` property wins over Back, mines and caves count as
terrain-aware interiors, and a location that is indoors and not a mine/cave
always plays `thudStep`. Dirt plays `sandyStep`, Stone `stoneStep`, Grass
`grassyStep` (winter requests `snowyStep`, FarmerSprite.cs:916), Wood
`woodyStep`, and water without a Type property plays `waterSlosh`
(GameLocation.cs:7598-7601).

Axe work plays `axchop` (Object.cs:1185), pickaxe work plays `hammer`
(Pickaxe.cs:135), and a successful melee hit plays `hitEnemy`
(Farmer.cs:1048-1074) followed by `monsterdead` for each monster removed.
Event scripts resolve the same names through `eventSfx`, including
`thunder`/`thunder_small`, `waterSlosh`, and the combat cues.

### Music and ambience

The extractor writes 17 MP3s under `build/audio/music`:

- `spring1`/`spring2`/`spring3`, `summer1`/`summer2`/`summer3`,
  `fall1`/`fall2`/`fall3`, `winter1`/`winter2`/`winter3`: the vanilla
  `LocationContexts.Default.Music` list.
- `springtown`: the Town default music, used outside winter.
- `spring_day_ambient`, `summer_day_ambient`, `fall_day_ambient`,
  `winter_day_ambient`: the vanilla outdoor day loops.
- `rain`, `spring_night_ambient`: the rain track and the night loop. Vanilla
  reuses `spring_night_ambient` for summer and fall and requests `none` in
  winter (GameLocation.cs:3363-3393); the extractor still lists
  `summer_night_ambient`/`fall_night_ambient`/`winter_night_ambient` so a
  missing cue is reported instead of silently substituted.

`sim/music_director.nim` owns the decision table (place, season, time, rain,
mine level) and the 0.01-per-update fade envelope from
`UpdateRequestedMusicTrack` (Game1.cs:6852-6926); the host only applies the
returned frame. The FarmHouse has no music. Festival music during a festival
is driven by the event script's `playMusic` command through
`Session.eventMusic`.

Mine shafts play their area ambience: `Upper_Ambient` for levels 1-39 and
skull-cavern levels, `Frost_Ambient` for 40-79 and `Lava_Ambient` for 80-119
(MineShaft.cs:3290-3313 `checkForMusic` + `getMineArea`, MineShaft.cs:3787).
Level 120 and the lobby stay silent (MineShaft.cs:3292). The separate mine-song
playlist (`getMineSong`, MineShaft.cs:3315-3342) is not modelled yet: the
backend has one music track, so the ambience layer wins.

### Rain sound: what "loop" and "stop" mean here

Vanilla has two independent rain layers:

- `rain` is a **music loop**, chosen by `GameLocation.checkForMusic`
  (GameLocation.cs:3398) and faded by the director's 0.01-per-update
  envelope. `rain2` is **not** an audio cue; it is an NPC rain schedule
  (`NPC.cs:5843`), so it is out of this lane.
- `rainsound` is a **random one-shot**, played from
  `GameLocation.Update`'s ambience roll at a 0.00015 chance per update
  (GameLocation.cs:4238-4242). `sim/music_director.updateAmbience` already
  reproduces that roll on the shared RNG and the host plays the staged
  `rainsound_0..2.wav`.

There is therefore no rain loop to stop: the one-shot simply stops being
requested, and the music loop fades out through the director. The
`climateSoundEvent` `csRainStop` transition is a no-op by design, and
`csRainStart` only plays a single `rainsound` as an immediate ambience hint
(the ABI cannot loop it).

`bones_audio` exposes `ba_play(cue)`, `ba_music(name)` and the three global
volume setters (bindings/audio.h); it has **no per-voice handle**, so the game
cannot stop or duck one cue without changing the shared checkout. The
proposed, minimal API addition is:

```c
int  ba_loop(int cue);            /* returns a voice handle, or -1 */
void ba_stop(int handle);
void ba_set_gain(int handle, float gain);
```

With that, `csRainStart` would start `ba_loop(rainsound)` once, `csRainStop`
would `ba_stop` it, and thunder/rain could duck per-voice instead of touching
the global SFX volume. Until the backend grows it, the port keeps the one-shot
behavior described above.

### Music coverage review

The extractor writes the 12 seasonal playlist MP3s (`spring1..winter3`) from
`LocationContexts.Default.Music`, but the port never plays them: the
assetdump's `location_contexts.json` carries only the weather conditions, not
the `Music` list, and `sim/music_director` has no playlist rotation. Outdoor
tracks therefore come from `DayAmbience`/night/rain/mine rules. Beach, woods
and island ambience (`ocean`, `woodsTheme`, `tropical_island_day_ambient`) are
extracted by the extra cue set but also unused for the same reason: the sim
has no location-specific ambience table. Filling that table is a future
`LocationContexts` dump extension, not an audio-backend change.

## Cue parity with vanilla

The 1.6.15 `Content/XACT/Sound Bank.xsb` holds **433** cue names. Matching them
against every `playSound`/`GetCue`/music call in the reference decompilation
gives **284** distinct names the game actually references (281 exist in the
bank; `drumkit`, `none` and `silence` are aliases). The port registers **57**
named cues, so 50 of the referenced names are covered and **234 are not**.
The remaining **152** bank cues are never referenced by 1.6.15 code and are
not applicable. This table is the summary; the full generated inventory is
kept with the wave-17 lane output.

| Group | Ported | Not ported (examples) | Notes |
| --- | --- | --- | --- |
| Footsteps / terrain | `grassyStep`, `woodyStep`, `stoneStep`, `sandyStep`, `thudStep`, `snowyStep`, `waterSlosh` | `slosh`, `quickSlosh` | terrain-aware cue already mirrors FarmerSprite.cs:905-925 |
| Tools / farming | `hoeHit`, `wateringCan`, `seeds`, `harvest`, `axchop`, `hammer`, `Milking`, `scissors` | `axe`, `cut`, `weed_cut`, `woodWhack`, `woodyHit`, `stoneCrack`, `boulderCrack`, `boulderBreak`, `stumpCrack`, `treecrack`, `treethud`, `leafrustle`, `potterySmash`, `toolCharge`, `crafting`, `furnace` | consumers live in session/sim outside this lane |
| Combat | weapon swipes, `hitEnemy`, `monsterdead`, the six monster family pairs, `clubhit`, `dirtyHit`, cowboy pair | `crit`, `parry`, `clubSmash`, `death`, `debuffHit`, `debuffSpell`, `fireball`, `healSound`, `fairy_heal`, `magic_arrow`, `warrior`, `yoba`, `wand`, `tinyWhip`, `throw`, `throwDownITem` | monster families without their own cue use `hitEnemy`/`monsterdead` in vanilla too |
| Animals | `Milking`, `scissors`, `Duck`, cowboy monster pair | `pig`, `camel`, `horse_flute`, `cluck`, `cow`, `goat`, `sheep`, `rooster`, `cat`, `dog_bark`, `parrot`, `parrot_flap`, `parrot_squawk` | |
| Fishing | `fishSlap` | `cast`, `fastReel`, `slowReel`, `FishHit`, `fishEscape`, `fishingRodBend`, `pullItemFromWater`, `dropItemInWater`, `bubbles`, `breathin`, `breathout` | no fishing cue is wired yet |
| Menus / UI / rewards | `smallSelect`, `bigDeSelect`, `cancel`, `toolSwap` | `bigSelect`, `select`, `shiny4`, `shwip`, `dwop`, `dwoop`, `button1`, `button_press`, `button_tap`, `purchase`, `purchaseClick`, `purchaseRepeat`, `sell`, `money`, `moneyDial`, `achievement`, `questcomplete`, `objectiveComplete`, `newArtifact`, `newRecipe`, `newRecord`, `reward`, `discoverMineral`, `trashcan`, `trashcanlid`, `openBox`, `openChest`, `dialogueCharacter`, `dialogueCharacterClose`, `book_read`, `jingle1`, `jingleBell` | menu UI is owned by the UI lane |
| Monster voices / ambience | (family hit/death only) | `batFlap`, `batScreech`, `ghost`, `dustMeep`, `flybuzzing`, `shadowpeep`, `squid_bubble`, `squid_hit`, `squid_move`, `slime`, `croak`, `grunt` | loops need a loop handle the ABI lacks |
| World one-shots | `doorOpen`, `doorClose`, `busDoorOpen`, `Ship`, `coin`, `pickUpItem`, `thunder`, `thunder_small`, `SpringBirds`, `crickets`, `rainsound` | `crow`, `seagulls`, `dog_bark`, `distantTrain`, `trainLoop`, `trainWhistle`, `cavedrip`, `wind`, `rain`, `cricketsAmbient`, `nightTime`, `heavyEngine`, `roadnoise`, `busDriveOff`, `minecartLoop`, `waterfall`, `waterfall_big`, `steam`, `glug`, `gulp` | |
| Music / ambience streams | Town theme, seasonal day/night, rain, mine area ambience | 53 MP3s staged; the director does not select beach `ocean`, `woodsTheme`, island, festival themes or the mine song playlists | one music channel; see Music coverage review |

A "not ported" row means the cue exists in vanilla but has no registered Sfx
here, usually because its consumer is outside this lane or the ABI cannot loop
it. To extend the table, extract the cue and add it to the `Sfx` enum plus
`tools/gen_audio_cues.py`; the `platform/audio.nim` static assert then forces a
positional-duplicate cut if the 64-cue budget is exceeded.

## Staging and building

The asset dump and the audio set are staged together:

```sh
SDV_AUDIO_DIR="$PWD/build/audio" \
  tools/build_ps3.sh --stage /tmp/sdv-assets
```

`SDV_AUDIO_DIR` can also be omitted when the asset dump has an `audio/`
subdirectory. The build copies `*.wav`, `music/*.mp3`, and `manifest.json` to
`build/ps3/run/assets/audio/`. If no audio directory is available, staging
keeps the existing `assets/audio` files and prints a warning, so a rebuild
without `SDV_AUDIO_DIR` never deletes tracked clips; the game then starts with
whatever audio is already staged.

The build requires:

- `MINIAUDIO_PS3_ROOT` (default `../ps3libs/miniaudio-ps3`);
- `MINIAUDIO_DIR`, taken from the environment or the first existing of
  `../sources/miniaudio` and `../../sources/miniaudio`.

The large miniaudio implementation object is cached in
`build/ps3/audio-obj` and only rebuilt when an audio source changes.

## Runtime layout

```text
/app_home/
  assets/
    audio/
      hoeHit.wav
      wateringCan_0.wav
      ...
      music/
        spring1.mp3
        springtown.mp3
        winter_day_ambient.mp3
  sdv.fake.self
  save.xml
```

The game logs `[sdv-audio] cellAudio ready: N cues, 48000 Hz, 2 ch` when the
device starts, `[sdv-audio] music <name>` on a track change, and
`music frames written=... consumed=... underruns=...` on a clean shutdown.

## Volume controls

Hold **L2** or **Select** and use:

| Input | Action |
| --- | --- |
| Up / Down | Master volume +/- 5% |
| Right / Left | Music volume +/- 5% |
| Cross (X) | SFX volume +5% |
| Triangle (V) | SFX volume -5% |

A volume panel appears below the HUD while the modifier is held and for about
three seconds after a change. **Select alone** still toggles 30/60 Hz
presentation; using a volume chord suppresses that toggle.

Defaults are master 85%, SFX 90%, and music 55%.

## bones_audio

The backend lives in [bones_audio](https://github.com/bundo-technologies/bones_audio),
a neutral API (`audioInit/audioCue/audioPlay/audioMusic/audioUpdate`) with the
PS3 backend in `src/ps3/audio.c` and a headless backend for host tests. The game
registers the cue table at boot (`src/stardew_ps3/platform/audio.nim` +
`audio_cues.nim`), generated by `tools/gen_audio_cues.py` from
`build/audio/manifest.json` and the gains the old C table used to carry, so the
`Sfx` enum is the only cue id source. The old `platform/ps3/audio_bridge.c` is
gone; `ba_cue(index, gain, files, count)` replaces it.

Limits pinned by the contract: 64 cues, 4 variants per cue, 24 voices, a
64-entry play queue, 48 kHz stereo f32.

## Planned: SPU MP3 decode

The follow-up phase moves MP3 decode from the PPU to the SPUs: the compressed
bitstream and the PCM ring stay in main memory and are moved by DMA, the
decoder runs in SPU local store, and the PPU only enqueues and consumes. This
is a deliberate, documented exception to the project's "no SPU use" rule,
made because MP3 decode on the game thread is the remaining stutter risk.
There will be a build-time or runtime fallback to the PPU path.

## Positional audio

`sim/sound.nim` mirrors `SoundsHelper.GetVolumeForDistance`: a sound from
another location is inaudible, a sound without a position plays at full
volume, and a positioned sound fades linearly to silence at 12 tiles. There is
no stereo pan in vanilla, only this volume factor.

`bones_audio`'s ABI has no per-voice gain (`bindings/audio.h` only exposes
`ba_play(int cue)`). The fallback registers a half-gain duplicate of the
positional cues (`grassyStep`, `stoneStep`, `woodyStep`, `sandyStep`,
`thudStep`, `hoeHit`) right after the `Sfx` enum (cue ids 58..63 today), so
distance selects the full cue, the half-gain cue, or silence. `coin` and
`pickUpItem` lost their duplicate in wave 17: nothing plays them through
`audioPlayCueAt`, and the two ids were needed for the animal-tool cues. A continuous gain needs
`ba_play_at(cue, gain)` (or pan) in the external `bones_audio` checkout; the
port cannot add it without changing that repository. `platform/audio.nim`
is the single place that would forward it.

## Current limitations

- Rain keeps the `rain` music track plus the one-shot `rainsound` cue from the
  vanilla random ambience roll; there is no separate layered rain hiss.
- Festival themes are staged but only event scripts trigger them; there is no
  festival-day playlist in the director.
- Mine *songs* are not modelled (only area ambience); beach/woods ambience and
  indoor loops (fire, crackle) are staged but not selected by the director.
- Monster hit/death cues are chosen from the Data/Monsters name carried by
  `MonsterState.dataName` (`host/locations.monsterHitSfx`/`monsterDeathSfx`):
  slime, skeleton, shadow, serpent, magma and golem families have their own
  extracted pair, everything else keeps `hitEnemy`/`monsterdead`. Families
  whose XACT cue was not extracted (bat, fly, crab, ghost, ...) still share the
  generic pair.
- Lightning now follows vanilla's two-roll split (`Utility.cs:3427-3507`):
  a big flash plays `thunder` immediately, a small flash queues
  `thunder_small` 500-1500 ms later plus the optional second screen flash
  (`Farm.cs:1605-1619`). `sim/climate_visual` keeps a small DelayedAction queue
  (8 entries, drained per fixed step) and the host plays the fired cue. The
  flash alpha still comes from the deterministic strike stream rather than
  `Game1.random`.
- The Farm-side branch of a big strike is modelled (`Utility.cs:3437-3500`):
  two picks over the Farm's lightning rods charge the first rod without a
  held object with a battery pack (`(O)787`, ready in the morning, 1000 ms
  shake, `Farm.cs:3447-3452`), and otherwise the `0.25 - luck` roll picks one
  terrain entry whose crop is killed (`HoeDirt.cs:768-778`, `Crop.Kill`
  `Crop.cs:824-828`). The terrain pick consumes the world RNG like vanilla's
  `TryGetRandom` (`Utility.cs:1234-1251`). The roll runs before 24:00 whenever
  `isLightning` is set (`Game1.cs:5897`), even indoors: only the flash and
  thunder check the current location. Approximation: the port's terrain
  dictionary types HoeDirt only, so fruit trees (the 4-day struck countdown)
  and the bolt sprite are not modelled, and the flash alpha draw still uses
  the local strike stream.
- Rain stop has no audio action. `rainsound` is a one-shot cue and the
  `bones_audio` ABI has no loop handle or stop call, so `csRainStop` is
  deliberately a no-op: the cue is simply not re-triggered after the weather
  clears, and the `rain` music track stops through the music director's fade.
  A true rain loop would need a loop/stop API in the external backend.
- The numbered location songs (`spring1`..`winter3`) are staged but unused.
  Vanilla selects them through `GetMorningSong` using each location's
  `monthlyNonRainyDayCount` (`GameLocation.cs:3133-3164`,
  `LocationWeather.cs:23`), a per-location weather counter the port does not
  model yet; with one music track the seasonal ambience already wins the
  channel. `GetLocationSpecificMusic` / the map `Music` property
  (`GameLocation.cs:3420-3470`) are likewise not wired.
- Weather debris draws its random gust/animation branches from the climate
  layer's private xorshift, not `Game1.random`, so the visual never shifts the
  gameplay RNG stream. The distribution is the same; the sequence differs.
- Music is not driven by `Data/LocationContexts`: the port's `LocationContext`
  carries only weather fields, and `build/audio/music` has no per-location
  tracks (only seasonal day/night ambience, Town and rain). Beach, Desert,
  Ginger Island and festivals therefore reuse the generic outdoor/season table;
  the mine already gets its area ambience from `MineShaft.getMineArea`.
- The shears and milk-pail cues are wired (`sfxScissors`, `sfxMilking`, played
  from the husbandry harvest in `host/session.nim` and from event scripts), but
  their WAVs (`scissors.wav`, `Milking.wav`) were extracted in wave 17 to the
  lane output, not into `build/ps3/run/assets/audio`; they must be staged
  before the device run. Re-extract with
  `tools/extract_audio.py --cues Milking,scissors`.
- The port has one music track: ambience and a song cannot play together, so
  the mine ambience replaces the song rather than layering under it. There is
  also no per-voice gain (see Positional audio); continuous attenuation would
  need `ba_play_at(cue, gain)` in the external `bones_audio` checkout.
- The cellAudio backend and music decoder have been validated in RPCS3 with
  the port. They have not yet run on a physical PS3.
- Extracted WAV/MP3 files are local-only and are intentionally excluded from
  the delivery package.
