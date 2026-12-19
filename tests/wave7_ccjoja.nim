## Wave 7 lane CC/JOJA: the Community Center bundle data, the Junimo note
## areas, the Vault money bundles and the Joja route.
##
## The inline rows are copied from the real Data/Bundles dump
## (build/ps3/run/assets/data/bundles.json) so the checks run without game
## assets; the last test re-reads the staged file when it is present.

import std/[algorithm, json, os, tables, unittest]
import stardew_ps3/content/cc_data
import stardew_ps3/sim/[community_center, items, progression]
import stardew_ps3/ui/quest_log

const stagedBundles = "build/ps3/run/assets/data/bundles.json"

proc realRows(): Table[string, string] =
  ## A subset of the real dump, including a money bundle and the Joja Mart one.
  {
    "Pantry/0": "Spring Crops/O 465 20/24 1 0 188 1 0 190 1 0 192 1 0/0///Spring Crops",
    "Pantry/1": "Summer Crops/O 621 1/256 1 0 260 1 0 258 1 0 254 1 0/3///Summer Crops",
    "Fish Tank/6": "River Fish/O DeluxeBait 30/145 1 0 143 1 0 706 1 0 699 1 0/6///River Fish",
    "Crafts Room/13": "Spring Foraging/O 495 30/16 1 0 18 1 0 20 1 0 22 1 0/0///Spring Foraging",
    "Vault/23": "2,500g/O 220 3/-1 2500 2500/4///2,500g",
    "Vault/24": "5,000g/O 369 30/-1 5000 5000/2///5,000g",
    "Vault/25": "10,000g/BO 9 1/-1 10000 10000/3///10,000g",
    "Vault/26": "25,000g/BO 21 1/-1 25000 25000/1///25,000g",
    "Abandoned Joja Mart/36": "The Missing//348 1 1 807 1 0 74 1 0 454 5 2 795 1 2 445 1 0/1/5//The Missing"
  }.toTable

suite "bundle data":
  test "real rows keep the seven-field layout":
    let definitions = parseBundles(realRows())
    check definitions.len == 9
    let pantry = definitions[0]
    check pantry.area == 0
    check pantry.name == "Spring Crops"
    check pantry.reward == "O 465 20"
    check pantry.ingredients.len == 4
    check pantry.ingredients[0].itemId == "24"
    check pantry.ingredients[3].itemId == "192"
    check pantry.displayName == "Spring Crops"
    check definitions[6].area == 2
    check definitions[36].area == 6

  test "unparsable index is dropped":
    let definitions = parseBundles({"Pantry/x": "Bad/0/24 1 0/0///Bad"}.toTable)
    check definitions.len == 0

  test "JSON loader accepts the dumper's object shape":
    let rows = parseBundleData(parseJson(
      """{"Pantry/0":"Spring Crops/O 465 20/24 1 0/0///Spring Crops"}"""))
    check rows.len == 1
    check parseBundles(rows)[0].ingredients[0].itemId == "24"

  test "missing files leave the Community Center without definitions":
    let rows = loadBundleData("/nonexistent/bundles.json")
    check rows.len == 0

suite "vault money bundles":
  test "money rows are detected and priced from the last ingredient":
    let definitions = parseBundles(realRows())
    check definitions[23].isMoneyBundle
    check definitions[23].bundlePrice == 2500
    check definitions[26].bundlePrice == 25000
    check not definitions[0].isMoneyBundle
    check definitions[0].bundlePrice == 0

  test "a held item never satisfies a money row":
    let definitions = parseBundles(realRows())
    var gold = initItemStack("Object", "-1", 1)
    gold.category = -1
    check not definitions[23].canAccept(0, gold, false)

  test "purchase charges the price, completes the bundle and the area":
    var definitions = parseBundles(realRows())
    var state = initCommunityCenter()
    var money = 100000'i64
    var outcome = purchaseBundle(state, definitions, 23, money)
    check outcome.accepted
    check outcome.price == 2500
    check money == 97500
    check state.bundleComplete(23)
    check not outcome.areaCompleted     # three Vault bundles still missing
    for index in [24, 25, 26]:
      outcome = purchaseBundle(state, definitions, index, money)
      check outcome.accepted
    check money == 100000 - 42500
    check outcome.areaCompleted
    check outcome.areaRewardMail == "ccVault"
    check state.areasComplete[4]
    check state.stars == 1
    check state.bundleRewards[26]

  test "purchase refuses without money or when already complete":
    let definitions = parseBundles(realRows())
    var state = initCommunityCenter()
    var money = 100'i64
    let poor = purchaseBundle(state, definitions, 23, money)
    check not poor.accepted
    check poor.noMoney
    check money == 100
    money = 100000
    discard purchaseBundle(state, definitions, 23, money)
    let again = purchaseBundle(state, definitions, 23, money)
    check not again.accepted
    check not again.noMoney

  test "the abandoned Joja Mart bundle never indexes past areasComplete":
    var state = initCommunityCenter()
    var definitions = initTable[int, BundleDef]()
    definitions[36] = parseBundle("Abandoned Joja Mart/36",
                                  "The Missing//348 1 0 348 1 0/1/5//The Missing")
    var seeds = initItemStack("Object", "348", 2)
    var outcome = deposit(state, definitions, 36, seeds)
    check outcome.accepted
    check not outcome.bundleCompleted
    outcome = deposit(state, definitions, 36, seeds)
    check outcome.accepted
    check outcome.bundleCompleted
    check not outcome.areaCompleted
    for complete in state.areasComplete:
      check not complete

suite "areas and Junimo notes":
  test "note positions and area bounds follow the decompilation":
    check notePosition(0) == (14, 5)
    check notePosition(5) == (46, 11)
    check notePosition(6) == (0, 0)
    check areaBounds(0) == (0, 0, 22, 11)
    check areaBounds(3) == (52, 9, 16, 12)
    check areaFromTile(14, 5) == 0
    check areaFromTile(46, 14) == 5
    check areaFromTile(70, 30) == -1

  test "notes unlock by completed bundle count":
    let definitions = parseBundles(realRows())
    var state = initCommunityCenter()
    state.initBundleState(definitions)
    # Crafts Room (area 1) always shows its note while a bundle is missing.
    check state.shouldNoteAppearInArea(definitions, 1)
    # Pantry needs at least one complete bundle elsewhere.
    check not state.shouldNoteAppearInArea(definitions, 0)
    state.bundles[0] = @[true, true, true, true]
    check state.completeBundles == 1
    check state.shouldNoteAppearInArea(definitions, 0)
    check not state.shouldNoteAppearInArea(definitions, 4)  # needs > 3
    # A fully complete area has no note left.
    state.bundles[6] = @[true, true, true, true]
    check not state.shouldNoteAppearInArea(definitions, 2)

  test "area rewards queue the flag and the Bulletin thank-you":
    var mail = MailState()
    check grantAreaCompleteReward(mail, 0) == @["ccPantry"]
    check mail.forTomorrow == @["ccPantry%&NL&%"]
    check grantAreaCompleteReward(mail, 0).len == 0   # already queued
    check grantAreaCompleteReward(mail, 5) ==
      @["ccBulletin", "ccBulletinThankYou"]
    discard mail.receiveMailForTomorrow()
    check mail.hasOrWillReceiveMail("ccPantry")

  test "bundle rewards are handed over once":
    let definitions = parseBundles(realRows())
    var state = initCommunityCenter()
    state.bundleRewards[0] = true
    check collectBundleReward(state, definitions, 0) == "O 465 20"
    check not state.bundleRewards[0]
    check collectBundleReward(state, definitions, 0) == ""

  test "map variant follows Joja membership then completion":
    var state = initCommunityCenter()
    var mail = MailState()
    check communityCenterMap(state, mail) == ccmRuins
    for i in 0 ..< CommunityAreaCount:
      state.areasComplete[i] = true
    check state.areAllAreasComplete
    check communityCenterMap(state, mail) == ccmRefurbished
    mail.received.add "JojaMember"
    check communityCenterMap(state, mail) == ccmJoja

suite "Joja route":
  test "membership is paid once and is idempotent":
    var state = initCommunityCenter()
    var mail = MailState()
    var money = 9000'i64
    let first = signUpForJoja(state, mail, money)
    check first.ok
    check money == 4000
    let second = signUpForJoja(state, mail, money)
    check second.alreadyOwned
    check money == 4000
    discard mail.receiveMailForTomorrow()
    check jojaMember(mail)
    check mail.hasOrWillReceiveMail("JojaMember")

  test "CD purchase without membership is refused":
    var state = initCommunityCenter()
    var mail = MailState()
    var money = 100000'i64
    let purchase = buyJojaCd(state, mail, money, 2)
    check not purchase.ok
    check purchase.noMoney
    check money == 100000

suite "quest log area filter":
  test "opening from a note filters rows and paging clears it":
    var state: QuestLogState
    state.openQuestLog(qlpCommunity, 3)
    check state.open
    check state.page == qlpCommunity
    check state.areaFilter == 3
    check state.handle(QuestLogInput(down: true), 0, 2, 0) == qlaChanged
    check state.cursor == 1
    check state.handle(QuestLogInput(nextPage: true), 0, 2, 0) == qlaChanged
    check state.page == qlpJoja
    check state.areaFilter == -1

  test "a filtered page with no rows swallows confirm":
    var state: QuestLogState
    state.openQuestLog(qlpCommunity, 6)
    check state.handle(QuestLogInput(confirm: true), 0, 0, 0) == qlaNone

suite "staged bundle data":
  test "the real dump parses with every area represented":
    if not fileExists(stagedBundles):
      echo "  [SKIP] staged bundle data: missing ", stagedBundles
    else:
      let definitions = loadBundles(stagedBundles)
      check definitions.len >= 30
      var areas: set[int8] = {}
      for definition in definitions.values:
        areas.incl int8(definition.area)
      # Pantry, Crafts Room, Fish Tank, Boiler Room, Vault, Bulletin, Joja Mart.
      for area in 0 .. 6:
        check int8(area) in areas
      # The Vault is the only money area and its prices are the four tiers.
      var vault: seq[int]
      for definition in definitions.values:
        if definition.area == 4:
          check definition.isMoneyBundle
          vault.add definition.bundlePrice
      vault.sort()
      check vault == @[2500, 5000, 10000, 25000]
