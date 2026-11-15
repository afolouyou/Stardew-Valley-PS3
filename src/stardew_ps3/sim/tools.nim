## Tool actions extracted verbatim from sim/world.nim (Wave 0.5 Lane C).
## Covers hoe, watering can, seed planting, harvest, and the selected-item
## dispatch. Zero behavior change; known deviations pinned by
## tests/test_characterization.nim (hardcoded stamina 2, refill-on-full,
## whole-stack shipping) are carried over untouched.
##
## Leaf module: imports ./types for FarmWorld/ActionResult/ActionKind and
## ./collision for map passability helpers; ./crops,./items,../content/data for
## domain operations. NEVER redefines shared types. Keep presentation-free.

import std/[options, strutils]
import ../content/[data, map]
import ./[collision, crops, interaction, items, model, movement, types]

## Vanilla stamina formulas. toolPower is pinned to 0 until charge/AoE lands
## (Wave 1 follow-up); FarmingLevel scales cost down at 0.1 per level.
const HoeBaseCost* = 2          ## (float)(2 * power), power=0 -> 2 (Hoe.cs:58)
const WaterCanBaseCost* = 2     ## (float)(2 * (power + 1)), power=0 -> 2 (WateringCan.cs:169)
const SkillDiscountPerLevel* = 0.1  ## who.FarmingLevel * 0.1 subtracted from raw cost

proc hoeStaminaCost(farmingLevel: int): int =
  ## Hoe.DoFunction: who.Stamina -= (float)(2 * power) - (float)who.FarmingLevel
  ## * 0.1f with power = who.toolPower.Value == 0 today (Hoe.cs:58, :60).
  ## Floor toward zero like C#'s float->int truncation on subtraction.
  let raw = float(HoeBaseCost) - float(farmingLevel) * SkillDiscountPerLevel
  if raw <= 0.0: 0 else: int(raw)

proc waterCanStaminaCost(farmingLevel: int): int =
  ## WateringCan.DoFunction: who.Stamina -= (float)(2 * (power + 1)) -
  ## (float)who.FarmingLevel * 0.1f with power == 0 today
  ## (WateringCan.cs:169). Same floor-toward-zero conversion.
  let raw = float(WaterCanBaseCost) - float(farmingLevel) * SkillDiscountPerLevel
  if raw <= 0.0: 0 else: int(raw)

proc useHoe*(world: FarmWorld, tx, ty: int): ActionResult =
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  if not world.map.isTileOnMap(tx, ty):
    result.message = "Out of bounds"
    return
  if world.state.farm.dirtIndexAt(tx, ty) >= 0:
    result.message = "Already tilled"
    return
  if world.map.hasTileProperty("Back", tx, ty, "Water"):
    result.message = "Can't till water"
    return
  if world.map.hasTileProperty("Buildings", tx, ty, "Action") or
     not world.isTilePassable(tx, ty):
    result.message = "Can't till here"
    return
  if not world.map.hasTileProperty("Back", tx, ty, "Diggable"):
    result.message = "Can't till here"
    return
  discard world.state.farm.ensureDirt(tx, ty)
  let cost = hoeStaminaCost(world.state.farmer.farmingLevel)
  world.state.farmer.stamina = max(0, world.state.farmer.stamina - cost)
  result.kind = actionHoed
  result.message = "Tilled"

proc useWateringCan*(world: FarmWorld, item: var ItemStack,
                    tx, ty: int): ActionResult =
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  if not world.map.isTileOnMap(tx, ty):
    result.message = "Out of bounds"
    return
  if world.map.hasTileProperty("Back", tx, ty, "Water"):
    item.waterLeft = item.wateringCanMax
    result.kind = actionRefilled
    result.message = "Refilled"
    return
  if item.waterLeft <= 0 and not item.isBottomless:
    result.message = "Watering can is empty"
    return
  let index = world.state.farm.dirtIndexAt(tx, ty)
  if index < 0:
    result.message = "Nothing to water"
    return
  world.state.farm.terrain[index].state = DirtWatered
  if not item.isBottomless:
    dec item.waterLeft
  let cost = waterCanStaminaCost(world.state.farmer.farmingLevel)
  world.state.farmer.stamina = max(0, world.state.farmer.stamina - cost)
  result.kind = actionWatered
  result.message = "Watered"

proc useSeed*(world: FarmWorld, item: var ItemStack, tx, ty: int): ActionResult =
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  let cropData = world.content.cropForSeed(item.itemId)
  if cropData.isNone:
    result.message = "Not a seed"
    return
  let index = world.state.farm.dirtIndexAt(tx, ty)
  if index < 0:
    result.message = "Seeds need tilled soil"
    return
  if world.state.farm.terrain[index].state == DirtInvisible:
    result.message = "Seeds need tilled soil"
    return
  if world.state.farm.terrain[index].crop.isSome:
    result.message = "Already planted"
    return
  if not world.state.farm.terrain[index].plantCrop(
      cropData.get, item.itemId, tx, ty, world.state.date.day, world.rng):
    result.message = "Can't plant here"
    return
  dec item.stack
  result.kind = actionPlanted
  result.message = "Planted"

proc useHarvest*(world: FarmWorld, tx, ty: int): ActionResult =
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  let index = world.state.farm.dirtIndexAt(tx, ty)
  if index < 0:
    result.message = "Nothing to harvest"
    return
  var dirt = world.state.farm.terrain[index]
  if dirt.crop.isNone or not dirt.crop.get.canHarvest:
    result.message = "Nothing to harvest"
    return
  let harvested = dirt.harvestCrop(world.content,
                                   world.state.farmer.farmingLevel,
                                   world.state.daysPlayed,
                                   world.state.uniqueIdForThisGame)
  if harvested.items.len == 0:
    result.message = "Nothing to harvest"
    return
  # The harvest is applied to a copy first, because a full inventory must not
  # destroy the crop. This also keeps the RNG draw order identical to vanilla:
  # the attempt still happens, but the crop state is committed only on success.
  if not world.state.farmer.inventory.canAddAll(harvested.items):
    result.message = "Inventory full"
    return
  world.state.farm.terrain[index] = dirt
  for item in harvested.items:
    discard world.state.farmer.inventory.add(item)
    result.items.add item
  result.kind = actionHarvested
  result.message = "Harvested"

proc useSelectedItem*(world: FarmWorld, tx, ty: int): ActionResult =
  ## Uses the selected inventory item on a tile. This is the action-button path;
  ## walked-over crop harvesting and charged tools are added with the input map.
  let slotIndex = world.selectedSlot
  if slotIndex < 0 or slotIndex >= world.state.farmer.inventory.slots.len:
    return world.useHarvest(tx, ty)
  if world.state.farmer.inventory.slots[slotIndex].isNone:
    return world.useHarvest(tx, ty)

  var item = world.state.farmer.inventory.slots[slotIndex].get
  if world.shippingBinAt(tx, ty):
    if item.itemType == "Object" and item.stack > 0:
      world.state.shippingBin.add item
      world.state.farmer.inventory.slots[slotIndex] = none(ItemStack)
      return ActionResult(kind: actionShipped, tileX: tx, tileY: ty,
                          message: "Shipped " & item.name)
    return ActionResult(kind: actionBlocked, tileX: tx, tileY: ty,
                        message: "Only items can be shipped")
  result =
    if item.itemType == "Hoe" or item.itemId.endsWith("Hoe"):
      world.useHoe(tx, ty)
    elif item.itemType == "WateringCan" or item.itemId.contains("WateringCan"):
      world.useWateringCan(item, tx, ty)
    elif world.content.isSeed(item.itemId):
      world.useSeed(item, tx, ty)
    else:
      world.useHarvest(tx, ty)
  if item.stack <= 0:
    world.state.farmer.inventory.slots[slotIndex] = none(ItemStack)
  else:
    world.state.farmer.inventory.slots[slotIndex] = some(item)
