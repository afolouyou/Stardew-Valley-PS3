## Wave 11 - saves lane.
##
## New Game authoring must stop inheriting the packaged seed save (a real
## late-game farm), zlib-framed 1.6 saves must load, and the save-slot layer
## must reject missing/corrupt/too-new files without parsing 3.7 MB.

import std/[algorithm, options, os, sets, strutils, unittest]

import stardew_ps3/[fileio, save_store, save_xml, save_zlib]
import stardew_ps3/ui/[load_game_ui, new_game_ui]

const
  SeedPath = "assets/save_seed.xml"
  ## zlib.compress() of a valid 2262-byte SaveGame XML (dynamic Huffman,
  ## BFINAL=1/BTYPE=2), generated once so the test needs no compressor.
  CompressedSaveHex =
    "78da8dd6c96ac3401084e15719748fa5eed10a63999cf20081dc452c1b8116e3" &
    "8de4eda3c45d436eae9b6d5cf0833e6614765fd3e8eefdf9322cf336914d96b8" &
    "7efe5cf6c37cdc26b7ebe1a54e766d78efeefd5b37f56d388ddd777f6ec361e8" &
    "c77dd6debbf1d6bbcc8dcbb99fdc70badc26b75fd66fee325cddbab886d4fefa" &
    "98884d7cf57c23b651db54f9f38ddac6db4688366f9bdc3639d196dba6b04d4d" &
    "b415b6296da3445b699bca3605d156d9a6b64d43b4d5b669f07c88b606cf140e" &
    "4ae6a14609910231020581859ce813601068a8984070107810a6102004220aa6" &
    "102404266aa61028042a9429040b818b9229040c818c8629040d050d4f142a68" &
    "28685444a1c66302364a62041a0a1a3913081a0a1a3513081a0a1ac214828682" &
    "46c11482868246c314828682863285a0a1a0513285a0e1b378443367346cf878" &
    "6c10891e367cbc4388441f2f11e06888116cf8788d3081b0e1e345c204c28687" &
    "0d610a61c3c7cb8429840d1faf13a610363c6c2853b8da987f5f335ee72ea47f" &
    "9f428a378ee3faf5e3f1a2d2caa6dc4811d2ffbf8534bea5fc00a9940f35"

proc compressedSaveXml(): string =
  ## The exact XML that CompressedSaveHex encodes.
  result = "<?xml version=\"1.0\" encoding=\"utf-8\"?><SaveGame><player>"
  for i in 0 ..< 40:
    result.add "<field" & $i & ">value " & $((i * 37) mod 101) &
      " lorem ipsum dolor sit amet</field" & $i & ">"
  result.add "<name>Ana</name></player><gameVersion>1.6.15</gameVersion></SaveGame>"

proc hexToBytes(hex: string): string =
  var i = 0
  while i + 1 < hex.len:
    result.add char(parseHexInt(hex[i .. i + 1]))
    i += 2

proc newProfile(): NewGameProfile =
  NewGameProfile(farmerName: "Ana", farmName: "Sol", favoriteThing: "Cafe",
    gender: "Female", farmType: 2, petType: "Cat", petBreed: 1,
    difficultyModifier: 0.75, seed: 4242, skin: 3, hair: 5,
    shirt: -1, pants: -1)

suite "wave11 zlib saves":
  test "inflate decodes a dynamic-Huffman zlib stream":
    let xml = compressedSaveXml()
    check isZlib(hexToBytes(CompressedSaveHex))
    check inflateZlib(hexToBytes(CompressedSaveHex)) == xml

  test "loadSaveXml decodes zlib and keeps the XML round-trip":
    let xml = compressedSaveXml()
    let save = loadSaveXml(hexToBytes(CompressedSaveHex))
    check save.state.farmer.name == "Ana"
    check save.toXml() == xml

  test "a damaged Adler checksum is rejected":
    var bytes = hexToBytes(CompressedSaveHex)
    bytes[^1] = char(uint8(ord(bytes[^1])) xor 0xFF'u8)
    expect(ValueError):
      discard inflateZlib(bytes)

  test "the old corrupt fixture still fails loudly":
    let path = "tests/fixtures/compressed_zlib.bin"
    if not fileExists(path):
      skip()
    else:
      expect(ValueError):
        discard loadSaveXml(readFile(path))

suite "wave11 new game is a clean 1.6 save":
  test "the seed save is reset, not inherited":
    if not fileExists(SeedPath):
      skip()
    else:
      let xml = applyNewGameProfile(readFile(SeedPath), newProfile())
      let save = loadSaveXml(xml)
      # Identity and 1.6 start rules.
      check save.summary.farmerName == "Ana"
      check save.state.farmer.farmName == "Sol"
      check save.state.farmer.money == 500
      check save.state.farmer.maxItems == 12
      check save.summary.season == "spring"
      check save.summary.dayOfMonth == 1
      check save.summary.year == 1
      check save.summary.uniqueIDForThisGame == 4242'u64
      check save.state.farmer.farmingLevel == 0
      check save.state.farmer.fishingLevel == 0
      check save.state.farmer.foragingLevel == 0
      check save.state.farmer.miningLevel == 0
      check save.state.farmer.combatLevel == 0
      check save.state.farmer.professions.len == 0
      check save.state.farmer.questLog.len == 0
      check save.state.farmer.eventsSeen.len == 0
      check save.state.farmer.mail.received.len == 0
      # Inventory: exactly the five base tools, no late-game gear.
      var itemIds: seq[string]
      for slot in save.state.farmer.inventory.slots:
        if slot.isSome:
          itemIds.add slot.get.itemId
          check slot.get.upgradeLevel == 0
          check slot.get.itemType != "MeleeWeapon" or slot.get.itemId == "47"
      check itemIds.len == 6
      check itemIds.sorted == @["47", "472", "Axe", "Hoe", "Pickaxe",
                                "WateringCan"]
      # Farm: no crops, litter, trees or animals left from the seed save.
      check save.state.farm.terrain.len == 0
      check save.state.farm.objects.len == 0
      check save.state.farm.trees.len == 0
      check save.state.farm.grasses.len == 0
      check save.state.farm.bushes.len == 0
      var buildingTypes: seq[string]
      for building in save.state.buildings:
        buildingTypes.add building.buildingType
        check building.animals.len == 0
      check buildingTypes.sorted == @["Farmhouse", "Greenhouse", "Pet Bowl",
                                       "Shipping Bin"]
      # House: only the bed, empty fridge, a fresh pet.
      check save.state.furniture.len == 1
      check save.state.furniture[0].name == "Bed"
      check save.state.fridge.len == 0
      check save.state.farmer.children.len == 0
      check save.state.farmer.pet.isSome
      check save.state.farmer.pet.get.petType == "Cat"
      check save.state.farmer.pet.get.friendship == 0
      # No inherited equipment.
      check save.state.farmer.equipment.hat.isNone
      check save.state.farmer.equipment.boots.isNone
      check save.state.farmer.equipment.shirt.isNone
      check save.state.farmer.equipment.pants.isNone
      check save.state.farmer.equipment.leftRing.isNone
      check save.state.farmer.equipment.rightRing.isNone

  test "an existing save still round-trips byte-for-byte":
    if not fileExists(SeedPath):
      skip()
    else:
      let source = readFile(SeedPath)
      check loadSaveXml(source).toXml() == source

  test "authoring the same choices twice is stable":
    if not fileExists(SeedPath):
      skip()
    else:
      let once = applyNewGameProfile(readFile(SeedPath), newProfile())
      check applyNewGameProfile(once, newProfile()) == once

  test "different farm/pet choices land in the document":
    if not fileExists(SeedPath):
      skip()
    else:
      var profile = newProfile()
      profile.farmType = ord(farmBeach)
      profile.petType = "Dog"
      profile.petBreed = 2
      let save = loadSaveXml(applyNewGameProfile(readFile(SeedPath), profile))
      check save.root.childNamed("whichFarm").nodeText == "6"
      check save.state.farmer.pet.get.petType == "Dog"

suite "wave11 save slot robustness":
  let root = getTempDir() / "sdv-wave11-save-store"
  setup:
    if dirExists(root):
      os.removeDir(root)
    createDir(root)
  teardown:
    if dirExists(root):
      os.removeDir(root)

  test "a valid plain save is discovered with its version":
    check ensureSlotDir(root, 1)
    check writeTextFile(slotSavePath(root, 1),
      "<?xml version=\"1.0\"?><SaveGame><player><name>Ana</name></player>" &
      "<gameVersion>1.6.15</gameVersion></SaveGame>")
    let probe = probeSaveFile(slotSavePath(root, 1))
    check probe.exists
    check probe.readable
    check not probe.compressed
    check probe.validHeader
    check probe.version == "1.6.15"
    check listSaveSlots(root) == @[1]

  test "a future version is detected from the XML without info.txt":
    check ensureSlotDir(root, 2)
    check writeTextFile(slotSavePath(root, 2),
      "<?xml version=\"1.0\"?><SaveGame><player><name>Ana</name></player>" &
      "<gameVersion>1.7.1</gameVersion></SaveGame>")
    let probe = probeSaveFile(slotSavePath(root, 2))
    check probe.version == "1.7.1"
    check isNewerVersion(probe.version, PortGameVersion)

  test "info.txt wins when it has a version":
    check ensureSlotDir(root, 3)
    check writeTextFile(slotSavePath(root, 3), "<?xml version=\"1.0\"?><SaveGame/>")
    check writeSlotMeta(root, 3, SaveSlotMeta(slot: 3, gameVersion: "1.5.6"))
    check readSlotMeta(root, 3).gameVersion == "1.5.6"

  test "a binary or empty save is flagged invalid":
    check ensureSlotDir(root, 4)
    check writeTextFile(slotSavePath(root, 4), "\x00\x01\x02not a save")
    let binary = probeSaveFile(slotSavePath(root, 4))
    check binary.exists
    check binary.readable
    check not binary.validHeader
    check ensureSlotDir(root, 5)
    check writeTextFile(slotSavePath(root, 5), "")
    let empty = probeSaveFile(slotSavePath(root, 5))
    check empty.exists
    check not empty.readable
    check not empty.validHeader

  test "a zlib-framed save is accepted by the probe":
    check ensureSlotDir(root, 6)
    check writeTextFile(slotSavePath(root, 6), hexToBytes(CompressedSaveHex))
    let probe = probeSaveFile(slotSavePath(root, 6))
    check probe.readable
    check probe.compressed
    check probe.validHeader

  test "deleting a slot also removes the _old backup":
    check ensureSlotDir(root, 7)
    check writeTextFile(slotSavePath(root, 7), "<SaveGame/>")
    check writeTextFile(slotSavePath(root, 7) & "_old", "<SaveGame/>")
    check deleteSaveSlot(root, 7)
    check not pathExists(slotSavePath(root, 7) & "_old")
    check not pathExists(slotDir(root, 7))

suite "wave11 save backup":
  let root = getTempDir() / "sdv-wave11-backup"
  setup:
    if dirExists(root):
      os.removeDir(root)
    createDir(root)
  teardown:
    if dirExists(root):
      os.removeDir(root)

  test "writeWithBackup keeps the previous document as _old":
    let path = root / "save.xml"
    check writeWithBackup(path, "first")
    check readTextFile(path) == "first"
    check writeWithBackup(path, "second")
    check readTextFile(path) == "second"
    check readTextFile(path & "_old") == "first"
    check writeWithBackup(path, "third")
    check readTextFile(path & "_old") == "second"
