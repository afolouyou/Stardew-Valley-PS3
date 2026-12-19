## The ForgeMenu rules: weapon forging, ring combining, enchanting and
## unforging. Pure: no render, host or platform imports.
##
## Vanilla anchors (StardewValley.Menus/ForgeMenu.cs):
##   GetForgeCostAtLevel   :581-584
##   GetForgeCost          :586-616
##   IsValidCraft          :674-689
##   CraftItem             :691-706
##   _ValidateCraft        :618-645
##   unforge               :936-989
##   IsValidUnforge       :1016-1031
##   Tool.Forge            Tool.cs:1333-1374
##   Tool.CanForge         Tool.cs:1294-1306
##   MeleeWeapon.CanForge  MeleeWeapon.cs:1560-1567
##   Ring.CanCombine       Ring.cs:514-525
##   Ring.Combine          Ring.cs:527-537

import std/[options, sequtils, strutils, tables]
import ./[enchantments, equipment, items, rng, weapon_data]

type
  ForgeMode* = enum
    fmNone
    fmWeaponAppearance   ## weapon + weapon of the same type (MeleeWeapon.cs:1560-1567)
    fmGem                ## gem enchantment (BaseEnchantment.cs:100-121)
    fmDiamond            ## diamond rolls random forge gems (Tool.cs:1374-1449)
    fmPrismatic          ## prismatic shard picks a random enchantment (:124-127)
    fmGalaxySoul         ## Galaxy Soul (896) levels a galaxy weapon
    fmWeaponUpgrade      ## dragon tooth (852) raises the weapon level
    fmCombineRings       ## ring + ring -> CombinedRing 880

  ForgeOutcomeKind* = enum
    fokNone, fokCrafted, fokUnforged

  ForgeOutcome* = object
    kind*: ForgeOutcomeKind
    ## The item the menu should hand back to the player (held item). For an
    ## unforge the cleaned weapon lives here too.
    result*: Option[ItemStack]
    ## Cinder shards the menu consumes (craft) or refunds (unforge).
    shards*: int
    ## Items the unforge returns besides the cleaned weapon (nested rings).
    refunded*: seq[ItemStack]
    message*: string

const
  CinderShardId* = "848"
  DiamondId* = "72"
  PrismaticShardId* = "74"
  DragonToothId* = "852"
  GalaxySoulId* = "896"
  CombinedRingId* = "880"

proc isTool*(item: ItemStack): bool =
  item.itemType in ["MeleeWeapon", "Hoe", "Axe", "Pickaxe", "WateringCan",
                    "FishingRod", "Pan", "Shears", "MilkPail", "Wand"]

proc isRing*(item: ItemStack): bool =
  item.itemType == "Object" and
    (item.category == -96 or item.itemId == CombinedRingId or
     equipment.isRingId(item.itemId))

proc forgeCostAtLevel*(level: int): int =
  ## ForgeMenu.GetForgeCostAtLevel (ForgeMenu.cs:581-584).
  10 + level * 5

proc forgeCost*(left, right: ItemStack): int =
  ## ForgeMenu.GetForgeCost (ForgeMenu.cs:586-616).
  case right.itemId
  of GalaxySoulId, PrismaticShardId: 20
  of DiamondId: 10
  of DragonToothId: 10
  else:
    if not left.isTool:
      if left.isRing:
        return (if not right.isRing: 1 else: 20)
      return 1
    if not (left.itemType == "MeleeWeapon" and right.itemType == "MeleeWeapon"):
      return forgeCostAtLevel(left.totalForgeLevels())
    10

proc canCombineRings*(a, b: ItemStack): bool =
  ## Ring.CanCombine (Ring.cs:514-525): neither may already be combined and
  ## the two ids must differ.
  if not a.isRing or not b.isRing:
    return false
  if a.itemId == CombinedRingId or b.itemId == CombinedRingId:
    return false
  a.itemId != b.itemId

proc weaponItemLevel*(data: WeaponData): int =
  ## MeleeWeapon.getItemLevel (MeleeWeapon.cs:527-546) before any forge
  ## enchantment changes the live stats. `type 1` is the dagger bonus.
  var num = 0.0
  let typeSpeed = if data.kind == wtDagger: 15 else: 0
  num += float64((data.maxDamage + data.minDamage) div 2) *
         (1.0 + 0.03 * float64(max(0, data.speed) + typeSpeed))
  num += float64(data.precision div 2 + data.defense) +
         (data.critChance - 0.02) * 200.0 + (data.critMultiplier - 3.0) * 6.0
  if data.itemId == "2": num += 20
  elif data.itemId == "3": num += 15
  num += float64(data.defense * 2)
  int(num / 7.0 + 1.0)

proc isGalaxyWeapon*(item: ItemStack): bool =
  ## MeleeWeapon.isGalaxyWeapon (MeleeWeapon.cs:1577-1585): (W)4, (W)23, (W)29.
  item.itemId in ["4", "23", "29"]

proc forgeMode*(left, right: ItemStack, sameWeaponType = false,
                weaponLevel = -1): ForgeMode =
  ## The branch ForgeMenu.IsValidCraft would take for these two items. The
  ## dragon-tooth gate reads getItemLevel(); callers with Data/Weapons pass it,
  ## otherwise the item's tool upgrade level is the conservative fallback.
  let level = if weaponLevel >= 0: weaponLevel else: left.upgradeLevel
  if left.itemType == "MeleeWeapon" and right.itemType == "MeleeWeapon":
    return (if sameWeaponType: fmWeaponAppearance else: fmNone)
  if left.itemType == "MeleeWeapon":
    let gem = gemEnchantment(right.itemId)
    if right.itemId == GalaxySoulId:
      return (if left.isGalaxyWeapon: fmGalaxySoul else: fmNone)
    if right.itemId == DragonToothId:
      return (if level < 15 and not left.name.contains("Galaxy"):
                fmWeaponUpgrade else: fmNone)
    if right.itemId == PrismaticShardId:
      return (if left.availableEnchantments.len > 0: fmPrismatic else: fmNone)
    if right.itemId == DiamondId:
      return (if left.canAddEnchantment(ekDiamond): fmDiamond else: fmNone)
    if gem != ekNone and left.canAddEnchantment(gem):
      return fmGem
    return fmNone
  if left.isRing and right.isRing and canCombineRings(left, right):
    return fmCombineRings
  fmNone

proc canForge*(left, right: ItemStack, sameWeaponType = false,
               weaponLevel = -1): bool =
  ## ForgeMenu.IsValidCraft (ForgeMenu.cs:674-689).
  forgeMode(left, right, sameWeaponType, weaponLevel) != fmNone

proc ringTags(item: ItemStack): seq[string] =
  ## Flatten a ring's combined-ring contents; a plain ring is one id.
  if item.itemId == CombinedRingId:
    for tag in item.contextTags:
      if tag.startsWith(CombinedRingTag):
        result.add tag
  else:
    result.add CombinedRingTag & item.itemId

proc combineRings*(a, b: ItemStack): Option[ItemStack] =
  ## Ring.Combine (Ring.cs:527-537) builds a CombinedRing 880 holding both
  ## rings. The port keeps them as flattened CombinedRingTag entries, the
  ## same shape save_xml already parses.
  if not canCombineRings(a, b):
    return none(ItemStack)
  var combined = initItemStack("Object", CombinedRingId, 1)
  combined.name = "Combined Ring"
  combined.category = -96
  combined.contextTags = ringTags(a) & ringTags(b)
  some(combined)

proc craft*(left, right: ItemStack, rng: var CompatRandom,
            sameWeaponType = false, weaponLevel = -1): ForgeOutcome =
  ## ForgeMenu.CraftItem + Tool.Forge (ForgeMenu.cs:691-706,
  ## Tool.cs:1333-1374). `left` is copied; the caller consumes the slot.
  let mode = forgeMode(left, right, sameWeaponType, weaponLevel)
  if mode == fmNone:
    return ForgeOutcome(kind: fokNone, message: "That won't work here.")
  result.kind = fokCrafted
  result.shards = forgeCost(left, right)
  var crafted = left
  case mode
  of fmWeaponAppearance:
    # MeleeWeapon.Forge stores the other weapon as the appearance.
    var tags: seq[string]
    for tag in crafted.contextTags:
      if not tag.startsWith("appearance:"):
        tags.add tag
    tags.add "appearance:" & right.itemId
    crafted.contextTags = tags
  of fmGem:
    discard crafted.addEnchantment(gemEnchantment(right.itemId))
  of fmPrismatic:
    let options = crafted.availableEnchantments
    if options.len == 0:
      return ForgeOutcome(kind: fokNone, message: "Nothing left to enchant.")
    discard crafted.addEnchantment(rng.choose(options))
  of fmDiamond:
    discard crafted.addEnchantment(ekDiamond)
    # Tool.Forge's Diamond branch (:1374-1449): one random gem enchantment per
    # open forge level, never duplicating an existing gem.
    let rolls = max(0, crafted.maxForges - crafted.totalForgeLevels)
    var pool = @[ekEmerald, ekAquamarine, ekRuby, ekAmethyst, ekTopaz, ekJade]
    for _ in 0 ..< rolls:
      if pool.len == 0:
        break
      let index = int(rng.nextInt(int32(pool.len)))
      discard crafted.addEnchantment(pool[index])
      pool.delete(index)
  of fmGalaxySoul:
    discard crafted.addEnchantment(ekGalaxySoul)
    if crafted.enchantmentLevel(ekGalaxySoul) >= 3:
      # Tool.cs:1342-1371 transforms the galaxy weapon and drops the souls.
      case crafted.itemId
      of "4": crafted.itemId = "62"
      of "29": crafted.itemId = "63"
      of "23": crafted.itemId = "64"
      else: discard
      crafted.removeEnchantment(ekGalaxySoul)
  of fmWeaponUpgrade:
    crafted.upgradeLevel = min(15, crafted.upgradeLevel + 1)
  of fmCombineRings:
    let combined = combineRings(left, right)
    if combined.isNone:
      return ForgeOutcome(kind: fokNone, message: "Those rings can't combine.")
    crafted = combined.get
  of fmNone:
    discard
  result.result = some(crafted)

proc hasAppearance*(item: ItemStack): bool

proc unforgeValid*(item: ItemStack, rightOccupied = false): bool =
  ## ForgeMenu.IsValidUnforge (ForgeMenu.cs:1016-1031).
  if rightOccupied:
    return false
  if item.itemType == "MeleeWeapon" and
     (item.totalForgeLevels() > 0 or hasAppearance(item)):
    return true
  item.itemId == CombinedRingId

proc hasAppearance*(item: ItemStack): bool =
  for tag in item.contextTags:
    if tag.startsWith("appearance:"):
      return true
  false

proc appearanceId*(item: ItemStack): string =
  for tag in item.contextTags:
    if tag.startsWith("appearance:"):
      return tag["appearance:".len .. ^1]
  ""

proc unforge*(item: ItemStack): ForgeOutcome =
  ## The unforge branch (ForgeMenu.cs:936-989). Shards are refunded at half
  ## the computed value and every forge enchantment is stripped.
  if item.itemId == CombinedRingId:
    result.kind = fokUnforged
    result.shards = 10
    for tag in item.contextTags:
      if tag.startsWith(CombinedRingTag):
        let id = tag[CombinedRingTag.len .. ^1]
        if id.len > 0:
          var ring = initItemStack("Object", id, 1)
          ring.category = -96
          result.refunded.add ring
    return
  if item.itemType != "MeleeWeapon" or
     (item.totalForgeLevels() <= 0 and not hasAppearance(item)):
    return ForgeOutcome(kind: fokNone, message: "Nothing to unforge.")
  let total = item.totalForgeLevels(forUnforge = true)
  var gross = 0
  for level in 0 ..< total:
    gross += forgeCostAtLevel(level)
  if item.hasEnchantment(ekDiamond):
    gross += forgeCost(item, initItemStack("Object", DiamondId, 1))
  if hasAppearance(item):
    gross += 10
  var cleaned = item
  var kept: seq[Enchantment]
  for entry in cleaned.enchantments:
    if not isForgeKind(entry.kind):
      kept.add entry
  cleaned.setEnchantments(kept)
  var tags: seq[string]
  for tag in cleaned.contextTags:
    if not tag.startsWith("appearance:"):
      tags.add tag
  cleaned.contextTags = tags
  result.kind = fokUnforged
  result.shards = gross div 2
  result.result = some(cleaned)
