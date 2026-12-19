## Tool, weapon and ring enchantments. Pure: no render, host or platform
## imports.
##
## Vanilla keeps a `List<BaseEnchantment>` on every Tool (Tool.cs:1044-1046)
## and serializes each entry as `<BaseEnchantment xsi:type="..."><level>`.
## ItemStack's shape is frozen (wave 6), so the port carries the same list as
## context tags on the item: `enchant:<key>:<level>`. The tag keeps the
## vanilla identity and level, and the DOM keeps the original XML untouched
## for byte-for-byte round-tripping.
##
## Vanilla anchors:
##   Tool.AddEnchantment        Tool.cs:1187-1223
##   Tool.CanAddEnchantment     Tool.cs:1128-1154
##   Tool.GetTotalForgeLevels   Tool.cs:1167-1185
##   BaseEnchantment           BaseEnchantment.cs:96-188, :196-204, :281-314
##   MeleeWeapon.GetMaxForges   MeleeWeapon.cs:224-227

import std/[strutils]
import ./[buffs, items]

type
  EnchantmentKind* = enum
    ekNone
    ## Forge enchantments granted by gems (BaseEnchantment.cs:108-121).
    ekEmerald, ekAquamarine, ekRuby, ekAmethyst, ekTopaz, ekJade,
    ekDiamond, ekGalaxySoul
    ## Random enchantments from a prismatic shard
    ## (BaseEnchantment.GetAvailableEnchantments, :162-188).
    ekArtful, ekBugKiller, ekVampiric, ekCrusader, ekHaymaker, ekPowerful,
    ekReaching, ekShaving, ekBottomless, ekGenerous, ekArchaeologist,
    ekMaster, ekAutoHook, ekPreserving, ekEfficient, ekSwift, ekFisher
    ## Secondary weapon enchantments (IsSecondaryEnchantment).
    ekAttack, ekDefense, ekSlimeSlayer, ekCrit, ekWeaponSpeed,
    ekCritPower, ekLightweight, ekSlimeGatherer

  Enchantment* = object
    kind*: EnchantmentKind
    level*: int

const
  EnchantmentTagPrefix* = "enchant:"
  ## MeleeWeapon.GetMaxForges (MeleeWeapon.cs:224-227). Every other Tool
  ## keeps Tool.GetMaxForges' 0 (Tool.cs:1123-1126).
  MeleeWeaponMaxForges* = 3

proc enchantmentKey*(kind: EnchantmentKind): string =
  ## The class name without its `Enchantment` suffix, e.g. "Ruby". Stable in
  ## tags and in the UI.
  case kind
  of ekNone: "None"
  of ekEmerald: "Emerald"
  of ekAquamarine: "Aquamarine"
  of ekRuby: "Ruby"
  of ekAmethyst: "Amethyst"
  of ekTopaz: "Topaz"
  of ekJade: "Jade"
  of ekDiamond: "Diamond"
  of ekGalaxySoul: "GalaxySoul"
  of ekArtful: "Artful"
  of ekBugKiller: "BugKiller"
  of ekVampiric: "Vampiric"
  of ekCrusader: "Crusader"
  of ekHaymaker: "Haymaker"
  of ekPowerful: "Powerful"
  of ekReaching: "Reaching"
  of ekShaving: "Shaving"
  of ekBottomless: "Bottomless"
  of ekGenerous: "Generous"
  of ekArchaeologist: "Archaeologist"
  of ekMaster: "Master"
  of ekAutoHook: "AutoHook"
  of ekPreserving: "Preserving"
  of ekEfficient: "Efficient"
  of ekSwift: "Swift"
  of ekFisher: "Fisher"
  of ekAttack: "Attack"
  of ekDefense: "Defense"
  of ekSlimeSlayer: "SlimeSlayer"
  of ekCrit: "Crit"
  of ekWeaponSpeed: "WeaponSpeed"
  of ekCritPower: "CritPower"
  of ekLightweight: "Lightweight"
  of ekSlimeGatherer: "SlimeGatherer"

proc enchantmentKind*(key: string): EnchantmentKind =
  ## Inverse of enchantmentKey; an unknown key (a future vanilla class, a mod)
  ## degrades to ekNone and the tag stays untouched.
  for kind in EnchantmentKind:
    if kind != ekNone and enchantmentKey(kind) == key:
      return kind
  ekNone

proc isForgeKind*(kind: EnchantmentKind): bool =
  ## The gem forge enchantments plus the ones whose IsForge() returns true
  ## (BaseWeaponEnchantment subclasses in StardewValley.Enchantments).
  case kind
  of ekEmerald, ekAquamarine, ekRuby, ekAmethyst, ekTopaz, ekJade,
     ekDiamond, ekAttack, ekDefense, ekSlimeSlayer, ekCrit, ekWeaponSpeed,
     ekCritPower, ekLightweight, ekSlimeGatherer:
    true
  else:
    false

proc isSecondaryKind*(kind: EnchantmentKind): bool =
  ## IsSecondaryEnchantment (GalaxySoulEnchantment.cs:5-8 plus the eight
  ## BaseWeaponEnchantment secondaries).
  case kind
  of ekGalaxySoul, ekAttack, ekDefense, ekSlimeSlayer, ekCrit,
     ekWeaponSpeed, ekCritPower, ekLightweight, ekSlimeGatherer:
    true
  else:
    false

proc maxLevel*(kind: EnchantmentKind): int =
  ## GetMaximumLevel per class; -1 means uncapped (BaseEnchantment.cs:311-314).
  case kind
  of ekGalaxySoul: 3
  of ekAttack: 5
  of ekDefense: 3
  of ekSlimeSlayer: 5
  of ekCrit: 3
  of ekWeaponSpeed: 3
  of ekCritPower: 5
  of ekLightweight: 5
  of ekSlimeGatherer: 5
  else: -1

proc gemEnchantment*(objectId: string): EnchantmentKind =
  ## BaseEnchantment.GetEnchantmentFromItem's gem switch (:100-122).
  case objectId
  of "60": ekEmerald
  of "62": ekAquamarine
  of "64": ekRuby
  of "66": ekAmethyst
  of "68": ekTopaz
  of "70": ekJade
  of "72": ekDiamond
  of "896": ekGalaxySoul
  else: ekNone

proc enchantments*(item: ItemStack): seq[Enchantment] =
  ## The typed enchantment list carried by the item's context tags, in tag
  ## order (vanilla list order).
  for tag in item.contextTags:
    if not tag.startsWith(EnchantmentTagPrefix):
      continue
    let parts = tag[EnchantmentTagPrefix.len .. ^1].split(':')
    let kind = enchantmentKind(parts[0])
    if kind == ekNone:
      continue
    var level = 1
    if parts.len > 1:
      try: level = max(1, parseInt(parts[1]))
      except ValueError: level = 1
    result.add Enchantment(kind: kind, level: level)

proc setEnchantments*(item: var ItemStack, list: seq[Enchantment]) =
  ## Rewrites only the enchantment tags; every other tag is preserved.
  var tags: seq[string]
  for tag in item.contextTags:
    if not tag.startsWith(EnchantmentTagPrefix):
      tags.add tag
  for entry in list:
    tags.add EnchantmentTagPrefix & enchantmentKey(entry.kind) & ":" &
             $entry.level
  item.contextTags = tags

proc hasEnchantment*(item: ItemStack, kind: EnchantmentKind): bool =
  for entry in item.enchantments:
    if entry.kind == kind:
      return true
  false

proc enchantmentLevel*(item: ItemStack, kind: EnchantmentKind): int =
  for entry in item.enchantments:
    if entry.kind == kind:
      return entry.level
  0

proc totalForgeLevels*(item: ItemStack, forUnforge = false): int =
  ## Tool.GetTotalForgeLevels (Tool.cs:1167-1185): forge enchantments add
  ## their level; a Diamond short-circuits to the count so far when the caller
  ## asks for the unforge cost.
  for entry in item.enchantments:
    if entry.kind == ekDiamond:
      if forUnforge:
        return result
    elif isForgeKind(entry.kind):
      result += entry.level

proc maxForges*(item: ItemStack): int =
  ## MeleeWeapon.GetMaxForges is 3; other tools keep the base 0
  ## (Tool.cs:1123-1126, MeleeWeapon.cs:224-227).
  if item.itemType == "MeleeWeapon": MeleeWeaponMaxForges else: 0

proc canAddEnchantment*(item: ItemStack, kind: EnchantmentKind): bool =
  ## Tool.CanAddEnchantment (Tool.cs:1128-1154).
  if not isForgeKind(kind) and not isSecondaryKind(kind):
    return true
  if totalForgeLevels(item) >= maxForges(item) and not isSecondaryKind(kind):
    return false
  for entry in item.enchantments:
    if entry.kind == kind:
      let cap = maxLevel(kind)
      return cap < 0 or entry.level < cap
  true

proc addEnchantment*(item: var ItemStack, kind: EnchantmentKind): bool =
  ## Tool.AddEnchantment (Tool.cs:1187-1223) reduced to the tag list.
  ## For a weapon's forge/secondary enchantment an existing entry levels up
  ## instead of duplicating; otherwise every plain enchantment is replaced.
  if kind == ekNone:
    return false
  var list = item.enchantments
  if item.itemType == "MeleeWeapon" and
     (isForgeKind(kind) or isSecondaryKind(kind)):
    for i, entry in list:
      if entry.kind == kind:
        let cap = maxLevel(kind)
        if cap < 0 or entry.level < cap:
          list[i].level = entry.level + 1
          item.setEnchantments(list)
          return true
        return false
    list.add Enchantment(kind: kind, level: 1)
    item.setEnchantments(list)
    return true
  var kept: seq[Enchantment]
  for entry in list:
    if not isForgeKind(entry.kind) and not isSecondaryKind(entry.kind):
      continue
    kept.add entry
  kept.add Enchantment(kind: kind, level: 1)
  item.setEnchantments(kept)
  true

proc removeEnchantment*(item: var ItemStack, kind: EnchantmentKind) =
  var list: seq[Enchantment]
  for entry in item.enchantments:
    if entry.kind != kind:
      list.add entry
  item.setEnchantments(list)

proc canApplyTo*(kind: EnchantmentKind, item: ItemStack): bool =
  ## BaseEnchantment.CanApplyTo overrides: weapon enchantments need a
  ## non-scythe MeleeWeapon (BaseWeaponEnchantment.cs:5-13), the tool families
  ## check their concrete Tool type (HoeEnchantment, AxeEnchantment, ...).
  case kind
  of ekArtful, ekBugKiller, ekVampiric, ekCrusader, ekHaymaker,
     ekPowerful, ekAttack, ekDefense, ekSlimeSlayer, ekCrit,
     ekWeaponSpeed, ekCritPower, ekLightweight, ekSlimeGatherer,
     ekGalaxySoul:
    item.itemType == "MeleeWeapon"
  of ekReaching, ekShaving:
    item.itemType in ["Hoe", "Axe", "Pickaxe"]
  of ekBottomless:
    item.itemType == "WateringCan"
  of ekGenerous, ekArchaeologist, ekEfficient:
    item.itemType == "Hoe"
  of ekMaster, ekPreserving, ekFisher, ekAutoHook:
    item.itemType == "FishingRod"
  of ekSwift:
    item.itemType in ["Axe", "Pickaxe"]
  else:
    true

proc availableEnchantments*(item: ItemStack): seq[EnchantmentKind] =
  ## BaseEnchantment.GetAvailableEnchantmentsForItem (:131-160): the shared
  ## list filtered by CanApplyTo and by enchantments the item already has.
  for kind in [ekArtful, ekBugKiller, ekVampiric, ekCrusader, ekHaymaker,
               ekPowerful, ekReaching, ekShaving, ekBottomless, ekGenerous,
               ekArchaeologist, ekMaster, ekAutoHook, ekPreserving,
               ekEfficient, ekSwift, ekFisher]:
    if kind.canApplyTo(item) and not item.hasEnchantment(kind):
      result.add kind

proc applyEnchantmentEffects*(attributes: var BuffAttributes,
                              item: ItemStack) =
  ## The AddEquipmentEffects half of the secondary enchantments
  ## (AttackEnchantment.cs:17-20 ... SlimeGathererEnchantment). The monster-
  ## slaying hooks stay in combat; this covers the stat writes.
  for entry in item.enchantments:
    case entry.kind
    of ekAttack: attributes.attack += float32(entry.level)
    of ekDefense: attributes.defense += float32(entry.level)
    of ekCrit: attributes.criticalChanceMultiplier += 0.02'f32 * float32(entry.level)
    of ekWeaponSpeed: attributes.weaponSpeedMultiplier += float32(entry.level) * 0.1'f32
    of ekCritPower: attributes.criticalPowerMultiplier += float32(entry.level) / 2.0'f32
    of ekLightweight: attributes.knockbackMultiplier -= float32(entry.level) * 0.1'f32
    else: discard
