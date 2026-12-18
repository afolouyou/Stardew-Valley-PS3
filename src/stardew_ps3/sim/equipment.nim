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
## Trinkets (TrinketEffect) are not modelled: Data/Trinkets is not staged.

import std/[options, strutils]
import ./[buffs, items]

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
  of "Trinket":
    # TrinketEffect is not modelled (Data/Trinkets absent from the dump).
    discard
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
  result.addEquipmentEffects(state)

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
