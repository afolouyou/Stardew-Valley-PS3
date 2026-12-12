#!/usr/bin/env bash
# Build the PPU runtime, package it as a fake-signed SELF, and optionally
# stage the runtime assets used by /app_home.
#
#   tools/build_ps3.sh                       # release compile + package
#   tools/build_ps3.sh --debug               # development profile (B3)
#   tools/build_ps3.sh --stage DIR           # also copy DIR's runtime assets
#   tools/build_ps3.sh --debug --stage DIR   # both, in any order
#
# --debug compiles with -d:sdvDebug (Nim) and -DSDV_DEBUG (C). The debug
# profile enables the Square/Triangle/R2 development bindings in
# platform/ps3/main.c; release builds leave them at zero so normal play cannot
# skip the day or teleport between maps. Start always quits in both profiles.
#
# RSX2D_ROOT can override the default ../ps3libs/ps3_rsx2d checkout.
# RSX2D_BUILD selects the CMake build directory holding libps3_rsx2d.a
# (default: $RSX2D_ROOT/build). Use a separate directory when testing a
# different toolchain so the working library is not overwritten.
# MINIAUDIO_PS3_ROOT and MINIAUDIO_DIR select the audio backend and upstream
# miniaudio checkout.  SDV_AUDIO_DIR (or DIR/audio) stages local-only WAVs.

set -euo pipefail

# Parse arguments first so --debug/--stage work in any order and the staging
# block below no longer assumes "$1" is the flag.
DEBUG=0
STAGE_ASSETS=0
ASSET_ROOT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --debug)
      DEBUG=1
      shift
      ;;
    --stage)
      STAGE_ASSETS=1
      ASSET_ROOT=${2:-}
      if [[ -z "$ASSET_ROOT" || ! -d "$ASSET_ROOT" ]]; then
        echo "build_ps3: --stage needs an asset directory" >&2
        exit 2
      fi
      shift 2
      ;;
    *)
      echo "build_ps3: unknown argument $1" >&2
      exit 2
      ;;
  esac
done

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
RSX2D_ROOT=${RSX2D_ROOT:-"$ROOT/../ps3libs/ps3_rsx2d"}
RSX2D_BUILD=${RSX2D_BUILD:-}
MINIAUDIO_PS3_ROOT=${MINIAUDIO_PS3_ROOT:-"$ROOT/../ps3libs/miniaudio-ps3"}
# The miniaudio source checkout sits beside this repository in some working
# copies (projects/<repo> + projects/sources) and two levels up in others
# (container/projects/<repo> + container/sources). Search both before asking
# the caller for MINIAUDIO_DIR; nothing here assumes one machine's layout.
if [[ -z "${MINIAUDIO_DIR:-}" ]]; then
  for candidate in "$ROOT/../sources/miniaudio" "$ROOT/../../sources/miniaudio"; do
    if [[ -f "$candidate/miniaudio.h" ]]; then
      MINIAUDIO_DIR="$candidate"
      break
    fi
  done
fi
if [[ -z "${MINIAUDIO_DIR:-}" ]]; then
  echo "build_ps3: miniaudio not found; export MINIAUDIO_DIR. Tried:" >&2
  echo "  $ROOT/../sources/miniaudio" >&2
  echo "  $ROOT/../../sources/miniaudio" >&2
  exit 1
fi
NIM=${NIM:-nim}
NIM_LIB=${NIM_LIB:-/usr/lib/nim/lib}
BUILD="$ROOT/build/ps3"
NIMCACHE="$BUILD/nimcache"
OBJ="$BUILD/obj"
AUDIO_OBJ="$BUILD/audio-obj"
RUN="$BUILD/run"

# Prefer a stock PSL1GHT tree when the caller has not pinned PS3DEV. Both
# layouts are common: <projects>/<repo> next to <projects>/sources, and
# <container>/projects/<repo> next to <container>/sources. It builds 8-byte
# pointers; the older staged PS3DK lane still works when PS3DEV is exported
# explicitly. When neither candidate exists, fail with the list instead of
# letting a later tool check print a bare missing path.
if [[ -z "${PS3DEV:-}" ]]; then
  for candidate in "$ROOT/../sources/ps3dev" "$ROOT/../../sources/ps3dev"; do
    if [[ -x "$candidate/ppu/bin/powerpc64-ps3-elf-gcc" ]]; then
      PS3DEV="$candidate"
      unset PS3DK PSL1GHT
      export PS3DEV
      break
    fi
  done
fi
if [[ -z "${PS3DEV:-}" ]]; then
  echo "build_ps3: no PS3 toolchain found; export PS3DEV. Tried:" >&2
  echo "  $ROOT/../sources/ps3dev" >&2
  echo "  $ROOT/../../sources/ps3dev" >&2
  exit 1
fi

if [[ ! -f "$RSX2D_ROOT/env.sh" ]]; then
  echo "build_ps3: ps3_rsx2d not found at $RSX2D_ROOT" >&2
  exit 1
fi
if [[ ! -f "$MINIAUDIO_PS3_ROOT/include/ma_ps3_cellaudio.h" ]]; then
  echo "build_ps3: miniaudio-ps3 not found at $MINIAUDIO_PS3_ROOT" >&2
  exit 1
fi
if [[ ! -f "$MINIAUDIO_DIR/miniaudio.h" ]]; then
  echo "build_ps3: miniaudio not found at $MINIAUDIO_DIR" >&2
  exit 1
fi

# env.sh expects to be sourced from the rsx2d repository root.
pushd "$RSX2D_ROOT" >/dev/null
set +u
# shellcheck disable=SC1091
. ./env.sh >/dev/null
set -u
popd >/dev/null

CC="$PS3DEV/ppu/bin/powerpc64-ps3-elf-gcc"
STRIP="$PS3DEV/ppu/bin/powerpc64-ps3-elf-strip"
for tool in "$CC" "$STRIP" "$PS3DEV/bin/sprxlinker" "$PS3DEV/bin/fself"; do
  if [[ ! -x "$tool" ]]; then
    echo "build_ps3: missing tool $tool" >&2
    exit 1
  fi
done

# Nim's int/pointer width must match the C ABI emitted by the PPU compiler.
# GCC 12.4 staged in PS3DK defaults to 4-byte pointers, while a stock PPC64
# toolchain (GCC 13) uses 8. Derive the Nim CPU from the compiler instead of
# hard-coding one, so the same script serves both installs.
POINTER_SIZE=$("$CC" -mcpu=cell -dM -E -x c /dev/null | awk '/__SIZEOF_POINTER__/ { print $3 }')
case "$POINTER_SIZE" in
  4)
    NIM_CPU=powerpc
    ;;
  8)
    NIM_CPU=powerpc64
    ;;
  *)
    echo "build_ps3: could not determine pointer size from $CC" >&2
    exit 1
    ;;
esac

if [[ -z "$RSX2D_BUILD" ]]; then
  if [[ "$POINTER_SIZE" == 8 ]]; then
    RSX2D_BUILD="$RSX2D_ROOT/build-ppc64"
  else
    RSX2D_BUILD="$RSX2D_ROOT/build"
  fi
fi

RSX2D_LIB="$RSX2D_BUILD/lib/libps3_rsx2d.a"
if [[ ! -f "$RSX2D_LIB" ]]; then
  echo "build_ps3: ps3_rsx2d library not found at $RSX2D_LIB" >&2
  echo "build_ps3: configure and build it for this toolchain:" >&2
  echo "  cmake -S \"$RSX2D_ROOT\" -B \"$RSX2D_BUILD\" -G Ninja \\" >&2
  echo "    -DCMAKE_TOOLCHAIN_FILE=\"$RSX2D_ROOT/cmake/ps3-rsx2d-toolchain.cmake\" \\" >&2
  echo "    -DPS3DEV=\"$PS3DEV\"" >&2
  echo "  cmake --build \"$RSX2D_BUILD\" --target rsx2d" >&2
  exit 1
fi

rm -rf "$NIMCACHE" "$OBJ"
mkdir -p "$NIMCACHE" "$OBJ" "$RUN"

echo "build_ps3: generating C (debug=$DEBUG, cpu=$NIM_CPU)"
NIM_FLAGS=(
  --os:linux --cpu:"$NIM_CPU" --mm:arc -d:useMalloc --noMain:on
  --compileOnly:on --checks:off --hints:off --path:"$ROOT/src"
  --nimcache:"$NIMCACHE"
)
if [[ "$DEBUG" == 1 ]]; then
  NIM_FLAGS+=(-d:sdvDebug)
fi
"$NIM" c "${NIM_FLAGS[@]}" "$ROOT/src/ps3_main.nim"

CFLAGS=(
  -mcpu=cell -mhard-float -fmodulo-sched -ffunction-sections -fdata-sections
  -O2 -g -w
  -I"$PS3DK/ppu/include"
  -I"$NIM_LIB"
  -I"$ROOT/src"
  -I"$RSX2D_ROOT/lib/include"
)
if [[ "$DEBUG" == 1 ]]; then
  CFLAGS+=(-DSDV_DEBUG)
fi

echo "build_ps3: compiling generated C"
for source in "$NIMCACHE"/*.c; do
  object="$OBJ/$(basename "$source" .c).o"
  "$CC" "${CFLAGS[@]}" -c "$source" -o "$object"
done

"$CC" "${CFLAGS[@]}" -c "$ROOT/platform/ps3/main.c" -o "$OBJ/main.o"

# miniaudio's single implementation TU is large and slow to compile, so keep
# its objects across rebuilds. Changing any audio source (or miniaudio.h)
# invalidates the cache, and so does a toolchain/flag change: objects built
# for 4-byte pointers cannot be linked into a 64-bit build.
MA_CFLAGS=(
  "${CFLAGS[@]}"
  -I"$MINIAUDIO_PS3_ROOT/include"
  -I"$MINIAUDIO_DIR"
  -DMA_USE_STDINT
  -DMA_NO_RUNTIME_LINKING
  -DMA_ENABLE_ONLY_SPECIFIC_BACKENDS
  -DMA_ENABLE_CUSTOM
  -DMA_ENABLE_NULL
)
AUDIO_STAMP="$AUDIO_OBJ/.stamp"
AUDIO_FINGERPRINT="$("$CC" --version | head -1)|${MA_CFLAGS[*]}"
AUDIO_NEEDS_BUILD=0
if [[ ! -f "$AUDIO_STAMP" ]] || \
   [[ "$(cat "$AUDIO_STAMP" 2>/dev/null)" != "$AUDIO_FINGERPRINT" ]]; then
  AUDIO_NEEDS_BUILD=1
else
  for source in \
    "$MINIAUDIO_PS3_ROOT/src/miniaudio_impl.c" \
    "$MINIAUDIO_PS3_ROOT/src/ma_ps3_cellaudio.c" \
    "$MINIAUDIO_PS3_ROOT/src/ma_ps3_sched.c" \
    "$MINIAUDIO_PS3_ROOT/include/ma_ps3_cellaudio.h" \
    "$MINIAUDIO_DIR/miniaudio.h" \
    "$ROOT/platform/ps3/audio_bridge.c" \
    "$ROOT/platform/ps3/audio_bridge.h"; do
    if [[ "$source" -nt "$AUDIO_STAMP" ]]; then
      AUDIO_NEEDS_BUILD=1
      break
    fi
  done
fi

if [[ "$AUDIO_NEEDS_BUILD" == 1 ]]; then
  echo "build_ps3: compiling audio backend"
  rm -rf "$AUDIO_OBJ"
  mkdir -p "$AUDIO_OBJ"
  "$CC" "${MA_CFLAGS[@]}" -O1 -c \
    "$MINIAUDIO_PS3_ROOT/src/miniaudio_impl.c" \
    -o "$AUDIO_OBJ/miniaudio_impl.o"
  "$CC" "${MA_CFLAGS[@]}" -O2 -c \
    "$MINIAUDIO_PS3_ROOT/src/ma_ps3_cellaudio.c" \
    -o "$AUDIO_OBJ/ma_ps3_cellaudio.o"
  "$CC" "${MA_CFLAGS[@]}" -O2 -c \
    "$MINIAUDIO_PS3_ROOT/src/ma_ps3_sched.c" \
    -o "$AUDIO_OBJ/ma_ps3_sched.o"
  "$CC" "${MA_CFLAGS[@]}" -O2 -c \
    "$ROOT/platform/ps3/audio_bridge.c" \
    -o "$AUDIO_OBJ/audio_bridge.o"
  printf '%s\n' "$AUDIO_FINGERPRINT" > "$AUDIO_STAMP"
else
  echo "build_ps3: audio backend unchanged"
fi

echo "build_ps3: linking"
"$CC" -mcpu=cell -mhard-float -Wl,--gc-sections -o "$BUILD/sdv.elf" \
  "$OBJ"/*.o "$AUDIO_OBJ"/*.o -L"$PS3DK/ppu/lib" \
  "$RSX2D_LIB" \
  -laudio -lio -lrt -llv2 -lm -lgcm_sys -lrsx -lsysutil -lpthread

echo "build_ps3: packaging"
"$STRIP" "$BUILD/sdv.elf" -o "$BUILD/sdv.stripped.elf"
"$PS3DEV/bin/sprxlinker" "$BUILD/sdv.stripped.elf"
"$PS3DEV/bin/fself" "$BUILD/sdv.stripped.elf" "$RUN/sdv.fake.self"

if [[ "$STAGE_ASSETS" == 1 ]]; then
  # ASSET_ROOT and its existence/dir check were validated during argument
  # parsing above; only the atlas sanity check remains here.
  if [[ ! -f "$ASSET_ROOT/textures/Buildings_farm_atlas.rgba" ]]; then
    echo "build_ps3: $ASSET_ROOT is missing Buildings_farm_atlas.rgba" >&2
    echo "build_ps3: run tools/assetdump first" >&2
    exit 2
  fi
  echo "build_ps3: staging assets from $ASSET_ROOT"
  mkdir -p "$RUN/assets/data" "$RUN/assets/maps" "$RUN/assets/textures"
  rm -f "$RUN/assets/data/"*.json "$RUN/assets/maps/"*.json "$RUN/assets/textures/"*
  cp "$ASSET_ROOT"/data/*.json "$RUN/assets/data/"
  cp "$ASSET_ROOT"/maps/*.json "$RUN/assets/maps/"
  # Map sheets include the spring/summer/fall/winter variants used by the
  # outdoor locations. Copy every Maps_* sheet so switching season or
  # location never depends on a hard-coded per-map list.
  for source in "$ASSET_ROOT"/textures/Maps_*.rgba; do
    [[ -f "$source" ]] && cp "$source" "$RUN/assets/textures/"
  done
  for name in \
    Characters_Farmer_farmer_base Characters_Farmer_pants \
    Characters_Farmer_shirts Characters_Farmer_hairstyles \
    Characters_NPCs_atlas_0 Characters_NPCs_atlas_1 \
    TileSheets_crops TileSheets_furniture TileSheets_craftables \
    TerrainFeatures_hoeDirt \
    Buildings_farm_atlas LooseSprites_Cursors \
    LooseSprites_logo Minigames_TitleButtons_intro \
    Minigames_TitleButtons Minigames_Clouds; do
    source="$ASSET_ROOT/textures/$name.rgba"
    if [[ -f "$source" ]]; then
      cp "$source" "$RUN/assets/textures/"
    else
      echo "build_ps3: warning missing asset $name.rgba" >&2
    fi
  done

  # Audio is local-only.  SDV_AUDIO_DIR points at the extractor output; if it
  # is unset, an audio/ directory beside the asset dump is used. Only clear the
  # previous directory when a source exists: without audio the tracked files in
  # build/ps3/run must survive a rebuild instead of being deleted silently.
  AUDIO_ROOT=${SDV_AUDIO_DIR:-"$ASSET_ROOT/audio"}
  if [[ -n "$AUDIO_ROOT" && -d "$AUDIO_ROOT" ]]; then
    rm -rf "$RUN/assets/audio"
    mkdir -p "$RUN/assets/audio/music"
    cp "$AUDIO_ROOT"/*.wav "$RUN/assets/audio/"
    if [[ -d "$AUDIO_ROOT/music" ]]; then
      cp "$AUDIO_ROOT"/music/*.mp3 "$RUN/assets/audio/music/"
    fi
    if [[ -f "$AUDIO_ROOT/manifest.json" ]]; then
      cp "$AUDIO_ROOT/manifest.json" "$RUN/assets/audio/"
    fi
    echo "build_ps3: staged audio from $AUDIO_ROOT"
  else
    echo "build_ps3: no audio at ${AUDIO_ROOT:-<unset>}; keeping existing assets/audio" >&2
  fi
fi

echo "build_ps3: $RUN/sdv.fake.self"
