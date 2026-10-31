## Farm-domain save helpers extracted from save_xml.nim (Wave 0.5 Lane S6).
## Pure crop/dirt node construction and the Farm location lookup live here.
## Procs that mutate SaveDocument private state (loadFarm, syncCrop,
## ensureTerrainNodes, loadBuildings, loadFurniture) stay in the facade so they
## can reach farmNode/terrainNode/dirtNodes/cropNodes without dependency
## inversion. This split reduces the facade by ~120 lines while preserving the
## byte-for-byte round-trip invariant.

import std/[options, strutils, xmltree]
import ./save_dom
import ./sim/[crops, model]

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
