#!/usr/bin/env bash
# Stop a gate started by rpcs3_run.sh and collect the evidence.
#
#   tools/gate/rpcs3_stop.sh <tag>
#
# Copies RPCS3.log out before it can rotate (the rotated .gz has been left
# unreadable before), restores the save snapshot and prints the interesting
# log lines.
#
# Env: OUT (evidence dir), RUN (runtime dir)

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RUN="${RUN:-$ROOT/build/ps3/run}"
OUT="${OUT:-/tmp/opencode/gate}"
TAG="${1:?usage: rpcs3_stop.sh <tag>}"

LOG="$HOME/.cache/rpcs3/RPCS3.log"
SNAP="$OUT/save_before_$TAG.xml"
DEST="$OUT/RPCS3_$TAG.log"

pkill -x rpcs3 2>/dev/null || true
for _ in $(seq 1 20); do
  pgrep -x rpcs3 >/dev/null || break
  sleep 1
done

if [[ -f "$LOG" ]]; then
  cp "$LOG" "$DEST"
  echo "rpcs3_stop: log copied to $DEST ($(wc -l < "$DEST") lines)"
else
  echo "rpcs3_stop: no $LOG" >&2
fi

if [[ -f "$SNAP" ]]; then
  cp "$SNAP" "$RUN/save.xml"
  echo "rpcs3_stop: save restored $(sha256sum "$RUN/save.xml" | cut -c1-16)"
fi

if [[ -f "$DEST" ]]; then
  echo "--- [sdv] / [font] / audio lines"
  grep -aoE "\[(sdv|font|sdv-audio|ba-audio)\][^\"]{0,120}" "$DEST" | tail -40 || true
  echo "--- save/shutdown lines"
  grep -aoE "(saveNow (start|end)|save skipped[^\"]{0,40}|shutdown[^\"]{0,40})" "$DEST" | tail -10 || true
fi
