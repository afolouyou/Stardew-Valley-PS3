# Console session procedure (PS3 hardware)

How to get files onto the console, install or iterate the build, run it, and
collect evidence. Written from the code and the coordinator's practical notes
(2026-12-13). Anything not backed by the tree or by a verified command is
marked **pending**.

Status: read-only survey. The device lane belongs to the coordination; this
document is the procedure, not an invitation to run it.

## 1. Network

The console runs HEN with FTP and webMAN available. FTP is anonymous (no
credentials) and webMAN serves HTTP on the same LAN.

> **Building from a git worktree.** `tools/build_ps3.sh` looks for the toolchain
> and the sibling checkouts by walking up from the repository root, so a
> worktree under `/tmp` finds nothing and stops with "no PS3 toolchain found".
> Export the absolute paths instead:
>
> ```sh
> PS3DEV=/home/folou/Container/sources/ps3dev \
> BONES_RHI_ROOT=/home/folou/Container/projects/bones_rhi \
> BONES_AUDIO_ROOT=/home/folou/Container/projects/bones_audio \
> MINIAUDIO_PS3_ROOT=/home/folou/Container/sources/miniaudio \
> SDV_AUDIO_DIR=$PWD/build/audio tools/build_ps3.sh --debug
> ```
>
> Copy `build/ps3/run/assets` into the worktree rather than symlinking it: the
> script deletes and recreates staging files, and through a symlink that
> deletes the real assets of the main checkout.

- Address: the console's LAN IP, shown in the XMB network settings or by
  webMAN.
- List a directory:

  ```sh
  curl -s ftp://<console-ip>/dev_hdd0/game/SDVPS3000/USRDIR/
  ```

- Send a file (iteration path, see §2):

  ```sh
  curl -T EBOOT.BIN ftp://<console-ip>/dev_hdd0/game/SDVPS3000/USRDIR/EBOOT.BIN
  curl -T save.xml   ftp://<console-ip>/dev_hdd0/game/SDVPS3000/USRDIR/save.xml
  ```

- Pull a file:

  ```sh
  curl -o sdv-boot.log ftp://<console-ip>/dev_hdd0/tmp/sdv-boot.log
  ```

- webMAN (HTTP) answers at the root (`http://<console-ip>/`, version
  1.47.50g MOD). File downloads over HTTP follow the same absolute path
  layout, e.g. `http://<console-ip>/dev_hdd0/tmp/sdv-boot.log`.
  Installing a `.pkg` through the webMAN API does **not** work: `/install.ps3`
  with a local path (`?/dev_hdd0/packages/x.pkg` or `?path=...`) returns
  `ERROR: Invalid URL` (tested by the coordination, 2026-12-13); `/mount_iso.ps3`
  works but is for ISOs, not `.pkg`. Do not document an install API as if it
  existed.

Paths used by this game:

| Path | Contents |
| --- | --- |
| `/dev_hdd0/packages/` | installable `.pkg` files |
| `/dev_hdd0/game/SDVPS3000/USRDIR/` | the installed game (`EBOOT.BIN`, `save.xml`, `save_default.xml`, `assets/`, optional `debug_start.txt`) |
| `/dev_hdd0/tmp/` | logs and diagnostic flag files, writable |

The install root is resolved at boot: `/app_home` if it has
`assets/data/shops.json`, else `/dev_hdd0/game/SDVPS3000/USRDIR`
(`src/ps3_main.nim:1582-1587`). Under HEN with a fake package, `/app_home` is
generally not mounted, so the installed USRDIR wins (the code comment at
`src/ps3_main.nim:32-36` records the ENOENT probe).

## 2. Installing

Official path:

1. Copy the `.pkg` to `/dev_hdd0/packages/`.
2. On the XMB go to **Package Manager** and install it.
3. Launch from the game column.

Iteration path (what was actually used):

- Replace files inside the installed `USRDIR` by FTP, e.g. `EBOOT.BIN`
  extracted from the built package stage, `assets/data/*.json`, `save.xml`.
- Do **not** reinstall the package for every change.

The package is the official artifact
(`tools/package_pkg.sh:1-12`); FTP replacement is for iteration only and can
leave the install in a mixed state (new EBOOT with old assets, or the
reverse). After an FTP replacement the next package install overwrites the
same files, so keep a copy of anything you replaced.

Note: `tools/package_pkg.sh` writes a fake package with an NPDRM EBOOT
(`drmType` 3, free) (`tools/package_pkg.sh:5-6,65-66`), and the content id
defaults to `UP0001-SDVPS3000_00-0000000000000000`
(`tools/package_pkg.sh:30-34`).

## 3. Running and collecting

The boot log is `/dev_hdd0/tmp/sdv-boot.log`, opened on the first
`sdv_log` call and rewritten at each boot (`platform/ps3/main.c:61-75`). The
same lines also go to stderr, which the console does not show.

Line meanings:

| Line | Meaning | Evidence |
| --- | --- | --- |
| `main start`, `host allocated`, ... | boot milestones in order | `platform/ps3/main.c:298-335` |
| `frame N fps X.Y heap top: 0x... cmds a/b/c tex T` | once per 60 frames: fps, heap top (`sbrk(0)`), and the RHI counters submitted/drawn/dropped + live textures | `platform/ps3/main.c:595-615` |
| `present slow Nms` | one present took more than 200 ms (vblank/flip suspicion) | `platform/ps3/main.c:585-592` |
| `stall Nms` | more than 1 s between frames (watchdog; the last timestamp before a freeze) | `platform/ps3/main.c:533-543` |
| `command overflow: frame truncated` | `rhi_draw` accepted fewer commands than built (8192 cap) | `platform/ps3/main.c:575-578` |
| `audio disabled by sdv-noaudio` | audio skipped by the flag file | `platform/ps3/main.c:400-410` |
| `save skipped by sdv-nosave` | the shutdown save was skipped | `src/ps3_main.nim:2196-2202` |

Reading the counters: if a freeze follows `cmds` close to 8192 or `dropped`
above 0, suspect the command burst; if the stream is idle, suspect the
FIFO/present side. If `heap top` climbs with the freeze, suspect heap/RSX
arena collision.

## 4. Diagnostic flags

Create the file on the console (FTP or webMAN):

| Flag | Effect | Evidence |
| --- | --- | --- |
| `/dev_hdd0/tmp/sdv-nosave` | skips the save written at shutdown, protecting the packaged baseline | `src/ps3_main.nim:2196-2202` |
| `/dev_hdd0/tmp/sdv-noaudio` | boots without initialising audio (no music, no SFX) | `platform/ps3/main.c:400-410` |
| `/dev_hdd0/tmp/sdv-probe.log` | written by the boot path probe (which roots are readable) | `platform/ps3/main.c:125-140` |

Warning: `sdv-noaudio` persists until deleted and silently masks every audio
gate. Delete it before any audio test:

```sh
curl --user anonymous: -Q 'DELE /dev_hdd0/tmp/sdv-noaudio' ftp://<console-ip>/
```

`-Q` sends a raw command on the control channel after login; the path is
absolute. Verified on the console by the coordination (2026-12-13).

## 5. debug_start.txt

Place `debug_start.txt` in the install root (e.g.
`/dev_hdd0/game/SDVPS3000/USRDIR/debug_start.txt`). It is read at boot
(`src/ps3_main.nim:1714-1715`) and selects the starting location:

| Value | Start |
| --- | --- |
| `farm` | Farm, default spawn (`:1727,1776-1777`) |
| `shipping` | Farm by the shipping bin (`:1716,1772-1773`) |
| `door` | Farm house door (`:1717,1774-1775`) |
| `farmgate` | Farm gate (79,17) (`:1724,1766-1767`) |
| `busstop` | Bus Stop (11,23) (`:1723,1764-1765`) |
| `busgate` | Bus Stop gate (43,23) (`:1725,1768-1769`) |
| `town` | Town (0,54) (`:1718,1756-1757`) |
| `townbridge` | Town bridge (54,99) (`:1719,1760-1761`) |
| `townwater` | Town water (58,99) (`:1720,1762-1763`) |
| `townpierre` | In front of Pierre's door, 09:00 (`:1721,1758-1759`) |
| `seedshop` | SeedShop entry tile (`:1722,1770-1771`) |
| `craftmenu` | Opens the crafting menu (`:1726`; see `docs/UX_AUDIT.md:145`) |

Anything else is logged (`debug start <value>`) and ignored; without the file
the game starts at the save's location (`:1741-1742`).

## 6. Risks

- **Save corruption on power-off**: the save is written at shutdown
  (`src/ps3_main.nim:2196-2202` -> `saveNow`). Cutting power mid-write can
  corrupt it; `writeAtomic` renames a temp file, which limits but does not
  remove the risk (`src/stardew_ps3/fileio.nim:55-88`). Keep a copy of
  `save.xml` before long sessions, or use `sdv-nosave` when you do not want
  the session to touch it.
- **Package seed**: the package ships `USRDIR/save_default.xml` from
  `build/ps3/run/save.xml` (`README.md:150-156`). On boot, if `save.xml` is
  missing or empty, `sdv_init` adopts `save_default.xml` **in memory only** and
  keeps running (`src/ps3_main.nim:1610-1624`); the seed is never written over
  the player's save, and the first real save lands in `save.xml`. Installing a
  new package does not overwrite an existing save, but a fresh install boots
  from the save that was staged at package time.
  Consequence: on a fresh install nothing is written until the first save. If
  the player never saves, `USRDIR/save.xml` is never created; the first
  `saveNow` (or the shutdown save) is what creates it. Not copying the seed is
  deliberate: the code comment says writing to USRDIR before the first frame
  can fail or block on hardware (`src/ps3_main.nim:1611-1617`).
- **No `/app_home`**: under HEN with a fake package the mount is usually
  absent, so code or docs that assume `/app_home` fail on hardware; the game
  falls back to `/dev_hdd0/game/SDVPS3000/USRDIR` (`src/ps3_main.nim:32-36,
  1582-1587`). `platform/ps3/main.c:387-399` probes both roots for the audio
  directory.
- **Mixed install after FTP updates**: EBOOT, assets and save can come from
  different builds. The `EBOOT.BIN` sent by FTP must come from the `pkg-stage`
  of the **same build**: `tools/package_pkg.sh` makes the NPDRM EBOOT and the
  package from the same `sdv.stripped.elf` (`tools/package_pkg.sh:65-66`), so
  mixing an EBOOT from one build with assets from another produces a binary
  nobody can reproduce. Record the EBOOT hash in every test note.
- **FTP writes are not atomic**: an interrupted upload leaves a truncated
  `EBOOT.BIN` or asset. After every upload, compare the size with the local
  file:

  ```sh
  curl -sI ftp://<console-ip>/dev_hdd0/game/SDVPS3000/USRDIR/EBOOT.BIN | grep -i content-length
  stat -c %s build/ps3/pkg-stage/USRDIR/EBOOT.BIN
  ```

  Re-upload if they differ.

## 7. Quick session checklist

1. Confirm the console IP and that FTP answers: `curl -s ftp://<ip>/dev_hdd0/`.
2. Optional: copy `save.xml` from USRDIR to the PC before running.
3. Upload the new `EBOOT.BIN` (and changed assets) by FTP, or install the
   `.pkg` from `/dev_hdd0/packages/`.
4. Remove stale flags (`sdv-noaudio`, `sdv-nosave`) unless intended.
5. Launch the game, wait for the first screen.
6. Pull `/dev_hdd0/tmp/sdv-boot.log` and grep for `stall`, `present slow`,
   `command overflow`, `frame`.
7. Save evidence with the EBOOT hash, package version and log excerpt.

## 8. Testing 1080p output

Auto is 100%, vanilla's default: `singlePlayerDesiredUIScale` starts at -1 and
resolves to `desiredBaseZoomLevel`, which defaults to 1.0
(Options.cs:285,503-534; Game1.cs:3745-3749). At 1080p the UI render target is
therefore the full 1920x1080 (Game1.cs:2523-2525): UI elements keep their 720p
pixel size, edge-anchored widgets pin to the real 1920x1080 edges and menus are
centred in the larger viewport. The Options page still offers an explicit 150%,
which maps the 720p composition onto the screen (the old default look).

Before the run:

1. Set the console to 1080p (XMB > Settings > Display Settings > Video Output
   Settings). Auto looks the same at 720p and 1080p by design; pick 150% in
   Options if you want the enlarged composition.
2. Snapshot `save.xml` and remove `/dev_hdd0/tmp/sdv-nosave` only if the run is
   allowed to write.

What to check in `sdv-boot.log` and on screen:

| Evidence | Expected |
| --- | --- |
| `[sdv] resolution 1920x1080` | the C shim read the real video mode (`platform/ps3/main.c:332`) |
| buffer allocation | 2 x 8.29 MB colour plus a 4.15 MB Z16 depth, all RSX local (`core.c`); 19.78 MiB total versus 8.79 MiB at 720p |
| UI composition | Auto/100% matches vanilla: the GameMenu is 880x680 centred in 1920x1080 (about 46% of the width). At the explicit 150% it fills about 69% (1320 of 1920) |
| text | same pixel size as 720p at Auto; 150% scales it with the rest. Nearest sampling, so strokes can look uneven at 150% — expected, the font is a bitmap atlas |
| frame pacing | the fixed-step accumulator is unchanged, so the clock and walking speed must match the 720p run |

If the log says 720x? on a 1080p console, the video mode query failed and the
fallback kicked in; record the mode reported by the console settings and do not
chase the UI scale first.

Symptom to expect if the scale did not reach the layout: the UI draws in the
top-left quadrant at original pixel sizes — that means `setUiScaleForScreenHeight`
was not called or the height never arrived, not that 1080p rendering is broken.

