## Wave 5 lane QUESTS2: quest progress events, runtime quest persistence and
## the mailbox letter viewer. Inline fixtures only (no game assets).

import std/[strutils, tables, unittest]
import stardew_ps3/save_xml
import stardew_ps3/save_player
import stardew_ps3/sim/[progression, quests]
import stardew_ps3/ui/letter_view

const questFixture = """
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Quin</name><money>1000</money><mailReceived><string>welcome</string></mailReceived><items><Item xsi:nil="true" /></items><questLog><Quest xsi:type="Quest"><id>10</id><accepted>true</accepted><completed>false</completed><dailyQuest>false</dailyQuest><daysLeft>0</daysLeft><moneyReward>50</moneyReward><questType>9</questType><number>2</number><questTitle>Gather</questTitle><unknownQuestField attr="keep">preserved</unknownQuestField></Quest></questLog></player></SaveGame>
"""

const noQuestLogFixture = """
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Quin</name><money>1000</money><items><Item xsi:nil="true" /></items></player></SaveGame>
"""

proc definitions(): Table[string, string] =
  {
    "10": "ItemHarvest/Gather/Gather parsnips/Gather 5 parsnips/(O)24 5//50/(O)336/false",
    "11": "Monster/Slime Hunt/Kill slimes/Kill 3 slimes/Green_Slime 3//0//true",
    "12": "ItemDelivery/A Gift/Deliver to Lewis/Deliver a parsnip/Lewis (O)24 1//0//false",
    "20": "ItemHarvest/More/Another harvest/Bring 4 parsnips/(O)24 4//0//false"
  }.toTable

proc definitionTable(): Table[string, QuestDefinition] =
  result = initTable[string, QuestDefinition]()
  for id, value in definitions():
    result[id] = parseQuestDefinition(id, value)

suite "wave5 quest progress events":
  test "harvest events advance ItemHarvest and shipping never double-counts":
    var engine = initQuestEngine(definitionTable())
    var journal = @[QuestEntry(id: "10", accepted: true, number: 5)]
    discard engine.applyEvent(journal, QuestEvent(
      kind: qeItemReceived, itemId: "24", count: 2))
    check journal[0].number == 3
    # A shipping event is exposed for the host but no Data/Quests type
    # consumes it: the item was already counted when it entered the bag.
    discard engine.applyEvent(journal, QuestEvent(
      kind: qeItemShipped, itemId: "24", count: 2))
    check journal[0].number == 3

  test "gift delivery matches the target NPC and item":
    var engine = initQuestEngine(definitionTable())
    var journal = @[QuestEntry(id: "12", accepted: true, number: 1)]
    discard engine.applyEvent(journal, QuestEvent(
      kind: qeItemDelivered, itemId: "24", npcName: "Abigail"))
    check not journal[0].completed
    discard engine.applyEvent(journal, QuestEvent(
      kind: qeItemDelivered, itemId: "24", npcName: "Lewis"))
    check journal[0].completed

  test "monster kills advance the typed counter":
    var engine = initQuestEngine(definitionTable())
    var journal = @[QuestEntry(id: "11", accepted: true)]
    discard engine.applyEvent(journal, QuestEvent(
      kind: qeMonsterSlain, monsterName: "Green Slime", count: 3))
    check journal[0].numberKilled == 3
    check journal[0].completed

suite "runtime quest entries":
  test "accept fills the typed fields the save node needs":
    var engine = initQuestEngine(definitionTable())
    var journal: seq[QuestEntry]
    check engine.accept(journal, "20")
    check journal[0].xsiType == "ItemHarvestQuest"
    check journal[0].itemId == "(O)24"
    check journal[0].number == 4
    check journal[0].objective == "Bring 4 parsnips"
    check journal[0].showNew

suite "letter viewer":
  test "mailbox delivery resolves the real Data/Mail body":
    var mail = MailState(forTomorrow: @["Robin", "ccVault%&NL&%"])
    discard mail.receiveMailForTomorrow()
    check mail.mailbox == @["Robin"]
    check mail.received == @["ccVault"]
    let texts = {"Robin": "Hi @^Gift"}.toTable
    let letter = readMailbox(mail, texts)
    check letter.consumed
    check letter.id == "Robin"
    check letter.text == "Hi @^Gift"
    check mail.received == @["ccVault", "Robin"]
    check mail.mailbox.len == 0
    check not readMailbox(mail, texts).consumed

  test "mail tokens are resolved and commands stripped":
    check normalizeLetter("Hi @,^Take this.%item id (O)388 50%%[#]Gift",
                          "Lin") == "Hi Lin,\nTake this."
    check normalizeLetter("[letterbg 2]Hello^[textcolor red]world", "") ==
      "Hello\nworld"
    check normalizeLetter("Santa: %secretsanta", "") == "Santa: ???"

  test "long letters paginate and the page cursor saturates":
    var state: LetterViewState
    var body = ""
    for i in 0 ..< 40:
      body.add "line " & $i & "^"
    state.openLetter("winter_5", body, "Lin")
    check state.pageCount() > 1
    check state.page == 0
    check state.handleLetter(LetterViewInput(up: true)) == lvaNone
    check state.handleLetter(LetterViewInput(confirm: true)) == lvaChanged
    check state.page == 1
    for _ in 0 ..< 20:
      discard state.handleLetter(LetterViewInput(right: true))
    check state.page == state.pageCount() - 1
    check state.handleLetter(LetterViewInput(back: true)) == lvaClose
    check not state.open

suite "runtime quest save sync":
  test "a new quest node is appended without touching unknown DOM":
    let save = loadSaveXml(questFixture)
    var engine = initQuestEngine(definitionTable())
    check engine.accept(save.state.farmer.questLog, "20")
    let written = save.toXml()
    check "<Quest xsi:type=\"ItemHarvestQuest\">" in written
    check "<itemIndex>(O)24</itemIndex>" in written
    check "<number>4</number>" in written
    check "<unknownQuestField attr=\"keep\">preserved</unknownQuestField>" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.questLog.len == 2
    check reloaded.state.farmer.questLog[1].id == "20"
    check reloaded.state.farmer.questLog[1].number == 4
    # A second write in the same session still syncs the runtime entry (it has
    # no baseline in initialState, so the fields are written unconditionally).
    discard engine.applyEvent(save.state.farmer.questLog, QuestEvent(
      kind: qeItemReceived, itemId: "24", count: 1))
    check "<number>3</number>" in save.toXml()

  test "a player without questLog gets one on first accept":
    let save = loadSaveXml(noQuestLogFixture)
    var engine = initQuestEngine(definitionTable())
    check engine.accept(save.state.farmer.questLog, "20")
    let written = save.toXml()
    check "<questLog>" in written
    check "ItemHarvestQuest" in written
    let reloaded = loadSaveXml(written)
    check reloaded.state.farmer.questLog.len == 1
    check reloaded.state.farmer.questLog[0].id == "20"

  test "progress updates the retained node and keeps round-trip bytes":
    let save = loadSaveXml(questFixture)
    check save.toXml() == questFixture
    var engine = initQuestEngine(definitionTable())
    discard engine.applyEvent(save.state.farmer.questLog, QuestEvent(
      kind: qeItemReceived, itemId: "24", count: 1))
    let written = save.toXml()
    check "<number>4</number>" in written
    check "<unknownQuestField attr=\"keep\">preserved</unknownQuestField>" in written
