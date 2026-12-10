#!/usr/bin/env bash
# Build the XMB artwork for the installable package.
#
#   tools/make_pkg_art.sh [output-directory]
#
# Produces ICON0.PNG (320x176), PIC1.PNG (1920x1080) and SND0.AT3 from local
# game data only:
#   - the farm render comes from build/farm_preview (same renderer as the port)
#   - the wordmark comes from build/ps3/run/assets/textures/LooseSprites_logo.rgba
#   - the music is encoded from build/audio/music/spring1.mp3
#
# Requirements: ffmpeg, and for SND0.AT3 an ATRAC3 encoder. Set ATRACDENC to the
# atracdenc binary (https://github.com/dcherednik/atracdenc, `-e atrac3
# --container riff`). Without it the script keeps any existing SND0.AT3 and
# regenerates the images only.
#
# Environment overrides:
#   SAVE       save used for the preview (default build/ps3/run/save.xml)
#   ASSETS     staged asset directory (default build/ps3/run/assets)
#   MUSIC      source music (default build/audio/music/spring1.mp3)
#   ATRACDENC  atracdenc binary
#   MUSIC_SECONDS  music length (default 45)

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-$ROOT/build/pkg-art}"
SAVE="${SAVE:-$ROOT/build/ps3/run/save.xml}"
ASSETS="${ASSETS:-$ROOT/build/ps3/run/assets}"
MUSIC="${MUSIC:-$ROOT/build/audio/music/spring1.mp3}"
ATRACDENC="${ATRACDENC:-$(command -v atracdenc || true)}"
TRACK_SECONDS="${MUSIC_SECONDS:-45}"

die() {
  echo "make_pkg_art: $*" >&2
  exit 1
}
need() {
  command -v "$1" >/dev/null 2>&1 || die "missing tool: $1"
}

need ffmpeg
[[ -f "$SAVE" ]] || die "missing save: $SAVE"
[[ -d "$ASSETS" ]] || die "missing assets: $ASSETS"
[[ -f "$ASSETS/textures/LooseSprites_logo.rgba" ]] \
  || die "missing $ASSETS/textures/LooseSprites_logo.rgba (run tools/assetdump + build_ps3.sh --stage)"

mkdir -p "$OUT_DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if [[ ! -x "$ROOT/build/farm_preview" ]] || \
   [[ "$ROOT/src/farm_preview.nim" -nt "$ROOT/build/farm_preview" ]]; then
  echo "make_pkg_art: building farm_preview"
  nim c --hints:off --warnings:off --path:"$ROOT/src" \
    -o:"$ROOT/build/farm_preview" "$ROOT/src/farm_preview.nim" >/dev/null
fi

echo "make_pkg_art: rendering the farm"
"$ROOT/build/farm_preview" "$SAVE" "$ASSETS" "$TMP/farm.ppm" >/dev/null
ffmpeg -y -loglevel error -i "$TMP/farm.ppm" "$TMP/farm.png"

echo "make_pkg_art: extracting the wordmark"
# SDVTEX1: 7-byte magic, width/height as little-endian u32, then RGBA8 pixels.
python3 - "$ASSETS/textures/LooseSprites_logo.rgba" "$TMP/logo.png" <<'PY'
import struct, subprocess, sys
source, target = sys.argv[1], sys.argv[2]
data = open(source, 'rb').read()
if data[:7] != b'SDVTEX1':
    sys.exit('not an SDVTEX1 texture: ' + source)
width, height = struct.unpack('<II', data[7:15])
pixels = data[15:15 + width * height * 4]
subprocess.run(
    ['ffmpeg', '-y', '-loglevel', 'error', '-f', 'rawvideo',
     '-pix_fmt', 'rgba', '-s', f'{width}x{height}', '-i', '-', target],
    input=pixels, check=True)
PY

echo "make_pkg_art: composing ICON0 and PIC1"
# 1) PIC1: crop the hotbar off the render, letterbox it, then drop the wordmark
#    top-centre with a soft shadow.
ffmpeg -y -loglevel error -i "$TMP/farm.png" -i "$TMP/logo.png" -filter_complex "
[0:v]crop=1280:640:0:0,scale=1920:960:flags=lanczos,pad=1920:1080:0:60:black[bg];
[1:v]scale=520:-1:flags=lanczos[lg];
[lg]split[l1][l2];
[l2]format=rgba,geq=r=0:g=0:b=0:a='alpha(X,Y)*0.5',boxblur=8:8[sh];
[bg][sh]overlay=708:76[bg2];
[bg2][l1]overlay=700:68[out]" -frames:v 1 -map "[out]" "$OUT_DIR/PIC1.PNG"

# 2) ICON0: the same scene at XMB icon size, darkened so the wordmark reads.
ffmpeg -y -loglevel error -i "$TMP/farm.png" -i "$TMP/logo.png" -filter_complex "
[0:v]crop=1280:640:0:0,scale=320:176:flags=lanczos,eq=brightness=-0.18[bg];
[1:v]scale=280:-1:flags=lanczos[lg];
[lg]split[l1][l2];
[l2]format=rgba,geq=r=0:g=0:b=0:a='alpha(X,Y)*0.5',boxblur=4:4[sh];
[bg][sh]overlay=24:34[bg2];
[bg2][l1]overlay=20:30[out]" -frames:v 1 -map "[out]" "$OUT_DIR/ICON0.PNG"

if [[ -n "$ATRACDENC" && -x "$ATRACDENC" ]]; then
  [[ -f "$MUSIC" ]] || die "missing music: $MUSIC"
  echo "make_pkg_art: encoding SND0.AT3 from $(basename "$MUSIC")"
  ffmpeg -y -loglevel error -i "$MUSIC" -t "$TRACK_SECONDS" \
    -af "afade=t=in:d=1.5,afade=t=out:st=$((TRACK_SECONDS - 3)):d=3" \
    -ar 44100 -ac 2 -c:a pcm_s16le "$TMP/theme.wav"
  "$ATRACDENC" -e atrac3 --container riff \
    -i "$TMP/theme.wav" -o "$OUT_DIR/SND0.AT3" >/dev/null
else
  echo "make_pkg_art: ATRACDENC not set; keeping existing SND0.AT3 (if any)" >&2
fi

echo "make_pkg_art: wrote"
ls -l "$OUT_DIR"/ICON0.PNG "$OUT_DIR"/PIC1.PNG 2>/dev/null || true
[[ -f "$OUT_DIR/SND0.AT3" ]] && ls -l "$OUT_DIR/SND0.AT3"
