## Save XML boundary for the MVP. The complete XML tree is retained, including
## nodes the port does not understand. Untouched documents return byte-for-byte
## source XML; typed mutations edit only their own nodes, then serialize the
## retained tree so unknown elements and attributes survive.

import std/[algorithm, options, sets, strutils, strtabs, tables, xmlparser, xmltree]
import ./[save_dom, save_farm, save_migrators, save_player, save_zlib]
import ./content/island_data
import ./sim/[animals, calendar, community_center, crops, equipment, forage,
                 island, items, mines, model, museum, placement, resources,
                 special_orders, terrain_features]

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
    # Farm tappers on trees: typed TapperState plus the original <Object> node
    # (heldObject/readyForHarvest/minutesUntilReady sync in place).
    tapperNodes: Table[(int, int), XmlNode]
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
    # <eventsSeen> (Farmer.cs:237, serialized :2129). Retained like the mail
    # containers so sync rewrites only this node.
    eventsSeenNode: XmlNode
    # <basicShipped> (Farmer.cs:748-749, serialized :2187). Retained so the
    # perfection reader can consult membership and new shipments append to the
    # existing dictionary without rewriting the untouched counts.
    basicShippedNode: XmlNode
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
    # ArchaeologyHouse GameLocation plus its <museumPieces> dictionary
    # (LibraryMuseum.cs:47-50) and the root-level <lostBooksFound> counter.
    # The location node is optional: a save without it keeps the default
    # state and sync never fabricates a whole GameLocation.
    museumNode: XmlNode
    museumPiecesNode: XmlNode
    # Ginger Island Field Office GameLocation (IslandFieldOffice.cs:42-88).
    # Optional: a save without the location keeps default progress and sync
    # never fabricates a whole GameLocation.
    fieldOfficeNode: XmlNode
    lostBooksNode: XmlNode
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
    # <disconnectLocation> text captured at load. summary() reads the live
    # tree when it is present, but releaseDom may drop that tree, so the
    # resume location has to survive in the typed shell too.
    disconnectLocation: string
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
    # Placed Chests keyed by (location, tileX, tileY). chestNodes is the
    # <item> entry in that location's <objects> dictionary and chestItemsNodes
    # its <Object><items> list, so sync rewrites only the item list (or the
    # tile key when a chest moves) and every other Chest field stays verbatim.
    chestNodes: Table[(string, int, int), XmlNode]
    chestItemsNodes: Table[(string, int, int), XmlNode]
    chestObjectsNodes: Table[string, XmlNode]
    # Loaded chest keys in state.chests order, so a moved chest can still find
    # its original <item> node by index.
    chestKeys: seq[(string, int, int)]
    # Placed Crab Pots keyed by (location, tileX, tileY). The entry node is the
    # <item> in that location's <objects> dictionary; sync edits only the
    # fields CrabPotState owns (bait/heldObject/readyForHarvest).
    crabPotNodes: Table[(string, int, int), XmlNode]
    crabPotObjectsNodes: Table[string, XmlNode]
    crabPotKeys: seq[(string, int, int)]
    # Slime Hutch interior <objects> (SlimeHutch.cs:91-105): typed (BC)56
    # Slime Balls. One <objects> node per building key plus the exact <item>
    # nodes it came from, so a collected ball deletes only its entry and a
    # newly dropped ball appends a full node while every other hutch object
    # (troughs, sprinklers) stays in the DOM verbatim.
    slimeBallObjectsNodes: Table[string, XmlNode]
    slimeBallNodes: Table[(string, int, int), XmlNode]
    # AnimalHouse interior <objects> spawned floor drops (FarmAnimal.cs:1082-
    # 1092): the overnight produce is an ordinary Object with isSpawnedObject
    # true, keyed by tile. One retained node per entry so a collected drop
    # deletes exactly its item and a new drop appends a full entry while hay,
    # troughs and every other object keep their bytes.
    floorObjectsNodes: Table[string, XmlNode]
    floorNodes: Table[(string, int, int), XmlNode]
    # FarmHouse <furniture> container plus one retained node per typed entry,
    # in the same order as state.furniture. Added furniture appends a node;
    # removed furniture deletes exactly its node.
    furnitureNode: XmlNode
    furnitureNodes: seq[XmlNode]
    # DecoratableLocation pattern dictionaries on the FarmHouse location
    # (DecoratableLocation.cs:25-47). Retained so sync edits entries in place.
    wallpaperNode: XmlNode
    floorNode: XmlNode
    # Family: <spouse> on the player, plus the FarmHouse location's
    # <cribStyle> and <characters> entries typed into FarmerState.spouse,
    # cribStyle, children and pet. Nodes are retained so sync edits only the
    # owned fields and unknown Child/Pet/NPC fields stay byte-for-byte.
    spouseNode: XmlNode
    # <JOTPKProgress> (Farmer.cs:860) retained so sync edits only owned fields
    # and every unknown JOTPKProgress member survives round-trip.
    jotpkNode: XmlNode
    farmHouseNode: XmlNode
    charactersNode: XmlNode
    childNodes: seq[XmlNode]
    petNode: XmlNode
    # ShopLocation player-sold stock (ShopLocation.cs:9-13): the retained
    # <itemsFromPlayerToSell> and <itemsToStartSellingTomorrow> nodes per
    # location name ("SeedShop"/"FishShop"). Optional: a save without them
    # keeps default state and sync never fabricates a whole GameLocation.
    shopSellNodes: Table[string, XmlNode]
    shopTomorrowNodes: Table[string, XmlNode]

proc allocUid(save: SaveDocument): int =
  inc save.nextUid
  save.nextUid

proc buildingKey(building: BuildingState, index: int): string =
  ## Stable key for per-building interior bookkeeping across load and sync.
  ## Buildings normally carry a GUID; hand-written fixtures may not, so the
  ## typed list index is the fallback.
  if building.id.len > 0: building.id else: "#" & $index

proc isSlimeHutch(building: BuildingState): bool =
  building.indoorsName == "SlimeHutch" or
    building.buildingType.contains("Slime Hutch")

proc collectCombinedRings(node: XmlNode, tags: var seq[string]) =
  ## CombinedRing.combinedRings (CombinedRing.cs:15) is a NetList of Ring
  ## children. ItemStack has no field for them, so each nested ring id is
  ## flattened into a context tag for sim/equipment; nested combined rings are
  ## unwrapped too, exactly like CombineRings copies their contents
  ## (CombinedRing.cs:75-79).
  if node.isNil or node.kind != xnElement:
    return
  for child in node:
    if child.kind != xnElement:
      continue
    let id = nodeText(childNamed(child, "itemId"))
    if id.len > 0 and id != "880":
      tags.add(CombinedRingTag & id)
    collectCombinedRings(childNamed(child, "combinedRings"), tags)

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
  # Sheet index used by menus/HUD icons. Tools and weapons serialize their
  # MenuSpriteIndex (Tool.cs:1081-1085, ToolDataDefinition.cs:43); objects
  # serialize parentSheetIndex. Read-only: syncItemNode never rewrites these
  # fields, so untouched nodes keep their bytes. Absent means -1 ("no icon"),
  # not 0: the old default made every loaded item claim springobjects cell 0
  # (the colored-square bug in the hotbar/inventory).
  item.spriteIndex = -1
  for fieldName in ["indexOfMenuItemView", "IndexOfMenuItemView",
                    "parentSheetIndex"]:
    let spriteNode = childNamed(node, fieldName)
    if spriteNode != nil:
      item.spriteIndex = parseIntOr(spriteNode, -1)
      break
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
  # Object.orderData is a NetString compared by Item.canStackWith
  # (Object.cs:460-461, Item.cs:735-738). Read-only: the writer never rewrites
  # the node, so round-trips keep its original bytes.
  item.orderData = nodeText(childNamed(node, "orderData"))
  item.defenseBonus = parseIntOr(childNamed(node, "defenseBonus"), 0)
  item.immunityBonus = parseIntOr(childNamed(node, "immunityBonus"), 0)
  # Fields ItemStack does not type but equipment effects read: the rings
  # nested in a CombinedRing and a trinket's generation seed.
  item.contextTags = @[]
  collectCombinedRings(childNamed(node, "combinedRings"), item.contextTags)
  for tag in parseEnchantmentTags(childNamed(node, "enchantments")):
    item.contextTags.add tag
  let generationSeed = childNamed(node, "generationSeed")
  if not generationSeed.isNil:
    item.contextTags.add TrinketSeedTag & nodeText(generationSeed).strip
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

proc objectValueNode(item: XmlNode): XmlNode
proc isSlimeBallObject(obj: XmlNode): bool

proc loadSlimeHutchInto(save: SaveDocument, building: var BuildingState,
                        buildingNode: XmlNode, buildingIndex: int) =
  ## SlimeHutch fields inside the building's <indoors><GameLocation>:
  ## <slimeMatingsLeft>, <waterSpots> (NetArray<bool>, SlimeHutch.cs:14-18)
  ## and the <characters> GreenSlime entries (GreenSlime.cs:40-97). Every
  ## node stays in the DOM; only the values the sim owns are typed.
  let indoors = childNamed(buildingNode, "indoors")
  if indoors.isNil:
    return
  let location = childNamed(indoors, "GameLocation")
  if location.isNil:
    return
  building.slimeMatingsLeft =
    parseIntOr(childNamed(location, "slimeMatingsLeft"), 0)
  let spots = childNamed(location, "waterSpots")
  if not spots.isNil:
    var i = 0
    for child in spots:
      if child.kind != xnElement or i >= building.slimeWaterSpots.len:
        continue
      building.slimeWaterSpots[i] = save_dom.parseBool(nodeText(child))
      inc i
  if building.isSlimeHutch:
    # SlimeHutch.DayUpdate parks each (BC)56 ball in the interior
    # <objects> dictionary (SlimeHutch.cs:91-105), so a save made before the
    # ball is collected must restore it as a collectible ball. Every other
    # object in the dictionary stays untouched in the DOM.
    let objects = childNamed(location, "objects")
    if not objects.isNil:
      let key = buildingKey(building, buildingIndex)
      save.slimeBallObjectsNodes[key] = objects
      for entry in objects:
        if entry.kind != xnElement or entry.tag != "item":
          continue
        let objectNode = objectValueNode(entry)
        if not objectNode.isSlimeBallObject:
          continue
        let keyTile = childNamed(childNamed(entry, "key"), "Vector2")
        let valueTile = childNamed(objectNode, "tileLocation")
        let tileX = parseIntOr(childNamed(keyTile, "X"),
                               parseIntOr(childNamed(valueTile, "X"), 0))
        let tileY = parseIntOr(childNamed(keyTile, "Y"),
                               parseIntOr(childNamed(valueTile, "Y"), 0))
        if save.slimeBallNodes.hasKey((key, tileX, tileY)):
          continue
        building.slimeBalls.add SlimeBall(x: tileX, y: tileY)
        save.slimeBallNodes[(key, tileX, tileY)] = entry
  let characters = childNamed(location, "characters")
  if characters.isNil:
    return
  for node in characters:
    if node.kind != xnElement or node.xmlType != "GreenSlime":
      continue
    let pos = childNamed(node, "Position")
    let colorNode = childNamed(node, "color")
    var color = ""
    if not colorNode.isNil:
      color = nodeText(childNamed(colorNode, "R")).strip & "," &
              nodeText(childNamed(colorNode, "G")).strip & "," &
              nodeText(childNamed(colorNode, "B")).strip & "," &
              nodeText(childNamed(colorNode, "A")).strip
    building.slimes.add SlimeSaveState(
      id: building.slimes.len + 1,
      name: nodeText(childNamed(node, "name")).strip,
      color: color,
      cute: save_dom.parseBool(nodeText(childNamed(node, "cute"))),
      ageUntilFullGrown: parseIntOr(childNamed(node, "ageUntilFullGrown"), 0),
      health: parseIntOr(childNamed(node, "health"), 0),
      tileX: int(parseFloatOr(childNamed(pos, "X"), 0) / 64.0),
      tileY: int(parseFloatOr(childNamed(pos, "Y"), 0) / 64.0))

proc objectValueNode(item: XmlNode): XmlNode =
  ## The <Object> of a <item> in a GameLocation <objects> dictionary, or nil.
  if item.kind != xnElement or item.tag != "item":
    return nil
  let value = childNamed(item, "value")
  if value.isNil:
    return nil
  for child in value:
    if child.kind == xnElement:
      return child
  nil

proc isSlimeBallObject(obj: XmlNode): bool =
  ## A (BC)56 Slime Ball is a big-craftable Object (SlimeHutch.cs:100). 1.6
  ## writes itemId "56"; legacy-shaped fixtures may only carry
  ## parentSheetIndex, so both are accepted when bigCraftable is true.
  if obj.isNil or not save_dom.parseBool(
      nodeText(childNamed(obj, "bigCraftable"))):
    return false
  let itemId = nodeText(childNamed(obj, "itemId")).strip
  if itemId.len > 0:
    return itemId == "56"
  nodeText(childNamed(obj, "parentSheetIndex")).strip == "56"

proc hayObjectNode(item: XmlNode): XmlNode =
  ## The <Object> of a <item> in a GameLocation <objects> dictionary, or nil.
  objectValueNode(item)

proc isHayObject(item: XmlNode): bool =
  ## Hay is Object item 178 (AnimalHouse.cs:64-82, :195-225).
  let obj = hayObjectNode(item)
  not obj.isNil and
    nodeText(childNamed(obj, "parentSheetIndex")).strip == "178"

proc objectTile(objectNode: XmlNode): (int, int) =
  ## A GameLocation object's tile from its tileLocation (the dictionary key is
  ## read by the caller; the Object's own field is the fallback).
  let tile = childNamed(objectNode, "tileLocation")
  (parseIntOr(childNamed(tile, "X"), 0),
   parseIntOr(childNamed(tile, "Y"), 0))

proc isSpawnedFloorObject(obj: XmlNode): bool =
  ## Overnight animal produce is an ordinary Object placed by
  ## Utility.spawnObjectAround (FarmAnimal.cs:1082-1092), which sets
  ## isSpawnedObject and canBeGrabbed. Hay (:208-215) and slime balls
  ## (SlimeHutch.cs:100) are added directly and never carry the flag, so the
  ## flag alone separates a floor drop from the other interior objects.
  if obj.isNil or not save_dom.parseBool(
      nodeText(childNamed(obj, "isSpawnedObject"))):
    return false
  not isHayObject(obj) and not isSlimeBallObject(obj)

proc loadFloorItemsInto(save: SaveDocument, building: var BuildingState,
                        buildingNode: XmlNode, buildingIndex: int) =
  ## <indoors><GameLocation><objects> spawned drops -> BuildingState.floor.
  ## Every entry stays in the DOM; the retained node lets sync delete exactly
  ## the drop that was picked up.
  let indoors = childNamed(buildingNode, "indoors")
  if indoors.isNil:
    return
  let location = childNamed(indoors, "GameLocation")
  if location.isNil:
    return
  let objects = childNamed(location, "objects")
  if objects.isNil:
    return
  let key = buildingKey(building, buildingIndex)
  for entry in objects:
    if entry.kind != xnElement or entry.tag != "item":
      continue
    let objectNode = objectValueNode(entry)
    if not objectNode.isSpawnedFloorObject:
      continue
    let keyTile = childNamed(childNamed(entry, "key"), "Vector2")
    let valueTile = childNamed(objectNode, "tileLocation")
    let tileX = parseIntOr(childNamed(keyTile, "X"),
                           parseIntOr(childNamed(valueTile, "X"), 0))
    let tileY = parseIntOr(childNamed(keyTile, "Y"),
                           parseIntOr(childNamed(valueTile, "Y"), 0))
    if save.floorNodes.hasKey((key, tileX, tileY)):
      continue
    let itemId = nodeText(childNamed(objectNode, "itemId")).strip
    if itemId.len == 0:
      continue
    building.floor.add FloorItem(
      itemId: itemId,
      quality: parseIntOr(childNamed(objectNode, "quality"), 0),
      tileX: tileX, tileY: tileY)
    save.floorObjectsNodes[key] = objects
    save.floorNodes[(key, tileX, tileY)] = entry

proc objectStack(obj: XmlNode): int =
  let node = if childNamed(obj, "stack").isNil: childNamed(obj, "Stack")
             else: childNamed(obj, "stack")
  max(1, parseIntOr(node, 1))

proc hayInLocation(location: XmlNode): int =
  ## Sum of the hay stacks on the interior's Trough objects. The port keeps a
  ## single house total; the trough tile of each object is not needed here.
  let objects = childNamed(location, "objects")
  if objects.isNil:
    return 0
  for item in objects:
    if item.isHayObject:
      result += item.hayObjectNode.objectStack

proc setObjectStack(obj: XmlNode, value: int) =
  var node = childNamed(obj, "stack")
  if node.isNil:
    node = childNamed(obj, "Stack")
  if not node.isNil:
    discard setChildText(obj, node.tag, $value)

proc syncHayInBuilding(buildingNode: XmlNode, building: BuildingState) =
  ## Mirrors the typed house hay back into the existing (O)178 objects of the
  ## interior. Untouched saves are not rewritten: the pass returns as soon as
  ## the DOM total already matches. Removing hay deletes surplus item nodes;
  ## adding hay beyond the existing troughs grows the last stack, because the
  ## port does not know which trough is free at save time.
  let indoors = childNamed(buildingNode, "indoors")
  if indoors.isNil:
    return
  let location = childNamed(indoors, "GameLocation")
  if location.isNil:
    return
  let objects = childNamed(location, "objects")
  if objects.isNil:
    return
  var hayItems: seq[XmlNode]
  var current = 0
  for item in objects:
    if item.isHayObject:
      hayItems.add item
      current += item.hayObjectNode.objectStack
  if current == building.hay:
    return
  var remaining = building.hay
  var kept: seq[XmlNode]
  for child in objects:
    if not child.isHayObject:
      kept.add child
      continue
    if remaining <= 0:
      continue
    let give = min(remaining, child.hayObjectNode.objectStack)
    child.hayObjectNode.setObjectStack(give)
    remaining -= give
    kept.add child
  if remaining > 0 and kept.len > 0:
    # Grow the last hay stack rather than fabricate a trough object.
    for item in countdown(kept.len - 1, 0):
      if kept[item].isHayObject:
        let obj = kept[item].hayObjectNode
        obj.setObjectStack(obj.objectStack + remaining)
        break
  clearChildren(objects)
  for child in kept:
    objects.add child

proc findItemPayload(node: XmlNode): XmlNode =
  ## First element under `node` that looks like a serialized Item (has an
  ## <itemId> child). FishPond stores output/neededItem as NetRef<Item>, whose
  ## exact wrapper tag varies; matching on the payload keeps the reader
  ## tolerant of <Object>, <Item> or the field element itself.
  if node.isNil or node.kind != xnElement:
    return nil
  if not childNamed(node, "itemId").isNil:
    return node
  for child in node:
    result = findItemPayload(child)
    if not result.isNil:
      return

proc loadPondInto(node: XmlNode, building: var BuildingState) =
  ## Typed read of the FishPond NetFields (FishPond.cs:36-65). Unknown pond
  ## nodes stay in the DOM untouched.
  building.pondFishType = nodeText(childNamed(node, "fishType"))
  building.pondLastUnlockedPopulationGate =
    parseIntOr(childNamed(node, "lastUnlockedPopulationGate"), 0)
  building.pondHasCompletedRequest =
    save_dom.parseBool(nodeText(childNamed(node, "hasCompletedRequest")))
  building.pondGoldenAnimalCracker =
    save_dom.parseBool(nodeText(childNamed(node, "goldenAnimalCracker")))
  building.pondNeededItemCount =
    parseIntOr(childNamed(node, "neededItemCount"), 0)
  building.pondDaysSinceSpawn =
    parseIntOr(childNamed(node, "daysSinceSpawn"), 0)
  building.pondNettingStyle =
    parseIntOr(childNamed(node, "nettingStyle"), 0)
  building.pondSeedOffset =
    parseIntOr(childNamed(node, "seedOffset"), 0)
  building.pondHasSpawnedFish =
    save_dom.parseBool(nodeText(childNamed(node, "hasSpawnedFish")))
  let needed = findItemPayload(childNamed(node, "neededItem"))
  if not needed.isNil:
    building.pondNeededItemId = nodeText(childNamed(needed, "itemId"))
  let output = findItemPayload(childNamed(node, "output"))
  if not output.isNil:
    building.pondOutputItemId = nodeText(childNamed(output, "itemId"))
    building.pondOutputItemCount =
      parseIntOr(childNamed(output, "stack"), 1)

proc loadBuildings(save: SaveDocument) =
  if save.farmNode.isNil:
    return
  let buildingsNode = childNamed(save.farmNode, "buildings")
  if buildingsNode.isNil:
    return
  var buildingIndex = 0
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
      building.hay = hayInLocation(location)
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
    save.loadSlimeHutchInto(building, node, buildingIndex)
    save.loadFloorItemsInto(building, node, buildingIndex)
    loadPondInto(node, building)
    save.state.buildings.add building
    save.buildingNodes.add node
    inc buildingIndex

proc loadLocationLightLevels(save: SaveDocument) =
  ## Typed read of every saved GameLocation's <lightLevel> NetFloat
  ## (GameLocation.cs:342-343, serialized by :751). The DOM node stays the
  ## source of truth: nothing here is written back, so an untouched save still
  ## round-trips byte-for-byte and a runtime lamp toggle is not persisted by
  ## this lane.
  let locations = childNamed(save.root, "locations")
  if locations.isNil:
    return
  for location in locations:
    if location.kind != xnElement:
      continue
    let name = nodeText(childNamed(location, "name")).strip()
    if name.len == 0:
      continue
    let raw = nodeText(childNamed(location, "lightLevel")).strip()
    if raw.len == 0:
      continue
    try:
      save.state.locationLightLevels[name] = parseFloat(raw)
    except ValueError:
      discard

proc loadFurniture(save: SaveDocument) =
  let locations = childNamed(save.root, "locations")
  if locations.isNil:
    return
  for location in locations:
    if location.kind != xnElement:
      continue
    if nodeText(childNamed(location, "name")) != "FarmHouse":
      continue
    save.furnitureNode = childNamed(location, "furniture")
    let furnitureNode = save.furnitureNode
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
        flipped: save_dom.parseBool(nodeText(childNamed(node, "flipped"))),
        furnitureType: parseIntOr(childNamed(node, "furniture_type"), 0),
        rotations: parseIntOr(childNamed(node, "rotations"), 1),
        currentRotation: parseIntOr(childNamed(node, "currentRotation"), 0),
        isTable: save_dom.parseBool(nodeText(childNamed(node, "isTable")))
      )
      save.furnitureNodes.add node
    return

proc locationNamed*(root: XmlNode, name: string): XmlNode =
  ## First <GameLocation> whose <name> matches, or nil. Used by the chest and
  ## decoration loaders, which need a specific location's child nodes.
  let locations = childNamed(root, "locations")
  if locations.isNil:
    return nil
  for location in locations:
    if location.kind != xnElement:
      continue
    if nodeText(childNamed(location, "name")).strip == name:
      return location
  nil

proc loadIslandProgress(save: SaveDocument) =
  ## Types the IslandFieldOffice GameLocation fields the port owns
  ## (IslandFieldOffice.cs:42-88): the 11-piece donation list, the four
  ## restored exhibits, the two survey plants and the daily failure latch.
  ## The location node is optional and never fabricated on sync.
  let location = locationNamed(save.root, FieldOfficeLocationName)
  if location.isNil:
    return
  save.fieldOfficeNode = location
  var progress = initIslandProgress()
  let pieces = childNamed(location, "piecesDonated")
  if not pieces.isNil:
    # NetList<bool> may serialize its payload directly or under an
    # <ArrayOfBoolean> wrapper; both are accepted.
    var source = pieces
    for child in pieces:
      if child.kind == xnElement and child.tag.startsWith("ArrayOf"):
        source = child
        break
    var index = 0
    for item in source:
      if item.kind != xnElement:
        continue
      if save_dom.parseBool(nodeText(item)):
        progress.fossilPiecesDonated.incl index
      inc index
  if save_dom.parseBool(nodeText(childNamed(location,
                                            "centerSkeletonRestored"))):
    progress.fieldOfficeRestored.incl "skeleton"
  if save_dom.parseBool(nodeText(childNamed(location, "snakeRestored"))):
    progress.fieldOfficeRestored.incl "snake"
  if save_dom.parseBool(nodeText(childNamed(location, "batRestored"))):
    progress.fieldOfficeRestored.incl "bat"
  if save_dom.parseBool(nodeText(childNamed(location, "frogRestored"))):
    progress.fieldOfficeRestored.incl "frog"
  progress.plantsRestoredLeft =
    save_dom.parseBool(nodeText(childNamed(location, "plantsRestoredLeft")))
  progress.plantsRestoredRight =
    save_dom.parseBool(nodeText(childNamed(location, "plantsRestoredRight")))
  progress.hasFailedSurveyToday =
    save_dom.parseBool(nodeText(childNamed(location, "hasFailedSurveyToday")))
  progress.surveyPurpleFlower = progress.plantsRestoredLeft
  progress.surveyPurpleStarfish = progress.plantsRestoredRight
  save.state.islandProgress = progress

proc loadContainers(save: SaveDocument) =
  ## Types Chest Objects in the two locations the port can walk: FarmHouse and
  ## Farm. Each <Object xsi:type="Chest"> keeps its node; only <items> is typed.
  ## Capacity follows Chest.GetActualCapacity (Chest.cs:891-906), so a BigChest
  ## keeps 70 slots and a Mini Shipping Bin 9.
  for locationName in ["FarmHouse", "Farm"]:
    let location = locationNamed(save.root, locationName)
    if location.isNil:
      continue
    let objects = childNamed(location, "objects")
    if objects.isNil:
      continue
    save.chestObjectsNodes[locationName] = objects
    for entry in objects:
      if entry.kind != xnElement or entry.tag != "item":
        continue
      let value = childNamed(entry, "value")
      if value.isNil:
        continue
      var objectNode: XmlNode
      for candidate in value:
        if candidate.kind == xnElement:
          objectNode = candidate
          break
      if objectNode.isNil or objectNode.xmlType != "Chest":
        continue
      let keyTile = childNamed(childNamed(entry, "key"), "Vector2")
      let valueTile = childNamed(objectNode, "tileLocation")
      let tileX = parseIntOr(childNamed(keyTile, "X"),
                             parseIntOr(childNamed(valueTile, "X"), 0))
      let tileY = parseIntOr(childNamed(keyTile, "Y"),
                             parseIntOr(childNamed(valueTile, "Y"), 0))
      let special =
        specialFromName(nodeText(childNamed(objectNode, "specialChestType")).strip)
      var chest = ChestState(location: locationName, tileX: tileX,
        tileY: tileY,
        itemId: nodeText(childNamed(objectNode, "itemId")),
        name: nodeText(childNamed(objectNode, "name")),
        special: special, items: initChestItems(special))
      let itemsNode = childNamed(objectNode, "items")
      if not itemsNode.isNil:
        save.chestItemsNodes[(locationName, tileX, tileY)] = itemsNode
        var slot = 0
        for itemChild in itemsNode:
          if itemChild.kind != xnElement or itemChild.tag != "Item":
            continue
          if slot >= chest.items.slots.len:
            break
          chest.items.slots[slot] = save.parseItemNode(itemChild)
          inc slot
      save.chestNodes[(locationName, tileX, tileY)] = entry
      save.chestKeys.add (locationName, tileX, tileY)
      save.state.chests.add chest

proc loadCrabPots(save: SaveDocument) =
  ## Types every placed CrabPot Object (itemId 710) in any location's
  ## <objects> dictionary. Crab pots live in water on every outdoor map, not
  ## just the Farm, so unlike chests this scan is not location-limited.
  let locations = childNamed(save.root, "locations")
  if locations.isNil:
    return
  for location in locations:
    if location.kind != xnElement:
      continue
    let name = nodeText(childNamed(location, "name")).strip
    let objects = childNamed(location, "objects")
    if objects.isNil:
      continue
    for entry in objects:
      if entry.kind != xnElement or entry.tag != "item":
        continue
      let value = childNamed(entry, "value")
      if value.isNil:
        continue
      var objectNode: XmlNode
      for candidate in value:
        if candidate.kind == xnElement:
          objectNode = candidate
          break
      if objectNode.isNil:
        continue
      let keyTile = childNamed(childNamed(entry, "key"), "Vector2")
      let valueTile = childNamed(objectNode, "tileLocation")
      let tileX = parseIntOr(childNamed(keyTile, "X"),
                             parseIntOr(childNamed(valueTile, "X"), 0))
      let tileY = parseIntOr(childNamed(keyTile, "Y"),
                             parseIntOr(childNamed(valueTile, "Y"), 0))
      let pot = parseCrabPotObject(objectNode, name, tileX, tileY)
      if pot.isNone:
        continue
      save.crabPotNodes[(name, tileX, tileY)] = entry
      save.crabPotObjectsNodes[name] = objects
      save.crabPotKeys.add (name, tileX, tileY)
      save.state.crabPots.add pot.get

proc loadPatternDict(node: XmlNode, target: var Table[string, string]) =
  ## One DecoratableLocation pattern dictionary:
  ## <appliedWallpaper><SerializableDictionaryOfStringString><item>
  ## <key><string>Bedroom</string></key><value><string>85</string></value>...
  if node.isNil:
    return
  var dict = node
  for child in node:
    if child.kind == xnElement:
      dict = child
      break
  for item in dict:
    if item.kind != xnElement or item.tag != "item":
      continue
    let key = nodeText(childNamed(childNamed(item, "key"), "string")).strip
    let value = nodeText(childNamed(childNamed(item, "value"), "string")).strip
    if key.len > 0:
      target[key] = value

proc loadDecorations(save: SaveDocument) =
  ## FarmHouse wallpaper/flooring (DecoratableLocation.cs:25-47).
  let location = locationNamed(save.root, "FarmHouse")
  if location.isNil:
    return
  save.wallpaperNode = childNamed(location, "appliedWallpaper")
  save.floorNode = childNamed(location, "appliedFloor")
  loadPatternDict(save.wallpaperNode, save.state.appliedWallpaper)
  loadPatternDict(save.floorNode, save.state.appliedFloor)

proc loadFridge(save: SaveDocument) =
  ## FarmHouse fridge (FarmHouse.cs:26-33) and house upgrade level. The fridge
  ## is a Chest serialized as <fridge> with its own <items> list; we type the
  ## items and keep the Chest node so sync rewrites only that list.
  save.state.farmer.houseUpgradeLevel =
    parseIntOr(childNamed(save.playerNode, "houseUpgradeLevel"), 0)
  save.state.farmer.trashCanLevel =
    parseIntOr(childNamed(save.playerNode, "trashCanLevel"), 0)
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
    # Tappers are ordinary Objects too, but their output comes from the tree's
    # Data/WildTrees TapItems, not Data/Machines (Tree.cs:1347-1373).
    let tapper = parseTapperObject(objectNode, tileX, tileY)
    if tapper.isSome:
      save.state.farm.tappers.add tapper.get
      save.tapperNodes[(tileX, tileY)] = objectNode
      save.state.farm.otherObjectTiles.incl (tileX, tileY)
      continue
    # Simple placeables (sprinklers, torches, fences, gates) are ordinary
    # Object dictionary entries too (Object.cs:6194-7065, Fence.cs:14-136).
    # Type them so tool removal, day upkeep and the shipping/bin save sync can
    # see them; their retained node keeps every unknown field.
    let placedId = nodeText(childNamed(objectNode, "itemId"))
    let placedKind = placeableKindForId(placedId)
    if placedKind != pkLitter:
      let fenceHealth =
        float(parseFloat64Or(childNamed(objectNode, "health"), 0.0))
      save.state.farm.objects.add MapObjectState(
        tileX: tileX,
        tileY: tileY,
        itemId: placedId,
        spriteIndex: nodeText(childNamed(objectNode, "parentSheetIndex")),
        name: nodeText(childNamed(objectNode, "name")),
        category: parseIntOr(childNamed(objectNode, "category"), 0),
        price: parseIntOr(childNamed(objectNode, "price"), 0),
        health: parseIntOr(childNamed(objectNode, "minutesUntilReady"), 0),
        flipped: save_dom.parseBool(nodeText(childNamed(objectNode, "flipped"))),
        kind: placedKind,
        bigCraftable:
          save_dom.parseBool(nodeText(childNamed(objectNode, "bigCraftable"))),
        isOn: save_dom.parseBool(nodeText(childNamed(objectNode, "isOn"))),
        gateOpen: parseIntOr(childNamed(objectNode, "gatePosition"), 0) != 0,
        fenceHealth: fenceHealth,
        fenceMaxHealth: float(parseFloat64Or(
          childNamed(objectNode, "maxHealth"), fenceHealth)))
      save.objectNodes[(tileX, tileY)] = item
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

proc loadMuseum(save: SaveDocument) =
  ## Types the ArchaeologyHouse location's <museumPieces> dictionary
  ## (LibraryMuseum.cs:47-50, NetVector2Dictionary<string, NetString>) and the
  ## root-level <lostBooksFound> (the world net state counter the library
  ## reads at LibraryMuseum.cs:190-196). Unknown children stay in the DOM.
  let locations = childNamed(save.root, "locations")
  if not locations.isNil:
    for location in locations:
      if location.kind != xnElement:
        continue
      if nodeText(childNamed(location, "name")).strip == "ArchaeologyHouse":
        save.museumNode = location
        break
  if not save.museumNode.isNil:
    save.museumPiecesNode = childNamed(save.museumNode, "museumPieces")
    if not save.museumPiecesNode.isNil:
      for item in save.museumPiecesNode:
        if item.kind != xnElement or item.tag != "item":
          continue
        let key = childNamed(childNamed(item, "key"), "Vector2")
        let itemId = nodeText(childNamed(childNamed(item, "value"), "string")).strip
        if key.isNil or itemId.len == 0:
          continue
        let x = parseIntOr(childNamed(key, "X"), -1)
        let y = parseIntOr(childNamed(key, "Y"), -1)
        if x < 0 or y < 0:
          continue
        save.state.museum.pieces[(x, y)] = itemId
  save.lostBooksNode = childNamed(save.root, "lostBooksFound")
  if not save.lostBooksNode.isNil:
    save.state.museum.lostBooksFound = parseIntOr(save.lostBooksNode, 0)

proc loadFarm(save: SaveDocument) =
  save.loadFarmObjects()
  save.state.piecesOfHay = parseIntOr(childNamed(save.farmNode, "piecesOfHay"), 0)
  # Farm.grandpaScore / hasSeenGrandpaNote (Farm.cs:90-91, :106). The score is
  # really the candle count; the shrine interaction reads and rewrites it.
  save.state.farm.grandpaScore =
    parseIntOr(childNamed(save.farmNode, "grandpaScore"), 0)
  save.state.farm.hasSeenGrandpaNote =
    save_dom.parseBool(nodeText(childNamed(save.farmNode, "hasSeenGrandpaNote")))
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
    if featureKind == "FruitTree":
      # Net fields serialized by XmlSerializer in declaration order
      # (FruitTree.cs:52-118). Old saves may only have the obsolete treeType;
      # treeId wins when both exist (:55-61).
      var fruitTree = FruitTreeState(
        tileX: tileX, tileY: tileY,
        growthStage: parseIntOr(childNamed(feature, "growthStage"), 0),
        treeId: nodeText(childNamed(feature, "treeId")),
        daysUntilMature:
          parseIntOr(childNamed(feature, "daysUntilMature"),
                     FruitTreeDaysUntilMaturity),
        growthRate: parseIntOr(childNamed(feature, "growthRate"), 1),
        struckByLightningCountdown:
          parseIntOr(childNamed(feature, "struckByLightningCountdown"), 0),
        health: float(parseFloat64Or(childNamed(feature, "health"), 10.0)),
        flipped: save_dom.parseBool(nodeText(childNamed(feature, "flipped"))),
        stump: save_dom.parseBool(nodeText(childNamed(feature, "stump"))),
        greenHouseTileTree: save_dom.parseBool(
          nodeText(childNamed(feature, "greenHouseTileTree"))))
      if fruitTree.treeId.len == 0:
        fruitTree.treeId = nodeText(childNamed(feature, "treeType"))
      let fruitNode = childNamed(feature, "fruit")
      if not fruitNode.isNil:
        for fruitItem in fruitNode:
          if fruitItem.kind != xnElement:
            continue
          var id = nodeText(childNamed(fruitItem, "itemId"))
          if id.len == 0:
            id = nodeText(childNamed(fruitItem, "parentSheetIndex"))
          if id.len > 0:
            fruitTree.fruit.add id
      save.state.farm.fruitTrees.add fruitTree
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

proc loadShopPlayerItems(save: SaveDocument) =
  ## Types ShopLocation.itemsFromPlayerToSell/itemsToStartSellingTomorrow for
  ## SeedShop and FishShop (ShopLocation.cs:9-13). The location and list nodes
  ## are retained so sync rewrites only these lists; a save without them keeps
  ## an empty table and the round trip untouched.
  for name in ["SeedShop", "FishShop"]:
    let location = locationNamed(save.root, name)
    if location.isNil:
      continue
    var entry = ShopPlayerItems()
    let sellNode = childNamed(location, "itemsFromPlayerToSell")
    if not sellNode.isNil:
      save.shopSellNodes[name] = sellNode
      for node in sellNode:
        if node.kind != xnElement:
          continue
        let item = save.parseItemNode(node)
        if item.isSome:
          entry.itemsFromPlayerToSell.add item.get
    let tomorrowNode = childNamed(location, "itemsToStartSellingTomorrow")
    if not tomorrowNode.isNil:
      save.shopTomorrowNodes[name] = tomorrowNode
      for node in tomorrowNode:
        if node.kind != xnElement:
          continue
        let item = save.parseItemNode(node)
        if item.isSome:
          entry.itemsToStartSellingTomorrow.add item.get
    save.state.shopPlayerItems[name] = entry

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
    let timesCrafted = parseIntOr(childNamed(valueNode, "int"), 0)
    save.craftingRecipesValues[recipeName] = timesCrafted
    if timesCrafted > 0:
      save.state.farmer.craftedRecipes.incl(recipeName)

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

proc newWorldDateNode(name: string, date: GameDate): XmlNode =
  ## A fresh WorldDate element in the same child order as a PC save
  ## (WorldDate.cs:26-80). Only used when the family system sets a date on a
  ## save that had no such node.
  newXmlTree(name, [
    newItemText("Year", $date.year),
    newItemText("Season", seasonKey(date.season)),
    newItemText("DayOfMonth", $date.day)
  ])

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

proc loadGiftedItems(save: SaveDocument) =
  ## <giftedItems> (Farmer.cs:766, :2263) is a
  ## SerializableDictionary<string, SerializableDictionary<string,int>>:
  ##   <giftedItems><item><key><string>Haley</string></key>
  ##     <value><dictionary><item><key><string>18</string></key>
  ##       <value><int>8</int></value></item>...</dictionary></value></item>
  ##   </giftedItems>
  ## The counts feed the ProfileMenu gift log through
  ## hasGiftTasteBeenRevealed (Farmer.cs:3176-3200).
  let node = childNamed(save.playerNode, "giftedItems")
  if node.isNil:
    return
  for item in node:
    if item.kind != xnElement or item.tag != "item":
      continue
    let keyNode = childNamed(item, "key")
    let valueNode = childNamed(item, "value")
    if keyNode.isNil or valueNode.isNil:
      continue
    let npcName = nodeText(childNamed(keyNode, "string")).strip
    if npcName.len == 0:
      continue
    var entries = initTable[string, int]()
    let dict = childNamed(valueNode, "dictionary")
    if not dict.isNil:
      for entry in dict:
        if entry.kind != xnElement or entry.tag != "item":
          continue
        let itemKey = nodeText(childNamed(childNamed(entry, "key"), "string")).strip
        let count = parseIntOr(childNamed(childNamed(entry, "value"), "int"), 0)
        if itemKey.len > 0:
          entries[itemKey] = count
    save.state.farmer.giftedItems[npcName] = entries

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

proc loadFamily(save: SaveDocument) =
  ## Type <spouse>, the FarmHouse crib and its <characters> Child/Pet entries
  ## (Farmer.cs:802/1534-1552, FarmHouse.cs cribStyle, Child.cs, Pet.cs).
  ## Unknown NPC fields stay in the DOM; only the fields the family system owns
  ## are copied into the typed state.
  save.spouseNode = childNamed(save.playerNode, "spouse")
  if not save.spouseNode.isNil:
    save.state.farmer.spouse = nodeText(save.spouseNode).strip
  save.farmHouseNode = locationNamed(save.root, "FarmHouse")
  if save.farmHouseNode.isNil:
    return
  save.state.farmer.cribStyle =
    parseIntOr(childNamed(save.farmHouseNode, "cribStyle"), 0)
  save.charactersNode = childNamed(save.farmHouseNode, "characters")
  if save.charactersNode.isNil:
    return
  for node in save.charactersNode:
    if node.kind != xnElement:
      continue
    case node.xmlType
    of "Child":
      let pos = childNamed(node, "Position")
      save.state.farmer.children.add ChildState(
        name: nodeText(childNamed(node, "name")).strip,
        daysOld: parseIntOr(childNamed(node, "daysOld"), 0),
        ageStage: parseIntOr(childNamed(node, "age"), 0),
        isMale: nodeText(childNamed(node, "gender")).strip == "Male",
        darkSkinned: save_dom.parseBool(
          nodeText(childNamed(node, "darkSkinned"))),
        idOfParent: parseInt64Or(childNamed(node, "idOfParent"), 0),
        positionX: parseFloatOr(childNamed(pos, "X"), 0),
        positionY: parseFloatOr(childNamed(pos, "Y"), 0))
      save.childNodes.add node
    of "Pet":
      let pos = childNamed(node, "Position")
      save.state.farmer.pet = some(PetState(
        name: nodeText(childNamed(node, "name")).strip,
        petType: nodeText(childNamed(node, "petType")).strip,
        breed: nodeText(childNamed(node, "whichBreed")).strip,
        friendship: parseIntOr(childNamed(node, "friendshipTowardFarmer"), 0),
        tileX: int(parseFloatOr(childNamed(pos, "X"), 0) / 64.0),
        tileY: int(parseFloatOr(childNamed(pos, "Y"), 0) / 64.0),
        facing: parseIntOr(childNamed(node, "FacingDirection"), 2)))
      save.petNode = node

proc parseJotpkProgress(node: XmlNode): JotpkProgressState =
  ## JOTPKProgress fields (AbigailGame.cs:64-115) from a <JOTPKProgress>
  ## element. Absent fields keep the NetField defaults.
  if node.isNil or node.kind != xnElement:
    return
  result.bulletDamage = parseIntOr(childNamed(node, "bulletDamage"), 0)
  result.fireSpeedLevel = parseIntOr(childNamed(node, "fireSpeedLevel"), 0)
  result.ammoLevel = parseIntOr(childNamed(node, "ammoLevel"), 0)
  result.spreadPistol =
    save_dom.parseBool(nodeText(childNamed(node, "spreadPistol")))
  result.runSpeedLevel = parseIntOr(childNamed(node, "runSpeedLevel"), 0)
  result.lives = parseIntOr(childNamed(node, "lives"), 0)
  result.coins = parseIntOr(childNamed(node, "coins"), 0)
  result.score = parseIntOr(childNamed(node, "score"), 0)
  result.died = save_dom.parseBool(nodeText(childNamed(node, "died")))
  result.whichRound = parseIntOr(childNamed(node, "whichRound"), 0)
  result.whichWave = parseIntOr(childNamed(node, "whichWave"), 0)
  result.heldItem = parseIntOr(childNamed(node, "heldItem"), -100)
  result.world = parseIntOr(childNamed(node, "world"), 0)
  result.waveTimer = parseIntOr(childNamed(node, "waveTimer"), 0)
  let chances = childNamed(node, "monsterChances")
  if not chances.isNil:
    for child in chances:
      if child.kind != xnElement:
        continue
      result.monsterChances.add(
        (x: parseFloat64Or(childNamed(child, "X"), 0.0),
         y: parseFloat64Or(childNamed(child, "Y"), 0.0)))

proc loadSaveXml*(xml: string): SaveDocument =
  ## Raises XmlError for malformed input. Callers should retain the original
  ## file until a newly serialized save has passed PC round-trip validation.
  # S4: 1.6 may write the save as a zlib stream (SaveGame.cs:627-633). Decode
  # it first, then parse the XML. The document keeps the *decompressed* XML as
  # its original bytes, so an untouched compressed save still round-trips
  # byte-for-byte at the XML level; saving writes plain XML again (vanilla
  # reads both forms).
  var source = xml
  if isZlib(source):
    source = inflateZlib(source)
  new(result)
  result.root = parseXml(source)
  result.originalXml = source
  let disconnectNode = childNamed(result.root, "disconnectLocation")
  if not disconnectNode.isNil:
    result.disconnectLocation = nodeText(disconnectNode)
  let rootStart = source.find("<SaveGame")
  if rootStart > 0:
    result.prolog = source[0 ..< rootStart]
  result.playerNode = childNamed(result.root, "player")
  if result.playerNode.isNil:
    raise newException(ValueError, "save XML has no player node")
  result.itemsNode = childNamed(result.playerNode, "items")
  result.farmNode = findFarm(result.root)
  result.itemNodes = initTable[int, XmlNode]()
  result.cropNodes = initTable[int, XmlNode]()
  result.dirtNodes = initTable[int, XmlNode]()
  result.objectNodes = initTable[(int, int), XmlNode]()
  result.tapperNodes = initTable[(int, int), XmlNode]()
  result.slimeBallObjectsNodes = initTable[string, XmlNode]()
  result.slimeBallNodes = initTable[(string, int, int), XmlNode]()
  result.floorObjectsNodes = initTable[string, XmlNode]()
  result.floorNodes = initTable[(string, int, int), XmlNode]()
  result.friendshipNodes = initTable[string, XmlNode]()
  result.craftingRecipesValues = initTable[string, int]()
  result.cookingRecipesValues = initTable[string, int]()
  result.questNodes = initTable[string, XmlNode]()
  result.specialOrderNodes = initTable[string, XmlNode]()
  result.state.locationLightLevels = initTable[string, float]()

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
  # open legacy/unversioned test saves. zlib-framed input was already decoded
  # at the top of this proc (save_zlib), so the DOM here is always plain XML.
  result.gameVersion = nodeText(childNamed(result.root, "gameVersion"))
  # Save migrations (SaveMigrator.ApplySaveFixes, SaveGame.cs:1243-1247) run
  # before the typed load so the state below reflects the migrated DOM. Only
  # explicitly versioned saves older than this build are touched; unversioned
  # fixtures and current saves keep their exact bytes.
  let migration = migrateSaveDom(result.root, result.gameVersion)
  if migration.migrated:
    var migrated = result.prolog
    migrated.add result.root, 0, 0, false
    result.originalXml = migrated
  # SaveGame root strings (SaveGame.cs:62-64, :370-378): vanilla always writes
  # them, but an absent node stays "" rather than being invented.
  result.state = initGameSave()
  result.state.samBandName = nodeText(childNamed(result.root, "samBandName"))
  result.state.elliottBookName =
    nodeText(childNamed(result.root, "elliottBookName"))
  result.state.farmer.name = nodeText(childNamed(result.playerNode, "name"))
  result.state.farmer.farmName = nodeText(childNamed(result.playerNode, "farmName"))
  # Farmer.favoriteThing (Farmer.cs:804-806), read by dialogue's %favorite.
  result.state.farmer.favoriteThing =
    nodeText(childNamed(result.playerNode, "favoriteThing"))
  result.state.farmer.money = parseIntOrZero(nodeText(childNamed(result.playerNode, "money")))
  # Farmer.clubCoins (Farmer.cs:619) is a plain public int, serialized as
  # <clubCoins>; the casino wallet the minigames spend.
  result.state.farmer.clubCoins =
    parseIntOr(childNamed(result.playerNode, "clubCoins"), 0)
  # Farmer.QiGems (Farmer.cs:854-855): persisted as <qiGems>.
  result.state.farmer.qiGems =
    parseIntOr(childNamed(result.playerNode, "qiGems"), 0)
  # <JOTPKProgress> (Farmer.cs:860): keep the node so sync can edit it in place.
  result.jotpkNode = childNamed(result.playerNode, "JOTPKProgress")
  if not result.jotpkNode.isNil and
     (result.jotpkNode.attrs.isNil or
      not (result.jotpkNode.attrs.hasKey("xsi:nil") and
           save_dom.parseBool(result.jotpkNode.attrs["xsi:nil"]))):
    result.state.farmer.jotpkProgress = some(parseJotpkProgress(result.jotpkNode))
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
  # Movie theater bookkeeping. Both default to -1 in vanilla (never seen /
  # theater not built); a save from before the theater simply lacks the nodes.
  result.state.farmer.lastSeenMovieWeek = parseIntOr(
    childNamed(result.playerNode, "lastSeenMovieWeek"), -1)
  result.state.farmer.theaterBuildDate = parseIntOr(
    childNamed(result.playerNode, "theaterBuildDate"), -1)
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
  # Farmer.chestConsumedMineLevels (Farmer.cs:893-894): a NetIntDictionary of
  # level -> opened. The XML serializer emits one <item> per entry; the key and
  # value wrappers are read tolerantly so a different numeric/bool element name
  # still loads. The node stays in the DOM for byte-for-byte round-tripping.
  let consumedChests = childNamed(result.playerNode, "chestConsumedMineLevels")
  if not consumedChests.isNil:
    for item in consumedChests:
      if item.kind != xnElement or item.tag != "item":
        continue
      let keyNode = childNamed(item, "key")
      var level = parseIntOr(childNamed(keyNode, "int"), -1)
      if level < 0:
        level = parseIntOr(childNamed(keyNode, "long"), -1)
      if level < 0:
        continue
      let valueNode = childNamed(item, "value")
      var consumed = true
      if not valueNode.isNil:
        var flag = childNamed(valueNode, "boolean")
        if flag.isNil: flag = childNamed(valueNode, "bool")
        consumed = if flag.isNil: save_dom.parseBool(nodeText(valueNode))
                   else: save_dom.parseBool(nodeText(flag))
      result.state.chestConsumedMineLevels[level] = consumed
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
        case skill
        of 0:
          result.state.farmer.farmingXp = parseIntOrZero(nodeText(node))
        of 1:
          result.state.farmer.fishingExperience = parseIntOrZero(nodeText(node))
        of 2:
          result.state.farmer.foragingXp = parseIntOrZero(nodeText(node))
        of 3:
          result.state.farmer.miningXp = parseIntOrZero(nodeText(node))
        of 4:
          result.state.farmer.combatXp = parseIntOrZero(nodeText(node))
        else: discard   # index 5 is mastery XP, not a skill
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

  # <eventsSeen>: Farmer.eventsSeen is a NetStringHashSet (Farmer.cs:237)
  # serialized as repeated <string> children (:2129). The node is retained so
  # sync rewrites only it and an untouched save round-trips byte-for-byte.
  result.eventsSeenNode = childNamed(result.playerNode, "eventsSeen")
  if not result.eventsSeenNode.isNil:
    for eventId in loadStringList(result.eventsSeenNode):
      result.state.farmer.eventsSeen.incl eventId

  # <basicShipped> (Farmer.cs:748-749, :2187): NetStringDictionary<int> of
  # unqualified object id -> times shipped. Perfection only asks whether an id
  # is present, so only the keys are typed; the counts stay in the DOM.
  result.basicShippedNode = childNamed(result.playerNode, "basicShipped")
  if not result.basicShippedNode.isNil:
    for item in result.basicShippedNode:
      if item.kind != xnElement or item.tag != "item":
        continue
      let id = nodeText(childNamed(childNamed(item, "key"), "string")).strip
      if id.len > 0:
        result.state.farmer.basicShipped.incl id

  # <recipesCooked> (Farmer.cs:746-747): NetStringDictionary keyed by the
  # cooked output item id. Only the keys are typed; counts stay in the DOM.
  let recipesCookedNode = childNamed(result.playerNode, "recipesCooked")
  if not recipesCookedNode.isNil:
    for item in recipesCookedNode:
      if item.kind != xnElement or item.tag != "item":
        continue
      let id = nodeText(childNamed(childNamed(item, "key"), "string")).strip
      if id.len > 0:
        result.state.farmer.recipesCooked.incl id

  # Farmer.hasCompletedAllMonsterSlayerQuests (Farmer.cs:827-828), a NetBool
  # serialized as a plain player bool.
  result.state.farmer.hasCompletedAllMonsterSlayerQuests =
    save_dom.parseBool(nodeText(childNamed(result.playerNode,
                         "hasCompletedAllMonsterSlayerQuests")))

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
  result.state.farmer.accessoryIndex = parseIntOr(
    childNamed(result.playerNode, "accessory"), -1)
  result.state.farmer.pantsColor = parseColor(
    childNamed(result.playerNode, "pantsColor"), 0x2E55B7'u32)
  result.state.farmer.hairColor = parseColor(
    childNamed(result.playerNode, "hairstyleColor"), 0x592717'u32)
  result.state.farmer.eyeColor = parseColor(
    childNamed(result.playerNode, "newEyeColor"), 0x7A4434'u32)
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
  # Ginger Island counters/trackers at the SaveGame root (SaveGame.cs:78-80,
  # :165, :214). Absent nodes keep the initGameSave defaults so synthetic
  # fixtures without them still load.
  result.state.island.goldenWalnuts =
    parseIntOr(childNamed(result.root, "goldenWalnuts"), 0)
  result.state.island.goldenWalnutsFound =
    parseIntOr(childNamed(result.root, "goldenWalnutsFound"), 0)
  let nutTracker = childNamed(result.root, "collectedNutTracker")
  if not nutTracker.isNil:
    for item in nutTracker:
      if item.kind == xnElement and item.tag == "string":
        result.state.island.collectedNutTracker.incl nodeText(item)
  let limitedDrops = childNamed(result.root, "limitedNutDrops")
  if not limitedDrops.isNil:
    for item in limitedDrops:
      if item.kind != xnElement or item.tag != "SaveablePair":
        continue
      let key = nodeText(childNamed(childNamed(item, "key"), "string"))
      if key.len == 0:
        continue
      result.state.island.limitedNutDrops[key] = parseIntOr(
        childNamed(childNamed(item, "value"), "int"), 0)
  let buriedNuts = childNamed(result.root, "foundBuriedNuts")
  if not buriedNuts.isNil:
    for item in buriedNuts:
      if item.kind == xnElement and item.tag == "string":
        result.state.island.foundBuriedNuts.incl nodeText(item)
  result.loadIslandProgress()

  result.parseInventory(result.state.farmer.maxItems)
  result.parseShippingBin()
  result.loadShopPlayerItems()
  if not result.farmNode.isNil:
    result.loadFarm()
  result.loadLocationLightLevels()
  result.loadFurniture()
  result.loadContainers()
  result.loadCrabPots()
  result.loadDecorations()
  result.loadFridge()
  result.loadBuildings()
  result.loadCommunityCenter()
  result.loadMuseum()
  result.loadFriendships()
  result.loadGiftedItems()
  result.loadFamily()
  result.loadCraftingRecipes()
  result.loadCookingRecipes()
  result.initialState = result.state
  # Seq assignment shares the backing store; fridge operations shift elements
  # in place (delete), so give the baseline its own sequence.
  var fridgeCopy: seq[ItemStack]
  for item in result.state.fridge:
    fridgeCopy.add item
  result.initialState.fridge = fridgeCopy
  # Same sharing hazard for chests (their item slots shift in place) and the
  # furniture/patteries seqs the host mutates when placing or removing.
  result.initialState.chests = @[]
  for chest in result.state.chests:
    var copy = chest
    copy.items.slots = @[]
    for slot in chest.items.slots:
      copy.items.slots.add slot
    result.initialState.chests.add copy
  result.initialState.crabPots = @[]
  for pot in result.state.crabPots:
    var copy = pot
    copy.items.slots = @[]
    for slot in pot.items.slots:
      copy.items.slots.add slot
    result.initialState.crabPots.add copy
  result.initialState.furniture = @[]
  for furniture in result.state.furniture:
    result.initialState.furniture.add furniture
  result.initialState.appliedWallpaper = initTable[string, string]()
  for key, value in result.state.appliedWallpaper:
    result.initialState.appliedWallpaper[key] = value
  result.initialState.appliedFloor = initTable[string, string]()
  for key, value in result.state.appliedFloor:
    result.initialState.appliedFloor[key] = value
  # Seq/Option payloads share their backing store after the object copy. Clone
  # the ones the carpenter mutates so a build/sale is visible to the
  # state != initialState check that decides whether to reserialize.
  result.initialState.buildings = @[]
  for building in result.state.buildings:
    var copy = building
    copy.animals = @[]
    for animal in building.animals:
      copy.animals.add animal
    # These seqs are mutated in place by the day pass and by slime-ball
    # collection; clone them so state != initialState still sees the change.
    copy.slimes = @[]
    for slime in building.slimes:
      copy.slimes.add slime
    copy.slimeBalls = @[]
    for ball in building.slimeBalls:
      copy.slimeBalls.add ball
    copy.floor = @[]
    for item in building.floor:
      copy.floor.add item
    result.initialState.buildings.add copy
  result.initialState.farmer.inventory.slots = @[]
  for slot in result.state.farmer.inventory.slots:
    result.initialState.farmer.inventory.slots.add slot
  # Table assignment shares the backing sequence. Deep-copy the mine table so
  # an in-place mutation of state can never leak into the round-trip baseline.
  result.initialState.minePermanentChanges = initTable[int, MineInfo]()
  for level, info in result.state.minePermanentChanges:
    result.initialState.minePermanentChanges[level] = info
  # Same sharing hazard for the consumed-chest table.
  result.initialState.chestConsumedMineLevels = initTable[int, bool]()
  for level, consumed in result.state.chestConsumedMineLevels:
    result.initialState.chestConsumedMineLevels[level] = consumed
  # Mail seqs share their backing store after the object copy; clone them for
  # the same reason as the mine table.
  result.initialState.farmer.mail = cloneMail(result.state.farmer.mail)
  # basicShipped is a HashSet (seq-backed) and sellShippingBin adds to it in
  # place; the baseline needs its own copy so the change is visible.
  result.initialState.farmer.basicShipped = initHashSet[string]()
  for id in result.state.farmer.basicShipped:
    result.initialState.farmer.basicShipped.incl id
  # Children live in a seq the family day pass appends to; give the baseline
  # its own backing store so growth is visible to the state != baseline check.
  result.initialState.farmer.children = @[]
  for child in result.state.farmer.children:
    result.initialState.farmer.children.add child
  result.initialState.farmer.questLog =
    cloneQuests(result.state.farmer.questLog)
  result.initialState.specialOrders =
    cloneOrders(result.state.specialOrders)
  result.initialState.communityCenter =
    cloneCommunityCenter(result.state.communityCenter)
  result.initialState.museum = cloneMuseum(result.state.museum)
  # playerStats is a Table and therefore shares its backing store after the
  # object copy. A donation increments museumDonations in place, so the
  # baseline needs its own table or syncState would never see the change.
  result.initialState.farmer.playerStats = initTable[string, int]()
  for key, value in result.state.farmer.playerStats:
    result.initialState.farmer.playerStats[key] = value
  result.initialState.island = cloneIslandState(result.state.island)
  result.initialState.islandProgress =
    cloneIslandProgress(result.state.islandProgress)
  # ShopLocation lists are seqs the day pass deletes from in place; the
  # baseline needs its own backing store so the change is visible to sync.
  result.initialState.shopPlayerItems = initTable[string, ShopPlayerItems]()
  for name, entry in result.state.shopPlayerItems:
    var copy = entry
    copy.itemsFromPlayerToSell = @[]
    for item in entry.itemsFromPlayerToSell:
      copy.itemsFromPlayerToSell.add item
    copy.itemsToStartSellingTomorrow = @[]
    for item in entry.itemsToStartSellingTomorrow:
      copy.itemsToStartSellingTomorrow.add item
    result.initialState.shopPlayerItems[name] = copy

const
  DomReleaseMinBytes* = 1_000_000
    ## Below this the retained tree is cheap and keeping it avoids a
    ## needless re-parse; above it the tree is the single largest heap
    ## owner of a loaded save, so the host drops it between saves.

proc releaseDom*(save: SaveDocument): bool =
  ## Drop the retained XML tree while keeping everything the running game
  ## needs: the typed state, its round-trip baseline and the original bytes.
  ## `ensureDom` rebuilds an identical tree on the next save, so syncState
  ## still edits the same nodes with the same identities. Returns true when
  ## a tree was actually released.
  ##
  ## A real 1.6 save is ~3.7 MB of XML and parses into ~37 MB of Nim
  ## XmlNode objects (295k nodes on the packaged seed). Holding that for the
  ## whole session is what pushes Town towards the PS3 heap ceiling, and the
  ## typed state already carries every runtime change.
  if save.isNil or save.root.isNil:
    return false
  if save.originalXml.len < DomReleaseMinBytes:
    return false
  let state = save.state
  let baseline = save.initialState
  let original = save.originalXml
  let nextUid = save.nextUid
  let nextBuilding = save.nextBuildingSerial
  let uniqueId = save.uniqueIDForThisGame
  let latest = save.latestID
  let version = save.gameVersion
  let disconnect = save.disconnectLocation
  let dirty = save.dirty
  let shell = SaveDocument(state: state, initialState: baseline,
                           originalXml: original, nextUid: nextUid,
                           nextBuildingSerial: nextBuilding,
                           uniqueIDForThisGame: uniqueId, latestID: latest,
                           gameVersion: version,
                           disconnectLocation: disconnect, dirty: dirty)
  save[] = move(shell[])
  true

proc ensureDom*(save: SaveDocument): bool =
  ## Rebuild the retained tree from the original bytes after releaseDom.
  ## The typed state and its baseline are transplanted back onto the fresh
  ## document, and the node/serial counters are carried over so a UID
  ## allocated by an earlier save can never be handed out again. Returns
  ## true when a tree was rebuilt (or one was already present).
  if save.isNil:
    return false
  if not save.root.isNil:
    return true
  if save.originalXml.len == 0:
    return false
  var rebuilt: SaveDocument
  try:
    rebuilt = loadSaveXml(save.originalXml)
  except CatchableError:
    return false
  let state = save.state
  let baseline = save.initialState
  let nextUid = max(save.nextUid, rebuilt.nextUid)
  let nextBuilding = max(save.nextBuildingSerial, rebuilt.nextBuildingSerial)
  let uniqueId = save.uniqueIDForThisGame
  let latest = save.latestID
  let version = save.gameVersion
  let disconnect = save.disconnectLocation
  let dirty = save.dirty
  save[] = rebuilt[]
  save.state = state
  save.initialState = baseline
  save.nextUid = nextUid
  save.nextBuildingSerial = nextBuilding
  save.uniqueIDForThisGame = uniqueId
  save.latestID = latest
  save.gameVersion = version
  save.disconnectLocation = disconnect
  save.dirty = dirty
  true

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
    # The tree may have been released between saves (releaseDom); the load
    # captured this value so the resume location is still resolvable.
    loc = if not save.root.isNil:
            nodeText(childNamed(save.root, "disconnectLocation"))
          else:
            save.disconnectLocation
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

proc rebuildShopList(save: SaveDocument, items: var seq[ItemStack],
                     parent: XmlNode) =
  ## Rewrite one ShopLocation list, reusing each item's retained node so
  ## unknown Object fields survive. UIDs are written back to the typed list.
  clearChildren(parent)
  for item in items.mitems:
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
    parent.add node

proc syncShopPlayerItems(save: SaveDocument) =
  ## Only the locations whose two lists changed are rewritten; everything else
  ## keeps its original bytes. The location element itself is never created.
  for name, entry in save.state.shopPlayerItems.mpairs:
    if save.initialState.shopPlayerItems.getOrDefault(name) == entry:
      continue
    let location = locationNamed(save.root, name)
    if location.isNil:
      continue
    if save.shopSellNodes.hasKey(name) or entry.itemsFromPlayerToSell.len > 0:
      if not save.shopSellNodes.hasKey(name):
        let node = newElement("itemsFromPlayerToSell")
        location.add node
        save.shopSellNodes[name] = node
      save.rebuildShopList(entry.itemsFromPlayerToSell,
                           save.shopSellNodes[name])
    if save.shopTomorrowNodes.hasKey(name) or
       entry.itemsToStartSellingTomorrow.len > 0:
      if not save.shopTomorrowNodes.hasKey(name):
        let node = newElement("itemsToStartSellingTomorrow")
        location.add node
        save.shopTomorrowNodes[name] = node
      save.rebuildShopList(entry.itemsToStartSellingTomorrow,
                           save.shopTomorrowNodes[name])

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
  for name, entry in save.state.shopPlayerItems.mpairs:
    for item in entry.itemsFromPlayerToSell.mitems:
      if item.uid == 0:
        item.uid = save.allocUid()
    for item in entry.itemsToStartSellingTomorrow.mitems:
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
    # WorldDate fields: a new value is written in place when the node exists,
    # and the node is created when the family system sets a date for the first
    # time (engagement sets WeddingDate, accepting the baby question sets
    # NextBirthingDate). Clearing a date still means deleting a node, which
    # the byte-preserving contract refuses to do.
    if state.lastGiftDate != before.lastGiftDate and state.lastGiftDate.isSome:
      var dateNode = childNamed(node, "LastGiftDate")
      if dateNode.isNil:
        dateNode = newWorldDateNode("LastGiftDate", state.lastGiftDate.get)
        node.add dateNode
      else:
        storeWorldDate(dateNode, state.lastGiftDate.get)
    if state.weddingDate != before.weddingDate and state.weddingDate.isSome:
      var dateNode = childNamed(node, "WeddingDate")
      if dateNode.isNil:
        dateNode = newWorldDateNode("WeddingDate", state.weddingDate.get)
        node.add dateNode
      else:
        storeWorldDate(dateNode, state.weddingDate.get)
    if state.nextBirthingDate != before.nextBirthingDate and
       state.nextBirthingDate.isSome:
      var dateNode = childNamed(node, "NextBirthingDate")
      if dateNode.isNil:
        dateNode = newWorldDateNode("NextBirthingDate",
                                    state.nextBirthingDate.get)
        node.add dateNode
      else:
        storeWorldDate(dateNode, state.nextBirthingDate.get)

proc newChildNode(child: ChildState): XmlNode =
  ## XmlSerializer shape of a minimal Child (Child.cs:27-34 + NPC base fields).
  ## Field order follows the net-field registration in Child.initNetFields and
  ## NPC's own elements; unknown-to-us fields simply take their C# defaults
  ## when vanilla deserializes the node.
  let pos = newXmlTree("Position", [
    newItemText("X", $child.positionX),
    newItemText("Y", $child.positionY)
  ])
  newXmlTree("NPC", [
    newItemText("name", child.name),
    newItemText("age", $child.ageStage),
    newItemText("gender", if child.isMale: "Male" else: "Female"),
    newItemText("daysOld", $child.daysOld),
    newItemText("idOfParent", $child.idOfParent),
    newItemText("darkSkinned", if child.darkSkinned: "true" else: "false"),
    pos
  ], {XsiTypeAttr: "Child"}.toXmlAttributes)

proc newPetNode(pet: PetState): XmlNode =
  ## Minimal Pet node (Pet.cs:30-73).
  let pos = newXmlTree("Position", [
    newItemText("X", $(pet.tileX * 64)),
    newItemText("Y", $(pet.tileY * 64))
  ])
  newXmlTree("NPC", [
    newItemText("name", pet.name),
    newItemText("petType", pet.petType),
    newItemText("whichBreed", pet.breed),
    newItemText("friendshipTowardFarmer", $pet.friendship),
    newItemText("FacingDirection", $pet.facing),
    pos
  ], {XsiTypeAttr: "Pet"}.toXmlAttributes)

proc syncGiftedItems(save: SaveDocument) =
  ## Write the typed Farmer.giftedItems back into <giftedItems>. Existing NPC
  ## and item entries are edited in place so unknown fields survive; entries the
  ## port recorded for the first time are appended with vanilla's
  ## SerializableDictionary shape. Only runs when the typed table changed, so an
  ## untouched save never reaches this proc.
  var node = childNamed(save.playerNode, "giftedItems")
  if node.isNil:
    # Gifting is a port-owned change: create the dictionary the first time the
    # port records a gift on a save that had none.
    node = newElement("giftedItems")
    save.playerNode.add node
  proc keyString(parent: XmlNode): XmlNode =
    let key = childNamed(parent, "key")
    if key.isNil: nil else: childNamed(key, "string")
  for npcName, entries in save.state.farmer.giftedItems:
    var outer: XmlNode
    for item in node:
      if item.kind != xnElement or item.tag != "item":
        continue
      let key = keyString(item)
      if not key.isNil and nodeText(key).strip == npcName:
        outer = item
        break
    if outer.isNil:
      outer = newElement("item")
      let key = newElement("key")
      key.add newItemText("string", npcName)
      outer.add key
      let value = newElement("value")
      value.add newElement("dictionary")
      outer.add value
      node.add outer
    var dict = childNamed(childNamed(outer, "value"), "dictionary")
    if dict.isNil:
      continue
    for itemId, count in entries:
      var inner: XmlNode
      for entry in dict:
        if entry.kind != xnElement or entry.tag != "item":
          continue
        let key = keyString(entry)
        if not key.isNil and nodeText(key).strip == itemId:
          inner = entry
          break
      if inner.isNil:
        inner = newElement("item")
        let key = newElement("key")
        key.add newItemText("string", itemId)
        inner.add key
        let value = newElement("value")
        value.add newItemText("int", $count)
        inner.add value
        dict.add inner
      else:
        discard setChildText(childNamed(inner, "value"), "int", $count)

proc syncFamily(save: SaveDocument) =
  ## Write back <spouse>, the crib style and the typed Child/Pet fields.
  ## Existing nodes are edited in place; a node is appended only when the
  ## family system actually created a new child/pet or the save had no
  ## <spouse> element yet. Removal deletes exactly the surplus character node.
  let before = save.initialState.farmer
  let after = save.state.farmer
  if after.spouse != before.spouse:
    if save.spouseNode.isNil:
      save.spouseNode = newElement("spouse")
      save.playerNode.add save.spouseNode
    save.spouseNode.delete(0)
    save.spouseNode.add newText(after.spouse)
  if after.cribStyle != before.cribStyle and not save.farmHouseNode.isNil:
    discard setChildText(save.farmHouseNode, "cribStyle", $after.cribStyle)
  if after.children == before.children and after.pet == before.pet:
    return
  if save.charactersNode.isNil and not save.farmHouseNode.isNil and
     (after.children.len > 0 or after.pet.isSome):
    save.charactersNode = newElement("characters")
    save.farmHouseNode.add save.charactersNode
  if save.charactersNode.isNil:
    return
  for i, child in after.children:
    if i < save.childNodes.len:
      let node = save.childNodes[i]
      let old = before.children[i]
      if child.name != old.name:
        discard setChildText(node, "name", child.name)
      if child.ageStage != old.ageStage:
        discard setChildText(node, "age", $child.ageStage)
      if child.daysOld != old.daysOld:
        discard setChildText(node, "daysOld", $child.daysOld)
      if child.isMale != old.isMale:
        discard setChildText(node, "gender",
                             if child.isMale: "Male" else: "Female")
      if child.darkSkinned != old.darkSkinned:
        discard setChildText(node, "darkSkinned",
                             if child.darkSkinned: "true" else: "false")
      if child.idOfParent != old.idOfParent:
        discard setChildText(node, "idOfParent", $child.idOfParent)
      if child.positionX != old.positionX:
        discard setGrandchildText(node, "Position", "X", $child.positionX)
      if child.positionY != old.positionY:
        discard setGrandchildText(node, "Position", "Y", $child.positionY)
    else:
      let node = newChildNode(child)
      save.charactersNode.add node
      save.childNodes.add node
  while save.childNodes.len > after.children.len:
    let node = save.childNodes[^1]
    save.childNodes.setLen(save.childNodes.len - 1)
    for i in 0 ..< save.charactersNode.len:
      if save.charactersNode[i] == node:
        save.charactersNode.delete(i)
        break
  if after.pet.isSome:
    let pet = after.pet.get
    let oldPet = before.pet
    if save.petNode.isNil:
      save.petNode = newPetNode(pet)
      save.charactersNode.add save.petNode
    elif oldPet.isNone or pet != oldPet.get:
      let node = save.petNode
      if oldPet.isNone or pet.name != oldPet.get.name:
        discard setChildText(node, "name", pet.name)
      if oldPet.isNone or pet.petType != oldPet.get.petType:
        discard setChildText(node, "petType", pet.petType)
      if oldPet.isNone or pet.breed != oldPet.get.breed:
        discard setChildText(node, "whichBreed", pet.breed)
      if oldPet.isNone or pet.friendship != oldPet.get.friendship:
        discard setChildText(node, "friendshipTowardFarmer", $pet.friendship)
      if oldPet.isNone or pet.facing != oldPet.get.facing:
        discard setChildText(node, "FacingDirection", $pet.facing)
      if oldPet.isNone or pet.tileX != oldPet.get.tileX:
        discard setGrandchildText(node, "Position", "X", $(pet.tileX * 64))
      if oldPet.isNone or pet.tileY != oldPet.get.tileY:
        discard setGrandchildText(node, "Position", "Y", $(pet.tileY * 64))
  elif before.pet.isSome and not save.petNode.isNil:
    for i in 0 ..< save.charactersNode.len:
      if save.charactersNode[i] == save.petNode:
        save.charactersNode.delete(i)
        break
    save.petNode = nil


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

proc firstValueElement(item: XmlNode): XmlNode

proc createChestEntry*(chest: ChestState): XmlNode =
  ## A brand-new placed Chest, in the XmlSerializer shape of
  ## <item><key><Vector2/></key><value><Object xsi:type="Chest"/></value></item>.
  ## Field order follows Object.cs:346-423 plus the Chest net fields
  ## (Chest.cs:42-56). Existing chests are never rebuilt: sync edits only their
  ## <items> and, on a move, the tile key.
  var children: seq[XmlNode]
  children.add newItemText("isLostItem", "false")
  children.add newIntText("category", -9)
  children.add newItemText("hasBeenInInventory", "false")
  children.add newItemText("name", if chest.name.len > 0: chest.name else: "Chest")
  let sprite = int(parseIntOrZero(chest.itemId))
  children.add newIntText("parentSheetIndex", sprite)
  children.add newItemText("itemId", if chest.itemId.len > 0: chest.itemId else: "130")
  children.add newItemText("specialItem", "false")
  children.add newItemText("isRecipe", "false")
  children.add newIntText("quality", 0)
  children.add newIntText("stack", 1)
  children.add newIntText("SpecialVariable", 0)
  let tileLocation = newElement("tileLocation")
  tileLocation.add newIntText("X", chest.tileX)
  tileLocation.add newIntText("Y", chest.tileY)
  children.add tileLocation
  children.add newIntText("owner", 0)
  children.add newItemText("type", "Crafting")
  children.add newItemText("canBeSetDown", "true")
  children.add newItemText("canBeGrabbed", "true")
  children.add newItemText("isSpawnedObject", "false")
  children.add newItemText("questItem", "false")
  children.add newItemText("isOn", "true")
  children.add newIntText("fragility", 0)
  children.add newIntText("price", 0)
  children.add newIntText("edibility", -300)
  children.add newItemText("bigCraftable", "true")
  children.add newItemText("setOutdoors", "true")
  children.add newItemText("setIndoors", "true")
  children.add newItemText("readyForHarvest", "false")
  children.add newItemText("showNextIndex", "false")
  children.add newItemText("flipped", "false")
  children.add newItemText("isLamp", "false")
  children.add newIntText("minutesUntilReady", 0)
  let box = newElement("boundingBox")
  box.add newIntText("X", chest.tileX * 64)
  box.add newIntText("Y", chest.tileY * 64)
  box.add newIntText("Width", 64)
  box.add newIntText("Height", 64)
  let boxLocation = newElement("Location")
  boxLocation.add newIntText("X", chest.tileX * 64)
  boxLocation.add newIntText("Y", chest.tileY * 64)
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
  children.add newIntText("currentLidFrame", 131)
  let lidFrames = newElement("lidFrameCount")
  lidFrames.add newIntText("int", 5)
  children.add lidFrames
  children.add newIntText("frameCounter", -1)
  if chest.special != csNone:
    children.add newItemText("specialChestType", specialName(chest.special))
  children.add newElement("items")
  let objectNode = newXmlTree("Object", children,
                              {XsiTypeAttr: "Chest"}.toXmlAttributes)
  let key = newElement("key")
  let vector = newElement("Vector2")
  vector.add newIntText("X", chest.tileX)
  vector.add newIntText("Y", chest.tileY)
  key.add vector
  let value = newElement("value")
  value.add objectNode
  let item = newElement("item")
  item.add key
  item.add value
  item

proc syncItemList(save: SaveDocument, slots: var seq[Option[ItemStack]],
                  itemsNode: XmlNode) =
  ## Rebuild one Chest's <items> list from typed slots, reusing retained item
  ## nodes by uid exactly like syncFridge. Unknown item fields survive because
  ## syncItemNode edits only owned leaves.
  clearChildren(itemsNode)
  for slot in slots.mitems:
    if slot.isNone:
      continue
    var item = slot.get
    if item.uid == 0:
      item.uid = save.allocUid()
    var node: XmlNode
    if save.itemNodes.hasKey(item.uid):
      node = save.itemNodes[item.uid]
      syncItemNode(node, item)
    else:
      node = createItemNode(item)
      save.itemNodes[item.uid] = node
    slot = some(item)
    itemsNode.add node

proc syncChests(save: SaveDocument) =
  ## Keep placed Chests in step: moved chests update their tile key and
  ## bounding box in place, item changes rebuild only <items>, removed chests
  ## drop exactly their <item> entry and new placements append a full Chest.
  if save.state.chests == save.initialState.chests:
    return
  for i, chest in save.state.chests.mpairs:
    var entryNode: XmlNode
    var itemsNode: XmlNode
    if i < save.chestKeys.len:
      let key = save.chestKeys[i]
      entryNode = save.chestNodes.getOrDefault(key)
      itemsNode = save.chestItemsNodes.getOrDefault(key)
    if entryNode.isNil:
      var objects = save.chestObjectsNodes.getOrDefault(chest.location)
      if objects.isNil:
        let location = locationNamed(save.root, chest.location)
        if location.isNil:
          continue
        objects = childNamed(location, "objects")
        if objects.isNil:
          objects = newElement("objects")
          location.add objects
        save.chestObjectsNodes[chest.location] = objects
      entryNode = createChestEntry(chest)
      objects.add entryNode
    let objectNode = firstValueElement(entryNode)
    if objectNode.isNil:
      continue
    let tileX = chest.tileX
    let tileY = chest.tileY
    let storedX = parseIntOr(childNamed(childNamed(entryNode, "key"),
                                        "Vector2"), -1)
    let storedY = parseIntOr(childNamed(childNamed(entryNode, "key"),
                                        "Vector2"), -1)
    if storedX != tileX or storedY != tileY:
      # Reuse the Y read above only for the mismatch test; write both.
      let keyTile = childNamed(childNamed(entryNode, "key"), "Vector2")
      discard setChildText(keyTile, "X", $tileX)
      discard setChildText(keyTile, "Y", $tileY)
      let valueTile = childNamed(objectNode, "tileLocation")
      discard setChildText(valueTile, "X", $tileX)
      discard setChildText(valueTile, "Y", $tileY)
      let box = childNamed(objectNode, "boundingBox")
      discard setChildText(box, "X", $(tileX * 64))
      discard setChildText(box, "Y", $(tileY * 64))
      discard setGrandchildText(box, "Location", "X", $(tileX * 64))
      discard setGrandchildText(box, "Location", "Y", $(tileY * 64))
    if itemsNode.isNil:
      itemsNode = childNamed(objectNode, "items")
      if itemsNode.isNil:
        itemsNode = newElement("items")
        objectNode.add itemsNode
    syncItemList(save, chest.items.slots, itemsNode)
  # Chests removed from typed state lose their <item> entry.
  if save.chestKeys.len > save.state.chests.len:
    for i in save.state.chests.len ..< save.chestKeys.len:
      let entry = save.chestNodes.getOrDefault(save.chestKeys[i])
      if entry.isNil:
        continue
      let parent = save.chestObjectsNodes.getOrDefault(save.chestKeys[i][0])
      if parent.isNil:
        continue
      for j in 0 ..< parent.len:
        if parent[j] == entry:
          parent.delete(j)
          break

proc syncCrabPots(save: SaveDocument) =
  ## Keep placed Crab Pots in step: edit owned fields in place, append a new
  ## <item> for a new pot, delete exactly the entry of a removed one. Nodes are
  ## addressed by tile so repeated saves in one session never duplicate.
  if save.state.crabPots == save.initialState.crabPots:
    return
  for pot in save.state.crabPots.mitems:
    let tile = (pot.location, pot.tileX, pot.tileY)
    var entryNode = save.crabPotNodes.getOrDefault(tile)
    if entryNode.isNil:
      var objects = save.crabPotObjectsNodes.getOrDefault(pot.location)
      if objects.isNil:
        let location = locationNamed(save.root, pot.location)
        if location.isNil:
          continue
        objects = childNamed(location, "objects")
        if objects.isNil:
          objects = newElement("objects")
          location.add objects
        save.crabPotObjectsNodes[pot.location] = objects
      entryNode = createCrabPotObjectNode(pot)
      objects.add entryNode
      save.crabPotNodes[tile] = entryNode
    let objectNode = firstValueElement(entryNode)
    if objectNode.isNil:
      continue
    let keyTile = childNamed(childNamed(entryNode, "key"), "Vector2")
    if not keyTile.isNil:
      discard setChildText(keyTile, "X", $pot.tileX)
      discard setChildText(keyTile, "Y", $pot.tileY)
    let valueTile = childNamed(objectNode, "tileLocation")
    if not valueTile.isNil:
      discard setChildText(valueTile, "X", $pot.tileX)
      discard setChildText(valueTile, "Y", $pot.tileY)
    syncCrabPotObject(objectNode, pot)
  # Pots removed from typed state lose their <item> entry, unless another pot
  # still owns the same tile.
  for key in save.crabPotKeys:
    var stillPlaced = false
    for pot in save.state.crabPots:
      if (pot.location, pot.tileX, pot.tileY) == key:
        stillPlaced = true
        break
    if stillPlaced:
      continue
    let entry = save.crabPotNodes.getOrDefault(key)
    if entry.isNil:
      continue
    let parent = save.crabPotObjectsNodes.getOrDefault(key[0])
    if parent.isNil:
      continue
    for j in 0 ..< parent.len:
      if parent[j] == entry:
        parent.delete(j)
        break

proc syncFurniture(save: SaveDocument) =
  ## Parallel to syncChests for the FarmHouse <furniture> list: edit owned
  ## fields in place, append new nodes, delete removed ones.
  if save.state.furniture == save.initialState.furniture:
    return
  if save.furnitureNode.isNil:
    let location = locationNamed(save.root, "FarmHouse")
    if location.isNil:
      return
    save.furnitureNode = childNamed(location, "furniture")
    if save.furnitureNode.isNil:
      save.furnitureNode = newElement("furniture")
      location.add save.furnitureNode
  for i in 0 ..< min(save.furnitureNodes.len, save.state.furniture.len):
    let node = save.furnitureNodes[i]
    let furniture = save.state.furniture[i]
    let tile = childNamed(node, "tileLocation")
    discard setChildText(tile, "X", $furniture.tileX)
    discard setChildText(tile, "Y", $furniture.tileY)
    let box = childNamed(node, "boundingBox")
    discard setChildText(box, "X", $furniture.boxX)
    discard setChildText(box, "Y", $furniture.boxY)
    discard setChildText(box, "Width", $furniture.boxW)
    discard setChildText(box, "Height", $furniture.boxH)
    discard setGrandchildText(box, "Location", "X", $furniture.boxX)
    discard setGrandchildText(box, "Location", "Y", $furniture.boxY)
    discard setGrandchildText(box, "Size", "X", $furniture.boxW)
    discard setGrandchildText(box, "Size", "Y", $furniture.boxH)
    let source = childNamed(node, "sourceRect")
    discard setChildText(source, "X", $furniture.sourceX)
    discard setChildText(source, "Y", $furniture.sourceY)
    discard setChildText(source, "Width", $furniture.sourceW)
    discard setChildText(source, "Height", $furniture.sourceH)
    discard setChildText(node, "currentRotation", $furniture.currentRotation)
    discard setChildText(node, "flipped", $furniture.flipped)
  if save.furnitureNodes.len > save.state.furniture.len:
    for i in save.state.furniture.len ..< save.furnitureNodes.len:
      let node = save.furnitureNodes[i]
      for j in 0 ..< save.furnitureNode.len:
        if save.furnitureNode[j] == node:
          save.furnitureNode.delete(j)
          break
  elif save.state.furniture.len > save.furnitureNodes.len:
    for i in save.furnitureNodes.len ..< save.state.furniture.len:
      let furniture = save.state.furniture[i]
      var children: seq[XmlNode]
      children.add newItemText("name", furniture.name)
      children.add newItemText("itemId", furniture.itemId)
      let tile = newElement("tileLocation")
      tile.add newIntText("X", furniture.tileX)
      tile.add newIntText("Y", furniture.tileY)
      children.add tile
      let box = newElement("boundingBox")
      box.add newIntText("X", furniture.boxX)
      box.add newIntText("Y", furniture.boxY)
      box.add newIntText("Width", furniture.boxW)
      box.add newIntText("Height", furniture.boxH)
      children.add box
      let source = newElement("sourceRect")
      source.add newIntText("X", furniture.sourceX)
      source.add newIntText("Y", furniture.sourceY)
      source.add newIntText("Width", furniture.sourceW)
      source.add newIntText("Height", furniture.sourceH)
      children.add source
      children.add newItemText("flipped", $furniture.flipped)
      children.add newIntText("furniture_type", furniture.furnitureType)
      children.add newIntText("rotations", furniture.rotations)
      children.add newIntText("currentRotation", furniture.currentRotation)
      let node = newXmlTree("Furniture", children,
                            {XsiTypeAttr: "Furniture"}.toXmlAttributes)
      save.furnitureNode.add node
      save.furnitureNodes.add node

proc syncPatternDict(save: SaveDocument, node: var XmlNode, tag: string,
                     patterns: Table[string, string]) =
  ## Rewrite one applied-pattern dictionary, keeping the element itself and
  ## one <item> per entry. Existing key nodes are reused by name so unrelated
  ## whitespace or attributes survive.
  if node.isNil:
    let location = locationNamed(save.root, "FarmHouse")
    if location.isNil:
      return
    node = newElement(tag)
    location.add node
  var dict: XmlNode
  for child in node:
    if child.kind == xnElement:
      dict = child
      break
  if dict.isNil:
    dict = newElement("SerializableDictionaryOfStringString")
    node.add dict
  var existing: Table[string, XmlNode]
  for item in dict:
    if item.kind != xnElement or item.tag != "item":
      continue
    let key = nodeText(childNamed(childNamed(item, "key"), "string")).strip
    if key.len > 0:
      existing[key] = item
  var keys = newSeq[XmlNode]()
  let kids = dict
  for item in kids:
    if item.kind == xnElement and item.tag == "item":
      keys.add item
  # Remove entries no longer applied.
  for item in keys:
    let key = nodeText(childNamed(childNamed(item, "key"), "string")).strip
    if not patterns.hasKey(key):
      for j in 0 ..< dict.len:
        if dict[j] == item:
          dict.delete(j)
          break
  for key, value in patterns:
    if existing.hasKey(key):
      discard setChildText(childNamed(existing[key], "value"), "string", value)
    else:
      let item = newElement("item")
      let keyNode = newElement("key")
      keyNode.add newItemText("string", key)
      item.add keyNode
      let valueNode = newElement("value")
      valueNode.add newItemText("string", value)
      item.add valueNode
      dict.add item

proc syncDecorations(save: SaveDocument) =
  if save.state.appliedWallpaper != save.initialState.appliedWallpaper:
    save.syncPatternDict(save.wallpaperNode, "appliedWallpaper",
                         save.state.appliedWallpaper)
  if save.state.appliedFloor != save.initialState.appliedFloor:
    save.syncPatternDict(save.floorNode, "appliedFloor", save.state.appliedFloor)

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
      if obj.kind == pkGate:
        discard setChildText(valueNode, "gatePosition",
          $(if obj.gateOpen: GateOpenedPosition else: GateClosedPosition))
      if obj.kind == pkFence or obj.kind == pkGate:
        discard setChildText(valueNode, "health", $obj.fenceHealth)
        discard setChildText(valueNode, "maxHealth", $obj.fenceMaxHealth)
      if obj.kind == pkTorch:
        discard setChildText(valueNode, "isOn", $obj.isOn)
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
  # Tappers: only the held object and timer are owned; the node stays.
  for tapper in save.state.farm.tappers:
    let tile = (tapper.tileX, tapper.tileY)
    if save.tapperNodes.hasKey(tile):
      syncTapperObject(save.tapperNodes[tile], tapper)

proc initialTree(save: SaveDocument, x, y: int): TreeState =
  for tree in save.initialState.farm.trees:
    if tree.tileX == x and tree.tileY == y: return tree
  TreeState(tileX: x, tileY: y)

proc initialGrass(save: SaveDocument, x, y: int): GrassState =
  for grass in save.initialState.farm.grasses:
    if grass.tileX == x and grass.tileY == y: return grass
  GrassState(tileX: x, tileY: y)

proc initialFruitTree(save: SaveDocument, x, y: int): FruitTreeState =
  for tree in save.initialState.farm.fruitTrees:
    if tree.tileX == x and tree.tileY == y: return tree
  FruitTreeState(tileX: x, tileY: y)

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
  var liveFruitTrees: Table[(int, int), FruitTreeState]
  for tree in save.state.farm.fruitTrees:
    liveFruitTrees[(tree.tileX, tree.tileY)] = tree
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
    if kind == "FruitTree":
      if not liveFruitTrees.hasKey((tileX, tileY)):
        removals.add item
        continue
      let tree = liveFruitTrees[(tileX, tileY)]
      let initial = save.initialFruitTree(tileX, tileY)
      if tree.growthStage != initial.growthStage:
        discard setChildText(feature, "growthStage", $tree.growthStage)
      if tree.daysUntilMature != initial.daysUntilMature:
        discard setChildText(feature, "daysUntilMature",
                             $tree.daysUntilMature)
      if tree.struckByLightningCountdown !=
         initial.struckByLightningCountdown:
        discard setChildText(feature, "struckByLightningCountdown",
                             $tree.struckByLightningCountdown)
      if tree.health != initial.health:
        discard setChildText(feature, "health", $tree.health)
      if tree.stump != initial.stump:
        discard setChildText(feature, "stump", $tree.stump)
      if tree.flipped != initial.flipped:
        discard setChildText(feature, "flipped", $tree.flipped)
      if tree.growthRate != initial.growthRate:
        discard setChildText(feature, "growthRate", $tree.growthRate)
      if tree.treeId != initial.treeId and tree.treeId.len > 0:
        discard setChildText(feature, "treeId", tree.treeId)
      if tree.fruit != initial.fruit:
        # Only a changed tree is rewritten: harvest cleared it or a day added
        # one. Untouched fruit payloads keep their full item XML verbatim.
        var fruitNode = childNamed(feature, "fruit")
        if fruitNode.isNil:
          fruitNode = newElement("fruit")
          feature.add fruitNode
        while fruitNode.len > 0:
          fruitNode.delete(fruitNode.len - 1)
        for id in tree.fruit:
          fruitNode.add createItemNode(initItemStack("Object", id, 1))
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

proc syncBasicShipped(save: SaveDocument) =
  ## Appends only the newly shipped object ids to <basicShipped>. Existing
  ## entries keep their original count nodes, so an untouched save is never
  ## rewritten; a fresh shipment gets the vanilla Item/key/value shape with a
  ## count of one (the exact count is not read by perfection).
  if save.basicShippedNode.isNil:
    save.basicShippedNode = newElement("basicShipped")
    save.playerNode.add save.basicShippedNode
  var added: seq[string] = @[]
  for id in save.state.farmer.basicShipped:
    if id notin save.initialState.farmer.basicShipped:
      added.add id
  added.sort()
  for id in added:
    let item = newElement("item")
    let key = newElement("key")
    key.add newItemText("string", id)
    item.add key
    let value = newElement("value")
    value.add newIntText("int", 1)
    item.add value
    save.basicShippedNode.add item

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

proc ensureExperienceNode(save: SaveDocument): XmlNode =
  ## Farmer.experiencePoints is NetArray<int, NetInt>(6) (Farmer.cs:211):
  ## five skills plus the mastery slot. Created only when a typed XP changed.
  if save.experienceNode.isNil:
    save.experienceNode = newElement("experiencePoints")
    for _ in 0 ..< 6:
      save.experienceNode.add newIntText("int", 0)
    save.playerNode.add save.experienceNode
  save.experienceNode

proc writeExperienceIndex(save: SaveDocument, index, value: int) =
  ## Edits one <int> of the retained array, in place, preserving order.
  let node = save.ensureExperienceNode()
  var position = 0
  for child in node:
    if child.kind == xnElement and child.tag == "int":
      if position == index:
        setNodeText(child, $value)
        return
      inc position

proc syncOtherSkills(save: SaveDocument) =
  ## experiencePoints[0] farming, [2] foraging, [3] mining plus the matching
  ## level NetInts (Farmer.cs:211, :3048). Fishing and combat keep their own
  ## sync procs.
  let state = save.state.farmer
  let initial = save.initialState.farmer
  if state.farmingXp != initial.farmingXp:
    save.writeExperienceIndex(0, state.farmingXp)
  if state.foragingXp != initial.foragingXp:
    save.writeExperienceIndex(2, state.foragingXp)
  if state.miningXp != initial.miningXp:
    save.writeExperienceIndex(3, state.miningXp)
  if state.foragingLevel != initial.foragingLevel:
    if not setChildText(save.playerNode, "foragingLevel", $state.foragingLevel):
      save.playerNode.add newIntText("foragingLevel", state.foragingLevel)
  if state.miningLevel != initial.miningLevel:
    if not setChildText(save.playerNode, "miningLevel", $state.miningLevel):
      save.playerNode.add newIntText("miningLevel", state.miningLevel)
  if state.luckLevel != initial.luckLevel:
    if not setChildText(save.playerNode, "luckLevel", $state.luckLevel):
      save.playerNode.add newIntText("luckLevel", state.luckLevel)

proc syncProfessions(save: SaveDocument) =
  ## <professions><int>..</int></professions> (Farmer.cs:229). Only rewritten
  ## when the typed set changed, so an untouched save keeps its exact order.
  if save.state.farmer.professions == save.initialState.farmer.professions:
    return
  var node = childNamed(save.playerNode, "professions")
  if node.isNil:
    node = newElement("professions")
    save.playerNode.add node
  while node.len > 0:
    node.delete(0)
  var ids: seq[int]
  for id in save.state.farmer.professions:
    ids.add id
  ids.sort()
  for id in ids:
    node.add newIntText("int", id)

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

proc syncSlimeHutchFields(buildingNode: XmlNode, building: BuildingState)
proc syncPondFields(buildingNode: XmlNode, building: BuildingState)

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
  # A Fish Pond keeps its fish count in currentOccupants (FishPond.cs:100);
  # Coop/Barn interiors use it for their animals.
  let isPond = "Fish Pond" in building.buildingType or
               "FishPond" in building.buildingType
  node.syncBuildingField(
    "currentOccupants",
    $(if isPond: building.currentOccupants else: building.animals.len))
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
  node.syncHayInBuilding(building)
  node.syncSlimeHutchFields(building)
  node.syncPondFields(building)
proc replaceNodeText(node: XmlNode, value: string) =
  ## In-place text edit: keeps the element's tag and attributes.
  if node.isNil or nodeText(node).strip == value:
    return
  while node.len > 0:
    node.delete(0)
  node.add newText(value)

proc createSlimeNode(slime: SlimeSaveState): XmlNode =
  ## Minimal GreenSlime node for a slime born in the port. GreenSlime.cs:40-97
  ## declares the NetFields; the order here follows that declaration, with the
  ## Character name/Position fields first as in the FarmHouse characters the
  ## port already reads. Unknown fields the game adds are untouched on
  ## existing nodes; only brand-new slimes use this shape.
  var colorChildren: seq[XmlNode]
  let parts = slime.color.split(',')
  if parts.len == 4:
    colorChildren = @[
      newItemText("R", parts[0].strip),
      newItemText("G", parts[1].strip),
      newItemText("B", parts[2].strip),
      newItemText("A", parts[3].strip)]
  newXmlTree("GreenSlime", @[
    newItemText("name", if slime.name.len > 0: slime.name else: "Green Slime"),
    newItemText("health", $slime.health),
    newXmlTree("Position", @[
      newItemText("X", $(slime.tileX * 64)),
      newItemText("Y", $(slime.tileY * 64))]),
    newItemText("cute", $slime.cute),
    newItemText("ageUntilFullGrown", $slime.ageUntilFullGrown),
    newXmlTree("color", colorChildren)],
    {XsiTypeAttr: "GreenSlime"}.toXmlAttributes)

proc syncSlimeHutchFields(buildingNode: XmlNode, building: BuildingState) =
  ## Writes only the SlimeHutch values the sim owns. Untouched documents (no
  ## hutch fields, no typed slimes) are left byte-for-byte alone.
  let indoors = childNamed(buildingNode, "indoors")
  if indoors.isNil:
    return
  let location = childNamed(indoors, "GameLocation")
  if location.isNil:
    return
  let matings = childNamed(location, "slimeMatingsLeft")
  if not matings.isNil:
    replaceNodeText(matings, $building.slimeMatingsLeft)
  var spots = childNamed(location, "waterSpots")
  if spots.isNil:
    var anySpot = false
    for spot in building.slimeWaterSpots:
      anySpot = anySpot or spot
    if anySpot:
      # XmlSerializer writes a List<bool> as repeated <boolean> elements; the
      # NetArray is an IList<bool>, so the port uses the same element name.
      spots = newElement("waterSpots")
      for spot in building.slimeWaterSpots:
        spots.add newItemText("boolean", $spot)
      location.add spots
  else:
    var i = 0
    for child in spots:
      if child.kind != xnElement or i >= building.slimeWaterSpots.len:
        continue
      replaceNodeText(child, $building.slimeWaterSpots[i])
      inc i
  var characters = childNamed(location, "characters")
  if characters.isNil:
    if building.slimes.len == 0:
      return
    characters = newElement("characters")
    location.add characters
  var typed: seq[XmlNode]
  for child in characters:
    if child.kind == xnElement and child.xmlType == "GreenSlime":
      typed.add child
  for i, slime in building.slimes:
    var node: XmlNode
    if i < typed.len:
      node = typed[i]
    else:
      node = createSlimeNode(slime)
      characters.add node
    let name = childNamed(node, "name")
    if not name.isNil:
      replaceNodeText(name, slime.name)
    let health = childNamed(node, "health")
    if not health.isNil:
      replaceNodeText(health, $slime.health)
    let pos = childNamed(node, "Position")
    if not pos.isNil:
      let x = childNamed(pos, "X")
      let y = childNamed(pos, "Y")
      if not x.isNil:
        replaceNodeText(x, $(slime.tileX * 64))
      if not y.isNil:
        replaceNodeText(y, $(slime.tileY * 64))
    let cute = childNamed(node, "cute")
    if not cute.isNil:
      replaceNodeText(cute, $slime.cute)
    let age = childNamed(node, "ageUntilFullGrown")
    if not age.isNil:
      replaceNodeText(age, $slime.ageUntilFullGrown)
    let color = childNamed(node, "color")
    let parts = slime.color.split(',')
    if not color.isNil and parts.len == 4:
      for channelValue in [("R", parts[0]), ("G", parts[1]),
                           ("B", parts[2]), ("A", parts[3])]:
        let channel = childNamed(color, channelValue[0])
        if not channel.isNil:
          replaceNodeText(channel, channelValue[1].strip)
  # Drop trailing typed slimes the port removed (sold or moved). Unknown
  # non-GreenSlime characters are never touched.
  if typed.len > building.slimes.len:
    for i in countdown(typed.len - 1, building.slimes.len):
      for j in 0 ..< characters.len:
        if characters[j] == typed[i]:
          characters.delete(j)
          break

proc syncPondItemField(node: XmlNode, tag, itemId: string, count: int) =
  ## Writes an existing <output>/<neededItem> payload in place. A missing
  ## holder is only created when the sim has an item, and then gets a minimal
  ## Object payload like the other newly created items.
  var holder = childNamed(node, tag)
  if holder.isNil:
    if itemId.len == 0:
      return
    holder = newElement(tag)
    node.add holder
  var payload = findItemPayload(holder)
  if payload.isNil:
    if itemId.len == 0:
      return
    let item = createItemNode(initItemStack("Object", itemId, max(1, count)))
    item.tag = "Object"
    holder.add item
    return
  # An emptied pond writes an empty id rather than leaving a stale item: the
  # holder node itself is never removed, so the DOM shape stays stable.
  discard setChildText(payload, "itemId", itemId)
  discard setChildText(payload, "stack", $max(0, count))

proc syncPondFields(buildingNode: XmlNode, building: BuildingState) =
  ## FishPond NetFields (FishPond.cs:36-65). Only fields already present in
  ## the DOM are rewritten, so a non-pond Building and a hand-written fixture
  ## keep their bytes; sign/overrideWaterColor stay untouched.
  buildingNode.syncBuildingField("fishType", building.pondFishType)
  buildingNode.syncBuildingField("lastUnlockedPopulationGate",
                                 $building.pondLastUnlockedPopulationGate)
  buildingNode.syncBuildingField("hasCompletedRequest",
                                 $building.pondHasCompletedRequest)
  buildingNode.syncBuildingField("goldenAnimalCracker",
                                 $building.pondGoldenAnimalCracker)
  buildingNode.syncBuildingField("neededItemCount",
                                 $building.pondNeededItemCount)
  buildingNode.syncBuildingField("daysSinceSpawn",
                                 $building.pondDaysSinceSpawn)
  buildingNode.syncBuildingField("nettingStyle",
                                 $building.pondNettingStyle)
  buildingNode.syncBuildingField("seedOffset", $building.pondSeedOffset)
  buildingNode.syncBuildingField("hasSpawnedFish",
                                 $building.pondHasSpawnedFish)
  buildingNode.syncPondItemField("neededItem", building.pondNeededItemId,
                                 building.pondNeededItemCount)
  buildingNode.syncPondItemField("output", building.pondOutputItemId,
                                 building.pondOutputItemCount)

proc createSlimeBallEntry(x, y: int): XmlNode =
  ## XmlSerializer shape for a new <item> in a Slime Hutch <objects>
  ## dictionary: <key><Vector2/></key><value><Object>...</Object></value></item>.
  ## Vanilla creates the ball with ItemRegistry.Create<Object>("(BC)56") and
  ## sets fragility = 2 (SlimeHutch.cs:100-101). Existing nodes are never
  ## rebuilt; this shape is only used for a ball dropped after load.
  var children: seq[XmlNode]
  children.add newItemText("isLostItem", "false")
  children.add newIntText("category", -9)
  children.add newItemText("hasBeenInInventory", "false")
  children.add newItemText("name", "Slime Ball")
  children.add newIntText("parentSheetIndex", 56)
  children.add newItemText("itemId", "56")
  children.add newItemText("specialItem", "false")
  children.add newItemText("isRecipe", "false")
  children.add newIntText("quality", 0)
  children.add newIntText("stack", 1)
  children.add newIntText("SpecialVariable", 0)
  let tileLocation = newElement("tileLocation")
  tileLocation.add newIntText("X", x)
  tileLocation.add newIntText("Y", y)
  children.add tileLocation
  children.add newIntText("owner", 0)
  children.add newItemText("type", "Crafting")
  children.add newItemText("canBeSetDown", "true")
  children.add newItemText("canBeGrabbed", "true")
  children.add newItemText("isSpawnedObject", "false")
  children.add newItemText("questItem", "false")
  children.add newItemText("isOn", "true")
  children.add newIntText("fragility", 2)
  children.add newIntText("price", 0)
  children.add newIntText("edibility", -300)
  children.add newItemText("bigCraftable", "true")
  children.add newItemText("setOutdoors", "true")
  children.add newItemText("setIndoors", "true")
  children.add newItemText("readyForHarvest", "false")
  children.add newItemText("showNextIndex", "false")
  children.add newItemText("flipped", "false")
  children.add newItemText("isLamp", "false")
  children.add newIntText("minutesUntilReady", 0)
  let box = newElement("boundingBox")
  box.add newIntText("X", x * 64)
  box.add newIntText("Y", y * 64)
  box.add newIntText("Width", 64)
  box.add newIntText("Height", 64)
  let boxLocation = newElement("Location")
  boxLocation.add newIntText("X", x * 64)
  boxLocation.add newIntText("Y", y * 64)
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
  let objectNode = newXmlTree("Object", children)
  let key = newElement("key")
  let vector = newElement("Vector2")
  vector.add newIntText("X", x)
  vector.add newIntText("Y", y)
  key.add vector
  let value = newElement("value")
  value.add objectNode
  let item = newElement("item")
  item.add key
  item.add value
  item

proc syncSlimeHutchObjects(save: SaveDocument, buildingNode: XmlNode,
                           building: BuildingState, buildingIndex: int) =
  ## Mirrors typed Slime Balls into the hutch interior <objects> dictionary.
  ## A collected ball deletes exactly its retained <item>; a ball dropped by
  ## the day pass appends a full entry. Retained nodes and every other hutch
  ## object keep their bytes.
  if not building.isSlimeHutch:
    return
  let indoors = childNamed(buildingNode, "indoors")
  if indoors.isNil:
    return
  let location = childNamed(indoors, "GameLocation")
  if location.isNil:
    return
  let key = buildingKey(building, buildingIndex)
  var live = initHashSet[(int, int)]()
  for ball in building.slimeBalls:
    live.incl (ball.x, ball.y)
  var objects = save.slimeBallObjectsNodes.getOrDefault(key)
  var removals: seq[(int, int)]
  for (k, x, y) in save.slimeBallNodes.keys:
    if k == key and not live.contains((x, y)):
      removals.add (x, y)
  for tile in removals:
    let node = save.slimeBallNodes[(key, tile[0], tile[1])]
    save.slimeBallNodes.del((key, tile[0], tile[1]))
    if objects.isNil:
      continue
    for i in 0 ..< objects.len:
      if objects[i] == node:
        objects.delete(i)
        break
  var additions: seq[(int, int)]
  for ball in building.slimeBalls:
    if not save.slimeBallNodes.hasKey((key, ball.x, ball.y)):
      additions.add (ball.x, ball.y)
  if additions.len == 0:
    return
  if objects.isNil:
    objects = childNamed(location, "objects")
    if objects.isNil:
      objects = newElement("objects")
      location.add objects
    save.slimeBallObjectsNodes[key] = objects
  for tile in additions:
    let entry = createSlimeBallEntry(tile[0], tile[1])
    objects.add entry
    save.slimeBallNodes[(key, tile[0], tile[1])] = entry

proc createFloorItemEntry(item: FloorItem): XmlNode =
  ## A GameLocation <objects> entry for an overnight animal drop
  ## (FarmAnimal.cs:1082-1092 -> Utility.spawnObjectAround). Existing nodes are
  ## never rebuilt; this shape is only used for a drop that happened after load.
  ## The port knows the itemId and quality but not Data/Objects' name/category,
  ## so those keep their deserialization defaults; the PC client resolves the
  ## item by itemId anyway.
  var children: seq[XmlNode]
  children.add newItemText("isLostItem", "false")
  children.add newIntText("category", 0)
  children.add newItemText("hasBeenInInventory", "false")
  children.add newItemText("name", "")
  children.add newIntText("parentSheetIndex", int(parseIntOrZero(item.itemId)))
  children.add newItemText("itemId", item.itemId)
  children.add newItemText("specialItem", "false")
  children.add newItemText("isRecipe", "false")
  children.add newIntText("quality", item.quality)
  children.add newIntText("stack", 1)
  children.add newIntText("SpecialVariable", 0)
  let tileLocation = newElement("tileLocation")
  tileLocation.add newIntText("X", item.tileX)
  tileLocation.add newIntText("Y", item.tileY)
  children.add tileLocation
  children.add newIntText("owner", 0)
  children.add newItemText("type", "Basic")
  children.add newItemText("canBeSetDown", "true")
  children.add newItemText("canBeGrabbed", "true")
  children.add newItemText("isSpawnedObject", "true")
  children.add newItemText("questItem", "false")
  children.add newItemText("isOn", "false")
  children.add newIntText("fragility", 0)
  children.add newIntText("price", 0)
  children.add newIntText("edibility", -300)
  children.add newItemText("bigCraftable", "false")
  children.add newItemText("setOutdoors", "false")
  children.add newItemText("setIndoors", "true")
  children.add newItemText("readyForHarvest", "false")
  children.add newItemText("showNextIndex", "false")
  children.add newItemText("flipped", "false")
  children.add newItemText("isLamp", "false")
  children.add newIntText("minutesUntilReady", 0)
  let box = newElement("boundingBox")
  box.add newIntText("X", item.tileX * 64)
  box.add newIntText("Y", item.tileY * 64)
  box.add newIntText("Width", 64)
  box.add newIntText("Height", 64)
  let boxLocation = newElement("Location")
  boxLocation.add newIntText("X", item.tileX * 64)
  boxLocation.add newIntText("Y", item.tileY * 64)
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
  let objectNode = newXmlTree("Object", children)
  let key = newElement("key")
  let vector = newElement("Vector2")
  vector.add newIntText("X", item.tileX)
  vector.add newIntText("Y", item.tileY)
  key.add vector
  let value = newElement("value")
  value.add objectNode
  let entry = newElement("item")
  entry.add key
  entry.add value
  entry

proc syncFloorObjects(save: SaveDocument, buildingNode: XmlNode,
                      building: BuildingState, buildingIndex: int) =
  ## Mirrors BuildingState.floor into the AnimalHouse interior <objects>
  ## dictionary. A collected drop deletes exactly its retained <item>; a drop
  ## from the day pass appends a full entry. Hay, troughs and every other
  ## interior object keep their bytes, and no entry is ever duplicated: the
  ## key is the tile, which is unique in the vanilla dictionary.
  let key = buildingKey(building, buildingIndex)
  var objects = save.floorObjectsNodes.getOrDefault(key)
  if objects.isNil:
    let indoors = childNamed(buildingNode, "indoors")
    if indoors.isNil:
      return
    let location = childNamed(indoors, "GameLocation")
    if location.isNil:
      return
    objects = childNamed(location, "objects")
  # Collected drops: retained node no longer has a live floor item.
  var removals: seq[(int, int)]
  for (k, x, y) in save.floorNodes.keys:
    if k != key:
      continue
    var alive = false
    for item in building.floor:
      if item.tileX == x and item.tileY == y:
        alive = true
        break
    if not alive:
      removals.add (x, y)
  for tile in removals:
    let node = save.floorNodes[(key, tile[0], tile[1])]
    save.floorNodes.del((key, tile[0], tile[1]))
    if objects.isNil:
      continue
    for i in 0 ..< objects.len:
      if objects[i] == node:
        objects.delete(i)
        break
  # New drops: a live floor item with no retained node.
  var additions: seq[FloorItem]
  for item in building.floor:
    if not save.floorNodes.hasKey((key, item.tileX, item.tileY)):
      additions.add item
  if additions.len == 0:
    return
  if objects.isNil:
    let indoors = childNamed(buildingNode, "indoors")
    if indoors.isNil:
      return
    let location = childNamed(indoors, "GameLocation")
    if location.isNil:
      return
    objects = newElement("objects")
    location.add objects
    save.floorObjectsNodes[key] = objects
  for item in additions:
    let entry = createFloorItemEntry(item)
    objects.add entry
    save.floorNodes[(key, item.tileX, item.tileY)] = entry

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
    save.syncSlimeHutchObjects(node, building, i)
    save.syncFloorObjects(node, building, i)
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

proc syncChestConsumedMineLevels(save: SaveDocument) =
  ## Writes Farmer.chestConsumedMineLevels (Farmer.cs:893-894). Existing
  ## <item> entries are updated in place and only new levels are appended, so
  ## every unrelated DOM node stays byte-for-byte. The container is created
  ## only when the typed table actually has an entry to persist.
  var node = childNamed(save.playerNode, "chestConsumedMineLevels")
  if node.isNil:
    if save.state.chestConsumedMineLevels.len == 0:
      return
    node = newElement("chestConsumedMineLevels")
    save.playerNode.add node
  var seen = initHashSet[int]()
  for item in node:
    if item.kind != xnElement or item.tag != "item":
      continue
    let keyNode = childNamed(item, "key")
    var level = parseIntOr(childNamed(keyNode, "int"), -1)
    if level < 0:
      level = parseIntOr(childNamed(keyNode, "long"), -1)
    if level < 0:
      continue
    seen.incl level
    let valueNode = childNamed(item, "value")
    if valueNode.isNil:
      continue
    var flag = childNamed(valueNode, "boolean")
    if flag.isNil:
      flag = childNamed(valueNode, "bool")
    if flag.isNil:
      continue
    setElementText(flag, if save.state.chestConsumedMineLevels.getOrDefault(
                    level): "true" else: "false")
  var levels: seq[int]
  for level in save.state.chestConsumedMineLevels.keys:
    if level notin seen:
      levels.add level
  levels.sort()
  for level in levels:
    let item = newElement("item")
    let key = newElement("key")
    key.add newIntText("int", level)
    item.add key
    let value = newElement("value")
    value.add newItemText("boolean", if save.state.chestConsumedMineLevels[
                                 level]: "true" else: "false")
    item.add value
    node.add item

proc ensureRootElement(save: SaveDocument, tag: string): XmlNode =
  ## Returns the root-level element, appending it when a changed save did not
  ## carry it (synthetic fixtures and pre-1.5 saves lack island fields).
  result = childNamed(save.root, tag)
  if result.isNil:
    result = newElement(tag)
    save.root.add result

proc syncIslandState(save: SaveDocument) =
  ## Writes back only the Ginger Island root fields the typed IslandState
  ## owns (SaveGame.cs:78-80, :165, :214). The elements are rebuilt only when
  ## their typed value differs from the loaded baseline, so an untouched save
  ## keeps its original bytes (toXml returns originalXml) and a touched one
  ## leaves every unknown sibling verbatim.
  let before = save.initialState.island
  let now = save.state.island
  if now.goldenWalnuts != before.goldenWalnuts:
    setElementText(save.ensureRootElement("goldenWalnuts"), $now.goldenWalnuts)
  if now.goldenWalnutsFound != before.goldenWalnutsFound:
    setElementText(save.ensureRootElement("goldenWalnutsFound"),
                   $now.goldenWalnutsFound)
  if now.collectedNutTracker != before.collectedNutTracker:
    let node = save.ensureRootElement("collectedNutTracker")
    clearChildren(node)
    var keys: seq[string]
    for key in now.collectedNutTracker:
      keys.add key
    keys.sort()
    for key in keys:
      node.add newItemText("string", key)
  if now.limitedNutDrops != before.limitedNutDrops:
    let node = save.ensureRootElement("limitedNutDrops")
    clearChildren(node)
    var keys: seq[string]
    for key in now.limitedNutDrops.keys:
      keys.add key
    keys.sort()
    for key in keys:
      # SaveablePair<string,int> serializes its two one-length array fields
      # as <key><string>..</string></key><value><int>..</int></value>
      # (SaveablePair.cs:6-24).
      let item = newElement("SaveablePair")
      let keyNode = newElement("key")
      keyNode.add newItemText("string", key)
      item.add keyNode
      let valueNode = newElement("value")
      valueNode.add newIntText("int", now.limitedNutDrops[key])
      item.add valueNode
      node.add item
  if now.foundBuriedNuts != before.foundBuriedNuts:
    let node = save.ensureRootElement("foundBuriedNuts")
    clearChildren(node)
    var keys: seq[string]
    for key in now.foundBuriedNuts:
      keys.add key
    keys.sort()
    for key in keys:
      node.add newItemText("string", key)


proc writeBoolArray(node: XmlNode, values: seq[bool])

proc syncIslandProgress(save: SaveDocument) =
  ## Writes back only the IslandFieldOffice fields the typed IslandProgress
  ## owns (IslandFieldOffice.cs:42-88). A save without the location keeps the
  ## default progress and is never given a fabricated GameLocation.
  if save.fieldOfficeNode.isNil:
    return
  let before = save.initialState.islandProgress
  let now = save.state.islandProgress
  if now == before:
    return
  let location = save.fieldOfficeNode
  if now.fossilPiecesDonated != before.fossilPiecesDonated:
    var piecesNode = childNamed(location, "piecesDonated")
    if piecesNode.isNil:
      piecesNode = newElement("piecesDonated")
      location.add piecesNode
    var values: seq[bool]
    for i in 0 ..< TotalFossilPieces:
      values.add i in now.fossilPiecesDonated
    writeBoolArray(piecesNode, values)
  let restored = [("skeleton", "centerSkeletonRestored"),
                  ("snake", "snakeRestored"),
                  ("bat", "batRestored"),
                  ("frog", "frogRestored")]
  for (key, tag) in restored:
    let nowValue = key in now.fieldOfficeRestored
    let beforeValue = key in before.fieldOfficeRestored
    if nowValue != beforeValue:
      var node = childNamed(location, tag)
      if node.isNil:
        node = newElement(tag)
        location.add node
      setElementText(node, $nowValue)
  if now.plantsRestoredLeft != before.plantsRestoredLeft:
    var node = childNamed(location, "plantsRestoredLeft")
    if node.isNil:
      node = newElement("plantsRestoredLeft")
      location.add node
    setElementText(node, $now.plantsRestoredLeft)
  if now.plantsRestoredRight != before.plantsRestoredRight:
    var node = childNamed(location, "plantsRestoredRight")
    if node.isNil:
      node = newElement("plantsRestoredRight")
      location.add node
    setElementText(node, $now.plantsRestoredRight)
  if now.hasFailedSurveyToday != before.hasFailedSurveyToday:
    var node = childNamed(location, "hasFailedSurveyToday")
    if node.isNil:
      node = newElement("hasFailedSurveyToday")
      location.add node
    setElementText(node, $now.hasFailedSurveyToday)

proc writeBoolArray(node: XmlNode, values: seq[bool]) =  ## Rewrites the boolean payload under `node`, keeping an existing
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

proc syncMuseum(save: SaveDocument) =
  ## Rebuilds <museumPieces> from typed state when a donation or rearrange
  ## changed it, and updates <lostBooksFound> in place. A save without the
  ## ArchaeologyHouse location is never extended.
  if save.museumNode.isNil:
    return
  if save.state.museum.pieces != save.initialState.museum.pieces:
    if save.museumPiecesNode.isNil:
      save.museumPiecesNode = newElement("museumPieces")
      save.museumNode.add save.museumPiecesNode
    clearChildren(save.museumPiecesNode)
    for tile, itemId in save.state.museum.pieces:
      let item = newElement("item")
      let key = newElement("key")
      let vector = newElement("Vector2")
      vector.add newIntText("X", tile[0])
      vector.add newIntText("Y", tile[1])
      key.add vector
      item.add key
      let value = newElement("value")
      value.add newItemText("string", itemId)
      item.add value
      save.museumPiecesNode.add item
  if save.state.museum.lostBooksFound !=
     save.initialState.museum.lostBooksFound and not save.lostBooksNode.isNil:
    discard setChildText(save.root, "lostBooksFound",
                         $save.state.museum.lostBooksFound)

const MasteryStatKeys* = [
  ## Stats counters the port can create at runtime (MasteryExp and its spent
  ## bookkeeping, MasteryTrackerMenu.cs:251-309, :455-465). Unlike the other
  ## generic counters these may be absent from the save, so syncStats appends
  ## them instead of only updating existing entries.
  "MasteryExp", "masteryLevelsSpent", "mastery_0", "mastery_1", "mastery_2",
  "mastery_3", "mastery_4", "trinketSlots"]

proc syncStats*(save: SaveDocument) =
  ## Writes back generic Stats counters the port mutated (museum donations
  ## today). Keys already present in <stats><Values> are updated in place;
  ## the mastery counters are the one documented exception and are appended
  ## when a gameplay action created them. An untouched save keeps its exact
  ## bytes because nothing is appended while the value stays at its loaded
  ## default.
  let statsNode = childNamed(save.playerNode, "stats")
  if statsNode.isNil:
    return
  let values = childNamed(statsNode, "Values")
  if values.isNil:
    return
  for key, value in save.state.farmer.playerStats:
    if save.initialState.farmer.playerStats.getOrDefault(key, 0) == value:
      continue
    var wrote = false
    for item in values:
      if item.kind != xnElement or item.tag != "item":
        continue
      let keyNode = childNamed(item, "key")
      if keyNode.isNil or nodeText(childNamed(keyNode, "string")).strip != key:
        continue
      let valueNode = childNamed(item, "value")
      if valueNode.isNil:
        break
      let text = $value
      if not setChildText(valueNode, "unsignedInt", text):
        if not setChildText(valueNode, "int", text):
          discard setChildText(valueNode, "long", text)
      wrote = true
      break
    if not wrote and key in MasteryStatKeys:
      let item = newElement("item")
      let keyNode = newElement("key")
      let keyText = newElement("string")
      keyText.add newText(key)
      keyNode.add keyText
      item.add keyNode
      let valueNode = newElement("value")
      let valueText = newElement("unsignedInt")
      valueText.add newText($value)
      valueNode.add valueText
      item.add valueNode
      values.add item

proc syncJotpkProgress(save: SaveDocument) =
  ## Write Farmer.jotpkProgress (Farmer.cs:860) back into its retained node.
  ## Only runs when the typed value differs from the loaded one, so an
  ## untouched save keeps its exact bytes. A null NetRef (game over,
  ## AbigailGame.cs:2343) is written as xsi:nil; a missing field is appended.
  let desired = save.state.farmer.jotpkProgress
  let before = save.initialState.farmer.jotpkProgress
  if desired == before:
    return
  var node = save.jotpkNode
  if node.isNil:
    if desired.isNone:
      return
    node = newElement("JOTPKProgress")
    save.playerNode.add node
    save.jotpkNode = node
  if desired.isNone:
    for i in countdown(node.len - 1, 0):
      node.delete(i)
    node.attrs = {"xsi:nil": "true"}.toXmlAttributes
    return
  if not node.attrs.isNil and node.attrs.hasKey("xsi:nil"):
    node.attrs.del("xsi:nil")
  let p = desired.get
  proc put(tag, value: string) =
    if not setChildText(node, tag, value):
      node.add newItemText(tag, value)
  put "bulletDamage", $p.bulletDamage
  put "fireSpeedLevel", $p.fireSpeedLevel
  put "ammoLevel", $p.ammoLevel
  put "spreadPistol", (if p.spreadPistol: "true" else: "false")
  put "runSpeedLevel", $p.runSpeedLevel
  put "lives", $p.lives
  put "coins", $p.coins
  put "score", $p.score
  put "died", (if p.died: "true" else: "false")
  put "whichRound", $p.whichRound
  put "whichWave", $p.whichWave
  put "heldItem", $p.heldItem
  put "world", $p.world
  put "waveTimer", $p.waveTimer
  let oldChances = if before.isSome: before.get.monsterChances else: @[]
  var chances = childNamed(node, "monsterChances")
  if p.monsterChances != oldChances or chances.isNil:
    if chances.isNil:
      chances = newElement("monsterChances")
      node.add chances
    else:
      for i in countdown(chances.len - 1, 0):
        chances.delete(i)
    for c in p.monsterChances:
      chances.add newXmlTree("Vector2", [
        newItemText("X", $c.x), newItemText("Y", $c.y)])

proc syncState(save: SaveDocument) =
  save.syncAnimals()
  # Silo hay is a scalar GameLocation field; only an existing node is edited,
  # so a fixture without <piecesOfHay> round-trips byte-for-byte.
  if not save.farmNode.isNil:
    discard setChildText(save.farmNode, "piecesOfHay",
                         $save.state.piecesOfHay)
    # Farm.grandpaScore / hasSeenGrandpaNote (Farm.cs:90-91, :106). Update in
    # place only; a save without these nodes keeps round-tripping unchanged.
    if save.state.farm.grandpaScore != save.initialState.farm.grandpaScore:
      discard setChildText(save.farmNode, "grandpaScore",
                           $save.state.farm.grandpaScore)
    if save.state.farm.hasSeenGrandpaNote !=
         save.initialState.farm.hasSeenGrandpaNote:
      discard setChildText(save.farmNode, "hasSeenGrandpaNote",
                           $save.state.farm.hasSeenGrandpaNote)
  save.ensureTerrainNodes()
  save.syncTerrainFeatures()
  save.syncFarmObjects()
  discard setChildText(save.playerNode, "money", $save.state.farmer.money)
  if save.state.farmer.clubCoins != save.initialState.farmer.clubCoins:
    if not setChildText(save.playerNode, "clubCoins",
                        $save.state.farmer.clubCoins):
      save.playerNode.add newItemText("clubCoins",
                                      $save.state.farmer.clubCoins)
  if save.state.farmer.qiGems != save.initialState.farmer.qiGems:
    if not setChildText(save.playerNode, "qiGems",
                        $save.state.farmer.qiGems):
      save.playerNode.add newItemText("qiGems", $save.state.farmer.qiGems)
  save.syncJotpkProgress()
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
  # Update in place only: setChildText never invents a missing node, so an
  # older save without these elements still round-trips byte-for-byte.
  discard setChildText(save.playerNode, "lastSeenMovieWeek",
                       $save.state.farmer.lastSeenMovieWeek)
  discard setChildText(save.playerNode, "theaterBuildDate",
                       $save.state.farmer.theaterBuildDate)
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
  save.syncIslandState()
  save.syncIslandProgress()
  if save.state.deepestMineLevel != save.initialState.deepestMineLevel:
    discard setChildText(save.playerNode, "deepestMineLevel",
                         $save.state.deepestMineLevel)
  if save.state.timesReachedMineBottom !=
       save.initialState.timesReachedMineBottom:
    discard setChildText(save.playerNode, "timesReachedMineBottom",
                         $save.state.timesReachedMineBottom)
  if save.state.chestConsumedMineLevels !=
       save.initialState.chestConsumedMineLevels:
    save.syncChestConsumedMineLevels()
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
  if save.state.shopPlayerItems != save.initialState.shopPlayerItems:
    save.syncShopPlayerItems()
  if save.state.friendships != save.initialState.friendships:
    save.syncFriendships()
  if save.state.farmer.giftedItems != save.initialState.farmer.giftedItems:
    save.syncGiftedItems()
  if save.state.farmer.favoriteThing !=
       save.initialState.farmer.favoriteThing:
    discard setChildText(save.playerNode, "favoriteThing",
                         save.state.farmer.favoriteThing)
  if save.state.samBandName != save.initialState.samBandName:
    discard setChildText(save.root, "samBandName", save.state.samBandName)
  if save.state.elliottBookName != save.initialState.elliottBookName:
    discard setChildText(save.root, "elliottBookName",
                         save.state.elliottBookName)
  if save.state.farmer.spouse != save.initialState.farmer.spouse or
     save.state.farmer.children != save.initialState.farmer.children or
     save.state.farmer.pet != save.initialState.farmer.pet or
     save.state.farmer.cribStyle != save.initialState.farmer.cribStyle:
    save.syncFamily()
  if save.state.farmer.knownRecipes != save.initialState.farmer.knownRecipes:
    save.syncCraftingRecipes()
  if save.state.farmer.knownCookingRecipes !=
       save.initialState.farmer.knownCookingRecipes:
    save.syncCookingRecipes()
  if save.state.fridge != save.initialState.fridge:
    save.syncFridge()
  save.syncChests()
  save.syncCrabPots()
  save.syncFurniture()
  save.syncDecorations()
  if save.state.farmer.houseUpgradeLevel !=
       save.initialState.farmer.houseUpgradeLevel:
    discard setChildText(save.playerNode, "houseUpgradeLevel",
                         $save.state.farmer.houseUpgradeLevel)
  if save.state.farmer.trashCanLevel !=
       save.initialState.farmer.trashCanLevel:
    discard setChildText(save.playerNode, "trashCanLevel",
                         $save.state.farmer.trashCanLevel)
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
  if save.state.farmer.eventsSeen != save.initialState.farmer.eventsSeen:
    ## A HashSet has no stable order; sort so a changed save is deterministic.
    ## Untouched saves never reach this branch and keep their original bytes.
    var ids: seq[string] = @[]
    for eventId in save.state.farmer.eventsSeen:
      ids.add eventId
    ids.sort()
    save.syncMailList(save.eventsSeenNode, "eventsSeen", ids)
  if save.state.farmer.basicShipped != save.initialState.farmer.basicShipped:
    save.syncBasicShipped()
  if save.state.farmer.questLog != save.initialState.farmer.questLog:
    save.syncQuests()
  save.syncSpecialOrders()
  if save.state.communityCenter != save.initialState.communityCenter:
    save.syncCommunityCenter()
  if save.state.museum != save.initialState.museum:
    save.syncMuseum()
  save.syncStats()
  if save.state.farmer.fishingExperience !=
       save.initialState.farmer.fishingExperience or
     save.state.farmer.fishingLevel != save.initialState.farmer.fishingLevel:
    save.syncFishingSkill()
  if save.state.farmer.health != save.initialState.farmer.health or
     save.state.farmer.maxHealth != save.initialState.farmer.maxHealth or
     save.state.farmer.combatLevel != save.initialState.farmer.combatLevel or
     save.state.farmer.combatXp != save.initialState.farmer.combatXp:
    save.syncCombatSkill()
  if save.state.farmer.farmingXp != save.initialState.farmer.farmingXp or
     save.state.farmer.foragingXp != save.initialState.farmer.foragingXp or
     save.state.farmer.miningXp != save.initialState.farmer.miningXp or
     save.state.farmer.foragingLevel !=
       save.initialState.farmer.foragingLevel or
     save.state.farmer.miningLevel != save.initialState.farmer.miningLevel or
     save.state.farmer.luckLevel != save.initialState.farmer.luckLevel:
    save.syncOtherSkills()
  save.syncProfessions()
  for dirt in save.state.farm.terrain:
    if save.dirtNodes.hasKey(dirt.uid):
      save.syncCrop(dirt)

proc toXml*(save: SaveDocument, compress = false): string =
  ## Preserve exact bytes for an unmodified PC save. Changed saves keep the
  ## original XML prolog and serialize the entire retained DOM.
  ##
  ## `compress` is opt-in and defaults to false: plain XML keeps the
  ## byte-for-byte round-trip contract and SaveGame.Load reads both forms.
  ## When true the result is wrapped in an RFC 1950 zlib stream by
  ## save_zlib.deflateZlibBest: fixed-Huffman LZ77 when it beats the stored
  ## writer, both PS3-safe pure Nim.
  if save.state == save.initialState:
    result = save.originalXml
  else:
    # releaseDom may have dropped the tree between saves; rebuild it from the
    # original bytes so syncState edits the same nodes it would have edited
    # without the release. Failing to rebuild must not silently write the
    # pre-play bytes over the runtime changes.
    if save.root.isNil and not save.ensureDom():
      raise newException(ValueError, "save DOM unavailable for serialization")
    save.syncState()
    save.dirty = true
    result = save.prolog
    result.add save.root, 0, 0, false
  if compress:
    result = deflateZlibBest(result)

# --- New Game profile -------------------------------------------------------
#
# CharacterCustomization.cs builds a brand-new SaveGame. The port has no
# second save fixture, so a new game is authored from the packaged seed save
# (assets/save_seed.xml, installed as save_default.xml) and then reset to the
# 1.6 starting rules: Spring 1 year 1, 500g, zero skills, no quests or mail.
# Only fields the port owns are rewritten; the rest of the seed DOM (map
# furniture, location data) is kept so the document stays loadable.

type
  NewGameProfile* = object
    ## Everything the customization form decides. Strings mirror the values
    ## vanilla stores in the save (<Gender> is "Male"/"Female").
    farmerName*: string
    farmName*: string
    favoriteThing*: string
    gender*: string          ## "Male" | "Female"
    farmType*: int           ## whichFarm id (CharacterCustomization.cs:1589)
    petType*: string         ## "Cat" | "Dog"
    petBreed*: int
    difficultyModifier*: float64
    seed*: uint64            ## uniqueIDForThisGame
    skin*: int
    hair*: int
    shirt*: int
    pants*: int

const
  NewGameMoney* = 500'i64
  NewGameStamina* = 270
  NewGameHealth* = 100

proc resetStats(save: SaveDocument) =
  ## Game1.stats is a fresh Stats object in a new game, so every counter is
  ## zero - not only daysPlayed (Game1.cs:7796 pins Spring 1 of year 1 to 0).
  ## Each <item> keeps its key and value type; only the number is rewritten.
  let stats = childNamed(save.playerNode, "stats")
  if stats.isNil:
    return
  let values = childNamed(stats, "Values")
  if values.isNil:
    return
  for item in values:
    if item.kind != xnElement or item.tag != "item":
      continue
    let value = childNamed(item, "value")
    if value.isNil:
      continue
    for child in value:
      if child.kind == xnElement:
        setNodeText(child, "0")

proc putText(parent: XmlNode, tag, value: string) =
  ## Exact replacement for a leaf field. setChildText only edits the first
  ## text child; the seed save has entities such as Scott&apos;s split into
  ## more than one text node, which left a stale suffix behind.
  let node = childNamed(parent, tag)
  if node.isNil:
    return
  var index = 0
  while index < node.len:
    if node[index].kind == xnText:
      node.delete(index)
    else:
      inc index
  node.add newText(value)

proc putGrandText(parent: XmlNode, childTag, tag, value: string) =
  putText(childNamed(parent, childTag), tag, value)

proc setNilNode(node: XmlNode) =
  ## Turn an equipped-item node into the xsi:nil form the game writes for an
  ## empty slot (Farmer's hat/boots/shirtItem/pantsItem are nullable).
  if node.isNil:
    return
  clearChildren(node)
  if node.attrs.isNil:
    node.attrs = newStringTable(modeCaseSensitive)
  node.attrs["xsi:nil"] = "true"

proc removeChildrenExcept(parent: XmlNode, keep: proc(node: XmlNode): bool) =
  ## Stable in-place filter: survivors keep their original order and identity,
  ## so re-running the same reset is idempotent.
  if parent.isNil:
    return
  var i = 0
  while i < parent.len:
    let node = parent[i]
    if node.kind == xnElement and not keep(node):
      parent.delete(i)
    else:
      inc i

const
  ## Farmer.initialTools (Farmer.cs:2531-2542): Axe, Hoe, WateringCan,
  ## Pickaxe and the Scythe (W)47. A new farmer owns exactly these.
  StarterToolTypes = ["Axe", "Hoe", "WateringCan", "Pickaxe", "MeleeWeapon"]

proc isStarterTool(node: XmlNode): bool =
  let kind = node.xmlType
  if kind == "MeleeWeapon":
    # The scythe is the only weapon in Farmer.initialTools.
    return nodeText(childNamed(node, "itemId")).strip == "47"
  kind in StarterToolTypes

proc resetInventory(save: SaveDocument, player: XmlNode) =
  ## Keep only the five starter tools, at base upgrade level. Vanilla starts
  ## with a 12-slot inventory (maxItems), so the late-game 24-slot bag and its
  ## contents are dropped. (The 15 parsnip seeds come from the FarmHouse gift
  ## box, not the bag, so they are not fabricated here.)
  if save.itemsNode.isNil:
    return
  save.itemsNode.removeChildrenExcept(isStarterTool)
  for node in save.itemsNode:
    if node.kind != xnElement:
      continue
    discard setChildText(node, "upgradeLevel", "0")
    if node.xmlType == "WateringCan":
      # The seed may hold an upgraded can; itemId/name carry the tier.
      discard setChildText(node, "name", "Watering Can")
      discard setChildText(node, "itemId", "WateringCan")
  # Vanilla hands the 15 parsnip seeds through the FarmHouse starter gift box
  # (Farmer.cs:3759 tags them FromStarterGiftBox). The port does not model that
  # gift-box interaction, so the same stack goes straight into the bag.
  save.itemsNode.add newXmlTree("Item", [
    newItemText("isLostItem", "false"),
    newItemText("category", "-74"),
    newItemText("hasBeenInInventory", "true"),
    newItemText("name", "Parsnip Seeds"),
    newItemText("itemId", "472"),
    newItemText("specialItem", "false"),
    newItemText("isRecipe", "false"),
    newItemText("quality", "0"),
    newItemText("stack", "15"),
    newItemText("SpecialVariable", "0"),
    newItemText("bigCraftable", "false"),
    newItemText("parentSheetIndex", "472")
  ], {XsiTypeAttr: "Object"}.toXmlAttributes)
  putText(player, "maxItems", "12")

proc resetPlayerProgress(save: SaveDocument, player: XmlNode) =
  ## Collections a fresh farmer starts empty. The nodes stay so the DOM keeps
  ## its vanilla shape and the loader reads "none".
  for tag in ["dialogueQuestionsAnswered", "activeDialogueEvents",
              "previousActiveDialogueEvents", "triggerActionsRun",
              "eventsSeen", "locationsVisited", "songsHeard", "mailbox",
              "basicShipped", "mineralsFound", "recipesCooked", "fishCaught",
              "archaeologyFound", "giftedItems", "tailoredItems",
              "callsReceived", "chestConsumedMineLevels"]:
    clearChildren(childNamed(player, tag))
  for tag in ["hat", "boots", "shirtItem", "pantsItem", "leftRing",
              "rightRing", "trinket"]:
    setNilNode(childNamed(player, tag))
  putText(player, "deepestMineLevel", "0")
  putText(player, "houseUpgradeLevel", "0")
  putText(player, "daysUntilHouseUpgrade", "0")
  putText(player, "caveChoice", "-1")
  putText(player, "clubCoins", "0")
  putText(player, "qiGems", "0")
  putText(player, "trashCanLevel", "0")
  putText(player, "totalMoneyEarned", "0")
  putText(player, "millisecondsPlayed", "0")
  putText(player, "saveTime", "0")
  putText(player, "timesReachedMineBottom", "0")
  # mostRecentBed is the FarmHouse bed spot in pixels (Farmer.cs:2074-2080).
  putGrandText(player, "mostRecentBed", "X", "576")
  putGrandText(player, "mostRecentBed", "Y", "576")

proc resetLocation(location: XmlNode) =
  ## Drop the dynamic contents of one location. Map data lives in the map
  ## asset, not the save; objects/terrain/animals/furniture are all things
  ## the previous farmer placed or grew.
  if location.isNil:
    return
  for tag in ["objects", "terrainFeatures", "largeTerrainFeatures",
              "resourceClumps", "debris", "animals", "Animals"]:
    clearChildren(childNamed(location, tag))
  putText(location, "numberOfSpawnedObjectsOnMap", "0")
  putText(location, "piecesOfHay", "0")

proc resetFarm(save: SaveDocument) =
  ## A brand-new farm has an empty field and only the starting buildings.
  ## Debris is randomly generated by vanilla at load time from the map; the
  ## port draws what the save holds, so an empty farm is the clean start.
  let farm = save.farmNode
  if farm.isNil:
    return
  resetLocation(farm)
  for tag in ["furniture", "characters", "fridge"]:
    clearChildren(childNamed(farm, tag))
  let buildings = childNamed(farm, "buildings")
  if not buildings.isNil:
    buildings.removeChildrenExcept(proc(node: XmlNode): bool =
      let kind = nodeText(childNamed(node, "buildingType")).strip
      # Farmhouse and Shipping Bin are always present; the Pet Bowl hosts the
      # starting pet and the Greenhouse exists (broken) from day one.
      kind in ["Farmhouse", "Shipping Bin", "Pet Bowl", "Greenhouse"])
    for node in buildings:
      if node.kind != xnElement:
        continue
      let indoors = childNamed(node, "indoors")
      if not indoors.isNil:
        resetLocation(childNamed(indoors, "GameLocation"))

proc resetFarmHouse(save: SaveDocument, profile: NewGameProfile) =
  ## The starter house keeps its bed and gets a fresh pet; wallpaper, fridge
  ## contents and every decoration from the seed save are cleared.
  let house = save.farmHouseNode
  if house.isNil:
    return
  resetLocation(house)
  let furniture = childNamed(house, "furniture")
  if not furniture.isNil:
    furniture.removeChildrenExcept(proc(node: XmlNode): bool =
      node.xmlType == "BedFurniture" or
        nodeText(childNamed(node, "name")).strip.toLowerAscii.contains("bed"))
  clearChildren(childNamed(house, "fridge"))
  let characters = childNamed(house, "characters")
  if not characters.isNil:
    clearChildren(characters)
    characters.add newPetNode(PetState(name: "", petType: profile.petType,
                                       breed: $profile.petBreed,
                                       friendship: 0, tileX: 8, tileY: 9,
                                       facing: 2))

proc applyNewGameProfile*(xml: string, profile: NewGameProfile): string =
  ## Parse the seed save, write the customization choices and the 1.6 start
  ## defaults, and return the serialized document. Raises XmlError (through
  ## loadSaveXml) when the template is malformed.
  var save = loadSaveXml(xml)
  let player = save.playerNode
  if player.isNil:
    return xml

  # Identity and appearance (Farmer.cs fields written by the customization).
  putText(player, "name", profile.farmerName)
  putText(player, "farmName", profile.farmName)
  putText(player, "favoriteThing", profile.favoriteThing)
  putText(player, "Gender", profile.gender)
  putText(player, "skin", $profile.skin)
  putText(player, "hair", $profile.hair)
  putText(player, "shirt", $profile.shirt)
  putText(player, "pants", $profile.pants)
  putText(player, "whichPetType", profile.petType)
  putText(player, "whichPetBreed", $profile.petBreed)
  putText(player, "difficultyModifier", $profile.difficultyModifier)
  putText(save.root, "whichFarm", $profile.farmType)

  # Money and vitals.
  save.state.farmer.money = NewGameMoney
  putText(player, "money", $NewGameMoney)
  putText(player, "stamina", $NewGameStamina)
  putText(player, "maxStamina", $NewGameStamina)
  putText(player, "health", $NewGameHealth)
  putText(player, "maxHealth", $NewGameHealth)

  # Calendar: Spring 1, year 1. <currentSeason> is the lowercase enum name.
  save.state.date = initGameDate(1, Spring, 1)
  putText(save.root, "currentSeason", "spring")
  putText(save.root, "dayOfMonth", "1")
  putText(save.root, "year", "1")
  putText(player, "dayOfMonthForSaveGame", "1")
  putText(player, "seasonForSaveGame", "0")
  putText(player, "yearForSaveGame", "1")
  save.resetStats()

  # Skills: level 0, zero XP, no professions or pending level-ups.
  for tag in ["farmingLevel", "fishingLevel", "foragingLevel",
              "miningLevel", "combatLevel", "luckLevel"]:
    putText(player, tag, "0")
  let xp = childNamed(player, "experiencePoints")
  if not xp.isNil:
    for node in xp:
      if node.kind == xnElement and node.tag == "int":
        setNodeText(node, "0")
  clearChildren(childNamed(player, "professions"))
  clearChildren(childNamed(player, "newLevels"))

  # Fresh-game social and progression state: no quests, mail, friendships,
  # achievements, recipes or event history. The nodes stay (the loader treats
  # an empty list as "none") so the DOM keeps its vanilla shape.
  for tag in ["questLog", "mailReceived", "mailForTomorrow", "mailbox",
              "achievements", "eventsSeen", "secretNotesSeen", "songsHeard",
              "specialItems", "specialBigCraftables", "cookingRecipes",
              "craftingRecipes", "friendshipData"]:
    clearChildren(childNamed(player, tag))
  clearChildren(childNamed(save.root, "eventsSeen"))

  # A new game must not inherit the seed save's bag, equipment, farm or
  # house. The seed is a real late-game save; without these resets the new
  # farmer spawned on a fully developed farm holding iridium tools.
  save.resetInventory(player)
  save.resetPlayerProgress(player)
  save.resetFarm()
  save.resetFarmHouse(profile)

  # Farm start: the FarmHouse bed tile, the same fallback initSession uses
  # when a save has no sleep point. Position is in pixels (tile * 64).
  putText(player, "homeLocation", "FarmHouse")
  putText(player, "lastSleepLocation", "FarmHouse")
  putGrandText(player, "lastSleepPoint", "X", "9")
  putGrandText(player, "lastSleepPoint", "Y", "9")
  # Theater bookkeeping starts at vanilla's sentinels (never seen / unbuilt).
  putText(player, "lastSeenMovieWeek", "-1")
  putText(player, "theaterBuildDate", "-1")
  putGrandText(player, "Position", "X", "576")
  putGrandText(player, "Position", "Y", "576")

  # Mine progress back to the lobby.
  putText(save.root, "mine_lowestLevelReached", "0")
  putText(player, "deepestMineLevel", "0")

  # World id: every RNG stream hangs off this value.
  save.uniqueIDForThisGame = profile.seed
  putText(save.root, "uniqueIDForThisGame", $profile.seed)
  save.state.uniqueIdForThisGame = profile.seed
  putText(save.root, "gameVersion", "1.6.15")

  # The DOM was edited directly, so toXml's byte-preserving fast path (state
  # == initialState) must not win. Serialize the retained tree explicitly.
  save.dirty = true
  result = save.prolog
  result.add save.root, 0, 0, false
