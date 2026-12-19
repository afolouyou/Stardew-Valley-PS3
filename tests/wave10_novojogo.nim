## Wave 10 - New Game / Load Game lane.
##
## Pure pages (ui/new_game_ui, ui/load_game_ui), the slot layout
## (save_store) and the new-save authoring (save_xml.applyNewGameProfile).

import std/[os, sets, strutils, unittest]

import stardew_ps3/[fileio, save_store, save_xml]
import stardew_ps3/ui/[load_game_ui, new_game_ui]

suite "wave10 new game form":
  test "defaults are closed and empty":
    let state = initNewGame()
    check not state.open
    check state.mode == ngmForm
    check state.farmType == farmStandard
    check state.pet == petCat
    check state.difficulty == 0
    check state.difficultyLabel() == "Normal"
    check state.difficultyModifier() == 1.0
    check not state.canLeave()

  test "canLeave requires name, farm and favorite":
    var state = initNewGame()
    state.openNewGame()
    check state.open
    state.setTextField(ngrName, "Ana")
    check not state.canLeave()
    state.setTextField(ngrFarmName, "Sol")
    check not state.canLeave()
    state.setTextField(ngrFavorite, "Cafe")
    check state.canLeave()

  test "row navigation wraps across every row":
    var state = initNewGame()
    state.openNewGame()
    state.moveRow(-1)
    check state.currentRow() == ngrStart
    state.moveRow(1)
    check state.currentRow() == ngrName

  test "value rows cycle with left/right":
    var state = initNewGame()
    state.openNewGame()
    state.row = ord(ngrFarmType)
    state.adjustValue(1)
    check state.farmType == farmRiverland
    state.adjustValue(-1)
    check state.farmType == farmStandard
    state.adjustValue(-1)                 # wraps to the last farm type
    check state.farmType == farmBeach
    state.row = ord(ngrPet)
    state.adjustValue(1)
    check state.pet == petDog
    state.row = ord(ngrDifficulty)
    state.adjustValue(1)
    check state.difficultyLabel() == "Tough"
    check state.difficultyModifier() == 0.75
    state.adjustValue(3)                 # 0.75 -> 1.0 after wrapping
    check state.difficultyModifier() == 1.0

  test "keyboard types, shifts, deletes and closes":
    var state = initNewGame()
    state.openNewGame()
    state.row = ord(ngrName)
    check state.confirm() == ngActNone
    check state.mode == ngmKeyboard
    # "a" is key (0,0); Shift is the last row's first cell.
    state.pressKey()
    check state.name == "a"
    state.shift = true
    state.pressKey()
    check state.name == "aA"
    state.keyRow = 4
    state.keyCol = 1                      # Del
    state.pressKey()
    check state.name == "a"
    state.keyCol = 2                      # OK
    state.pressKey()
    check state.mode == ngmForm

  test "seed accepts only digits":
    var state = initNewGame()
    state.openNewGame()
    state.openKeyboard(ngrSeed)
    state.keyRow = 0
    state.keyCol = 0                      # "a" is rejected for a seed
    state.pressKey()
    check state.seedText.len == 0
    state.keyRow = 2
    state.keyCol = 6                      # "0"
    state.pressKey()
    state.keyCol = 7                      # "1"
    state.pressKey()
    check state.seedText == "01"
    check state.seedValue() == 1'u64

  test "start needs a valid form":
    var state = initNewGame()
    state.openNewGame()
    state.row = ord(ngrStart)
    check state.confirm() == ngActNone
    check state.notice.len > 0
    state.setTextField(ngrName, "Ana")
    state.setTextField(ngrFarmName, "Sol")
    state.setTextField(ngrFavorite, "Cafe")
    check state.confirm() == ngActStart

  test "cancel closes the keyboard first, then the page":
    var state = initNewGame()
    state.openNewGame()
    state.openKeyboard(ngrName)
    check state.cancel() == ngActNone
    check state.mode == ngmForm
    check state.cancel() == ngActBack
    check not state.open

suite "wave10 load game page":
  proc sample(slots: int): seq[SaveSlotInfo] =
    for i in 0 ..< slots:
      result.add SaveSlotInfo(slot: i + 1, path: "/tmp/s" & $(i + 1),
        farmerName: "F" & $(i + 1), farmName: "Farm" & $(i + 1),
        season: "spring", day: i + 1, year: 1, money: 100, valid: true)

  test "version compare mirrors the too-new gate":
    check isNewerVersion("1.7", "1.6.15")
    check isNewerVersion("1.6.16", "1.6.15")
    check not isNewerVersion("1.6.15", "1.6.15")
    check not isNewerVersion("1.6.9", "1.6.15")
    check not isNewerVersion("", "1.6.15")

  test "paging and wrapping":
    var state = initLoadMenu()
    state.openLoadMenu(sample(6))
    check state.pageCount() == 2
    check state.pageSlots().len == 4
    state.moveCursor(-1)
    check state.cursor == 5               # wraps to the last save
    check state.page == 1
    state.moveCursor(1)
    check state.cursor == 0

  test "activate refuses too-new and unreadable saves":
    var state = initLoadMenu()
    var slots = sample(2)
    slots[0].tooNew = true
    state.openLoadMenu(slots)
    check state.activate() == laNone
    check state.notice.len > 0
    state.moveCursor(1)
    check state.activate() == laPlay

  test "delete is a two-step yes/no":
    var state = initLoadMenu()
    state.openLoadMenu(sample(2))
    state.requestDelete()
    check state.confirmDelete
    check not state.confirmYes
    state.toggleConfirm()
    check state.confirmYes
    check state.activate() == laDelete
    check not state.confirmDelete
    state.removeSelected()
    check state.slots.len == 1

  test "circle cancels the prompt before the page":
    var state = initLoadMenu()
    state.openLoadMenu(sample(1))
    state.requestDelete()
    check state.cancel() == laNone
    check state.open
    check state.cancel() == laBack
    check not state.open

suite "wave10 save slots":
  let root = getTempDir() / "sdv-wave10-save-store"
  setup:
    if dirExists(root):
      os.removeDir(root)
    createDir(root)
  teardown:
    if dirExists(root):
      os.removeDir(root)

  test "meta round-trips through info.txt":
    check ensureSlotDir(root, 2)
    check writeSlotMeta(root, 2, SaveSlotMeta(slot: 2, farmerName: "Ana",
      farmName: "Sol", season: "fall", day: 12, year: 3, money: 12345,
      gameVersion: "1.6.15", uniqueId: 77))
    let meta = readSlotMeta(root, 2)
    check meta.farmerName == "Ana"
    check meta.farmName == "Sol"
    check meta.season == "fall"
    check meta.day == 12
    check meta.year == 3
    check meta.money == 12345
    check meta.gameVersion == "1.6.15"
    check meta.uniqueId == 77'u64
    check meta.summaryLine().startsWith("Ana")

  test "slots are discovered without a directory scan":
    check listSaveSlots(root).len == 0
    check ensureSlotDir(root, 1)
    check writeTextFile(slotSavePath(root, 1), "<SaveGame/>")
    check ensureSlotDir(root, 3)
    check writeTextFile(slotSavePath(root, 3), "<SaveGame/>")
    check listSaveSlots(root) == @[1, 3]
    check findFreeSlot(root) == 2

  test "legacy save.xml is migrated into slot1 by rename":
    let legacy = root / "save.xml"
    check writeTextFile(legacy, "<SaveGame><player/></SaveGame>")
    let slot = migrateLegacySave(root, legacy, SaveSlotMeta(farmerName: "Old"))
    check slot == 1
    check not pathExists(legacy)
    check pathExists(slotSavePath(root, 1))
    check readTextFile(slotSavePath(root, 1)).contains("<player/>")
    check readSlotMeta(root, 1).farmerName == "Old"

  test "migration is a no-op when a slot already exists":
    let legacy = root / "save.xml"
    check writeTextFile(legacy, "legacy")
    check ensureSlotDir(root, 1)
    check writeTextFile(slotSavePath(root, 1), "slot")
    check migrateLegacySave(root, legacy, SaveSlotMeta()) == 0
    check pathExists(legacy)
    check readTextFile(slotSavePath(root, 1)) == "slot"

  test "active slot marker round-trips":
    check readActiveSlot(root) == 0
    check writeActiveSlot(root, 3)
    check readActiveSlot(root) == 3
    check not writeActiveSlot(root, 0)

  test "delete removes the slot files and the folder":
    check ensureSlotDir(root, 4)
    check writeTextFile(slotSavePath(root, 4), "<SaveGame/>")
    check writeSlotMeta(root, 4, SaveSlotMeta(slot: 4, farmerName: "X"))
    check deleteSaveSlot(root, 4)
    check not pathExists(slotSavePath(root, 4))
    check not pathExists(slotDir(root, 4))

suite "wave10 new save authoring":
  test "profile resets the seed save to 1.6 starting rules":
    let seedPath = "assets/save_seed.xml"
    if not fileExists(seedPath):
      skip()
    else:
      let seedXml = readFile(seedPath)
      let profile = NewGameProfile(
        farmerName: "Ana", farmName: "Sol", favoriteThing: "Cafe",
        gender: "Female", farmType: 2, petType: "Cat", petBreed: 1,
        difficultyModifier: 0.75, seed: 4242, skin: 3, hair: 5,
        shirt: -1, pants: -1)
      let xml = applyNewGameProfile(seedXml, profile)
      check xml.len > 0
      let save = loadSaveXml(xml)
      check save.summary.farmerName == "Ana"
      check save.state.farmer.farmName == "Sol"
      check save.state.farmer.money == 500
      check save.summary.season == "spring"
      check save.summary.dayOfMonth == 1
      check save.summary.year == 1
      check save.state.daysPlayed == 0
      check save.state.farmer.farmingLevel == 0
      check save.state.farmer.fishingLevel == 0
      check 6 notin save.state.farmer.professions
      check save.summary.uniqueIDForThisGame == 4242
      check save.summary.currentLocation == "FarmHouse"
      # Authoring the same choices twice is stable (no growing DOM).
      check applyNewGameProfile(xml, profile) == xml
