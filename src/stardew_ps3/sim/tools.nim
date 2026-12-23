## Tool actions extracted verbatim from sim/world.nim (Wave 0.5 Lane C).
## Covers hoe, watering can, seed planting, harvest, and the selected-item
## dispatch. Zero behavior change; known deviations pinned by
## tests/test_characterization.nim (hardcoded stamina 2, refill-on-full,
## whole-stack shipping) are carried over untouched.
##
## Leaf module: imports ./types for FarmWorld/ActionResult/ActionKind and
## ./collision for map passability helpers; ./crops,./items,../content/data for
## domain operations. NEVER redefines shared types. Keep presentation-free.

import std/[options, sets, strutils]
import ../content/[data, map]
import ./[collision, crops, fatigue, forage, interaction, items, model, movement,
          placement, professions, resources, rng, skills, terrain_features,
          types]

proc facingOf(world: FarmWorld): Direction =
  ## Farmer.facing (0 up, 1 right, 2 down, 3 left) as the collision enum.
  case world.state.farmer.facing
  of 0: Up
  of 1: Right
  of 2: Down
  else: Left

proc tilesAffected*(tileX, tileY, power: int,
                    facing: Direction): seq[tuple[x, y: int]] =
  ## Tool.tilesAffected (Tool.cs:913-1074): the charged-tool area of effect.
  ## `power` is Farmer.toolPower (0 for an uncharged swing), so the method
  ## starts by incrementing it. The list order matters because vanilla acts on
  ## the tiles in it; the origin tile is always first.
  let p = power + 1
  result.add (tileX, tileY)
  var center = (x: tileX, y: tileY)
  template add(offsetX, offsetY: int) =
    result.add (tileX + offsetX, tileY + offsetY)
  case facing
  of Up:
    if p >= 6:
      center = (tileX, tileY - 2)
    else:
      if p >= 2:
        add(0, -1); add(0, -2)
      if p >= 3:
        add(0, -3); add(0, -4)
      if p >= 4:
        result.setLen(result.len - 2)
        add(1, -2); add(1, -1); add(1, 0)
        add(-1, -2); add(-1, -1); add(-1, 0)
      if p >= 5:
        let before = result.len
        for i in countdown(before - 1, 0):
          let tile = result[i]
          result.add (tile.x, tile.y - 3)
  of Right:
    if p >= 6:
      center = (tileX + 2, tileY)
    else:
      if p >= 2:
        add(1, 0); add(2, 0)
      if p >= 3:
        add(3, 0); add(4, 0)
      if p >= 4:
        result.setLen(result.len - 2)
        add(0, -1); add(1, -1); add(2, -1)
        add(0, 1); add(1, 1); add(2, 1)
      if p >= 5:
        let before = result.len
        for i in countdown(before - 1, 0):
          let tile = result[i]
          result.add (tile.x + 3, tile.y)
  of Down:
    if p >= 6:
      center = (tileX, tileY + 2)
    else:
      if p >= 2:
        add(0, 1); add(0, 2)
      if p >= 3:
        add(0, 3); add(0, 4)
      if p >= 4:
        result.setLen(result.len - 2)
        add(1, 2); add(1, 1); add(1, 0)
        add(-1, 2); add(-1, 1); add(-1, 0)
      if p >= 5:
        let before = result.len
        for i in countdown(before - 1, 0):
          let tile = result[i]
          result.add (tile.x, tile.y + 3)
  of Left:
    if p >= 6:
      center = (tileX - 2, tileY)
    else:
      if p >= 2:
        add(-1, 0); add(-2, 0)
      if p >= 3:
        add(-3, 0); add(-4, 0)
      if p >= 4:
        result.setLen(result.len - 2)
        add(0, -1); add(-1, -1); add(-2, -1)
        add(0, 1); add(-1, 1); add(-2, 1)
      if p >= 5:
        let before = result.len
        for i in countdown(before - 1, 0):
          let tile = result[i]
          result.add (tile.x - 3, tile.y)
  if p >= 6:
    # Iridium charge: a 5x5 square centred two tiles ahead (Tool.cs:1062-1072).
    result.setLen(0)
    for i in center.x - 2 .. center.x + 2:
      for j in center.y - 2 .. center.y + 2:
        result.add (i, j)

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

proc waterCanStaminaCost(farmingLevel, power: int): int =
  ## WateringCan.DoFunction reassigns power to who.toolPower before the
  ## subtraction: (float)(2 * (power + 1)) - (float)who.FarmingLevel * 0.1f
  ## (WateringCan.cs:152, :169). Same floor-toward-zero conversion.
  let raw = float(2 * (power + 1)) - float(farmingLevel) * SkillDiscountPerLevel
  if raw <= 0.0: 0 else: int(raw)

proc tillOneTile(world: FarmWorld, tx, ty: int): tuple[tilled: bool,
                                                       message: string] =
  ## One Hoe.DoFunction tile (Hoe.cs:62-140): no dirt, no object, dry passable
  ## Diggable ground.
  if not world.map.isTileOnMap(tx, ty):
    return (false, "Out of bounds")
  if world.state.farm.dirtIndexAt(tx, ty) >= 0:
    return (false, "Already tilled")
  if world.state.farm.objectIndexAt(tx, ty) >= 0:
    # Hoe.DoFunction only tills when the tile has no object; weeds/stones/twigs
    # must be cleared first (Hoe.cs:62-140, GameLocation.objects check).
    return (false, "Something is in the way")
  if world.map.hasTileProperty("Back", tx, ty, "Water"):
    return (false, "Can't till water")
  if world.map.hasTileProperty("Buildings", tx, ty, "Action") or
     not world.isTilePassable(tx, ty):
    return (false, "Can't till here")
  if not world.map.hasTileProperty("Back", tx, ty, "Diggable"):
    return (false, "Can't till here")
  discard world.state.farm.ensureDirt(tx, ty)
  (true, "Tilled")

proc useHoe*(world: FarmWorld, tx, ty: int, power = 0,
             facing = Down): ActionResult =
  ## Hoe.DoFunction (Hoe.cs:52-140) over every tile in Tool.tilesAffected.
  ## Stamina is spent once per swing: 2 * powerArg - FarmingLevel * 0.1 with
  ## powerArg = 1 from Farmer.useTool (Farmer.cs:6809), independent of charge.
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  if not world.map.isTileOnMap(tx, ty):
    result.message = "Out of bounds"
    return
  var tilled = 0
  var originMessage = ""
  for index, tile in tilesAffected(tx, ty, power, facing):
    let attempt = world.tillOneTile(tile.x, tile.y)
    if index == 0:
      originMessage = attempt.message
    if attempt.tilled:
      inc tilled
  if tilled == 0:
    result.message = originMessage
    return
  let cost = hoeStaminaCost(world.state.farmer.farmingLevel)
  spendStamina(world.state.farmer.stamina, cost)
  result.kind = actionHoed
  result.message = if tilled == 1: "Tilled" else: "Tilled " & $tilled & " tiles"

proc useWateringCan*(world: FarmWorld, item: var ItemStack,
                    tx, ty: int, power = 0, facing = Down): ActionResult =
  ## WateringCan.DoFunction (WateringCan.cs:149-190): refill is tested on the
  ## origin tile only; otherwise every affected HoeDirt gets watered and the
  ## can loses (power + 1) units, not one per tile.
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
  var watered = 0
  for tile in tilesAffected(tx, ty, power, facing):
    let index = world.state.farm.dirtIndexAt(tile.x, tile.y)
    if index < 0:
      continue
    world.state.farm.terrain[index].state = DirtWatered
    inc watered
  if watered == 0:
    result.message = "Nothing to water"
    return
  if not item.isBottomless:
    item.waterLeft = max(0, item.waterLeft - (power + 1))
  let cost = waterCanStaminaCost(world.state.farmer.farmingLevel, power)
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
      cropData.get, item.itemId, tx, ty, world.state.date.day, world.rng,
      world.state.date.season, world.state.farm.seedsIgnoreSeasons,
      hasAgriculturist = world.state.farmer.hasProfession(5),
      isWater = proc(x, y: int): bool =
        world.map.hasTileProperty("Back", x, y, "Water")):
    # HoeDirt.plant's season gate (HoeDirt.cs:592-615): out of season and not
    # in a Greenhouse.
    result.message = "Can't plant out of season"
    return
  dec item.stack
  result.kind = actionPlanted
  result.message = "Planted"

proc collectForage*(world: FarmWorld, tx, ty: int): ActionResult
proc collectDrops(world: FarmWorld, drops: openArray[ResourceDrop],
                  action: var ActionResult): bool
proc terrainDrops(drops: openArray[TerrainDrop]): seq[ResourceDrop]

proc useHarvest*(world: FarmWorld, tx, ty: int): ActionResult =
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  # Placed gates and big torches answer the action button before any harvest
  # (Fence.checkForAction, Fence.cs:348-380; Torch.checkForAction,
  # Torch.cs:78-116).
  let gate = world.toggleGateAt(tx, ty)
  if gate.handled:
    result.message = gate.message
    if gate.toggled:
      result.kind = actionNone
    return
  let torch = world.toggleTorchAt(tx, ty)
  if torch.handled:
    result.message = torch.message
    if torch.toggled:
      result.kind = actionNone
    return
  let found = world.collectForage(tx, ty)
  if found.kind != actionBlocked:
    return found
  # FruitTree.performUseAction -> shake (FruitTree.cs:222-231): ripe fruit
  # drops as debris; a struck tree drops rot instead (:400-415).
  let fruitTreeIndex = world.state.farm.fruitTreeIndexAt(tx, ty)
  if fruitTreeIndex >= 0:
    var tree = world.state.farm.fruitTrees[fruitTreeIndex]
    let drops = tree.fruitTreeShake()
    world.state.farm.fruitTrees[fruitTreeIndex] = tree
    if drops.len > 0:
      if not world.collectDrops(terrainDrops(drops), result):
        return
      result.kind = actionHarvested
      result.message = "Shook the fruit tree"
      return
  # Bush.shake (Bush.cs:403-460): berries/tea from a ready bush in bloom.
  let bushIndex = world.state.farm.bushIndexAt(tx, ty)
  if bushIndex >= 0:
    var bush = world.state.farm.bushes[bushIndex]
    let drops = bush.bushShake(world.rng, world.state.date.season,
                               world.state.date.day, world.state.daysPlayed,
                               world.state.farmer.foragingLevel,
                               world.state.uniqueIdForThisGame,
                               botanist = world.state.farmer.hasProfession(16),
                               sheltered = world.state.farm.seedsIgnoreSeasons)
    world.state.farm.bushes[bushIndex] = bush
    if drops.len > 0:
      if not world.collectDrops(terrainDrops(drops), result):
        return
      # Bush.cs:436 grants one foraging XP per shaken berry.
      discard world.state.farmer.gainExperience(skForaging, drops.len)
      result.kind = actionHarvested
      result.message = "Shook the bush"
      return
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
                                   world.state.uniqueIdForThisGame,
                                   luckLevel = world.state.farmer.luckLevel,
                                   dailyLuck = effectiveDailyLuck(world.state))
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
  # Farming XP from the harvested item's value (Crop.cs:685-694).
  if harvested.items.len > 0:
    discard world.state.farmer.gainExperience(
      skFarming, farmingXpForHarvest(harvested.items[0].price))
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
  AxeBaseCost* = 2      ## Axe.cs:68: (float)(2 * power), power = 1 from
                        ## Farmer.useTool.
  PickaxeBaseCost* = 2  ## Pickaxe.cs:88: 2 * (toolPower + 1), toolPower 0.

proc axeStaminaCost(foragingLevel: int): int =
  ## Axe.DoFunction: who.Stamina -= 2 * power - who.ForagingLevel * 0.1f
  ## (Axe.cs:68-71) with power = 1. Truncates toward zero like the C# cast.
  let raw = float(AxeBaseCost) - float(foragingLevel) * SkillDiscountPerLevel
  if raw <= 0.0: 0 else: int(raw)

proc pickaxeStaminaCost(miningLevel: int, power = 0): int =
  ## Pickaxe.DoFunction: 2 * (power + 1) - who.MiningLevel * 0.1f
  ## (Pickaxe.cs:88-91).
  let raw = float(2 * (power + 1)) -
            float(miningLevel) * SkillDiscountPerLevel
  if raw <= 0.0: 0 else: int(raw)

proc useAxe*(world: FarmWorld, tx, ty: int): ActionResult =
  ## Axe.DoFunction -> Object.performToolAction for twigs and weeds
  ## (Axe.cs:58-80, Object.cs:1147-1188).
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  if not world.map.isTileOnMap(tx, ty):
    result.message = "Out of bounds"
    return
  # Placed torches/fences/gates are Object entries, so their performToolAction
  # runs before terrain features (Fence.cs:444-493, Object.cs:1340-1430).
  let placed = world.removeWithTool(tx, ty, allowAxe = true,
                                    allowPickaxe = false)
  if placed.handled:
    result.kind = if placed.removed: actionChopped else: actionBlocked
    result.message = placed.message
    result.items = placed.items
    return
  # Terrain features first: vanilla performToolAction walks the terrain
  # feature dictionary before the object dictionary (GameLocation.cs tool
  # action order).
  let fruitTreeIndex = world.state.farm.fruitTreeIndexAt(tx, ty)
  if fruitTreeIndex >= 0:
    var tree = world.state.farm.fruitTrees[fruitTreeIndex]
    let chop = tree.fruitTreeChop(0, world.state.date.season)
    if not chop.acted:
      result.message = "Nothing to chop"
      return
    spendStamina(world.state.farmer.stamina,
                 axeStaminaCost(world.state.farmer.foragingLevel))
    if chop.destroyed:
      world.state.farm.fruitTrees.delete(fruitTreeIndex)
    else:
      world.state.farm.fruitTrees[fruitTreeIndex] = tree
    if not world.collectDrops(terrainDrops(chop.drops), result):
      return
    result.kind = actionChopped
    result.message = if chop.becameStump: "Fruit tree felled" else: "Chopped"
    return
  let treeIndex = world.state.farm.treeIndexAt(tx, ty)
  if treeIndex >= 0:
    var tree = world.state.farm.trees[treeIndex]
    let chop = tree.treeChop(0, world.state.daysPlayed,
                             world.state.uniqueIdForThisGame,
                             effectiveDailyLuck(world.state),
                             foragingLevel = world.state.farmer.foragingLevel,
                             luckLevel = world.state.farmer.luckLevel,
                             forester = world.state.farmer.hasProfession(12),
                             lumberjack = world.state.farmer.hasProfession(14))
    if not chop.acted:
      result.message = "The tree is tapped"
      return
    spendStamina(world.state.farmer.stamina,
                 axeStaminaCost(world.state.farmer.foragingLevel))
    if chop.destroyed:
      world.state.farm.trees.delete(treeIndex)
    else:
      world.state.farm.trees[treeIndex] = tree
    if not world.collectDrops(terrainDrops(chop.drops), result):
      return
    result.kind = actionChopped
    result.message = if chop.becameStump: "Tree felled" else: "Chopped"
    # Foraging XP: 14 for felling, 2 for clearing the stump
    # (Tree.cs:1500, :1516).
    discard world.state.farmer.gainExperience(
      skForaging, if chop.becameStump: 14 elif chop.destroyed: 2 else: 0)
    return
  let bushIndex = world.state.farm.bushIndexAt(tx, ty)
  if bushIndex >= 0:
    var bush = world.state.farm.bushes[bushIndex]
    let chop = bush.bushChop(0)
    if chop.acted:
      spendStamina(world.state.farmer.stamina,
                   axeStaminaCost(world.state.farmer.foragingLevel))
      if chop.destroyed:
        world.state.farm.bushes.delete(bushIndex)
      else:
        world.state.farm.bushes[bushIndex] = bush
      if not world.collectDrops(terrainDrops(chop.drops), result):
        return
      result.kind = actionChopped
      result.message = "Chopped bush"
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
  spendStamina(world.state.farmer.stamina,
               axeStaminaCost(world.state.farmer.foragingLevel))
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
  if obj.isTwig:
    # Object.performToolAction twig branch grants 1 foraging XP
    # (Object.cs:1189).
    discard world.state.farmer.gainExperience(skForaging, 1)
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
  # Sprinklers, torches and fences are heavy-hitter targets too
  # (Object.cs:1340-1430); an open gate is found here even though movement
  # skips it.
  let placed = world.removeWithTool(tx, ty, allowAxe = false,
                                    allowPickaxe = true,
                                    toolLevel = item.upgradeLevel)
  if placed.handled:
    result.kind = if placed.removed: actionMined else: actionBlocked
    result.message = placed.message
    result.items = placed.items
    return
  let index = world.state.farm.objectIndexAt(tx, ty)
  if index < 0:
    result.message = "Nothing to break"
    return
  var obj = world.state.farm.objects[index]
  if not (obj.isBreakableStone or obj.isWeeds):
    result.message = "Nothing to break"
    return
  spendStamina(world.state.farmer.stamina,
               pickaxeStaminaCost(world.state.farmer.miningLevel))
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
                              world.state.uniqueIdForThisGame, tx, ty,
                              world.state.farmer.professions)
  if not world.collectDrops(drops, result):
    return
  world.state.farm.objects.delete(index)
  result.kind = actionMined
  result.message = "Stone broken"
  # Mining XP per broken stone node (GameLocation.cs:15123).
  discard world.state.farmer.gainExperience(skMining, 1)

proc isFertilizer*(item: ItemStack): bool =
  ## Object.hasTypeObject("fertilizer")-style check reduced to the ids HoeDirt
  ## actually understands: growth/retention/quality fertilizers
  ## (HoeDirt.cs:1085-1142). The seed/save may store the qualified form.
  for id in ["368", "369", "919", "465", "466", "918", "370", "371", "920"]:
    if sameItemId(item.itemId, id):
      return true

proc useFertilizer*(world: FarmWorld, item: var ItemStack,
                    tx, ty: int): ActionResult =
  ## HoeDirt.plant(itemId, who, isFertilizer: true) through Object use
  ## (HoeDirt.cs:536-551): only tilled soil accepts fertilizer, one per tile.
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  let index = world.state.farm.dirtIndexAt(tx, ty)
  if index < 0:
    result.message = "Fertilizer needs tilled soil"
    return
  let status = world.state.farm.terrain[index].applyFertilizer(
    item.itemId, hasAgriculturist = world.state.farmer.hasProfession(5),
    isWater = proc(x, y: int): bool =
      world.map.hasTileProperty("Back", x, y, "Water"))
  case status
  of fasOkay:
    dec item.stack
    result.kind = actionWatered
    result.message = "Fertilized"
  of fasHasAnotherFertilizer:
    result.message = "This soil already has fertilizer"
  of fasHasThisFertilizer:
    result.message = "This soil already has that fertilizer"
  of fasCropAlreadySprouted:
    result.message = "Too late for this fertilizer"

proc terrainDrops(drops: openArray[TerrainDrop]): seq[ResourceDrop] =
  for drop in drops:
    result.add ResourceDrop(itemId: drop.itemId, count: drop.count)

proc useScythe*(world: FarmWorld, item: ItemStack,
                tx, ty: int): ActionResult =
  ## MeleeWeapon.DoFunction for a scythe (MeleeWeapon.cs type 0) against the
  ## Farm's terrain features: Grass.performToolAction (Grass.cs:365-400),
  ## Object.cutWeed for weeds (Object.cs:1445-1470), and clearing dead crops.
  ## Harvest method Scythe crops (sunflower etc.) are deferred because the
  ## port's CropData does not expose HarvestMethod.
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  let grassIndex = world.state.farm.grassIndexAt(tx, ty)
  if grassIndex >= 0:
    var grass = world.state.farm.grasses[grassIndex]
    let cut = grass.grassCut(world.rng, item.itemId, world.state.date.season)
    if cut.destroyed:
      world.state.farm.grasses.delete(grassIndex)
    else:
      world.state.farm.grasses[grassIndex] = grass
    if not world.collectDrops(terrainDrops(cut.drops), result):
      return
    result.kind = actionChopped
    result.message = "Cut grass"
    return
  let objectIndex = world.state.farm.objectIndexAt(tx, ty)
  if objectIndex >= 0 and world.state.farm.objects[objectIndex].isWeeds:
    let drops = cutWeedDrops(world.state.date.season, world.rng)
    if not world.collectDrops(drops, result):
      return
    world.state.farm.objects.delete(objectIndex)
    result.kind = actionChopped
    result.message = "Cut weeds"
    return
  let dirtIndex = world.state.farm.dirtIndexAt(tx, ty)
  if dirtIndex >= 0 and world.state.farm.terrain[dirtIndex].crop.isSome:
    var dirt = world.state.farm.terrain[dirtIndex]
    let crop = dirt.crop.get
    let iridiumScythe = item.itemId == "(W)66" or item.itemId == "66"
    if crop.canHarvest and (crop.harvestMethod == 1 or iridiumScythe):
      # HoeDirt.performToolAction's scythe branch (HoeDirt.cs:714-732):
      # HarvestMethod.Scythe, or any crop with the iridium scythe, is harvested
      # as debris. The port has no debris, so the items go to the inventory.
      let harvested = dirt.harvestCrop(world.content,
                                       world.state.farmer.farmingLevel,
                                       world.state.daysPlayed,
                                       world.state.uniqueIdForThisGame,
                                       scythe = true,
                                       luckLevel = world.state.farmer.luckLevel,
                                       dailyLuck = effectiveDailyLuck(world.state))
      if harvested.items.len > 0 and
         world.state.farmer.inventory.canAddAll(harvested.items):
        world.state.farm.terrain[dirtIndex] = dirt
        for harvestedItem in harvested.items:
          discard world.state.farmer.inventory.add(harvestedItem)
          result.items.add harvestedItem
        # Scythe-harvested crops grant 3 foraging XP (Crop.cs:496, :533).
        discard world.state.farmer.gainExperience(skForaging, 3)
        result.kind = actionHarvested
        result.message = "Harvested with scythe"
        return
    if crop.dead:
      # A dead crop is removed by any scythe swing (HoeDirt.cs:734-737).
      world.state.farm.terrain[dirtIndex].crop = none(CropState)
      result.kind = actionChopped
      result.message = "Cleared dead crop"
      return
  result.message = "Nothing to scythe"

proc collectForage*(world: FarmWorld, tx, ty: int): ActionResult =
  ## Walking over a spawned forage object picks it up (GameLocation.checkAction
  ## / Object.isSpawnedObject). The port has no debris layer, so the item goes
  ## straight to the inventory, and a full inventory leaves it on the map.
  result = ActionResult(kind: actionBlocked, tileX: tx, tileY: ty)
  let index = forageAt(world.state.farm.forage, tx, ty)
  if index < 0:
    return
  let spawned = world.state.farm.forage[index]
  var item = initItemStack("Object", spawned.itemId, 1, spawned.quality)
  let data = world.content.objectById(spawned.itemId)
  if data.isSome:
    item.applyObjectData(data.get)
  # Botanist (16) forces iridium forage quality (GameLocation.cs:7851).
  if world.state.farmer.hasProfession(16):
    item.quality = 4
  if not world.state.farmer.inventory.canAddAll([item]):
    result.message = "Inventory full"
    return
  discard world.state.farmer.inventory.add(item)
  # GameLocation.OnHarvestedForage grants 7 foraging XP
  # (GameLocation.cs:8002-8008).
  discard world.state.farmer.gainExperience(skForaging, 7)
  # Gatherer (13): a 20% chance of a second forage item and 7 more XP
  # (GameLocation.cs:7855-7860). The draw only happens with the profession,
  # exactly like the vanilla short-circuit.
  let gathererChance =
    world.state.farmer.professions.gathererDoubleChance()
  if gathererChance > 0 and world.rng.nextDouble() < gathererChance:
    var extra = item
    if world.state.farmer.inventory.canAddAll([extra]):
      discard world.state.farmer.inventory.add(extra)
      result.items.add extra
      discard world.state.farmer.gainExperience(skForaging, 7)
  world.state.farm.forage.delete(index)
  world.state.farm.otherObjectTiles.excl((tx, ty))
  result.kind = actionHarvested
  result.items.add item
  result.message = "Found " & item.name

const ToolChargeTierMs* = 600
  ## Game1.cs:13040: toolHold starts at 600f * AnimationSpeedModifier and each
  ## elapsed tier calls Farmer.toolPowerIncrease (Farmer.cs:6932).

proc maxToolPower*(item: ItemStack): int =
  ## Cap on Farmer.toolPower for the tools this port applies it to. Vanilla
  ## caps at upgradeLevel (+1 with a ReachingTool enchantment, not modelled),
  ## so a basic (level 0) tool never charges (Game1.cs:13033).
  if item.itemType == "Hoe" or item.itemId.endsWith("Hoe") or
     item.itemType == "WateringCan" or item.itemId.contains("WateringCan"):
    return max(0, item.upgradeLevel)
  0

proc useSelectedItem*(world: FarmWorld, tx, ty: int,
                      power = 0): ActionResult =
  ## Uses the selected inventory item on a tile. This is the action-button path;
  ## `power` is Farmer.toolPower accumulated by the charge timer (0 = tap).
  let slotIndex = world.selectedSlot
  if slotIndex < 0 or slotIndex >= world.state.farmer.inventory.slots.len:
    let found = world.collectForage(tx, ty)
    if found.kind != actionBlocked: return found
    return world.useHarvest(tx, ty)
  if world.state.farmer.inventory.slots[slotIndex].isNone:
    let found = world.collectForage(tx, ty)
    if found.kind != actionBlocked: return found
    return world.useHarvest(tx, ty)

  var item = world.state.farmer.inventory.slots[slotIndex].get
  if isFertilizer(item):
    result = world.useFertilizer(item, tx, ty)
    if item.stack <= 0:
      world.state.farmer.inventory.slots[slotIndex] = none(ItemStack)
    else:
      world.state.farmer.inventory.slots[slotIndex] = some(item)
    return
  if world.shippingBinAt(tx, ty):
    if item.itemType == "Object" and item.stack > 0:
      world.state.shippingBin.add item
      world.state.farmer.inventory.slots[slotIndex] = none(ItemStack)
      return ActionResult(kind: actionShipped, tileX: tx, tileY: ty,
                          items: @[item],
                          message: "Shipped " & item.name)
    return ActionResult(kind: actionBlocked, tileX: tx, tileY: ty,
                        message: "Only items can be shipped")
  # Placeable objects (sprinklers, torches, fences, gates, machines) go down
  # before the tool dispatch, exactly like Object.placementAction from
  # GameLocation.checkAction (Object.cs:6194-7065).
  let placement = world.placeAt(item, tx, ty)
  if placement.handled:
    result = ActionResult(
      kind: if placement.placed: actionPlanted else: actionBlocked,
      tileX: tx, tileY: ty, message: placement.message)
  else:
    # itemType is the XML xsi:type and is authoritative; the suffix/contains
    # checks stay for hand-written fixtures that only set itemId. Pickaxe is
    # tested before Axe because no suffix overlaps, but keeping the explicit
    # order documents that the two branches are mutually exclusive.
    result =
      if item.itemType == "Hoe" or item.itemId.endsWith("Hoe"):
        # Farmer.toolPower is the held charge, not the upgrade level
        # (Tool.cs:913-915; world.step owns the charge timer).
        world.useHoe(tx, ty, power, facingOf(world))
      elif item.itemType == "WateringCan" or item.itemId.contains("WateringCan"):
        world.useWateringCan(item, tx, ty, power, facingOf(world))
      elif item.itemType == "Pickaxe" or item.itemId.endsWith("Pickaxe"):
        world.usePickaxe(item, tx, ty)
      elif item.itemType == "Axe" or item.itemId.endsWith("Axe"):
        world.useAxe(tx, ty)
      elif item.itemType == "Pan" or item.itemId.endsWith("Pan"):
        # The host owns the ore pan point; outside it there is nothing to pan.
        ActionResult(kind: actionNone, tileX: tx, tileY: ty,
                     message: "There is nothing to pan here")
      elif item.itemType == "MilkPail" or item.itemId.endsWith("MilkPail"):
        # Milk and shears are animal interactions; the host's husbandry
        # branch (Coop/Barn interior) owns them.
        ActionResult(kind: actionNone, tileX: tx, tileY: ty,
                     message: "Use this on a farm animal")
      elif item.itemType == "Shears" or item.itemId.endsWith("Shears"):
        ActionResult(kind: actionNone, tileX: tx, tileY: ty,
                     message: "Use this on a farm animal")
      elif item.itemType == "Wand" or item.itemId.endsWith("ReturnScepter"):
        # The host performs the FarmHouse warp (Wand.DoFunction,
        # Wand.cs:26-70); the simulation only reports the intent.
        ActionResult(kind: actionNone, tileX: tx, tileY: ty,
                     message: "Returning home")
      elif item.itemType == "MeleeWeapon" and
           (item.itemId == "(W)47" or item.itemId == "(W)53" or
            item.itemId == "(W)66" or item.itemId == "47" or
            item.itemId == "53" or item.itemId == "66"):
        world.useScythe(item, tx, ty)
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
