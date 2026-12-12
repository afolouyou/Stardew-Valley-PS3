# RHI / audio migration map

`ps3_rsx2d` + `platform/ps3/audio_bridge.c` → `bones_rhi` + `bones_audio`

Status: read-only survey, 2026-12-12. The old notes in this session describe
`ps3_rsx2d`; this file says, concept by concept, what is still true, what was
renamed and what changed meaning. Treat anything not listed here as
"unverified against the new backend".

Sources

- Old render: `ps3libs/ps3_rsx2d/lib/include/ps3_rsx2d.h`,
  `.../lib/src/ps3_rsx2d.c`, `.../lib/src/ps3_rsx2d_ui.c`,
  `.../lib/src/ps3_rsx2d_font.h`
- New render: `bones_rhi/bindings/rhi.h`, `src/bones_rhi.nim`,
  `src/rsx/core.c`, `src/rsx/ui.c`, `src/rsx/font.h`, `src/rsx/rhi_rsx.h`,
  `src/text.nim`, `src/vk/device.c`, `src/vk/stream.c`,
  `docs/RHI_CONTRACT.md`
- Old audio: `Stardew-Valley-PS3@182a623:platform/ps3/audio_bridge.c`
- New audio: `bones_audio/bindings/audio.h`, `src/ps3/audio.c`,
  `src/ps3/audio.h`, `src/bones_audio.nim`
- Consumer: `Stardew-Valley-PS3/src/stardew_ps3/platform/{ps3_api.nim,audio.nim}`,
  `platform/ps3/main.c`

## 1. Renderer

| Concept | ps3_rsx2d (old) | bones_rhi (new) | Verdict | Evidence |
| --- | --- | --- | --- | --- |
| Command struct | `ps3_rsx2d_cmd`, 40 B | `RhiCmd`, 40 B (static assert) | preserved | old `ps3_rsx2d.h:92-103`; new `bindings/rhi.h:50-62`, `src/bones_rhi.nim:27-32,51` |
| Kind values | 1..7 | 1..7, same numbers | preserved | old `ps3_rsx2d.h:39-59`; new `bindings/rhi.h:34-42`, `src/bones_rhi.nim:18-24` |
| Kind names | `PS3_RSX2D_CMD_*` | `RHI_CMD_*` / `RhiKind*` | renamed | old `ps3_rsx2d.h:39-59`; new `bindings/rhi.h:34-42` |
| Slot encoding | `kind \| ((slot+1)<<8)`, 4 bits | same; Nim helper maps slot -1 to "no slot" | preserved (+ -1 convention) | old `ps3_rsx2d.h:68-79`; new `bindings/rhi.h:20-28`, `src/bones_rhi.nim:53-58` |
| Slot count | 15 (0..14), 15 aliases 0 | 15 (0..14) | preserved | old `ps3_rsx2d.h:61-66`; new `bindings/rhi.h:19`, `docs/RHI_CONTRACT.md:12-13` |
| Command budget | 8192, silent drop | 8192, drop counted + `reOverflow` | preserved (diagnostics new) | old `ps3_rsx2d.c:17-22,860-861`; new `bindings/rhi.h:14`, `src/rsx/core.c:908-914` |
| Batching | contiguous kind+slot+clip+alpha | identical rule | preserved | old `ps3_rsx2d.c:911-929`; new `src/rsx/core.c:964-981`, `docs/RHI_CONTRACT.md:44-45` |
| Fill | blend off, alpha ignored | same | preserved | old `ps3_rsx2d.c:955-957`; new `src/rsx/core.c:1008-1010` |
| Blend rect | constant alpha from color | same | preserved | old `ps3_rsx2d.c:959-966`; new `src/rsx/core.c:1012-1019` |
| Textured quad | src-alpha, vertex alpha forced 1 | same | preserved | old `ps3_rsx2d.c:730,778-783`; new `src/rsx/core.c` emit_texquad/tex_pass_begin |
| UI / alpha quad | texel cutout `<0.5` + constant alpha | same | preserved | old `shaders/texui.fcg`, `ps3_rsx2d.c:973-995`; new `src/rsx/core.c:1026-1048`, `docs/RHI_CONTRACT.md:39-40` |
| Clip / scissor | kinds 6/7, clamped scissor per run | same | preserved | old `ps3_rsx2d.c:876-888,953`; new `src/rsx/core.c:929-941,1005-1006` |
| Coordinates | integer top-left → NDC | same | preserved | old `ps3_rsx2d.c:696-699,723-726`; new `src/rsx/core.c` emit_fill/emit_texquad |
| UV | 1/65536, texel centres | same | preserved | old `ps3_rsx2d.h:81-90`; new `bindings/rhi.h:43-44`, `src/text.nim:86-94` |
| Sampling | A8R8G8B8 linear, NEAREST, CLAMP, no mips | same | preserved | old `ps3_rsx2d.c:751-780`; new `src/rsx/core.c` tex_pass_begin |
| Baked text | 15×14, 0x20..0x7e, integer scale, vertical runs | same font, renamed API | preserved | old `ps3_rsx2d_ui.c:9-132`, `ps3_rsx2d_font.h:17-21`; new `src/rsx/ui.c:37-105`, `src/rsx/font.h:17-21` |
| SpriteFont text | — | `RhiFont` + `rhiTextFont` (1 quad/glyph) | new | `src/text.nim:9-105`, `docs/RHI_CONTRACT.md:64-70` |
| Stats | — | 5×int32: submitted/drawn/dropped/textures/arenaBytes | new | `bindings/rhi.h:64-71`, `src/bones_rhi.nim:34-40` |
| Error | — | enum `reInit..reOverflow` + `rhiLastError` | new | `bindings/rhi.h:73-80`, `src/bones_rhi.nim:42-48` |
| Init | `rsx2d_init(host,size)` | `rhi_init(w,h,host,size)`; 0×0 asks the video mode | changed signature | old `ps3_rsx2d.h:106-110`; new `bindings/rhi.h:84-88`, `src/rsx/core.c:514` |
| Framebuffer | caller-filled `ps3_rsx2d_fb` + add | `rhi_add_framebuffer(id,w,h)` | changed API | old `ps3_rsx2d.c:663-690`; new `src/rsx/core.c:728` |
| Texture upload | `set_texture` / `set_ui_texture` / `set_texture_slot` | single `rhi_set_texture_slot`; rejects `width%16!=0` and >4096 (the port pads in `loadTexture`, so it never hits this) | changed semantics | old `ps3_rsx2d.c:1004-1130`; new `src/rsx/core.c:1151-1170`, `bindings/rhi.h:99`, padding `render/texture.nim:61-77` |
| Present / flip | vblank gate + `gcmSetFlip` | same on RSX; headless no-op on Vulkan | preserved on RSX, diverges on VK | old `ps3_rsx2d.c:573-661`; new `src/rsx/core.c:628-680`, `src/vk/device.c:1501-1507` |
| FIFO wrap | manual JUMP + label + wait | same code, renamed constants | preserved | old `ps3_rsx2d.c:98-170`; new `src/rsx/core.c:98-190` |
| Cache sync | `dcbst/eieio/isync` | same | preserved | old `ps3_rsx2d.c:41-51`; new `src/rsx/core.c:54-64` |
| Host arena | 16 MiB, CB 1 MiB | 16 MiB, CB 1 MiB (`RHI_RSX_CB_SIZE`) | preserved | old `ps3_rsx2d.h:64-66`; new `src/rsx/rhi_rsx.h:14`, `docs/RHI_CONTRACT.md:17` |

## 2. Audio

| Concept | audio_bridge (old) | bones_audio (new) | Verdict | Evidence |
| --- | --- | --- | --- | --- |
| Entry points | `sdv_audio_*` | `ba_*` | renamed | old `182a623:audio_bridge.c:467,509,596,672,693,729`; new `bindings/audio.h:14-41` |
| Cue table owner | static `g_cue_defs[SDV_SFX_COUNT]` in C | caller registers via `ba_cue(index,gain,files,count)` | moved to caller | old `182a623:audio_bridge.c:61-89`; new `bindings/audio.h:19-24`, `src/ps3/audio.c:277-310`, port `src/stardew_ps3/platform/audio.nim:17-32` |
| Cue id | C enum order | caller's id (port uses `Sfx` ordinal) | changed ownership | old `audio_bridge.c:61-86`; port `audio.nim:24-41` |
| Cue limit | `SDV_SFX_COUNT` (24 entries) | `BA_MAX_CUES` 64 | changed | old `audio_bridge.c:61-88`; new `src/ps3/audio.h:19` |
| Variants per cue | 4 | 4 (capped, round-robin) | preserved | old `audio_bridge.c:23`; new `src/ps3/audio.h:20`, `audio.c:293-297` |
| Voices | 24 | 24 | preserved | old `audio_bridge.c:24`; new `src/ps3/audio.h:23` |
| Play queue | 64 entries | 64 | preserved | old `audio_bridge.c:25`; new `src/ps3/audio.h:24` |
| Rate / channels | 48000 / 2 | 48000 / 2 | preserved | old `audio_bridge.c:21-22`; new `src/ps3/audio.h:14-15` |
| Music ring | 131072 frames, chunk 4096, fill 96000 / refill 48000 | same | preserved | old `audio_bridge.c:28-30`; new `src/ps3/audio.h:27-30`, `audio.c:494-497` |
| Name / root buffers | 64 / — | 64 / 256 | changed (root added) | old `audio_bridge.c:32`; new `src/ps3/audio.h:31-33` |
| Per-cue gain | baked in table | parameter of `ba_cue` | moved to caller | old `audio_bridge.c:66-86`; new `bindings/audio.h:19-24` |
| Volume defaults | set inside the C bridge | bones_audio default 1.0; port sets 0.85/0.90/0.55 at boot | changed ownership | port `src/stardew_ps3/platform/audio.nim:17-32` |
| Update pump | `sdv_audio_update()` | `ba_update()` | renamed | old `audio_bridge.c:509`; new `audio.c:491` |

## 3. Five traps (highest risk)

1. **Texture upload now rejects widths the old ABI accepted — but the game is
   already padded.** `rhi_set_texture_slot` refuses `width % 16 != 0` and any
   side > 4096 (`src/rsx/core.c:1151-1163`), setting `reTexture`. The old
   backend accepted any size. The game does not hit this: `loadTexture` pads
   every atlas to a multiple of 16 pixels before upload
   (`src/stardew_ps3/render/texture.nim:61-77`), which is also why the 394-wide
   splash works, and `render/font.nim:67` documents the rule. The trap is for
   a *direct* `rhi_set_texture_slot` caller, or any new upload path that
   bypasses `loadTexture`: there the upload fails with `false`, nothing draws
   and the layer falls back to a flat fill. Vulkan accepts unaligned widths
   (`src/vk/device.c:16-20`), so a Vulkan green run does not prove the RSX
   path for such a caller.
2. **Stats mean different things per backend.** RSX counts `drawn = accepted
   count` and only counts `dropped` past 8192 (`src/rsx/core.c:908-914`).
   Vulkan's stream tracks real per-command counters (`src/vk/stream.c:227-285`)
   but `rhi_stats` in the Vulkan device returns `drawn = submitted` and
   `dropped = 0` (`src/vk/device.c:1525-1538`). Never gate a fix on
   `dropped` alone.
3. **Vulkan clear is deferred.** `rhi_clear` only stores the colour
   (`src/vk/device.c:1496-1499`); it is applied at the next
   `bvk_begin_frame` (`:1485-1494`). RSX clears immediately in the stream
   (`src/rsx/core.c:601`). Mid-frame clears or a clear before the first
   begin_frame behave differently.
4. **Vulkan present is headless.** `rhi_present` only ends the frame
   (`src/vk/device.c:1501-1507`); returning 1 does not mean a frame was shown.
   The 30/60 Hz gate exists only on RSX (`src/rsx/core.c:646-680`).
5. **The C cue table is gone.** Anyone porting from the old notes will look
   for `g_cue_defs`; it now lives in the caller (`audio.nim` + the generated
   manifest). Cue ids are caller-defined, the limit is 64 (was 24), and the
   per-cue gain is a registration argument, not a table column.

## 4. Contract vs code drift

1. `docs/RHI_CONTRACT.md:96-102` says `dropped` must be observable and
   `rhiLastError` reports `reOverflow`. Vulkan's `rhi_stats` hardcodes
   `dropped = 0` (`src/vk/device.c:1525-1538`) and never sets `reOverflow`
   from the stream counters, so the documented diagnostic is not delivered on
   that backend. The stream does track it (`src/vk/stream.c:281-285`); the
   device does not read it.
2. `docs/RHI_CONTRACT.md:53-54` says backends must reject or pad widths whose
   pitch is not 64-byte aligned. RSX rejects (`src/rsx/core.c:1151-1157`);
   Vulkan only checks the 4096 limit (`src/vk/device.c:1059-1066`) and
   explicitly documents accepting unaligned widths (`src/vk/device.c:16-20`).
   The
   divergence is deliberate, but the contract text still says "must".
3. `docs/RHI_CONTRACT.md:77-88` shows `rhiDraw` before `rhiClear`; the port
   calls clear first (`platform/ps3/main.c:574-575`). On RSX both orders are
   equivalent (immediate clear), on Vulkan the clear lands at the next frame's
   begin, so the documented order and the actual order only coincide because
   of that deferral.
4. `docs/RHI_CONTRACT.md:13` says slot 15 aliases slot 0. Actual behaviour:
   `rhiWithSlot(kind, 15)` encodes `(15+1)<<8`, the 4-bit mask
   (`bindings/rhi.h:20-28`) reduces it to code 0, and the decoder
   (`src/rsx/core.c:922-925`) maps code 0 to the *default for the kind*:
   slot 0 for `TEXTURED_QUAD` / `TEXTURED_QUAD_ALPHA`, slot 1 for
   `TEXTURED_QUAD_UI`. So slot 15 is "the default slot", not "slot 0" —
   a UI command with slot 15 samples the UI texture, not the scene texture.
   The contract sentence should be corrected; no code change is implied.

## 5. Port touch points

- `src/stardew_ps3/platform/ps3_api.nim` no longer declares the renderer ABI;
  it re-exports `RhiCmd` and keeps cint wrappers only under
  `-d:bonesRhiNull` (`ps3_api.nim:1-60`). New render code imports
  `bones_rhi` directly.
- `platform/ps3/main.c` now calls `rhi_*`, checks `rhi_draw(...) < count` for
  overflow (`main.c:575-577`) and no longer uses `ps3_rsx2d_*`.
- `render/texture.nim` already pads every atlas to a multiple of 16 before
  upload (`texture.nim:61-77`), so the RSX pitch rule is satisfied for all
  current assets, including the 394-wide intro crop. New upload paths that
  bypass `loadTexture` must pad themselves or be rejected.
- Audio boot moved to `platform/audio.nim`; `main.c` only calls `ba_*` for the
  volume chord and `ba_update()` (`main.c:454-485,565`).

## Appendix: SPU bench checklist (parallel task)

Source: `bones_audio/tools/spu_bench/ppu/source/main.c`.

- No early return exists before the first output: `main` starts with
  `setvbuf`, `fopen("/dev_hdd0/tmp/spu_bench.txt")` and
  `printf("bench: start")` (`main.c:126-128`). Silence therefore means
  "main did not run", "the output channel is not connected" or "a different
  artifact ran" — not a flush bug.
- Flush is already handled: `printf` is `rep`, which does `vprintf` +
  `fflush(stdout)` and also writes the same line to the report file
  (`main.c:44-63`). Check `/dev_hdd0/tmp/spu_bench.txt` first; it is the
  authoritative record.
- TTY path: PSL1GHT maps fd 1/2 to `sysTtyWrite` (`PSL1GHT/ppu/librt/write.c:24-30`),
  installed by the CRT constructor `__syscalls_init`
  (`PSL1GHT/ppu/crt/crt1.c:56-69`). No sysutil or console init is required,
  so "zero sys_tty_write" points before `main` or at the artifact.
- Artifact check: two outputs exist, `spu_bench.self` (CEX, encrypted, no
  plaintext strings) and `spu_bench.fake.self` (fake, contains
  `v2:file-report` / `bench: start`). Boot the fake one and confirm the path
  RPCS3 actually launched. The ELF itself is sane: entry `_start` at
  `0x10000000`, `main` at `0x40328`, `__syscalls_init` present.
- ~6 s is consistent with a full run (SPU decode + PPU reference decode of a
  4 MB MP3), so a clean exit may be success with lost output. The
  `_sys_lwmutex_lock -> CELL_ESRCH` is typical of exit-time teardown, not
  proof of a crash.
- Minimal instrumentation: a `constructor(101)` that writes "pre-main" with
  raw `sysTtyWrite` and `sysFsOpen/Write/Close` to `/dev_hdd0/tmp`, then the
  same raw write as the first statement of `main` before `setvbuf`, then the
  existing report file. That separates "loader never reached main" from
  "stdio broken" in one run.
