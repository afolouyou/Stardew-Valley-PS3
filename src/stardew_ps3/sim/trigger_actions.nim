## Trigger action strings, as they appear in Data/TriggerActions and in
## Data/Shops' ActionsOnPurchase field. Pure over sim/model + content/data: the
## host calls runTriggerAction on the live GameSave after a shop purchase, the
## mastery page can use the same entry point, and nothing here touches RSX,
## input or XML.
##
## Vanilla anchors:
##   TriggerActionManager.DefaultActions      (TriggerActionManager.cs:20-380)
##   TriggerActionManager.TryRunAction        (TriggerActionManager.cs:500-560)
##   ShopMenu.tryToPurchaseItem ActionsOnPurchase
##                                            (ShopMenu.cs:1406-1416)
##
## Only the base-game actions the port has state for are implemented. Anything
## else is reported as unsupported instead of silently vanishing, so the host
## can log it exactly like vanilla's action error.

import std/[options, sets, strutils, tables]
import ../content/data
import ./[buffs, items, model, progression]

type
  TriggerOutcome* = enum
    toOk           ## the action ran and changed (or deliberately left) state
    toInvalid      ## malformed arguments, like ArgUtility returning false
    toUnsupported  ## a valid vanilla action the port has no backing system for
    toUnknown      ## no handler registered for the action name

  TriggerActionResult* = object
    outcome*: TriggerOutcome
    action*: string          ## the action name, as written
    message*: string         ## human-readable reason for non-ok outcomes
    ## AddItem overflow: addItemByMenuIfNecessary would show/hold these. The
    ## host decides where they go (hand, loose menu) because the pure layer
    ## cannot own a menu.
    pendingItems*: seq[ItemStack]

const
  MailTypes* = ["Now", "Tomorrow", "Received", "All"]

proc actionTokens(action: string): seq[string] =
  ## ArgUtility.SplitBySpaceQuoteAware: split on spaces, a double quote keeps
  ## its contents together and is stripped from the token.
  var current = ""
  var quoted = false
  var started = false
  for ch in action:
    if ch == '"':
      quoted = not quoted
      started = true
    elif ch == ' ' and not quoted:
      if started:
        result.add current
        current = ""
        started = false
    else:
      current.add ch
      started = true
  if started:
    result.add current

proc arg(tokens: seq[string], index: int, default = ""): string =
  if index >= 0 and index < tokens.len: tokens[index] else: default

proc intArg(tokens: seq[string], index: int, default: int): int =
  try:
    parseInt(arg(tokens, index, $default))
  except ValueError:
    default

proc boolArg(tokens: seq[string], index: int, default: bool): bool =
  case arg(tokens, index, "").toLowerAscii
  of "true", "1", "yes": true
  of "false", "0", "no": false
  else: default

proc qualifyItemId(itemId: string): string =
  ## ItemRegistry.QualifyItemId: an unqualified id is an Object.
  if itemId.startsWith("("): itemId else: "(O)" & itemId

proc unqualifyItemId(itemId: string): string =
  if itemId.len > 3 and itemId.startsWith("("):
    let close = itemId.find(')', 1)
    if close > 0:
      return itemId[(close + 1) ..< itemId.len]
  itemId

proc createItem(content: ContentData, qualifiedId: string, count: int,
                quality: int): Option[ItemStack] =
  ## ItemRegistry.Create for the item types the port can represent.
  let local = unqualifyItemId(qualifiedId)
  if qualifiedId.startsWith("(BC)"):
    if content.bigCraftables.hasKey(local):
      var item = initItemStack("BigCraftable", local, max(1, count),
                               quality = max(0, quality))
      item.applyBigCraftableData(content.bigCraftables[local])
      return some(item)
    return none(ItemStack)
  let obj = content.objectById(local)
  if obj.isSome:
    var item = initItemStack("Object", local, max(1, count),
                             quality = max(0, quality))
    item.applyObjectData(obj.get)
    return some(item)
  if qualifiedId.startsWith("(H)"):
    return some initItemStack("Hat", local, max(1, count),
                              quality = max(0, quality))
  none(ItemStack)

proc addMail(mail: var MailState, mailId: string, mailType: string) =
  ## FarmerTeam.RequestSetMail(..., add: true) for one player
  ## (MailType.cs:4-13): Now goes into the mailbox, Tomorrow into the queue
  ## the morning transfer drains, Received marks it consumed.
  if mailId.len == 0:
    return
  case mailType
  of "Now":
    if mail.mailbox.find(mailId) < 0:
      mail.mailbox.add mailId
  of "Received":
    if mail.received.find(mailId) < 0:
      mail.received.add mailId
  else: # Tomorrow is the default
    if mail.forTomorrow.find(mailId) < 0:
      mail.forTomorrow.add mailId

proc removeMail(mail: var MailState, mailId: string, mailType: string) =
  ## RequestSetMail(..., add: false). The default mail type for removal is All
  ## (TriggerActionManager.cs:123-131).
  proc drop(values: var seq[string]) =
    let index = values.find(mailId)
    if index >= 0:
      values.delete(index)
  if mailId.len == 0:
    return
  case mailType
  of "Now": drop(mail.mailbox)
  of "Tomorrow": drop(mail.forTomorrow)
  of "Received": drop(mail.received)
  else:
    drop(mail.mailbox)
    drop(mail.forTomorrow)
    drop(mail.received)

proc removeFromInventory(inventory: var Inventory, qualifiedId: string,
                         count: int) =
  ## Farmer.removeFirstOfThisItemFromInventory: walk slots forwards and take
  ## up to `count` units of the matching qualified id.
  var left = count
  for i in 0 ..< inventory.slots.len:
    if left <= 0:
      break
    if inventory.slots[i].isNone:
      continue
    var item = inventory.slots[i].get
    if item.qualifiedId != qualifiedId:
      continue
    let taken = min(left, item.stack)
    item.stack -= taken
    left -= taken
    inventory.slots[i] = if item.stack <= 0: none(ItemStack) else: some(item)

proc applyMarkedFlag(values: var HashSet[string], key: string, on: bool) =
  if key.len == 0:
    return
  if on:
    values.incl key
  else:
    values.excl key

proc runTriggerAction*(state: var GameSave, content: ContentData,
                       action: string): TriggerActionResult =
  ## Run one action string against the live save. The player-target argument
  ## ("Current"/"Host"/"All") is accepted and ignored: the port is
  ## single-player, so every target is the local farmer.
  let tokens = actionTokens(action.strip)
  result = TriggerActionResult(outcome: toInvalid, action: action)
  if tokens.len == 0:
    result.message = "empty action"
    return
  let name = tokens[0].toLowerAscii
  result.action = tokens[0]
  case name
  of "null":
    result.outcome = toOk
  of "additem":
    if arg(tokens, 1).len == 0:
      result.message = "expected itemId"
      return
    let itemId = qualifyItemId(arg(tokens, 1))
    let count = max(1, intArg(tokens, 2, 1))
    let quality = max(0, intArg(tokens, 3, 0))
    let created = createItem(content, itemId, count, quality)
    if created.isNone:
      result.outcome = toUnsupported
      result.message = "unknown item " & itemId
      return
    let remainder = state.farmer.inventory.add(created.get)
    if remainder > 0:
      var leftover = created.get
      leftover.stack = remainder
      result.pendingItems.add leftover
    result.outcome = toOk
  of "removeitem":
    let itemId = qualifyItemId(arg(tokens, 1))
    let count = max(1, intArg(tokens, 2, 1))
    removeFromInventory(state.farmer.inventory, itemId, count)
    result.outcome = toOk
  of "addmoney":
    if tokens.len < 2:
      result.message = "expected amount"
      return
    state.farmer.money += int64(intArg(tokens, 1, 0))
    if state.farmer.money < 0:
      state.farmer.money = 0
    result.outcome = toOk
  of "addmail":
    addMail(state.farmer.mail, arg(tokens, 2), arg(tokens, 3, "Tomorrow"))
    result.outcome = toOk
  of "removemail":
    removeMail(state.farmer.mail, arg(tokens, 2), arg(tokens, 3, "All"))
    result.outcome = toOk
  of "addquest":
    let questId = arg(tokens, 1)
    if questId.len > 0 and findQuest(state.farmer.questLog, questId) < 0:
      # Farmer.addQuest creates the journal entry from Data/Quests; the port's
      # typed entry defaults are enough for a journal row the quest engine can
      # later complete (progression.acceptQuest only marks existing ones).
      state.farmer.questLog.add QuestEntry(id: questId, accepted: true)
    else:
      discard acceptQuest(state.farmer.questLog, questId)
    result.outcome = toOk
  of "removequest":
    let questId = arg(tokens, 1)
    var kept: seq[QuestEntry] = @[]
    for quest in state.farmer.questLog:
      if quest.id != questId:
        kept.add quest
    state.farmer.questLog = kept
    result.outcome = toOk
  of "addfriendshippoints":
    let npcName = arg(tokens, 1)
    if npcName.len == 0:
      result.message = "expected npcName"
      return
    if not state.friendships.hasKey(npcName):
      state.friendships[npcName] = FriendshipState()
    var friendship = state.friendships[npcName]
    # Farmer.changeFriendship clamps to the 0..2500 point range.
    friendship.points = max(0, min(2500, friendship.points +
                                    intArg(tokens, 2, 0)))
    state.friendships[npcName] = friendship
    result.outcome = toOk
  of "incrementstat":
    let key = arg(tokens, 1)
    if key.len == 0:
      result.message = "expected statKey"
      return
    state.farmer.playerStats[key] =
      state.farmer.playerStats.getOrDefault(key, 0) + intArg(tokens, 2, 1)
    result.outcome = toOk
  of "markeventseen":
    applyMarkedFlag(state.farmer.eventsSeen, arg(tokens, 2),
                    boolArg(tokens, 3, true))
    result.outcome = toOk
  of "markcookingrecipeknown":
    applyMarkedFlag(state.farmer.knownCookingRecipes, arg(tokens, 2),
                    boolArg(tokens, 3, true))
    result.outcome = toOk
  of "markcraftingrecipeknown":
    applyMarkedFlag(state.farmer.knownRecipes, arg(tokens, 2),
                    boolArg(tokens, 3, true))
    result.outcome = toOk
  of "addbuff":
    let buffId = arg(tokens, 1)
    if buffId.len == 0:
      result.message = "expected buffId"
      return
    var buff = Buff(id: buffId, displayName: buffId,
                    durationMs: BuffEndless, totalDurationMs: BuffEndless,
                    visible: true)
    if content.buffs.hasKey(buffId):
      let row = content.buffs[buffId]
      buff.displayName = if row.displayName.len > 0: row.displayName else: buffId
      buff.description = row.description
      buff.effects = row.effects
      buff.isDebuff = row.isDebuff
      buff.iconSheetIndex = row.iconSheetIndex
      buff.durationMs = if row.durationMs > 0: row.durationMs else: BuffEndless
      buff.totalDurationMs = buff.durationMs
    let duration = intArg(tokens, 2, -1)
    if duration >= 0:
      buff.durationMs = duration
      buff.totalDurationMs = duration
    discard state.farmer.buffs.applyBuff(buff)
    result.outcome = toOk
  of "removebuff":
    discard state.farmer.buffs.removeBuff(arg(tokens, 1))
    result.outcome = toOk
  else:
    result.outcome = toUnknown
    result.message = "no handler for " & tokens[0]

proc runTriggerActions*(state: var GameSave, content: ContentData,
                        actions: openArray[string]): seq[TriggerActionResult] =
  ## Run every action of one ActionsOnPurchase list, in order. A failing
  ## action does not stop the rest, matching TriggerActionManager's per-action
  ## error handling (it logs and continues).
  for action in actions:
    result.add runTriggerAction(state, content, action)

proc allOk*(results: openArray[TriggerActionResult]): bool =
  for entry in results:
    if entry.outcome != toOk:
      return false
  true
