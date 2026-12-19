## Player-domain save helpers extracted from save_xml.nim (Wave 0.5 Lane S6).
## Only pure item-node construction/sync lives here; procs that mutate
## SaveDocument state (parseInventory, syncInventory, ensureItemUids) stay in
## the facade so they can reach private fields without dependency inversion.

import std/[options, strutils, xmltree]
import ./save_dom
import ./sim/[enchantments, items, progression]

proc syncEnchantments*(node: XmlNode, item: ItemStack)

proc createItemNode*(item: ItemStack): XmlNode =
  ## Minimal XmlSerializer-compatible item. Existing PC items keep their full
  ## original node via SaveDocument.itemNodes; this only covers newly created
  ## stacks once planting/harvesting/crafting produce them.
  ##
  ## Field set and order mirror vanilla Object.cs:346-423 + Item.cs:40-82.
  ## Producers fill the Object payload via applyObjectData /
  ## applyBigCraftableData (the new-Object constructor path, Object.cs:860-945),
  ## so category/type/edibility/parentSheetIndex match what a PC save would
  ## carry:
  ##   - <parentSheetIndex> is the data sprite index, never the item id (a
  ##     NetInt cannot hold string 1.6 ids); omitted entirely when unknown
  ##     (Item.cs:331-335 ShouldSerializeparentSheetIndex).
  ##   - canBeSetDown is true because every producer goes through the
  ##     new Object(itemId, ...) constructor (Object.cs:903); the NetBool's
  ##     false default only applies before that constructor runs.
  ##   - Big craftables serialize as xsi:type="Object" + bigCraftable=true:
  ##     vanilla's XmlInclude list (Item.cs:21-28) has no BigCraftable type,
  ##     so xsi:type="BigCraftable" would fail PC deserialization.
  ## destroyOvernight stays out: [XmlIgnore] in Object.cs:435-436 (netfield-
  ## synced at :819, never plain XML).
  var children: seq[XmlNode]
  proc field(name, value: string) =
    children.add newItemText(name, value)
  let bigCraftable = item.itemType == "BigCraftable"
  let xsiType = if bigCraftable: "Object" else: item.itemType
  # Item base fields (Item.cs:40-82).
  field "isLostItem", "false"
  field "category", $item.category
  field "hasBeenInInventory", "false"
  field "name", item.name
  if item.spriteIndex >= 0:
    field "parentSheetIndex", $item.spriteIndex
  field "itemId", item.itemId
  field "specialItem", "false"
  field "isRecipe", "false"
  field "quality", $item.quality
  field "stack", $item.stack
  field "SpecialVariable", "0"
  if bigCraftable or item.itemType == "Object":
    # Object-derived fields, in declaration order (Object.cs:352-422).
    field "type", item.objType
    field "canBeSetDown", "true"       # new Object ctor (Object.cs:903)
    field "canBeGrabbed", "true"
    field "isSpawnedObject", "false"
    field "questItem", "false"
    field "isOn", "true"               # vanilla default true (Object.cs:370)
    field "fragility", "0"
    field "price", $item.price
    field "edibility", $item.edibility
    field "bigCraftable", if bigCraftable: "true" else: "false"
    # setOutdoors/setIndoors/isLamp stay false: the big-craftable constructor
    # copies them from Data/BigCraftables (Object.cs:870-873), but the port
    # does not place big craftables yet, so the flags are not modelled.
    field "setOutdoors", "false"
    field "setIndoors", "false"
    field "readyForHarvest", "false"
    field "showNextIndex", "false"
    field "flipped", "false"
    field "isLamp", "false"
    field "minutesUntilReady", "0"
    field "uses", "0"
  result = newXmlTree("Item", children, {XsiTypeAttr: xsiType}.toXmlAttributes)
  # New stacks must carry their enchantments too: syncInventory does not call
  # syncItemNode for a node it just created.
  syncEnchantments(result, item)

proc createQuestNode*(entry: QuestEntry): XmlNode =
  ## Materializes a <Quest xsi:type="..."> node for an entry accepted at
  ## runtime. Field order mirrors a real 1.6 save: the shared Quest fields
  ## first (Quest.cs:47-105), then the concrete subclass fields. Only fields
  ## the port models are written; XmlSerializer fills the rest with defaults,
  ## so a PC client can still read the quest.
  var children: seq[XmlNode]
  proc field(name, value: string) =
    children.add newItemText(name, value)
  field "_currentObjective", entry.objective
  field "_questDescription", entry.description
  field "_questTitle", entry.title
  field "rewardDescription", entry.rewardDescription
  field "accepted", $entry.accepted
  field "completed", $entry.completed
  field "dailyQuest", $entry.dailyQuest
  field "showNew", $entry.showNew
  field "canBeCancelled", $entry.canBeCancelled
  field "destroy", "false"
  field "id", entry.id
  field "moneyReward", $entry.moneyReward
  field "questType", $entry.questType
  field "daysLeft", $entry.daysLeft
  field "dayQuestAccepted", "-1"
  var nextQuests = newElement("nextQuests")
  for next in entry.nextQuests:
    nextQuests.add newItemText("int", next)
  children.add nextQuests
  field "questTitle", entry.title
  case entry.xsiType
  of "ItemHarvestQuest":
    field "itemIndex", entry.itemId
    field "number", $entry.number
  of "SlayMonsterQuest":
    field "monsterName", entry.monsterName
    field "target", (if entry.targetNpc.len > 0: entry.targetNpc else: "null")
    field "numberToKill", $max(1, entry.numberToKill)
    field "reward", "0"
    field "numberKilled", $entry.numberKilled
    field "parts", ""
    field "dialogueparts", ""
    field "objective", ""
    field "ignoreFarmMonsters", "true"
  of "CraftingQuest":
    field "indexToCraft", entry.itemId
  of "ItemDeliveryQuest":
    field "target", entry.targetNpc
    field "item", entry.itemId
    field "number", $entry.number
    field "parts", ""
    field "dialogueparts", ""
    field "objective", ""
  of "GoSomewhereQuest":
    field "whereToGo", entry.whereToGo
  of "HaveBuildingQuest":
    field "buildingType", entry.buildingType
  of "FishingQuest":
    field "target", entry.targetNpc
    field "numberToFish", $max(1, entry.number)
    field "reward", "0"
    field "numberFished", "0"
    field "whichFish", entry.itemId
    field "parts", ""
    field "dialogueparts", ""
    field "objective", ""
  of "SocializeQuest":
    var whoToGreet = newElement("whoToGreet")
    children.add whoToGreet
    field "total", "0"
    field "parts", ""
    field "objective", ""
  of "LostItemQuest":
    field "npcName", entry.targetNpc
    field "locationOfItem", entry.whereToGo
    field "itemIndex", entry.itemId
    field "tileX", $entry.tileX
    field "tileY", $entry.tileY
    field "itemFound", "false"
    field "objective", ""
  else:
    discard
  newXmlTree("Quest", children,
             {XsiTypeAttr: (if entry.xsiType.len > 0: entry.xsiType
                            else: "Quest")}.toXmlAttributes)

proc parseEnchantmentTags*(node: XmlNode): seq[string] =
  ## Reads `<enchantments><BaseEnchantment xsi:type="RubyEnchantment">
  ## <level>2</level></BaseEnchantment></enchantments>` into the same
  ## `enchant:<key>:<level>` tags sim/enchantments carries (Tool.cs:101-102).
  ## Unknown (mod) enchantment types keep their raw type name so a later sync
  ## can see them and leave the node alone.
  if node.isNil or node.kind != xnElement:
    return
  for child in node:
    if child.kind != xnElement:
      continue
    var kindName = xmlType(child)
    if kindName.len == 0:
      kindName = child.tag
    if kindName.endsWith("Enchantment"):
      kindName.setLen(kindName.len - "Enchantment".len)
    if kindName.len == 0:
      continue
    var level = 1
    try:
      level = max(1, parseInt(nodeText(childNamed(child, "level")).strip))
    except ValueError:
      level = 1
    result.add EnchantmentTagPrefix & kindName & ":" & $level

proc syncEnchantments*(node: XmlNode, item: ItemStack) =
  ## Writes the typed enchantment list back into an item node, and only when it
  ## differs from what is already there. Untouched saves therefore keep their
  ## exact bytes, and an unknown mod enchantment is never dropped.
  var desired: seq[string]
  for tag in item.contextTags:
    if tag.startsWith(EnchantmentTagPrefix):
      desired.add tag
  if desired.len > 0 and item.enchantments.len != desired.len:
    # At least one tag names a type this build does not know: preserve it.
    return
  let existing = childNamed(node, "enchantments")
  if existing.isNil:
    if desired.len == 0:
      return
  else:
    if parseEnchantmentTags(existing) == desired:
      return
    for tag in parseEnchantmentTags(existing):
      let key = tag[EnchantmentTagPrefix.len .. ^1].split(':')[0]
      if enchantmentKind(key) == ekNone:
        # A mod enchantment this build cannot rebuild: keep the node.
        return
    for i in 0 ..< node.len:
      if node[i] == existing:
        node.delete(i)
        break
    if desired.len == 0:
      return
  let list = newElement("enchantments")
  for tag in desired:
    let parts = tag[EnchantmentTagPrefix.len .. ^1].split(':')
    if parts.len < 1 or parts[0].len == 0:
      continue
    let child = newElement("BaseEnchantment")
    child.attrs = {XsiTypeAttr: parts[0] & "Enchantment"}.toXmlAttributes
    let level = if parts.len > 1: parts[1] else: "1"
    child.add newItemText("level", level)
    list.add child
  if list.len > 0:
    node.add list

proc syncItemNode*(node: XmlNode, item: ItemStack) =
  discard setChildText(node, "stack", $item.stack)
  if childNamed(node, "quality") != nil:
    discard setChildText(node, "quality", $item.quality)
  if item.waterLeft >= 0:
    if childNamed(node, "WaterLeft") != nil:
      discard setChildText(node, "WaterLeft", $item.waterLeft)
    else:
      node.add newItemText("WaterLeft", $item.waterLeft)
  syncEnchantments(node, item)
