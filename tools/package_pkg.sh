#!/usr/bin/env bash
# Wrap the built PPU runtime into an installable PS3 .pkg.
#
#   tools/package_pkg.sh [output-directory]
#
# Expects a finished build (tools/build_ps3.sh writes build/ps3/sdv.stripped.elf
# and stages build/ps3/run/assets). The package is a "fake" package: unsigned
# header, NPDRM EBOOT (drmType 3, free), so it installs on HEN/CFW consoles.
#
# Environment overrides:
#   PS3DEV       PS3 toolchain root (same search as tools/build_ps3.sh)
#   CONTENT_ID   package content id (default UP0001-SDVPS3000_00-0000000000000000)
#   TITLE_ID     application id (default SDVPS3000)
#   TITLE        display title (default "Stardew Valley")
#   APP_VER      package version (default 01.00)

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="$ROOT/build/ps3"
RUN="$BUILD/run"
OUT_DIR="${1:-$BUILD/pkg}"
STAGE="$BUILD/pkg-stage"

CONTENT_ID="${CONTENT_ID:-UP0001-SDVPS3000_00-0000000000000000}"
TITLE_ID="${TITLE_ID:-SDVPS3000}"
TITLE="${TITLE:-Stardew Valley}"
APP_VER="${APP_VER:-01.00}"
ART_DIR="${ART_DIR:-$ROOT/build/pkg-art}"

ELF="$BUILD/sdv.stripped.elf"
ASSETS="$RUN/assets"

die() {
  echo "package_pkg: $*" >&2
  exit 1
}

# --- Toolchain (same candidate search as the build script) ------------------
if [[ -z "${PS3DEV:-}" ]]; then
  for candidate in "$ROOT/../sources/ps3dev" "$ROOT/../../sources/ps3dev"; do
    if [[ -x "$candidate/ppu/bin/powerpc64-ps3-elf-gcc" ]]; then
      PS3DEV="$candidate"
      break
    fi
  done
fi
[[ -n "${PS3DEV:-}" ]] || die "no PS3 toolchain found; export PS3DEV"

PKG="$PS3DEV/bin/pkg"
SFO="$PS3DEV/bin/sfo"
MAKE_NPDRM="$PS3DEV/bin/make_self_npdrm"
ICON="${ICON0:-$PS3DEV/bin/ICON0.PNG}"
for tool in "$PKG" "$SFO" "$MAKE_NPDRM"; do
  [[ -x "$tool" ]] || die "missing toolchain binary: $tool"
done

[[ -f "$ELF" ]] || die "missing $ELF; run tools/build_ps3.sh first"
[[ -d "$ASSETS" ]] || die "missing $ASSETS; run tools/build_ps3.sh --stage first"

mkdir -p "$OUT_DIR"
rm -rf "$STAGE"
mkdir -p "$STAGE/USRDIR"

# --- EBOOT (NPDRM self patched later by pkg) -------------------------------
"$MAKE_NPDRM" "$ELF" "$STAGE/USRDIR/EBOOT.BIN" "$CONTENT_ID" >/dev/null

# --- PARAM.SFO -------------------------------------------------------------
SFO_XML="$(mktemp)"
trap 'rm -f "$SFO_XML"' EXIT
cat > "$SFO_XML" <<EOF
<?xml version="1.0" ?>
<sfo>
  <value name="APP_VER" type="string">$APP_VER</value>
  <value name="ATTRIBUTE" type="integer">0</value>
  <value name="BOOTABLE" type="integer">1</value>
  <value name="CATEGORY" type="string">HG</value>
  <value name="LICENSE" type="string">Homebrew port built with PSL1GHT. Requires a copy of Stardew Valley you own.</value>
  <value name="PARENTAL_LEVEL" type="integer">0</value>
  <value name="PS3_SYSTEM_VER" type="string">01.8000</value>
  <value name="RESOLUTION" type="integer">63</value>
  <value name="SOUND_FORMAT" type="integer">279</value>
  <value name="TITLE" type="string">$TITLE</value>
  <value name="TITLE_ID" type="string">$TITLE_ID</value>
  <value name="VERSION" type="string">$APP_VER</value>
</sfo>
EOF
"$SFO" --fromxml "$SFO_XML" "$STAGE/PARAM.SFO" >/dev/null

[[ -f "$ICON" ]] && cp "$ICON" "$STAGE/ICON0.PNG"

# --- XMB artwork ------------------------------------------------------------
# ICON0/PIC1/SND0 come from tools/make_pkg_art.sh when it has been run; the
# stock PSL1GHT icon is the fallback so the package always shows something.
for art in ICON0.PNG PIC1.PNG SND0.AT3; do
  if [[ -f "$ART_DIR/$art" ]]; then
    cp "$ART_DIR/$art" "$STAGE/$art"
  fi
done
if [[ -f "$ART_DIR/ICON0.PNG" ]]; then
  echo "package_pkg: XMB artwork from $ART_DIR"
else
  echo "package_pkg: no $ART_DIR/ICON0.PNG; using the stock PSL1GHT icon" >&2
fi

# --- Assets (hardlink when possible; pkg copies the bytes anyway) ----------
cp -al "$ASSETS" "$STAGE/USRDIR/assets" 2>/dev/null \
  || cp -a "$ASSETS" "$STAGE/USRDIR/assets"

# --- Seed save -------------------------------------------------------------
# A fresh install has no save, so the package ships one. It MUST come from the
# versioned seed, never from build/ps3/run/save.xml: that file is whatever the
# last test session wrote, and a release once went out with a developer's
# in-progress farm inside. SEED_SAVE can point elsewhere, but the default is
# the checked-in fixture.
SEED_SAVE="${SEED_SAVE:-$ROOT/assets/save_seed.xml}"
if [[ ! -f "$SEED_SAVE" ]]; then
  echo "package_pkg: no seed save at $SEED_SAVE" >&2
  echo "package_pkg: refusing to build a package that cannot boot on a fresh install" >&2
  exit 1
fi
cp "$SEED_SAVE" "$STAGE/USRDIR/save_default.xml"
echo "package_pkg: seed $(sha256sum "$SEED_SAVE" | cut -c1-16) from $SEED_SAVE"

PKG_OUT="$OUT_DIR/$TITLE_ID-$APP_VER.pkg"
rm -f "$PKG_OUT"
"$PKG" --contentid="$CONTENT_ID" "$STAGE" "$PKG_OUT"

echo "package_pkg: wrote $PKG_OUT"
ls -l "$PKG_OUT"
command -v sha256sum >/dev/null && sha256sum "$PKG_OUT"
