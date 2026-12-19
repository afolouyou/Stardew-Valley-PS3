## Fixture-driven save tests (Lane Q, task Q1/Q2 companion).
##
## These load the hand-authored 1.6.15-shaped XMLs under tests/fixtures/ and
## assert the behaviors the Wave 0 lanes introduced:
##   - S1: currentLocation derivation chain lastSleepLocation -> disconnectLocation -> homeLocation
##   - S2: root-level uniqueIDForThisGame / latestID captured and surviving round-trip
##   - S4: a corrupt zlib-framed payload is rejected with a ValueError
##         (valid zlib saves now load; see tests/wave11_saves.nim)
##   - golden invariant: untouched documents round-trip byte-for-byte
##
## Run host-only; no PS3 toolchain required.

import std/[options, os, strutils, unittest]
import stardew_ps3/save_xml
import stardew_ps3/sim/[calendar, crops]

const FixturesDir = "tests/fixtures"

proc fixturePath(name: string): string =
  # Allow running from repo root or from tests/ without path juggling.
  if fileExists(FixturesDir / name):
    FixturesDir / name
  else:
    "../" & FixturesDir / name

suite "fixture corpus":
  test "day1_spring parses with root IDs present":
    let doc = loadSaveXml(readFile(fixturePath("day1_spring.xml")))
    check doc.summary().uniqueIDForThisGame == 987654321'u64
    check doc.summary().latestID == 1000000000000000001'i64
    check doc.summary().currentLocation == "FarmHouse"
    check doc.summary().season == "spring"
    check doc.summary().dayOfMonth == 1

  test "winter_late carries a watered growing crop":
    let doc = loadSaveXml(readFile(fixturePath("winter_late.xml")))
    check doc.state.farm.terrain.len == 1
    check doc.state.farm.terrain[0].state == DirtWatered
    check doc.state.date.season == Winter
    check doc.state.date.day == 26

  test "year2_full exercises furniture, buildings and shipping bin":
    let doc = loadSaveXml(readFile(fixturePath("year2_full.xml")))
    check doc.state.buildings.len == 1
    check doc.state.buildings[0].buildingType == "Coop"
    check doc.state.furniture.len == 1
    check doc.state.shippingBin.len == 1
    check doc.state.farm.terrain[0].crop.get.fullyGrown

  test "town_positioned proves the S1 derivation priority":
    # lastSleepLocation=Town must win over disconnectLocation=BusStop.
    let doc = loadSaveXml(readFile(fixturePath("town_positioned.xml")))
    check doc.summary().currentLocation == "Town"

  test "missing lastSleepLocation falls back to disconnectLocation":
    # Hand-modify the town fixture in memory by stripping <lastSleepLocation>.
    var xml = readFile(fixturePath("town_positioned.xml"))
    xml = xml.replace("<lastSleepLocation>Town</lastSleepLocation>", "")
    let doc = loadSaveXml(xml)
    check doc.summary().currentLocation == "BusStop"

  test "both sleep and disconnect absent fall back to homeLocation":
    var xml = readFile(fixturePath("town_positioned.xml"))
    xml = xml.replace("<lastSleepLocation>Town</lastSleepLocation>", "")
    xml = xml.replace("<disconnectLocation>BusStop</disconnectLocation>", "")
    let doc = loadSaveXml(xml)
    # homeLocation is not set in this fixture either, so derivation yields "";
    # boot (lane B) treats empty as Farm default. Pin that contract here.
    check doc.summary().currentLocation.len == 0

  test "every XML fixture round-trips byte-for-byte":
    for kind, path in walkDir(FixturesDir):
      if kind != pcFile or not path.endsWith(".xml"):
        continue
      let source = readFile(path)
      let doc = loadSaveXml(source)
      check doc.toXml() == source

  test "corrupt compressed_zlib.bin is rejected with a zlib error":
    let bytes = readFile(fixturePath("compressed_zlib.bin"))
    check bytes.len > 0
    check uint8(ord(bytes[0])) == 0x78'u8
    expect(ValueError):
      discard loadSaveXml(bytes)
