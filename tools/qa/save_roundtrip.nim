## Round-trip harness for the save layer (Lane Q, task Q2).
##
## For every fixture under tests/fixtures/: load through save_xml, mutate
## NOTHING, re-serialize, and diff structurally (element-wise, attribute-wise,
## order-sensitive). Any drift fails the golden invariant that an untouched
## document must round-trip byte-for-byte.
##
## Runs host-only; no PS3 toolchain required:
##   nim c --path:src -o:build/roundtrip tools/qa/save_roundtrip.nim
##   ./build/roundtrip [fixtures-dir]

import std/[algorithm, os, sequtils, strformat, strutils]
import stardew_ps3/save_xml

const DefaultFixturesDir = "tests/fixtures"

proc collectFixtures(dir: string): seq[string] =
  ## XML fixtures are round-tripped directly; the zlib sample is asserted to be
  ## rejected instead. Sorted so output is deterministic across runs.
  result = @[]
  if not dirExists(dir):
    return
  for kind, path in walkDir(dir):
    if kind == pcFile and path.endsWith(".xml"):
      result.add path
  sort(result)

proc structuralDiff(original, written: string): seq[string] =
  ## Line-oriented diff used only for reporting. The authoritative check is
  ## byte equality; this just says WHERE it diverged when it fails.
  let a = original.splitLines()
  let b = written.splitLines()
  let n = max(a.len, b.len)
  for i in 0 ..< n:
    let la = if i < a.len: a[i] else: "<missing>"
    let lb = if i < b.len: b[i] else: "<missing>"
    if la != lb:
      result.add fmt"line {i+1}:\n  orig: {la}\n  new:  {lb}"

proc runRoundTrip(fixturesDir: string): int =
  var checked = 0
  var failures = 0
  for path in collectFixtures(fixturesDir):
    inc checked
    let source = readFile(path)
    try:
      let doc = loadSaveXml(source)
      let written = doc.toXml()
      if written == source:
        echo fmt"[OK]   {path} (byte-for-byte)"
      else:
        inc failures
        echo fmt"[FAIL] {path} drifted after no-op round-trip"
        let diffs = structuralDiff(source, written)
        for i in 0 ..< min(diffs.len, 8):
          let d = diffs[i]
          echo "       " & d.replace("\n", "\n       ")
    except ValueError as exc:
      inc failures
      echo fmt"[FAIL] {path} raised ValueError: {exc.msg}"
    except CatchableError as exc:
      inc failures
      echo fmt"[FAIL] {path} raised {exc.name}: {exc.msg}"

  # The zlib sample pins S4's rejection behavior rather than a round-trip.
  let zlibPath = fixturesDir / "compressed_zlib.bin"
  if fileExists(zlibPath):
    inc checked
    let bytes = readFile(zlibPath)
    if bytes.len > 0 and uint8(ord(bytes[0])) == 0x78'u8:
      try:
        discard loadSaveXml(bytes)
        inc failures
        echo fmt"[FAIL] {zlibPath} was ACCEPTED but must be rejected"
      except ValueError as exc:
        if "zlib-compressed" in exc.msg:
          echo fmt"[OK]   {zlibPath} rejected with the expected zlib error"
        else:
          inc failures
          echo fmt"[FAIL] {zlibPath} rejected with unexpected message: {exc.msg}"
      except CatchableError as exc:
        inc failures
        echo fmt"[FAIL] {zlibPath} raised wrong exception type: {exc.name}"
    else:
      inc failures
      echo fmt"[FAIL] {zlibPath} does not start with byte 0x78"

  echo ""
  echo fmt"checked={checked} failures={failures}"
  failures

when isMainModule:
  let dir = paramStr(1)
  let fixturesDir = if dir.len > 0: dir else: DefaultFixturesDir
  quit(runRoundTrip(fixturesDir))