## Equipped gear and the stat bonuses it contributes. Pure: no render, host
## or platform imports.
##
## The save stores each equipped piece as a full item node (Farmer.hat,
## boots, shirtItem, pantsItem, leftRing, rightRing, trinketItems). The port
## types those nodes into EquipmentState and reproduces the stat half of
## Item.AddEquipmentEffects:
##   * Boots.AddEquipmentEffects (Boots.cs:133-138): defense + immunity;
##   * Ring.AddEquipmentEffects (Ring.cs:150-330): the per-id switch, including
##     the CombinedRing case handled by the nested ring list;
##   * Hat has no AddEquipmentEffects at all (Hat.cs), it is cosmetic.
## Trinkets are modelled from Data/Trinkets (trinkets.json) by item id: the
## effect class names the passive kind, and the save's <generationSeed> drives
## GeneralStat through the same Utility.CreateRandom stream vanilla uses
## (TrinketEffect.cs:80-113). Only the passives with a real consumer in the
## port are implemented; the rest keep their kind and are reported as such.

import std/[math, options, strutils]
import ./[buffs, items, rng]

const
  ## Typed tags the save layer copies from the retained item node. ItemStack
  ## itself is a shared type (wave 6 froze its shape), so the two fields that
  ## only equipment needs travel as context tags instead of new fields.
  CombinedRingTag* = "combinedRing:"
    ## One per ring nested under <combinedRings>, flattened recursively.
  TrinketSeedTag* = "trinketSeed:"
    ## Trinket.generationSeed (Trinket.cs:36-37).

type
  EquipmentSlot* = enum
    slotHat
    slotShirt
    slotPants
    slotBoots
    slotLeftRing
    slotRightRing
    slotTrinket

  RingEffect* = enum
    ## Behavioural ring effects that are not a plain buff attribute. The
    ## numeric ones (magnet, luck, ...) are covered by BuffAttributes; these
    ## are the flags other systems (combat, light, debuff duration) read.
    reGlowSmall, reGlow, reMagnetSmall, reMagnet,
    reSlimeCharmer, reWarrior, reVampire, reSavage, reYoba, reSturdy,
    reBurglars, reIridiumBand, reWedding, reCrabshell, reNapalm, reThorns,
    reLucky, reHotJava, reProtective, reSoulSapper, rePhoenix, reCombined,
    reImmunityBand, reGlowstone

  EquipmentState* = object
    ## One optional item per vanilla equipment field. A missing node means the
    ## slot is empty (the net fields default to null).
    hat*: Option[ItemStack]
    shirt*: Option[ItemStack]
    pants*: Option[ItemStack]
    boots*: Option[ItemStack]
    leftRing*: Option[ItemStack]
    rightRing*: Option[ItemStack]
    trinket*: Option[ItemStack]

  EquipmentEffects* = object
    attributes*: BuffAttributes
    ringEffects*: set[RingEffect]
    trinkets*: set[TrinketKind]

  TrinketKind* = enum
    ## Data/Trinkets' TrinketEffectClass, reduced to the behaviour the port can
    ## consume. tkPassive is the plain TrinketEffect (ParrotEgg, IridiumSpur,
    ## BasiliskPaw); tkCompanion is a cosmetic/follow pet.
    tkNone, tkParrotEgg, tkIridiumSpur, tkFairyBox, tkMagicQuiver, tkIceRod,
    tkFrogEgg, tkBasiliskPaw, tkMagicHairDye

proc initEquipmentState*(): EquipmentState =
  EquipmentState()

proc unqualified(itemId: string): string =
  ## Ring.AddEquipmentEffects switches on the plain 3-character ItemId
  ## (Ring.cs:203-330); saves may carry "(O)527" in the generic item path.
  result = itemId
  if result.startsWith("(O)"):
    result = result[3 .. ^1]
  elif result.startsWith("("):
    let close = result.find(')')
    if close >= 0:
      result = result[close + 1 .. ^1]

proc applyRingAttributes*(effects: var BuffAttributes, itemId: string) =
  ## Ring.AddEquipmentEffects' switch, transcribed by the third character of
  ## the id exactly like the original (Ring.cs:203-330). Only the attribute
  ## writes are kept here; the light-source bookkeeping in onEquip/onUnequip
  ## is a location concern.
  let id = unqualified(itemId)
  if id.len != 3:
    return
  case id[2]
  of '8':
    if id == "518":
      effects.magneticRadius += 64'f32            # Ring.cs:214
    elif id == "888":
      effects.magneticRadius += 128'f32           # Ring.cs:210
  of '9':
    case id
    of "519":
      effects.magneticRadius += 128'f32           # Ring.cs:223
    of "529":
      effects.knockbackMultiplier += 0.1'f32      # Ring.cs:227
    of "859":
      effects.luckLevel += 1'f32                  # Ring.cs:231
    else: discard
  of '7':
    if id == "527":
      effects.magneticRadius += 128'f32           # Ring.cs:245
      effects.attackMultiplier += 0.1'f32         # Ring.cs:246
    elif id == "887":
      effects.immunity += 4'f32                   # Ring.cs:240
  of '0':
    if id == "530":
      effects.defense += 1'f32                    # Ring.cs:258
    elif id == "810":
      effects.defense += 5'f32                    # Ring.cs:254
  of '1':
    if id == "531":
      effects.criticalChanceMultiplier += 0.1'f32 # Ring.cs:265
  of '2':
    if id == "532":
      effects.criticalPowerMultiplier += 0.1'f32  # Ring.cs:272
  of '3':
    if id == "533":
      effects.weaponSpeedMultiplier += 0.1'f32    # Ring.cs:279
  of '4':
    if id == "534":
      effects.attackMultiplier += 0.1'f32         # Ring.cs:286
  else: discard

proc isRingId*(itemId: string): bool =
  ## The ring ids from Ring.cs:15-58. The save also carries Category -96, but
  ## fresh stacks built by the sim may not have it yet, so the id list is the
  ## reliable test.
  case unqualified(itemId)
  of "516", "517", "518", "519", "520", "521", "522", "523", "524", "525",
     "526", "527", "529", "530", "531", "532", "533", "534", "801", "810",
     "811", "839", "859", "860", "861", "862", "863", "880", "887", "888":
    true
  else:
    false

proc ringEffectForId*(itemId: string): Option[RingEffect] =
  ## The named rings from Ring.cs:15-58 mapped to the behaviour flag other
  ## systems consume. Gem rings have no flag: their effect is numeric.
  case unqualified(itemId)
  of "516": some(reGlowSmall)
  of "517": some(reGlow)
  of "518": some(reMagnetSmall)
  of "519": some(reMagnet)
  of "520": some(reSlimeCharmer)
  of "521": some(reWarrior)
  of "522": some(reVampire)
  of "523": some(reSavage)
  of "524": some(reYoba)
  of "525": some(reSturdy)
  of "526": some(reBurglars)
  of "527": some(reIridiumBand)
  of "801": some(reWedding)
  of "810": some(reCrabshell)
  of "811": some(reNapalm)
  of "839": some(reThorns)
  of "859": some(reLucky)
  of "860": some(reHotJava)
  of "861": some(reProtective)
  of "862": some(reSoulSapper)
  of "863": some(rePhoenix)
  of "880": some(reCombined)
  of "887": some(reImmunityBand)
  of "888": some(reGlowstone)
  else: none(RingEffect)

proc trinketKindFor*(itemId: string): TrinketKind =
  ## Data/Trinkets rows reduced by their TrinketEffectClass. The ids are the
  ## keys of trinkets.json; the specialized classes map to their own kind and
  ## every plain TrinketEffect is disambiguated by id.
  case unqualified(itemId)
  of "ParrotEgg": tkParrotEgg
  of "IridiumSpur": tkIridiumSpur
  of "FairyBox": tkFairyBox
  of "MagicQuiver": tkMagicQuiver
  of "IceRod": tkIceRod
  of "FrogEgg": tkFrogEgg
  of "BasiliskPaw": tkBasiliskPaw
  of "MagicHairDye": tkMagicHairDye
  else: tkNone

proc trinketSeed*(item: ItemStack): int =
  ## Trinket.generationSeed from the tag the save layer copies.
  for tag in item.contextTags:
    if tag.startsWith(TrinketSeedTag):
      try:
        return parseInt(tag[TrinketSeedTag.len .. ^1])
      except ValueError:
        return 0
  0

proc trinketGeneralStat*(kind: TrinketKind, generationSeed: int,
                         totalMoneyEarned = 0): int =
  ## TrinketEffect.GenerateRandomStats (TrinketEffect.cs:80-113), seeded with
  ## Utility.CreateRandom(generationSeed) (TrinketEffect.cs:84).
  var random = createRandom(float64(generationSeed))
  case kind
  of tkIridiumSpur:
    # GeneralStat = random.Next(5, 11); the description shows the seconds.
    random.nextInt(5, 11)
  of tkParrotEgg:
    # num = min(4, 1 + totalMoneyEarned / 750000); GeneralStat = Next(0, num).
    let num = min(4, 1 + totalMoneyEarned div 750000)
    random.nextInt(0, int32(num))
  else:
    0

proc trinketGeneralStat*(item: ItemStack, totalMoneyEarned = 0): int =
  trinketGeneralStat(trinketKindFor(item.itemId), trinketSeed(item),
                     totalMoneyEarned)

proc trinketCritSpeedBuffDurationMs*(item: ItemStack,
                                     totalMoneyEarned = 0): int =
  ## GameLocation.damageMonster's IridiumSpur branch (GameLocation.cs:4726):
  ## a Speed +1 buff for GeneralStat * 1000 ms on a critical hit.
  if trinketKindFor(item.itemId) != tkIridiumSpur:
    return 0
  trinketGeneralStat(item, totalMoneyEarned) * 1000

proc trinketParrotExtraCoins*(random: var CompatRandom, item: ItemStack,
                              totalMoneyEarned = 0): int =
  ## TrinketEffect.OnDamageMonster for ParrotEgg (TrinketEffect.cs:77-84):
  ## every roll <= (GeneralStat + 1) * 0.1 adds one GoldCoin drop. Consumes
  ## the same draws, including the failing one.
  if trinketKindFor(item.itemId) != tkParrotEgg:
    return 0
  let chance = float64(trinketGeneralStat(item, totalMoneyEarned) + 1) * 0.1
  while random.nextDouble() <= chance:
    inc result

proc trinketFairyHeal*(random: var CompatRandom, damageSinceLastHeal,
                       maxHealth: int, power = 1.0): int =
  ## FairyBoxTrinketEffect.Update (FairyBoxTrinketEffect.cs:73-92):
  ## min(damage^0.33, maxHealth / 10) * power, then +-25% jitter.
  if damageSinceLastHeal < 0 or maxHealth <= 0:
    return 0
  var heal = int(min(pow(float64(damageSinceLastHeal), 0.33),
                     float64(maxHealth) / 10.0))
  heal = int(float64(heal) * power)
  heal += random.nextInt(int32(float64(-heal) * 0.25),
                         int32(float64(heal) * 0.25) + 1)
  max(0, heal)

proc addItemEffects*(effects: var EquipmentEffects, item: ItemStack) =
  ## Item.AddEquipmentEffects dispatch by the item's concrete type
  ## (Item.cs:546-552). Hats, shirts and pants override it with a no-op, boots
  ## add their two bonuses, rings add their switch entry.
  case item.itemType
  of "Boots":
    effects.attributes.defense += float32(item.defenseBonus)
    effects.attributes.immunity += float32(item.immunityBonus)
  of "Object":
    # A ring is an Object with Category -96; gem rings keep that category in
    # the save. Check the id list so a random Object never contributes.
    if item.category == -96 or isRingId(item.itemId):
      effects.attributes.applyRingAttributes(item.itemId)
      let flag = ringEffectForId(item.itemId)
      if flag.isSome:
        effects.ringEffects.incl flag.get
      # CombinedRing.GetsEffectOfRing (CombinedRing.cs:44-52) recurses into
      # every nested ring. The save layer flattens <combinedRings> into tags,
      # so a doubly combined ring is already unwrapped here.
      if unqualified(item.itemId) == "880":
        for tag in item.contextTags:
          if not tag.startsWith(CombinedRingTag):
            continue
          let nested = tag[CombinedRingTag.len .. ^1]
          if nested == "880":
            continue
          effects.attributes.applyRingAttributes(nested)
          let nestedFlag = ringEffectForId(nested)
          if nestedFlag.isSome:
            effects.ringEffects.incl nestedFlag.get
  of "Trinket":
    effects.trinkets.incl trinketKindFor(item.itemId)
  else:
    discard

proc addEquipmentEffects*(effects: var EquipmentEffects,
                          state: EquipmentState) =
  ## Farmer.GetEquippedItems order (Farmer.cs:7080-7090 as read by
  ## BuffManager.GetValues, BuffManager.cs:135-141): hat, shirt, pants, boots,
  ## left ring, right ring, trinkets. Order only matters for float rounding,
  ## but keeping the vanilla sequence avoids diverging sums.
  for slot in [state.hat, state.shirt, state.pants, state.boots,
               state.leftRing, state.rightRing, state.trinket]:
    if slot.isSome:
      effects.addItemEffects(slot.get)

proc equipmentEffects*(state: EquipmentState): EquipmentEffects =
  result = EquipmentEffects(attributes: BuffAttributes())
  result.ringEffects = {}
  result.trinkets = {}
  result.addEquipmentEffects(state)

proc hasTrinket*(state: EquipmentState, kind: TrinketKind): bool =
  ## Whether the equipped gear includes a trinket of this kind.
  kind in state.equipmentEffects().trinkets

proc slotTag*(slot: EquipmentSlot): string =
  ## The save element name of each equipment slot (Farmer.cs net fields):
  ## <hat>, <shirtItem>, <pantsItem>, <boots>, <leftRing>, <rightRing>,
  ## <trinket>.
  case slot
  of slotHat: "hat"
  of slotShirt: "shirtItem"
  of slotPants: "pantsItem"
  of slotBoots: "boots"
  of slotLeftRing: "leftRing"
  of slotRightRing: "rightRing"
  of slotTrinket: "trinket"

proc equipped*(state: EquipmentState, slot: EquipmentSlot): Option[ItemStack] =
  case slot
  of slotHat: state.hat
  of slotShirt: state.shirt
  of slotPants: state.pants
  of slotBoots: state.boots
  of slotLeftRing: state.leftRing
  of slotRightRing: state.rightRing
  of slotTrinket: state.trinket

proc setEquipped*(state: var EquipmentState, slot: EquipmentSlot,
                  item: Option[ItemStack]) =
  case slot
  of slotHat: state.hat = item
  of slotShirt: state.shirt = item
  of slotPants: state.pants = item
  of slotBoots: state.boots = item
  of slotLeftRing: state.leftRing = item
  of slotRightRing: state.rightRing = item
  of slotTrinket: state.trinket = item

proc ringSlot*(state: EquipmentState): EquipmentSlot =
  ## Rings fill the left hand first, then the right (InventoryPage.cs:455-463).
  if state.leftRing.isNone: slotLeftRing else: slotRightRing

proc equipmentSlotFor*(state: EquipmentState,
                       item: ItemStack): Option[EquipmentSlot] =
  ## Which vanilla equipment field accepts this item. Hats, boots, shirts,
  ## pants and trinkets have one fixed slot; a ring is an Object with
  ## Category -96 (Ring.cs) and picks a hand.
  case item.itemType
  of "Hat": some(slotHat)
  of "Boots": some(slotBoots)
  of "Shirt": some(slotShirt)
  of "Pants": some(slotPants)
  of "Trinket": some(slotTrinket)
  of "Object":
    if item.category == -96 or isRingId(item.itemId):
      some(state.ringSlot())
    else:
      none(EquipmentSlot)
  else:
    none(EquipmentSlot)

const EquipmentMenuSlots* = [
  ## The order the inventory page draws the equipment icons in
  ## (InventoryPage.cs:71-153): rings and boots on the left column, hat,
  ## shirt and pants on the right, trinkets last.
  slotLeftRing, slotRightRing, slotBoots, slotHat, slotShirt, slotPants,
  slotTrinket]

proc slotAccepts*(item: ItemStack, slot: EquipmentSlot): bool =
  ## Whether the equipment icon takes this item. Both ring slots accept any
  ## ring; every other slot is the item's fixed field.
  if slot in {slotLeftRing, slotRightRing}:
    return item.itemType == "Object" and
      (item.category == -96 or isRingId(item.itemId))
  item.itemType == (case slot
    of slotHat: "Hat"
    of slotShirt: "Shirt"
    of slotPants: "Pants"
    of slotBoots: "Boots"
    of slotTrinket: "Trinket"
    of slotLeftRing, slotRightRing: "")

proc equipItem*(state: var EquipmentState,
                item: ItemStack): Option[EquipmentSlot] =
  ## Equips `item` and returns the slot it went into, or none when it is not
  ## equippable. The caller is responsible for the displaced item.
  let slot = state.equipmentSlotFor(item)
  if slot.isNone:
    return none(EquipmentSlot)
  state.setEquipped(slot.get, some(item))
  slot

proc unequipItem*(state: var EquipmentState,
                  slot: EquipmentSlot): Option[ItemStack] =
  ## Takes the item out of one slot (None when it was already empty).
  result = state.equipped(slot)
  state.setEquipped(slot, none(ItemStack))

proc sturdyRingEquipped*(state: EquipmentState): bool =
  ## Sturdy Ring (525) halves debuff durations (Buff.cs:218-221).
  reSturdy in state.equipmentEffects().ringEffects

proc hasRingEffect*(state: EquipmentState, effect: RingEffect): bool =
  effect in state.equipmentEffects().ringEffects

proc basiliskPawEquipped*(state: EquipmentState): bool =
  ## Trinket effect consumed by BasicProjectile.cs:123 and
  ## DebuffingProjectile.cs:102: the paw blocks incoming debuffs.
  state.hasTrinket(tkBasiliskPaw)

proc prismaticHair*(state: EquipmentState): bool =
  ## RainbowHairTrinketEffect.Apply (RainbowHairTrinketEffect.cs:13-22).
  state.hasTrinket(tkMagicHairDye)

type
  RingSlayResult* = object
    ## The stat half of Ring.onMonsterSlay (Ring.cs:336-394): direct heals,
    ## temporary buffs and bonus drops. Napalm's explosion is a location
    ## concern and is only flagged.
    healthGain*: int
    staminaGain*: int
    buffs*: seq[Buff]
    drops*: seq[string]
    napalm*: bool

proc equippedRingIds*(state: EquipmentState): seq[string] =
  ## Left then right ring, each combined ring expanded through the flattened
  ## nested tags (CombinedRing.cs:44-52). Order matches GetEquippedItems.
  for slot in [state.leftRing, state.rightRing]:
    if slot.isNone:
      continue
    let item = slot.get
    result.add item.itemId
    if unqualified(item.itemId) == "880":
      for tag in item.contextTags:
        if tag.startsWith(CombinedRingTag) and
           tag[CombinedRingTag.len .. ^1] != "880":
          result.add tag[CombinedRingTag.len .. ^1]

proc ringSlayEffects*(state: EquipmentState, rng: var CompatRandom,
                      luckLevel = 0): RingSlayResult =
  ## Ring.onMonsterSlay for one slain monster (Ring.cs:336-394). Draw order is
  ## per equipped ring in slot order; only rings with a random branch draw.
  for id in state.equippedRingIds():
    case unqualified(id)
    of "811":
      result.napalm = true
    of "860":
      if rng.nextBool(0.25):
        result.drops.add "395"
      elif rng.nextBool(0.1):
        result.drops.add "253"
    of "521":
      if rng.nextBool(0.1 + float64(luckLevel) / 100.0):
        result.buffs.add Buff(
          id: "20", displayName: "Warrior Energy", durationMs: 5000,
          totalDurationMs: 5000, effects: BuffAttributes(attack: 10'f32),
          visible: true)
    of "522":
      result.healthGain += 2
    of "523":
      result.buffs.add Buff(
        id: "22", displayName: "Savage", durationMs: 3000,
        totalDurationMs: 3000, effects: BuffAttributes(speed: 2'f32),
        visible: true)
    of "862":
      result.staminaGain += 4
    else:
      discard
