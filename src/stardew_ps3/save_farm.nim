## Farm-domain save helpers extracted from save_xml.nim (Wave 0.5 Lane S6).
## Pure crop/dirt node construction and the Farm location lookup live here.
## Procs that mutate SaveDocument private state (loadFarm, syncCrop,
## ensureTerrainNodes, loadBuildings, loadFurniture) stay in the facade so they
## can reach farmNode/terrainNode/dirtNodes/cropNodes without dependency
## inversion. This split reduces the facade by ~120 lines while preserving the
## byte-for-byte round-trip invariant.

import std/[options, strutils, strtabs, xmltree]
import ./save_dom
import ./save_player
import ./sim/[animals, crops, fishing, items, machines, model, placement,
             tappers, terrain_features]

proc findFarm*(root: XmlNode): XmlNode =
  let locations = childNamed(root, "locations")
  if locations.isNil:
    return nil
  for location in locations:
    if location.kind != xnElement:
      continue
    if nodeText(childNamed(location, "name")) == "Farm" or
       location.xmlType == "Farm":
      return location

proc parseCrop*(node: XmlNode, uid: int): Option[CropState] =
  if node.isNil or node.kind != xnElement:
    return none(CropState)
  var crop = CropState(
    uid: uid,
    phaseToShow: -1,
    overrideTexturePath: "",
    whichForageCrop: "",
    regrowDays: -1,
    needsWatering: true
  )
  let phaseDays = childNamed(node, "phaseDays")
  if not phaseDays.isNil:
    for child in phaseDays:
      if child.kind == xnElement and child.tag == "int":
        crop.phaseDays.add parseIntOr(child, 0)
  crop.rowInSpriteSheet = parseIntOr(childNamed(node, "rowInSpriteSheet"), 0)
  crop.phaseToShow = parseIntOr(childNamed(node, "phaseToShow"), -1)
  crop.currentPhase = parseIntOr(childNamed(node, "currentPhase"), 0)
  crop.harvestItemId = nodeText(childNamed(node, "indexOfHarvest"))
  crop.dayOfCurrentPhase = parseIntOr(childNamed(node, "dayOfCurrentPhase"), 0)
  crop.fullyGrown = save_dom.parseBool(nodeText(childNamed(node, "fullGrown")))
  crop.raisedSeeds = save_dom.parseBool(nodeText(childNamed(node, "raisedSeeds")))
  crop.programColored = save_dom.parseBool(nodeText(childNamed(node, "programColored")))
  crop.dead = save_dom.parseBool(nodeText(childNamed(node, "dead")))
  crop.forageCrop = save_dom.parseBool(nodeText(childNamed(node, "forageCrop")))
  crop.seedIndex = nodeText(childNamed(node, "seedIndex"))
  crop.overrideTexturePath = nodeText(childNamed(node, "overrideTexturePath"))
  crop.whichForageCrop = nodeText(childNamed(node, "whichForageCrop"))
  crop.replaceWithObjectOnFullGrown =
    nodeText(childNamed(node, "overrideHarvestItemId"))
  some(crop)

proc createCropNode*(crop: CropState): XmlNode =
  var children: seq[XmlNode]
  let phaseDays = newElement("phaseDays")
  for days in crop.phaseDays:
    phaseDays.add newIntText("int", days)
  children.add phaseDays
  children.add newIntText("rowInSpriteSheet", crop.rowInSpriteSheet)
  children.add newIntText("phaseToShow", crop.phaseToShow)
  children.add newIntText("currentPhase", crop.currentPhase)
  children.add newItemText("indexOfHarvest", crop.harvestItemId)
  children.add newIntText("dayOfCurrentPhase", crop.dayOfCurrentPhase)
  if crop.whichForageCrop.len > 0:
    children.add newItemText("whichForageCrop", crop.whichForageCrop)
  if crop.replaceWithObjectOnFullGrown.len > 0:
    children.add newItemText("overrideHarvestItemId",
                             crop.replaceWithObjectOnFullGrown)
  let tint = newElement("tintColor")
  tint.add newIntText("B", 0)
  tint.add newIntText("G", 0)
  tint.add newIntText("R", 0)
  tint.add newIntText("A", 0)
  tint.add newIntText("PackedValue", 0)
  children.add tint
  children.add newItemText("flip", $crop.flip)
  children.add newItemText("fullGrown", $crop.fullyGrown)
  children.add newItemText("raisedSeeds", $crop.raisedSeeds)
  children.add newItemText("programColored", $crop.programColored)
  children.add newItemText("dead", $crop.dead)
  children.add newItemText("forageCrop", $crop.forageCrop)
  children.add newItemText("seedIndex", crop.seedIndex)
  if crop.overrideTexturePath.len > 0:
    children.add newItemText("overrideTexturePath", crop.overrideTexturePath)
  newXmlTree("crop", children)

proc createObjectNode*(obj: MapObjectState): XmlNode =
  ## XmlSerializer shape vanilla writes for a simple Object
  ## (Object.cs:700-810 field order, constructor defaults at :880-945), plus
  ## the Fence fields (Fence.cs:64-82) and Torch.isOn (Torch.cs:11-19). The
  ## save loader only reads the fields it types back, but the full payload
  ## keeps the file loadable by the PC client too.
  let sprite = int(parseIntOrZero(obj.spriteIndex))
  let fragility = if obj.name == "Weeds" or obj.name == "Twig": 2 else: 0
  let isFence = obj.kind == pkFence or obj.kind == pkGate
  let objectType =
    if isFence or obj.kind == pkTorch or obj.kind == pkSprinkler: "Crafting"
    else: "Litter"
  var children: seq[XmlNode]
  children.add newItemText("isLostItem", "false")
  children.add newIntText("category", obj.category)
  children.add newItemText("hasBeenInInventory", "false")
  children.add newItemText("name", obj.name)
  children.add newIntText("parentSheetIndex", sprite)
  children.add newItemText("itemId", obj.itemId)
  children.add newItemText("specialItem", "false")
  children.add newItemText("isRecipe", "false")
  children.add newIntText("quality", 0)
  children.add newIntText("stack", 1)
  children.add newIntText("SpecialVariable", 0)
  let tileLocation = newElement("tileLocation")
  tileLocation.add newIntText("X", obj.tileX)
  tileLocation.add newIntText("Y", obj.tileY)
  children.add tileLocation
  children.add newIntText("owner", 0)
  children.add newItemText("type", objectType)
  children.add newItemText("canBeSetDown", "true")
  children.add newItemText("canBeGrabbed", "true")
  children.add newItemText("isSpawnedObject", "false")
  children.add newItemText("questItem", "false")
  children.add newItemText("isOn", $obj.isOn)
  children.add newIntText("fragility", fragility)
  children.add newIntText("price", obj.price)
  children.add newIntText("edibility", -300)
  children.add newItemText("bigCraftable", $obj.bigCraftable)
  children.add newItemText("setOutdoors", $obj.bigCraftable)
  children.add newItemText("setIndoors", "false")
  children.add newItemText("readyForHarvest", "false")
  children.add newItemText("showNextIndex", "false")
  children.add newItemText("flipped", $obj.flipped)
  children.add newItemText("isLamp", "false")
  children.add newIntText("minutesUntilReady", obj.health)
  if isFence:
    children.add newItemText("health", $obj.fenceHealth)
    children.add newItemText("maxHealth", $obj.fenceMaxHealth)
    children.add newIntText("gatePosition",
      if obj.kind == pkGate: GateOpenedPosition else: GateClosedPosition)
    children.add newItemText("isGate", $(obj.kind == pkGate))
  let box = newElement("boundingBox")
  box.add newIntText("X", obj.tileX * 64)
  box.add newIntText("Y", obj.tileY * 64)
  box.add newIntText("Width", 64)
  box.add newIntText("Height", 64)
  let location = newElement("Location")
  location.add newIntText("X", obj.tileX * 64)
  location.add newIntText("Y", obj.tileY * 64)
  box.add location
  let size = newElement("Size")
  size.add newIntText("X", 64)
  size.add newIntText("Y", 64)
  box.add size
  children.add box
  let scale = newElement("scale")
  scale.add newIntText("X", 0)
  scale.add newIntText("Y", 0)
  children.add scale
  children.add newIntText("uses", 0)
  # destroyOvernight intentionally omitted: [XmlIgnore] in Object.cs:435-436
  # (netfield-synced at :819, never plain XML). save_player.createItemNode
  # follows the same rule for player-created items.
  let objectNode = newXmlTree("Object", children)
  let key = newElement("key")
  let vector = newElement("Vector2")
  vector.add newIntText("X", obj.tileX)
  vector.add newIntText("Y", obj.tileY)
  key.add vector
  let value = newElement("value")
  value.add objectNode
  let item = newElement("item")
  item.add key
  item.add value
  item

# --- terrain features -------------------------------------------------------

proc createTreeFeatureNode*(tree: TreeState): XmlNode =
  ## A brand-new Tree <item> for a tree grown at runtime (Tree seed spread,
  ## Tree.cs:929-939). Field order follows the vanilla XmlSerializer shape for
  ## the fields the port owns; the port's loader reads them back by name.
  var children: seq[XmlNode]
  children.add newIntText("growthStage", tree.growthStage)
  let healthText =
    if tree.health == float(int(tree.health)): $int(tree.health)
    else: $tree.health
  children.add newItemText("health", healthText)
  children.add newItemText("treeType", tree.treeType)
  children.add newItemText("stump", $tree.stump)
  children.add newItemText("tapped", $tree.tapped)
  children.add newItemText("fertilized", $tree.fertilized)
  children.add newItemText("hasSeed", $tree.hasSeed)
  children.add newItemText("hasMoss", $tree.hasMoss)
  let feature = newXmlTree("TerrainFeature", children,
                           {XsiTypeAttr: "Tree"}.toXmlAttributes)
  let key = newElement("key")
  let vector = newElement("Vector2")
  vector.add newIntText("X", tree.tileX)
  vector.add newIntText("Y", tree.tileY)
  key.add vector
  let value = newElement("value")
  value.add feature
  let item = newElement("item")
  item.add key
  item.add value
  item

# --- Processing machines -----------------------------------------------------
# A machine is a plain Object: `bigCraftable` true, heldObject/readyForHarvest/
# minutesUntilReady are the vanilla fields (Object.cs:391-415). The Farm
# <objects> dictionary stores it under the tile key exactly like litter, so the
# same <item><key><Vector2>/<value><Object> shape is used here.

proc parseMachineItemNode(node: XmlNode): Option[ItemStack] =
  ## Fields read back from a heldObject/lastInputItem child. Unknown children
  ## are left in the DOM; only what the sim reads is typed.
  if node.isNil or node.kind != xnElement:
    return none(ItemStack)
  if not node.attrs.isNil and node.attrs.hasKey("xsi:nil") and
     save_dom.parseBool(node.attrs["xsi:nil"]):
    return none(ItemStack)
  var item = initItemStack("Object", nodeText(childNamed(node, "itemId")),
                           parseIntOr(childNamed(node, "stack"), 1))
  item.name = nodeText(childNamed(node, "name"))
  item.category = parseIntOr(childNamed(node, "category"), 0)
  item.price = parseIntOr(childNamed(node, "price"), 0)
  item.quality = parseIntOr(childNamed(node, "quality"), 0)
  item.objType = nodeText(childNamed(node, "type"))
  item.edibility = parseIntOr(childNamed(node, "edibility"), -300)
  item.spriteIndex = parseIntOr(childNamed(node, "parentSheetIndex"), -1)
  item.preserve = nodeText(childNamed(node, "preserve")).strip
  item.preservedParentSheetIndex =
    nodeText(childNamed(node, "preservedParentSheetIndex"))
  some(item)

proc parseMachineObject*(node: XmlNode, tileX, tileY: int): Option[MachineState] =
  ## Typed view of one machine Object from a Farm <objects> entry. Returns none
  ## for every other object (litter, chests, Cask, unknown ids), which keep
  ## their original DOM node untouched.
  if node.isNil or node.kind != xnElement or node.tag != "Object":
    return none(MachineState)
  if not save_dom.parseBool(nodeText(childNamed(node, "bigCraftable"))):
    return none(MachineState)
  var itemId = nodeText(childNamed(node, "itemId"))
  if itemId.len == 0:
    itemId = nodeText(childNamed(node, "parentSheetIndex"))
  let kind = machineKindForBigCraftable(itemId)
  if kind.isNone:
    return none(MachineState)
  var machine = initMachine(kind.get, tileX, tileY)
  let name = nodeText(childNamed(node, "name"))
  if name.len > 0:
    machine.name = name
  let sprite = childNamed(node, "parentSheetIndex")
  if not sprite.isNil:
    machine.spriteIndex = parseIntOr(sprite, machine.spriteIndex)
  let price = childNamed(node, "price")
  if not price.isNil:
    machine.price = parseIntOr(price, machine.price)
  machine.minutesUntilReady = parseIntOr(childNamed(node, "minutesUntilReady"), 0)
  machine.readyForHarvest =
    save_dom.parseBool(nodeText(childNamed(node, "readyForHarvest")))
  machine.showNextIndex =
    save_dom.parseBool(nodeText(childNamed(node, "showNextIndex")))
  machine.flipped = save_dom.parseBool(nodeText(childNamed(node, "flipped")))
  machine.heldObject = parseMachineItemNode(childNamed(node, "heldObject"))
  machine.lastOutputRuleId = nodeText(childNamed(node, "lastOutputRuleId"))
  machine.lastInputItem = parseMachineItemNode(childNamed(node, "lastInputItem"))
  some(machine)

proc setOrAddText(parent: XmlNode, tag, value: string) =
  ## DOM-preserving write: only owned tags change, existing text nodes are
  ## edited in place and unknown siblings keep their order and bytes.
  if childNamed(parent, tag).isNil:
    parent.add newItemText(tag, value)
  else:
    discard setChildText(parent, tag, value)

proc removeChildNamed(parent: XmlNode, tag: string) =
  var index = 0
  while index < parent.len:
    if parent[index].kind == xnElement and parent[index].tag == tag:
      parent.delete(index)
      return
    inc index

proc itemNodeWithTag(item: ItemStack, tag: string): XmlNode =
  ## createItemNode writes <Item>; the machine fields are nested item payloads
  ## (heldObject/lastInputItem). No xsi:type: vanilla's declared property type
  ## is Object and an Object held value adds no type attribute.
  let source = createItemNode(item)
  var children: seq[XmlNode]
  for child in source:
    children.add child
  newXmlTree(tag, children)

proc syncMachineItemNode(node: XmlNode, item: ItemStack) =
  setOrAddText(node, "name", item.name)
  setOrAddText(node, "itemId", item.itemId)
  if item.spriteIndex >= 0:
    setOrAddText(node, "parentSheetIndex", $item.spriteIndex)
  setOrAddText(node, "category", $item.category)
  setOrAddText(node, "stack", $item.stack)
  setOrAddText(node, "quality", $item.quality)
  setOrAddText(node, "price", $item.price)
  setOrAddText(node, "edibility", $item.edibility)
  if item.preserve.len > 0:
    setOrAddText(node, "preserve", item.preserve)
  if item.preservedParentSheetIndex.len > 0:
    setOrAddText(node, "preservedParentSheetIndex",
                 item.preservedParentSheetIndex)

proc syncOptionalItem(parent: XmlNode, tag: string, item: Option[ItemStack]) =
  let existing = childNamed(parent, tag)
  if item.isNone:
    if not existing.isNil:
      removeChildNamed(parent, tag)
    return
  if existing.isNil:
    parent.add itemNodeWithTag(item.get, tag)
  else:
    syncMachineItemNode(existing, item.get)

proc parseTapperObject*(node: XmlNode, tileX, tileY: int): Option[TapperState] =
  ## Typed view of a placed Tapper/Heavy Tapper Object (itemId 105/264). Its
  ## heldObject/readyForHarvest/minutesUntilReady fields are the ordinary
  ## Object ones (Object.cs:391-415), set by Tree.UpdateTapperProduct
  ## (Tree.cs:1347-1373).
  if node.isNil or node.kind != xnElement or node.tag != "Object":
    return none(TapperState)
  var itemId = nodeText(childNamed(node, "itemId"))
  if itemId.len == 0:
    itemId = nodeText(childNamed(node, "parentSheetIndex"))
  if not isTapperId(itemId):
    return none(TapperState)
  var tapper = TapperState(
    tileX: tileX, tileY: tileY, itemId: itemId,
    minutesUntilReady: parseIntOr(childNamed(node, "minutesUntilReady"), 0),
    readyForHarvest:
      save_dom.parseBool(nodeText(childNamed(node, "readyForHarvest"))))
  let held = parseMachineItemNode(childNamed(node, "heldObject"))
  if held.isSome:
    tapper.heldItemId = held.get.itemId
    tapper.heldCount = held.get.stack
  some(tapper)

proc syncTapperObject*(node: XmlNode, tapper: TapperState) =
  ## Write the tapper's typed state back into its original <Object> node,
  ## touching only the three owned fields so unknown children (boundingBox,
  ## scale, modData, ...) keep their bytes.
  if node.isNil or node.kind != xnElement:
    return
  setOrAddText(node, "minutesUntilReady", $tapper.minutesUntilReady)
  setOrAddText(node, "readyForHarvest", $tapper.readyForHarvest)
  let held =
    if tapper.heldItemId.len > 0:
      some(ItemStack(itemType: "Object", itemId: tapper.heldItemId,
                     stack: tapper.heldCount))
    else:
      none(ItemStack)
  # Skip the write when the DOM already matches, so an untouched tapper keeps
  # its exact bytes.
  let current = parseMachineItemNode(childNamed(node, "heldObject"))
  let unchanged =
    (current.isNone and held.isNone) or
    (current.isSome and held.isSome and
     current.get.itemId == held.get.itemId and
     current.get.stack == held.get.stack)
  if not unchanged:
    syncOptionalItem(node, "heldObject", held)

proc syncMachineObject*(node: XmlNode, machine: MachineState) =
  ## Write a machine's state back into its original <Object> node. Only the
  ## fields this cut owns are touched; unknown elements/attributes and the
  ## unknown sub-fields of the held item survive (the node is never replaced).
  if node.isNil or node.kind != xnElement:
    return
  setOrAddText(node, "name", machine.name)
  setOrAddText(node, "parentSheetIndex", $machine.spriteIndex)
  setOrAddText(node, "itemId", machine.kind.machineBigCraftableId)
  setOrAddText(node, "bigCraftable", "true")
  setOrAddText(node, "price", $machine.price)
  setOrAddText(node, "readyForHarvest", $machine.readyForHarvest)
  setOrAddText(node, "showNextIndex", $machine.showNextIndex)
  setOrAddText(node, "flipped", $machine.flipped)
  setOrAddText(node, "minutesUntilReady", $machine.minutesUntilReady)
  setOrAddText(node, "lastOutputRuleId", machine.lastOutputRuleId)
  syncOptionalItem(node, "heldObject", machine.heldObject)
  syncOptionalItem(node, "lastInputItem", machine.lastInputItem)

proc createMachineObjectNode*(machine: MachineState): XmlNode =
  ## New Farm <objects> entry for a placed machine. Field order mirrors the
  ## vanilla XmlSerializer order seen in real 1.6 saves (Object.cs:346-423) and
  ## the Data/BigCraftables payload (type Crafting, category -9, outdoors and
  ## indoors allowed, fragility 0, IsLamp false).
  var children: seq[XmlNode]
  children.add newItemText("isLostItem", "false")
  children.add newIntText("category", MachineCategory)
  children.add newItemText("hasBeenInInventory", "false")
  children.add newItemText("name", machine.name)
  children.add newIntText("parentSheetIndex", machine.spriteIndex)
  children.add newItemText("itemId", machine.kind.machineBigCraftableId)
  children.add newItemText("specialItem", "false")
  children.add newItemText("isRecipe", "false")
  children.add newIntText("quality", 0)
  children.add newIntText("stack", 1)
  children.add newIntText("SpecialVariable", 0)
  let tileLocation = newElement("tileLocation")
  tileLocation.add newIntText("X", machine.tileX)
  tileLocation.add newIntText("Y", machine.tileY)
  children.add tileLocation
  children.add newIntText("owner", 0)
  children.add newItemText("type", "Crafting")
  children.add newItemText("canBeSetDown", "true")
  children.add newItemText("canBeGrabbed", "true")
  children.add newItemText("isSpawnedObject", "false")
  children.add newItemText("questItem", "false")
  children.add newItemText("isOn", "true")
  children.add newIntText("fragility", 0)
  children.add newIntText("price", machine.price)
  children.add newIntText("edibility", -300)
  children.add newItemText("bigCraftable", "true")
  children.add newItemText("setOutdoors", "true")
  children.add newItemText("setIndoors", "true")
  children.add newItemText("readyForHarvest", $machine.readyForHarvest)
  children.add newItemText("showNextIndex", $machine.showNextIndex)
  children.add newItemText("flipped", $machine.flipped)
  children.add newItemText("isLamp", "false")
  if machine.heldObject.isSome:
    children.add itemNodeWithTag(machine.heldObject.get, "heldObject")
  if machine.lastOutputRuleId.len > 0:
    children.add newItemText("lastOutputRuleId", machine.lastOutputRuleId)
  if machine.lastInputItem.isSome:
    children.add itemNodeWithTag(machine.lastInputItem.get, "lastInputItem")
  children.add newIntText("minutesUntilReady", machine.minutesUntilReady)
  let box = newElement("boundingBox")
  box.add newIntText("X", machine.tileX * 64)
  box.add newIntText("Y", machine.tileY * 64)
  box.add newIntText("Width", 64)
  box.add newIntText("Height", 64)
  let location = newElement("Location")
  location.add newIntText("X", machine.tileX * 64)
  location.add newIntText("Y", machine.tileY * 64)
  box.add location
  let size = newElement("Size")
  size.add newIntText("X", 64)
  size.add newIntText("Y", 64)
  box.add size
  children.add box
  let scale = newElement("scale")
  scale.add newIntText("X", 0)
  scale.add newIntText("Y", 0)
  children.add scale
  children.add newIntText("uses", 0)
  let objectNode = newXmlTree("Object", children)
  let key = newElement("key")
  let vector = newElement("Vector2")
  vector.add newIntText("X", machine.tileX)
  vector.add newIntText("Y", machine.tileY)
  key.add vector
  let value = newElement("value")
  value.add objectNode
  let item = newElement("item")
  item.add key
  item.add value
  item

proc createDirtNode*(dirt: HoeDirtState,
                     cropNode: XmlNode): tuple[item, feature: XmlNode] =
  var children: seq[XmlNode]
  children.add newIntText("state", dirt.state)
  if dirt.fertilizer.len > 0:
    children.add newItemText("fertilizer", dirt.fertilizer)
  let tile = newElement("Tile")
  tile.add newIntText("X", dirt.tileX)
  tile.add newIntText("Y", dirt.tileY)
  children.add tile
  if not cropNode.isNil:
    children.add cropNode
  let feature = newXmlTree("TerrainFeature", children,
                           {XsiTypeAttr: "HoeDirt"}.toXmlAttributes)
  let key = newElement("key")
  let vector = newElement("Vector2")
  vector.add newIntText("X", dirt.tileX)
  vector.add newIntText("Y", dirt.tileY)
  key.add vector
  let value = newElement("value")
  value.add feature
  let item = newElement("item")
  item.add key
  item.add value
  (item, feature)

# --- Crab Pots ---------------------------------------------------------------
# CrabPot is a plain Object with bigCraftable=true and itemId 710
# (CrabPot.cs:59). The vanilla fields the port owns are bait (CrabPot.cs:20),
# heldObject and readyForHarvest (Object.cs:391-415). Everything else stays in
# the DOM.

proc crabPotPayload(node: XmlNode): XmlNode =
  ## NetRef fields may serialize the Object flat or nested one level down;
  ## accept both so a real save and the port's own writer round-trip.
  if node.isNil:
    return nil
  if not childNamed(node, "itemId").isNil:
    return node
  for child in node:
    if child.kind == xnElement and child.tag == "Object":
      return child
  node

proc parseCrabPotObject*(node: XmlNode, location: string,
                         tileX, tileY: int): Option[CrabPotState] =
  ## Typed view of one <Object> entry that is a CrabPot. Returns none for every
  ## other object so unknown entries keep their untouched DOM node.
  if node.isNil or node.kind != xnElement or node.tag != "Object":
    return none(CrabPotState)
  if not save_dom.parseBool(nodeText(childNamed(node, "bigCraftable"))):
    return none(CrabPotState)
  var itemId = nodeText(childNamed(node, "itemId"))
  if itemId.len == 0:
    itemId = nodeText(childNamed(node, "parentSheetIndex"))
  if itemId != CrabPotItemId:
    return none(CrabPotState)
  var pot = initCrabPot(location, tileX, tileY)
  pot.readyForHarvest =
    save_dom.parseBool(nodeText(childNamed(node, "readyForHarvest")))
  let held = parseMachineItemNode(crabPotPayload(childNamed(node, "heldObject")))
  if held.isSome:
    pot.items.slots[0] = held
  let bait = parseMachineItemNode(crabPotPayload(childNamed(node, "bait")))
  if bait.isSome:
    pot.baitId = bait.get.qualifiedId
    pot.baitPreserve = bait.get.preservedParentSheetIndex
  some(pot)

proc syncCrabPotObject*(node: XmlNode, pot: CrabPotState) =
  ## Write back only the fields the model owns; unknown elements, attributes
  ## and the rest of the Object stay verbatim (same discipline as machines).
  if node.isNil or node.kind != xnElement:
    return
  setOrAddText(node, "readyForHarvest", $pot.readyForHarvest)
  syncOptionalItem(node, "heldObject", pot.items.slots[0])
  var bait: Option[ItemStack]
  if pot.baitId.len > 0:
    var baitItem = initItemStack("Object", bareItemId(pot.baitId), 1)
    baitItem.preservedParentSheetIndex = pot.baitPreserve
    bait = some(baitItem)
  syncOptionalItem(node, "bait", bait)

proc createCrabPotObjectNode*(pot: CrabPotState): XmlNode =
  ## New <objects> entry for a placed Crab Pot, in the XmlSerializer shape of
  ## <item><key><Vector2/></key><value><Object/></value></item>. Field order
  ## follows Object.cs:346-423 with the CrabPot payload (CrabPot.cs:15-22).
  var children: seq[XmlNode]
  children.add newItemText("isLostItem", "false")
  children.add newIntText("category", -9)
  children.add newItemText("hasBeenInInventory", "false")
  children.add newItemText("name", "Crab Pot")
  children.add newIntText("parentSheetIndex", 710)
  children.add newItemText("itemId", CrabPotItemId)
  children.add newItemText("specialItem", "false")
  children.add newItemText("isRecipe", "false")
  children.add newIntText("quality", 0)
  children.add newIntText("stack", 1)
  children.add newIntText("SpecialVariable", 0)
  let tileLocation = newElement("tileLocation")
  tileLocation.add newIntText("X", pot.tileX)
  tileLocation.add newIntText("Y", pot.tileY)
  children.add tileLocation
  children.add newIntText("owner", 0)
  children.add newItemText("type", "interactive")
  children.add newItemText("canBeSetDown", "true")
  children.add newItemText("canBeGrabbed", "false")
  children.add newItemText("isSpawnedObject", "false")
  children.add newItemText("questItem", "false")
  children.add newItemText("isOn", "true")
  children.add newIntText("fragility", 0)
  children.add newIntText("price", 0)
  children.add newIntText("edibility", -300)
  children.add newItemText("bigCraftable", "true")
  children.add newItemText("setOutdoors", "true")
  children.add newItemText("setIndoors", "false")
  children.add newItemText("readyForHarvest", $pot.readyForHarvest)
  children.add newItemText("showNextIndex", "false")
  children.add newItemText("flipped", "false")
  children.add newItemText("isLamp", "false")
  var bait: Option[ItemStack]
  if pot.baitId.len > 0:
    var baitItem = initItemStack("Object", bareItemId(pot.baitId), 1)
    baitItem.preservedParentSheetIndex = pot.baitPreserve
    bait = some(baitItem)
  if pot.items.slots.len > 0 and pot.items.slots[0].isSome:
    children.add itemNodeWithTag(pot.items.slots[0].get, "heldObject")
  if bait.isSome:
    children.add itemNodeWithTag(bait.get, "bait")
  children.add newIntText("minutesUntilReady", 0)
  let box = newElement("boundingBox")
  box.add newIntText("X", pot.tileX * 64)
  box.add newIntText("Y", pot.tileY * 64)
  box.add newIntText("Width", 64)
  box.add newIntText("Height", 64)
  let boxLocation = newElement("Location")
  boxLocation.add newIntText("X", pot.tileX * 64)
  boxLocation.add newIntText("Y", pot.tileY * 64)
  box.add boxLocation
  let boxSize = newElement("Size")
  boxSize.add newIntText("X", 64)
  boxSize.add newIntText("Y", 64)
  box.add boxSize
  children.add box
  let scale = newElement("scale")
  scale.add newIntText("X", 0)
  scale.add newIntText("Y", 0)
  children.add scale
  children.add newIntText("uses", 0)
  let direction = newElement("directionOffset")
  direction.add newIntText("X", pot.offsetX)
  direction.add newIntText("Y", pot.offsetY)
  children.add direction
  let objectNode = newXmlTree("Object", children)
  let key = newElement("key")
  let vector = newElement("Vector2")
  vector.add newIntText("X", pot.tileX)
  vector.add newIntText("Y", pot.tileY)
  key.add vector
  let value = newElement("value")
  value.add objectNode
  let item = newElement("item")
  item.add key
  item.add value
  item

# --- buildings and farm animals ---------------------------------------------
# Building's XmlSerializer field order is the declaration order in
# Building.cs:38-164; FarmAnimal's is FarmAnimal.cs:77-156. New nodes only:
# an existing node is always edited in place by save_xml so unknown fields,
# attributes and ordering survive.

proc createAnimalNode*(animal: AnimalState): XmlNode =
  ## One <item><key><long>id</long></key><value><FarmAnimal> entry
  ## (GameLocation.cs:190-191, serialized dictionary shape).
  var fields: seq[XmlNode]
  fields.add newItemText("currentProduce", animal.currentProduce)
  fields.add newIntText("friendshipTowardFarmer", animal.friendship)
  fields.add newItemText("skinID", "")
  fields.add newIntText("age", animal.age)
  fields.add newIntText("daysOwned", animal.daysOwned)
  fields.add newIntText("health", animal.health)
  fields.add newIntText("produceQuality", animal.produceQuality)
  fields.add newIntText("daysSinceLastLay", animal.daysSinceLastLay)
  fields.add newIntText("happiness", animal.happiness)
  fields.add newIntText("fullness", animal.fullness)
  fields.add newItemText("wasAutoPet", $animal.wasAutoPet)
  fields.add newItemText("wasPet", $animal.wasPet)
  fields.add newItemText("allowReproduction", $animal.allowReproduction)
  if animal.name.len > 0:
    fields.add newItemText("name", animal.name)
  fields.add newItemText("type", animal.kind.typeName)
  fields.add newItemText("buildingTypeILiveIn", "")
  fields.add newIntText("myID", animal.id)
  fields.add newIntText("ownerID", int(animal.ownerId))
  fields.add newIntText("parentId", -1)
  fields.add newItemText("hasEatenAnimalCracker", "false")
  fields.add newIntText("moodMessage", animal.moodMessage)
  fields.add newItemText("isEating", "false")
  let animalNode = newXmlTree("FarmAnimal", fields)
  let key = newElement("key")
  key.add newIntText("long", animal.id)
  let value = newElement("value")
  value.add animalNode
  let item = newElement("item")
  item.add key
  item.add value
  item

proc createBuildingNode*(building: BuildingState, guid: string): XmlNode =
  ## A new <Building> with the vanilla field order. Interior locations are
  ## minimal AnimalHouse-shaped GameLocations: the port's own loader is the
  ## consumer, and every field it does not own stays absent rather than
  ## fabricated with a wrong value.
  var children: seq[XmlNode]
  children.add newItemText("id", guid)
  children.add newItemText("skinId", building.skinId)
  if building.indoorsName.len > 0:
    var indoorsChildren: seq[XmlNode]
    indoorsChildren.add newItemText("name", building.indoorsName)
    let animalsNode = newElement("animals")
    for animal in building.animals:
      animalsNode.add createAnimalNode(animal)
    indoorsChildren.add animalsNode
    let indoors = newXmlTree("GameLocation", indoorsChildren,
      {XsiTypeAttr: "AnimalHouse"}.toXmlAttributes)
    let indoorsWrap = newElement("indoors")
    indoorsWrap.add indoors
    children.add indoorsWrap
  children.add newItemText("nonInstancedIndoorsName", "")
  children.add newIntText("tileX", building.tileX)
  children.add newIntText("tileY", building.tileY)
  children.add newIntText("tilesWide", building.tilesWide)
  children.add newIntText("tilesHigh", building.tilesHigh)
  children.add newIntText("maxOccupants", building.maxOccupants)
  children.add newIntText("currentOccupants", building.animals.len)
  children.add newIntText("daysOfConstructionLeft",
                          building.daysOfConstructionLeft)
  children.add newIntText("daysUntilUpgrade", building.daysUntilUpgrade)
  children.add newItemText("upgradeName", building.upgradeName)
  children.add newItemText("buildingType", building.buildingType)
  children.add newIntText("hayCapacity", building.hayCapacity)
  let humanDoor = newElement("humanDoor")
  humanDoor.add newIntText("X", building.humanDoorX)
  humanDoor.add newIntText("Y", building.humanDoorY)
  children.add humanDoor
  let animalDoor = newElement("animalDoor")
  animalDoor.add newIntText("X", building.animalDoorX)
  animalDoor.add newIntText("Y", building.animalDoorY)
  children.add animalDoor
  children.add newItemText("animalDoorOpen", $building.animalDoorOpen)
  children.add newItemText("animalDoorOpenAmount", $building.animalDoorOpenAmount)
  children.add newItemText("magical", $building.magical)
  children.add newItemText("fadeWhenPlayerIsBehind", "true")
  children.add newIntText("owner", int(building.owner))
  children.add newIntText("newConstructionTimer", 0)
  children.add newElement("modData")
  newXmlTree("Building", children,
             {XsiTypeAttr: building.buildingType}.toXmlAttributes)
