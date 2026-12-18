## Carpenter construction rules, pure simulation.
##
## No renderer, no input, no XML: the host owns the menu, the pad and the save
## DOM. This module owns the transaction (money + materials), the placement
## validation and the construction countdown, so the same rules run on the PS3
## and in host tests.
##
## Vanilla anchors:
##   CarpenterMenu.cs:258-289   blueprint filtering (Builder, BuildCondition,
##                              upgrade prerequisite, location validity)
##   CarpenterMenu.cs:1298-1325 CanBuildCurrentBlueprint
##   CarpenterMenu.cs:1555-1590 ConsumeResources / enough-resources gate
##   GameLocation.cs:16658-16720 buildStructure footprint + farmer + door
##   GameLocation.cs:17119-17155 isBuildable tile-property rules
##   Building.cs:1580-1600      dayUpdate construction countdown
##   FarmAnimal.cs:1227-1237    CanLiveIn (ValidOccupantTypes + indoors)
##   AnimalHouse.cs:45-56       animalLimit / isFull

import std/[options, strutils, tables]

import ../content/[building_data, map]
import ./[animals, collision, items, model]

type
  BuildCheck* = object
    ok*: bool
    reason*: string
    missingMaterials*: seq[string]  ## "id x amount" lines, display-ready
    cost*: int

  PlacementCheck* = object
    ok*: bool
    reason*: string

  CarpentryAction* = enum
    ## CarpenterMenu.CarpentryAction (CarpenterMenu.cs:20-35).
    caBuild
    caUpgrade
    caMove
    caDemolish

  CarpenterMode* = enum
    cmList        ## browsing the blueprint list
    cmPlace       ## ghost placement on the farm
    cmConfirm     ## the OK row is focused

const
  ## The farm's standard map is 80x65 tiles; the placement cursor simply
  ## clamps to the loaded map, so this is only the initial tile.
  DefaultPlaceTileX* = 40
  DefaultPlaceTileY* = 20

# --- materials --------------------------------------------------------------

proc countById*(inventory: Inventory, qualifiedId: string): int =
  ## Inventory.ContainsId: every quality/stack of the item counts.
  for slot in inventory.slots:
    if slot.isSome and slot.get.qualifiedId == qualifiedId:
      result += slot.get.stack

proc reduceById*(inventory: var Inventory, qualifiedId: string,
                 amount: int): int =
  ## Inventory.ReduceId: removes `amount` across stacks and returns what could
  ## not be removed. Slots keep their order; empty stacks become nil slots.
  var left = amount
  for slot in inventory.slots.mitems:
    if left <= 0:
      break
    if slot.isSome and slot.get.qualifiedId == qualifiedId:
      let take = min(left, slot.get.stack)
      var stack = slot.get
      stack.stack -= take
      left -= take
      if stack.stack <= 0:
        slot = none(ItemStack)
      else:
        slot = some(stack)
  left

proc materialLines*(data: BuildingData): seq[string] =
  for material in data.buildMaterials:
    result.add material.itemId & " x" & $material.amount

# --- the transaction --------------------------------------------------------

proc canAfford*(save: GameSave, data: BuildingData): BuildCheck =
  ## DoesFarmerHaveEnoughResourcesToBuild (CarpenterMenu.cs:1571-1587) plus
  ## the money gate (:1319). A negative BuildCost is never buildable.
  result.cost = data.buildCost
  if data.buildCost < 0:
    result.reason = "This blueprint has no price"
    return
  for material in data.buildMaterials:
    let have = countById(save.farmer.inventory, material.itemId)
    if have < material.amount:
      result.missingMaterials.add material.itemId & " x" & $(material.amount - have)
  if save.farmer.money < int64(data.buildCost):
    result.missingMaterials.add $data.buildCost & "g"
  result.ok = result.missingMaterials.len == 0
  if not result.ok:
    result.reason = "Missing: " & result.missingMaterials.join(", ")

proc consumeForBuild*(save: var GameSave, data: BuildingData): bool =
  ## ConsumeResources (CarpenterMenu.cs:1560-1569): only applies when the
  ## whole transaction is affordable, so a failed build never eats materials.
  if not save.canAfford(data).ok:
    return false
  for material in data.buildMaterials:
    discard reduceById(save.farmer.inventory, material.itemId, material.amount)
  save.farmer.money -= int64(data.buildCost)
  true

# --- blueprints -------------------------------------------------------------

proc hasBuildingType*(save: GameSave, buildingType: string): bool =
  for building in save.buildings:
    if building.buildingType == buildingType:
      return true

proc blueprintsFor*(buildings: Table[string, BuildingData],
                    save: GameSave, builder = "Robin"): seq[string] =
  ## CarpenterMenu ctor filter (CarpenterMenu.cs:272): the builder must own the
  ## row, BuildCondition must hold (only unconditional rows are accepted here;
  ## the generic GameStateQuery resolver is not ported), an upgrade needs its
  ## source building, and Cabin is Farm-only (which is where this menu runs).
  ## Table iteration order is insertion order, matching the data file order.
  for id, data in buildings:
    if data.builder.len > 0 and data.builder != builder:
      continue
    if data.buildCondition.len > 0 and
       data.buildCondition.strip.toUpperAscii notin ["TRUE", "1"]:
      continue
    if data.buildingToUpgrade.len > 0 and
       not save.hasBuildingType(data.buildingToUpgrade):
      continue
    result.add id

# --- placement --------------------------------------------------------------

proc terrainBuildable*(map: GameMap, tileX, tileY: int,
                       onlyNeedsToBePassable = false): bool =
  ## GameLocation.isBuildable (GameLocation.cs:17119-17155), restricted to the
  ## map properties the port models. Terrain features and objects are handled
  ## by the caller through buildings and the farmer box.
  if not map.isTileOnMap(tileX, tileY):
    return false
  if onlyNeedsToBePassable:
    return map.isTilePassable(tileX, tileY)
  let buildable = map.tileProperty("Back", tileX, tileY, "Buildable").toLowerAscii
  if buildable == "f" or buildable == "false":
    return false
  if buildable == "t" or buildable == "true":
    return true
  if map.hasTileProperty("Back", tileX, tileY, "Diggable"):
    return true
  false

proc buildingAt*(buildings: seq[BuildingState], tileX, tileY: int): int =
  ## Index of the building whose footprint contains the tile, or -1.
  for i, building in buildings:
    if buildingOccupies(@[building], tileX, tileY):
      return i
  -1

proc canPlace*(map: GameMap, buildings: seq[BuildingState],
               farmerBox: Rect, data: BuildingData,
               tileX, tileY: int, ignoreBuilding = -1,
               blocked: proc(tileX, tileY: int): bool = nil): PlacementCheck =
  ## The footprint half of GameLocation.buildStructure
  ## (GameLocation.cs:16854-16910): every footprint tile must be buildable
  ## and free of another building and of the farmer, and the door tile must
  ## be passable (vanilla also accepts a path there; the port has no path
  ## terrain model, so a passable tile is the conservative stand-in).
  if data.sizeX <= 0 or data.sizeY <= 0:
    result.reason = "Blueprint has no footprint"
    return
  for dy in 0 ..< data.sizeY:
    for dx in 0 ..< data.sizeX:
      let tx = tileX + dx
      let ty = tileY + dy
      if not map.terrainBuildable(tx, ty):
        result.reason = "Terrain is not buildable at " & $tx & "," & $ty
        return
      let occupied = buildingAt(buildings, tx, ty)
      if occupied >= 0 and occupied != ignoreBuilding:
        result.reason = "Another building is in the way"
        return
      if blocked != nil and blocked(tx, ty):
        result.reason = "Something is in the way at " & $tx & "," & $ty
        return
      let box = rect(tx * TileSize, ty * TileSize, TileSize, TileSize)
      if farmerBox.x < box.right and box.x < farmerBox.right and
         farmerBox.y < box.bottom and box.y < farmerBox.bottom:
        result.reason = "You are standing in the way"
        return
  if data.humanDoorX >= 0:
    let doorX = tileX + data.humanDoorX
    let doorY = tileY + data.humanDoorY + 1
    if not map.terrainBuildable(doorX, doorY, onlyNeedsToBePassable = true):
      result.reason = "The door needs a clear tile"
      return
  result.ok = true

proc newBuilding*(data: BuildingData, tileX, tileY: int,
                  id: string): BuildingState =
  ## Building.CreateInstanceFromId + the fields buildStructure sets
  ## (Building.cs:58-164, GameLocation.cs:16911-16920).
  BuildingState(
    id: id,
    buildingType: data.id,
    tileX: tileX, tileY: tileY,
    tilesWide: max(1, data.sizeX), tilesHigh: max(1, data.sizeY),
    humanDoorX: (if data.humanDoorX >= 0: tileX + data.humanDoorX else: -1),
    humanDoorY: (if data.humanDoorY >= 0: tileY + data.humanDoorY else: -1),
    animalDoorX: (if data.animalDoorX >= 0: tileX + data.animalDoorX else: -1),
    animalDoorY: (if data.animalDoorY >= 0: tileY + data.animalDoorY else: -1),
    maxOccupants: data.maxOccupants,
    hayCapacity: data.hayCapacity,
    daysOfConstructionLeft:
      (if data.magicalConstruction: 0 else: max(0, data.buildDays)),
    magical: data.magicalConstruction,
    indoorsName: data.indoorMap)

proc placeBuilding*(save: var GameSave, map: GameMap, farmerBox: Rect,
                    data: BuildingData, tileX, tileY: int,
                    id: string,
                    blocked: proc(tileX, tileY: int): bool = nil): PlacementCheck =
  ## The full build: validate, consume, add. Callers that only preview use
  ## canPlace/canAfford separately.
  result = canPlace(map, save.buildings, farmerBox, data, tileX, tileY,
                    blocked = blocked)
  if not result.ok:
    return
  let afford = canAfford(save, data)
  if not afford.ok:
    result.ok = false
    result.reason = afford.reason
    return
  if not consumeForBuild(save, data):
    result.reason = "Missing materials"
    return
  save.buildings.add newBuilding(data, tileX, tileY, id)
  result.ok = true

proc moveBuilding*(save: var GameSave, map: GameMap, farmerBox: Rect,
                   index: int, tileX, tileY: int,
                   blocked: proc(tileX, tileY: int): bool = nil): PlacementCheck =
  ## CarpenterMenu Move: the same footprint check, ignoring the building's own
  ## old footprint. Moving is free in the vanilla MVP (:1087-1100).
  if index < 0 or index >= save.buildings.len:
    result.reason = "No building selected"
    return
  let building = save.buildings[index]
  let data = BuildingData(id: building.buildingType,
                          sizeX: building.tilesWide, sizeY: building.tilesHigh,
                          humanDoorX: building.humanDoorX - building.tileX,
                          humanDoorY: building.humanDoorY - building.tileY)
  result = canPlace(map, save.buildings, farmerBox, data, tileX, tileY,
                    ignoreBuilding = index, blocked = blocked)
  if result.ok:
    save.buildings[index].tileX = tileX
    save.buildings[index].tileY = tileY
    if building.humanDoorX >= 0:
      save.buildings[index].humanDoorX = tileX + data.humanDoorX
      save.buildings[index].humanDoorY = tileY + data.humanDoorY

proc demolishBuilding*(save: var GameSave, index: int): bool =
  ## CarpenterMenu Demolish (:960-1010): removes the building, spreading its
  ## animals is the host's job (Utility.spreadAnimalsAround).
  if index < 0 or index >= save.buildings.len:
    return false
  save.buildings.delete(index)
  true

proc upgradeBuilding*(save: var GameSave, index: int,
                      data: BuildingData): bool =
  ## CarpenterMenu Upgrade (:1030-1055): pay, set upgradeName and
  ## daysUntilUpgrade; the type changes when the countdown finishes.
  if index < 0 or index >= save.buildings.len:
    return false
  if data.buildingToUpgrade.len > 0 and
     save.buildings[index].buildingType != data.buildingToUpgrade:
    return false
  if not consumeForBuild(save, data):
    return false
  save.buildings[index].upgradeName = data.id
  save.buildings[index].daysUntilUpgrade = max(data.buildDays, 1)
  true

# --- construction countdown -------------------------------------------------

proc advanceConstruction*(save: var GameSave, isFestivalDay: bool,
                          isGreenRain: bool, year: int,
                          blueprints: Table[string, BuildingData] =
                            default(Table[string, BuildingData])): seq[string] =
  ## Building.dayUpdate (Building.cs:1580-1598). A festival or a year-one
  ## green rain skips the night. A finished construction/upgrade fills in the
  ## capacity and interior of its Data/Buildings row when the caller has it.
  for building in save.buildings.mitems:
    if building.daysOfConstructionLeft > 0 and not isFestivalDay and
       (not isGreenRain or year > 1):
      if building.daysOfConstructionLeft == 1:
        building.daysOfConstructionLeft = 0
        result.add building.buildingType & " finished"
      else:
        dec building.daysOfConstructionLeft
      continue
    if building.daysUntilUpgrade > 0 and not isFestivalDay and
       (not isGreenRain or year > 1):
      if building.daysUntilUpgrade == 1:
        building.daysUntilUpgrade = 0
        if building.upgradeName.len > 0:
          let upgraded = building.upgradeName
          building.buildingType = upgraded
          if blueprints.hasKey(upgraded):
            let data = blueprints[upgraded]
            building.maxOccupants = data.maxOccupants
            building.hayCapacity = data.hayCapacity
            if data.indoorMap.len > 0:
              building.indoorsName = data.indoorMap
          result.add upgraded & " upgrade finished"
        building.upgradeName = ""
      else:
        dec building.daysUntilUpgrade
    building.currentOccupants = building.animals.len

# --- doors, interiors, hay ---------------------------------------------------

proc humanDoorTile*(building: BuildingState): tuple[x, y: int] =
  (building.humanDoorX, building.humanDoorY)

proc interiorWarp*(building: BuildingState):
    tuple[targetName: string, x, y: int] =
  ## Building.UpdateHumanDoor / the warp target: the interior's first warp,
  ## one tile above it (Building.cs:1799-1816).
  (building.warpTargetName, building.warpTargetX, building.warpTargetY)

proc validOccupantTypes*(data: BuildingData): seq[string] =
  data.validOccupantTypes

proc canHouseAnimal*(buildingData: BuildingData,
                     animalHouse: string): bool =
  ## FarmAnimal.CanLiveIn (FarmAnimal.cs:1227-1237): the building's
  ## ValidOccupantTypes contains the animal's House, and it is not under
  ## construction.
  buildingData.validOccupantTypes.contains(animalHouse)

proc totalHayCapacity*(save: GameSave): int =
  ## Every Silo's HayCapacity adds up (Building.cs hayCapacity field).
  for building in save.buildings:
    result += building.hayCapacity
