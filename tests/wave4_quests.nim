## Wave 4 lane QUESTS: quest engine, Community Center bundles/Joja and the
## typed save mapping. Uses inline fixtures only (no game assets).

import std/[json, strutils, tables, unittest]
import stardew_ps3/save_xml
import stardew_ps3/content/[cc_data, quests_data]
import stardew_ps3/sim/[community_center, items, progression, quests]
import stardew_ps3/ui/quest_log

const communityCenterFixture = """
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Quin</name><money>200000</money><mailReceived><string>welcome</string></mailReceived><items><Item xsi:nil="true" /></items><questLog><Quest xsi:type="Quest"><id>10</id><accepted>true</accepted><completed>false</completed><dailyQuest>false</dailyQuest><daysLeft>0</daysLeft><moneyReward>50</moneyReward><questType>9</questType><number>2</number><questTitle>Gather</questTitle><unknownQuestField attr="keep">preserved</unknownQuestField></Quest></questLog></player><locations><GameLocation xsi:type="CommunityCenter"><name>CommunityCenter</name><warehouse>false</warehouse><bundles><item><key><int>0</int></key><value><ArrayOfBoolean><boolean>false</boolean><boolean>false</boolean></ArrayOfBoolean></value></item></bundles><bundleRewards><item><key><int>0</int></key><value><boolean>false</boolean></value></item></bundleRewards><areasComplete><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean><boolean>false</boolean></areasComplete><numberOfStarsOnPlaque>0</numberOfStarsOnPlaque><unknownCcField keep="yes">preserved</unknownCcField></GameLocation></locations></SaveGame>
"""

const bundleRows = {
  "Pantry/0": "Spring Crops/0/24 1 0 188 1 0/0/2/0/Spring Crops",
  "Pantry/1": "Summer Crops/0/256 1 1/0/1/0/Summer Crops",
  "Fish Tank/2": "River Fish/0/145 1 0/0/1/0/River Fish"
}.toTable

proc questRows(): Table[string, string] =
  {
    "10": "ItemHarvest/Gather/Gather parsnips/Gather 5 parsnips/(O)24 5//50/(O)336/false",
    "11": "Monster/Slime Hunt/Kill slimes/Kill 3 slimes/Green_Slime 3//0//true",
    "12": "Social/Say Hello/Greet people/Greet everyone//13//0//false",
    "13": "ItemDelivery/A Gift/Deliver to Lewis/Deliver a parsnip/Lewis (O)24 1//0//false",
    "14": "Fishing/Catch/Catch a sunfish/Catch a sunfish/(O)145 2//0//false"
  }.toTable

proc definitionTable(): Table[string, QuestDefinition] =
  result = initTable[string, QuestDefinition]()
  for id, value in questRows():
    result[id] = parseQuestDefinition(id, value)

suite "quest definitions and objectives":
  test "every supported type parses field 4":
    let definitions = definitionTable()
    let harvest = parseObjective(definitions["10"])
    check harvest.kind == qoItemHarvest
    check harvest.itemId == "(O)24"
    check harvest.required == 5
    let monster = parseObjective(definitions["11"])
    check monster.kind == qoMonster
    check monster.monsterName == "Green Slime"
    check monster.required == 3
    let delivery = parseObjective(definitions["13"])
    check delivery.kind == qoItemDelivery
    check delivery.npcName == "Lewis"
    check delivery.required == 1
    let fishing = parseObjective(definitions["14"])
    check fishing.kind == qoFishing
    check fishing.itemId == "(O)145"
    check fishing.required == 2
    check questTypeId(qoItemHarvest) == 9
    check questTypeId(qoFishing) == 7

  test "item ids compare unqualified and by negative category":
    check itemIdMatches("(O)24", "24", 0)
    check itemIdMatches("24", "24", 0)
    check itemIdMatches("-5", "107", -5)
    check not itemIdMatches("-5", "107", -4)
    check not itemIdMatches("(O)24", "25", 0)

suite "quest engine":
  test "item harvest progresses, completes and pays the reward":
    var engine = initQuestEngine(definitionTable())
    var journal = @[QuestEntry(id: "10", accepted: true)]
    var updates = engine.applyEvent(journal, QuestEvent(
      kind: qeItemReceived, itemId: "24", count: 2))
    check updates.len == 1
    check journal[0].number == 3
    check not journal[0].completed
    updates = engine.applyEvent(journal, QuestEvent(
      kind: qeItemReceived, itemId: "24", count: 3))
    check updates.len == 1
    check updates[0].completed
    check journal[0].number == 0
    check journal[0].completed
    let reward = engine.claimReward(journal, "10")
    check reward.money == 50
    check reward.items == @["(O)336"]
    # A quest with a reward stays in the journal until the item is grabbed.
    check journal.len == 1

  test "monster kills and social greetings advance their counters":
    var engine = initQuestEngine(definitionTable())
    var journal = @[QuestEntry(id: "11", accepted: true),
                    QuestEntry(id: "12", accepted: true)]
    discard engine.applyEvent(journal, QuestEvent(
      kind: qeMonsterSlain, monsterName: "green slime", count: 2))
    check journal[0].numberKilled == 2
    check not journal[0].completed
    discard engine.applyEvent(journal, QuestEvent(
      kind: qeNpcSpoke, npcName: "Lewis"))
    discard engine.applyEvent(journal, QuestEvent(
      kind: qeNpcSpoke, npcName: "Lewis"))
    check journal[1].number == 1
    check not journal[1].completed

  test "accept appends a runtime entry from the definitions":
    var engine = initQuestEngine(definitionTable())
    var journal: seq[QuestEntry]
    check engine.accept(journal, "13")
    check journal.len == 1
    check journal[0].accepted
    check journal[0].questType == 3
    check not engine.accept(journal, "13")
    check not engine.accept(journal, "missing")

suite "community center bundles":
  test "Data/Bundles rows parse into ingredients":
    let definitions = parseBundles(bundleRows)
    check definitions.len == 3
    let pantry = definitions[0]
    check pantry.area == 0
    check pantry.ingredients.len == 2
    check pantry.ingredients[0].itemId == "24"
    check pantry.ingredients[1].stack == 1
    check pantry.displayName == "Spring Crops"

  test "deposit validates quality and stack, consumes, completes the area":
    var state = initCommunityCenter()
    var definitions = initTable[int, BundleDef]()
    definitions[0] = parseBundle("Pantry/0", "Spring Crops/0/24 1 0/0/1/0/Spring")
    definitions[1] = parseBundle("Pantry/1", "Summer Crops/0/256 1 1/0/1/0/Summer")
    var parsnip = initItemStack("Object", "24", 1, quality = 0)
    var outcome = deposit(state, definitions, 0, parsnip)
    check outcome.accepted
    check outcome.consumed == 1
    check parsnip.stack == 0
    check outcome.bundleCompleted
    check not outcome.areaCompleted
    # Quality is a minimum: a quality-1 ingredient refuses a normal item
    # (Bundle.cs:221-249).
    var melon = initItemStack("Object", "256", 1, quality = 0)
    outcome = deposit(state, definitions, 1, melon)
    check not outcome.accepted
    var gold = initItemStack("Object", "256", 1, quality = 1)
    outcome = deposit(state, definitions, 1, gold)
    check outcome.accepted
    check outcome.bundleCompleted
    check outcome.areaCompleted
    check outcome.areaRewardMail == "ccPantry"
    check state.areasComplete[0]
    check state.stars == 1
    check state.bundleRewards[0]

  test "a category ingredient accepts any matching item":
    var state = initCommunityCenter()
    var definitions = initTable[int, BundleDef]()
    definitions[5] = parseBundle("Pantry/5", "Eggs/0/-5 1 0/0/1/0/Eggs")
    var egg = initItemStack("Object", "107", 1, quality = 0)
    egg.category = -5
    let outcome = deposit(state, definitions, 5, egg)
    check outcome.accepted
    check outcome.bundleCompleted

suite "joja route":
  test "membership costs 5000 and queues the no-letter mail":
    var state = initCommunityCenter()
    var mail = MailState()
    var money = 10000'i64
    let purchase = signUpForJoja(state, mail, money)
    check purchase.ok
    check money == 5000
    check purchase.removeQuestId == "26"
    check mail.forTomorrow == @["JojaMember%&NL&%"]
    check state.warehouse
    discard mail.receiveMailForTomorrow()
    check jojaMember(mail)

  test "CD buttons charge vanilla prices and queue both mail flags":
    var state = initCommunityCenter()
    var mail = MailState()
    var money = 200000'i64
    discard signUpForJoja(state, mail, money)
    let purchase = buyJojaCd(state, mail, money, 0)
    check purchase.ok
    check purchase.price == 40000
    check money == 155000
    check mail.forTomorrow == @["JojaMember%&NL&%", "jojaVault%&NL&%",
                                 "ccVault%&NL&%"]
    check buyJojaCd(state, mail, money, 0).alreadyOwned
    discard mail.receiveMailForTomorrow()
    check jojaCdOwned(mail, 0)
    check not hasCompletedCommunityCenter(mail)
    for flag in ["ccPantry", "ccCraftsRoom", "ccFishTank", "ccBoilerRoom",
                 "ccVault", "ccBulletin"]:
      if flag notin mail.received:
        mail.received.add flag
    check hasCompletedCommunityCenter(mail)

  test "without membership the CD refuses even with money":
    var state = initCommunityCenter()
    var mail = MailState()
    var money = 100000'i64
    let purchase = buyJojaCd(state, mail, money, 1)
    check not purchase.ok
    check purchase.noMoney
    check money == 100000

suite "content loaders":
  test "quests and bundles JSON parse without game assets":
    let questDefs = parseQuestDefinitions(parseJson("""{"10":"Basic/Hello/Desc/Objective////0//false"}"""))
    check questDefs.len == 1
    check questDefs["10"].questType == "Basic"
    let rows = parseBundleData(parseJson("""{"Pantry/0":"Spring Crops/0/24 1 0/0/1/0/Spring Crops"}"""))
    check rows.len == 1
    check parseBundles(rows)[0].ingredients[0].itemId == "24"

suite "typed save mapping":
  test "an untouched Community Center save round-trips byte-for-byte":
    let save = loadSaveXml(communityCenterFixture)
    check save.toXml() == communityCenterFixture

  test "bundles, rewards, areas, warehouse and stars load typed":
    let save = loadSaveXml(communityCenterFixture)
    let cc = save.state.communityCenter
    check cc.bundles[0] == @[false, false]
    check not cc.bundleRewards[0]
    check cc.stars == 0
    check not cc.warehouse
    check save.state.farmer.mail.received == @["welcome"]
    check save.state.farmer.questLog[0].number == 2

  test "mutating the typed state edits only its nodes":
    let save = loadSaveXml(communityCenterFixture)
    save.state.communityCenter.bundles[0] = @[true, true]
    save.state.communityCenter.bundleRewards[0] = true
    save.state.communityCenter.areasComplete[0] = true
    save.state.communityCenter.recomputeStars()
    save.state.communityCenter.warehouse = true
    save.state.farmer.questLog[0].number = 0
    let written = save.toXml()
    check "<warehouse>true</warehouse>" in written
    check "<numberOfStarsOnPlaque>1</numberOfStarsOnPlaque>" in written
    check "<boolean>true</boolean><boolean>true</boolean>" in written
    check "<number>0</number>" in written
    check "<unknownCcField keep=\"yes\">preserved</unknownCcField>" in written
    check "<unknownQuestField attr=\"keep\">preserved</unknownQuestField>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.communityCenter.bundles[0] == @[true, true]
    check reloaded.state.communityCenter.bundleRewards[0]
    check reloaded.state.communityCenter.areasComplete[0]
    check reloaded.state.communityCenter.stars == 1
    check reloaded.state.communityCenter.warehouse
    check reloaded.state.farmer.questLog[0].number == 0

suite "quest log panel":
  test "pages clamp and the cursor scrolls":
    var state: QuestLogState
    state.openQuestLog()
    var input = QuestLogInput(prevPage: true)
    check state.handle(input, 0, 0, 0) == qlaNone
    input = QuestLogInput(nextPage: true)
    check state.handle(input, 0, 0, 0) == qlaChanged
    check state.page == qlpCommunity
    for _ in 0 ..< 12:
      discard state.handle(QuestLogInput(down: true), 20, 20, 20)
    check state.cursor == 12
    check state.scroll == 5
    check state.handle(QuestLogInput(back: true), 20, 20, 20) == qlaClose
    check not state.open
