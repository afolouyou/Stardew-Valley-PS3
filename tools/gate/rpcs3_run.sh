#!/usr/bin/env bash
# Run one RPCS3 gate and leave the evidence behind.
#
#   tools/gate/rpcs3_run.sh <tag> [boot-target]
#
# What it guarantees, because previous gates lost evidence to these three:
#   * the player save is snapshotted before the run and restored after it,
#     so a gate never ships a test session inside the packaged seed;
#   * RPCS3.log is copied out immediately (it rotates on the next start and
#     the rotated file has been left unreadable);
#   * exactly one instance runs: it refuses to start when another is alive.
#
# It does not drive the pad. The window takes XTest events, so activate it and
# send plain keys; the helpers the first version of this note mentioned
# (xkey2/xcombo) no longer exist, and `xdotool key --window` does not reach a Qt
# window under XWayland, so activate first:
#
#   xdotool windowactivate --sync <wid>
#   xdotool keydown x; sleep 0.6; xdotool keyup x   # Cross, HELD
#   xdotool keydown Down; sleep 2; xdotool keyup Down   # hold to walk
#
# A tap (`xdotool key`) is routinely lost: the pad poll reads a button only
# while it is down and a short press can fall between samples. Hold every
# button for at least ~0.5 s. Verified on 14/Dez: a tap on Cross did nothing
# for four runs, a 0.6 s hold skipped the title and entered the world.
#
# Env: RPCS3 (binary), RUN (runtime dir), OUT (evidence dir)

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RUN="${RUN:-$ROOT/build/ps3/run}"
RPCS3="${RPCS3:-/home/folou/Container/sources/rpcs3-extracted/usr/bin/rpcs3}"
OUT="${OUT:-/tmp/opencode/gate}"
TAG="${1:?usage: rpcs3_run.sh <tag> [boot-target]}"
TARGET="${2:-./sdv.fake.self}"

mkdir -p "$OUT"

if pgrep -x rpcs3 >/dev/null; then
  echo "rpcs3_run: another RPCS3 is running (PID $(pgrep -x rpcs3 | tr '\n' ' ')); refusing" >&2
  exit 1
fi

SAVE="$RUN/save.xml"
SNAP="$OUT/save_before_$TAG.xml"
if [[ -f "$SAVE" ]]; then
  cp "$SAVE" "$SNAP"
  echo "rpcs3_run: save snapshot $(sha256sum "$SNAP" | cut -c1-16)"
fi

cd "$RUN"
env QT_QPA_PLATFORM=xcb nohup setsid "$RPCS3" --no-gui \
  --input-config Keyboard "$TARGET" > "$OUT/rpcs3_$TAG.stdout" 2>&1 &
PID=$!
echo "$PID" > "$OUT/rpcs3_$TAG.pid"
echo "rpcs3_run: started $PID, waiting for the FPS window"

WID=""
for _ in $(seq 1 60); do
  sleep 1
  WID="$(DISPLAY=:0 xdotool search --name 'FPS:' 2>/dev/null | head -1 || true)"
  [[ -n "$WID" ]] && break
  kill -0 "$PID" 2>/dev/null || { echo "rpcs3_run: process died early" >&2; tail -20 "$OUT/rpcs3_$TAG.stdout" >&2; exit 1; }
done

if [[ -z "$WID" ]]; then
  echo "rpcs3_run: no game window after 60s" >&2
  exit 1
fi
echo "rpcs3_run: window $WID"

echo "$WID" > "$OUT/window_$TAG"
echo "rpcs3_run: run your key sequence, then call: tools/gate/rpcs3_stop.sh $TAG"
