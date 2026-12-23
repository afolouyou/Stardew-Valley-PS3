## Save migrations (vanilla `SaveMigrator.ApplySaveFixes`).
##
## Reference: StardewValley/SaveGame.cs:1243-1247 and the
## StardewValley.SaveMigrations sources (SaveMigrator.cs, SaveMigrator_1_4.cs,
## SaveMigrator_1_6.cs, SaveFixes.cs).
##
## This module is pure: it only transforms an already-parsed save DOM
## (XmlNode) and never touches SaveDocument, the typed state or the renderer.
## That keeps it testable on the host and reusable from loadSaveXml.
##
## Conservatism rules:
## - a save with no parsable <gameVersion> is left untouched;
## - a save already at the build version (1.6.15) is left untouched;
## - each fix only edits the nodes it owns and is idempotent, because
##   ensureDom re-parses the (already migrated) bytes and runs again;
## - everything the fix does not touch survives verbatim in the DOM.
##
## Implemented fixes (see the lane report for the omitted ones):
## - SaveMigrator_1_4.ApplyLegacyChanges friendship cap (1.4 legacy)
## - SaveFixes.MigrateAdventurerGoalFlags        (SaveMigrator_1_6.cs:303-343)
## - SaveFixes.MigrateWalletItems                (SaveMigrator_1_6.cs:896-924)
## - SaveFixes.MigrateMailEventsToTriggerActions (SaveMigrator_1_6.cs:1157-1214)
## - SaveFixes.FixDuplicateMissedMail            (SaveMigrator_1_6.cs:1687-1720)
## - SaveFixes.FixBasicWines                    (SaveMigrator_1_6.cs:1418-1427)
## - SaveFixes.RestoreDwarvish                  (SaveMigrator_1_6.cs:1497-1502)
## - SaveFixes.MigrateStatFields                (SaveMigrator_1_6.cs:1522-1606)

import std/[strutils, xmltree]
import ./save_dom

const
  ## The version of the running build (ui/load_game_ui.PortGameVersion).
  ## Saves at or above it are never migrated.
  CurrentSaveVersion* = "1.6.15"

type
  SaveVersion* = object
    valid*: bool
    major*: int
    minor*: int
    patch*: int

  MigrationReport* = object
    fromVersion*: string
    migrated*: bool
    applied*: seq[string]

proc parseSaveVersion*(text: string): SaveVersion =
  ## Parse the leading dotted integers of a <gameVersion> string. A suffix
  ## such as the "24356" build number is ignored (only major/minor/patch
  ## matter), and a missing/garbled value yields valid=false.
  let parts = text.strip.split('.')
  if parts.len == 0 or parts[0].len == 0:
    return
  var values: array[3, int]
  for i in 0 ..< min(3, parts.len):
    var digits = ""
    for ch in parts[i]:
      if ch in {'0' .. '9'}:
        digits.add ch
      else:
        break
    if digits.len == 0:
      continue
    try:
      values[i] = parseInt(digits)
    except ValueError:
      return
  result = SaveVersion(valid: true, major: values[0], minor: values[1],
                       patch: values[2])

proc isOlder(a, b: SaveVersion): bool =
  if a.major != b.major: return a.major < b.major
  if a.minor != b.minor: return a.minor < b.minor
  a.patch < b.patch

proc needsMigration*(version: SaveVersion): bool =
  ## Only explicitly versioned, older saves are migrated. An unversioned DOM
  ## (all the inline test fixtures, legacy dumps) is left exactly as loaded.
  version.valid and isOlder(version, parseSaveVersion(CurrentSaveVersion))

# --- generic DOM helpers ----------------------------------------------------

proc setNodeText(node: XmlNode, value: string) =
  ## Replace the node's text payload, keeping any attributes (local copy of
  ## save_xml.setNodeText so this module stays importable from save_xml).
  if node.isNil or node.kind != xnElement:
    return
  for i in countdown(node.len - 1, 0):
    if node[i].kind != xnElement:
      node.delete(i)
  node.add newText(value)

proc stringChildren(parent: XmlNode): seq[XmlNode] =
  ## NetStringHashSet / NetStringList entries: repeated <string> children.
  if parent.isNil:
    return
  for child in parent:
    if child.kind == xnElement and child.tag == "string":
      result.add child

proc hasString(parent: XmlNode, value: string): bool =
  for child in stringChildren(parent):
    if nodeText(child) == value:
      return true

proc addString(parent: XmlNode, value: string): bool =
  if parent.isNil or hasString(parent, value):
    return false
  parent.add newItemText("string", value)
  true

proc removeString(parent: XmlNode, value: string): bool =
  if parent.isNil:
    return false
  for i in 0 ..< parent.len:
    let child = parent[i]
    if child.kind == xnElement and child.tag == "string" and
        nodeText(child) == value:
      parent.delete(i)
      return true

proc removeChild(parent: XmlNode, tag: string) =
  if parent.isNil:
    return
  for i in countdown(parent.len - 1, 0):
    let child = parent[i]
    if child.kind == xnElement and child.tag == tag:
      parent.delete(i)

proc ensureChild(parent: XmlNode, tag: string): XmlNode =
  result = childNamed(parent, tag)
  if result.isNil:
    result = newElement(tag)
    parent.add result

proc farmerNodes(root: XmlNode): seq[XmlNode] =
  ## The host farmer (<player>) followed by every farmhand (<farmhands>).
  let player = childNamed(root, "player")
  if not player.isNil:
    result.add player
  let farmhands = childNamed(root, "farmhands")
  if not farmhands.isNil:
    for child in farmhands:
      if child.kind == xnElement and child.tag in ["Farmer", "player"]:
        result.add child

proc boolText(node: XmlNode): bool =
  ## bool? fields serialize "true"/"false" or xsi:nil (empty text).
  nodeText(node).strip.toLowerAscii == "true"

proc setBoolText(parent: XmlNode, tag, value: string) =
  if setChildText(parent, tag, value):
    return

# --- 1.4 legacy -------------------------------------------------------------

proc fixFriendshipCap(root: XmlNode): bool =
  ## SaveMigrator_1_4.ApplyLegacyChanges (SaveMigrator_1_4.cs:247-253):
  ## clamp every friendship to the pre-1.4 maximum of 3125 points.
  for farmer in farmerNodes(root):
    let data = childNamed(farmer, "friendshipData")
    if data.isNil:
      continue
    for item in data:
      if item.kind != xnElement or item.tag != "item":
        continue
      for points in item.findAll("Points"):
        let value = parseIntOr(points, 0)
        if value > 3125:
          result = true
          setNodeText(points, "3125")

# --- 1.6 fixes --------------------------------------------------------------

proc fixAdventurerGoalFlags(root: XmlNode): bool =
  ## SaveMigrator_1_6.cs:303-343: rename the old Gil_* mail flags.
  const renames = [
    ("Gil_Slime Charmer Ring", "Gil_Slimes"),
    ("Gil_Savage Ring", "Gil_Shadows"),
    ("Gil_Vampire Ring", "Gil_Bats"),
    ("Gil_Skeleton Mask", "Gil_Skeletons"),
    ("Gil_Insect Head", "Gil_Insects"),
    ("Gil_Hard Hat", "Gil_Duggy"),
    ("Gil_Burglar's Ring", "Gil_DustSpirits"),
    ("Gil_Crabshell Ring", "Gil_Crabs"),
    ("Gil_Arcane Hat", "Gil_Mummies"),
    ("Gil_Knight's Helmet", "Gil_Dinos"),
    ("Gil_Napalm Ring", "Gil_Serpents"),
    ("Gil_Telephone", "Gil_FlameSpirits"),
  ]
  for farmer in farmerNodes(root):
    for tag in ["mailReceived", "mailForTomorrow"]:
      let list = childNamed(farmer, tag)
      if list.isNil:
        continue
      for (oldFlag, newFlag) in renames:
        if removeString(list, oldFlag):
          result = true
          discard addString(list, newFlag)
    # Game1.mailbox: the dictionary replaces the entry in place.
    let mailbox = childNamed(farmer, "mailbox")
    if not mailbox.isNil:
      for entry in stringChildren(mailbox):
        for (oldFlag, newFlag) in renames:
          if nodeText(entry) == oldFlag:
            setNodeText(entry, newFlag)
            result = true

proc fixWalletItems(root: XmlNode): bool =
  ## SaveMigrator_1_6.cs:896-924. The has*Key properties are XmlIgnore and
  ## backed by mail flags (Farmer.cs:1320-1452); the obsolete bool? fields are
  ## the only persisted copy. OR them into the mail set, then drop them.
  const masterFields = [
    ("obsolete_hasRustyKey", "HasRustyKey"),
    ("obsolete_hasSkullKey", "HasSkullKey"),
    ("obsolete_canUnderstandDwarves", "HasDwarvishTranslationGuide"),
  ]
  const farmerFields = [
    ("obsolete_hasClubCard", "HasClubCard"),
    ("obsolete_hasDarkTalisman", "HasDarkTalisman"),
    ("obsolete_hasMagicInk", "HasMagicInk"),
    ("obsolete_hasMagnifyingGlass", "HasMagnifyingGlass"),
    ("obsolete_hasSpecialCharm", "HasSpecialCharm"),
    ("obsolete_hasTownKey", "HasTownKey"),
    ("obsolete_hasUnlockedSkullDoor", "HasUnlockedSkullDoor"),
  ]
  for farmer in farmerNodes(root):
    for (field, flag) in masterFields:
      let node = childNamed(farmer, field)
      if node.isNil:
        continue
      if boolText(node):
        if addString(ensureChild(farmer, "mailReceived"), flag):
          result = true
      removeChild(farmer, field)
    for (field, flag) in farmerFields:
      let node = childNamed(farmer, field)
      if node.isNil:
        continue
      if boolText(node):
        if addString(ensureChild(farmer, "mailReceived"), flag):
          result = true
      removeChild(farmer, field)
    if not childNamed(farmer, "obsolete_daysMarried").isNil:
      removeChild(farmer, "obsolete_daysMarried")
      result = true

proc fixMailEventsToTriggerActions(root: XmlNode): bool =
  ## SaveMigrator_1_6.cs:1157-1214: event IDs that used to send mail become
  ## trigger action entries. The second table only adds (the event stays seen).
  const moveMap = [
    ("2346097", "Mail_Abigail_8heart"),
    ("2346096", "Mail_Penny_10heart"),
    ("2346095", "Mail_Elliott_8heart"),
    ("2346094", "Mail_Elliott_10heart"),
    ("3333094", "Mail_Pierre_ExtendedHours"),
    ("2346093", "Mail_Harvey_10heart"),
    ("2346092", "Mail_Sam_10heart"),
    ("2346091", "Mail_Alex_10heart"),
    ("68", "Mail_Mom_5K"),
    ("69", "Mail_Mom_15K"),
    ("70", "Mail_Mom_32K"),
    ("71", "Mail_Mom_120K"),
    ("72", "Mail_Dad_5K"),
    ("73", "Mail_Dad_15K"),
    ("74", "Mail_Dad_32K"),
    ("75", "Mail_Dad_120K"),
    ("76", "Mail_Tribune_UpAndComing"),
    ("706", "Mail_Pierre_Fertilizers"),
    ("707", "Mail_Pierre_FertilizersHighQuality"),
    ("909", "Mail_Robin_Woodchipper"),
    ("3872126", "Mail_Willy_BackRoomUnlocked"),
  ]
  const copyMap = [
    ("2111194", "Mail_Emily_8heart"),
    ("2111294", "Mail_Emily_10heart"),
    ("3912126", "Mail_Elliott_Tour1"),
    ("3912127", "Mail_Elliott_Tour2"),
    ("3912128", "Mail_Elliott_Tour3"),
    ("3912129", "Mail_Elliott_Tour4"),
    ("3912130", "Mail_Elliott_Tour5"),
    ("3912131", "Mail_Elliott_Tour6"),
  ]
  for farmer in farmerNodes(root):
    let seen = childNamed(farmer, "eventsSeen")
    if seen.isNil:
      continue
    var trigger = childNamed(farmer, "triggerActionsRun")
    for (eventId, action) in moveMap:
      if removeString(seen, eventId):
        result = true
        if trigger.isNil:
          trigger = ensureChild(farmer, "triggerActionsRun")
        discard addString(trigger, action)
    for (eventId, action) in copyMap:
      if hasString(seen, eventId):
        if trigger.isNil:
          trigger = ensureChild(farmer, "triggerActionsRun")
        if addString(trigger, action):
          result = true

proc fixDuplicateMissedMail(root: XmlNode): bool =
  ## SaveMigrator_1_6.cs:1687-1720: AddMissedMailAndRecipes could queue the
  ## same letter twice; only these four IDs are deduplicated (first kept).
  const dedupe = ["robinKitchenLetter", "marnieAutoGrabber", "JunimoKart",
                  "Beat_PK"]
  for farmer in farmerNodes(root):
    let mailbox = childNamed(farmer, "mailbox")
    if mailbox.isNil:
      continue
    var seen: seq[string]
    var i = 0
    while i < mailbox.len:
      let child = mailbox[i]
      if child.kind != xnElement or child.tag != "string":
        inc i
        continue
      let value = nodeText(child)
      if value in seen and value in dedupe:
        mailbox.delete(i)
        result = true
        continue
      seen.add value
      inc i

proc collectItems(node: XmlNode, items: var seq[XmlNode]) =
  if node.isNil or node.kind != xnElement:
    return
  if node.tag == "Item":
    items.add node
  for child in node:
    collectItems(child, items)

proc fixBasicWines(root: XmlNode): bool =
  ## SaveMigrator_1_6.cs:1418-1427: pre-1.6 basic wine was parent sheet
  ## index 348 but must render as 123.
  var items: seq[XmlNode]
  collectItems(root, items)
  for item in items:
    if xmlType(item) != "Object":
      continue
    if nodeText(childNamed(item, "itemId")).strip != "348":
      continue
    let psi = childNamed(item, "parentSheetIndex")
    if not psi.isNil and nodeText(psi).strip == "348":
      setNodeText(psi, "123")
      result = true

proc fixRestoreDwarvish(root: XmlNode): bool =
  ## SaveMigrator_1_6.cs:1497-1502: if the museum reward for the Dwarvish
  ## Translation Guide was collected, ensure the understanding flag exists.
  let player = childNamed(root, "player")
  if player.isNil:
    return
  let mail = childNamed(player, "mailReceived")
  if mail.isNil:
    return
  if hasString(mail, "museumCollectedRewardO_326_1") and
      not hasString(mail, "HasDwarvishTranslationGuide"):
    discard addString(ensureChild(player, "mailReceived"),
                      "HasDwarvishTranslationGuide")
    result = true

# --- stats ------------------------------------------------------------------

proc dictItemKey(item: XmlNode): string =
  nodeText(childNamed(childNamed(item, "key"), "string")).strip

proc dictItemValue(item: XmlNode): int64 =
  let value = childNamed(item, "value")
  if value.isNil:
    return 0
  for child in value:
    if child.kind == xnElement:
      return parseInt64Or(child, 0)

proc dictLookup(values: XmlNode, key: string): int64 =
  for item in values:
    if item.kind == xnElement and item.tag == "item" and
        dictItemKey(item) == key:
      return dictItemValue(item)

proc setDictItemUint(values: XmlNode, key: string, amount: int64) =
  ## Write/merge one <Values> entry, keeping the vanilla
  ## <item><key><string/><key><value><unsignedInt/></value></item> shape.
  for item in values:
    if item.kind != xnElement or item.tag != "item":
      continue
    if dictItemKey(item) != key:
      continue
    let value = childNamed(item, "value")
    if value.isNil:
      return
    for child in value:
      if child.kind == xnElement:
        setNodeText(child, $amount)
        return
    value.add newItemText("unsignedInt", $amount)
    return
  let item = newElement("item")
  let keyNode = newElement("key")
  keyNode.add newItemText("string", key)
  item.add keyNode
  let valueNode = newElement("value")
  valueNode.add newItemText("unsignedInt", $amount)
  item.add valueNode
  values.add item

proc fixStatFields(root: XmlNode): bool =
  ## SaveMigrator_1_6.cs:1522-1606. Every obsolete stat element is merged
  ## (incremented) into the new Values dictionary, then removed. Zero-valued
  ## entries are pruned and averageBedtime is seeded from its obsolete copy.
  const mergeKeys = [
    "beveragesMade", "caveCarrotsFound", "cheeseMade", "chickenEggsLayed",
    "copperFound", "cowMilkProduced", "cropsShipped", "daysPlayed",
    "diamondsFound", "dirtHoed", "duckEggsLayed", "fishCaught",
    "geodesCracked", "giftsGiven", "goatCheeseMade", "goatMilkProduced",
    "goldFound", "goodFriends", "individualMoneyEarned", "iridiumFound",
    "ironFound", "itemsCooked", "itemsCrafted", "itemsForaged",
    "itemsShipped", "monstersKilled", "mysticStonesCrushed", "notesFound",
    "otherPreciousGemsFound", "piecesOfTrashRecycled", "preservesMade",
    "prismaticShardsFound", "questsCompleted", "rabbitWoolProduced",
    "rocksCrushed", "sheepWoolProduced", "slimesKilled", "stepsTaken",
    "stoneGathered", "stumpsChopped", "timesFished", "timesUnconscious",
    "totalMoneyGifted", "trufflesFound", "weedsEliminated", "seedsSown",
  ]
  for farmer in farmerNodes(root):
    let stats = childNamed(farmer, "stats")
    if stats.isNil:
      continue
    var values = childNamed(stats, "Values")
    if values.isNil:
      # Nothing to merge into unless an obsolete counter exists.
      var any = not childNamed(stats, "stat_dictionary").isNil or
                not childNamed(stats, "averageBedtime").isNil
      for key in mergeKeys:
        if any:
          break
        if not childNamed(stats, key).isNil:
          any = true
      if not any:
        continue
      values = newElement("Values")
      stats.add values
    # Old stat dictionary.
    let legacy = childNamed(stats, "stat_dictionary")
    if not legacy.isNil:
      for item in legacy:
        if item.kind != xnElement or item.tag != "item":
          continue
        let key = dictItemKey(item)
        if key.len == 0:
          continue
        let current = int64(dictLookup(values, key))
        setDictItemUint(values, key, current + dictItemValue(item))
        result = true
      removeChild(stats, "stat_dictionary")
    for key in mergeKeys:
      let node = childNamed(stats, key)
      if node.isNil:
        continue
      let oldValue = parseInt64Or(node, 0)
      if oldValue != 0:
        setDictItemUint(values, key, int64(dictLookup(values, key)) + oldValue)
      removeChild(stats, key)
      result = true
    # averageBedtime -> Values["averageBedtime"] when not already set.
    let average = childNamed(stats, "averageBedtime")
    if not average.isNil:
      if dictLookup(values, "averageBedtime") == 0 and
          parseInt64Or(average, 0) != 0:
        setDictItemUint(values, "averageBedtime", parseInt64Or(average, 0))
      removeChild(stats, "averageBedtime")
      result = true
    # Drop zero-valued entries (SaveMigrator_1_6.cs:1545-1553).
    for i in countdown(values.len - 1, 0):
      let item = values[i]
      if item.kind == xnElement and item.tag == "item" and
          dictItemValue(item) == 0:
        values.delete(i)
        result = true

# --- entry point ------------------------------------------------------------

proc migrateSaveDom*(root: XmlNode, versionText: string): MigrationReport =
  ## Apply the implemented save fixes to `root` in place. Returns which fixes
  ## ran. `root` must be the <SaveGame> element.
  result.fromVersion = versionText
  let version = parseSaveVersion(versionText)
  if root.isNil or not needsMigration(version):
    return
  if isOlder(version, SaveVersion(valid: true, major: 1, minor: 4, patch: 0)):
    if fixFriendshipCap(root):
      result.applied.add "SaveMigrator_1_4.ApplyLegacyChanges"
  if fixAdventurerGoalFlags(root):
    result.applied.add "MigrateAdventurerGoalFlags"
  if fixWalletItems(root):
    result.applied.add "MigrateWalletItems"
  if fixMailEventsToTriggerActions(root):
    result.applied.add "MigrateMailEventsToTriggerActions"
  if fixDuplicateMissedMail(root):
    result.applied.add "FixDuplicateMissedMail"
  if fixBasicWines(root):
    result.applied.add "FixBasicWines"
  if fixRestoreDwarvish(root):
    result.applied.add "RestoreDwarvish"
  if fixStatFields(root):
    result.applied.add "MigrateStatFields"
  result.migrated = result.applied.len > 0
