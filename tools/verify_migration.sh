#!/usr/bin/env bash
# Host-side verification of the desktop migration.
#
#   tools/verify_migration.sh
#
# Runs every gate that does not need the PS3 or a window, and prints one line
# per gate so a failure is obvious. The device lane (build_ps3.sh, RPCS3) is
# deliberately out of scope: the coordinator owns it.
#
# Each gate is independent; the script keeps going after a failure and exits
# non-zero at the end if any gate failed.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RHI="${BONES_RHI_ROOT:-$ROOT/../bones_rhi}"
AUDIO="${BONES_AUDIO_ROOT:-$ROOT/../bones_audio}"
TMP="${TMPDIR:-/tmp}/sdv-verify"
OUT="$TMP/out"
FAILED=0
SKIPPED=0
ALLOW_SKIP=0
[[ "${1:-}" == "--allow-skip" ]] && ALLOW_SKIP=1

mkdir -p "$OUT"

pass() { printf '  [PASS] %s\n' "$1"; }
fail() { printf '  [FAIL] %s\n' "$1"; FAILED=1; }
# A skip means a gate did not run. Treating that as success is how a green
# here stops meaning anything; only --allow-skip downgrades it.
skip() {
  printf '  [SKIP] %s\n' "$1"
  SKIPPED=$((SKIPPED + 1))
  [[ "$ALLOW_SKIP" == 1 ]] || FAILED=1
}

run() {
  local name="$1"
  shift
  if "$@" > "$OUT/$name.log" 2>&1; then
    pass "$name"
  else
    fail "$name (see $OUT/$name.log)"
  fi
}

echo "verify_migration: game=$ROOT"
echo "verify_migration: rhi=$RHI audio=$AUDIO"
echo

echo "game (host)"
run "nimble test" bash -c "cd '$ROOT' && nimble test"
run "nim check ps3_main (null)" bash -c "cd '$ROOT' && nim check --hints:off --warnings:off -d:bonesRhiNull -d:bonesAudioNull --path:src --path:'$RHI/src' --path:'$AUDIO/src' src/ps3_main.nim"

echo
echo "game (linux)"
if [[ -f "$ROOT/tests/fixtures/day1_spring.xml" ]]; then
  run "buildlinux" bash -c "cd '$ROOT' && nimble buildlinux"
  if [[ -x "$ROOT/build/linux/sdv_linux" ]]; then
    cp "$ROOT/tests/fixtures/day1_spring.xml" "$TMP/save-null.xml"
    run "sdv_linux 60 frames" bash -c "cd '$ROOT' && build/linux/sdv_linux --frames 60 --save '$TMP/save-null.xml' --assets build/ps3/run/assets"
  else
    skip "sdv_linux binary missing"
  fi

  # Sound is the build default; the migration gate is device-free, so opt out.
  run "buildlinuxvk" bash -c "cd '$ROOT' && nimble buildlinuxvk -- --no-audio"
  if [[ -x "$ROOT/build/linux/sdv_linuxvk" ]]; then
    cp "$ROOT/tests/fixtures/day1_spring.xml" "$TMP/save-vk.xml"
    run "sdv_linuxvk offscreen" bash -c "cd '$ROOT' && build/linux/sdv_linuxvk --render-frames 1 --ppm '$TMP/frame.ppm' --save '$TMP/save-vk.xml' --assets build/ps3/run/assets"
    if grep -q "dropped=0" "$OUT/sdv_linuxvk offscreen.log" 2>/dev/null ||
       grep -q "dropped=0" "$OUT/'sdv_linuxvk offscreen'.log" 2>/dev/null; then
      pass "vulkan frame drew without drops"
    elif [[ -f "$OUT/'sdv_linuxvk offscreen'.log" ]]; then
      fail "vulkan frame reported drops"
    fi
  else
    skip "sdv_linuxvk binary missing"
  fi

  # SDL3 is the host with gamepad support and a native Wayland surface. It was
  # built and validated by hand only, which is how the orphan test files rotted;
  # gate the build and a headless run so it cannot drift silently. The windowed
  # and --pad-script paths need a display and stay manual (docs/LINUX.md §4).
  run "buildlinuxsdl" bash -c "cd '$ROOT' && nimble buildlinuxsdl -- --no-audio"
  if [[ -x "$ROOT/build/linux/sdv_linuxsdl" ]]; then
    cp "$ROOT/tests/fixtures/day1_spring.xml" "$TMP/save-sdl.xml"
    run "sdv_linuxsdl 60 frames" bash -c "cd '$ROOT' && build/linux/sdv_linuxsdl --frames 60 --save '$TMP/save-sdl.xml' --assets build/ps3/run/assets"
  else
    skip "sdv_linuxsdl binary missing"
  fi
else
  skip "save fixture missing"
fi

echo
echo "bones_rhi"
if [[ -d "$RHI" ]]; then
  run "rhi nimble test" bash -c "cd '$RHI' && nimble test"
  run "rhi testvkfresh" bash -c "cd '$RHI' && nimble testvkfresh"
else
  skip "bones_rhi not found at $RHI"
fi

echo
echo "bones_audio"
if [[ -d "$AUDIO" ]]; then
  run "audio nimble test" bash -c "cd '$AUDIO' && nimble test"
else
  skip "bones_audio not found at $AUDIO"
fi

echo
echo "extra suites"
run "testextra" bash -c "cd '$ROOT' && nimble testextra"
run "testconformance" bash -c "cd '$ROOT' && nimble testconformance"

echo
if [[ "$FAILED" == 0 && "$SKIPPED" == 0 ]]; then
  echo "verify_migration: all host gates passed"
elif [[ "$FAILED" == 0 ]]; then
  echo "verify_migration: gates passed with $SKIPPED skipped"
else
  echo "verify_migration: FAILURES present ($SKIPPED skipped; logs in $OUT)"
fi
exit "$FAILED"
