## Eating and drinking. Pure: no render, host or platform imports.
##
## Mirrors the stat half of Farmer.doneEating (Farmer.cs:8855-8965) and the
## edibility formulas of Object (Object.cs:3892-3924, :5182-5268):
##   * stamina = ceil(edibility * 2.5) + quality * edibility;
##   * health  = 45% of that stamina (68% for (O)874), with the special cases
##     (O)349/(O)434 = 0 health, (O)773 = 999 health;
##   * food/drink buffs from Data/Objects, duration x1.5 at any quality;
##   * the "full"/"quenched" gate that refuses another meal while the matching
##     debuff is active (Farmer.cs:9124-9141).

import std/[math, strutils]
import ./[buffs, equipment, items, model]

type
  EatStatus* = enum
    eatOk
    eatNotEdible
    eatFull
    eatQuenched

  EatResult* = object
    status*: EatStatus
    consumed*: bool
    isDrink*: bool
    healthGained*: int
    staminaGained*: int
    ## Ids of the buffs applied by this meal, in data order.
    buffIds*: seq[string]

proc unqualifiedId(item: ItemStack): string =
  let qualified = item.qualifiedId
  if qualified.startsWith("(O)"):
    return qualified[3 .. ^1]
  item.itemId

proc staminaRecoveredOnConsumption*(item: ItemStack): int =
  ## Object.staminaRecoveredOnConsumption (Object.cs:3907-3924). The cast is
  ## C#'s int truncation after Math.Ceiling on the edibility term.
  let id = item.unqualifiedId
  if id == "773":
    return 0
  if id == "434":
    return 999
  int(ceil(float64(item.edibility) * 2.5)) + item.quality * item.edibility

proc healthRecoveredOnConsumption*(item: ItemStack): int =
  ## Object.healthRecoveredOnConsumption (Object.cs:3892-3905).
  if item.edibility < 0:
    return 0
  let id = item.unqualifiedId
  case id
  of "874":
    int(float32(item.staminaRecoveredOnConsumption()) * 0.68'f32)
  of "434", "349":
    0
  of "773":
    999
  else:
    int(float32(item.staminaRecoveredOnConsumption()) * 0.45'f32)

proc eatFood*(item: ItemStack, farmer: var FarmerState,
              foodBuffs: seq[FoodBuffData] = @[],
              isDrink = false): EatResult =
  ## Applies one consumable to the farmer. The caller consumes the inventory
  ## stack when result.consumed is true. Sturdy Ring halves debuff durations
  ## through the equipped state (Buff.cs:218-221).
  result = EatResult(status: eatNotEdible, isDrink: isDrink)
  if item.edibility < 0:
    return
  # Farmer.eatObject's gate (Farmer.cs:9124-9141): a drink waits for the
  # quenched debuff ("7"), solid food for the full debuff ("6").
  if isDrink:
    if farmer.buffs.isApplied(BuffQuenched):
      result.status = eatQuenched
      return
  elif farmer.buffs.isApplied(BuffFull):
    result.status = eatFull
    return

  let sturdy = farmer.equipment.sturdyRingEquipped()
  let staminaBefore = farmer.stamina
  let healthBefore = farmer.health
  let id = item.unqualifiedId

  # Object.TryCreateBuffsFromData (Object.cs:5232-5268): an entry with a
  # named BuffId is always built; an inline one only when it has a duration
  # and at least one non-zero effect. Vanilla applies these before the
  # recovery clamp (Farmer.cs:8918-8946), so a MaxStamina buff raises the cap
  # for the same meal.
  result.buffIds = @[]
  for data in foodBuffs:
    var buffId = data.buffId
    if buffId.len == 0:
      buffId = if isDrink: "drink" else: "food"
    let duration = eatDurationMs(data.durationMinutes, item.quality)
    if data.buffId.len == 0 and
       (not (duration > 0 or duration == BuffEndless) or
        not data.attributes.hasAnyValue()):
      continue
    var buff = Buff(
      id: buffId,
      displayName: data.id,
      source: item.name,
      durationMs: duration,
      totalDurationMs: duration,
      effects: data.attributes,
      isDebuff: data.isDebuff,
      iconSheetIndex: data.iconSheetIndex,
      visible: true)
    if sturdy and buff.isDebuff and buff.durationMs != BuffEndless:
      buff.durationMs = buff.durationMs div 2
      buff.totalDurationMs = buff.durationMs
    if farmer.buffs.applyBuff(buff):
      result.buffIds.add buffId

  let effectiveMaxStamina = max(0, farmer.maxStamina +
    farmer.buffs.maxStaminaBonus(farmer.equipment.equipmentEffects().attributes))

  if id == "434":
    # Stardrop: permanent +34 max stamina and a full refill, applied by
    # doneEating before the regular recovery maths (Farmer.cs:8910-8915).
    farmer.maxStamina += 34
    farmer.stamina = farmer.maxStamina
    farmer.health = min(farmer.maxHealth, farmer.health + 999)
  elif id == "349":
    # Energy Tonic sets stamina to the maximum directly
    # (Farmer.cs:8927-8929), then the clamped recovery below is a no-op.
    farmer.stamina = effectiveMaxStamina
    farmer.health = min(farmer.maxHealth,
      farmer.health + item.healthRecoveredOnConsumption())
  elif id == "773":
    farmer.health = farmer.maxHealth
    farmer.stamina = min(effectiveMaxStamina,
      farmer.stamina + item.staminaRecoveredOnConsumption())
  else:
    farmer.stamina = min(effectiveMaxStamina,
      farmer.stamina + item.staminaRecoveredOnConsumption())
    farmer.health = min(farmer.maxHealth,
      farmer.health + item.healthRecoveredOnConsumption())

  result.healthGained = farmer.health - healthBefore
  result.staminaGained = farmer.stamina - staminaBefore

  result.status = eatOk
  result.consumed = true
