## Pure progression state and rules. This module owns the farmer's mail
## (Farmer.cs:253-259) and is deliberately free of presentation, platform and
## save-XML dependencies: the save layer maps these values to/from the DOM and
## the host only wires map actions to them.
##
## Mail is three containers, exactly like vanilla:
##   * mailReceived  - every mail flag already consumed (a set);
##   * mailForTomorrow - flags queued for the next morning (a set);
##   * mailbox - letter ids waiting to be read, in order (a list).
## A queued flag suffixed with `%&NL&%` carries no letter: the morning transfer
## moves it straight to mailReceived instead of the mailbox (Game1.cs:8974-8994).

import std/[strutils, tables]

const
  ## Game1.addMailForTomorrow's no-letter marker (Game1.cs:9502-9525).
  NoLetterSuffix* = "%&NL&%"

type
  MailState* = object
    ## Typed view of Farmer.mailReceived / mailForTomorrow / mailbox
    ## (Farmer.cs:253-259, serialized :2125-2127). Seq order is the XML order
    ## so an untouched save round-trips byte-for-byte.
    received*: seq[string]
    forTomorrow*: seq[string]
    mailbox*: seq[string]

  LetterResult* = object
    ## One mailbox read. `consumed` is true whenever a queued letter was taken
    ## (even if Data/Mail has no text for it); `text` is the raw letter body.
    consumed*: bool
    id*: string
    text*: string

  QuestEntry* = object
    ## The mutable part of one <questLog><Quest> entry (Quest.cs:53-90,
    ## NetFields :251-266). Unknown per-type fields stay in the DOM.
    id*: string
    accepted*: bool
    completed*: bool
    dailyQuest*: bool
    daysLeft*: int
    moneyReward*: int
    questType*: int
    title*: string
    ## Per-type progress counters the quest engine writes. Vanilla keeps
    ## them in the concrete Quest subclasses (ItemHarvestQuest.Number,
    ## SlayMonsterQuest.numberKilled, ItemDeliveryQuest.number,
    ## FishingQuest.numberFished); the DOM still owns every other field.
    number*: int
    numberKilled*: int
    ## Fields needed to materialize a <Quest> node when the quest was accepted
    ## at runtime and has no retained DOM node yet. Loaded entries leave them
    ## empty; the retained node stays authoritative for those.
    xsiType*: string
    showNew*: bool
    canBeCancelled*: bool
    rewardDescription*: string
    nextQuests*: seq[string]
    objective*: string
    description*: string
    itemId*: string
    monsterName*: string
    targetNpc*: string
    numberToKill*: int
    whereToGo*: string
    buildingType*: string
    tileX*: int
    tileY*: int

  QuestDefinition* = object
    ## One Data/Quests row (DataLoader.cs:452-456), split by '/'
    ## (Quest.GetRawQuestFields, Quest.cs:268-280).
    id*: string
    raw*: seq[string]
    questType*: string
    title*: string
    description*: string
    objective*: string
    nextQuests*: string
    moneyReward*: int
    rewardDescription*: string
    canBeCancelled*: bool

proc contains(values: seq[string], value: string): bool =
  for entry in values:
    if entry == value:
      return true
  false

proc addUnique(values: var seq[string], value: string) =
  ## NetStringHashSet.Add semantics: a repeated flag is a no-op.
  if not values.contains(value):
    values.add value

proc removeFirst(values: var seq[string], value: string): bool =
  for index, entry in values:
    if entry == value:
      values.delete(index)
      return true
  false

proc cloneStrings(values: seq[string]): seq[string] =
  result = newSeq[string](values.len)
  for index, value in values:
    result[index] = value

proc cloneMail*(mail: MailState): MailState =
  ## Deep copy for SaveDocument.initialState. Assignment alone shares the seq
  ## backing store, so an in-place add/delete later would corrupt the
  ## round-trip baseline (same hazard the mine table documents).
  MailState(
    received: cloneStrings(mail.received),
    forTomorrow: cloneStrings(mail.forTomorrow),
    mailbox: cloneStrings(mail.mailbox))

proc hasOrWillReceiveMail*(mail: MailState, id: string): bool =
  ## Farmer.hasOrWillReceiveMail (Farmer.cs:3910-3920): any of the three
  ## containers, or the no-letter form queued for tomorrow.
  mail.received.contains(id) or
    mail.forTomorrow.contains(id) or
    mail.mailbox.contains(id) or
    mail.forTomorrow.contains(id & NoLetterSuffix)

proc hasMail*(mail: MailState): bool =
  ## GameLocation.mailbox's `Game1.mailbox.Count > 0` test (:10572).
  mail.mailbox.len > 0

proc sanitizeMailName*(mailName: string): string =
  ## Game1.addMailForTomorrow trims and strips Environment.NewLine
  ## (Game1.cs:9509-9510). Strip both CR and LF so the result is independent
  ## of the platform that wrote the save.
  mailName.strip.replace("\r", "").replace("\n", "")

proc addMailForTomorrow*(mail: var MailState, mailName: string,
                         noLetter = false): bool =
  ## Game1.addMailForTomorrow (Game1.cs:9502-9525). Returns true when the flag
  ## was queued. Duplicates are ignored through hasOrWillReceiveMail; a
  ## no-letter flag is stored with the `%&NL&%` suffix.
  let name = sanitizeMailName(mailName)
  if mail.hasOrWillReceiveMail(name):
    return false
  mail.forTomorrow.add(if noLetter: name & NoLetterSuffix else: name)
  true

proc receiveMailForTomorrow*(mail: var MailState): seq[string] =
  ## Game1.ReceiveMailForTomorrow + RemoveDeliveredMailForTomorrow
  ## (Game1.cs:8974-9005). Each queued entry moves to mailReceived (no-letter
  ## form, suffix stripped) or to the mailbox. Returns the entries that were
  ## delivered, in queue order, and clears them from forTomorrow.
  for queued in mail.forTomorrow:
    if queued.contains(NoLetterSuffix):
      mail.received.addUnique(queued.replace(NoLetterSuffix, ""))
    else:
      mail.mailbox.add queued
    result.add queued
  mail.forTomorrow = @[]

proc readMailbox*(mail: var MailState,
                  mailTexts: Table[string, string]): LetterResult =
  ## GameLocation.mailbox (GameLocation.cs:10570-10614): take mailbox[0],
  ## record it in mailReceived unless it is a passedOut/Cooking entry, remove
  ## it from the queue and resolve its Data/Mail text. An empty mailbox is a
  ## no-op; the caller shows the vanilla "nothing in the mailbox" line.
  if mail.mailbox.len == 0:
    return LetterResult(consumed: false)
  let id = mail.mailbox[0]
  if not id.contains("passedOut") and not id.contains("Cooking"):
    mail.received.addUnique(id)
  mail.mailbox.delete(0)
  result = LetterResult(consumed: true, id: id,
                        text: mailTexts.getOrDefault(id, ""))

proc mailText*(mailTexts: Table[string, string], id: string): string =
  ## Data/Mail is Dictionary<string,string> (DataLoader.cs:336-339).
  mailTexts.getOrDefault(id, "")

proc cloneQuests*(quests: seq[QuestEntry]): seq[QuestEntry] =
  ## Deep copy for SaveDocument.initialState (the seq backing store is shared
  ## after assignment, and accept/complete mutate entries in place).
  result = newSeq[QuestEntry](quests.len)
  for index, quest in quests:
    result[index] = quest
    # seq fields share their backing store after assignment; copy so a later
    # in-place mutation cannot corrupt the round-trip baseline.
    result[index].nextQuests = @[]
    for next in quest.nextQuests:
      result[index].nextQuests.add next

proc field(raw: seq[string], index: int, default = ""): string =
  if index >= 0 and index < raw.len: raw[index] else: default

proc parseQuestDefinition*(id, value: string): QuestDefinition =
  ## Quest.GetRawQuestFields + the shared fields every type parses
  ## (Quest.cs:268-312): type, title, description, objective, [4], next
  ## quests, money reward, reward description, canBeCancelled.
  result.id = id
  result.raw = value.split('/')
  result.questType = result.raw.field(0)
  result.title = result.raw.field(1)
  result.description = result.raw.field(2)
  result.objective = result.raw.field(3)
  result.nextQuests = result.raw.field(5)
  try:
    result.moneyReward = parseInt(result.raw.field(6, "0"))
  except ValueError:
    result.moneyReward = 0
  result.rewardDescription = result.raw.field(7)
  result.canBeCancelled = result.raw.field(8).toLowerAscii == "true"

proc findQuest*(quests: seq[QuestEntry], id: string): int =
  ## Index by quest id, or -1. Farmer.hasQuest (Farmer.cs:8034-8044).
  for index, quest in quests:
    if quest.id == id:
      return index
  -1

proc acceptQuest*(quests: var seq[QuestEntry], id: string): bool =
  ## Marks an existing journal entry accepted. Returns true when it changed.
  ## New entries need a full per-type Quest node, which this slice does not
  ## fabricate.
  let index = quests.findQuest(id)
  if index < 0 or quests[index].accepted:
    return false
  quests[index].accepted = true
  true

proc completeQuest*(quests: var seq[QuestEntry], id: string): bool =
  ## Farmer.completeQuest (Farmer.cs:8021-8030): every entry with that id runs
  ## questComplete. Reward bookkeeping stays with the caller.
  var changed = false
  for quest in quests.mitems:
    if quest.id == id and not quest.completed:
      quest.completed = true
      changed = true
  changed

proc advanceQuestDays*(quests: var seq[QuestEntry]): seq[string] =
  ## Farmer.dayupdate's timed-quest pass (Farmer.cs:3553-3560): every timed
  ## quest (daily or daysLeft > 0, Quest.IsTimedQuest :707-715) loses a day and
  ## is removed when the counter reaches zero unless it is completed. Returns
  ## the removed ids so the save layer can delete their nodes.
  var kept: seq[QuestEntry]
  for quest in quests:
    var entry = quest
    if entry.dailyQuest or entry.daysLeft > 0:
      dec entry.daysLeft
      if entry.daysLeft <= 0 and not entry.completed:
        result.add entry.id
        continue
    kept.add entry
  quests = kept
