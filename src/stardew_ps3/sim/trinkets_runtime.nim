## Per-tick runtime for the active trinkets.
##
## Reference decompilation (read-only):
##   SV/StardewValley.Objects.Trinkets/TrinketEffect.cs          stats (:89-115)
##   SV/StardewValley.Objects.Trinkets/MagicQuiverTrinketEffect.cs  (:18-115)
##   SV/StardewValley.Objects.Trinkets/IceOrbTrinketEffect.cs       (:14-90)
##   SV/StardewValley.Objects.Trinkets/FairyBoxTrinketEffect.cs     (:31-94)
##   SV/StardewValley.Objects.Trinkets/CompanionTrinketEffect.cs    (:21-42)
##   SV/StardewValley.Objects.Trinkets/RainbowHairTrinketEffect.cs  (:13-22)
##
## Pure module: no host, map or render imports. The host owns the monsters and
## the projectile list; it passes target centres in and receives the spawned
## PlayerProjectiles plus the fairy heal amount.
##
## Every stat roll uses Utility.CreateRandom(generationSeed) exactly like
## equipment.trinketGeneralStat, so the same seed gives the same quiver/ice rod
## variant the save's <generationSeed> implies.

import std/[math, options]
import ./[equipment, items, projectiles_player, rng]

type
  TrinketTarget* = object
    ## One monster centre in world pixels.
    x*, y*: int

  TrinketRuntime* = object
    ## Mutable state of the equipped trinket. A trinket is one slot, so one
    ## runtime is enough for the farmer.
    kind*: TrinketKind
    seed*: int
    projectileTimerMs*: float32
    projectileDelayMs*: float32
    minDamage*: int
    maxDamage*: int
    freezeMs*: int
    healTimerMs*: float32
    healDelayMs*: float32
    healPower*: float32
    damageSinceLastHeal*: int
    frogVariant*: int

const
  MagicQuiverRange* = 500       ## MagicQuiverTrinketEffect.Range (:22)
  IceOrbRange* = 600           ## IceOrbTrinketEffect.Range (:14)
  FairyBoxBaseDelayMs* = 4000  ## FairyBoxTrinketEffect.HealDelay default
  FrogCompanionVariants* = 8

proc magicQuiverStats*(seed: int):
    tuple[minDamage, maxDamage, delayMs: int] =
  ## MagicQuiverTrinketEffect.GenerateRandomStats (:50-91). Draw order is
  ## NextBool(0.04); on failure NextBool(0.1); on success NextBool(0.5).
  var random = createRandom(float64(seed))
  if random.nextBool(0.04):
    result = (30, 35, 900)
  elif random.nextBool(0.1):
    if random.nextBool(0.5):
      let minDamage = random.nextInt(10, 15) - 2
      result = (minDamage, minDamage + 5, 600 + random.nextInt(11) * 10)
    else:
      let minDamage = random.nextInt(25, 41) - 2
      result = (minDamage, minDamage + 5, 1500 + random.nextInt(6) * 100)
  else:
    let minDamage = random.nextInt(15, 31) - 2
    result = (minDamage, minDamage + 5, 1100 + random.nextInt(11) * 100)

proc iceRodStats*(seed: int): tuple[delayMs, freezeMs: int] =
  ## IceOrbTrinketEffect.GenerateRandomStats (:39-54): Next(3000, 5001),
  ## Next(2000, 4001), then a 5% perfect roll that forces 3000/4000.
  var random = createRandom(float64(seed))
  result = (random.nextInt(3000, 5001), random.nextInt(2000, 4001))
  if random.nextDouble() < 0.05:
    result = (3000, 4000)

proc fairyBoxStats*(seed: int): tuple[healDelayMs: float32,
                                      power: float32] =
  ## FairyBoxTrinketEffect.GenerateRandomStats (:31-56): a cascade of
  ## NextBool chances picks `num` 1..5, then HealDelay = 5000 - num*300 and
  ## Power = 0.7 + num*0.1.
  var random = createRandom(float64(seed))
  var num = 1
  if random.nextBool(0.45):
    num = 2
  elif random.nextBool(0.25):
    num = 3
  elif random.nextBool(0.125):
    num = 4
  elif random.nextBool(0.0675):
    num = 5
  (healDelayMs: float32(5000 - num * 300), power: 0.7'f32 + float32(num) * 0.1'f32)

proc frogVariantFor*(seed: int): int =
  ## CompanionTrinketEffect.GenerateRandomStats (:21-42).
  var random = createRandom(float64(seed))
  if random.nextBool(0.2):
    return 0
  if random.nextBool(0.8):
    return random.nextInt(3)
  if random.nextBool(0.8):
    return random.nextInt(3) + 3
  random.nextInt(2) + 6

proc initTrinketRuntime*(item: ItemStack): TrinketRuntime =
  ## Build the runtime for one equipped trinket. Trinkets that only carry a
  ## static flag (hair dye, basilisk paw) leave every timer at zero.
  result = TrinketRuntime(kind: trinketKindFor(item.itemId),
                          seed: trinketSeed(item))
  case result.kind
  of tkMagicQuiver:
    let stats = magicQuiverStats(result.seed)
    result.minDamage = stats.minDamage
    result.maxDamage = stats.maxDamage
    result.projectileDelayMs = float32(stats.delayMs)
  of tkIceRod:
    let stats = iceRodStats(result.seed)
    result.projectileDelayMs = float32(stats.delayMs)
    result.freezeMs = stats.freezeMs
  of tkFairyBox:
    let stats = fairyBoxStats(result.seed)
    result.healDelayMs = stats.healDelayMs
    result.healPower = stats.power
  of tkFrogEgg:
    result.frogVariant = frogVariantFor(result.seed)
  else:
    discard

proc closestTarget(targets: openArray[TrinketTarget],
                   farmerX, farmerY, range: int): Option[int] =
  ## Utility.findClosestMonsterWithinRange (:MagicQuiverTrinketEffect 71-72):
  ## squared distance against the farmer's standing position, range in pixels.
  let standingX = farmerX + 32
  let standingY = farmerY + 32
  var bestSq = range * range
  for index, target in targets:
    let dx = target.x - standingX
    let dy = target.y - standingY
    let sq = dx * dx + dy * dy
    if sq <= bestSq:
      bestSq = sq
      result = some(index)

proc velocityToward(fromX, fromY, toX, toY, speed: float32):
    tuple[x, y: float32] =
  var dx = toX - fromX
  var dy = toY - fromY
  let length = sqrt(dx * dx + dy * dy)
  if length <= 0.0'f32:
    return (x: 0.0'f32, y: 0.0'f32)
  dx /= length
  dy /= length
  (x: dx * speed, y: dy * speed)

proc tickTrinkets*(runtime: var TrinketRuntime, dtMs, farmerX, farmerY: int,
                   targets: openArray[TrinketTarget],
                   rng: var CompatRandom): seq[PlayerProjectile] =
  ## One update for the projectile trinkets.
  ##   * Magic Quiver (:60-115) resets the timer even when no monster is in
  ##     range; the arrow starts at speed 2 and accelerates to 24.
  ##   * Ice Orb (:58-88) only resets after the range check and never deals
  ##     damage: the frozen debuff sets the monster's stun time.
  case runtime.kind
  of tkMagicQuiver:
    runtime.projectileTimerMs += float32(dtMs)
    if runtime.projectileTimerMs >= runtime.projectileDelayMs:
      runtime.projectileTimerMs = 0
      let target = closestTarget(targets, farmerX, farmerY, MagicQuiverRange)
      if target.isSome:
        let t = targets[target.get]
        let originX = float32(farmerX + 32)
        let originY = float32(farmerY + 32 - 48)
        let velocity = velocityToward(originX, originY, float32(t.x),
                                      float32(t.y), 2.0'f32)
        let damage = int(rng.nextInt(int32(runtime.minDamage),
                                    int32(runtime.maxDamage + 1)))
        result.add spawnPlayerProjectile(
          ppkMagicQuiver, originX, originY, velocity.x, velocity.y,
          damage = damage, pierceLeft = 1,
          ax = velocity.x, ay = velocity.y, maxSpeed = 24.0'f32)
  of tkIceRod:
    runtime.projectileTimerMs += float32(dtMs)
    if runtime.projectileTimerMs >= runtime.projectileDelayMs:
      let target = closestTarget(targets, farmerX, farmerY, IceOrbRange)
      if target.isSome:
        let t = targets[target.get]
        let originX = float32(farmerX + 32)
        let originY = float32(farmerY + 32 - 48)
        let velocity = velocityToward(originX, originY, float32(t.x),
                                      float32(t.y), 5.0'f32)
        result.add spawnPlayerProjectile(
          ppkIceOrb, originX, originY, velocity.x, velocity.y,
          freezeMs = runtime.freezeMs, pierceLeft = 99999,
          maxDistance = 3000.0'f32, maxSpeed = 12.0'f32)
      runtime.projectileTimerMs = 0
  else:
    discard

proc onTrinketDamageDealt*(runtime: var TrinketRuntime, damage: int) =
  ## FairyBoxTrinketEffect.OnDamageMonster (:58-63).
  if runtime.kind == tkFairyBox and damage > 0:
    runtime.damageSinceLastHeal += damage

proc onTrinketDamageTaken*(runtime: var TrinketRuntime, damage: int) =
  ## FairyBoxTrinketEffect.OnReceiveDamage (:64-70).
  if runtime.kind == tkFairyBox and damage > 0:
    runtime.damageSinceLastHeal += damage

proc tickFairyHeal*(runtime: var TrinketRuntime, dtMs, health,
                    maxHealth: int, rng: var CompatRandom): int =
  ## FairyBoxTrinketEffect.Update (:73-94). The timer always advances; when it
  ## fires and the farmer is hurt, the heal is
  ## min(damage^0.33, maxHealth/10) * Power plus the +-25% jitter. The
  ## accumulated damage resets only when a heal actually happened.
  if runtime.kind != tkFairyBox:
    return 0
  runtime.healTimerMs += float32(dtMs)
  if runtime.healTimerMs < runtime.healDelayMs:
    return 0
  runtime.healTimerMs = 0
  if health >= maxHealth or runtime.damageSinceLastHeal < 0:
    return 0
  result = trinketFairyHeal(rng, runtime.damageSinceLastHeal, maxHealth,
                           float64(runtime.healPower))
  if result > 0:
    runtime.damageSinceLastHeal = 0
