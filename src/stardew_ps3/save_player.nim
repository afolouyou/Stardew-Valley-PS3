## Player-domain save helpers extracted from save_xml.nim (Wave 0.5 Lane S6).
## Only pure item-node construction/sync lives here; procs that mutate
## SaveDocument state (parseInventory, syncInventory, ensureItemUids) stay in
## the facade so they can reach private fields without dependency inversion.

import std/[options, strutils, xmltree]
import ./save_dom
import ./sim/items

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
  newXmlTree("Item", children, {XsiTypeAttr: xsiType}.toXmlAttributes)

proc syncItemNode*(node: XmlNode, item: ItemStack) =
  discard setChildText(node, "stack", $item.stack)
  if childNamed(node, "quality") != nil:
    discard setChildText(node, "quality", $item.quality)
  if item.waterLeft >= 0:
    if childNamed(node, "WaterLeft") != nil:
      discard setChildText(node, "WaterLeft", $item.waterLeft)
    else:
      node.add newItemText("WaterLeft", $item.waterLeft)
