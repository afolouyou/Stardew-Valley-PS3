## Wave 9 lane ISLAND2: parrot hint categories, mermaid/crystal/darts puzzles,
## gem-bird assignment and typed IslandFieldOffice save persistence.
##
## Host-only. Every rule cites the decompiled vanilla source.

import std/[sets, strutils, tables, unittest]

import stardew_ps3/content/island_data
import stardew_ps3/save_xml
import stardew_ps3/sim/[island, model, progression, rng]

proc mailWith(flags: varargs[string]): MailState =
  for flag in flags:
    result.received.add flag

suite "wave 9 parrot nut hints":
  test "a fresh island lists the always-visible categories":
    let s = initIslandState()
    let mail = MailState()
    let report = s.nutHintReport(mail)
    check report.total > 0
    var seen = initHashSet[NutHintCategory]()
    for hint in report.hints:
      seen.incl hint.category
    check nhVolcanoLava in seen
    check nhIslandFishing in seen
    check nhGoldenCoconut in seen
    # Bridge mail is required before the buried arch is mentioned.
    check nhBuriedArch notin seen

  test "perch mail gates add their categories":
    let s = initIslandState()
    var mail = MailState()
    mail.received.add "Island_UpgradeBridge"
    mail.received.add "Island_Turtle"
    mail.received.add "Island_UpgradeHouse"
    mail.received.add "Island_Resort"
    let report = s.nutHintReport(mail)
    var seen = initHashSet[NutHintCategory]()
    for hint in report.hints:
      seen.incl hint.category
    check nhBuriedArch in seen
    check nhTigerSlime in seen
    check nhMusselStone in seen
    check nhIslandFarming in seen
    check nhWestHidden in seen
    check nhSouthEastBuried in seen
    check nhStardropPool in seen

  test "limited drops shrink until the pool is empty":
    var s = initIslandState()
    let mail = MailState()
    let before = s.nutHintReport(mail)
    var fishingHint = -1
    for i, hint in before.hints:
      if hint.category == nhIslandFishing:
        fishingHint = i
        check hint.count == IslandFishingNutLimit
    check fishingHint >= 0
    for _ in 0 ..< IslandFishingNutLimit:
      discard s.requestLimitedNutDrops("IslandFishing", IslandFishingNutLimit, 1)
    let after = s.nutHintReport(mail)
    for hint in after.hints:
      check hint.category != nhIslandFishing

  test "collected nut keys remove their hints":
    var s = initIslandState()
    let mail = MailState()
    for key in HintNorthBuriedKeys:
      discard s.markCollectedNut(key)
    let report = s.nutHintReport(mail)
    for hint in report.hints:
      check hint.category != nhNorthBuried

  test "journal category needs a seen secret note":
    let s = initIslandState()
    let mail = MailState()
    var withoutNote = false
    var withNote = false
    for hint in s.nutHintReport(mail).hints:
      if hint.category == nhJournal: withoutNote = true
    for hint in s.nutHintReport(mail, seenJournalNote = true).hints:
      if hint.category == nhJournal: withNote = true
    check not withoutNote
    check withNote

  test "the daily pick is deterministic":
    let s = initIslandState()
    let hints = s.nutHintReport(MailState()).hints
    let a = pickNutHint(hints, 413783253'u64, 42)
    let b = pickNutHint(hints, 413783253'u64, 42)
    check a == b
    check a >= 0 and a < hints.len
    check pickNutHint(@[], 1'u64, 1) == -1

suite "wave 9 island puzzles":
  test "the mermaid song needs the four pitch deltas":
    var progress = initIslandProgress()
    var island = initIslandState()
    var puzzle = initMermaidPuzzle()
    check puzzle.songIndex == -1
    check puzzle.playMermaidNote(progress, island, 100) == 0
    check puzzle.playMermaidNote(progress, island, 1000) == 0  # +900
    check puzzle.playMermaidNote(progress, island, 800) == 0   # -200
    check puzzle.playMermaidNote(progress, island, 400) == 0   # -400
    check puzzle.playMermaidNote(progress, island, 600) == 5   # +200
    check progress.mermaidPuzzleFinished
    check island.goldenWalnutsFound == MermaidWalnutReward
    check island.hasCollectedNut("Mermaid")
    # Once finished the song pays nothing more.
    check puzzle.playMermaidNote(progress, island, 100) == 0

  test "a wrong mermaid note resets the song":
    var progress = initIslandProgress()
    var island = initIslandState()
    var puzzle = initMermaidPuzzle()
    discard puzzle.playMermaidNote(progress, island, 100)
    discard puzzle.playMermaidNote(progress, island, 1000)  # +900
    check puzzle.songIndex == 1
    discard puzzle.playMermaidNote(progress, island, 0)     # wrong
    check puzzle.songIndex == -1
    check not progress.mermaidPuzzleFinished
    check island.goldenWalnutsFound == 0

  test "the crystal sequence advances and pays three walnuts":
    var progress = initIslandProgress()
    var island = initIslandState()
    var rng = initCompatRandom(1)
    var puzzle = CrystalPuzzle()
    puzzle.crystalStart(rng)
    check puzzle.difficulty == 1
    check puzzle.sequence.len == 1
    # A wrong entry resets the entered index and counts a failure.
    let wrong = if puzzle.sequence[0] == 0: 2 else: 1
    check puzzle.crystalEnter(progress, island, rng, wrong) == crystalWrong
    check puzzle.timesFailed == 1
    var guard = 0
    while not puzzle.completed and guard < 100:
      inc guard
      let which = puzzle.sequence[puzzle.entered] + 1
      let r = puzzle.crystalEnter(progress, island, rng, which)
      check r in {crystalProgress, crystalRoundDone, crystalSolved}
    check puzzle.completed
    check progress.crystalPuzzleCompleted
    check island.goldenWalnutsFound == CrystalWalnutReward
    check island.hasCollectedNut("IslandWestCavePuzzle")

  test "eight failures lower the crystal difficulty cap":
    var p = CrystalPuzzle(timesFailed: CrystalFailuresToEase)
    check p.maxDifficulty() == CrystalEasyMaxDifficulty
    var q = CrystalPuzzle(timesFailed: 0)
    check q.maxDifficulty() == CrystalMaxDifficulty

  test "darts pay once per starting dart count":
    var s = initIslandState()
    check s.dartsPrizeAvailable(20)
    check s.winDarts(20).dropped
    check s.limitedNutDrops[DartsDropKey] == 1
    check not s.dartsPrizeAvailable(20)
    check not s.winDarts(20).dropped
    check s.dartsPrizeAvailable(15)
    check s.winDarts(15).dropped
    check s.dartsPrizeAvailable(10)
    check s.winDarts(10).dropped
    check s.limitedNutDrops[DartsDropKey] == DartsNutLimit
    check not s.winDarts(10).dropped

  test "gem birds are deterministic and distinct per location":
    const UniqueId = 413783253'u64
    var seen = initHashSet[GemBirdType]()
    for location in GemBirdLocations:
      let bird = gemBirdTypeForLocation(location, UniqueId)
      check bird == gemBirdTypeForLocation(location, UniqueId)
      check bird notin seen
      seen.incl bird
      check shrinePedestalItem(location, UniqueId) == GemBirdItemIndex[bird]
    check gemBirdItemIndex(gemEmerald) == "60"
    check gemBirdItemIndex(gemTopaz) == "68"
    # Unknown locations fall back to Aquamarine (IslandGemBird.cs:127-131).
    check gemBirdTypeForLocation("Farm", UniqueId) == gemAquamarine

const fieldOfficeFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items></player><locations><GameLocation xsi:type="IslandFieldOffice"><name>IslandFieldOffice</name><piecesDonated><boolean>true</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean></piecesDonated><centerSkeletonRestored>false</centerSkeletonRestored><snakeRestored>false</snakeRestored><batRestored>false</batRestored><frogRestored>false</frogRestored><plantsRestoredLeft>false</plantsRestoredLeft><plantsRestoredRight>false</plantsRestoredRight><hasFailedSurveyToday>false</hasFailedSurveyToday><unknownField keep="yes">preserved</unknownField></GameLocation></locations></SaveGame>"""

suite "wave 9 field office save":
  test "an untouched field office save round-trips byte-for-byte":
    let save = loadSaveXml(fieldOfficeFixture)
    check save.state.islandProgress.fossilPiecesDonated == toHashSet([0])
    check save.state.islandProgress.fieldOfficeRestored.len == 0
    check not save.state.islandProgress.plantsRestoredLeft
    check save.toXml() == fieldOfficeFixture

  test "typed changes rewrite only their own field office nodes":
    var save = loadSaveXml(fieldOfficeFixture)
    save.state.islandProgress.fossilPiecesDonated.incl 1
    save.state.islandProgress.fieldOfficeRestored.incl "snake"
    save.state.islandProgress.plantsRestoredLeft = true
    save.state.islandProgress.hasFailedSurveyToday = true
    let written = save.toXml()
    check "<snakeRestored>true</snakeRestored>" in written
    check "<plantsRestoredLeft>true</plantsRestoredLeft>" in written
    check "<hasFailedSurveyToday>true</hasFailedSurveyToday>" in written
    check "<unknownField keep=\"yes\">preserved</unknownField>" in written
    # The untouched booleans keep their bytes.
    check "<centerSkeletonRestored>false</centerSkeletonRestored>" in written
    let reloaded = loadSaveXml(written)
    check 1 in reloaded.state.islandProgress.fossilPiecesDonated
    check "snake" in reloaded.state.islandProgress.fieldOfficeRestored
    check reloaded.state.islandProgress.plantsRestoredLeft
    check reloaded.state.islandProgress.hasFailedSurveyToday

  test "a save without the location is never given a fabricated one":
    const plain = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items></player></SaveGame>"""
    var save = loadSaveXml(plain)
    check save.toXml() == plain
    save.state.islandProgress.plantsRestoredRight = true
    let written = save.toXml()
    check "IslandFieldOffice" notin written
    check written == plain
