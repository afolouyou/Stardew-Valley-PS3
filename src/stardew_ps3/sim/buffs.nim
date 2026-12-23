## Buff and effect system. Pure: no render, host or platform imports.
##
## Mirrors three vanilla types:
##   * BuffEffects        - the 18 additive/multiplicative stat fields and the
##                          Add/Clear/HasAnyValue maths (BuffEffects.cs:72-186);
##   * Buff               - id, duration, effects, debuff flag and the
##                          ENDLESS duration sentinel (Buff.cs:11-270);
##   * BuffManager        - the applied-buff dictionary, refresh-on-apply,
##                          timer update and combined-effects cache
##                          (BuffManager.cs:84-256).
## Named buffs come from Data/Buffs (buffs.json, NamedBuffData) and food buffs
## from the inline Buffs array of Data/Objects (Object.cs:5182-5268), both
## parsed by content/equipment_data.

import std/strutils

type
  BuffAttributes* = object
    ## BuffEffects' AdditiveFields then MultiplicativeFields
    ## (BuffEffects.cs:13-70). Defaults are all zero, exactly like NetFloat(0f).
    combatLevel*: float32
    farmingLevel*: float32
    fishingLevel*: float32
    miningLevel*: float32
    luckLevel*: float32
    foragingLevel*: float32
    maxStamina*: float32
    magneticRadius*: float32
    speed*: float32
    defense*: float32
    attack*: float32
    immunity*: float32
    attackMultiplier*: float32
    knockbackMultiplier*: float32
    weaponSpeedMultiplier*: float32
    criticalChanceMultiplier*: float32
    criticalPowerMultiplier*: float32
    weaponPrecisionMultiplier*: float32

  Buff* = object
    ## One applied Buff (Buff.cs:139-203). iconTexture is deliberately absent:
    ## the port has no buff icon sheet staged, and a texture handle does not
    ## belong in the pure layer. iconSheetIndex is kept for a future HUD.
    id*: string
    displayName*: string
    description*: string
    source*: string
    displaySource*: string
    durationMs*: int          ## millisecondsDuration; BuffEndless means all day
    totalDurationMs*: int
    effects*: BuffAttributes
    isDebuff*: bool
    glowColor*: uint32       ## 0 = no glow (vanilla Color.White disables it)
    iconSheetIndex*: int
    visible*: bool
    ## Data/Buffs ActionsOnApply lines, run by the host through
    ## sim/trigger_actions when the buff is applied (Buff.cs data row).
    actionsOnApply*: seq[string]

  BuffManager* = object
    ## AppliedBuffs / AppliedBuffIds reduced to one ordered sequence. Vanilla
    ## keeps two containers in sync (BuffManager.cs:20-26); a farmer carries a
    ## handful of buffs at most, so a linear lookup is cheaper than two tables
    ## and keeps apply order deterministic for the HUD and the tests.
    applied*: seq[Buff]

  FoodBuffData* = object
    ## One entry of ObjectData.Buffs (Object.cs:5195-5260). Id/BuffId are the
    ## raw data ids: a non-empty buffId names a Data/Buffs row, otherwise the
    ## inline attributes build a "food"/"drink" buff.
    id*: string
    buffId*: string
    durationMinutes*: int
    isDebuff*: bool
    glowColor*: string
    iconSheetIndex*: int
    attributes*: BuffAttributes

  NamedBuffData* = object
    ## One Data/Buffs row (StardewValley.GameData.Buffs.BuffData), the defaults
    ## the Buff constructor seeds before Object's inline overrides
    ## (Buff.cs:160-180). Parsed by content/equipment_data from buffs.json.
    id*: string
    displayName*: string
    description*: string
    isDebuff*: bool
    glowColor*: string
    durationMs*: int
    maxDurationMs*: int
    iconSheetIndex*: int
    effects*: BuffAttributes
    actionsOnApply*: seq[string]

const
  BuffEndless* = -2
    ## Buff.ENDLESS: lasts all day (Buff.cs:20).
  FullnessLength* = 180000
    ## Buff.fullnessLength (Buff.cs:134).
  QuenchedLength* = 60000
    ## Buff.quenchedLength (Buff.cs:138).

  BuffFull* = "6"
  BuffQuenched* = "7"
  BuffSlimed* = "13"
  BuffTipsy* = "17"
  BuffFrozen* = "19"
  BuffNauseous* = "25"
  BuffDarkness* = "26"
  BuffWeakness* = "27"
  SturdyRingId* = "525"
  StatueOfBlessingsCritBuff* = "statue_of_blessings_5"
    ## The fifth Statue of Blessings buff; GameLocation.damageMonster adds
    ## 0.1 crit chance while it is active (GameLocation.cs:4707-4710).

  MillisecondsPerGameMinute* = 700
    ## Game1.realMilliSecondsPerGameMinute at the default speed; one in-game
    ## minute is 700 ms (AGENTS.md clock anchor, Game1.cs clock section).

proc initBuffAttributes*(): BuffAttributes =
  ## BuffEffects() with every NetFloat at its 0f default.
  BuffAttributes()

proc add*(target: var BuffAttributes, other: BuffAttributes) =
  ## BuffEffects.Add(BuffEffects) (BuffEffects.cs:99-110): every field is
  ## summed, additive and multiplicative alike.
  target.combatLevel += other.combatLevel
  target.farmingLevel += other.farmingLevel
  target.fishingLevel += other.fishingLevel
  target.miningLevel += other.miningLevel
  target.luckLevel += other.luckLevel
  target.foragingLevel += other.foragingLevel
  target.maxStamina += other.maxStamina
  target.magneticRadius += other.magneticRadius
  target.speed += other.speed
  target.defense += other.defense
  target.attack += other.attack
  target.immunity += other.immunity
  target.attackMultiplier += other.attackMultiplier
  target.knockbackMultiplier += other.knockbackMultiplier
  target.weaponSpeedMultiplier += other.weaponSpeedMultiplier
  target.criticalChanceMultiplier += other.criticalChanceMultiplier
  target.criticalPowerMultiplier += other.criticalPowerMultiplier
  target.weaponPrecisionMultiplier += other.weaponPrecisionMultiplier

proc hasAnyValue*(attributes: BuffAttributes): bool =
  ## BuffEffects.HasAnyValue (BuffEffects.cs:157-177): true when any of the
  ## 18 fields is non-zero.
  attributes != BuffAttributes()

proc clear*(attributes: var BuffAttributes) =
  ## BuffEffects.Clear (BuffEffects.cs:180-190).
  attributes = BuffAttributes()

proc initBuffManager*(): BuffManager =
  BuffManager(applied: @[])

proc isApplied*(manager: BuffManager, id: string): bool =
  ## BuffManager.IsApplied (BuffManager.cs:152-155).
  for buff in manager.applied:
    if buff.id == id:
      return true
  false

proc hasStatueOfBlessingsCrit*(manager: BuffManager): bool =
  ## Farmer.hasBuff("statue_of_blessings_5") as read by damageMonster
  ## (GameLocation.cs:4707): true while the crit blessing is active.
  manager.isApplied(StatueOfBlessingsCritBuff)

proc hasBuffWithNameContaining*(manager: BuffManager, idSubstring: string): bool =
  ## BuffManager.HasBuffWithNameContaining (BuffManager.cs:160-168).
  for buff in manager.applied:
    if idSubstring in buff.id:
      return true
  false

proc indexOf*(manager: BuffManager, id: string): int =
  for i, buff in manager.applied:
    if buff.id == id:
      return i
  -1

proc removeBuff*(manager: var BuffManager, id: string): bool =
  ## BuffManager.Remove (BuffManager.cs:210-222): removes one entry and marks
  ## the effects dirty. The port has no OnRemoved side effects to run.
  let index = manager.indexOf(id)
  if index < 0:
    return false
  manager.applied.delete(index)
  true

proc clearBuffs*(manager: var BuffManager) =
  ## BuffManager.Clear (BuffManager.cs:225-234).
  manager.applied.setLen(0)

proc applyBuff*(manager: var BuffManager, buff: Buff): bool =
  ## BuffManager.Apply (BuffManager.cs:175-207): rejects a null/empty id or a
  ## non-positive duration that is not ENDLESS, then refreshes an existing
  ## entry with the same id instead of stacking it.
  if buff.id.len == 0 or buff.id.strip.len == 0:
    return false
  if buff.durationMs <= 0 and buff.durationMs != BuffEndless:
    return false
  discard manager.removeBuff(buff.id)
  manager.applied.add buff
  true

proc updateBuffs*(manager: var BuffManager, elapsedMs: int): seq[string] =
  ## BuffManager.Update (BuffManager.cs:237-256): walk from the end, decrement
  ## every finite timer and drop the entries that reached zero. ENDLESS buffs
  ## never tick (Buff.update, Buff.cs:224-226). The caller decides whether game
  ## time passes at all; vanilla checks Game1.shouldTimePass inside
  ## Buff.update, so a paused port simply does not call this proc.
  result = @[]
  if elapsedMs <= 0:
    return
  for i in countdown(manager.applied.high, 0):
    var buff = manager.applied[i]
    if buff.durationMs == BuffEndless:
      continue
    buff.durationMs -= elapsedMs
    if buff.durationMs <= 0:
      result.add buff.id
      manager.applied.delete(i)
    else:
      manager.applied[i] = buff

proc combinedEffects*(manager: BuffManager,
                      equipment = BuffAttributes()): BuffAttributes =
  ## BuffManager.GetValues' core (BuffManager.cs:117-149): clear, sum every
  ## applied buff, then add the equipped-item effects. Glow and the HUD dirty
  ## flag are presentation, handled by render/buff_view.
  result = BuffAttributes()
  for buff in manager.applied:
    result.add buff.effects
  result.add equipment

proc buffSpeed*(manager: BuffManager, equipment = BuffAttributes()): float32 =
  ## BuffManager.Speed (BuffManager.cs:55).
  manager.combinedEffects(equipment).speed

proc maxStaminaBonus*(manager: BuffManager,
                      equipment = BuffAttributes()): int =
  ## BuffManager.MaxStamina (BuffManager.cs:46) truncates the float like C#.
  int(manager.combinedEffects(equipment).maxStamina)

proc timeLeftSeconds*(buff: Buff): int =
  ## Buff.getTimeLeft's numeric part (Buff.cs:238-242); the localized prefix
  ## lives in the HUD.
  if buff.durationMs == BuffEndless:
    return -1
  max(0, buff.durationMs div 1000)

proc eatDurationMs*(minutes: int, quality = 0): int =
  ## Object.TryCreateBuffsFromData (Object.cs:5232-5250): minutes are scaled
  ## by the 700 ms game minute and by 1.5 for any non-normal quality.
  ## Duration -2 (endless) and 0 keep their meanings before the multiplier.
  if minutes == BuffEndless:
    return BuffEndless
  if minutes == 0:
    return 0
  let multiplier = if quality != 0: 1.5'f32 else: 1.0'f32
  int(float32(minutes) * multiplier) * MillisecondsPerGameMinute
