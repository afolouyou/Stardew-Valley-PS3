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
import ./[collision, crops, fatigue, interaction, items, model, movement, resources, types]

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
  if world.state.farm.objectIndexAt(tx, ty) >= 0:
    # Hoe.DoFunction only tills when the tile has no object; weeds/stones/twigs
    # must be cleared first (Hoe.cs:62-140, GameLocation.objects check).
    result.message = "Something is in the way"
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
  spendStamina(world.state.farmer.stamina, cost)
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
  spendStamina(world.state.farmer.stamina, cost)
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

proc dropItem(world: FarmWorld, drop: ResourceDrop): ItemStack =
  result = initItemStack("Object", drop.itemId, drop.count)
  let data = world.content.objectById(drop.itemId)
  if data.isSome:
    result.applyObjectData(data.get)

proc collectDrops(world: FarmWorld, drops: openArray[ResourceDrop],
                  action: var ActionResult): bool =
  ## Debris pickup folded into the action, like crop harvesting. A full
  ## inventory must not consume the object, so the caller only removes it when
  ## this returns true. Vanilla would leave the items on the ground; the port
  ## has no free-standing debris yet.
  var items: seq[ItemStack]
  for drop in drops:
    items.add world.dropItem(drop)
  if items.len > 0 and not world.state.farmer.inventory.canAddAll(items):
    action.message = "Inventory full"
    return false
  for item in items:
    discard world.state.farmer.inventory.add(item)
    action.items.add item
  true

const
  AxeBaseCost* = 2      ## Axe.cs:68: (float)(2 * power) with power = 1 from
                        ## Farmer.useTool; ForagingLevel reduction is 0 until
                        ## skills are modeled.
  PickaxeBaseCost* = 2  ## Pickaxe.cs:88: 2 * (toolPower + 1), toolPower 0.
                        ## MiningLevel reduction is likewise still 0.

proc useAxe*(world: FarmWorld, tx, ty: int): ActionResult =
  ## Axe.DoFunction -> Object.performToolAction for twigs and weeds
  ## (Axe.cs:58-80, Object.cs:1147-1188).
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  if not world.map.isTileOnMap(tx, ty):
    result.message = "Out of bounds"
    return
  let index = world.state.farm.objectIndexAt(tx, ty)
  if index < 0:
    result.message = "Nothing to chop"
    return
  var obj = world.state.farm.objects[index]
  if not (obj.isWeeds or obj.isTwig):
    result.message = "Nothing to chop"
    return
  # The tool spends stamina on every swing, even if the target survives.
  spendStamina(world.state.farmer.stamina, AxeBaseCost)
  # Object.performToolAction: weeds are cut by any heavy hitter after the
  # minutesUntilReady decrement, and twigs are removed immediately by the axe
  # branch (Object.cs:1151-1188). Both die in a single swing for the spawned
  # health values (0 for weeds/twigs, 1 for stones).
  var drops: seq[ResourceDrop]
  if obj.isTwig:
    drops.add ResourceDrop(itemId: "388", count: 1)   # one Wood
  else:
    drops = cutWeedDrops(world.state.date.season, world.rng)
  if not world.collectDrops(drops, result):
    return
  world.state.farm.objects.delete(index)
  result.kind = actionChopped
  result.message = if obj.isTwig: "Chopped" else: "Cut"

proc usePickaxe*(world: FarmWorld, item: ItemStack,
                 tx, ty: int): ActionResult =
  ## Pickaxe.DoFunction for breakable stones (Pickaxe.cs:84-176).
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  if not world.map.isTileOnMap(tx, ty):
    result.message = "Out of bounds"
    return
  let index = world.state.farm.objectIndexAt(tx, ty)
  if index < 0:
    result.message = "Nothing to break"
    return
  var obj = world.state.farm.objects[index]
  if not (obj.isBreakableStone or obj.isWeeds):
    result.message = "Nothing to break"
    return
  spendStamina(world.state.farmer.stamina, PickaxeBaseCost)
  if obj.isWeeds:
    # Pickaxe is a heavy hitter (Tool.isHeavyHitter, Tool.cs:427-434), so it
    # cuts weeds through the same branch as the axe (Object.cs:1151-1180).
    let drops = cutWeedDrops(world.state.date.season, world.rng)
    if not world.collectDrops(drops, result):
      return
    world.state.farm.objects.delete(index)
    result.kind = actionChopped
    result.message = "Cut"
    return
  if obj.health > 0:
    let damage = max(1, item.upgradeLevel + 1)
    dec obj.health, damage
    if obj.health > 0:
      world.state.farm.objects[index] = obj
      result.kind = actionMined
      result.message = "Cracking"
      return
  let drops = breakStoneDrops(world.state.daysPlayed,
                              world.state.uniqueIdForThisGame, tx, ty)
  if not world.collectDrops(drops, result):
    return
  world.state.farm.objects.delete(index)
  result.kind = actionMined
  result.message = "Stone broken"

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
  # itemType is the XML xsi:type and is authoritative; the suffix/contains
  # checks stay for hand-written fixtures that only set itemId. Pickaxe is
  # tested before Axe because no suffix overlaps, but keeping the explicit
  # order documents that the two branches are mutually exclusive.
  result =
    if item.itemType == "Hoe" or item.itemId.endsWith("Hoe"):
      world.useHoe(tx, ty)
    elif item.itemType == "WateringCan" or item.itemId.contains("WateringCan"):
      world.useWateringCan(item, tx, ty)
    elif item.itemType == "Pickaxe" or item.itemId.endsWith("Pickaxe"):
      world.usePickaxe(item, tx, ty)
    elif item.itemType == "Axe" or item.itemId.endsWith("Axe"):
      world.useAxe(tx, ty)
    elif item.itemType == "MeleeWeapon" or item.itemId.startsWith("(W)"):
      # MeleeWeapon is a combat tool, not a farming tool. The mine host owns
      # the monster hitbox; this dispatch only keeps the item from falling
      # through to the harvest branch.
      ActionResult(kind: actionNone, tileX: tx, tileY: ty, message: "Swing")
    elif world.content.isSeed(item.itemId):
      world.useSeed(item, tx, ty)
    else:
      world.useHarvest(tx, ty)
  if item.stack <= 0:
    world.state.farmer.inventory.slots[slotIndex] = none(ItemStack)
  else:
    world.state.farmer.inventory.slots[slotIndex] = some(item)
