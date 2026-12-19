## Wave 8 museum: donation rules, reward table, save round-trip and panel.

import std/[sets, strutils, tables, unittest]

import stardew_ps3/[save_xml]
import stardew_ps3/content/[data, museum_data]
import stardew_ps3/sim/[achievements, museum]
import stardew_ps3/ui/museum_ui

suite "wave8 museum donation rules":
  test "artifacts and minerals are donatable, other objects are not":
    check isDonatable("96", "Arch", @["scroll_item"], false)
    check isDonatable("60", "Minerals", @["color_green"], false)
    check isDonatable("72", "Basic", @["museum_donatable"], false)
    check not isDonatable("72", "Basic", @["not_museum_donatable",
                                             "museum_donatable"], false)
    check not isDonatable("96", "Arch", @[], true)  # already donated

  test "grid bounds match LibraryMuseum.getMuseumDonationBounds":
    check inDonationBounds(MuseumGridX, MuseumGridY)
    check inDonationBounds(MuseumGridX + MuseumGridWidth - 1,
                           MuseumGridY + MuseumGridHeight - 1)
    check not inDonationBounds(MuseumGridX - 1, MuseumGridY)
    check not inDonationBounds(MuseumGridX,
                               MuseumGridY + MuseumGridHeight)

  test "donation places on the first free tile and refuses duplicates":
    var state = initMuseumState()
    let first = donate(state, "96", "Arch", @[])
    check first.accepted
    check (first.tileX, first.tileY) == (MuseumGridX, MuseumGridY)
    check state.hasDonated("96")
    let again = donate(state, "96", "Arch", @[])
    check not again.accepted
    let second = donate(state, "60", "Minerals", @[])
    check second.accepted
    check (second.tileX, second.tileY) == (MuseumGridX, MuseumGridY + 1)

  test "explicit tile placement and removal":
    var state = initMuseumState()
    check state.placePiece("96", 30, 8)
    check not state.placePiece("60", 30, 8)     # occupied
    check not state.placePiece("60", 0, 0)      # outside the grid
    check state.removePiece(30, 8) == "96"
    check state.pieces.len == 0

  test "cloneMuseum does not share the table":
    var state = initMuseumState()
    discard state.placePiece("96")
    let baseline = cloneMuseum(state)
    discard state.placePiece("60")
    check baseline.pieces.len == 1
    check state.pieces.len == 2

suite "wave8 museum rewards":
  test "reward item keys mirror Utility.getStandardDescriptionFromItem":
    check rewardItemKey("(O)326", 1) == "museumCollectedRewardO_326_1"
    check rewardItemKey("(F)1305", 1) == "museumCollectedRewardF_1305_1"
    check rewardItemKey("(BC)139", 1) == "museumCollectedRewardBO_139_1"
    check rewardItemKey("(O)474", 9) == "museumCollectedRewardO_474_9"

  test "the real Data/MuseumRewards table is complete":
    let defs = defaultMuseumRewards()
    check defs.len == 31
    var dwarfFound = false
    for def in defs:
      if def.id == "dwarf":
        dwarfFound = true
        check def.rewardItemId == "(O)326"
        check def.requirements.len == 4
    check dwarfFound

  test "five donations unlock only the five-piece reward":
    var state = initMuseumState()
    for id in ["96", "97", "98", "99", "100"]:
      discard state.placePiece(id)
    var tags = initTable[string, seq[string]]()
    tags["96"] = @["item_type_arch"]
    tags["97"] = @["item_type_arch"]
    tags["98"] = @["item_type_arch"]
    tags["99"] = @["item_type_arch"]
    tags["100"] = @["item_type_arch"]
    let pending = pendingRewards(defaultMuseumRewards(), state, tags, @[], 95)
    var ids: seq[string]
    for def in pending:
      ids.add def.id
    check "museum5" in ids
    check "arch15" notin ids
    check "mineral11" notin ids

  test "claimed rewards disappear from the pending list":
    var state = initMuseumState()
    for id in ["96", "97", "98", "99", "100"]:
      discard state.placePiece(id)
    var tags = initTable[string, seq[string]]()
    tags["96"] = @["item_type_arch"]
    tags["97"] = @["item_type_arch"]
    tags["98"] = @["item_type_arch"]
    tags["99"] = @["item_type_arch"]
    tags["100"] = @["item_type_arch"]
    let mail = @["museum5", "museumCollectedRewardO_474_9"]
    let pending = pendingRewards(defaultMuseumRewards(), state, tags, mail, 95)
    for def in pending:
      check def.id != "museum5"

  test "donation count feeds the archaeology achievements":
    let stats = AchievementStats(museumDonations: 40, museumTotal: 95)
    check requirementMet(28, stats)
    check not requirementMet(5, stats)
    let complete = AchievementStats(museumDonations: 95, museumTotal: 95)
    check requirementMet(5, complete)

  test "object table gives the vanilla artifact total":
    var objects = initTable[string, ObjectData]()
    objects["96"] = ObjectData(itemId: "96", kind: "Arch")
    objects["60"] = ObjectData(itemId: "60", kind: "Minerals")
    objects["24"] = ObjectData(itemId: "24", kind: "Basic")
    check museumTotalArtifacts(objects) == 2
    let tags = museumItemTags(objects)
    check "item_type_arch" in tags["96"]
    check "item_type_minerals" in tags["60"]

suite "wave8 museum save":
  const museumFixture = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><player><name>Gunther</name><money>500</money><mailReceived><string>someMail</string></mailReceived><stats><Values><item><key><string>daysPlayed</string></key><value><unsignedInt>3</unsignedInt></value></item><item><key><string>museumDonations</string></key><value><unsignedInt>1</unsignedInt></value></item></Values></stats></player><locations><GameLocation><name>ArchaeologyHouse</name><museumPieces><item><key><Vector2><X>26</X><Y>5</Y></Vector2></key><value><string>96</string></value></item></museumPieces><unknownMuseumField keep="yes">x</unknownMuseumField></GameLocation></locations><lostBooksFound>2</lostBooksFound><dayOfMonth>1</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""

  test "museum pieces and lost books load into typed state":
    let save = loadSaveXml(museumFixture)
    check save.state.museum.pieces.len == 1
    check save.state.museum.pieces.getOrDefault((26, 5)) == "96"
    check save.state.museum.lostBooksFound == 2

  test "an untouched save round-trips byte-for-byte":
    let save = loadSaveXml(museumFixture)
    check save.toXml() == museumFixture

  test "a new donation is written and unknown fields survive":
    let save = loadSaveXml(museumFixture)
    discard save.state.museum.placePiece("60", 27, 5)
    let written = save.toXml()
    check written.contains("<X>27</X><Y>5</Y></Vector2></key><value><string>60</string>")
    check written.contains("<X>26</X><Y>5</Y></Vector2></key><value><string>96</string>")
    check written.contains("unknownMuseumField")
    check written.contains("someMail")

  test "lost books and generic stats sync in place":
    let save = loadSaveXml(museumFixture)
    save.state.museum.lostBooksFound = 4
    save.state.farmer.playerStats["museumDonations"] = 3
    let written = save.toXml()
    check written.contains("<lostBooksFound>4</lostBooksFound>")
    check written.contains("<key><string>museumDonations</string></key><value><unsignedInt>3</unsignedInt>")

  test "a save without ArchaeologyHouse is not extended":
    const minimal = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame><player><name>Lin</name><money>10</money></player><dayOfMonth>1</dayOfMonth><season>spring</season><yearForSaveGame>1</yearForSaveGame></SaveGame>"""
    let save = loadSaveXml(minimal)
    discard save.state.museum.placePiece("96")
    check save.toXml() == minimal

suite "wave8 museum panel":
  test "pages clamp and cursor follows rows":
    var state: MuseumMenuState
    state.openMuseumMenu()
    check state.page == mpDonate
    check state.handle(MuseumMenuInput(nextPage: true), 10, 4, 95) ==
      mmaChanged
    check state.page == mpRewards
    check state.handle(MuseumMenuInput(prevPage: true), 10, 4, 95) ==
      mmaChanged
    check state.page == mpDonate
    discard state.handle(MuseumMenuInput(down: true), 10, 4, 95)
    check state.cursor == 1
    for _ in 0 ..< 20:
      discard state.handle(MuseumMenuInput(down: true), 10, 4, 95)
    check state.cursor == 9

  test "confirm maps to donate and claim, back closes":
    var state: MuseumMenuState
    state.openMuseumMenu(mpRewards)
    check state.handle(MuseumMenuInput(confirm: true), 0, 4, 95) == mmaClaim
    state.page = mpDonate
    check state.handle(MuseumMenuInput(confirm: true), 0, 4, 95) == mmaDonate
    check state.handle(MuseumMenuInput(back: true), 0, 4, 95) == mmaClose
    check not state.open
