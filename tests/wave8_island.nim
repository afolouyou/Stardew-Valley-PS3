## Wave 8 lane ISLAND: Ginger Island location registry, warps, music context,
## Golden Walnut state/save persistence and the MVP progression helpers.
##
## Host-only. Map-backed checks skip themselves when build/ps3/run/assets is
## not staged, like the other location suites.

import std/[options, os, sets, strutils, tables, unittest]

import stardew_ps3/content/[asset_check, island_data, locations_data, map, warps]
import stardew_ps3/host/locations
import stardew_ps3/save_xml
import stardew_ps3/sim/[calendar, collision, island, model, music_director,
                          progression]

const
  Assets = "build/ps3/run/assets"

  IslandRows = [
    locationIslandEast, locationIslandWest, locationIslandNorth,
    locationIslandSouthEast, locationIslandShrine,
    locationIslandFieldOffice, locationIslandCaptainRoom,
    locationIslandNorthCave1, locationIslandWestCave1,
    locationIslandSouthEastCave, locationIslandPirateCave,
    locationIslandResort, locationIslandSecret, locationIslandHouseBin,
    locationIslandHouseCave, locationIslandHouseRestored,
    locationIslandBridgeBroken, locationIslandBridgeRepaired,
    locationIslandTrader, locationIslandObelisk, locationIslandFarmCave
  ]

proc staged(kind: LocationKind): bool =
  fileExists(Assets & "/maps/" & locationDef(kind).mapFile)

suite "wave 8 island registry":
  test "every island map has a row and resolves by warp name":
    for kind in IslandRows:
      let def = locationDef(kind)
      check isIslandMapFile(def.mapFile)
      check def.debugStart
      check def.lazyLoad
      check locationForDebugName(def.debugKey) == some(kind)
    # Names that appear verbatim in map Warp properties.
    check locationForName("IslandEast") == some(locationIslandEast)
    check locationForName("IslandWest") == some(locationIslandWest)
    check locationForName("IslandNorth") == some(locationIslandNorth)
    check locationForName("IslandSouthEast") == some(locationIslandSouthEast)
    check locationForName("CaptainRoom") == some(locationIslandCaptainRoom)
    # Historical spellings kept by the older rows.
    check locationForName("IslandSouth") == some(locationIslandS)
    check locationForName("IslandHut") == some(locationIslandHut)

  test "every registered island map is staged":
    for kind in IslandRows:
      if not fileExists(Assets & "/maps/Farm.json"):
        echo "  [SKIP] island staging: missing ", Assets
        break
      check staged(kind)

  test "spawns are walkable with the port's own collision":
    if not fileExists(Assets & "/maps/Farm.json"):
      echo "  [SKIP] island spawns: missing ", Assets
    else:
      for kind in IslandRows:
        let def = locationDef(kind)
        let map = loadMap(Assets & "/maps/" & def.mapFile)
        check map.isRectPassable(farmerBox(def.spawnX, def.spawnY))

suite "wave 8 island warps":
  test "island maps only warp to registered island locations":
    if not fileExists(Assets & "/maps/Farm.json"):
      echo "  [SKIP] island warps: missing ", Assets
    else:
      let islandTargets = [
        "IslandSouth", "IslandEast", "IslandWest", "IslandNorth",
        "IslandHut", "IslandShrine", "IslandFieldOffice",
        "IslandNorthCave1", "IslandWestCave1", "IslandSouthEast",
        "IslandSouthEastCave", "CaptainRoom", "IslandFarmCave",
        "IslandFarmHouse"
      ]
      for kind in @IslandRows & @[locationIslandS, locationIslandHut,
                                  locationIslandFarmHouse]:
        let map = loadMap(Assets & "/maps/" & locationDef(kind).mapFile)
        for warp in warps.parseWarps(map):
          if warp.targetName in islandTargets:
            check locationForName(warp.targetName).isSome

  test "round trips land on passable tiles":
    if not fileExists(Assets & "/maps/Farm.json"):
      echo "  [SKIP] island round trips: missing ", Assets
    else:
      # Island_N -> IslandSouth and Island_S -> IslandNorth are the two
      # directions through the same beach/north passage.
      let north = loadMap(Assets & "/maps/Island_N.json")
      let south = loadMap(Assets & "/maps/Island_S.json")
      for warp in warps.parseWarps(north):
        if warp.targetName == "IslandSouth":
          check south.isRectPassable(farmerBox(warp.targetX * 64,
                                               warp.targetY * 64))
          break
      for warp in warps.parseWarps(south):
        if warp.targetName == "IslandNorth":
          check north.isRectPassable(farmerBox(warp.targetX * 64,
                                               warp.targetY * 64))
          break

suite "wave 8 island assets":
  test "every registry map and seasonal sheet is staged inside the slot policy":
    if not fileExists(Assets & "/maps/Farm.json"):
      echo "  [SKIP] island assets: missing ", Assets
    else:
      let report = checkStagedAssets(Assets)
      for problem in report.problems:
        echo "  ", formatProblem(problem)
      check report.problems.len == 0

suite "wave 8 island music context":
  test "island outdoor maps use the island place and 18:00 darkness":
    check placeIsland.isOutdoor
    let winterIsland = MusicInput(place: placeIsland, season: Winter,
                                  timeOfDay: 1700, inIslandContext: true)
    let winterValley = MusicInput(place: placeFarm, season: Winter,
                                  timeOfDay: 1700)
    # Winter starts getting dark at 15:00 in the valley, but the island
    # context keeps 18:00 (Game1.cs:4501-4513).
    check not isDarkOut(winterIsland)
    check isDarkOut(winterValley)

suite "wave 8 golden walnuts":
  test "collection caps at 130 and grows both counters":
    var s = initIslandState()
    check s.addWalnuts(120)
    check s.goldenWalnuts == 120 and s.goldenWalnutsFound == 120
    check s.addWalnuts(20)
    check s.goldenWalnuts == 130 and s.goldenWalnutsFound == 130
    check not s.addWalnuts(1)

  test "Qi door ignores one walnut and needs 100":
    var s = initIslandState()
    discard s.addWalnuts(100)
    check s.qiDoorFoundCount == 99
    check not s.qiDoorUnlocked
    discard s.addWalnuts(1)
    check s.qiDoorFoundCount == 100
    check s.qiDoorUnlocked

  test "limited nut drops stop at the pool limit":
    var s = initIslandState()
    for i in 0 ..< 5:
      check s.requestLimitedNutDrops("IslandFishing", 5, 1).dropped
    check not s.requestLimitedNutDrops("IslandFishing", 5, 1).dropped
    check s.limitedNutDrops["IslandFishing"] == 5
    # A reward larger than the remaining pool is clamped.
    var t = initIslandState()
    let drop = t.requestLimitedNutDrops("Birdie", 5, 5)
    check drop.amount == 5
    check t.limitedNutDrops["Birdie"] == 5

  test "collected nut tracker keeps one key per nut":
    var s = initIslandState()
    check s.markCollectedNut("Bush_CaptainRoom_2_4")
    check not s.markCollectedNut("Bush_CaptainRoom_2_4")
    check s.hasCollectedNut("Bush_CaptainRoom_2_4")

  test "buried nut spots come from the vanilla tables":
    check buriedNutAt("Island_N.json", 57, 79)
    check buriedNutAt("Island_W.json", 21, 81)
    check buriedNutAt("Island_Secret.json", 61, 21)
    check not buriedNutAt("Island_N.json", 0, 0)
    check buriedNutKey("Island_N.json", 57, 79) == "IslandNorth_57_79"

suite "wave 8 parrot perches":
  test "a perch costs walnuts and queues its mail flag":
    var s = initIslandState()
    var mail = MailState()
    discard s.addWalnuts(25)
    check s.buyPerch(mail, 0)              # Hut, 1
    check s.goldenWalnuts == 24
    check "Island_FirstParrot" in mail.forTomorrow
    check not s.buyPerch(mail, 0)          # already bought
    # Bridge (index 1) costs 10.
    check s.buyPerch(mail, 1)
    check s.goldenWalnuts == 14
    check s.perchPurchased(mail, 1)

  test "an unaffordable perch changes nothing":
    var s = initIslandState()
    var mail = MailState()
    discard s.addWalnuts(3)
    check not s.buyPerch(mail, 1)          # Bridge, 10
    check s.goldenWalnuts == 3
    check mail.forTomorrow.len == 0

  test "the golden parrot claims every missing walnut":
    var s = initIslandState()
    var mail = MailState()
    discard s.addWalnuts(120)
    check s.buyPerch(mail, 3)              # GoldenParrot
    check s.goldenWalnutsFound == 130
    check s.goldenWalnuts == 130
    check not s.buyPerch(mail, 3)

suite "wave 8 field office and shrines":
  test "fossil groups pay their vanilla rewards":
    var progress = initIslandProgress()
    var s = initIslandState()
    for i in 0 .. 5:
      discard donateFossilPiece(progress, s, i)
    check s.goldenWalnutsFound == 6
    check "skeleton" in progress.fieldOfficeRestored
    let snake = donateFossilPiece(progress, s, 8)
    check snake.walnuts == 0            # needs 6..8, 7 and 8 still missing
    discard donateFossilPiece(progress, s, 6)
    let snakeDone = donateFossilPiece(progress, s, 7)
    check snakeDone.walnuts == 3
    check snakeDone.itemId == "835"
    let bat = donateFossilPiece(progress, s, 9)
    check bat.walnuts == 1
    let frog = donateFossilPiece(progress, s, 10)
    check frog.walnuts == 1
    check s.goldenWalnutsFound == 11

  test "at 130 found the bat and frog give their fallback items":
    var progress = initIslandProgress()
    var s = initIslandState()
    discard s.addWalnuts(130)
    let bat = donateFossilPiece(progress, s, 9)
    check bat.walnuts == 0 and bat.itemId == "TentKit"
    let frog = donateFossilPiece(progress, s, 10)
    check frog.itemId == "926"

  test "surveys accept only the vanilla answers":
    var progress = initIslandProgress()
    check surveyQuestion(surveyPurpleFlower).correct == 22
    check surveyQuestion(surveyPurpleStarfish).correct == 18
    check not progress.answerSurvey(surveyPurpleFlower, 21)
    check progress.answerSurvey(surveyPurpleFlower, 22)
    check progress.surveyPurpleFlower
    check progress.answerSurvey(surveyPurpleStarfish, 18)
    check progress.surveyPurpleStarfish

  test "shrine and banana shrine pay once":
    var progress = initIslandProgress()
    var s = initIslandState()
    check solveShrine(progress, s, 3) == 0
    check solveShrine(progress, s, 4) == 5
    check solveShrine(progress, s, 4) == 0
    check completeBananaShrine(progress, s) == 3
    check completeBananaShrine(progress, s) == 0
    check s.goldenWalnutsFound == 8

  test "Birdie's pool is five walnuts":
    var s = initIslandState()
    let first = birdieWalnutReward(s)
    check first.dropped and first.amount == 5
    check not birdieWalnutReward(s).dropped

suite "wave 8 resort":
  test "the resort toggles on the next day only when restored":
    var progress = initIslandProgress()
    check not toggleResort(progress)
    progress.resortRestored = true
    check toggleResort(progress)
    applyResortDayChange(progress)
    check progress.resortOpenToday
    check not progress.resortToggleRequested

const islandFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items></player><goldenWalnuts>7</goldenWalnuts><goldenWalnutsFound>12</goldenWalnutsFound><collectedNutTracker><string>Bush_CaptainRoom_2_4</string></collectedNutTracker><limitedNutDrops><SaveablePair><key><string>IslandFishing</string></key><value><int>2</int></value></SaveablePair></limitedNutDrops><foundBuriedNuts><string>IslandNorth_57_79</string></foundBuriedNuts><unknownIslandField attr="keep">preserved</unknownIslandField></SaveGame>"""

suite "wave 8 island save":
  test "an untouched island save round-trips byte-for-byte":
    let save = loadSaveXml(islandFixture)
    check save.state.island.goldenWalnuts == 7
    check save.state.island.goldenWalnutsFound == 12
    check save.state.island.collectedNutTracker ==
      toHashSet(["Bush_CaptainRoom_2_4"])
    check save.state.island.limitedNutDrops["IslandFishing"] == 2
    check save.state.island.foundBuriedNuts ==
      toHashSet(["IslandNorth_57_79"])
    check save.toXml() == islandFixture

  test "typed changes rewrite only the island root fields":
    var save = loadSaveXml(islandFixture)
    discard save.state.island.addWalnuts(3)
    discard save.state.island.requestLimitedNutDrops("IslandFishing", 5, 1)
    discard save.state.island.markCollectedNut("IslandBatRestored")
    save.state.island.foundBuriedNuts.incl "IslandWest_21_81"
    let written = save.toXml()
    check "<goldenWalnuts>10</goldenWalnuts>" in written
    check "<goldenWalnutsFound>15</goldenWalnutsFound>" in written
    check "<string>IslandBatRestored</string>" in written
    check "<string>IslandWest_21_81</string>" in written
    check "<int>3</int>" in written
    check "<unknownIslandField attr=\"keep\">preserved</unknownIslandField>" in
      written
    let reloaded = loadSaveXml(written)
    check reloaded.state.island.goldenWalnuts == 10
    check reloaded.state.island.goldenWalnutsFound == 15
    check reloaded.state.island.limitedNutDrops["IslandFishing"] == 3
    check "IslandBatRestored" in reloaded.state.island.collectedNutTracker
    check "IslandWest_21_81" in reloaded.state.island.foundBuriedNuts

  test "a save without island nodes gains them only after a change":
    let plain = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><dayOfMonthForSaveGame>5</dayOfMonthForSaveGame><seasonForSaveGame>1</seasonForSaveGame><yearForSaveGame>1</yearForSaveGame><lastSleepLocation>FarmHouse</lastSleepLocation><items><Item xsi:nil="true" /><Item xsi:nil="true" /></items></player></SaveGame>"""
    var save = loadSaveXml(plain)
    check save.toXml() == plain
    discard save.state.island.addWalnuts(1)
    let written = save.toXml()
    check "<goldenWalnuts>1</goldenWalnuts>" in written
    check "<goldenWalnutsFound>1</goldenWalnutsFound>" in written
