## Wave 13 - saves/fidelity lane.
##
## Covers the new zlib writer (stored DEFLATE blocks + Adler-32), the opt-in
## compressed save path, the persisted Qi Gem wallet and the indoor
## `lightLevel > 0` lighting branch.

import std/[strutils, unittest]

import stardew_ps3/[save_xml, save_zlib]
import stardew_ps3/sim/[calendar, lighting]

const
  MinimalSave = "<?xml version=\"1.0\" encoding=\"utf-8\"?>" &
    "<SaveGame><player><name>Lin</name><money>10</money>" &
    "<clubCoins>2</clubCoins><qiGems>7</qiGems></player>" &
    "<dayOfMonth>1</dayOfMonth><currentSeason>spring</currentSeason>" &
    "<year>1</year></SaveGame>"

suite "wave13 zlib writer":
  test "stored-block round trip covers empty, small and multi-block payloads":
    for payload in ["", "a", "hello save data",
                    repeat('x', 65535), repeat('y', 65536),
                    repeat("Stardew ", 30000)]:
      let packed = deflateZlib(payload)
      check isZlib(packed)
      check inflateZlib(packed) == payload

  test "multi-block output chunks at 65535 bytes":
    # Each stored block carries at most 65535 payload bytes plus its 5-byte
    # header; 65536 needs two blocks (5 + 65535 + 5 + 1) and the final flag only
    # on the second.
    let packed = deflateZlib(repeat('z', 65536))
    check packed.len == 2 + (5 + 65535) + (5 + 1) + 4
    check inflateZlib(packed) == repeat('z', 65536)

  test "a corrupted trailer is rejected by the reader":
    var packed = deflateZlib("payload")
    packed[^1] = char(uint8(ord(packed[^1])) xor 0xFF'u8)
    expect(ValueError):
      discard inflateZlib(packed)

suite "wave13 compressed save":
  test "a zlib-framed save loads and keeps the XML round trip":
    let packed = deflateZlib(MinimalSave)
    let save = loadSaveXml(packed)
    check save.state.farmer.name == "Lin"
    check save.toXml() == MinimalSave

  test "compression is opt-in on the write side":
    let save = loadSaveXml(MinimalSave)
    let plain = save.toXml()
    check not isZlib(plain)
    check plain == MinimalSave
    let packed = save.toXml(compress = true)
    check isZlib(packed)
    check inflateZlib(packed) == MinimalSave

suite "wave13 qi gems":
  test "qiGems loads from the player node":
    check loadSaveXml(MinimalSave).state.farmer.qiGems == 7

  test "a changed qiGems is written back in place":
    var save = loadSaveXml(MinimalSave)
    save.state.farmer.qiGems = 3
    let written = save.toXml()
    check "<qiGems>3</qiGems>" in written
    check loadSaveXml(written).state.farmer.qiGems == 3

  test "an untouched qiGems save still round-trips byte-for-byte":
    check loadSaveXml(MinimalSave).toXml() == MinimalSave

suite "wave13 lighting":
  test "indoor lightLevel follows the same clamped dusk curve":
    # Spring 09:00 is far from dusk, so the blend weight clamps to 0 and even
    # the `lightLevel > 0` branch (GameLocation.cs:7186) yields the day colour.
    let day = indoorAmbient(900, 0.0, Spring)
    check day == IndoorLight
    check indoorAmbient(900, 0.0, Spring, lightLevel = 0.6) == IndoorLight
    # Near truly-dark the curve has real weight; the lightLevel flag must not
    # change it once dusk already forces the branch.
    let dusk = indoorAmbient(1930, 0.0, Spring)
    check dusk != IndoorLight
    check indoorAmbient(1930, 0.0, Spring, lightLevel = 0.6) == dusk
    # ambientLight forwards the value for indoor locations.
    check ambientLight(false, false, false, 1930, 0.0, Spring,
                        lightLevel = 0.6) == dusk
