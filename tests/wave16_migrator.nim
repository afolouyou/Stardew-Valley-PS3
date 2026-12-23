## Wave 16 lane SAVE-MIGRATOR: SaveMigrator.ApplySaveFixes coverage.
##
## References: StardewValley/SaveGame.cs:1243-1247,
## StardewValley.SaveMigrations/SaveMigrator_1_4.cs, SaveMigrator_1_6.cs.

import std/[strutils, unittest, xmlparser, xmltree]
import stardew_ps3/[save_migrators, save_xml]

const oldSaveXml = """<?xml version="1.0" encoding="utf-8"?>
<SaveGame xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema"><player><name>Lin</name><money>1000</money><maxItems>2</maxItems><items><Item xsi:type="Object"><parentSheetIndex>348</parentSheetIndex><itemId>348</itemId><name>Wine</name><stack>1</stack></Item><Item xsi:nil="true" /></items><mailReceived><string>Gil_Savage Ring</string><string>museumCollectedRewardO_326_1</string></mailReceived><mailForTomorrow><string>Gil_Telephone</string></mailForTomorrow><mailbox><string>robinKitchenLetter</string><string>robinKitchenLetter</string><string>other</string></mailbox><eventsSeen><string>68</string><string>2111194</string></eventsSeen><obsolete_hasRustyKey>true</obsolete_hasRustyKey><obsolete_hasClubCard>true</obsolete_hasClubCard><obsolete_daysMarried>5</obsolete_daysMarried><friendshipData><item><key><string>Lewis</string></key><value><Friendship><Points>4000</Points></Friendship></value></item></friendshipData><stats><Values><item><key><string>beveragesMade</string></key><value><unsignedInt>2</unsignedInt></value></item><item><key><string>zeroStat</string></key><value><unsignedInt>0</unsignedInt></value></item></Values><beveragesMade>3</beveragesMade><averageBedtime>2400</averageBedtime><unknownStat attr="keep">7</unknownStat></stats></player><gameVersion>1.3.0</gameVersion></SaveGame>"""

proc textOf(root: XmlNode, tag: string): string =
  nodeText(childNamed(root, tag))

proc statValue(root: XmlNode, key: string): string =
  ## Read one <stats><Values> entry by dictionary key.
  let stats = childNamed(childNamed(root, "player"), "stats")
  let values = childNamed(stats, "Values")
  if values.isNil:
    return ""
  for item in values:
    if item.kind == xnElement and item.tag == "item" and
        nodeText(childNamed(childNamed(item, "key"), "string")) == key:
      let value = childNamed(item, "value")
      for child in value:
        if child.kind == xnElement:
          return nodeText(child)

suite "wave16 save migrator":
  test "version parsing accepts build suffixes and rejects garbage":
    let v = parseSaveVersion("1.6.15.24356")
    check v.valid
    check (v.major, v.minor, v.patch) == (1, 6, 15)
    check not needsMigration(v)
    check needsMigration(parseSaveVersion("1.5.6"))
    check not parseSaveVersion("").valid
    check not needsMigration(parseSaveVersion(""))

  test "an old save is migrated in the DOM":
    let root = parseXml(oldSaveXml)
    let report = migrateSaveDom(root, "1.3.0")
    check report.migrated
    check "MigrateAdventurerGoalFlags" in report.applied
    check "MigrateWalletItems" in report.applied
    check "MigrateMailEventsToTriggerActions" in report.applied
    check "FixDuplicateMissedMail" in report.applied
    check "FixBasicWines" in report.applied
    check "RestoreDwarvish" in report.applied
    check "MigrateStatFields" in report.applied
    check "SaveMigrator_1_4.ApplyLegacyChanges" in report.applied

    let player = childNamed(root, "player")
    # 1.4 legacy friendship cap (SaveMigrator_1_4.cs:251).
    check "<Points>3125</Points>" in $root
    # Adventurer goal flag renames (SaveMigrator_1_6.cs:303-343).
    check "<string>Gil_Shadows</string>" in $root
    check "<string>Gil_Savage Ring</string>" notin $root
    check "<string>Gil_FlameSpirits</string>" in $root
    # Wallet items move to mail flags and the obsolete fields disappear.
    check "<string>HasRustyKey</string>" in $root
    check "<string>HasClubCard</string>" in $root
    check "<string>HasDwarvishTranslationGuide</string>" in $root
    check "<obsolete_hasRustyKey>" notin $root
    check "<obsolete_hasClubCard>" notin $root
    check "<obsolete_daysMarried>" notin $root
    # Mail events: 68 moves, 2111194 is copied and stays seen.
    let trigger = childNamed(player, "triggerActionsRun")
    check nodeText(childNamed(trigger, "string")) != ""
    check "<string>Mail_Mom_5K</string>" in $root
    check "<string>Mail_Emily_8heart</string>" in $root
    let seen = childNamed(player, "eventsSeen")
    check "<string>68</string>" notin $seen
    check "<string>2111194</string>" in $seen
    # Duplicate missed mail: only one copy remains.
    check ("robinKitchenLetter" in $root)
    check ($root).count("robinKitchenLetter") == 1
    # Basic wine renders as 123 but keeps its item id.
    check "<parentSheetIndex>123</parentSheetIndex>" in $root
    check "<itemId>348</itemId>" in $root
    # Stats merge, averageBedtime seed and zero pruning.
    check statValue(root, "beveragesMade") == "5"
    check statValue(root, "averageBedtime") == "2400"
    check statValue(root, "zeroStat") == ""
    check "<averageBedtime>2400</averageBedtime>" notin $root
    check "<unknownStat attr=\"keep\">7</unknownStat>" in $root

  test "migrating twice is idempotent":
    let root = parseXml(oldSaveXml)
    discard migrateSaveDom(root, "1.3.0")
    let once = $root
    let second = migrateSaveDom(root, "1.3.0")
    check not second.migrated
    check $root == once

  test "a current save is left byte-for-byte untouched":
    let current = oldSaveXml.replace("<gameVersion>1.3.0</gameVersion>",
                                      "<gameVersion>1.6.15.24356</gameVersion>")
    let root = parseXml(current)
    let report = migrateSaveDom(root, "1.6.15.24356")
    check not report.migrated
    check $root == $parseXml(current)

  test "loadSaveXml runs migrations before the typed load":
    let save = loadSaveXml(oldSaveXml)
    # Typed mail state already sees the migrated flags.
    check "HasRustyKey" in save.state.farmer.mail.received
    check "Gil_Shadows" in save.state.farmer.mail.received
    check "Gil_Savage Ring" notin save.state.farmer.mail.received
    let written = save.toXml()
    check "<string>HasRustyKey</string>" in written
    # The version field itself is not rewritten by migration.
    check "<gameVersion>1.3.0</gameVersion>" in written
