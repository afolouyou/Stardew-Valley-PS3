# Running the port on Linux

The Linux host runs the same simulation, save and clock core as the PS3 entry
point, with the renderer and audio backends chosen at compile time. Four useful
shapes exist: headless (null RHI, null audio), Vulkan offscreen (image gates),
Vulkan + X11 window, and Vulkan + SDL3 window (gamepad, native Wayland).

Status: written from the tree at 2026-12-12. Where the coordinator's brief and
the code disagreed, the code wins and the difference is called out as pending.

## 1. Dependencies

| Need | Why | Evidence |
| --- | --- | --- |
| Nim >= 2.2.0 | `std/syncio` in `fileio` | `StardewValleyPS3.nimble:11` |
| A C compiler (`cc`) | Vulkan/audio C backends and the X11 window are compiled into the host binary | `StardewValleyPS3.nimble:112-135` |
| `bones_rhi` checkout | renderer, selected by `-d:bonesRhiNull` / `-d:bonesRhiVulkan` | `StardewValleyPS3.nimble:15-27` |
| `bones_audio` checkout | audio, selected by `-d:bonesAudioNull` / `-d:bonesAudioDesktop` | `StardewValleyPS3.nimble:29-37` |
| Vulkan loader + a Vulkan 1.3 device (`maxImageDimension2D >= 4096`) | only for `buildlinuxvk` / `buildlinuxaudio` | `bones_rhi/src/vk/device.c:784-785,866,894-895`, `StardewValleyPS3.nimble:124` |
| X11 development headers (`libX11`) | only for the window path; the backend defines `VK_USE_PLATFORM_XLIB_KHR` unless `BVK_NO_XLIB` | `bones_rhi/src/vk/device.c:56-61`, `StardewValleyPS3.nimble:124` |
| SDL3 development package (`-lSDL3`) | only for `buildlinuxsdl`, the host that reads a gamepad | `StardewValleyPS3.nimble:218-243` |
| `miniaudio` checkout | only for builds with desktop audio (`buildlinuxvk` by default, `buildlinuxaudio`) | `StardewValleyPS3.nimble:109-116,120-127` |
| ALSA or PulseAudio at runtime | only for builds with desktop audio; miniaudio loads the backend dynamically | `bones_audio/src/bones_audio.nim:3-6`, `src/linux_main.nim:196-198` |

`buildlinux` links the **null** audio backend and needs no sound device. The
Vulkan window build has sound **by default**; `nimble buildlinuxvk --
--no-audio` opts out and links null instead (`StardewValleyPS3.nimble:99,122`).
The "ALSA/Pulse via miniaudio" requirement therefore applies to
`buildlinuxvk` (default) and `buildlinuxaudio`, not to the `--no-audio`
variant. Without a device the run continues muted and exits 77.

Checkout lookup: `BONES_RHI_ROOT` / `BONES_AUDIO_ROOT` first, then
`../bones_rhi` / `../../sources/bones_rhi` (same for audio)
(`StardewValleyPS3.nimble:15-37`).

## 2. Build

Run from the repository root. Each task prints the exact `nim c` line it runs.

| Task | Command | Output | Backends |
| --- | --- | --- | --- |
| Host tests | `nimble test` | `build/tests/all`, `build/tests/rhi_golden` | null RHI + null audio (`StardewValleyPS3.nimble:40-52`) |
| Fast host tests | `nimble testfast` | same binaries, `-d:release --opt:speed` | null (`:54-66`) |
| Headless host | `nimble buildlinux` | `build/linux/sdv_linux` | null RHI + null audio (`:95-103`) |
| Vulkan host (default) | `nimble buildlinuxvk` | `build/linux/sdv_linuxvk` | Vulkan (offscreen + X11 swapchain) + desktop audio (`:106-135`) |
| Vulkan host, silent | `nimble buildlinuxvk -- --no-audio` | same binary | Vulkan + null audio (CI, no sound card) |
| Vulkan host on SDL3 | `nimble buildlinuxsdl` | `build/linux/sdv_linuxsdl` | Vulkan (offscreen + SDL3 swapchain) + desktop audio, gamepad (`:218-243`) |
| SDL3 host, silent | `nimble buildlinuxsdl -- --no-audio` | same binary | Vulkan + null audio (used by the gate) |
| Vulkan-less desktop audio | `nimble buildlinuxaudio` | `build/linux/sdv_linuxaudio` | null RHI + desktop audio (`:118-133`) |

`buildlinuxvk` compiles four bones_rhi C files plus `platform/linux/x11_window.c`
and links `-lvulkan -lX11 -lm` (`StardewValleyPS3.nimble:112-127`). There is no
CMake step for Linux.

`buildlinuxsdl` compiles the same four bones_rhi files plus
`platform/linux/sdl_host.c`, links `-lvulkan -lSDL3 -lm`, and compiles the host
with `-d:sdvSdlHost`. The two hosts differ only in the C shim: the Nim frame
loop, input bitmask and renderer are shared, so a fix in `linux_main.nim` lands
on both. Prefer SDL3 for playing: it picks the native Wayland driver when the
session has one, reads a real gamepad, and handles hot-plug. The X11 build
remains because it needs no SDL3 at build time; it runs under XWayland with a
keyboard only.

Other host tasks that exist: `nimble checkhost`, `nimble preview`, `nimble cli`
(`StardewValleyPS3.nimble:68-92`).

## 3. Running

### Modes

| Mode | Binary | Command |
| --- | --- | --- |
| Headless simulation | `build/linux/sdv_linux` | `./build/linux/sdv_linux --frames 600 --assets build/ps3/run/assets --save /tmp/sdv/save.xml` |
| Vulkan offscreen image | `build/linux/sdv_linuxvk` | `./build/linux/sdv_linuxvk --render-frames 1 --ppm /tmp/sdv/frame.ppm` |
| Vulkan window (X11) | `build/linux/sdv_linuxvk` | `./build/linux/sdv_linuxvk --window --frames 600` |
| Vulkan window (SDL3) | `build/linux/sdv_linuxsdl` | `./build/linux/sdv_linuxsdl --window --frames 600` |
| Title screen (SDL3) | `build/linux/sdv_linuxsdl` | `./build/linux/sdv_linuxsdl --window --title --frames 600` |
| Scripted gamepad run | `build/linux/sdv_linuxsdl` | `./build/linux/sdv_linuxsdl --window --frames 600 --pad-script 30:south:1\;31:south:0` |

`--title` runs the session's own title state (`host/session.nim`, the same code
as the console) and only exists with `--window`: arrows move the four rows,
Cross/Return confirms, Load fades into the already-loaded save, Exit requests a
clean quit. New and Co-op print a notice because the port has no new-game or
co-op flow. The full entrance is 18.8 s of vanilla timeline
(`TitleEntranceTotalMs`); Cross/Return skips it. Without `--title` the host
skips the splash and the title and starts in the world.

`--window` on the null build prints `window: SKIP (needs the Vulkan build,
buildlinuxvk)` and exits 0 (`src/linux_main.nim:184-185`). `--window` with no
`DISPLAY` prints `window: SKIP (no X11 display)` and exits 0
(`src/linux_main.nim:178-181`).

### Arguments

| Flag | Meaning | Evidence |
| --- | --- | --- |
| `--frames N` | simulation frames; also the frame budget in window mode (default 600) | `src/linux_main.nim:30,56-65,249-253` |
| `--render-frames N` | build and draw N frames offscreen; implies the Vulkan path for images | `src/linux_main.nim:66-75,215` |
| `--ppm FILE` | where the offscreen readback is written (default `build/linux/frame.ppm`) | `src/linux_main.nim:51,358-390` |
| `--screenshot FILE.ppm` | write the last frame; Vulkan only | `src/linux_main.nim:103-107,346-353` |
| `--window` | open the X11 window and present | `src/linux_main.nim:93-94,176-185` |
| `--menu-at N` | open the GameMenu at frame N | `src/linux_main.nim:95-102,286-288` |
| `--title` | run the title screen before the world; needs `--window` | `src/linux_main.nim:144-145,625-760` |
| `--spawn` | place the farmer at the map's safe spawn when the save has no position | `src/linux_main.nim:142-143,545-550` |
| `--shop ID` | open a shop session at frame 0 (`General`, a location's shop id, ...) | `src/linux_main.nim:146-150` |
| `--pad-script S` | inject SDL gamepad events: `frame:button:1;frame:button:0`, buttons `south east west north back start l1 r1 dpad_up dpad_down dpad_left dpad_right`, plus `added`/`removed` for hot-plug. SDL3 host only | `src/linux_main.nim:53-79,151-166` |
| `--assets DIR` | asset root (needs `data/` and `maps/`) | `src/linux_main.nim:86-90,150-154` |
| `--save FILE` | save path; the file must already exist | `src/linux_main.nim:81-85,155-160` |
| `--write-save` | actually write the save back (opt-in) | `src/linux_main.nim:108-109,411-421` |
| `--expect-identical` | exit 1 if the round-trip changed the XML | `src/linux_main.nim:91-92,431-433` |

### Asset and save resolution

Assets, first directory that contains both `data/` and `maps/`:
`--assets`, `$SDV_ASSETS`, `$XDG_DATA_HOME/stardew-ps3/assets` (or
`~/.local/share/stardew-ps3/assets`), `./assets`, `build/ps3/run/assets`
(`src/stardew_ps3/platform/linux.nim:38-53`).

Save: `--save`, `$SDV_SAVE`, `$XDG_DATA_HOME/stardew-ps3/save.xml` if it
exists, `./save.xml` if it exists, `save.xml` beside the staged assets if it
exists, otherwise the XDG path (`src/stardew_ps3/platform/linux.nim:55-73`).
The file must exist: the host never seeds a save
(`src/linux_main.nim:155-160`).

### Save writing (current contract)

Writing is **opt-in**: without `--write-save` the host prints
`save write: skipped (use --write-save)` and leaves the file untouched
(`src/linux_main.nim:411-421`). `--expect-identical` still compares the
in-memory round-trip with the original and exits 1 on any change
(`src/linux_main.nim:431-433`). If you do pass `--write-save`, point `--save`
or `SDV_SAVE` at a copy, not at the save you care about.

### Exit codes

| Code | Meaning | Evidence |
| --- | --- | --- |
| 0 | frames ran; a requested identical round-trip held; or a window was skipped for a missing prerequisite | `src/linux_main.nim:13-15,178-185` |
| 1 | bad assets/save, renderer init failed, upload/present failed, write failed, or `--expect-identical` mismatch | `src/linux_main.nim:150-160,192-195,226-246,431-433` |
| 2 | bad arguments (usage is printed) | `src/linux_main.nim:58-112` |
| 77 | desktop-audio build could not open an output device (the run itself completed) | `src/linux_main.nim:196-198,434-436` |

## 4. Input (both hosts)

Both C shims fold input into the same held-key bitmask (`SDL` and `X11`), and
`src/linux_main.nim` reads only that mask, so the two hosts behave the same.

| Key | Bit | Effect |
| --- | --- | --- |
| Up / Down / Left / Right | 0x01 / 0x02 / 0x04 / 0x08 | movement; menu and shop cursor; title row |
| `X` | 0x10 | Cross: use the tool, confirm, open the menu, confirm in the title |
| `C` | 0x20 | Circle: back / close, or the crafting shortcut, matching the pad |
| `Z` | 0x40 | Square: secondary click in the menu |
| `V` | 0x80 | Triangle: crafting tab shortcut |
| `Q` / `E` | 0x100 / 0x200 | L1 / R1: previous / next hotbar slot, and menu tabs |
| `Return` | 0x400 | Start: open the menu, confirm in the title, skip the entrance |
| `Space` | 0x800 | Select |
| `Escape` | — | closes the window |
| `F11` | — | SDL3 only: toggle fullscreen |

`platform/linux/x11_window.c:12-30` and `platform/linux/sdl_host.c:57-73` decode
the same keysyms; `src/linux_main.nim` maps the mask to the arguments of
`Session.tickSession` (up/down/left/right, use/useHeld, prev/next slot, menu,
craft, craft tab, secondary, audio modifier). The key effect column above is
that mapping, not a separate desktop state machine.

The SDL3 host also reads a real gamepad (`platform/linux/sdl_host.c:77-124`):

| Pad | Bit | Notes |
| --- | --- | --- |
| south / east / west / north | Cross / Circle / Square / Triangle | positional, so a Nintendo pad's south is Cross |
| D-pad and left stick | direction bits | stick deadzone 0.25, D-pad and stick are OR-ed |
| L1 / R1 | hotbar and menu tabs | |
| triggers | L2 / R2 | threshold 0.5 |
| Start / Back | 0x400 / 0x800 | |
| hot-plug | — | `GAMEPAD_ADDED`/`REMOVED` open/close the pad without stopping the loop |

`--pad-script` injects the same `SDL_EVENT_GAMEPAD_BUTTON_*` events into the
normal SDL queue, so a scripted run exercises exactly the hardware path
(`platform/linux/sdl_host.c:316-340`).

Why this differs from RPCS3: the emulator maps the keyboard to the **PS3 pad**
through its own profile and the game reads the pad through `ioPad`; the Linux
host bypasses that layer entirely and feeds `PlayerInput` directly. There is no
volume chord on this host.

## 5. Troubleshooting

| Symptom | Cause | What happens / what to do |
| --- | --- | --- |
| `window: SKIP (no X11 display)` | `DISPLAY` unset or unreachable | exit 0; use the headless or `--render-frames` path (`src/linux_main.nim:178-181`) |
| `window: SKIP (needs the Vulkan build, buildlinuxvk)` | ran `sdv_linux` instead of `sdv_linuxvk` | exit 0; rebuild with `nimble buildlinuxvk` (`src/linux_main.nim:184-185`) |
| `bones_rhi backend failed to init (last error N)` | no Vulkan loader/ICD, or the device lacks a required limit | **exit 1 today**, not a skip (`src/linux_main.nim:192-195`, `bones_rhi/src/vk/device.c:894-895`). Use the system Vulkan tools to confirm the ICD. |
| `audio: SKIP (no output device); continuing muted` | desktop-audio build with no ALSA/Pulse device | the run continues; the process exits 77 at the end (`src/linux_main.nim:196-198,434-436`). Null-audio builds never hit this. |
| Save changed unexpectedly | `--write-save` was passed and the simulation advanced | expected; rerun with a copy or without `--write-save` (`src/linux_main.nim:411-421`) |
| `save not found: ...` | no save at the resolved path | pass `--save`, set `SDV_SAVE`, or place one in the XDG data dir (`src/linux_main.nim:155-160`, `src/stardew_ps3/platform/linux.nim:55-73`) |

## 6. Known limitations

- **No swapchain on PS3.** The RSX backend presents with GCM flips; the Vulkan
  swapchain is the desktop path only (X11 or SDL3)
  (`bones_rhi/src/vk/device.c:24-30`, `bones_rhi/docs/RHI_CONTRACT.md:104-115`).
- **No SPU decode.** MP3 decoding runs on the game thread; the SPU path is
  planned, not shipped (`AGENTS.md`, audio section).
- **HUD text is still the baked 15x14 font**, while menus already use the
  SpriteFont atlas: `hud_view.nim` emits `uiText`, `menu_draw.nim:113` binds
  `beginText` and `font.nim:174-179` calls `rhiTextFont`. The coordinator's
  note that "menu text is baked" is stale; the baked text is the HUD.
- **Sound is the `buildlinuxvk` default.** `audioBoot` registers the whole
  Sfx table and the loop calls `audioUpdate` once per frame;
  `-- --no-audio` links the null backend instead. Without a device the run
  continues muted and exits 77.
- **The desktop host is a Session shim, not a second game.** `linux_main.nim`
  resolves the Linux paths, maps input and calls `Session.initSession`,
  `tickSession` and `drawFrame`; menus, dialogue, NPCs, crafting, sleeping,
  shipping, machines, warps and every location therefore behave the same on
  desktop and console. Only the harness flags (`--fishing`, `--pad-script`,
  `--menu-at`, `--shop`, `--clock`, `--spawn`, `--title`) are adapters around
  that session.
- **`--fishing` is a harness widget.** It drives the standalone BobberBar
  minigame and draws it over the session frame for PPM evidence; the live rod
  flow is the session's own fishing state.
- **Window mode runs on real time.** With `--window` the loop keeps the same
  fixed 1/60 s accumulator as `platform/ps3/main.c:576-588` (0..30 steps per
  present, backlog dropped); headless `--frames N` stays one deterministic step
  per iteration.
- **Vulkan clear is deferred** to the next `rhi_begin_frame`
  (`bones_rhi/src/vk/device.c:2222-2225`); do not write tests that clear
  mid-frame.

## 7. Quick start

```sh
# 1. host regression suite
nimble test

# 2. headless run against a copy of a save
cp save.xml /tmp/sdv-save.xml
./build/linux/sdv_linux --frames 600 \
  --assets build/ps3/run/assets --save /tmp/sdv-save.xml

# 3. one Vulkan frame to a PPM
nimble buildlinuxvk
./build/linux/sdv_linuxvk --render-frames 1 --ppm /tmp/sdv-frame.ppm

# 4. interactive window on SDL3 (gamepad, native Wayland): title, then world
nimble buildlinuxsdl
./build/linux/sdv_linuxsdl --window --title --frames 600

# 5. interactive window on the X11 shim, keyboard only
./build/linux/sdv_linuxvk --window --frames 600
```
