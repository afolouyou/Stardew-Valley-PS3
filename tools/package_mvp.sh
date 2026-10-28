#!/usr/bin/env bash
# Create a source/binary delivery tarball without game assets or saves.
#
#   tools/package_mvp.sh [output-directory]
#
# The generated archive is for handing the port to another user who owns
# Stardew Valley. It never contains extracted textures, maps, data, or saves.

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
OUT_DIR=${1:-"$ROOT/dist"}
STAMP=$(date +%Y%m%d)
NAME="stardew-valley-ps3-mvp-$STAMP"
STAGE=$(mktemp -d "${TMPDIR:-/tmp}/sdv-package.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT

mkdir -p "$OUT_DIR"
mkdir -p "$STAGE/$NAME"
cp -a "$ROOT/src" "$ROOT/platform" "$ROOT/tools" "$ROOT/tests" "$ROOT/docs" \
  "$ROOT/StardewValleyPS3.nimble" "$ROOT/README.md" "$ROOT/LICENSE" \
  "$STAGE/$NAME/"

# Build products, local tool caches, host test binaries and any staged game
# data are deliberately excluded.
rm -rf "$STAGE/$NAME/tools/assetdump/bin" \
       "$STAGE/$NAME/tools/assetdump/obj" \
       "$STAGE/$NAME/tests/all" \
       "$STAGE/$NAME/tests/nimcache"
find "$STAGE/$NAME" -type f \( -name '*.rgba' -o -name '*.png' -o \
  -name '*.xnb' -o -name '*.wav' -o -name '*.mp3' -o -name '*.xml' -o \
  -name '*.self' -o -name '*.elf' \) -delete

if [[ -f "$ROOT/build/ps3/run/sdv.fake.self" ]]; then
  mkdir -p "$STAGE/$NAME/bin"
  cp "$ROOT/build/ps3/run/sdv.fake.self" "$STAGE/$NAME/bin/"
fi

cat > "$STAGE/$NAME/PACKAGE.txt" <<'EOF'
Stardew Valley PS3 MVP package

This archive contains the port's source, tools, tests and, when present,
bin/sdv.fake.self. It contains no Stardew Valley assets and no save files.

To run it you must own Stardew Valley 1.6.15.24356, extract the runtime
data with tools/assetdump from your own installation, and stage it with
tools/build_ps3.sh --stage DIR. Sound effects and music are optional and
local-only: tools/extract_audio.py writes them to build/audio, and
SDV_AUDIO_DIR points the staging step at that directory. See README.md and
docs/AUDIO.md.

Do not redistribute extracted game assets or personal saves.
EOF

ARCHIVE="$OUT_DIR/$NAME.tar.gz"
tar -C "$STAGE" -czf "$ARCHIVE" "$NAME"
echo "package: $ARCHIVE"
sha256sum "$ARCHIVE"
if tar -tzf "$ARCHIVE" | grep -E '\.(rgba|png|xnb|wav|mp3|xml)$' >/dev/null; then
  echo "package: refusing to ship game assets or saves" >&2
  exit 1
fi
