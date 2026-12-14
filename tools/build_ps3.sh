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
# BONES_RHI_ROOT points at the bones_rhi checkout (bindings/rhi.h plus
# src/rsx/core.c and ui.c). The backend is compiled into this build; there is
# no external archive to pre-build.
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
BONES_RHI_ROOT=${BONES_RHI_ROOT:-}
if [[ -z "$BONES_RHI_ROOT" ]]; then
  for candidate in "$ROOT/../bones_rhi" "$ROOT/../../sources/bones_rhi"; do
    if [[ -f "$candidate/bindings/rhi.h" ]]; then
      BONES_RHI_ROOT="$candidate"
      break
    fi
  done
fi
BONES_AUDIO_ROOT=${BONES_AUDIO_ROOT:-}
if [[ -z "$BONES_AUDIO_ROOT" ]]; then
  for candidate in "$ROOT/../bones_audio" "$ROOT/../../sources/bones_audio"; do
    if [[ -f "$candidate/bindings/audio.h" ]]; then
      BONES_AUDIO_ROOT="$candidate"
      break
    fi
  done
fi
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
# Audio is optional: without the bones_audio/miniaudio checkouts this still
# builds, with -DSDV_NO_AUDIO on the C side and -d:sdvNoAudio on the Nim side
# (platform/audio.nim stubs out). The gate below reports exactly what is
# missing instead of failing the whole build.
AUDIO_ENABLED=1
if [[ -z "$BONES_AUDIO_ROOT" || ! -f "$BONES_AUDIO_ROOT/bindings/audio.h" ]]; then
  echo "build_ps3: warning: bones_audio not found (BONES_AUDIO_ROOT); audio disabled. Tried:" >&2
  echo "  $ROOT/../bones_audio" >&2
  echo "  $ROOT/../../sources/bones_audio" >&2
  AUDIO_ENABLED=0
fi
if [[ ! -f "$MINIAUDIO_PS3_ROOT/include/ma_ps3_cellaudio.h" ]]; then
  echo "build_ps3: warning: miniaudio-ps3 not found at $MINIAUDIO_PS3_ROOT; audio disabled" >&2
  AUDIO_ENABLED=0
fi
if [[ -z "${MINIAUDIO_DIR:-}" || ! -f "$MINIAUDIO_DIR/miniaudio.h" ]]; then
  echo "build_ps3: warning: miniaudio not found (MINIAUDIO_DIR); audio disabled. Tried:" >&2
  echo "  $ROOT/../sources/miniaudio" >&2
  echo "  $ROOT/../../sources/miniaudio" >&2
  AUDIO_ENABLED=0
fi
if [[ "$AUDIO_ENABLED" == 0 ]]; then
  echo "build_ps3: building a silent game (-DSDV_NO_AUDIO, -d:sdvNoAudio)" >&2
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
      # The PPU driver reads PSL1GHT from its spec file, so point it at the
      # tree we just found instead of leaving it unset (or stale).
      PSL1GHT="$candidate"
      unset PS3DK
      export PS3DEV PSL1GHT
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
# The CFLAGS/link steps below use $PS3DK. A stock PSL1GHT tree only sets
# PS3DEV (the staged lane exports both), so default PS3DK to PS3DEV: with
# `set -u` the old code died on "PS3DK: unbound variable". This runs after
# the toolchain guard so a missing PS3DEV still reports the friendly error.
PS3DK="${PS3DK:-$PS3DEV}"
PSL1GHT="${PSL1GHT:-$PS3DEV}"
export PS3DK PSL1GHT

if [[ -z "$BONES_RHI_ROOT" || ! -f "$BONES_RHI_ROOT/bindings/rhi.h" ]]; then
  echo "build_ps3: bones_rhi not found; set BONES_RHI_ROOT. Tried:" >&2
  echo "  $ROOT/../bones_rhi" >&2
  echo "  $ROOT/../../sources/bones_rhi" >&2
  exit 1
fi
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

rm -rf "$NIMCACHE" "$OBJ"
mkdir -p "$NIMCACHE" "$OBJ" "$RUN"

echo "build_ps3: generating C (debug=$DEBUG, cpu=$NIM_CPU)"
NIM_FLAGS=(
  --os:linux --cpu:"$NIM_CPU" --mm:arc -d:useMalloc --noMain:on
  --compileOnly:on --checks:off --hints:off --path:"$ROOT/src"
  --path:"$BONES_RHI_ROOT/src"
  --nimcache:"$NIMCACHE"
)
if [[ "$AUDIO_ENABLED" == 1 ]]; then
  NIM_FLAGS+=(--path:"$BONES_AUDIO_ROOT/src")
else
  # platform/audio.nim stubs out under this define (no bones_audio import).
  NIM_FLAGS+=(-d:sdvNoAudio)
fi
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
  -I"$BONES_RHI_ROOT/bindings"
  -I"$BONES_RHI_ROOT/src/rsx"
)
if [[ "$AUDIO_ENABLED" == 1 ]]; then
  CFLAGS+=(-I"$BONES_AUDIO_ROOT/bindings")
else
  CFLAGS+=(-DSDV_NO_AUDIO)
fi
if [[ "$DEBUG" == 1 ]]; then
  CFLAGS+=(-DSDV_DEBUG)
fi

echo "build_ps3: compiling generated C"
for source in "$NIMCACHE"/*.c; do
  object="$OBJ/$(basename "$source" .c).o"
  "$CC" "${CFLAGS[@]}" -c "$source" -o "$object"
done

"$CC" "${CFLAGS[@]}" -c "$ROOT/platform/ps3/main.c" -o "$OBJ/main.o"
"$CC" "${CFLAGS[@]}" -c "$BONES_RHI_ROOT/src/rsx/core.c" \
  -o "$OBJ/bones_rhi_core.o"
"$CC" "${CFLAGS[@]}" -c "$BONES_RHI_ROOT/src/rsx/ui.c" \
  -o "$OBJ/bones_rhi_ui.o"

if [[ "$AUDIO_ENABLED" == 1 ]]; then
# miniaudio's single implementation TU is large and slow to compile, so keep
# its objects across rebuilds. Changing any audio source (or miniaudio.h)
# invalidates the cache, and so does a toolchain/flag change: objects built
# for 4-byte pointers cannot be linked into a 64-bit build.
MA_CFLAGS=(
  "${CFLAGS[@]}"
  -I"$MINIAUDIO_PS3_ROOT/include"
  -I"$MINIAUDIO_DIR"
  -I"$BONES_AUDIO_ROOT/src/ps3"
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
    "$BONES_AUDIO_ROOT/src/ps3/audio.c" \
    "$BONES_AUDIO_ROOT/src/ps3/audio.h"; do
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
    "$BONES_AUDIO_ROOT/src/ps3/audio.c" \
    -o "$AUDIO_OBJ/audio.o"
  printf '%s\n' "$AUDIO_FINGERPRINT" > "$AUDIO_STAMP"
else
  echo "build_ps3: audio backend unchanged"
fi
fi

echo "build_ps3: linking"
LINK_OBJS=("$OBJ"/*.o)
if [[ "$AUDIO_ENABLED" == 1 ]]; then
  LINK_OBJS+=("$AUDIO_OBJ"/*.o)
fi
"$CC" -mcpu=cell -mhard-float -Wl,--gc-sections -o "$BUILD/sdv.elf" \
  "${LINK_OBJS[@]}" -L"$PS3DK/ppu/lib" \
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
  mkdir -p "$RUN/assets/data" "$RUN/assets/maps" "$RUN/assets/textures" \
    "$RUN/assets/fonts"
  rm -f "$RUN/assets/data/"*.json "$RUN/assets/maps/"*.json \
    "$RUN/assets/textures/"* "$RUN/assets/fonts/"*.json
  cp "$ASSET_ROOT"/data/*.json "$RUN/assets/data/"
  cp "$ASSET_ROOT"/maps/*.json "$RUN/assets/maps/"
  if [[ -d "$ASSET_ROOT/fonts" ]]; then
    cp "$ASSET_ROOT"/fonts/*.json "$RUN/assets/fonts/"
  fi
  # Map sheets include the spring/summer/fall/winter variants used by the
  # outdoor locations. Copy every Maps_* sheet so switching season or
  # location never depends on a hard-coded per-map list. The expansion sheets
  # (Maps_Mines_mine, Maps_DesertTiles, Maps_DesertTiles_Extended and
  # Maps_<season>_monsterGraveTiles) all live under Maps/ in the game content,
  # so they ride the same glob.
  map_sheets=0
  for source in "$ASSET_ROOT"/textures/Maps_*.rgba; do
    if [[ -f "$source" ]]; then
      cp "$source" "$RUN/assets/textures/"
      map_sheets=$((map_sheets + 1))
    fi
  done
  echo "build_ps3: staged $map_sheets map sheets (Maps_*)"
  # Name the expansion families explicitly so the log says what is ready for
  # the new locations instead of hiding them in the glob. Absent ones stay
  # quiet here: the per-map cross-check below reports the ones a map needs.
  for name in Maps_Mines_mine Maps_DesertTiles Maps_DesertTiles_Extended \
              Maps_spring_monsterGraveTiles Maps_summer_monsterGraveTiles \
              Maps_fall_monsterGraveTiles Maps_winter_monsterGraveTiles; do
    if [[ -f "$RUN/assets/textures/$name.rgba" ]]; then
      echo "build_ps3: staged expansion sheet $name.rgba"
    fi
  done
  for name in \
    Characters_Farmer_farmer_base Characters_Farmer_pants \
    Characters_Farmer_shirts Characters_Farmer_hairstyles \
    Characters_NPCs_atlas \
    TileSheets_crops TileSheets_furniture TileSheets_craftables \
    TerrainFeatures_hoeDirt \
    Buildings_farm_atlas LooseSprites_Cursors \
    LooseSprites_logo Minigames_TitleButtons_intro \
    Minigames_TitleButtons Minigames_Clouds \
    Fonts_SmallFont Fonts_SpriteFont1 Fonts_UiFont; do
    source="$ASSET_ROOT/textures/$name.rgba"
    if [[ -f "$source" ]]; then
      cp "$source" "$RUN/assets/textures/"
    else
      echo "build_ps3: warning missing asset $name.rgba" >&2
    fi
  done

  # Cross-check every sheet a staged map references against the staged
  # textures. The map JSON keeps the original ImageSource ("Maps/paths"); the
  # renderer binds "<ImageSource with / replaced by _>.rgba" and swaps the
  # season prefix of seasonal sheets (render/scene.nim seasonalImageName), so
  # a seasonal sheet needs all four variants. Warn, do not fail: a partial
  # dump is still useful for the maps it does cover, but the build must say
  # out loud that a map would boot with an empty texture slot.
  missing_sheets=0
  for map in "$RUN/assets/maps/"*.json; do
    [[ -f "$map" ]] || continue
    while IFS= read -r image; do
      [[ -n "$image" ]] || continue
      base=${image##*/}
      case "$base" in
        spring_*|summer_*|fall_*|winter_*)
          for season in spring summer fall winter; do
            file="${image%$base}${season}_${base#*_}.rgba"
            file=${file//\//_}
            if [[ ! -f "$RUN/assets/textures/$file" ]]; then
              echo "build_ps3: warning ${map##*/} references missing texture $file" >&2
              missing_sheets=$((missing_sheets + 1))
            fi
          done
          ;;
        *)
          file="${image//\//_}.rgba"
          if [[ ! -f "$RUN/assets/textures/$file" ]]; then
            echo "build_ps3: warning ${map##*/} references missing texture $file" >&2
            missing_sheets=$((missing_sheets + 1))
          fi
          ;;
      esac
    done < <(grep -o '"image": *"[^"]*"' "$map" | sed 's/.*"\([^"]*\)"$/\1/')
  done
  if [[ $missing_sheets -gt 0 ]]; then
    echo "build_ps3: WARNING $missing_sheets map texture(s) missing; those maps will draw with empty slots" >&2
  else
    echo "build_ps3: every sheet referenced by the staged maps is staged"
  fi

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
