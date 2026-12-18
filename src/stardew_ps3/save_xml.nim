## Save XML boundary for the MVP. The complete XML tree is retained, including
## nodes the port does not understand. Untouched documents return byte-for-byte
## source XML; typed mutations edit only their own nodes, then serialize the
## retained tree so unknown elements and attributes survive.

import std/[algorithm, options, sets, strutils, strtabs, tables, xmlparser, xmltree]
import ./[save_dom, save_farm, save_player]
import ./sim/[animals, calendar, community_center, crops, equipment, forage,
                 items, mines, model, resources, special_orders,
                 terrain_features]

# Re-export the pure XML helpers so existing callers that import only
# stardew_ps3/save_xml still see nodeText/childNamed/setChildText/etc. through
# this module's namespace after the Wave 0.5 S6 split.
export save_dom

type
  SaveSummary* = object
    farmerName*: string
    money*: int64
    currentLocation*: string
    ## Derived from lastSleepLocation -> disconnectLocation -> homeLocation.
    ## Farmer.currentLocation is [XmlIgnore] in vanilla (never persisted);
    ## see S1 below and Farmer.cs:907-917.
    uniqueIDForThisGame*: uint64
    latestID*: int64
    gameVersion*: string
    dayOfMonth*: int
    season*: string
    year*: int

  SaveDocument* = ref object
    root*: XmlNode
    originalXml*: string
    state*: GameSave
    dirty*: bool
    initialState: GameSave
    prolog: string
    playerNode: XmlNode
    itemsNode: XmlNode
    shippingBinNode: XmlNode
    farmNode: XmlNode
    terrainNode: XmlNode
    # Farm <objects>: typed Paths-layer litter plus the exact <item> nodes it
    # came from, keyed by tile. Cleared litter deletes its node; every other
    # object (chests, machines, forage) stays in the DOM untouched.
    objectsNode: XmlNode
    objectNodes: Table[(int, int), XmlNode]
    # Farm machines (Furnace/Keg/Preserves Jar): typed MachineState plus the
    # original <value><Object> node so sync edits only owned fields and keeps
    # unknown machine/held-item XML. Tile-keyed like objectNodes.
    machineNodes: Table[(int, int), XmlNode]
    nextUid: int
    itemNodes: Table[int, XmlNode]
    # <FarmAnimal> nodes inside each Building's <indoors>, keyed by myID.
    # syncAnimals edits only the typed fields, so unknown animal fields and
    # the rest of the interior stay verbatim.
    animalNodes: Table[int, XmlNode]
    # Original <Building> nodes in document order, so syncBuildings can edit
    # them in place, append new ones and drop demolished ones while keeping
    # every unknown field.
    buildingNodes: seq[XmlNode]
    nextBuildingSerial: int
    cropNodes: Table[int, XmlNode]
    dirtNodes: Table[int, XmlNode]
    # Tree/Grass/Bush <item> nodes keyed by tile, so a chopped feature can
    # delete exactly its own node and a grown tree can update its fields
    # without touching unknown children.
    terrainFeatureNodes: Table[(int, int), XmlNode]
    # Spawned forage <Object> nodes keyed by tile: on load they become typed
    # ForageState so they can be picked up after a reload, and picking one
    # removes exactly its node. Other untyped objects stay in the DOM.
    forageNodes: Table[(int, int), XmlNode]
    # Player fishing state: <fishCaught> dictionary and <experiencePoints>
    # array, captured at load so sync edits only owned fields.
    fishCaughtNode: XmlNode
    experienceNode: XmlNode
    # Mail containers (Farmer.cs:253-259, serialized :2125-2127). Retained so
    # sync rewrites only these nodes and leaves every other player field alone.
    mailReceivedNode: XmlNode
    mailForTomorrowNode: XmlNode
    mailboxNode: XmlNode
    # <questLog> plus one retained <Quest> node per typed entry, so sync edits
    # only owned fields (and removes only entries the day pass expired).
    questLogNode: XmlNode
    questNodes: Table[string, XmlNode]
    # FarmerTeam.specialOrders (FarmerTeam.cs:93) at the SaveGame root. One
    # retained <SpecialOrder> node per accepted order key so sync edits only
    # the objective counters/state the typed view owns.
    specialOrdersNode: XmlNode
    specialOrderNodes: Table[string, XmlNode]
    # CommunityCenter location net fields (CommunityCenter.cs:42-51,
    # :103-107). The node is optional: a fixture or save without the location
    # keeps the default state and sync does nothing.
    ccNode: XmlNode
    bundlesNode: XmlNode
    bundleRewardsNode: XmlNode
    areasCompleteNode: XmlNode
    warehouseNode: XmlNode
    starsNode: XmlNode
    # S2: ROOT-level <SaveGame> fields (SaveGame.cs:110, :167). Captured at
    # load so syncState reproduces the original digits verbatim on round-trip.
    uniqueIDForThisGame*: uint64
    latestID*: int64
    # S4: version gate. Empty when absent; non-empty values are compared
    # against the supported baseline before any typed mutation is applied.
    gameVersion*: string
    # Wave 2 social core: <friendshipData> node and per-NPC Friendship XmlNodes
    # retained so sync edits only the typed fields and leaves every unknown
    # sub-element/attribute byte-for-byte intact (same DOM-preserving discipline
    # as items/crops/dirt).
    friendshipNode: XmlNode
    friendshipNodes: Table[string, XmlNode]
    # Wave 4 crafting: <craftingRecipes> node retained for DOM-preserving sync.
    # Format mirrors friendships: <item><key><string>Name</string></key>
    # <value><int>N</int></value></item> where N is times-crafted (Farmer.cs:
    # NetStringDictionary<string,int>). The port only tracks membership (set),
    # but preserves the int values verbatim on round-trip.
    craftingRecipesNode: XmlNode
    craftingRecipesValues: Table[string, int]
    # Cooking recipes (Farmer.cs:220-221) use the same dictionary shape as
    # craftingRecipes; the two nodes are separate and never folded together
    # (Item.LearnRecipe splits on Category == -7, Item.cs:604).
    cookingRecipesNode: XmlNode
    cookingRecipesValues: Table[string, int]
    # FarmHouse fridge Chest (FarmHouse.cs:26-33). The Chest element keeps all
    # its unknown fields; only its <items> list is rebuilt from typed state.
    fridgeNode: XmlNode
    fridgeItemsNode: XmlNode

proc allocUid(save: SaveDocument): int =
  inc save.nextUid
  save.nextUid

proc parseItemNode(save: SaveDocument, node: XmlNode,
                   register = true): Option[ItemStack] =
  if node.isNil or node.kind != xnElement:
    return none(ItemStack)
  if not node.attrs.isNil and node.attrs.hasKey("xsi:nil") and
     save_dom.parseBool(node.attrs["xsi:nil"]):
    return none(ItemStack)
  var item = ItemStack(
    uid: save.allocUid(),
    itemType: node.xmlType,
    salePriceOverride: -1
  )
  if item.itemType.len == 0:
    item.itemType = "Object"
  # Vanilla has no BigCraftable item type: a big craftable is an Object whose
  # <bigCraftable> flag is true (Item.cs:21-28). The sim discriminator maps
  # back to "BigCraftable" so (BC) ids survive a reload, and the writer
  # serializes it as Object + flag again.
  if item.itemType == "Object" and
     save_dom.parseBool(nodeText(childNamed(node, "bigCraftable"))):
    item.itemType = "BigCraftable"
  item.name = nodeText(childNamed(node, "name"))
  item.itemId = nodeText(childNamed(node, "itemId"))
  if item.itemId.len == 0:
    item.itemId = nodeText(childNamed(node, "parentSheetIndex"))
  item.stack = parseIntOr(childNamed(node, "stack"), 1)
  item.quality = parseIntOr(childNamed(node, "quality"), 0)
  # Object.Category is persisted and drives shipping categories. Read-only:
  # syncItemNode never rewrites this node, so untouched saves and unknown
  # fields keep their bytes.
  item.category = parseIntOr(childNamed(node, "category"), 0)
  item.price = parseIntOr(childNamed(node, "price"), 0)
  item.upgradeLevel = parseIntOr(childNamed(node, "upgradeLevel"), 0)
  item.waterLeft = parseIntOr(childNamed(node, "WaterLeft"), -1)
  item.isBottomless = save_dom.parseBool(nodeText(childNamed(node, "isBottomless")))
  item.preserve = nodeText(childNamed(node, "preserve")).strip
  item.defenseBonus = parseIntOr(childNamed(node, "defenseBonus"), 0)
  item.immunityBonus = parseIntOr(childNamed(node, "immunityBonus"), 0)
  if register:
    save.itemNodes[item.uid] = node
  some(item)

proc parseEquipped(save: SaveDocument, player: XmlNode, tag,
                   itemType: string): Option[ItemStack] =
  ## One equipped item node (hat/boots/shirtItem/pantsItem/leftRing/rightRing/
  ## trinket). The node stays in the DOM untouched; itemType is filled from
  ## the slot because some vanilla nodes omit xsi:type on the wrapper.
  let node = childNamed(player, tag)
  if node.isNil:
    return none(ItemStack)
  # Register the node: if the item is later unequipped it moves into the bag
  # and syncInventory must reuse this exact node (unknown fields included).
  result = save.parseItemNode(node, register = true)
  if result.isSome:
    var item = result.get
    item.itemType = itemType
    result = some(item)


proc loadAnimalsInto(save: SaveDocument, building: var BuildingState,
                     buildingNode: XmlNode) =
  ## <indoors><GameLocation><animals><item><key><long>id</long></key>
  ## <value><FarmAnimal>...</FarmAnimal></value></item></animals>
  ## (GameLocation.cs:190-191, Building.cs:51-53). Only chickens are typed
  ## today: any other <type> stays in the DOM and is never rewritten, because
  ## Data/FarmAnimals comes from the assetdump later.
  let indoors = childNamed(buildingNode, "indoors")
  if indoors.isNil:
    return
  let location = childNamed(indoors, "GameLocation")
  if location.isNil:
    return
  let animalsNode = childNamed(location, "animals")
  if animalsNode.isNil:
    return
  for item in animalsNode:
    if item.kind != xnElement or item.tag != "item":
      continue
    let id = parseInt64Or(childNamed(childNamed(item, "key"), "long"), 0)
    let valueNode = childNamed(item, "value")
    if valueNode.isNil:
      continue
    var animalNode: XmlNode
    for child in valueNode:
      if child.kind == xnElement:
        animalNode = child
        break
    if animalNode.isNil:
      continue
    let kind = animalKindFor(nodeText(childNamed(animalNode, "type")))
    if kind.isNone:
      continue
    let animalId = int(id)
    building.animals.add AnimalState(
      kind: kind.get, id: animalId,
      name: nodeText(childNamed(animalNode, "name")),
      age: parseIntOr(childNamed(animalNode, "age"), 0),
      daysOwned: parseIntOr(childNamed(animalNode, "daysOwned"), 0),
      health: parseIntOr(childNamed(animalNode, "health"), 0),
      friendship: parseIntOr(childNamed(animalNode, "friendshipTowardFarmer"), 0),
      happiness: parseIntOr(childNamed(animalNode, "happiness"), 0),
      fullness: parseIntOr(childNamed(animalNode, "fullness"), 0),
      produceQuality: parseIntOr(childNamed(animalNode, "produceQuality"), 0),
      daysSinceLastLay: parseIntOr(childNamed(animalNode, "daysSinceLastLay"), 0),
      wasPet: save_dom.parseBool(nodeText(childNamed(animalNode, "wasPet"))),
      wasAutoPet: save_dom.parseBool(nodeText(childNamed(animalNode, "wasAutoPet"))),
      allowReproduction:
        save_dom.parseBool(nodeText(childNamed(animalNode, "allowReproduction"))),
      ownerId: parseInt64Or(childNamed(animalNode, "ownerID"), 0),
      currentProduce: nodeText(childNamed(animalNode, "currentProduce")).strip,
      moodMessage: parseIntOr(childNamed(animalNode, "moodMessage"), 0))
    save.animalNodes[animalId] = animalNode

proc loadBuildings(save: SaveDocument) =
  if save.farmNode.isNil:
    return
  let buildingsNode = childNamed(save.farmNode, "buildings")
  if buildingsNode.isNil:
    return
  for node in buildingsNode:
    if node.kind != xnElement or node.tag != "Building":
      continue
    let door = childNamed(node, "humanDoor")
    let animalDoor = childNamed(node, "animalDoor")
    var building = BuildingState(
      id: nodeText(childNamed(node, "id")),
      skinId: nodeText(childNamed(node, "skinId")),
      buildingType: nodeText(childNamed(node, "buildingType")),
      tileX: parseIntOr(childNamed(node, "tileX"), 0),
      tileY: parseIntOr(childNamed(node, "tileY"), 0),
      tilesWide: max(1, parseIntOr(childNamed(node, "tilesWide"), 1)),
      tilesHigh: max(1, parseIntOr(childNamed(node, "tilesHigh"), 1)),
      humanDoorX: parseIntOr(childNamed(door, "X"), -1),
      humanDoorY: parseIntOr(childNamed(door, "Y"), -1),
      animalDoorX: parseIntOr(childNamed(animalDoor, "X"), -1),
      animalDoorY: parseIntOr(childNamed(animalDoor, "Y"), -1),
      maxOccupants: parseIntOr(childNamed(node, "maxOccupants"), 0),
      currentOccupants: parseIntOr(childNamed(node, "currentOccupants"), 0),
      daysOfConstructionLeft:
        parseIntOr(childNamed(node, "daysOfConstructionLeft"), 0),
      daysUntilUpgrade: parseIntOr(childNamed(node, "daysUntilUpgrade"), 0),
      upgradeName: nodeText(childNamed(node, "upgradeName")),
      hayCapacity: parseIntOr(childNamed(node, "hayCapacity"), 0),
      magical: save_dom.parseBool(nodeText(childNamed(node, "magical"))),
      animalDoorOpen:
        save_dom.parseBool(nodeText(childNamed(node, "animalDoorOpen"))),
      animalDoorOpenAmount: parseFloat64Or(
        childNamed(node, "animalDoorOpenAmount"), 0.0),
      owner: parseInt64Or(childNamed(node, "owner"), 0)
    )
    let indoors = childNamed(node, "indoors")
    let location = childNamed(indoors, "GameLocation")
    if not location.isNil:
      building.indoorsName = nodeText(childNamed(location, "name"))
      let warps = childNamed(location, "warps")
      if not warps.isNil:
        for warp in warps:
          if warp.kind == xnElement and warp.tag == "Warp":
            building.warpFromX = parseIntOr(childNamed(warp, "x"), 0)
            building.warpFromY = parseIntOr(childNamed(warp, "y"), 0)
            building.warpTargetX = parseIntOr(childNamed(warp, "targetX"), 0)
            building.warpTargetY = parseIntOr(childNamed(warp, "targetY"), 0)
            building.warpTargetName = nodeText(childNamed(warp, "targetName"))
            break
    save.loadAnimalsInto(building, node)
    save.state.buildings.add building
    save.buildingNodes.add node

proc loadFurniture(save: SaveDocument) =
  let locations = childNamed(save.root, "locations")
  if locations.isNil:
    return
  for location in locations:
    if location.kind != xnElement:
      continue
    if nodeText(childNamed(location, "name")) != "FarmHouse":
      continue
    let furnitureNode = childNamed(location, "furniture")
    if furnitureNode.isNil:
      return
    for node in furnitureNode:
      if node.kind != xnElement or node.tag != "Furniture":
        continue
      let source = childNamed(node, "sourceRect")
      let box = childNamed(node, "boundingBox")
      let tile = childNamed(node, "tileLocation")
      let sourceW = parseIntOr(childNamed(source, "Width"), 0)
      let sourceH = parseIntOr(childNamed(source, "Height"), 0)
      let boxW = parseIntOr(childNamed(box, "Width"), 0)
      let boxH = parseIntOr(childNamed(box, "Height"), 0)
      if sourceW <= 0 or sourceH <= 0 or boxW <= 0 or boxH <= 0:
        continue
      save.state.furniture.add FurnitureState(
        name: nodeText(childNamed(node, "name")),
        itemId: nodeText(childNamed(node, "itemId")),
        tileX: parseIntOr(childNamed(tile, "X"), 0),
        tileY: parseIntOr(childNamed(tile, "Y"), 0),
        sourceX: parseIntOr(childNamed(source, "X"), 0),
        sourceY: parseIntOr(childNamed(source, "Y"), 0),
        sourceW: sourceW,
        sourceH: sourceH,
        boxX: parseIntOr(childNamed(box, "X"), 0),
        boxY: parseIntOr(childNamed(box, "Y"), 0),
        boxW: boxW,
        boxH: boxH,
        flipped: save_dom.parseBool(nodeText(childNamed(node, "flipped")))
      )
    return

proc loadFridge(save: SaveDocument) =
  ## FarmHouse fridge (FarmHouse.cs:26-33) and house upgrade level. The fridge
  ## is a Chest serialized as <fridge> with its own <items> list; we type the
  ## items and keep the Chest node so sync rewrites only that list.
  save.state.farmer.houseUpgradeLevel =
    parseIntOr(childNamed(save.playerNode, "houseUpgradeLevel"), 0)
  let locations = childNamed(save.root, "locations")
  if locations.isNil:
    return
  for location in locations:
    if location.kind != xnElement:
      continue
    if nodeText(childNamed(location, "name")).strip != "FarmHouse":
      continue
    save.fridgeNode = childNamed(location, "fridge")
    if save.fridgeNode.isNil:
      return
    save.fridgeItemsNode = childNamed(save.fridgeNode, "items")
    if save.fridgeItemsNode.isNil:
      return
    for node in save.fridgeItemsNode:
      if node.kind != xnElement or node.tag != "Item":
        continue
      let parsed = save.parseItemNode(node)
      if parsed.isSome:
        save.state.fridge.add parsed.get
    return

proc loadFarmObjects(save: SaveDocument) =
  ## Typed subset of the Farm <objects> dictionary: only the Paths-layer litter
  ## (weeds, twigs, breakable stones, category -999). Every other object stays
  ## in the DOM and is not simulated yet, so typing it would force a partial
  ## model with no behaviour behind it.
  save.state.farm.objectsLoaded = true
  save.objectsNode = childNamed(save.farmNode, "objects")
  if save.objectsNode.isNil:
    return
  for item in save.objectsNode:
    if item.kind != xnElement or item.tag != "item":
      continue
    let key = childNamed(item, "key")
    let value = childNamed(item, "value")
    if value.isNil or value.len == 0:
      continue
    var objectNode: XmlNode
    for candidate in value:
      if candidate.kind == xnElement:
        objectNode = candidate
        break
    if objectNode.isNil or objectNode.tag != "Object":
      continue
    let keyTile = childNamed(key, "Vector2")
    let valueTile = childNamed(objectNode, "tileLocation")
    let tileX = parseIntOr(childNamed(keyTile, "X"),
                           parseIntOr(childNamed(valueTile, "X"), 0))
    let tileY = parseIntOr(childNamed(keyTile, "Y"),
                           parseIntOr(childNamed(valueTile, "Y"), 0))
    # Machines are plain Objects with bigCraftable=true; type them before the
    # litter category filter so their <Object> node can be synced in place.
    let machine = parseMachineObject(objectNode, tileX, tileY)
    if machine.isSome:
      save.state.machines.add machine.get
      save.machineNodes[(tileX, tileY)] = objectNode
      # Litter must not spawn over a placed machine; the existing unmodelled-
      # object skip is the right guard until machines get their own collision.
      save.state.farm.otherObjectTiles.incl (tileX, tileY)
      continue
    if parseIntOr(childNamed(objectNode, "category"), 0) != LitterCategory:
      # Spawned forage (Farm.DayUpdate's Forest Farm loop, Farm.cs:465-490)
      # is an ordinary Object with IsSpawnedObject=true. Type it so a reloaded
      # save can still walk over and pick it up; its node is tracked so a
      # pickup removes exactly that entry.
      if save_dom.parseBool(nodeText(childNamed(objectNode, "isSpawnedObject"))):
        let spawnedId = nodeText(childNamed(objectNode, "itemId"))
        if spawnedId.len > 0:
          save.state.farm.forage.add ForageState(
            tileX: tileX, tileY: tileY, itemId: spawnedId,
            quality: parseIntOr(childNamed(objectNode, "quality"), 0))
          save.forageNodes[(tileX, tileY)] = item
      save.state.farm.otherObjectTiles.incl (tileX, tileY)
      continue
    let name = nodeText(childNamed(objectNode, "name"))
    if name != "Weeds" and name != "Twig" and name != "Stone":
      save.state.farm.otherObjectTiles.incl (tileX, tileY)
      continue
    let itemId = nodeText(childNamed(objectNode, "itemId"))
    let sprite = nodeText(childNamed(objectNode, "parentSheetIndex"))
    save.state.farm.objects.add MapObjectState(
      tileX: tileX,
      tileY: tileY,
      itemId: itemId,
      spriteIndex: if sprite.len > 0: sprite else: itemId,
      name: name,
      category: LitterCategory,
      health: parseIntOr(childNamed(objectNode, "minutesUntilReady"), 0),
      flipped: save_dom.parseBool(nodeText(childNamed(objectNode, "flipped")))
    )
    save.objectNodes[(tileX, tileY)] = item

proc parseBoolArray(node: XmlNode): seq[bool] =
  ## Tolerant reader for a NetArray<bool,NetBool> value: the XML serializer
  ## may wrap the booleans in <ArrayOfBoolean> (the item-value shape) or list
  ## them directly under the property element.
  if node.isNil:
    return
  for child in node:
    if child.kind != xnElement:
      continue
    if child.tag == "boolean":
      result.add save_dom.parseBool(nodeText(child))
    elif child.tag.startsWith("ArrayOf"):
      let nested = parseBoolArray(child)
      for value in nested:
        result.add value

proc loadCommunityCenter(save: SaveDocument) =
  ## Types the CommunityCenter location's net fields: bundles and
  ## bundleRewards (NetWorldState, serialized here through
  ## CommunityCenter.cs:103-107), areasComplete/warehouse/stars
  ## (CommunityCenter.cs:42-51, :173). Unknown children stay in the DOM.
  let locations = childNamed(save.root, "locations")
  if locations.isNil:
    return
  for location in locations:
    if location.kind != xnElement:
      continue
    if save_dom.xmlType(location) != "CommunityCenter" and
       nodeText(childNamed(location, "name")) != "CommunityCenter":
      continue
    save.ccNode = location
    break
  if save.ccNode.isNil:
    return
  save.bundlesNode = childNamed(save.ccNode, "bundles")
  save.bundleRewardsNode = childNamed(save.ccNode, "bundleRewards")
  save.areasCompleteNode = childNamed(save.ccNode, "areasComplete")
  save.warehouseNode = childNamed(save.ccNode, "warehouse")
  save.starsNode = childNamed(save.ccNode, "numberOfStarsOnPlaque")
  if not save.bundlesNode.isNil:
    for item in save.bundlesNode:
      if item.kind != xnElement or item.tag != "item":
        continue
      let index = parseIntOr(childNamed(childNamed(item, "key"), "int"), -1)
      if index < 0:
        continue
      save.state.communityCenter.bundles[index] =
        parseBoolArray(childNamed(item, "value"))
  if not save.bundleRewardsNode.isNil:
    for item in save.bundleRewardsNode:
      if item.kind != xnElement or item.tag != "item":
        continue
      let index = parseIntOr(childNamed(childNamed(item, "key"), "int"), -1)
      if index < 0:
        continue
      save.state.communityCenter.bundleRewards[index] = save_dom.parseBool(
        nodeText(childNamed(childNamed(item, "value"), "boolean"))) or
        save_dom.parseBool(nodeText(childNamed(item, "value")))
  let areas = parseBoolArray(save.areasCompleteNode)
  for index in 0 ..< min(areas.len, CommunityAreaCount):
    save.state.communityCenter.areasComplete[index] = areas[index]
  save.state.communityCenter.warehouse =
    save_dom.parseBool(nodeText(save.warehouseNode))
  save.state.communityCenter.stars = parseIntOr(save.starsNode, 0)

proc loadFarm(save: SaveDocument) =
  save.loadFarmObjects()
  save.terrainNode = childNamed(save.farmNode, "terrainFeatures")
  if save.terrainNode.isNil:
    return
  for item in save.terrainNode:
    if item.kind != xnElement or item.tag != "item":
      continue
    let key = childNamed(item, "key")
    let value = childNamed(item, "value")
    if value.isNil or value.len == 0:
      continue
    var feature: XmlNode
    for candidate in value:
      if candidate.kind == xnElement:
        feature = candidate
        break
    if feature.isNil:
      continue
    let keyTile = childNamed(key, "Vector2")
    let valueTile = childNamed(feature, "Tile")
    let tileX = parseIntOr(childNamed(keyTile, "X"),
                           parseIntOr(childNamed(valueTile, "X"), 0))
    let tileY = parseIntOr(childNamed(keyTile, "Y"),
                           parseIntOr(childNamed(valueTile, "Y"), 0))
    let featureKind =
      if feature.xmlType.len > 0: feature.xmlType else: feature.tag
    if featureKind == "Tree":
      save.state.farm.trees.add TreeState(
        tileX: tileX, tileY: tileY,
        growthStage: parseIntOr(childNamed(feature, "growthStage"), 0),
        treeType: nodeText(childNamed(feature, "treeType")),
        health: float(parseFloat64Or(childNamed(feature, "health"), 10.0)),
        stump: save_dom.parseBool(nodeText(childNamed(feature, "stump"))),
        tapped: save_dom.parseBool(nodeText(childNamed(feature, "tapped"))),
        hasMoss: save_dom.parseBool(nodeText(childNamed(feature, "hasMoss"))),
        fertilized: save_dom.parseBool(
          nodeText(childNamed(feature, "fertilized"))))
      save.terrainFeatureNodes[(tileX, tileY)] = item
      continue
    if featureKind == "Grass":
      save.state.farm.grasses.add GrassState(
        tileX: tileX, tileY: tileY,
        grassType: parseIntOr(childNamed(feature, "grassType"), 1),
        numberOfWeeds: parseIntOr(childNamed(feature, "numberOfWeeds"), 1))
      save.terrainFeatureNodes[(tileX, tileY)] = item
      continue
    if featureKind == "Bush":
      save.state.farm.bushes.add BushState(
        tileX: tileX, tileY: tileY,
        size: parseIntOr(childNamed(feature, "size"), 0),
        tileSheetOffset: parseIntOr(childNamed(feature, "tileSheetOffset"), 0),
        datePlanted: parseIntOr(childNamed(feature, "datePlanted"), 0),
        health: parseIntOr(childNamed(feature, "health"), 0))
      save.terrainFeatureNodes[(tileX, tileY)] = item
      continue
    if featureKind != "HoeDirt":
      # Flooring or another unmodelled feature: its tile still blocks
      # overnight litter placement (GameLocation.cs:15298-15330).
      save.state.farm.otherTerrainTiles.incl (tileX, tileY)
      continue

    var dirt = HoeDirtState(uid: save.allocUid())
    dirt.tileX = tileX
    dirt.tileY = tileY
    dirt.state = parseIntOr(childNamed(feature, "state"), DirtDry)
    dirt.fertilizer = nodeText(childNamed(feature, "fertilizer"))
    let cropNode = childNamed(feature, "crop")
    if not cropNode.isNil and childNamed(cropNode, "phaseDays") != nil:
      let parsed = parseCrop(cropNode, save.allocUid())
      if parsed.isSome:
        dirt.crop = parsed
        save.cropNodes[dirt.crop.get.uid] = cropNode
    save.state.farm.terrain.add dirt
    save.dirtNodes[dirt.uid] = feature

proc parseInventory(save: SaveDocument, maxItems: int) =
  ## S5: respect maxItems. Vanilla's Farmer.items is a fixed-size array sized
  ## by maxItems; a save carrying more <Item> nodes than capacity is corrupt,
  ## not an invitation to grow the inventory past its cap. Extra nodes are
  ## dropped from typed state but remain in itemsNode, so an untouched
  ## document still round-trips byte-for-byte.
  save.state.farmer.inventory = initInventory(max(1, maxItems))
  save.itemsNode = childNamed(save.playerNode, "items")
  if save.itemsNode.isNil:
    return
  var index = 0
  for node in save.itemsNode:
    if node.kind != xnElement or node.tag != "Item":
      continue
    if index >= save.state.farmer.inventory.slots.len:
      break
    save.state.farmer.inventory.slots[index] = save.parseItemNode(node)
    inc index

proc parseShippingBin(save: SaveDocument) =
  save.shippingBinNode = childNamed(save.root, "shippingBin")
  if save.shippingBinNode.isNil:
    return
  for node in save.shippingBinNode:
    if node.kind != xnElement or node.tag != "Item":
      continue
    let item = save.parseItemNode(node)
    if item.isSome:
      save.state.shippingBin.add item.get

proc friendshipStatusFromText(value: string): FriendshipStatus =
  ## Maps the vanilla <Status> enum name (Friendship.cs / FriendshipStatus) to
  ## the port's FriendshipStatus. Unknown values fall back to Friendly so a
  ## future-status save still loads; sync writes back the parsed token verbatim
  ## only when it matches a known name, otherwise it leaves the node untouched.
  case value.strip.toLowerAscii
  of "friendly": friendFriendly
  of "dating": friendDated
  of "engaged": friendEngaged
  of "married": friendMarried
  of "divorced": friendDivorced
  else: friendFriendly

proc parseInt64Or(node: XmlNode, default: int64): int64 =
  ## int64 sibling of parseIntOr for Friendship.Proposer (a NetLong holding
  ## the farmer's UniqueMultiplayerID, Friendship.cs:24).
  if node.isNil:
    return default
  let raw = nodeText(node).strip
  if raw.len == 0:
    return default
  try:
    int64(parseBiggestInt(raw))
  except ValueError:
    default

proc friendshipStatusToText(status: FriendshipStatus): string =
  ## Inverse of friendshipStatusFromText. Matches the exact casing vanilla's
  ## XmlSerializer emits for the FriendshipStatus enum (PascalCase).
  case status
  of friendFriendly: "Friendly"
  of friendDated: "Dating"
  of friendEngaged: "Engaged"
  of friendMarried: "Married"
  of friendDivorced: "Divorced"

proc loadCraftingRecipes(save: SaveDocument) =
  ## Reads <craftingRecipes> from the player node into
  ## state.farmer.knownRecipes. Farmer.craftingRecipes is a
  ## NetStringDictionary<string,int> (recipe name -> times crafted), serialized
  ## as <item><key><string>Name</string></key><value><int>N</int></value></item>.
  ## The port tracks membership only; the int values are retained in
  ## craftingRecipesValues so unknown digits round-trip untouched. Cooking
  ## recipes live in a sibling <cookingRecipes> node and are deliberately not
  ## folded in: Item.LearnRecipe splits on Category == -7 (Item.cs:604).
  save.craftingRecipesNode = childNamed(save.playerNode, "craftingRecipes")
  if save.craftingRecipesNode.isNil:
    return
  for item in save.craftingRecipesNode:
    if item.kind != xnElement or item.tag != "item":
      continue
    let keyNode = childNamed(item, "key")
    let valueNode = childNamed(item, "value")
    if keyNode.isNil or valueNode.isNil:
      continue
    var recipeName = ""
    for kid in keyNode:
      if kid.kind == xnElement and kid.tag == "string":
        recipeName = nodeText(kid).strip
        break
    if recipeName.len == 0:
      continue
    save.state.farmer.knownRecipes.incl(recipeName)
    save.craftingRecipesValues[recipeName] =
      parseIntOr(childNamed(valueNode, "int"), 0)

proc loadCookingRecipes(save: SaveDocument) =
  ## Reads <cookingRecipes> (Farmer.cs:220-221), the cooking sibling of
  ## <craftingRecipes>. Membership is typed; the int values stay in the DOM so
  ## times-cooked counters round-trip untouched.
  save.cookingRecipesNode = childNamed(save.playerNode, "cookingRecipes")
  if save.cookingRecipesNode.isNil:
    return
  for item in save.cookingRecipesNode:
    if item.kind != xnElement or item.tag != "item":
      continue
    let keyNode = childNamed(item, "key")
    let valueNode = childNamed(item, "value")
    if keyNode.isNil or valueNode.isNil:
      continue
    var recipeName = ""
    for kid in keyNode:
      if kid.kind == xnElement and kid.tag == "string":
        recipeName = nodeText(kid).strip
        break
    if recipeName.len == 0:
      continue
    save.state.farmer.knownCookingRecipes.incl(recipeName)
    save.cookingRecipesValues[recipeName] =
      parseIntOr(childNamed(valueNode, "int"), 0)

proc seasonFromKey(key: string): Season =
  ## WorldDate.SeasonKey is lower-case ("spring"...); unknown values fall back
  ## to Spring so a damaged date never crashes the load.
  case key.strip.toLowerAscii
  of "summer": Summer
  of "fall": Fall
  of "winter": Winter
  else: Spring

proc seasonKey(season: Season): string =
  case season
  of Spring: "spring"
  of Summer: "summer"
  of Fall: "fall"
  of Winter: "winter"

proc loadWorldDate(node: XmlNode): Option[GameDate] =
  ## Friendship's WorldDate fields serialize as
  ## <WeddingDate><Year>1</Year><Season>spring</Season><DayOfMonth>1</DayOfMonth>
  ## </WeddingDate> (WorldDate.cs:26-80). A nil node
  ## (<WeddingDate xsi:nil="true" />) is none.
  if node.isNil:
    return none(GameDate)
  let year = parseIntOr(childNamed(node, "Year"), 1)
  let day = parseIntOr(childNamed(node, "DayOfMonth"), 1)
  let season = seasonFromKey(nodeText(childNamed(node, "Season")))
  some(GameDate(day: max(1, min(day, 28)), season: season, year: max(1, year)))

proc storeWorldDate(node: XmlNode, date: GameDate) =
  ## Edit an existing WorldDate node in place, one child at a time, so any
  ## unknown child or attribute survives.
  discard setChildText(node, "Year", $date.year)
  discard setChildText(node, "Season", seasonKey(date.season))
  discard setChildText(node, "DayOfMonth", $date.day)

proc loadFriendships(save: SaveDocument) =
  ## Reads <friendshipData> from the player node into state.friendships.
  ## Format confirmed against the committed real save and Farmer.cs:771-772
  ## (NetStringDictionary<Friendship>): each entry is an <item> with
  ## <key><string>Name</string></key> and
  ## <value><Friendship><Points/>...<Status/></Friendship></value>.
  ## The original XmlNode per NPC is retained in friendshipNodes so sync can
  ## edit only the typed fields and leave every unknown sub-element/attribute
  ## byte-for-byte intact (the same DOM-preserving discipline as items/crops).
  save.friendshipNode = childNamed(save.playerNode, "friendshipData")
  if save.friendshipNode.isNil:
    return
  for item in save.friendshipNode:
    if item.kind != xnElement or item.tag != "item":
      continue
    let keyNode = childNamed(item, "key")
    let valueNode = childNamed(item, "value")
    if keyNode.isNil or valueNode.isNil:
      continue
    # <key><string>Lewis</string></key>
    var npcName = ""
    for kid in keyNode:
      if kid.kind == xnElement and kid.tag == "string":
        npcName = nodeText(kid).strip
        break
    if npcName.len == 0:
      continue
    # <value><Friendship ...>...</Friendship></value>
    var friendship: XmlNode
    for kid in valueNode:
      if kid.kind == xnElement:
        friendship = kid
        break
    if friendship.isNil:
      continue
    save.state.friendships[npcName] = FriendshipState(
      points: parseIntOr(childNamed(friendship, "Points"), 0),
      giftsThisWeek: parseIntOr(childNamed(friendship, "GiftsThisWeek"), 0),
      giftsToday: parseIntOr(childNamed(friendship, "GiftsToday"), 0),
      talkedToToday: save_dom.parseBool(nodeText(childNamed(friendship, "TalkedToToday"))),
      status: friendshipStatusFromText(nodeText(childNamed(friendship, "Status"))),
      # Scalar marriage fields (Friendship.cs:9-30). The WorldDate fields stay
      # untyped in the DOM on purpose: they are composite nodes whose byte
      # round-trip must not depend on this parser.
      proposalRejected: save_dom.parseBool(nodeText(childNamed(friendship, "ProposalRejected"))),
      proposer: parseInt64Or(childNamed(friendship, "Proposer"), 0),
      roommateMarriage: save_dom.parseBool(nodeText(childNamed(friendship, "RoommateMarriage"))),
      lastGiftDate: loadWorldDate(childNamed(friendship, "LastGiftDate")),
      weddingDate: loadWorldDate(childNamed(friendship, "WeddingDate")),
      nextBirthingDate: loadWorldDate(childNamed(friendship, "NextBirthingDate"))
    )
    save.friendshipNodes[npcName] = friendship

proc loadStats(save: SaveDocument) =
  ## <stats> preserves Game1.stats. DaysPlayed and StepsTaken live in the
  ## Values dictionary (<item><key><string>daysPlayed</string></key>
  ## <value><unsignedInt>N</unsignedInt></value></item>), with the pre-1.4
  ## <daysPlayed>/<stepsTaken> elements kept as fallbacks (Stats.cs:60-61,
  ## 229-244). Modern saves leave those obsolete elements xsi:nil, so they
  ## only count when they actually carry text. Vanilla seeds crop-harvest and
  ## daily-weather RNGs with these exact values (Crop.cs:561, Game1.cs:7854),
  ## so an edited save with a stale date cannot re-derive them.
  let statsNode = childNamed(save.playerNode, "stats")
  if statsNode.isNil:
    return
  var loadedDaysPlayed = false
  var loadedStepsTaken = false
  let values = childNamed(statsNode, "Values")
  if not values.isNil:
    for item in values:
      if item.kind != xnElement or item.tag != "item":
        continue
      let keyNode = childNamed(item, "key")
      if keyNode.isNil:
        continue
      let key = nodeText(childNamed(keyNode, "string")).strip
      let valueNode = childNamed(item, "value")
      if valueNode.isNil:
        continue
      case key
      of "daysPlayed":
        save.state.daysPlayed = parseIntOr(
          childNamed(valueNode, "unsignedInt"), save.state.daysPlayed)
        loadedDaysPlayed = true
      of "stepsTaken":
        var counter = childNamed(valueNode, "unsignedInt")
        if counter.isNil: counter = childNamed(valueNode, "long")
        if counter.isNil: counter = childNamed(valueNode, "int")
        save.state.farmer.stepsTaken = parseInt64Or(
          counter, save.state.farmer.stepsTaken)
        loadedStepsTaken = true
      else:
        # Generic counters (Farmer.stats, Farmer.cs): keep every numeric value
        # in the player's table so shops can evaluate PLAYER_STAT. The two
        # fields above still have their dedicated consumers.
        var counter = childNamed(valueNode, "unsignedInt")
        if counter.isNil: counter = childNamed(valueNode, "long")
        if counter.isNil: counter = childNamed(valueNode, "int")
        if not counter.isNil:
          save.state.farmer.playerStats[key] =
            parseIntOr(counter, save.state.farmer.playerStats.getOrDefault(
              key, 0))
  if not loadedDaysPlayed:
    let obsolete = childNamed(statsNode, "daysPlayed")
    if not obsolete.isNil and nodeText(obsolete).strip.len > 0:
      save.state.daysPlayed = parseIntOr(obsolete, save.state.daysPlayed)
  if not loadedStepsTaken:
    let obsolete = childNamed(statsNode, "stepsTaken")
    if not obsolete.isNil and nodeText(obsolete).strip.len > 0:
      save.state.farmer.stepsTaken = parseInt64Or(
        obsolete, save.state.farmer.stepsTaken)

proc loadStringList(node: XmlNode): seq[string] =
  ## NetStringHashSet / NetStringList serialize as repeated <string> children
  ## (Farmer.cs:2125-2127). Order is kept verbatim; an absent or self-closing
  ## node yields an empty seq.
  if node.isNil:
    return
  for child in node:
    if child.kind == xnElement and child.tag == "string":
      result.add nodeText(child)

proc specialOrderStatus(text: string): OrderStatus =
  case text.strip
  of "Complete": osComplete
  of "Failed": osFailed
  else: osInProgress

proc loadSpecialOrders(save: SaveDocument) =
  ## Reads the SaveGame root's <specialOrders> list (FarmerTeam.cs:93,
  ## serialized as <SpecialOrder> children). Only the fields the port models
  ## are typed; the node is retained so every unknown field round-trips.
  save.specialOrdersNode = childNamed(save.root, "specialOrders")
  if save.specialOrdersNode.isNil:
    return
  for node in save.specialOrdersNode:
    if node.kind != xnElement or node.tag != "SpecialOrder":
      continue
    var order = ActiveSpecialOrder()
    order.key = nodeText(childNamed(node, "questKey")).strip
    if order.key.len == 0:
      continue
    order.name = nodeText(childNamed(node, "questName"))
    order.requester = nodeText(childNamed(node, "requester"))
    order.text = nodeText(childNamed(node, "questDescription"))
    order.dueDate = parseIntOr(childNamed(node, "dueDate"), 0)
    let durationText = nodeText(childNamed(node, "duration")).strip
    order.duration = case durationText
      of "Week": 0
      of "TwoWeeks": 1
      of "Month": 2
      of "TwoDays": 3
      of "ThreeDays": 4
      else: parseIntOr(childNamed(node, "duration"), 0)
    order.status = specialOrderStatus(nodeText(childNamed(node, "questState")))
    for child in node:
      if child.kind != xnElement:
        continue
      case child.tag
      of "objectives":
        var objective = ActiveObjective()
        objective.kind = parseObjectiveKind(child.xmlType)
        objective.current = parseIntOr(childNamed(child, "currentCount"), 0)
        objective.maxCount = max(1, parseIntOr(childNamed(child, "maxCount"), 1))
        objective.text = nodeText(childNamed(child, "description"))
        objective.acceptedContextTags =
          nodeText(childNamed(child, "acceptableContextTagSets"))
        objective.dropBox = nodeText(childNamed(child, "dropBox"))
        objective.dropBoxLocation =
          nodeText(childNamed(child, "dropBoxGameLocation"))
        order.objectives.add objective
      of "rewards":
        case parseRewardKind(child.xmlType)
        of orkMoney:
          order.rewardMoney += parseIntOr(
            childNamed(childNamed(child, "amount"), "int"),
            parseIntOr(childNamed(child, "amount"), 0))
        of orkMail:
          let mails = childNamed(child, "grantedMails")
          if not mails.isNil:
            for mail in mails:
              if mail.kind == xnElement and mail.tag == "string":
                order.rewardMail.add nodeText(mail)
        of orkFriendship:
          order.rewardFriendship = true
        else:
          discard
      else:
        discard
    save.state.specialOrders.add order
    save.specialOrderNodes[order.key] = node

proc loadSaveXml*(xml: string): SaveDocument =
  ## Raises XmlError for malformed input. Callers should retain the original
  ## file until a newly serialized save has passed PC round-trip validation.
  # S4: zlib-compressed saves begin with byte 0x78 (RFC 1950 header). The port
  # does not decompress yet; failing loudly here prevents parseXml from reading
  # binary garbage and silently corrupting the document on write-back.
  if xml.len > 0 and uint8(ord(xml[0])) == 0x78'u8:
    raise newException(ValueError,
      "save is zlib-compressed (first byte 0x78); decompression is not " &
      "implemented in this build - open it once in the PC client to get an " &
      "uncompressed save")
  new(result)
  result.root = parseXml(xml)
  result.originalXml = xml
  let rootStart = xml.find("<SaveGame")
  if rootStart > 0:
    result.prolog = xml[0 ..< rootStart]
  result.playerNode = childNamed(result.root, "player")
  if result.playerNode.isNil:
    raise newException(ValueError, "save XML has no player node")
  result.itemsNode = childNamed(result.playerNode, "items")
  result.farmNode = findFarm(result.root)
  result.itemNodes = initTable[int, XmlNode]()
  result.cropNodes = initTable[int, XmlNode]()
  result.dirtNodes = initTable[int, XmlNode]()
  result.objectNodes = initTable[(int, int), XmlNode]()
  result.friendshipNodes = initTable[string, XmlNode]()
  result.craftingRecipesValues = initTable[string, int]()
  result.cookingRecipesValues = initTable[string, int]()
  result.questNodes = initTable[string, XmlNode]()
  result.specialOrderNodes = initTable[string, XmlNode]()

  # S2: ROOT-level <SaveGame> fields. uniqueIDForThisGame is ulong
  # (SaveGame.cs:110, written :403), latestID is long (SaveGame.cs:167,
  # written :411). Captured here so syncState (:705-709) reproduces the exact
  # original digits on round-trip and boot (lane B) can seed the RNG from them.
  let uidNode = childNamed(result.root, "uniqueIDForThisGame")
  if not uidNode.isNil:
    try:
      result.uniqueIDForThisGame = parseBiggestUInt(nodeText(uidNode).strip)
    except ValueError:
      result.uniqueIDForThisGame = 0
  let lidNode = childNamed(result.root, "latestID")
  if not lidNode.isNil:
    try:
      result.latestID = parseInt(nodeText(lidNode).strip)
    except ValueError:
      result.latestID = 0
  # S4: version gate. gameVersion is the last field in SaveGame.cs; an absent
  # or mismatched value is recorded but only warned about - the port must still
  # open legacy/unversioned test saves. Decompression/zlib is rejected earlier
  # (top of this proc); full migration support is deferred to Wave 1.
  result.gameVersion = nodeText(childNamed(result.root, "gameVersion"))

  result.state = initGameSave()
  result.state.farmer.name = nodeText(childNamed(result.playerNode, "name"))
  result.state.farmer.farmName = nodeText(childNamed(result.playerNode, "farmName"))
  result.state.farmer.money = parseIntOrZero(nodeText(childNamed(result.playerNode, "money")))
  # Farmer.achievements (Farmer.cs:243, :2158): a NetIntHashSet serialized as
  # <achievements><int>N</int>...</achievements>. Shop owner/stock conditions
  # read it (HatMouse requires at least one).
  let achievementsNode = childNamed(result.playerNode, "achievements")
  if not achievementsNode.isNil:
    for child in achievementsNode:
      if child.kind == xnElement and child.tag == "int":
        try:
          result.state.farmer.achievements.incl parseInt(nodeText(child).strip)
        except ValueError:
          discard
  result.state.farmer.maxItems = parseIntOr(childNamed(result.playerNode, "maxItems"), 36)
  result.state.farmer.maxStamina = parseIntOr(childNamed(result.playerNode, "maxStamina"), 270)
  result.state.farmer.stamina = parseIntOr(childNamed(result.playerNode, "stamina"), result.state.farmer.maxStamina)
  # Combat state (Farmer.cs:662-664, :7357): health is clamped by the runtime,
  # maxHealth by the skill menu. Absent nodes keep the 100/100 defaults.
  result.state.farmer.maxHealth =
    parseIntOr(childNamed(result.playerNode, "maxHealth"), 100)
  result.state.farmer.health =
    parseIntOr(childNamed(result.playerNode, "health"),
               result.state.farmer.maxHealth)
  result.state.farmer.combatLevel =
    parseIntOr(childNamed(result.playerNode, "combatLevel"), 0)
  result.state.farmer.homeLocation = nodeText(childNamed(result.playerNode, "homeLocation"))
  result.state.farmer.lastSleepLocation = nodeText(childNamed(result.playerNode, "lastSleepLocation"))
  if result.state.farmer.lastSleepLocation.len == 0:
    result.state.farmer.lastSleepLocation = nodeText(childNamed(result.playerNode, "currentLocation"))
  let sleepPoint = childNamed(result.playerNode, "lastSleepPoint")
  result.state.farmer.lastSleepPointX = parseIntOr(childNamed(sleepPoint, "X"), 0)
  result.state.farmer.lastSleepPointY = parseIntOr(childNamed(sleepPoint, "Y"), 0)
  let position = childNamed(result.playerNode, "Position")
  result.state.farmer.positionX = parseFloatOr(childNamed(position, "X"), 0)
  result.state.farmer.positionY = parseFloatOr(childNamed(position, "Y"), 0)
  result.state.farmer.speed = parseIntOr(childNamed(result.playerNode, "Speed"), 5)
  result.state.farmer.facing = parseIntOr(childNamed(result.playerNode, "FacingDirection"), 2)
  # Mine progress: SaveGame root fields (SaveGame.cs:177-185) and Farmer
  # fields (Farmer.cs:1230-1240, :1507-1512). Absent nodes keep the defaults;
  # the permanent-change table is a SerializableDictionary<int, MineInfo>.
  result.state.mineLowestLevelReached =
    parseIntOr(childNamed(result.root, "mine_lowestLevelReached"), 0)
  result.state.mineLowestLevelReachedForOrder =
    parseIntOr(childNamed(result.root, "mine_lowestLevelReachedForOrder"), -1)
  let permanentChanges = childNamed(result.root, "mine_permanentMineChanges")
  if not permanentChanges.isNil:
    for item in permanentChanges:
      if item.kind != xnElement or item.tag != "item":
        continue
      let level = parseIntOr(childNamed(childNamed(item, "key"), "int"), -1)
      if level < 0:
        continue
      let infoNode = childNamed(childNamed(item, "value"), "MineInfo")
      result.state.minePermanentChanges[level] = MineInfo(
        platformContainersLeft:
          parseIntOr(childNamed(infoNode, "platformContainersLeft"), 0),
        chestsLeft: parseIntOr(childNamed(infoNode, "chestsLeft"), 1),
        coalCartsLeft: parseIntOr(childNamed(infoNode, "coalCartsLeft"), 1),
        elevator: parseIntOr(childNamed(infoNode, "elevator"), 0))
  result.state.deepestMineLevel =
    parseIntOr(childNamed(result.playerNode, "deepestMineLevel"), 0)
  result.state.timesReachedMineBottom =
    parseIntOr(childNamed(result.playerNode, "timesReachedMineBottom"), 0)
  result.state.farmer.farmingLevel = parseIntOr(childNamed(result.playerNode, "farmingLevel"), 0)
  # Other skill levels and professions feed the farming tool formulas
  # (Axe/Pickaxe stamina discounts, Forester/Lumberjack, Agriculturist,
  # Botanist). The DOM keeps the nodes; only the read-side is typed because
  # the port never changes a level or profession at runtime.
  result.state.farmer.foragingLevel =
    parseIntOr(childNamed(result.playerNode, "foragingLevel"), 0)
  result.state.farmer.miningLevel =
    parseIntOr(childNamed(result.playerNode, "miningLevel"), 0)
  result.state.farmer.luckLevel =
    parseIntOr(childNamed(result.playerNode, "luckLevel"), 0)
  let professionsNode = childNamed(result.playerNode, "professions")
  if not professionsNode.isNil:
    for node in professionsNode:
      if node.kind == xnElement and node.tag == "int":
        result.state.farmer.professions.incl parseIntOrZero(nodeText(node))
  # Fishing skill: <fishingLevel> is the saved NetInt and experiencePoints[1]
  # is the fishing XP (Farmer.cs:3048; index 0 is farming).
  result.state.farmer.fishingLevel =
    parseIntOr(childNamed(result.playerNode, "fishingLevel"), 0)
  result.experienceNode = childNamed(result.playerNode, "experiencePoints")
  if not result.experienceNode.isNil:
    var skill = 0
    for node in result.experienceNode:
      if node.kind == xnElement and node.tag == "int":
        if skill == 1:
          result.state.farmer.fishingExperience = parseIntOrZero(nodeText(node))
        elif skill == 4:
          result.state.farmer.combatXp = parseIntOrZero(nodeText(node))
        inc skill
  # <fishCaught>: Farmer.caughtFish dictionary "(O)145" -> [count, maxSize]
  # (Farmer.cs:757-758, :2993-3024). Child order is kept for byte-exact
  # round-trips of untouched saves.
  result.fishCaughtNode = childNamed(result.playerNode, "fishCaught")
  if not result.fishCaughtNode.isNil:
    for item in result.fishCaughtNode:
      if item.kind != xnElement or item.tag != "item":
        continue
      let key = childNamed(item, "key")
      let value = childNamed(item, "value")
      let id = nodeText(childNamed(key, "string")).strip
      let counts = childNamed(value, "ArrayOfInt")
      if id.len == 0 or counts.isNil:
        continue
      var count, maxSize = 0
      var index = 0
      for number in counts:
        if number.kind == xnElement and number.tag == "int":
          if index == 0:
            count = parseIntOrZero(nodeText(number))
          elif index == 1:
            maxSize = parseIntOrZero(nodeText(number))
          inc index
      result.state.farmer.fishCaught.add FishCaughtEntry(
        itemId: id, count: count, maxSize: maxSize)

  # Mail: <mailReceived>/<mailForTomorrow>/<mailbox> hold repeated <string>
  # children (Farmer.cs:253-259, :2125-2127). The nodes are retained for sync.
  result.mailReceivedNode = childNamed(result.playerNode, "mailReceived")
  result.mailForTomorrowNode = childNamed(result.playerNode, "mailForTomorrow")
  result.mailboxNode = childNamed(result.playerNode, "mailbox")
  result.state.farmer.mail.received = loadStringList(result.mailReceivedNode)
  result.state.farmer.mail.forTomorrow =
    loadStringList(result.mailForTomorrowNode)
  result.state.farmer.mail.mailbox = loadStringList(result.mailboxNode)

  # <questLog>: polymorphic <Quest xsi:type="..."> entries (Farmer.cs:199,
  # :2149). Only the shared mutable fields are typed; every per-type field and
  # unknown element stays in the retained node.
  result.questLogNode = childNamed(result.playerNode, "questLog")
  if not result.questLogNode.isNil:
    for node in result.questLogNode:
      if node.kind != xnElement or node.tag != "Quest":
        continue
      var entry = QuestEntry()
      entry.id = nodeText(childNamed(node, "id")).strip
      if entry.id.len == 0:
        continue
      entry.accepted = save_dom.parseBool(
        nodeText(childNamed(node, "accepted")))
      entry.completed = save_dom.parseBool(
        nodeText(childNamed(node, "completed")))
      entry.dailyQuest = save_dom.parseBool(
        nodeText(childNamed(node, "dailyQuest")))
      entry.daysLeft = parseIntOr(childNamed(node, "daysLeft"), 0)
      entry.moneyReward = parseIntOr(childNamed(node, "moneyReward"), 0)
      entry.questType = parseIntOr(childNamed(node, "questType"), 0)
      entry.title = nodeText(childNamed(node, "questTitle"))
      if entry.title.len == 0:
        entry.title = nodeText(childNamed(node, "_questTitle"))
      # Per-type progress counters (ItemHarvestQuest.Number,
      # SlayMonsterQuest.numberKilled, ItemDeliveryQuest.number,
      # FishingQuest.numberFished). Kept typed so the quest engine can advance
      # and persist them without touching any other Quest field.
      entry.number = parseIntOr(childNamed(node, "number"), 0)
      entry.numberKilled = parseIntOr(childNamed(node, "numberKilled"), 0)
      result.state.farmer.questLog.add entry
      result.questNodes[entry.id] = node

  # <specialOrders> lives on the SaveGame root (FarmerTeam.cs:93). Empty in the
  # seed save; loaded orders keep their original nodes for round-trip.
  result.loadSpecialOrders()

  let shirtItem = childNamed(result.playerNode, "shirtItem")
  let pantsItem = childNamed(result.playerNode, "pantsItem")
  result.state.farmer.shirtIndex = parseIntOr(
    childNamed(shirtItem, "indexInTileSheet"),
    parseIntOr(childNamed(result.playerNode, "shirt"), -1))
  result.state.farmer.pantsIndex = parseIntOr(
    childNamed(pantsItem, "indexInTileSheet"),
    parseIntOr(childNamed(result.playerNode, "pants"), 0))
  result.state.farmer.hairIndex = parseIntOr(
    childNamed(result.playerNode, "hair"), 0)
  result.state.farmer.pantsColor = parseColor(
    childNamed(result.playerNode, "pantsColor"), 0x2E55B7'u32)
  result.state.farmer.hairColor = parseColor(
    childNamed(result.playerNode, "hairstyleColor"), 0x592717'u32)
  result.state.farmer.shirtColor = 0xFFFFFF'u32
  result.state.farmer.female =
    nodeText(childNamed(result.playerNode, "Gender")).toLowerAscii == "female"
  # Equipped gear: typed views of the item nodes. Nothing is written back, so
  # the original XML (including unknown hat/boot/ring fields) stays intact.
  result.state.farmer.equipment.hat =
    parseEquipped(result, result.playerNode, "hat", "Hat")
  result.state.farmer.equipment.shirt =
    parseEquipped(result, result.playerNode, "shirtItem", "Shirt")
  result.state.farmer.equipment.pants =
    parseEquipped(result, result.playerNode, "pantsItem", "Pants")
  result.state.farmer.equipment.boots =
    parseEquipped(result, result.playerNode, "boots", "Boots")
  result.state.farmer.equipment.leftRing =
    parseEquipped(result, result.playerNode, "leftRing", "Object")
  result.state.farmer.equipment.rightRing =
    parseEquipped(result, result.playerNode, "rightRing", "Object")
  result.state.farmer.equipment.trinket =
    parseEquipped(result, result.playerNode, "trinket", "Trinket")

  let saveDay = parseIntOr(childNamed(result.playerNode, "dayOfMonthForSaveGame"),
                           parseIntOr(childNamed(result.root, "dayOfMonth"), 1))
  let saveSeason = parseIntOr(childNamed(result.playerNode, "seasonForSaveGame"), 0)
  let saveYear = parseIntOr(childNamed(result.playerNode, "yearForSaveGame"),
                            parseIntOr(childNamed(result.root, "year"), 1))
  result.state.date = initGameDate(
    max(1, min(DaysPerSeason, saveDay)),
    seasonFromSaveIndex(saveSeason),
    max(1, saveYear)
  )
  # Stats fallbacks first: a fixture without <stats> still gets a coherent
  # 0-based day count, and every later loadStats assignment wins.
  result.state.daysPlayed = statsDaysPlayedFromDate(result.state.date)
  result.state.uniqueIdForThisGame = result.uniqueIDForThisGame
  result.loadStats()
  # ROOT-level weather state. These are Game1 statics persisted on SaveGame
  # (dailyLuck, the sky flags, and tomorrow's forecast); loading them keeps a
  # mid-day reload under the same sky the port rendered before saving. Missing
  # nodes keep initGameSave's clear-sky defaults and are never fabricated.
  result.state.dailyLuck = parseFloat64Or(
    childNamed(result.root, "dailyLuck"), 0)
  result.state.isRaining = save_dom.parseBool(
    nodeText(childNamed(result.root, "isRaining")))
  result.state.isLightning = save_dom.parseBool(
    nodeText(childNamed(result.root, "isLightning")))
  result.state.isSnowing = save_dom.parseBool(
    nodeText(childNamed(result.root, "isSnowing")))
  result.state.isDebrisWeather = save_dom.parseBool(
    nodeText(childNamed(result.root, "isDebrisWeather")))
  let weatherForTomorrow = childNamed(result.root, "weatherForTomorrow")
  if not weatherForTomorrow.isNil:
    result.state.weatherForTomorrow = nodeText(weatherForTomorrow).strip

  result.parseInventory(result.state.farmer.maxItems)
  result.parseShippingBin()
  if not result.farmNode.isNil:
    result.loadFarm()
  result.loadFurniture()
  result.loadFridge()
  result.loadBuildings()
  result.loadCommunityCenter()
  result.loadFriendships()
  result.loadCraftingRecipes()
  result.loadCookingRecipes()
  result.initialState = result.state
  # Seq assignment shares the backing store; fridge operations shift elements
  # in place (delete), so give the baseline its own sequence.
  var fridgeCopy: seq[ItemStack]
  for item in result.state.fridge:
    fridgeCopy.add item
  result.initialState.fridge = fridgeCopy
  # Seq/Option payloads share their backing store after the object copy. Clone
  # the ones the carpenter mutates so a build/sale is visible to the
  # state != initialState check that decides whether to reserialize.
  result.initialState.buildings = @[]
  for building in result.state.buildings:
    var copy = building
    copy.animals = @[]
    for animal in building.animals:
      copy.animals.add animal
    result.initialState.buildings.add copy
  result.initialState.farmer.inventory.slots = @[]
  for slot in result.state.farmer.inventory.slots:
    result.initialState.farmer.inventory.slots.add slot
  # Table assignment shares the backing sequence. Deep-copy the mine table so
  # an in-place mutation of state can never leak into the round-trip baseline.
  result.initialState.minePermanentChanges = initTable[int, MineInfo]()
  for level, info in result.state.minePermanentChanges:
    result.initialState.minePermanentChanges[level] = info
  # Mail seqs share their backing store after the object copy; clone them for
  # the same reason as the mine table.
  result.initialState.farmer.mail = cloneMail(result.state.farmer.mail)
  result.initialState.farmer.questLog =
    cloneQuests(result.state.farmer.questLog)
  result.initialState.specialOrders =
    cloneOrders(result.state.specialOrders)
  result.initialState.communityCenter =
    cloneCommunityCenter(result.state.communityCenter)

proc summary*(save: SaveDocument): SaveSummary =
  result.farmerName = save.state.farmer.name
  result.money = save.state.farmer.money
  # S1: derive the resume location the way vanilla's loader effectively does.
  # Farmer.currentLocation is [XmlIgnore] (never persisted), so the durable
  # sources are <lastSleepLocation> on the player node and <disconnectLocation>
  # at root (Farmer.cs:907-917). Priority: lastSleepLocation ->
  # disconnectLocation -> homeLocation. loadSaveXml already folds a legacy
  # <currentLocation> into lastSleepLocation when present; we never fabricate
  # that node back out on write (syncState only updates existing nodes).
  var loc = save.state.farmer.lastSleepLocation
  if loc.len == 0:
    loc = nodeText(childNamed(save.root, "disconnectLocation"))
  if loc.len == 0:
    loc = save.state.farmer.homeLocation
  result.currentLocation = loc
  result.uniqueIDForThisGame = save.uniqueIDForThisGame
  result.latestID = save.latestID
  result.gameVersion = save.gameVersion
  result.dayOfMonth = save.state.date.day
  result.season = save.state.date.season.seasonName
  result.year = save.state.date.year

proc setMoney*(save: SaveDocument, money: int64): bool =
  if save.playerNode.isNil or childNamed(save.playerNode, "money").isNil:
    return false
  save.state.farmer.money = money
  true

proc newNilItemNode(): XmlNode =
  newXmlTree("Item", [], {"xsi:nil": "true"}.toXmlAttributes)

proc newItemText(tag, value: string): XmlNode =
  let node = newElement(tag)
  node.add newText(value)
  node


proc newIntText(tag: string, value: int): XmlNode =
  newItemText(tag, $value)


proc clearChildren(node: XmlNode) =
  if node.isNil:
    return
  while node.len > 0:
    node.delete(0)


proc syncInventory(save: SaveDocument) =
  ## Rebuild the array because slots can move and nil placeholders are part of
  ## the PC format. Existing item nodes are reused, preserving unknown fields.
  if save.itemsNode.isNil:
    return
  clearChildren(save.itemsNode)
  for slot in save.state.farmer.inventory.slots.mitems:
    if slot.isNone:
      save.itemsNode.add newNilItemNode()
    else:
      var item = slot.get
      if item.uid == 0:
        item.uid = save.allocUid()
        slot = some(item)
      var node: XmlNode
      if not save.itemNodes.hasKey(item.uid):
        node = createItemNode(item)
        save.itemNodes[item.uid] = node
      else:
        node = save.itemNodes[item.uid]
        syncItemNode(node, item)
      # A node may have lived in an equipment slot (syncEquipment renames the
      # tag); the inventory array always wants the generic Item element.
      node.tag = "Item"
      save.itemsNode.add node

proc detachItemNode(save: SaveDocument, node: XmlNode) =
  ## Removes `node` from the containers syncInventory/syncShippingBin/
  ## syncFridge rebuild, so moving it into an equipment slot never leaves the
  ## same node referenced twice in the DOM.
  for parent in [save.itemsNode, save.shippingBinNode, save.fridgeItemsNode]:
    if parent.isNil:
      continue
    for i in 0 ..< parent.len:
      if parent[i] == node:
        parent.delete(i)
        return

proc setPlayerItemNode(save: SaveDocument, tag: string,
                       item: Option[ItemStack]) =
  ## Writes one equipped-item element (<hat>, <boots>, ...). Existing children
  ## keep their position; a missing element is appended like XmlSerializer's
  ## declaration order.
  var existing = -1
  for i in 0 ..< save.playerNode.len:
    let child = save.playerNode[i]
    if child.kind == xnElement and child.tag == tag:
      existing = i
      break
  var node: XmlNode
  if item.isNone:
    node = newNilItemNode()
    node.tag = tag
  else:
    let equipped = item.get
    if save.itemNodes.hasKey(equipped.uid):
      node = save.itemNodes[equipped.uid]
      save.detachItemNode(node)
      syncItemNode(node, equipped)
    else:
      node = createItemNode(equipped)
      save.itemNodes[equipped.uid] = node
    node.tag = tag
  if existing >= 0:
    save.playerNode.delete(existing)
    save.playerNode.insert(node, existing)
  else:
    save.playerNode.add node

proc syncEquipment(save: SaveDocument) =
  ## Rewrites only the slots whose typed value changed; untouched equipment
  ## keeps its original XML byte-for-byte. Vanilla serializes the seven net
  ## references as elements, a null one as xsi:nil (Farmer.cs:hat/boots/...).
  let before = save.initialState.farmer.equipment
  let after = save.state.farmer.equipment
  for slot in EquipmentSlot:
    let oldItem = before.equipped(slot)
    let newItem = after.equipped(slot)
    if oldItem == newItem:
      continue
    save.setPlayerItemNode(slot.slotTag(), newItem)

proc syncShippingBin(save: SaveDocument) =
  if save.shippingBinNode.isNil:
    save.shippingBinNode = newElement("shippingBin")
    save.root.add save.shippingBinNode
  clearChildren(save.shippingBinNode)
  for item in save.state.shippingBin.mitems:
    if item.uid == 0:
      item.uid = save.allocUid()
    var node: XmlNode
    if not save.itemNodes.hasKey(item.uid):
      node = createItemNode(item)
      save.itemNodes[item.uid] = node
    else:
      node = save.itemNodes[item.uid]
      syncItemNode(node, item)
    node.tag = "Item"
    save.shippingBinNode.add node

proc syncCrop(save: SaveDocument, dirt: HoeDirtState) =
  let dirtNode = save.dirtNodes[dirt.uid]
  discard setChildText(dirtNode, "state", $dirt.state)
  if childNamed(dirtNode, "fertilizer").isNil and dirt.fertilizer.len > 0:
    dirtNode.add newItemText("fertilizer", dirt.fertilizer)
  elif dirt.fertilizer.len > 0:
    discard setChildText(dirtNode, "fertilizer", dirt.fertilizer)
  if dirt.crop.isNone:
    let cropNode = childNamed(dirtNode, "crop")
    if not cropNode.isNil:
      for i in 0 ..< dirtNode.len:
        if dirtNode[i] == cropNode:
          dirtNode.delete(i)
          break
    return
  let crop = dirt.crop.get
  let cropNode = save.cropNodes[crop.uid]
  discard setChildText(cropNode, "currentPhase", $crop.currentPhase)
  discard setChildText(cropNode, "dayOfCurrentPhase", $crop.dayOfCurrentPhase)
  discard setChildText(cropNode, "fullGrown", $crop.fullyGrown)
  discard setChildText(cropNode, "dead", $crop.dead)

proc ensureTerrainNodes(save: SaveDocument) =
  if save.farmNode.isNil:
    return
  if save.terrainNode.isNil:
    save.terrainNode = newElement("terrainFeatures")
    save.farmNode.add save.terrainNode

  for dirt in save.state.farm.terrain.mitems:
    if dirt.uid == 0 or not save.dirtNodes.hasKey(dirt.uid):
      if dirt.uid == 0:
        dirt.uid = save.allocUid()
      var cropNode: XmlNode
      if dirt.crop.isSome:
        var crop = dirt.crop.get
        if crop.uid == 0:
          crop.uid = save.allocUid()
          dirt.crop = some(crop)
        cropNode = createCropNode(crop)
        save.cropNodes[crop.uid] = cropNode
      let created = createDirtNode(dirt, cropNode)
      save.terrainNode.add created.item
      save.dirtNodes[dirt.uid] = created.feature
    else:
      if dirt.crop.isSome:
        var crop = dirt.crop.get
        if crop.uid == 0:
          crop.uid = save.allocUid()
          dirt.crop = some(crop)
        if not save.cropNodes.hasKey(crop.uid):
          let cropNode = createCropNode(crop)
          save.dirtNodes[dirt.uid].add cropNode
          save.cropNodes[crop.uid] = cropNode
  # Trees grown at runtime (seed spread) have no XML node yet. Vanilla's
  # terrainFeatures dictionary serializes them like any other entry; create
  # one so syncTerrainFeatures does not delete them as "not live".
  for tree in save.state.farm.trees:
    let tile = (tree.tileX, tree.tileY)
    if save.terrainFeatureNodes.hasKey(tile):
      continue
    let created = createTreeFeatureNode(tree)
    save.terrainNode.add created
    save.terrainFeatureNodes[tile] = created

proc ensureItemUids(save: SaveDocument) =
  for slot in save.state.farmer.inventory.slots.mitems:
    if slot.isSome:
      var item = slot.get
      if item.uid == 0:
        item.uid = save.allocUid()
        slot = some(item)
  for item in save.state.shippingBin.mitems:
    if item.uid == 0:
      item.uid = save.allocUid()

proc setGameState*(save: SaveDocument, state: var GameSave) =
  ## Adopt a simulation state (for example from FarmWorld) before serializing.
  ## Node identities already known to the document are retained, and newly
  ## created entities receive stable IDs that are written back to the caller.
  save.state = state
  save.ensureTerrainNodes()
  save.ensureItemUids()
  state = save.state

proc syncFriendships(save: SaveDocument) =
  ## Write back only the typed fields the social core owns (<Points>,
  ## <GiftsThisWeek>, <GiftsToday>, <TalkedToToday>, <Status>). Existing
  ## Friendship nodes are edited in place so every unknown sub-element or
  ## attribute survives verbatim; a friendship that did not exist at load is
  ## never fabricated into the DOM (vanilla creates entries lazily via
  ## Game1.cs:7349-7351, and the port must not diverge from that contract).
  if save.friendshipNode.isNil:
    return
  for name, state in save.state.friendships.mpairs:
    let node = save.friendshipNodes.getOrDefault(name)
    if node.isNil:
      continue
    if state.points != save.initialState.friendships.getOrDefault(name).points:
      discard setChildText(node, "Points", $state.points)
    if state.giftsThisWeek != save.initialState.friendships.getOrDefault(name).giftsThisWeek:
      discard setChildText(node, "GiftsThisWeek", $state.giftsThisWeek)
    if state.giftsToday != save.initialState.friendships.getOrDefault(name).giftsToday:
      discard setChildText(node, "GiftsToday", $state.giftsToday)
    if state.talkedToToday != save.initialState.friendships.getOrDefault(name).talkedToToday:
      discard setChildText(node, "TalkedToToday",
                           if state.talkedToToday: "true" else: "false")
    if state.status != save.initialState.friendships.getOrDefault(name).status:
      discard setChildText(node, "Status", friendshipStatusToText(state.status))
    let before = save.initialState.friendships.getOrDefault(name)
    if state.proposalRejected != before.proposalRejected:
      discard setChildText(node, "ProposalRejected",
                           if state.proposalRejected: "true" else: "false")
    if state.proposer != before.proposer:
      discard setChildText(node, "Proposer", $state.proposer)
    if state.roommateMarriage != before.roommateMarriage:
      discard setChildText(node, "RoommateMarriage",
                           if state.roommateMarriage: "true" else: "false")
    # WorldDate fields are edited only when they already exist in the DOM and
    # the new value is present: clearing a date would mean deleting a node, and
    # the byte-preserving contract prefers leaving an unknown node untouched.
    if state.lastGiftDate != before.lastGiftDate and state.lastGiftDate.isSome:
      let dateNode = childNamed(node, "LastGiftDate")
      if not dateNode.isNil:
        storeWorldDate(dateNode, state.lastGiftDate.get)
    if state.weddingDate != before.weddingDate and state.weddingDate.isSome:
      let dateNode = childNamed(node, "WeddingDate")
      if not dateNode.isNil:
        storeWorldDate(dateNode, state.weddingDate.get)
    if state.nextBirthingDate != before.nextBirthingDate and
       state.nextBirthingDate.isSome:
      let dateNode = childNamed(node, "NextBirthingDate")
      if not dateNode.isNil:
        storeWorldDate(dateNode, state.nextBirthingDate.get)

proc syncCraftingRecipes(save: SaveDocument) =
  ## Wave 4: append recipes learned since load to <craftingRecipes>. Existing
  ## entries are left untouched because the port does not rewrite times-crafted
  ## counts; anything vanilla wrote stays byte-for-byte. The node itself is
  ## created lazily only when there is something to add, matching how a real
  ## save omits it until the first recipe is learned.
  if save.craftingRecipesNode.isNil:
    save.craftingRecipesNode = newElement("craftingRecipes")
    save.playerNode.add(save.craftingRecipesNode)
  for recipeName in save.state.farmer.knownRecipes:
    if save.craftingRecipesValues.hasKey(recipeName):
      continue
    let itemNode = newElement("item")
    let keyNode = newElement("key")
    let nameNode = newElement("string")
    nameNode.add(newText(recipeName))
    keyNode.add(nameNode)
    itemNode.add(keyNode)
    let valueNode = newElement("value")
    let countNode = newElement("int")
    countNode.add(newText("0"))
    valueNode.add(countNode)
    itemNode.add(valueNode)
    save.craftingRecipesNode.add(itemNode)
    save.craftingRecipesValues[recipeName] = 0

proc syncCookingRecipes(save: SaveDocument) =
  ## Same DOM-preserving append as syncCraftingRecipes, against the sibling
  ## <cookingRecipes> node.
  if save.cookingRecipesNode.isNil:
    save.cookingRecipesNode = newElement("cookingRecipes")
    save.playerNode.add(save.cookingRecipesNode)
  for recipeName in save.state.farmer.knownCookingRecipes:
    if save.cookingRecipesValues.hasKey(recipeName):
      continue
    let itemNode = newElement("item")
    let keyNode = newElement("key")
    let nameNode = newElement("string")
    nameNode.add(newText(recipeName))
    keyNode.add(nameNode)
    itemNode.add(keyNode)
    let valueNode = newElement("value")
    let countNode = newElement("int")
    countNode.add(newText("0"))
    valueNode.add(countNode)
    itemNode.add(valueNode)
    save.cookingRecipesNode.add(itemNode)
    save.cookingRecipesValues[recipeName] = 0

proc syncFridge(save: SaveDocument) =
  ## Rebuild only the fridge Chest's <items> list from typed state, reusing
  ## retained item nodes by uid exactly like syncInventory. Every other Chest
  ## field (tint, lid frame, playerChest, ...) stays byte-for-byte.
  if save.fridgeNode.isNil:
    return
  if save.fridgeItemsNode.isNil:
    save.fridgeItemsNode = newElement("items")
    save.fridgeNode.add save.fridgeItemsNode
  clearChildren(save.fridgeItemsNode)
  for item in save.state.fridge.mitems:
    if item.uid == 0:
      item.uid = save.allocUid()
    var node: XmlNode
    if not save.itemNodes.hasKey(item.uid):
      node = createItemNode(item)
      save.itemNodes[item.uid] = node
    else:
      node = save.itemNodes[item.uid]
      syncItemNode(node, item)
    node.tag = "Item"
    save.fridgeItemsNode.add node

proc firstValueElement(item: XmlNode): XmlNode =
  ## First element under <item><value>: an <Object> for the object dictionary,
  ## a <TerrainFeature> for the terrain dictionary.
  let value = childNamed(item, "value")
  if value.isNil:
    return nil
  for child in value:
    if child.kind == xnElement:
      return child
  nil

proc syncFarmObjects(save: SaveDocument) =
  ## Keep the Farm <objects> dictionary in step with typed Paths litter:
  ## removed litter loses its <item>, replaced litter (overnight weeds can grow
  ## a stone/twig over an existing weed) is rebuilt in place, survivors get
  ## their health/flipped flags written back, and brand-new spawns gain full
  ## Object nodes. Non-litter object nodes are never touched, so chests,
  ## machines and forage still round-trip verbatim.
  if save.farmNode.isNil:
    return
  if save.objectsNode.isNil:
    if save.state.farm.objects.len == 0 and save.state.machines.len == 0:
      return
    # A brand-new Farm spawned Paths litter or machines into typed state before
    # any save existed; materialise the <objects> node on first write.
    save.objectsNode = newElement("objects")
    save.farmNode.add save.objectsNode
  var live: Table[(int, int), MapObjectState]
  for obj in save.state.farm.objects:
    live[(obj.tileX, obj.tileY)] = obj
  var tiles: seq[(int, int)]
  for tile in save.objectNodes.keys:
    tiles.add tile
  var removals: seq[(int, int)]
  for tile in tiles:
    let node = save.objectNodes[tile]
    if not live.hasKey(tile):
      removals.add tile
      continue
    let obj = live[tile]
    let valueNode = firstValueElement(node)
    let oldName =
      if valueNode.isNil: "" else: nodeText(childNamed(valueNode, "name"))
    let oldItemId =
      if valueNode.isNil: "" else: nodeText(childNamed(valueNode, "itemId"))
    if valueNode.isNil or
       (oldName.len > 0 and oldItemId.len > 0 and
        (oldName != obj.name or oldItemId != obj.itemId)):
      let created = createObjectNode(obj)
      var index = -1
      for i in 0 ..< save.objectsNode.len:
        if save.objectsNode[i] == node:
          index = i
          break
      if index >= 0:
        save.objectsNode.delete(index)
        save.objectsNode.insert(created, index)
      else:
        save.objectsNode.add created
      save.objectNodes[tile] = created
    else:
      # setChildText only edits an existing element; it never fabricates XML
      # for a hand-written fixture that omitted a field.
      discard setChildText(valueNode, "minutesUntilReady", $obj.health)
      discard setChildText(valueNode, "flipped", $obj.flipped)
  for tile in removals:
    let node = save.objectNodes[tile]
    save.objectNodes.del(tile)
    var index = -1
    for i in 0 ..< save.objectsNode.len:
      if save.objectsNode[i] == node:
        index = i
        break
    if index >= 0:
      save.objectsNode.delete(index)
  # Spawned forage that was picked up (or removed by the season change) loses
  # its retained node. Only tiles tracked on load are touched.
  var forageRemovals: seq[(int, int)]
  for tile in save.forageNodes.keys:
    if forageAt(save.state.farm.forage, tile[0], tile[1]) < 0:
      forageRemovals.add tile
  for tile in forageRemovals:
    let node = save.forageNodes[tile]
    save.forageNodes.del(tile)
    var index = -1
    for i in 0 ..< save.objectsNode.len:
      if save.objectsNode[i] == node:
        index = i
        break
    if index >= 0:
      save.objectsNode.delete(index)
  for obj in save.state.farm.objects:
    let tile = (obj.tileX, obj.tileY)
    if save.objectNodes.hasKey(tile):
      continue
    let created = createObjectNode(obj)
    save.objectsNode.add created
    save.objectNodes[tile] = created
  # Save dictionary order is gameplay-relevant: Utility.TryGetRandom picks an
  # entry by index. Removing a litter object and adding its replacement moves
  # it to the end of vanilla's NetDictionary, so when typed order and document
  # order diverge, refill the typed-litter slots in typed order. Non-litter
  # items keep their bytes and their positions; litter nodes themselves are
  # reused, so unknown per-object XML survives.
  var stateOrder: seq[(int, int)]
  for obj in save.state.farm.objects:
    stateOrder.add (obj.tileX, obj.tileY)
  var nodeTiles: seq[(XmlNode, (int, int))]
  for tile, node in save.objectNodes:
    nodeTiles.add (node, tile)
  var docOrder: seq[(int, int)]
  var litterSlots: seq[int]
  for i in 0 ..< save.objectsNode.len:
    let child = save.objectsNode[i]
    if child.kind != xnElement or child.tag != "item":
      continue
    for (node, tile) in nodeTiles:
      if node == child:
        litterSlots.add i
        docOrder.add tile
        break
  if docOrder != stateOrder and litterSlots.len == stateOrder.len:
    for i in countdown(litterSlots.high, 0):
      save.objectsNode.delete(litterSlots[i])
    for i, tile in stateOrder:
      save.objectsNode.insert(save.objectNodes[tile], litterSlots[i])
  # Typed machines are authoritative for the fields the machine model owns.
  # Loaded nodes are edited in place (unknown fields survive); a machine that
  # has no node yet gains the full <item> shape.
  for machine in save.state.machines:
    let tile = (machine.tileX, machine.tileY)
    if save.machineNodes.hasKey(tile):
      syncMachineObject(save.machineNodes[tile], machine)
    else:
      let created = createMachineObjectNode(machine)
      save.objectsNode.add created
      let valueNode = firstValueElement(created)
      if not valueNode.isNil:
        save.machineNodes[tile] = valueNode

proc initialTree(save: SaveDocument, x, y: int): TreeState =
  for tree in save.initialState.farm.trees:
    if tree.tileX == x and tree.tileY == y: return tree
  TreeState(tileX: x, tileY: y)

proc initialGrass(save: SaveDocument, x, y: int): GrassState =
  for grass in save.initialState.farm.grasses:
    if grass.tileX == x and grass.tileY == y: return grass
  GrassState(tileX: x, tileY: y)

proc syncTerrainFeatures(save: SaveDocument) =
  ## Typed state is authoritative for HoeDirt, Tree, Grass and Bush.
  ## Overnight weeds can destroy a tilled tile (GameLocation.cs:15413-15426) and
  ## a chopped tree/grass is removed, so any node whose tile no longer exists
  ## in the typed lists is deleted. Fields of surviving features are written
  ## only when they differ from the loaded state, so untouched features keep
  ## their original child elements.
  ## Flooring and other unmodelled features stay byte-for-byte untouched.
  if save.terrainNode.isNil:
    return
  var liveDirt: Table[(int, int), bool]
  for dirt in save.state.farm.terrain:
    liveDirt[(dirt.tileX, dirt.tileY)] = true
  var liveTrees: Table[(int, int), TreeState]
  for tree in save.state.farm.trees:
    liveTrees[(tree.tileX, tree.tileY)] = tree
  var liveGrass: Table[(int, int), GrassState]
  for grass in save.state.farm.grasses:
    liveGrass[(grass.tileX, grass.tileY)] = grass
  var liveBushes: Table[(int, int), BushState]
  for bush in save.state.farm.bushes:
    liveBushes[(bush.tileX, bush.tileY)] = bush
  var removals: seq[XmlNode]
  for item in save.terrainNode:
    if item.kind != xnElement or item.tag != "item":
      continue
    let feature = firstValueElement(item)
    if feature.isNil:
      continue
    let kind = if feature.xmlType.len > 0: feature.xmlType else: feature.tag
    let keyTile = childNamed(childNamed(item, "key"), "Vector2")
    let valueTile = childNamed(feature, "Tile")
    let tileX = parseIntOr(childNamed(keyTile, "X"),
                           parseIntOr(childNamed(valueTile, "X"), 0))
    let tileY = parseIntOr(childNamed(keyTile, "Y"),
                           parseIntOr(childNamed(valueTile, "Y"), 0))
    if kind == "HoeDirt":
      if not liveDirt.hasKey((tileX, tileY)):
        removals.add item
      continue
    if kind == "Tree":
      if not liveTrees.hasKey((tileX, tileY)):
        removals.add item
        continue
      let tree = liveTrees[(tileX, tileY)]
      let initial = save.initialTree(tileX, tileY)
      if tree.growthStage != initial.growthStage:
        discard setChildText(feature, "growthStage", $tree.growthStage)
      if tree.health != initial.health:
        discard setChildText(feature, "health", $tree.health)
      if tree.stump != initial.stump:
        discard setChildText(feature, "stump", $tree.stump)
      if tree.hasSeed != initial.hasSeed:
        discard setChildText(feature, "hasSeed", $tree.hasSeed)
      if tree.hasMoss != initial.hasMoss:
        discard setChildText(feature, "hasMoss", $tree.hasMoss)
      continue
    if kind == "Grass":
      if not liveGrass.hasKey((tileX, tileY)):
        removals.add item
        continue
      let grass = liveGrass[(tileX, tileY)]
      let initial = save.initialGrass(tileX, tileY)
      if grass.numberOfWeeds != initial.numberOfWeeds:
        discard setChildText(feature, "numberOfWeeds", $grass.numberOfWeeds)
      continue
    if kind == "Bush":
      if not liveBushes.hasKey((tileX, tileY)):
        removals.add item
        continue
      let bush = liveBushes[(tileX, tileY)]
      discard setChildText(feature, "tileSheetOffset", $bush.tileSheetOffset)
      continue
  for item in removals:
    var index = -1
    for i in 0 ..< save.terrainNode.len:
      if save.terrainNode[i] == item:
        index = i
        break
    if index >= 0:
      save.terrainNode.delete(index)

proc setNodeText(node: XmlNode, value: string) =
  ## Replaces the text child of a leaf node (xmltree exposes the text child,
  ## not a setter). Keeps the node's attributes and position.
  if node.isNil:
    return
  for child in node:
    if child.kind == xnText:
      child.text = value
      return
  node.add newText(value)

proc syncMailList(save: SaveDocument, node: var XmlNode, tag: string,
                  values: seq[string]) =
  ## Rewrites one mail container as repeated <string> children, keeping the
  ## element (and its attributes) in place. Only called when the typed seq
  ## differs from the loaded baseline, so untouched saves keep their bytes.
  if node.isNil:
    node = newElement(tag)
    save.playerNode.add node
  clearChildren(node)
  for value in values:
    node.add newItemText("string", value)

proc syncQuests(save: SaveDocument) =
  ## Writes back only the shared mutable quest fields on retained <Quest>
  ## nodes, and deletes a node only when the timed-quest pass removed it
  ## (Farmer.cs:3553-3560). Per-type and unknown fields are never touched.
  ## An entry accepted at runtime has no retained node yet: it gets one
  ## appended in the vanilla serializer shape (save_player.createQuestNode).
  for entry in save.state.farmer.questLog:
    var node = save.questNodes.getOrDefault(entry.id)
    if node.isNil:
      if save.initialState.farmer.questLog.findQuest(entry.id) >= 0:
        continue
      if save.questLogNode.isNil:
        save.questLogNode = newElement("questLog")
        save.playerNode.add save.questLogNode
      node = createQuestNode(entry)
      save.questLogNode.add node
      save.questNodes[entry.id] = node
      continue
    let index = save.initialState.farmer.questLog.findQuest(entry.id)
    if index < 0:
      # Runtime-created entry: it has no baseline in initialState, so write
      # every mutable field on each sync instead of diffing.
      discard setChildText(node, "accepted", $entry.accepted)
      discard setChildText(node, "completed", $entry.completed)
      discard setChildText(node, "dailyQuest", $entry.dailyQuest)
      discard setChildText(node, "daysLeft", $entry.daysLeft)
      discard setChildText(node, "moneyReward", $entry.moneyReward)
      discard setChildText(node, "number", $entry.number)
      discard setChildText(node, "numberKilled", $entry.numberKilled)
      continue
    let before = save.initialState.farmer.questLog[index]
    if entry.accepted != before.accepted:
      discard setChildText(node, "accepted", $entry.accepted)
    if entry.completed != before.completed:
      discard setChildText(node, "completed", $entry.completed)
    if entry.dailyQuest != before.dailyQuest:
      discard setChildText(node, "dailyQuest", $entry.dailyQuest)
    if entry.daysLeft != before.daysLeft:
      discard setChildText(node, "daysLeft", $entry.daysLeft)
    if entry.moneyReward != before.moneyReward:
      discard setChildText(node, "moneyReward", $entry.moneyReward)
    if entry.number != before.number:
      discard setChildText(node, "number", $entry.number)
    if entry.numberKilled != before.numberKilled:
      discard setChildText(node, "numberKilled", $entry.numberKilled)
  # Removed entries: drop exactly the retained node.
  for id, node in save.questNodes:
    if save.state.farmer.questLog.findQuest(id) >= 0:
      continue
    for index in 0 ..< save.questLogNode.len:
      if save.questLogNode[index] == node:
        save.questLogNode.delete(index)
        break

proc specialOrderNodeType(kind: OrderObjectiveKind): string =
  case kind
  of ookCollect: "CollectObjective"
  of ookDonate: "DonateObjective"
  of ookDeliver: "DeliverObjective"
  of ookFish: "FishObjective"
  of ookShip: "ShipObjective"
  of ookSlay: "SlayObjective"
  of ookGift: "GiftObjective"
  of ookReachMineFloor: "ReachMineFloorObjective"
  of ookJKScore: "JKScoreObjective"
  else: "OrderObjective"

proc createSpecialOrderNode(order: ActiveSpecialOrder): XmlNode =
  ## Minimal XmlSerializer-compatible <SpecialOrder> for an order accepted at
  ## runtime. Field order follows a real 1.6.15 save; XmlSerializer fills the
  ## rest with defaults, so a PC client can still read it.
  var children: seq[XmlNode]
  proc field(name, value: string) =
    children.add newItemText(name, value)
  for objective in order.objectives:
    var objectiveChildren: seq[XmlNode]
    objectiveChildren.add newItemText("currentCount", $objective.current)
    objectiveChildren.add newItemText("maxCount", $objective.maxCount)
    objectiveChildren.add newItemText("description", objective.text)
    objectiveChildren.add newItemText("failOnCompletion", "false")
    if objective.acceptedContextTags.len > 0:
      objectiveChildren.add newItemText("acceptableContextTagSets",
                                        objective.acceptedContextTags)
    if objective.dropBox.len > 0:
      objectiveChildren.add newItemText("dropBox", objective.dropBox)
    if objective.dropBoxLocation.len > 0:
      objectiveChildren.add newItemText("dropBoxGameLocation",
                                        objective.dropBoxLocation)
    children.add newXmlTree("objectives", objectiveChildren,
      {XsiTypeAttr: specialOrderNodeType(objective.kind)}.toXmlAttributes)
  if order.rewardMoney > 0:
    var rewardChildren: seq[XmlNode]
    rewardChildren.add newXmlTree("amount",
      @[newItemText("int", $order.rewardMoney)])
    rewardChildren.add newXmlTree("multiplier",
      @[newItemText("float", "1")])
    children.add newXmlTree("rewards", rewardChildren,
      {XsiTypeAttr: "MoneyReward"}.toXmlAttributes)
  if order.rewardMail.len > 0:
    var rewardChildren: seq[XmlNode]
    rewardChildren.add newItemText("noLetter", "false")
    var mails = newElement("grantedMails")
    for mail in order.rewardMail:
      mails.add newItemText("string", mail)
    rewardChildren.add mails
    rewardChildren.add newItemText("host", "false")
    children.add newXmlTree("rewards", rewardChildren,
      {XsiTypeAttr: "MailReward"}.toXmlAttributes)
  field "questKey", order.key
  field "questName", order.name
  field "questDescription", order.text
  field "requester", order.requester
  field "orderType", ""
  field "specialRule", ""
  field "readyForRemoval", "false"
  field "dueDate", $order.dueDate
  field "duration", (case order.duration
                     of 1: "TwoWeeks"
                     of 2: "Month"
                     else: "Week")
  field "questState", (case order.status
                       of osComplete: "Complete"
                       of osFailed: "Failed"
                       else: "InProgress")
  newXmlTree("SpecialOrder", children)

proc syncSpecialOrders(save: SaveDocument) =
  ## Writes only the typed fields on retained <SpecialOrder> nodes (objective
  ## currentCount, questState), appends a node for an order accepted at
  ## runtime, and deletes exactly the node of an order that was retired.
  if save.state.specialOrders == save.initialState.specialOrders:
    return
  for order in save.state.specialOrders:
    var node = save.specialOrderNodes.getOrDefault(order.key)
    if node.isNil:
      if save.specialOrdersNode.isNil:
        save.specialOrdersNode = newElement("specialOrders")
        save.root.add save.specialOrdersNode
      node = createSpecialOrderNode(order)
      save.specialOrdersNode.add node
      save.specialOrderNodes[order.key] = node
      continue
    var index = 0
    for child in node:
      if child.kind == xnElement and child.tag == "objectives":
        if index < order.objectives.len:
          discard setChildText(child, "currentCount",
                               $order.objectives[index].current)
        inc index
    let stateText = case order.status
      of osComplete: "Complete"
      of osFailed: "Failed"
      else: "InProgress"
    discard setChildText(node, "questState", stateText)
  var removed: seq[string]
  for key in save.specialOrderNodes.keys:
    if findOrder(save.state.specialOrders, key) < 0:
      removed.add key
  for key in removed:
    let node = save.specialOrderNodes[key]
    if not save.specialOrdersNode.isNil:
      for index in 0 ..< save.specialOrdersNode.len:
        if save.specialOrdersNode[index] == node:
          save.specialOrdersNode.delete(index)
          break
    save.specialOrderNodes.del(key)

proc syncFishCaught(save: SaveDocument) =
  ## Updates only the typed entries: existing <item> nodes keep their position
  ## and unknown siblings, new fish append one node in the vanilla serializer
  ## shape. The port only ever increments counts, never removes keys.
  if save.fishCaughtNode.isNil:
    save.fishCaughtNode = newElement("fishCaught")
    save.playerNode.add save.fishCaughtNode
  var entries: Table[string, XmlNode]
  for item in save.fishCaughtNode:
    if item.kind != xnElement or item.tag != "item":
      continue
    let id = nodeText(childNamed(childNamed(item, "key"), "string")).strip
    if id.len > 0:
      entries[id] = item
  for caught in save.state.farmer.fishCaught:
    let existing = entries.getOrDefault(caught.itemId)
    if existing.isNil:
      var item = newElement("item")
      var key = newElement("key")
      key.add newItemText("string", caught.itemId)
      var value = newElement("value")
      var counts = newElement("ArrayOfInt")
      counts.add newIntText("int", caught.count)
      counts.add newIntText("int", caught.maxSize)
      value.add counts
      item.add key
      item.add value
      save.fishCaughtNode.add item
    else:
      let counts = childNamed(childNamed(existing, "value"), "ArrayOfInt")
      if counts.isNil:
        continue
      var index = 0
      for number in counts:
        if number.kind == xnElement and number.tag == "int":
          if index == 0:
            setNodeText(number, $caught.count)
          elif index == 1:
            setNodeText(number, $caught.maxSize)
          inc index

proc syncFishingSkill(save: SaveDocument) =
  ## experiencePoints[1] and <fishingLevel> (Farmer.cs:3048, :3121-3137).
  if save.state.farmer.fishingExperience !=
     save.initialState.farmer.fishingExperience:
    if save.experienceNode.isNil:
      # Farmer.experiencePoints is NetArray<int, NetInt>(6) (Farmer.cs:211):
      # five skills plus the mastery slot, so create all six.
      save.experienceNode = newElement("experiencePoints")
      for _ in 0 ..< 6:
        save.experienceNode.add newIntText("int", 0)
      save.playerNode.add save.experienceNode
    var skill = 0
    for node in save.experienceNode:
      if node.kind == xnElement and node.tag == "int":
        if skill == 1:
          setNodeText(node, $save.state.farmer.fishingExperience)
        inc skill
  if save.state.farmer.fishingLevel != save.initialState.farmer.fishingLevel:
    if not setChildText(save.playerNode, "fishingLevel",
                        $save.state.farmer.fishingLevel):
      save.playerNode.add newIntText("fishingLevel",
                                     save.state.farmer.fishingLevel)

proc syncCombatSkill(save: SaveDocument) =
  ## health/maxHealth/combatLevel and experiencePoints[4] (Farmer.cs:662-664,
  ## :3048). Writes only when the typed value changed so an untouched save keeps
  ## its exact digits and node order.
  if save.state.farmer.health != save.initialState.farmer.health:
    if not setChildText(save.playerNode, "health", $save.state.farmer.health):
      save.playerNode.add newIntText("health", save.state.farmer.health)
  if save.state.farmer.maxHealth != save.initialState.farmer.maxHealth:
    if not setChildText(save.playerNode, "maxHealth",
                        $save.state.farmer.maxHealth):
      save.playerNode.add newIntText("maxHealth", save.state.farmer.maxHealth)
  if save.state.farmer.combatLevel != save.initialState.farmer.combatLevel:
    if not setChildText(save.playerNode, "combatLevel",
                        $save.state.farmer.combatLevel):
      save.playerNode.add newIntText("combatLevel",
                                     save.state.farmer.combatLevel)
  if save.state.farmer.combatXp != save.initialState.farmer.combatXp:
    if save.experienceNode.isNil:
      save.experienceNode = newElement("experiencePoints")
      for _ in 0 ..< 6:
        save.experienceNode.add newIntText("int", 0)
      save.playerNode.add save.experienceNode
    var skill = 0
    for node in save.experienceNode:
      if node.kind == xnElement and node.tag == "int":
        if skill == 4:
          setNodeText(node, $save.state.farmer.combatXp)
        inc skill

proc syncAnimalField(node: XmlNode, tag, value: string) =
  ## Writes the field only when the typed value differs from the text on disk:
  ## an untouched animal keeps its exact digits, and unknown siblings are
  ## never reordered or removed.
  let child = childNamed(node, tag)
  if child.isNil or nodeText(child).strip == value:
    return
  discard setChildText(node, tag, value)

proc animalItemId(item: XmlNode): int =
  ## The <key><long>id</long></key> of one animals dictionary entry.
  parseInt64Or(childNamed(childNamed(item, "key"), "long"), -1).int

proc animalValueNode(item: XmlNode): XmlNode =
  ## The <FarmAnimal> child of <value> (the value can also be xsi:nil).
  let value = childNamed(item, "value")
  if value.isNil:
    return nil
  for child in value:
    if child.kind == xnElement:
      return child

proc findAnimalItem(animalsNode: XmlNode, id: int): XmlNode =
  if animalsNode.isNil:
    return nil
  for item in animalsNode:
    if item.kind == xnElement and item.tag == "item" and
       animalItemId(item) == id:
      return item

proc ensureAnimalsNode(buildingNode: XmlNode, interiorName: string): XmlNode =
  ## Returns <indoors><GameLocation><animals>, creating the minimal interior
  ## when a building (from an older or hand-written save) has none.
  var indoors = childNamed(buildingNode, "indoors")
  if indoors.isNil:
    indoors = newElement("indoors")
    buildingNode.add indoors
  var location = childNamed(indoors, "GameLocation")
  if location.isNil:
    location = newXmlTree("GameLocation",
      @[newItemText("name", interiorName)],
      {XsiTypeAttr: "AnimalHouse"}.toXmlAttributes)
    indoors.add location
  var animalsNode = childNamed(location, "animals")
  if animalsNode.isNil:
    animalsNode = newElement("animals")
    location.add animalsNode
  animalsNode

proc syncAnimalsInBuilding(save: SaveDocument, buildingNode: XmlNode,
                           building: BuildingState,
                           animalHome: Table[int, int], buildingIndex: int) =
  ## Adds new animals, drops animals moved out or sold, and updates the typed
  ## fields of every animal that stayed. Unknown species and unknown fields
  ## are never touched.
  if building.animals.len == 0 and save.animalNodes.len == 0:
    return
  let animalsNode = ensureAnimalsNode(buildingNode, building.indoorsName)
  # Remove entries this building no longer owns. Only animals the port had
  # typed are candidates; an unknown FarmAnimal stays where it is.
  var remove: seq[int]
  for i in 0 ..< animalsNode.len:
    let item = animalsNode[i]
    if item.kind != xnElement or item.tag != "item":
      continue
    let id = animalItemId(item)
    if save.animalNodes.hasKey(id) and
       (not animalHome.hasKey(id) or animalHome[id] != buildingIndex):
      remove.add i
  for offset, index in remove:
    animalsNode.delete(index - offset)
  for animal in building.animals:
    var item = animalsNode.findAnimalItem(animal.id)
    if item.isNil:
      item = createAnimalNode(animal)
      animalsNode.add item
      save.animalNodes[animal.id] = animalValueNode(item)
    if save.animalNodes.hasKey(animal.id):
      let node = save.animalNodes[animal.id]
      node.syncAnimalField("type", animal.kind.typeName)
      if animal.name.len > 0 and childNamed(node, "name").isNil:
        node.add newItemText("name", animal.name)
      else:
        node.syncAnimalField("name", animal.name)
      node.syncAnimalField("friendshipTowardFarmer", $animal.friendship)
      node.syncAnimalField("age", $animal.age)
      node.syncAnimalField("daysOwned", $animal.daysOwned)
      node.syncAnimalField("health", $animal.health)
      node.syncAnimalField("produceQuality", $animal.produceQuality)
      node.syncAnimalField("daysSinceLastLay", $animal.daysSinceLastLay)
      node.syncAnimalField("happiness", $animal.happiness)
      node.syncAnimalField("fullness", $animal.fullness)
      node.syncAnimalField("wasPet", $animal.wasPet)
      node.syncAnimalField("wasAutoPet", $animal.wasAutoPet)
      node.syncAnimalField("allowReproduction", $animal.allowReproduction)
      node.syncAnimalField("ownerID", $animal.ownerId)
      node.syncAnimalField("currentProduce", $animal.currentProduce)
      node.syncAnimalField("moodMessage", $animal.moodMessage)

proc nextBuildingGuid(save: SaveDocument): string =
  ## Deterministic GUID-shaped id: unique inside one save, stable in tests.
  inc save.nextBuildingSerial
  "00000000-0000-0000-0000-" & toHex(save.nextBuildingSerial, 12).toLowerAscii

proc syncBuildingField(node: XmlNode, tag, value: string) =
  ## DOM-preserving write: only an existing tag changes, and only when its
  ## text differs. animalDoorOpenAmount is deliberately not synced because the
  ## port does not animate the door yet and "0" vs "0.0" would rewrite bytes.
  let child = childNamed(node, tag)
  if child.isNil or nodeText(child).strip == value:
    return
  discard setChildText(node, tag, value)

proc syncBuildingChildField(node: XmlNode, parentTag, tag, value: string) =
  let parent = childNamed(node, parentTag)
  if parent.isNil:
    return
  let child = childNamed(parent, tag)
  if child.isNil or nodeText(child).strip == value:
    return
  discard setChildText(parent, tag, value)

proc syncBuildingFields(node: XmlNode, building: BuildingState) =
  ## Only fields already present in the DOM are rewritten, so a minimal
  ## hand-written fixture round-trips byte-for-byte while a real save keeps
  ## every value current.
  node.syncBuildingField("tileX", $building.tileX)
  node.syncBuildingField("tileY", $building.tileY)
  node.syncBuildingField("tilesWide", $building.tilesWide)
  node.syncBuildingField("tilesHigh", $building.tilesHigh)
  if building.buildingType.len > 0:
    node.syncBuildingField("buildingType", building.buildingType)
  node.syncBuildingField("skinId", building.skinId)
  node.syncBuildingField("maxOccupants", $building.maxOccupants)
  node.syncBuildingField("currentOccupants", $building.animals.len)
  node.syncBuildingField("daysOfConstructionLeft",
                         $building.daysOfConstructionLeft)
  node.syncBuildingField("daysUntilUpgrade", $building.daysUntilUpgrade)
  node.syncBuildingField("upgradeName", building.upgradeName)
  node.syncBuildingField("hayCapacity", $building.hayCapacity)
  node.syncBuildingField("animalDoorOpen", $building.animalDoorOpen)
  node.syncBuildingField("magical", $building.magical)
  node.syncBuildingField("owner", $building.owner)
  node.syncBuildingChildField("humanDoor", "X", $building.humanDoorX)
  node.syncBuildingChildField("humanDoor", "Y", $building.humanDoorY)
  node.syncBuildingChildField("animalDoor", "X", $building.animalDoorX)
  node.syncBuildingChildField("animalDoor", "Y", $building.animalDoorY)
proc sameFootprint(node: XmlNode, building: BuildingState): bool =
  nodeText(childNamed(node, "buildingType")) == building.buildingType and
    parseIntOr(childNamed(node, "tileX"), -1) == building.tileX and
    parseIntOr(childNamed(node, "tileY"), -1) == building.tileY

proc syncBuildings(save: SaveDocument) =
  ## Mirrors the typed Building list into <buildings>: edits existing nodes in
  ## place, appends nodes for newly constructed buildings and removes nodes of
  ## demolished buildings. Unknown building/interior fields are preserved.
  if save.farmNode.isNil:
    return
  var buildingsNode = childNamed(save.farmNode, "buildings")
  if buildingsNode.isNil:
    if save.state.buildings.len == 0:
      return
    buildingsNode = newElement("buildings")
    save.farmNode.add buildingsNode
  var claimed = newSeq[bool](save.buildingNodes.len)
  var animalHome = initTable[int, int]()
  for i, building in save.state.buildings:
    for animal in building.animals:
      animalHome[animal.id] = i
  var newNodes: seq[XmlNode]
  for i, building in save.state.buildings:
    var node: XmlNode
    if building.id.len > 0:
      for j, candidate in save.buildingNodes:
        if not claimed[j] and
           nodeText(childNamed(candidate, "id")) == building.id:
          node = candidate
          claimed[j] = true
          break
    if node.isNil:
      for j, candidate in save.buildingNodes:
        if not claimed[j] and sameFootprint(candidate, building):
          node = candidate
          claimed[j] = true
          break
    if node.isNil and i < save.buildingNodes.len and not claimed[i]:
      node = save.buildingNodes[i]
      claimed[i] = true
    if node.isNil:
      node = createBuildingNode(building,
        if building.id.len > 0: building.id else: save.nextBuildingGuid)
      newNodes.add node
    if building.id.len == 0 and not childNamed(node, "id").isNil:
      discard setChildText(node, "id", "")

    syncBuildingFields(node, building)
    syncAnimalsInBuilding(save, node, building, animalHome, i)
  # Demolished buildings: drop their nodes, keep the document order of the
  # survivors and append the new ones after them.
  var kept: seq[XmlNode]
  for j, node in save.buildingNodes:
    if claimed[j]:
      kept.add node
  for node in newNodes:
    kept.add node
  if kept.len != save.buildingNodes.len or newNodes.len > 0:
    clearChildren(buildingsNode)
    for node in kept:
      buildingsNode.add node
  save.buildingNodes = kept

proc syncAnimals(save: SaveDocument) =
  ## Compatibility shim: the full pass lives in syncBuildings.
  save.syncBuildings()


proc syncMineChanges(save: SaveDocument) =
  ## Rebuilds <mine_permanentMineChanges> only when the typed table changed.
  ## The element is a SerializableDictionary<int, MineInfo>; XmlSerializer
  ## emits <item><key><int>level</int></key><value><MineInfo>... in field
  ## declaration order (MineInfo.cs:3-12).
  let node = childNamed(save.root, "mine_permanentMineChanges")
  if node.isNil:
    return
  clearChildren(node)
  var levels: seq[int]
  for level in save.state.minePermanentChanges.keys:
    levels.add level
  levels.sort()
  for level in levels:
    let info = save.state.minePermanentChanges[level]
    let item = newElement("item")
    let key = newElement("key")
    key.add newIntText("int", level)
    item.add key
    let value = newElement("value")
    let mineInfo = newElement("MineInfo")
    mineInfo.add newIntText("platformContainersLeft",
                            info.platformContainersLeft)
    mineInfo.add newIntText("chestsLeft", info.chestsLeft)
    mineInfo.add newIntText("coalCartsLeft", info.coalCartsLeft)
    mineInfo.add newIntText("elevator", info.elevator)
    value.add mineInfo
    item.add value
    node.add item

proc setElementText(node: XmlNode, value: string) =
  ## Sets the text of the element itself (unlike setChildText, which looks for
  ## a child element). Used for scalar net fields like <warehouse>.
  if node.isNil:
    return
  for child in node:
    if child.kind == xnText:
      child.text = value
      return
  node.add newText(value)

proc writeBoolArray(node: XmlNode, values: seq[bool]) =
  ## Rewrites the boolean payload under `node`, keeping an existing
  ## <ArrayOfBoolean> wrapper (only its children change).
  if node.isNil:
    return
  var target = node
  for child in node:
    if child.kind == xnElement and child.tag.startsWith("ArrayOf"):
      target = child
      break
  clearChildren(target)
  for value in values:
    target.add newItemText("boolean", $value)

proc syncBundleDictionary(node: XmlNode, values: Table[int, seq[bool]],
                          before: Table[int, seq[bool]]) =
  ## Updates existing <item> entries in document order and appends entries the
  ## state gained (a bundle deposited into for the first time). Entries whose
  ## value did not change keep their bytes.
  if node.isNil:
    return
  var nodes = initTable[int, XmlNode]()
  for item in node:
    if item.kind != xnElement or item.tag != "item":
      continue
    let index = parseIntOr(childNamed(childNamed(item, "key"), "int"), -1)
    if index >= 0:
      nodes[index] = item
  var indices: seq[int]
  for index in values.keys:
    indices.add index
  indices.sort()
  for index in indices:
    let item = nodes.getOrDefault(index)
    if not item.isNil:
      if before.getOrDefault(index) == values[index]:
        continue
      writeBoolArray(childNamed(item, "value"), values[index])
      continue
    let entry = newElement("item")
    let key = newElement("key")
    key.add newIntText("int", index)
    entry.add key
    let value = newElement("value")
    let array = newElement("ArrayOfBoolean")
    for slot in values[index]:
      array.add newItemText("boolean", $slot)
    value.add array
    entry.add value
    node.add entry

proc syncBundleRewards(node: XmlNode, values: Table[int, bool],
                       before: Table[int, bool]) =
  if node.isNil:
    return
  var nodes = initTable[int, XmlNode]()
  for item in node:
    if item.kind != xnElement or item.tag != "item":
      continue
    let index = parseIntOr(childNamed(childNamed(item, "key"), "int"), -1)
    if index >= 0:
      nodes[index] = item
  var indices: seq[int]
  for index in values.keys:
    indices.add index
  indices.sort()
  for index in indices:
    let item = nodes.getOrDefault(index)
    if not item.isNil:
      if before.getOrDefault(index) == values[index]:
        continue
      discard setChildText(childNamed(item, "value"), "boolean", $values[index])
      continue
    let entry = newElement("item")
    let key = newElement("key")
    key.add newIntText("int", index)
    entry.add key
    let value = newElement("value")
    value.add newItemText("boolean", $values[index])
    entry.add value
    node.add entry

proc syncCommunityCenter(save: SaveDocument) =
  ## Writes back only the typed CC fields, and only when they differ from the
  ## loaded baseline. A save without the CommunityCenter location is never
  ## extended: the port does not fabricate a whole GameLocation node.
  if save.ccNode.isNil:
    return
  let state = save.state.communityCenter
  let before = save.initialState.communityCenter
  syncBundleDictionary(save.bundlesNode, state.bundles, before.bundles)
  syncBundleRewards(save.bundleRewardsNode, state.bundleRewards,
                    before.bundleRewards)
  if not save.areasCompleteNode.isNil and
     state.areasComplete != before.areasComplete:
    writeBoolArray(save.areasCompleteNode, @(state.areasComplete))
  setElementText(save.warehouseNode, $state.warehouse)
  setElementText(save.starsNode, $state.stars)

proc syncState(save: SaveDocument) =
  save.syncAnimals()
  save.ensureTerrainNodes()
  save.syncTerrainFeatures()
  save.syncFarmObjects()
  discard setChildText(save.playerNode, "money", $save.state.farmer.money)
  discard setChildText(save.playerNode, "stamina", $save.state.farmer.stamina)
  discard setChildText(save.playerNode, "Speed", $save.state.farmer.speed)
  discard setChildText(save.playerNode, "FacingDirection", $save.state.farmer.facing)
  discard setChildText(save.playerNode, "farmingLevel", $save.state.farmer.farmingLevel)
  discard setChildText(save.playerNode, "lastSleepLocation",
                       save.state.farmer.lastSleepLocation)
  discard setGrandchildText(save.playerNode, "lastSleepPoint", "X",
                            $save.state.farmer.lastSleepPointX)
  discard setGrandchildText(save.playerNode, "lastSleepPoint", "Y",
                            $save.state.farmer.lastSleepPointY)
  discard setGrandchildText(save.playerNode, "Position", "X",
                            formatNumber(save.state.farmer.positionX))
  discard setGrandchildText(save.playerNode, "Position", "Y",
                            formatNumber(save.state.farmer.positionY))
  discard setChildText(save.playerNode, "dayOfMonthForSaveGame", $save.state.date.day)
  discard setChildText(save.playerNode, "seasonForSaveGame", $save.state.date.season.saveIndex)
  discard setChildText(save.playerNode, "yearForSaveGame", $save.state.date.year)
  discard setChildText(save.root, "dayOfMonth", $save.state.date.day)
  discard setChildText(save.root, "currentSeason", save.state.date.season.seasonName)
  discard setChildText(save.root, "year", $save.state.date.year)
  # ROOT-level weather state, written only when the typed value actually
  # changed. setChildText updates an existing node and returns false when the
  # node is absent, so an untouched save never gains fabricated weather nodes.
  if save.state.dailyLuck != save.initialState.dailyLuck:
    discard setChildText(save.root, "dailyLuck", $save.state.dailyLuck)
  if save.state.isRaining != save.initialState.isRaining:
    discard setChildText(save.root, "isRaining", $save.state.isRaining)
  if save.state.isLightning != save.initialState.isLightning:
    discard setChildText(save.root, "isLightning", $save.state.isLightning)
  if save.state.isSnowing != save.initialState.isSnowing:
    discard setChildText(save.root, "isSnowing", $save.state.isSnowing)
  if save.state.isDebrisWeather != save.initialState.isDebrisWeather:
    discard setChildText(save.root, "isDebrisWeather",
                         $save.state.isDebrisWeather)
  if save.state.weatherForTomorrow != save.initialState.weatherForTomorrow:
    discard setChildText(save.root, "weatherForTomorrow",
                         save.state.weatherForTomorrow)
  # Mine progress. setChildText never fabricates a missing node, preserving the
  # project rule for vanilla saves that lack these fields.
  if save.state.mineLowestLevelReached !=
       save.initialState.mineLowestLevelReached:
    discard setChildText(save.root, "mine_lowestLevelReached",
                         $save.state.mineLowestLevelReached)
  if save.state.mineLowestLevelReachedForOrder !=
       save.initialState.mineLowestLevelReachedForOrder:
    discard setChildText(save.root, "mine_lowestLevelReachedForOrder",
                         $save.state.mineLowestLevelReachedForOrder)
  if save.state.minePermanentChanges !=
       save.initialState.minePermanentChanges:
    save.syncMineChanges()
  if save.state.deepestMineLevel != save.initialState.deepestMineLevel:
    discard setChildText(save.playerNode, "deepestMineLevel",
                         $save.state.deepestMineLevel)
  if save.state.timesReachedMineBottom !=
       save.initialState.timesReachedMineBottom:
    discard setChildText(save.playerNode, "timesReachedMineBottom",
                         $save.state.timesReachedMineBottom)
  # S2: ROOT-level ids. setChildText only updates an existing node and returns
  # false otherwise; we never fabricate <uniqueIDForThisGame>/<latestID> into a
  # vanilla save that lacks them (they are always present in real 1.6.15 files,
  # SaveGame.cs:403/:411). Values come from typed state captured at load so a
  # round-trip reproduces the original digits verbatim.
  if save.uniqueIDForThisGame != 0:
    discard setChildText(save.root, "uniqueIDForThisGame",
                         $save.uniqueIDForThisGame)
  if save.latestID != 0:
    discard setChildText(save.root, "latestID", $save.latestID)
  # The day counter feeds every per-day RNG (Crop.cs:561); write the typed
  # value back in place when the stats dictionary already carries the key.
  let statsNode = childNamed(save.playerNode, "stats")
  if not statsNode.isNil:
    var wrote = false
    let values = childNamed(statsNode, "Values")
    if not values.isNil:
      for item in values:
        if item.kind != xnElement or item.tag != "item":
          continue
        let keyNode = childNamed(item, "key")
        if keyNode.isNil or
           nodeText(childNamed(keyNode, "string")).strip != "daysPlayed":
          continue
        let valueNode = childNamed(item, "value")
        if not valueNode.isNil:
          discard setChildText(valueNode, "unsignedInt",
                               $save.state.daysPlayed)
        wrote = true
        break
    if not wrote:
      let obsolete = childNamed(statsNode, "daysPlayed")
      # Modern saves keep this element as xsi:nil; only edit it when the
      # legacy pre-1.4 shape actually stored a number there.
      if not obsolete.isNil and nodeText(obsolete).strip.len > 0:
        discard setChildText(statsNode, "daysPlayed", $save.state.daysPlayed)
  # StepsTaken is the other Stats counter the weather seed consumes
  # (Game1.cs:7854). Mirror the daysPlayed write: update the Values entry in
  # place, falling back to the legacy element only when it carried a number.
  if save.state.farmer.stepsTaken != save.initialState.farmer.stepsTaken and
     not statsNode.isNil:
    var wroteSteps = false
    let values = childNamed(statsNode, "Values")
    if not values.isNil:
      for item in values:
        if item.kind != xnElement or item.tag != "item":
          continue
        let keyNode = childNamed(item, "key")
        if keyNode.isNil or
           nodeText(childNamed(keyNode, "string")).strip != "stepsTaken":
          continue
        let valueNode = childNamed(item, "value")
        if not valueNode.isNil:
          let text = $save.state.farmer.stepsTaken
          if not setChildText(valueNode, "unsignedInt", text):
            if not setChildText(valueNode, "int", text):
              discard setChildText(valueNode, "long", text)
        wroteSteps = true
        break
    if not wroteSteps:
      let obsolete = childNamed(statsNode, "stepsTaken")
      if not obsolete.isNil and nodeText(obsolete).strip.len > 0:
        discard setChildText(statsNode, "stepsTaken",
                             $save.state.farmer.stepsTaken)
  # Equipment first: it may move a node out of the inventory list, and
  # syncInventory then rebuilds that list without it.
  if save.state.farmer.equipment != save.initialState.farmer.equipment:
    save.syncEquipment()
  if save.state.farmer.inventory != save.initialState.farmer.inventory:
    save.syncInventory()
  if save.state.shippingBin != save.initialState.shippingBin:
    save.syncShippingBin()
  if save.state.friendships != save.initialState.friendships:
    save.syncFriendships()
  if save.state.farmer.knownRecipes != save.initialState.farmer.knownRecipes:
    save.syncCraftingRecipes()
  if save.state.farmer.knownCookingRecipes !=
       save.initialState.farmer.knownCookingRecipes:
    save.syncCookingRecipes()
  if save.state.fridge != save.initialState.fridge:
    save.syncFridge()
  if save.state.farmer.houseUpgradeLevel !=
       save.initialState.farmer.houseUpgradeLevel:
    discard setChildText(save.playerNode, "houseUpgradeLevel",
                         $save.state.farmer.houseUpgradeLevel)
  if save.state.farmer.fishCaught != save.initialState.farmer.fishCaught:
    save.syncFishCaught()
  if save.state.farmer.mail.received != save.initialState.farmer.mail.received:
    save.syncMailList(save.mailReceivedNode, "mailReceived",
                      save.state.farmer.mail.received)
  if save.state.farmer.mail.forTomorrow !=
       save.initialState.farmer.mail.forTomorrow:
    save.syncMailList(save.mailForTomorrowNode, "mailForTomorrow",
                      save.state.farmer.mail.forTomorrow)
  if save.state.farmer.mail.mailbox != save.initialState.farmer.mail.mailbox:
    save.syncMailList(save.mailboxNode, "mailbox",
                      save.state.farmer.mail.mailbox)
  if save.state.farmer.questLog != save.initialState.farmer.questLog:
    save.syncQuests()
  save.syncSpecialOrders()
  if save.state.communityCenter != save.initialState.communityCenter:
    save.syncCommunityCenter()
  if save.state.farmer.fishingExperience !=
       save.initialState.farmer.fishingExperience or
     save.state.farmer.fishingLevel != save.initialState.farmer.fishingLevel:
    save.syncFishingSkill()
  if save.state.farmer.health != save.initialState.farmer.health or
     save.state.farmer.maxHealth != save.initialState.farmer.maxHealth or
     save.state.farmer.combatLevel != save.initialState.farmer.combatLevel or
     save.state.farmer.combatXp != save.initialState.farmer.combatXp:
    save.syncCombatSkill()
  for dirt in save.state.farm.terrain:
    if save.dirtNodes.hasKey(dirt.uid):
      save.syncCrop(dirt)

proc toXml*(save: SaveDocument): string =
  ## Preserve exact bytes for an unmodified PC save. Changed saves keep the
  ## original XML prolog and serialize the entire retained DOM.
  if save.state == save.initialState:
    return save.originalXml
  save.syncState()
  save.dirty = true
  result = save.prolog
  result.add save.root, 0, 0, false
