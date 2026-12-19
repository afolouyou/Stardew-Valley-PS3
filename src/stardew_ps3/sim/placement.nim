## Placement and world-object upkeep for the simple objects the Farm can hold:
## sprinklers, torches, fences and gates, plus the machine branch that hands a
## placed big craftable to sim/machines. Chests and furniture keep their own
## host paths (host/session.nim); this module is the presentation-free core
## shared by the sim tool dispatch and the PS3 host.
##
## Vanilla anchors:
##   Object.placementAction        Object.cs:6194-7065
##   Object.GetBaseRadiusForSprinkler / GetSprinklerTiles / DayUpdate
##                                  Object.cs:1701-1721, :1741-1751, :6072-6185
##   Object.performToolAction      Object.cs:1340-1430
##   Torch.placementAction / checkForAction
##                                  Torch.cs:78-130
##   Fence constructor / minutesElapsed / toggleGate
##                                  Fence.cs:100-136, :348-424, :516-532
##
## Leaf module: no render or platform imports. It depends on the sim model and
## the map data, so host tests can exercise placement without a PS3 build.

import std/[options, strutils, tables]
import ../content/[data, map]
import ./[collision, crops, items, machines, model, resources, rng, types]

const
  ## Sprinkler ids are ordinary Data/Objects ids (Object.cs:6176-6185).
  SprinklerId* = "599"          ## (O)599, radius 0
  QualitySprinklerId* = "621"   ## (O)621, radius 1
  IridiumSprinklerId* = "645"   ## (O)645, radius 2
  PressureNozzleId* = "915"     ## (O)915, held object that adds +1
  TorchSmallId* = "93"          ## (O)93
  TorchBigId* = "278"           ## (BC)278
  FenceIds* = ["322", "323", "324", "298"]
  GateId* = "325"
  ## Fence.GetData()?.Health ?? 100, doubled by ResetHealth (Fence.cs:116-136).
  DefaultFenceHealth* = 100.0
  GateClosedPosition* = 0      ## Fence.gateClosedPosition (Fence.cs:22)
  GateOpenedPosition* = 88     ## Fence.gateOpenedPosition (Fence.cs:23)

type
  PlacementOutcome* = object
    ## Result of trying to place a held item.
    handled*: bool     ## the item belongs to a placeable type (even if refused)
    placed*: bool
    message*: string

  PlaceableUse* = object
    ## Result of using a tool / action on a placed object.
    handled*: bool
    removed*: bool
    toggled*: bool
    message*: string
    items*: seq[ItemStack]

proc bareId*(itemId: string): string =
  ## The save and item stacks store either "599", "(O)599" or "(BC)278".
  if itemId.startsWith("(O)"):
    return itemId[3 .. ^1]
  if itemId.startsWith("(BC)"):
    return itemId[4 .. ^1]
  itemId

proc isSprinklerId*(itemId: string): bool =
  let id = bareId(itemId)
  id == SprinklerId or id == QualitySprinklerId or id == IridiumSprinklerId

proc baseSprinklerRadius*(itemId: string): int =
  ## Object.GetBaseRadiusForSprinkler (Object.cs:6176-6185).
  case bareId(itemId)
  of SprinklerId: 0
  of QualitySprinklerId: 1
  of IridiumSprinklerId: 2
  else: -1

proc modifiedSprinklerRadius*(itemId: string, hasNozzle = false): int =
  ## Object.GetModifiedRadiusForSprinkler (Object.cs:6162-6174): a held
  ## pressure nozzle adds one to a real sprinkler.
  let base = baseSprinklerRadius(itemId)
  if base < 0:
    return -1
  if hasNozzle:
    return base + 1
  base

proc sprinklerTiles*(tileX, tileY, radius: int): seq[tuple[x, y: int]] =
  ## Object.GetSprinklerTiles (Object.cs:1701-1721): adjacent tiles at radius
  ## 0, the full square otherwise.
  if radius == 0:
    return @[(tileX, tileY - 1), (tileX + 1, tileY),
             (tileX, tileY + 1), (tileX - 1, tileY)]
  if radius > 0:
    for x in tileX - radius .. tileX + radius:
      for y in tileY - radius .. tileY + radius:
        result.add (x, y)

proc isTorchId*(itemId: string): bool =
  let id = bareId(itemId)
  id == TorchSmallId or id == TorchBigId

proc isFenceId*(itemId: string): bool =
  bareId(itemId) in FenceIds

proc isGateId*(itemId: string): bool =
  bareId(itemId) == GateId

proc placeableKindForId*(itemId: string): PlaceableKind =
  ## Classifies a placed object id. Machines and chests are handled by their
  ## own registries before this is consulted.
  if isSprinklerId(itemId):
    pkSprinkler
  elif isTorchId(itemId):
    pkTorch
  elif isGateId(itemId):
    pkGate
  elif isFenceId(itemId):
    pkFence
  else:
    pkLitter

proc fenceMaxHealthFor*(adjustment: float): float =
  ## Fence.ResetHealth (Fence.cs:116-136) with the Data/Fences default:
  ## (Health + adjustment) * 2. Gates ignore the random adjustment.
  (DefaultFenceHealth + adjustment) * 2.0

# --- occupied tiles ---------------------------------------------------------

proc occupiesTile*(world: FarmWorld, x, y: int): bool =
  ## Any object, machine, chest or FarmHouse furniture on the tile. Unlike
  ## FarmState.objectIndexAt this does not skip open gates, because placement
  ## must not stack a second object on top of one.
  for obj in world.state.farm.objects:
    if obj.tileX == x and obj.tileY == y:
      return true
  if world.state.machineIndexAt(x, y) >= 0:
    return true
  if isChestTileBlocked(world.state.chests, world.map.name, x, y):
    return true
  if world.map.name == "FarmHouse" and
     isFurnitureTileBlocked(world.state.furniture, x, y):
    return true
  false

proc canPlaceSimple*(world: FarmWorld, x, y: int): bool =
  ## GameLocation.CanItemBePlacedHere for an ordinary object
  ## (GameLocation.cs:7311-7342) plus the other object dictionaries the port
  ## keeps outside FarmState.objects.
  if world.occupiesTile(x, y):
    return false
  resources.canPlaceHere(world.state.farm, world.map, world.state.buildings,
                         x, y)

proc gateIndexAt*(farm: FarmState, x, y: int): int =
  ## Gate lookup that ignores the open-gate skip of objectIndexAt.
  for i, obj in farm.objects:
    if obj.tileX == x and obj.tileY == y and obj.kind == pkGate:
      return i
  -1

proc placeableAt*(farm: FarmState, x, y: int): int =
  ## Any typed placeable (sprinkler/torch/fence/gate) on the tile, including
  ## an open gate.
  for i, obj in farm.objects:
    if obj.tileX == x and obj.tileY == y and obj.kind != pkLitter:
      return i
  -1

# --- placement --------------------------------------------------------------

proc objectName(world: FarmWorld, item: ItemStack): string =
  if item.name.len > 0:
    return item.name
  let data = world.content.objectById(bareId(item.itemId))
  if data.isSome:
    return data.get.name
  case placeableKindForId(item.itemId)
  of pkSprinkler: "Sprinkler"
  of pkTorch: "Torch"
  of pkFence: "Fence"
  of pkGate: "Gate"
  else: ""

proc objectCategory(world: FarmWorld, item: ItemStack): int =
  if item.category != 0:
    return item.category
  let data = world.content.objectById(bareId(item.itemId))
  if data.isSome:
    return data.get.category
  0

proc placeAt*(world: FarmWorld, item: var ItemStack,
              x, y: int): PlacementOutcome =
  ## Object.placementAction subset for the Farm's simple objects and machines.
  ## The caller owns the inventory slot and consumes `item.stack` when the
  ## outcome says placed.
  result = PlacementOutcome(handled: false)
  if not world.map.isTileOnMap(x, y):
    return
  let id = bareId(item.itemId)
  let machineKind = machineKindForBigCraftable(id)
  if machineKind.isSome:
    result.handled = true
    if not world.canPlaceSimple(x, y):
      result.message = "Can't place that here"
      return
    world.state.machines.add initMachine(machineKind.get, x, y)
    dec item.stack
    result.placed = true
    result.message = "Placed " & machineKind.get.machineName
    return
  let kind = placeableKindForId(id)
  if kind == pkLitter:
    return
  result.handled = true
  if not world.canPlaceSimple(x, y):
    result.message = "Can't place that here"
    return
  if kind == pkSprinkler and
     world.map.effectiveTileProperty("Back", x, y, "NoSprinklers") == "T":
    # Object.placementAction (Object.cs:6203-6207).
    result.message = "Sprinklers can't be placed here"
    return
  var obj = MapObjectState(
    tileX: x,
    tileY: y,
    itemId: id,
    spriteIndex:
      if item.spriteIndex >= 0: $item.spriteIndex
      else: id,
    name: world.objectName(item),
    category: world.objectCategory(item),
    price: item.price,
    kind: kind,
    bigCraftable: id == TorchBigId,
    flipped: false,
    isOn: kind == pkTorch and id != TorchBigId)
  case kind
  of pkFence:
    let adjustment = float(world.rng.nextInt(-100, 101)) / 100.0
    obj.fenceHealth = fenceMaxHealthFor(adjustment)
    obj.fenceMaxHealth = obj.fenceHealth
  of pkGate:
    obj.fenceHealth = fenceMaxHealthFor(0.0)
    obj.fenceMaxHealth = obj.fenceHealth
    obj.gateOpen = false
  of pkTorch:
    if obj.bigCraftable:
      obj.isOn = false
  else:
    discard
  world.state.farm.objects.add obj
  dec item.stack
  result.placed = true
  result.message = "Placed"
  if kind == pkTorch:
    result.message = if obj.isOn: "Lit torch" else: "Placed torch"

# --- tool / action use ------------------------------------------------------

proc giveItem(world: FarmWorld, item: ItemStack,
              use: var PlaceableUse): bool =
  if not world.state.farmer.inventory.canAddAll([item]):
    use.message = "Inventory full"
    return false
  discard world.state.farmer.inventory.add(item)
  use.items.add item
  true

proc dropFor(world: FarmWorld, obj: MapObjectState): ItemStack =
  ## The item a removed object returns: fences drop themselves, a gate drops
  ## (O)325, torches drop themselves and sprinklers drop the sprinkler.
  if obj.bigCraftable:
    result = initItemStack("BigCraftable", obj.itemId, 1)
    if world.content.bigCraftables.hasKey(obj.itemId):
      result.applyBigCraftableData(world.content.bigCraftables[obj.itemId])
    elif obj.name.len > 0:
      result.name = obj.name
    return
  result = initItemStack("Object", obj.itemId, 1)
  let data = world.content.objectById(obj.itemId)
  if data.isSome:
    result.applyObjectData(data.get)
  elif obj.name.len > 0:
    result.name = obj.name

proc removeWithTool*(world: FarmWorld, x, y: int, allowAxe, allowPickaxe: bool,
                     toolLevel = 0): PlaceableUse =
  ## Object.performToolAction / Fence.performToolAction for the typed
  ## placeables. `handled` is false when the tile has no placeable so the tool
  ## can fall through to litter and terrain features.
  result = PlaceableUse(handled: false)
  let index = world.state.farm.placeableAt(x, y)
  if index < 0:
    return
  result.handled = true
  let obj = world.state.farm.objects[index]
  var canRemove = false
  case obj.kind
  of pkGate: canRemove = allowAxe or allowPickaxe
  of pkFence: canRemove = allowAxe or allowPickaxe
  of pkTorch: canRemove = allowAxe or allowPickaxe
  of pkSprinkler: canRemove = allowPickaxe
  of pkLitter: discard
  if not canRemove:
    result.message = "Can't remove that with this tool"
    return
  # A fence only drops itself when it is at full health (Fence.cs:486-489);
  # damaged fences crumble without an item.
  var drops = obj.kind != pkFence or
              (obj.fenceMaxHealth - obj.fenceHealth) < 0.5
  if drops:
    let item = world.dropFor(obj)
    if not world.giveItem(item, result):
      return
  world.state.farm.objects.delete(index)
  result.removed = true
  result.message = "Removed"

proc toggleGateAt*(world: FarmWorld, x, y: int): PlaceableUse =
  ## Fence.checkForAction's gate branch (Fence.cs:348-380): a gate toggles
  ## between closed (0) and open (88). The draw-sum/counterpart logic only
  ## changes the sprite and is skipped with the renderer.
  result = PlaceableUse(handled: false)
  let index = world.state.farm.gateIndexAt(x, y)
  if index < 0:
    return
  result.handled = true
  var gate = world.state.farm.objects[index]
  if gate.fenceHealth <= 1.0:
    result.message = "The gate is broken"
    return
  gate.gateOpen = not gate.gateOpen
  world.state.farm.objects[index] = gate
  result.toggled = true
  result.message = if gate.gateOpen: "Opened gate" else: "Closed gate"

proc toggleTorchAt*(world: FarmWorld, x, y: int): PlaceableUse =
  ## Torch.checkForAction (Torch.cs:78-116): big craftable torches switch on
  ## and off; small torches are always lit.
  result = PlaceableUse(handled: false)
  let index = world.state.farm.placeableAt(x, y)
  if index < 0:
    return
  var torch = world.state.farm.objects[index]
  if torch.kind != pkTorch:
    return
  result.handled = true
  if not torch.bigCraftable:
    result.message = "The torch is lit"
    return
  torch.isOn = not torch.isOn
  world.state.farm.objects[index] = torch
  result.toggled = true
  result.message = if torch.isOn: "Lit torch" else: "Put out torch"

# --- day / minute upkeep ----------------------------------------------------

proc waterTile(farm: var FarmState, map: GameMap, x, y: int) =
  ## Object.ApplySprinkler (Object.cs:1634-1642): only an existing HoeDirt
  ## that is not invisible gets watered, and a NoSprinklers tile is skipped.
  if map.effectiveTileProperty("Back", x, y, "NoSprinklers") == "T":
    return
  let index = farm.dirtIndexAt(x, y)
  if index < 0:
    return
  if farm.terrain[index].state != DirtInvisible:
    farm.terrain[index].state = DirtWatered

proc sprinklerDayUpdate*(farm: var FarmState, map: GameMap,
                         isRaining: bool) =
  ## Object.DayUpdate's sprinkler branch (Object.cs:1741-1751): an outdoor
  ## sprinkler does not water while it is raining, because the rain pass
  ## already waters every HoeDirt.
  for obj in farm.objects:
    if obj.kind != pkSprinkler:
      continue
    let radius = modifiedSprinklerRadius(obj.itemId)
    if radius < 0:
      continue
    if isRaining:
      continue
    for tile in sprinklerTiles(obj.tileX, obj.tileY, radius):
      farm.waterTile(map, tile.x, tile.y)

proc fenceMinutesElapsed*(farm: var FarmState, minutes: int,
                          goldenClock: bool, timeOfDay: int): int =
  ## Fence.minutesElapsed (Fence.cs:516-532): every ten-minute step costs
  ## minutes/1440 health. A fence at -1 or below disappears only between
  ## 6:10am and 6:00pm; before/after that the damage waits. The Gold Clock
  ## stops the decay. Returns how many fences were removed.
  if goldenClock:
    return 0
  let damage = float(minutes) / 1440.0
  var index = 0
  while index < farm.objects.len:
    if farm.objects[index].kind in {pkFence, pkGate}:
      var obj = farm.objects[index]
      obj.fenceHealth -= damage
      if obj.fenceHealth <= -1.0 and
         (timeOfDay <= 610 or timeOfDay > 1800):
        farm.objects.delete(index)
        inc result
        continue
      farm.objects[index] = obj
    inc index

proc hasGoldenClock*(buildings: seq[BuildingState]): bool =
  for building in buildings:
    if building.buildingType == "Gold Clock":
      return true
  false
