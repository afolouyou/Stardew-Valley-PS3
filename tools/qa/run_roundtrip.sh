#!/usr/bin/env bash
# Build and run the save round-trip harness (Lane Q, task Q2).
#
#   tools/qa/run_roundtrip.sh [fixtures-dir]
#
# Host-only: needs nimble/Nim but no PS3 toolchain or game assets.
# Exit code equals the number of failures reported by the harness.
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$ROOT"

FIXTURES=${1:-tests/fixtures}
nim c --hints:off --warnings:off --path:src \
  -o:"$ROOT/build/roundtrip" tools/qa/save_roundtrip.nim
exec "$ROOT/build/roundtrip" "$FIXTURES"
