version       = "0.1.0"
author        = "Folou"
description   = "Portable simulation core for the Stardew Valley PS3 port"
license       = "GPL-3.0-or-later"
srcDir        = "src"
bin           = @["farm_cli", "farm_preview"]
skipDirs      = @["build", "docs", "tests", "tools", "bisect3", "bisect5",
                  "bisect6", "panelblend", "dist"]

# std/syncio (used by fileio) needs 2.2.
requires "nim >= 2.2.0"

import std/os

proc bonesRhiSrc(): string =
  ## Renderer source for host builds, mirroring build_ps3.sh's lookup:
  ## BONES_RHI_ROOT first, then the two checkout candidates. The usual local
  ## setup has BONES_RHI_ROOT=../bones_rhi.
  let env = getEnv("BONES_RHI_ROOT")
  if env.len > 0:
    return env & "/src"
  for candidate in ["../bones_rhi", "../../sources/bones_rhi"]:
    if dirExists(candidate & "/src"):
      return candidate & "/src"
  "../bones_rhi/src"

proc bonesRhiTests(): string =
  ## The reference rasterizer lives in the renderer repo's tests, not in src.
  let src = bonesRhiSrc()
  src[0 ..< max(0, src.len - 4)] & "/tests"

proc bonesAudioSrc(): string =
  ## Audio source for host builds, mirroring build_ps3.sh's lookup:
  ## BONES_AUDIO_ROOT first, then the two checkout candidates. The usual local
  ## setup has BONES_AUDIO_ROOT=../bones_audio. Host builds always use the
  ## headless backend (-d:bonesAudioNull) because no audio device exists there.
  let env = getEnv("BONES_AUDIO_ROOT")
  if env.len > 0:
    return env & "/src"
  for candidate in ["../bones_audio", "../../sources/bones_audio"]:
    if dirExists(candidate & "/src"):
      return candidate & "/src"
  "../bones_audio/src"

task test, "Run the host regression suite into build/tests/all":
  exec "mkdir -p build/tests"
  # Render modules import bones_rhi, so the host suite uses its headless
  # backend (-d:bonesRhiNull) against the checkout found by bonesRhiSrc().
  exec "nim c -r --hints:off --warnings:off --path:src " &
       "--path:" & bonesRhiSrc() & " " &
       "--path:" & bonesAudioSrc() & " -d:bonesRhiNull -d:bonesAudioNull " &
       "--nimcache:build/nimcache-host -o:build/tests/all tests/all.nim"
  # Render-view golden command lists against bones_rhi's headless backend.
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull " &
       "--path:src --path:" & bonesRhiSrc() & " " &
       "--nimcache:build/nimcache-golden -o:build/tests/rhi_golden " &
       "tests/rhi_golden.nim"
  # Per-scene command budget (8192 FIFO) with the headroom report.
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull " &
       "--path:src --path:" & bonesRhiSrc() & " " &
       "--nimcache:build/nimcache-budget -o:build/tests/command_budget " &
       "tests/command_budget.nim"
  # Staged assets and texture-slot policy (RHI_CONTRACT §8). Reads the map
  # loader and the SDVTEX1 headers; no renderer, so no bones_rhi path needed.
  exec "nim c -r --hints:off --warnings:off --path:src " &
       "--nimcache:build/nimcache-assets -o:build/tests/asset_check " &
       "tests/asset_check.nim"

task testconformance, "Gate the game's command streams against the reference raster":
  ## backend_conformance.nim compiles the Vulkan backend and compares the real
  ## title/HUD/menu streams with the bones_rhi oracle. It was cited as
  ## migration evidence while no task ran it.
  exec "nim c -r --hints:off --warnings:off --path:src " &
       "--path:" & bonesRhiSrc() & " --path:" & bonesRhiTests() & " " &
       "-d:bonesRhiVulkan -d:release --nimcache:build/nimcache-conf " &
       "-o:build/tests/backend_conformance tests/backend_conformance.nim"

task testextra, "Run the auxiliary suites the main gate does not cover":
  ## These files existed but no task ran them, so they rotted: three of them
  ## asserted data shapes the assetdump no longer emits. Keep them in a gate so
  ## the next drift shows up as a failure instead of silence.
  for suite in ["test_characterization", "test_fixtures", "test_npc",
                "test_pathfind_npc"]:
    exec "nim c -r --hints:off --warnings:off --path:src " &
         "--path:" & bonesRhiSrc() & " -d:bonesRhiNull -d:bonesAudioNull " &
         "--nimcache:build/nimcache-" & suite &
         " -o:build/tests/" & suite & " tests/" & suite & ".nim"

task testfast, "Run the host suite optimised; runtime checks stay on":
  exec "mkdir -p build/tests"
  exec "nim c -r --hints:off --warnings:off --path:src " &
       "--path:" & bonesRhiSrc() & " " &
       "--path:" & bonesAudioSrc() & " -d:bonesRhiNull -d:bonesAudioNull " &
       "-d:release --opt:speed --nimcache:build/nimcache-host " &
       "-o:build/tests/all tests/all.nim"
  # Same golden command lists in the optimised lane.
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull " &
       "--path:src --path:" & bonesRhiSrc() & " " &
       "--nimcache:build/nimcache-golden -o:build/tests/rhi_golden " &
       "tests/rhi_golden.nim"
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull " &
       "--path:src --path:" & bonesRhiSrc() & " " &
       "--nimcache:build/nimcache-budget -o:build/tests/command_budget " &
       "tests/command_budget.nim"

# Nimble 0.26.2 reserves `check` for package validation and ignores a
# same-named task, so `checkhost` is the spelling that runs the compiler
# checks. `check` stays listed for future Nimble versions.
proc checkHost() =
  exec "nim check --hints:off --warnings:off --path:src " &
       "--path:" & bonesRhiSrc() & " --path:" & bonesAudioSrc() & " " &
       "-d:bonesRhiNull -d:bonesAudioNull src/ps3_main.nim"
  exec "nim check --hints:off --warnings:off --path:src " &
       "--path:" & bonesRhiSrc() & " --path:" & bonesAudioSrc() & " " &
       "-d:bonesRhiNull -d:bonesAudioNull tests/all.nim"

task check, "Type-check the console host and the host suite":
  checkHost()

task checkhost, "Same as check; use this with Nimble 0.26.2":
  checkHost()

task uicap, "Capture the UI screens to PPM for visual review":
  ## Host-only: renders the real views with the null backend, rasterizes them
  ## with bones_rhi's reference rasterizer and writes build/ui-capture/*.ppm
  ## plus a 2x4 contact sheet. No GPU, no device lane.
  exec "mkdir -p build/ui-capture"
  exec "nim c -r --hints:off --warnings:off -d:bonesRhiNull " &
       "--path:src --path:" & bonesRhiSrc() & " " &
       "--path:" & parentDir(bonesRhiSrc()) & "/tests " &
       "--nimcache:build/nimcache-uicap -o:build/tests/ui_capture " &
       "tests/ui_capture.nim"

task preview, "Build the host map preview renderer":
  exec "mkdir -p build"
  exec "nim c --hints:off --warnings:off --path:src " &
       "--path:" & bonesRhiSrc() & " -d:bonesRhiNull " &
       "-o:build/farm_preview src/farm_preview.nim"

task cli, "Build the host save inspector/simulator":
  exec "mkdir -p build"
  exec "nim c --hints:off --warnings:off --path:src " &
       "-o:build/farm_cli src/farm_cli.nim"

task buildlinux, "Build the headless Linux host (null RHI + null audio)":
  exec "mkdir -p build/linux"
  exec "nim c --hints:off --warnings:off --path:src " &
       "--path:" & bonesRhiSrc() & " --path:" & bonesAudioSrc() & " " &
       "-d:bonesRhiNull -d:bonesAudioNull " &
       "--nimcache:build/nimcache-linux -o:build/linux/sdv_linux " &
       "src/linux_main.nim"

proc bonesRhiRoot(): string =
  parentDir(bonesRhiSrc())

proc bonesAudioRoot(): string =
  parentDir(bonesAudioSrc())

proc miniaudioDir(): string =
  let env = getEnv("MINIAUDIO_DIR")
  if env.len > 0:
    return env
  for candidate in ["../sources/miniaudio", "../../sources/miniaudio"]:
    if dirExists(candidate):
      return candidate
  "../sources/miniaudio"

proc desktopAudioLink(): string =
  ## Compiles the desktop audio backend + miniaudio implementation into
  ## build/linux and returns the linker fragment (objects and system libs).
  ## Shared by every Linux target that wants sound so the flags cannot drift
  ## between tasks.
  let audio = bonesAudioRoot()
  let mini = miniaudioDir()
  exec "mkdir -p build/linux"
  exec "cc -O2 -g -Wall -Wextra -Werror -I" & audio & "/src/desktop -I" &
       audio & "/bindings -I" & mini & " -c " & audio &
       "/src/desktop/audio.c -o build/linux/desktop_audio.o"
  exec "cc -O2 -w -I" & mini & " -c " & audio &
       "/src/desktop/miniaudio_impl.c -o build/linux/miniaudio_impl.o"
  "build/linux/desktop_audio.o build/linux/miniaudio_impl.o -ldl -lpthread -lm"

task buildlinuxaudio, "Build the headless Linux host with the bones_audio desktop backend":
  let link = desktopAudioLink()
  exec "nim c --hints:off --warnings:off --path:src " &
       "--path:" & bonesRhiSrc() & " --path:" & bonesAudioSrc() & " " &
       "-d:bonesRhiNull -d:bonesAudioDesktop " &
       "--nimcache:build/nimcache-linuxaudio -o:build/linux/sdv_linuxaudio " &
       "--passL:\"" & link & "\" " &
       "src/linux_main.nim"

task buildlinuxvk, "Build the Vulkan Linux host (sound on; `-- --no-audio` opts out)":
  let rhi = bonesRhiRoot()
  # One task, one define: the window build is identical with and without
  # sound except for -d:bonesAudioDesktop and the extra C objects. Sound is
  # the default because a downloaded game is expected to play; CI and boxes
  # without a sound card pass `-- --no-audio` (verify_migration does) and keep
  # the null backend.
  let withAudio = "--no-audio" notin commandLineParams()
  exec "mkdir -p build/linux"
  # bones_rhi ships the Vulkan backend as C; compile it into the host binary
  # with the same include layout the PS3 build uses.
  exec "cc -c -O2 -I" & rhi & "/src -I" & rhi & "/src/vk -I" & rhi &
       "/bindings " & rhi & "/src/vk/device.c -o build/linux/vk_device.o"
  exec "cc -c -O2 -I" & rhi & "/src -I" & rhi & "/src/vk -I" & rhi &
       "/bindings " & rhi & "/src/vk/stream.c -o build/linux/vk_stream.o"
  exec "cc -c -O2 -I" & rhi & "/src -I" & rhi & "/src/vk -I" & rhi &
       "/bindings " & rhi & "/src/vk/present.c -o build/linux/vk_present.o"
  exec "cc -c -O2 -I" & rhi & "/src -I" & rhi & "/src/vk -I" & rhi &
       "/bindings " & rhi & "/src/ui.c -o build/linux/vk_ui.o"
  exec "cc -c -O2 platform/linux/x11_window.c -o build/linux/x11_window.o"
  let audioLink = if withAudio: desktopAudioLink() else: ""
  let audioDefine =
    if withAudio: "-d:bonesAudioDesktop " else: "-d:bonesAudioNull "
  exec "nim c --hints:off --warnings:off --path:src " &
       "--path:" & bonesRhiSrc() & " --path:" & bonesAudioSrc() & " " &
       "-d:bonesRhiVulkan " & audioDefine &
       "--nimcache:build/nimcache-linuxvk -o:build/linux/sdv_linuxvk " &
       "--passL:\"build/linux/vk_device.o build/linux/vk_stream.o build/linux/vk_present.o build/linux/vk_ui.o build/linux/x11_window.o -lvulkan -lX11 -lm\" " &
       (if withAudio: "--passL:\"" & audioLink & "\" " else: "") &
       "src/linux_main.nim"

task buildlinuxsdl, "Build the SDL3 Linux host (sound on; `-- --no-audio` opts out)":
  ## Same Vulkan backend objects as buildlinuxvk, but the window, keyboard and
  ## gamepad come from SDL3 (platform/linux/sdl_host.c) instead of the X11
  ## shim. Sound is the default like buildlinuxvk; `-- --no-audio` keeps the
  ## null backend for CI boxes without a sound card.
  let rhi = bonesRhiRoot()
  let withAudio = "--no-audio" notin commandLineParams()
  exec "mkdir -p build/linux"
  exec "cc -c -O2 -I" & rhi & "/src -I" & rhi & "/src/vk -I" & rhi &
       "/bindings " & rhi & "/src/vk/device.c -o build/linux/vk_device.o"
  exec "cc -c -O2 -I" & rhi & "/src -I" & rhi & "/src/vk -I" & rhi &
       "/bindings " & rhi & "/src/vk/stream.c -o build/linux/vk_stream.o"
  exec "cc -c -O2 -I" & rhi & "/src -I" & rhi & "/src/vk -I" & rhi &
       "/bindings " & rhi & "/src/vk/present.c -o build/linux/vk_present.o"
  exec "cc -c -O2 -I" & rhi & "/src -I" & rhi & "/src/vk -I" & rhi &
       "/bindings " & rhi & "/src/ui.c -o build/linux/vk_ui.o"
  exec "cc -c -O2 platform/linux/sdl_host.c -o build/linux/sdl_host.o"
  let audioLink = if withAudio: desktopAudioLink() else: ""
  let audioDefine =
    if withAudio: "-d:bonesAudioDesktop " else: "-d:bonesAudioNull "
  exec "nim c --hints:off --warnings:off --path:src " &
       "--path:" & bonesRhiSrc() & " --path:" & bonesAudioSrc() & " " &
       "-d:bonesRhiVulkan " & audioDefine & "-d:sdvSdlHost " &
       "--nimcache:build/nimcache-linuxsdl -o:build/linux/sdv_linuxsdl " &
       "--passL:\"build/linux/vk_device.o build/linux/vk_stream.o build/linux/vk_present.o build/linux/vk_ui.o build/linux/sdl_host.o -lvulkan -lSDL3 -lm\" " &
       (if withAudio: "--passL:\"" & audioLink & "\" " else: "") &
       "src/linux_main.nim"

# Extra arguments are forwarded verbatim, so
#   nimble ps3 -- --debug --stage /tmp/sdv-dump
# runs tools/build_ps3.sh --debug --stage /tmp/sdv-dump. Nimble 0.26.2 puts
# its own compiler flags and script path in commandLineParams() too, so slice
# everything after the final `--` instead of passing the whole vector.
proc taskArgs(): seq[string] =
  let params = commandLineParams()
  var i = params.high
  while i >= 0 and params[i] != "--":
    dec i
  if i >= 0 and i < params.high: params[i + 1 .. ^1] else: @[]

task ps3, "Build and package the PS3 runtime; args go to build_ps3.sh":
  exec "tools/build_ps3.sh " & taskArgs().join(" ")

task pkg, "Wrap the staged runtime into an installable .pkg":
  exec "tools/package_pkg.sh build/ps3/pkg"

# make_pkg_art.sh needs atracdenc (ATRACDENC) for the SND0.AT3 theme.
task art, "Regenerate XMB artwork (needs atracdenc for SND0.AT3)":
  exec "tools/make_pkg_art.sh"

# Only generated host artefacts. Never touches build/ps3/run/assets,
# build/pkg-art or build/audio. Nimble 0.26.2 ships a built-in `clean` that
# fails before evaluating any .nimble file ("Nim binary needed but not yet
# resolved", also on a metadata-only package), so `cleanhost` is the working
# spelling while `clean` stays listed for when that built-in is fixed.
proc cleanHost(): string =
  "rm -rf build/nimcache-host build/tests build/farm_cli " &
  "build/farm_preview tests/all"

task clean, "Remove host build outputs only (not assets/audio/pkg-art)":
  exec cleanHost()

task cleanhost, "Same as clean; use this with Nimble 0.26.2":
  exec cleanHost()
