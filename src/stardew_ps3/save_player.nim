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
  ## stacks once planting/harvesting starts producing them.
  ##
  ## S5: field set and order mirror vanilla Object.cs:346-423 + Item.cs:40-82.
  ## Two defaults were previously inverted vs vanilla:
  ##   - canBeSetDown must be false (Object.cs:355-356 NetBool(false)); was true.
  ##   - isOn must be true (Object.cs:370-371 NetBool(true)); was false.
  ## destroyOvernight was being written but is [XmlIgnore] in Object.cs:435-436
  ## (synced via netfields at Object.cs:819, not plain XML); removed here.
  var children: seq[XmlNode]
  proc field(name, value: string) =
    children.add newItemText(name, value)
  # Item base fields (Item.cs:40-82).
  field "isLostItem", "false"
  field "category", "0"
  field "hasBeenInInventory", "false"
  field "name", item.name
  field "parentSheetIndex", item.itemId
  field "itemId", item.itemId
  field "specialItem", "false"
  field "isRecipe", "false"
  field "quality", $item.quality
  field "stack", $item.stack
  field "SpecialVariable", "0"
  if item.itemType == "Object":
    # Object-derived fields, in declaration order (Object.cs:352-422).
    field "type", ""
    field "canBeSetDown", "false"      # vanilla default false (Object.cs:355)
    field "canBeGrabbed", "true"
    field "isSpawnedObject", "false"
    field "questItem", "false"
    field "isOn", "true"               # vanilla default true (Object.cs:370)
    field "fragility", "0"
    field "price", $item.price
    field "edibility", "-300"
    field "bigCraftable", "false"
    field "setOutdoors", "false"
    field "setIndoors", "false"
    field "readyForHarvest", "false"
    field "showNextIndex", "false"
    field "flipped", "false"
    field "isLamp", "false"
    field "minutesUntilReady", "0"
    field "uses", "0"
    # destroyOvernight intentionally omitted: [XmlIgnore], netfield-synced only
    # (Object.cs:435-436, :819).
  newXmlTree("Item", children, {XsiTypeAttr: item.itemType}.toXmlAttributes)

proc syncItemNode*(node: XmlNode, item: ItemStack) =
  discard setChildText(node, "stack", $item.stack)
  if childNamed(node, "quality") != nil:
    discard setChildText(node, "quality", $item.quality)
  if item.waterLeft >= 0:
    if childNamed(node, "WaterLeft") != nil:
      discard setChildText(node, "WaterLeft", $item.waterLeft)
    else:
      node.add newItemText("WaterLeft", $item.waterLeft)
