## Wave 14 - save/performance infrastructure lane.
##
## Covers the fixed-Huffman DEFLATE writer (real LZ77 compression) and the
## newly typed Farmer.chestConsumedMineLevels, the level-100 mine-chest
## stardrop source (Utility.cs:6075-6083).

import std/[strutils, tables, unittest]

import stardew_ps3/[save_xml, save_zlib]
import stardew_ps3/sim/perfection

const
  MinimalSave = "<?xml version=\"1.0\" encoding=\"utf-8\"?>" &
    "<SaveGame><player><name>Lin</name><money>10</money></player>" &
    "<dayOfMonth>1</dayOfMonth><currentSeason>spring</currentSeason>" &
    "<year>1</year></SaveGame>"

  SaveWithMineChests = "<?xml version=\"1.0\" encoding=\"utf-8\"?>" &
    "<SaveGame><player><name>Lin</name><money>10</money>" &
    "<chestConsumedMineLevels><item><key><int>10</int></key>" &
    "<value><boolean>true</boolean></value></item>" &
    "<item><key><int>100</int></key>" &
    "<value><boolean>true</boolean></value></item></chestConsumedMineLevels>" &
    "</player><dayOfMonth>1</dayOfMonth>" &
    "<currentSeason>spring</currentSeason><year>1</year></SaveGame>"

  XmlSample = "<?xml version=\"1.0\"?><SaveGame><player><name>Lin</name>" &
    "<money>10</money><mailReceived><string>CF_Mines</string>" &
    "<string>CF_Fish</string></mailReceived></player>" &
    "<locations><GameLocation><name>Farm</name><objects>" &
    "<item><key><Vector2><X>1</X><Y>2</Y></Vector2></key></item>" &
    "</objects></GameLocation></locations></SaveGame>"

suite "wave14 fixed-Huffman DEFLATE":
  test "round trips through the reader for every payload shape":
    for payload in ["", "a", "ab", "abc", "hello save data",
                    repeat('x', 1000), repeat("Stardew Valley ", 500),
                    XmlSample]:
      let packed = deflateFixed(payload)
      check isZlib(packed)
      check inflateZlib(packed) == payload

  test "repetitive XML compresses smaller than the stored writer":
    let payload = repeat(XmlSample, 20)
    let stored = deflateZlib(payload)
    let fixed = deflateFixed(payload)
    check fixed.len < stored.len
    check inflateZlib(fixed) == payload

  test "the best writer picks the smaller stream and stays readable":
    let repetitive = repeat("<tag>value</tag>", 200)
    let randomish = "0123456789abcdef" & repeat('q', 3) & "ZYXWVUTSRQPONML"
    check deflateZlibBest(repetitive).len ==
          min(deflateZlib(repetitive).len, deflateFixed(repetitive).len)
    check inflateZlib(deflateZlibBest(repetitive)) == repetitive
    check inflateZlib(deflateZlibBest(randomish)) == randomish

  test "long matches and the 258 length cap round trip":
    for length in [3, 4, 257, 258, 259, 700]:
      let payload = repeat('a', length)
      check inflateZlib(deflateFixed(payload)) == payload

  test "a deterministic pseudo-random payload round trips":
    # Exercises literal runs, short matches and distance codes together.
    var seed = 12345'u32
    var payload = newString(5000)
    for i in 0 ..< payload.len:
      seed = seed * 1103515245'u32 + 12345'u32
      payload[i] = char((seed shr 16) and 0xff'u32)
    check inflateZlib(deflateFixed(payload)) == payload
    # A real save-like XML is highly repetitive; verify a mixed document too.
    let mixed = XmlSample & payload & XmlSample
    check inflateZlib(deflateFixed(mixed)) == mixed

suite "wave14 chestConsumedMineLevels":
  test "the player dictionary loads into typed state":
    let save = loadSaveXml(SaveWithMineChests)
    check save.state.chestConsumedMineLevels.len == 2
    check save.state.chestConsumedMineLevels[10]
    check save.state.chestConsumedMineLevels[100]

  test "an untouched dictionary round-trips byte-for-byte":
    check loadSaveXml(SaveWithMineChests).toXml() == SaveWithMineChests

  test "a new consumed level is appended and persisted":
    var save = loadSaveXml(SaveWithMineChests)
    save.state.chestConsumedMineLevels[120] = true
    let written = save.toXml()
    check written != SaveWithMineChests
    let reloaded = loadSaveXml(written)
    check reloaded.state.chestConsumedMineLevels[120]
    check reloaded.state.chestConsumedMineLevels[100]
    # The pre-existing entries are edited in place, not duplicated.
    check written.count("<int>100</int>") == 1

  test "flipping an existing value rewrites only that value":
    var save = loadSaveXml(SaveWithMineChests)
    save.state.chestConsumedMineLevels[100] = false
    let written = save.toXml()
    check loadSaveXml(written).state.chestConsumedMineLevels[100] == false
    check written.count("<boolean>true</boolean>") == 1

  test "a save without the node keeps it absent on a round trip":
    let save = loadSaveXml(MinimalSave)
    check save.state.chestConsumedMineLevels.len == 0
    check save.toXml() == MinimalSave

  test "the level-100 chest counts as the mines stardrop source":
    # Utility.cs:6080: CF_Mines OR chestConsumedMineLevels[100].
    check not minesStardrop(false, false)
    check minesStardrop(true, false)
    check minesStardrop(false, true)
    let save = loadSaveXml(SaveWithMineChests)
    check minesStardrop(false,
          save.state.chestConsumedMineLevels.getOrDefault(100, false))
