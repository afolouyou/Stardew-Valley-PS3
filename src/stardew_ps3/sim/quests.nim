## Pure quest engine for the port.
##
## This module builds on sim/progression (the typed mail + quest-log model)
## and adds the pieces the journal needs: a typed objective per Data/Quests
## row, progress from gameplay events, completion and reward bookkeeping.
## It stays free of presentation, platform and save-XML dependencies; the
## save layer owns persistence and the host wires real gameplay to events.
##
## Vanilla anchors:
##   * Data/Quests is Dictionary<string,string> (DataLoader.cs:452-456) and
##     each row is split by '/' (Quest.GetRawQuestFields, Quest.cs:268-280).
##   * The per-type conditions live in field 4, space-split
##     (Quest.TryParseConditions, Quest.cs:781-791), and each type reads them
##     in Quest.getQuestFromId (Quest.cs:282-465).
##   * questComplete handles next quests, reward display and journal removal
##     (Quest.cs:580-642); money is claimed separately (Quest.cs:720-740).

import std/[strutils, tables]
import ./[items, progression]

proc rawField(raw: seq[string], index: int, default = ""): string =
  if index >= 0 and index < raw.len: raw[index] else: default

type
  QuestObjectiveKind* = enum
    ## One per Data/Quests type the port understands.
    qoNone
    qoBasic
    qoItemDelivery
    qoMonster
    qoSocial
    qoCrafting
    qoLocation
    qoBuilding
    qoItemHarvest
    qoFishing
    qoLostItem

  QuestObjective* = object
    ## Typed view of field 4 for one quest (Quest.cs:782-790).
    kind*: QuestObjectiveKind
    npcName*: string
    itemId*: string
    monsterName*: string
    locationName*: string
    buildingType*: string
    required*: int
    tileX*, tileY*: int

  QuestEventKind* = enum
    ## Gameplay signals a caller can feed into the engine.
    qeItemReceived     ## item added to the inventory (harvest, pick-up, fish)
    qeItemShipped      ## item put in the shipping bin (no Data/Quests type)
    qeFishCaught       ## a fish was caught (FishingQuest.cs:5-45)
    qeItemDelivered    ## item handed to the target NPC (ItemDeliveryQuest)
    qeMonsterSlain     ## monster killed (SlayMonsterQuest.cs)
    qeNpcSpoke         ## first conversation with an NPC today
    qeCrafted          ## crafted item (CraftingQuest.cs)
    qeVisitedLocation  ## entered a location (GoSomewhereQuest.cs)
    qeBuildingBuilt    ## a building of that type exists (HaveBuildingQuest.cs)

  QuestEvent* = object
    kind*: QuestEventKind
    itemId*: string        ## unqualified local id, e.g. "24"
    category*: int         ## ItemStack.category; matches negative data ids
    count*: int
    npcName*: string
    monsterName*: string
    locationName*: string
    buildingType*: string

  QuestProgress* = object
    ## Runtime counters for one accepted quest. Vanilla keeps these in the
    ## per-type Quest net fields (number/numberKilled/whoToGreet); the port
    ## mirrors them here and copies the shared ones into QuestEntry.
    current*: int
    done*: bool
    greeted*: seq[string]

  QuestUpdate* = object
    ## One quest that changed because of an event.
    questId*: string
    changed*: bool
    completed*: bool
    reward*: QuestReward

  QuestReward* = object
    ## What completing a quest hands back (Quest.cs:580-642, :720-740).
    money*: int
    items*: seq[string]   ## raw item ids from the reward description
    mail*: seq[string]
    nextQuests*: seq[string]

  QuestEngine* = object
    ## Definition table plus per-quest runtime progress. The quest journal
    ## itself stays in GameSave.farmer.questLog so the save layer keeps owning
    ## persistence.
    definitions*: Table[string, QuestDefinition]
    progress*: Table[string, QuestProgress]

proc objectiveKindForType*(questType: string): QuestObjectiveKind =
  ## Quest.getQuestFromId's switch (Quest.cs:282-465). "Fishing" is not a
  ## Data/Quests type in 1.6 (FishingQuest is generated at runtime,
  ## FishingQuest.cs:5-45), but the port accepts it so a custom row parses.
  case questType
  of "ItemDelivery": qoItemDelivery
  of "Monster": qoMonster
  of "Social": qoSocial
  of "Crafting": qoCrafting
  of "Location": qoLocation
  of "Building": qoBuilding
  of "ItemHarvest": qoItemHarvest
  of "Fishing": qoFishing
  of "LostItem", "SecretLostItem": qoLostItem
  of "Basic": qoBasic
  else: qoNone

proc questTypeId*(kind: QuestObjectiveKind): int =
  ## The numeric questType values assigned by Quest.getQuestFromId:
  ## Basic 1, Crafting 2, ItemDelivery 3, Monster 4, Social 5, Location 6,
  ## Fishing 7, ItemHarvest 9 (Quest.cs:282-465; FishingQuest.cs:30).
  case kind
  of qoBasic: 1
  of qoCrafting: 2
  of qoItemDelivery: 3
  of qoMonster: 4
  of qoSocial: 5
  of qoLocation: 6
  of qoFishing: 7
  of qoItemHarvest: 9
  else: 0

proc parseObjective*(definition: QuestDefinition): QuestObjective =
  ## Reads field 4 for every type (Quest.cs:282-465). Missing values keep
  ## defaults, exactly like ArgUtility's optional overloads.
  result.kind = objectiveKindForType(definition.questType)
  result.required = 1
  let conditions = rawField(definition.raw, 4)
  let parts = conditions.splitWhitespace()
  template part(index: int): string =
    (if index >= 0 and index < parts.len: parts[index] else: "")
  proc intPart(index, default: int): int =
    if index < 0 or index >= parts.len:
      return default
    try:
      parseInt(parts[index])
    except ValueError:
      default
  case result.kind
  of qoItemDelivery:
    result.npcName = part(0)
    result.itemId = part(1)
    result.required = intPart(2, 1)
  of qoMonster:
    result.monsterName = part(0).replace('_', ' ')
    result.required = intPart(1, 1)
    result.npcName = part(2)
  of qoItemHarvest:
    result.itemId = part(0)
    result.required = intPart(1, 1)
  of qoFishing:
    result.itemId = part(0)
    result.required = intPart(1, 1)
    result.npcName = part(2)
  of qoCrafting:
    result.itemId = part(0)
  of qoLocation:
    result.locationName = part(0)
  of qoBuilding:
    result.buildingType = part(0)
  of qoLostItem:
    result.npcName = part(0)
    result.itemId = part(1)
    result.locationName = part(2)
    result.tileX = intPart(3, 0)
    result.tileY = intPart(4, 0)
  of qoBasic, qoSocial, qoNone:
    # SocializeQuest derives its total from the world at runtime
    # (SocializeQuest.loadQuestInfo); 0 means "not known here".
    result.required = 0

proc initQuestEngine*(definitions: Table[string, QuestDefinition]): QuestEngine =
  result.definitions = definitions
  result.progress = initTable[string, QuestProgress]()

proc definition*(engine: QuestEngine, id: string): QuestDefinition =
  engine.definitions.getOrDefault(id)

proc matches*(objective: QuestObjective, event: QuestEvent): bool =
  ## Whether one event advances this objective.
  case objective.kind
  of qoItemHarvest:
    event.kind == qeItemReceived and
      itemIdMatches(objective.itemId, event.itemId, event.category)
  of qoFishing:
    event.kind == qeFishCaught and
      itemIdMatches(objective.itemId, event.itemId, event.category)
  of qoItemDelivery:
    event.kind == qeItemDelivered and
      (objective.npcName.len == 0 or objective.npcName == event.npcName) and
      itemIdMatches(objective.itemId, event.itemId, event.category)
  of qoMonster:
    event.kind == qeMonsterSlain and
      objective.monsterName.toLowerAscii == event.monsterName.toLowerAscii
  of qoSocial:
    event.kind == qeNpcSpoke
  of qoCrafting:
    event.kind == qeCrafted and
      itemIdMatches(objective.itemId, event.itemId, event.category)
  of qoLocation:
    event.kind == qeVisitedLocation and
      objective.locationName == event.locationName
  of qoBuilding:
    event.kind == qeBuildingBuilt and
      objective.buildingType == event.buildingType
  of qoLostItem:
    event.kind == qeItemDelivered and
      (objective.npcName.len == 0 or objective.npcName == event.npcName) and
      itemIdMatches(objective.itemId, event.itemId, event.category)
  of qoBasic, qoNone:
    false

proc rewardFor*(definition: QuestDefinition): QuestReward =
  ## Quest questComplete's reward side (Quest.cs:580-642): money reward,
  ## next quests (space-split, leading 'h' means host-only) and the reward
  ## description. Items are only parsed when the description looks like an
  ## item id (e.g. "(O)336"); free text stays in the journal entry.
  result.money = max(0, definition.moneyReward)
  for raw in definition.nextQuests.splitWhitespace():
    if raw.len == 0:
      continue
    let id = if raw[0] == 'h': raw[1 .. ^1] else: raw
    if id.len > 0:
      result.nextQuests.add id
  let reward = definition.rewardDescription.strip()
  if reward.startsWith("(O)") or reward.startsWith("(BC)"):
    result.items.add reward

proc questXsiType*(kind: QuestObjectiveKind): string =
  ## The XmlSerializer xsi:type name of the concrete Quest subclass
  ## (Quest.cs:23 and the subclasses in StardewValley.Quests).
  case kind
  of qoCrafting: "CraftingQuest"
  of qoItemDelivery: "ItemDeliveryQuest"
  of qoMonster: "SlayMonsterQuest"
  of qoSocial: "SocializeQuest"
  of qoLocation: "GoSomewhereQuest"
  of qoBuilding: "HaveBuildingQuest"
  of qoItemHarvest: "ItemHarvestQuest"
  of qoFishing: "FishingQuest"
  of qoLostItem: "LostItemQuest"
  else: "Quest"

proc accept*(engine: var QuestEngine, quests: var seq[QuestEntry],
             id: string): bool =
  ## Accepts a quest already present in the journal, or appends a runtime
  ## entry when the definition exists (Farmer.addQuest, Farmer.cs:7993-8014).
  ## A runtime entry carries enough typed fields for the save layer to
  ## materialize its <Quest> node on the next write.
  if id.len == 0 or not engine.definitions.hasKey(id):
    return false
  let index = quests.findQuest(id)
  if index >= 0:
    if quests[index].accepted:
      return false
    quests[index].accepted = true
    return true
  let definition = engine.definitions[id]
  let objective = parseObjective(definition)
  var entry = QuestEntry(
    id: id,
    accepted: true,
    completed: false,
    dailyQuest: false,
    daysLeft: 0,
    moneyReward: definition.moneyReward,
    questType: questTypeId(objective.kind),
    title: definition.title,
    xsiType: questXsiType(objective.kind),
    showNew: true,
    canBeCancelled: definition.canBeCancelled,
    rewardDescription: definition.rewardDescription,
    objective: definition.objective,
    description: definition.description,
    itemId: objective.itemId,
    monsterName: objective.monsterName,
    targetNpc: objective.npcName,
    numberToKill: max(1, objective.required),
    whereToGo: objective.locationName,
    buildingType: objective.buildingType,
    tileX: objective.tileX,
    tileY: objective.tileY)
  for raw in definition.nextQuests.splitWhitespace():
    if raw.len == 0:
      continue
    let next = if raw[0] == 'h': raw[1 .. ^1] else: raw
    if next.len > 0:
      entry.nextQuests.add next
  if objective.kind in {qoItemHarvest, qoFishing, qoItemDelivery, qoLostItem}:
    entry.number = max(1, objective.required)
  quests.add entry
  true

proc applyEvent*(engine: var QuestEngine, quests: var seq[QuestEntry],
                 event: QuestEvent): seq[QuestUpdate] =
  ## Advances every accepted, incomplete quest that matches the event.
  ## Completion marks the QuestEntry and returns the reward; the caller
  ## credits money / queues mail / removes reward-less entries.
  for quest in quests.mitems:
    if not quest.accepted or quest.completed:
      continue
    let definition = engine.definitions.getOrDefault(quest.id)
    if definition.id.len == 0:
      continue
    let objective = parseObjective(definition)
    if not objective.matches(event):
      continue
    var progress = engine.progress.getOrDefault(quest.id)
    if progress.done:
      continue
    var advanced = 0
    case objective.kind
    of qoSocial:
      # SocializeQuest greets each NPC once (SocializeQuest.whoToGreet).
      if event.npcName.len == 0 or event.npcName in progress.greeted:
        continue
      progress.greeted.add event.npcName
      advanced = 1
    else:
      advanced = max(1, event.count)
    progress.current += advanced
    let required = if objective.kind == qoSocial and objective.required <= 0:
                     int.high
                   else:
                     max(1, objective.required)
    var update = QuestUpdate(questId: quest.id, changed: true)
    case objective.kind
    of qoMonster:
      quest.numberKilled = min(required, progress.current)
    of qoItemHarvest, qoFishing, qoItemDelivery, qoLostItem:
      quest.number = max(0, required - progress.current)
    of qoSocial:
      quest.number = progress.current
    else:
      discard
    if progress.current >= required:
      progress.done = true
      update.completed = true
      update.reward = rewardFor(definition)
      discard quests.completeQuest(quest.id)
      quest = quests[quests.findQuest(quest.id)]
    engine.progress[quest.id] = progress
    result.add update

proc claimReward*(engine: var QuestEngine, quests: var seq[QuestEntry],
                  id: string): QuestReward =
  ## Collects a completed quest's reward and removes it from the journal when
  ## it has nothing to show, mirroring Quest.questComplete (Quest.cs:624-632).
  let index = quests.findQuest(id)
  if index < 0 or not quests[index].completed:
    return
  let definition = engine.definitions.getOrDefault(id)
  result = rewardFor(definition)
  engine.progress.del(id)
  if result.money <= 0 and result.items.len == 0 and
     (definition.rewardDescription.len <= 2):
    quests.delete(index)

proc objectiveText*(definition: QuestDefinition, engine: QuestEngine): string =
  ## Objective line for the journal: the live counter when the port tracks
  ## one, otherwise the raw objective from Data/Quests.
  let progress = engine.progress.getOrDefault(definition.id)
  let objective = parseObjective(definition)
  if objective.kind in {qoItemHarvest, qoMonster, qoFishing, qoItemDelivery}:
    return $progress.current & "/" & $max(1, objective.required) & " " &
      definition.objective
  definition.objective
