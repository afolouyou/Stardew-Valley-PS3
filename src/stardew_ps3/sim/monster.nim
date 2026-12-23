## Pure monster state and the MVP mine AI.
##
## Reference decompilation (read-only):
##   SV/StardewValley.Monsters/Monster.cs      base update/AI (:637-740)
##   SV/StardewValley.Monsters/GreenSlime.cs   jump/contact (:466-478, :972-1030)
##   SV/StardewValley.Monsters/Bat.cs           glider chase (:524-560)
##   SV/StardewValley.Monsters/Duggy.cs         burrow/emerge (:118-170)
##   SV/StardewValley.Monsters/Bug.cs           straight walk (:35-57)
##   SV/StardewValley.Monsters/Grub.cs          pupate -> Fly (:141-250)
##   SV/StardewValley.Monsters/RockCrab.cs      shell (:96-121)
##   SV/StardewValley.Monsters/RockGolem.cs     disguise (:230-260)
##
## This module does not touch a map: the host integration supplies collision
## when it moves the returned position. Keeping map data out lets host tests
## exercise every timer with plain coordinates.

import std/[math]
import ./[mine_monsters, monster_data, monster_sprite, rng]

type
  DuggyPhase* = enum
    dpBuried
    dpEmerging
    dpExposed
    dpBurrowing

  MonsterProjectileKind* = enum
    mpkBasic    ## BasicProjectile: plain damage
    mpkDebuff   ## DebuffingProjectile: damage plus a debuff id

  MonsterProjectile* = object
    ## One monster projectile in flight. Pure data: the host owns the list,
    ## advances it with updateProjectiles and applies the farmer damage. Speed
    ## components are pixels per 16 ms tick, matching moveToward's unit.
    kind*: MonsterProjectileKind
    x*, y*: float32
    vx*, vy*: float32
    damage*: int
    debuffId*: string
    maxDistance*: float32
    traveled*: float32
    height*: float32
    alive*: bool

  MonsterState* = object
    kind*: MonsterKind
    dataName*: string
    positionX*, positionY*: float32
    velocityX*, velocityY*: float32
    health*, maxHealth*: int
    damageToFarmer*: int
    resilience*: int
    speed*: int
    ## Monster.Slipperiness (Monster.cs:215-224). Base NetInt default is 2
    ## (:89); -1 means the monster is not knocked back (GameLocation.cs:4698).
    slipperiness*: int
    missChance*: float64
    moveTowardPlayerThreshold*: int
    experience*: int
    drops*: seq[MonsterDrop]
    invincibleMs*: int
    stunMs*: int
    hidden*: bool
    seenPlayer*: bool
    aiTimerMs*: int
    jumpTimerMs*: int
    duggyPhase*: DuggyPhase
    duggyTimerMs*: int
    shelled*: bool
    shellHealth*: int
    pupating*: bool
    pupateTimerMs*: int
    ## Presentation-facing timers. They never feed gameplay decisions, so the
    ## host tests can drive them with a plain integer just like the AI timers.
    animMs*: int
    attackMs*: int
    deathMs*: int
    ## Ranged / special-attack state shared by the shooting kinds.
    spottedPlayer*: bool
    shotCooldownMs*: int
    castMs*: int
    ## Leaper's leap interpolation (Leaper.cs:11-19,168-235).
    leapMs*: int
    leapStartX*, leapStartY*, leapEndX*, leapEndY*: float32
    ## Dust Spirit charge (DustSpirit.cs:132-202).
    charging*: bool

const
  MonsterBoxWidth* = 48
  MonsterBoxHeight* = 32
  SlimeJumpIntervalMs* = 800      ## GreenSlime readyToJump (:973-989)
  DuggyEmergeMs* = 400           ## 4 frames * 100 ms (Duggy.cs:145)
  DuggyExposedMs* = 880         ## 4 frames * 220 ms (Duggy.cs:154)
  DuggyBurrowMs* = 400
  RockGolemEmergeMs* = 600       ## 8 frames * 75 ms (RockGolem.cs:245)
  ShadowShamanCastMs* = 500      ## coolDown set when casting starts (ShadowShaman.cs:275)
  ShadowShamanCooldownMs* = 1500 ## coolDown after the spell resolves (:230)
  ShadowShamanProjectileDamage* = 7 ## DebuffingProjectile("14", 7, ...) (:192)
  ShadowShamanProjectileSpeed* = 4
  SkeletonThrowMs* = 600         ## 4 frames * 150 ms (Skeleton.cs:196)
  SkeletonProjectileSpeed* = 4   ## BasicProjectile(damage, 4, ...) (:214)
  SquidKidFireballDamage* = 15   ## BasicProjectile(15, 10, ...) (SquidKid.cs:233)
  SquidKidFireballSpeed* = 10
  LeaperLeapMs* = 750           ## leapDuration 0.75 s (Leaper.cs:11)
  MonsterProjectileMaxDistance* = 640 ## 10 tiles
  MonsterProjectileHeight* = 8

proc monsterBox*(monster: MonsterState): tuple[x, y, w, h: int] =
  ## MVP collision box: the vanilla monster bounding box varies per sprite, so
  ## the port uses one farmer-sized box anchored at the monster position.
  (x: int(monster.positionX), y: int(monster.positionY),
   w: MonsterBoxWidth, h: MonsterBoxHeight)

proc center*(monster: MonsterState): tuple[x, y: int] =
  let box = monster.monsterBox
  (x: box.x + box.w div 2, y: box.y + box.h div 2)

proc distanceToPlayer*(monster: MonsterState, playerX, playerY: int): float64 =
  let c = monster.center
  sqrt(float64((c.x - playerX) * (c.x - playerX) +
               (c.y - playerY) * (c.y - playerY)))

proc overlapsFarmer*(monster: MonsterState, farmerX, farmerY: int): bool =
  ## Farmer bounding box is 48x32 at the farmer position (collision.nim's
  ## FarmerBoxWidth/Height).
  let box = monster.monsterBox
  box.x < farmerX + 48 and box.x + box.w > farmerX and
    box.y < farmerY + 32 and box.y + box.h > farmerY

proc initMonster*(kind: MonsterKind, data: MonsterData, level, tileX, tileY: int,
                  rng: var CompatRandom): MonsterState =
  ## Builds the runtime state a mine spawn needs. Constructor side effects that
  ## only change art/colour draws are omitted; the stat-affecting subset is
  ## documented per kind below.
  result.kind = kind
  result.dataName = monsterDataName(kind, level)
  result.positionX = float32(tileX * 64)
  result.positionY = float32(tileY * 64)
  result.health = data.health
  result.maxHealth = data.health
  result.damageToFarmer = data.damageToFarmer
  result.resilience = data.resilience
  result.speed = data.speed
  # Monster.slipperiness starts at 2 (Monster.cs:89). Per-kind constructor
  # overrides are not modelled yet; the armored Bug's -1 (Bug.cs:51) is the
  # only value combat treats specially, and the host can set the field.
  result.slipperiness = 2
  result.missChance = data.missChance
  result.moveTowardPlayerThreshold = data.moveTowardPlayerThreshold
  result.experience = data.experience
  result.drops = data.drops
  case kind
  of mkGreenSlime:
    # GreenSlime.cs:134, :142-148, :223-227: cute slimes are tougher, and the
    # special 1% slime triples HP and doubles contact damage. The colour and
    # flip draws in the constructor are art-only and omitted.
    let cute = rng.nextDouble() < 0.49
    let special = rng.nextDouble() < 0.01 and level mod 5 notin {0, 1}
    if special:
      result.health *= 3
      result.maxHealth *= 3
      result.damageToFarmer *= 2
    if cute:
      result.health += result.health div 4
      result.maxHealth += result.maxHealth div 4
      inc result.damageToFarmer
    result.jumpTimerMs = SlimeJumpIntervalMs
  of mkDuggy:
    # Duggy.cs:18-32: buried and harmless until the player is on top of it.
    result.hidden = true
    result.damageToFarmer = 0
    result.duggyPhase = dpBuried
  of mkRockCrab, mkLavaCrab:
    # RockCrab.cs:19, :96-121: a five-hit shell; the pickaxe breaks it.
    result.shelled = true
    result.shellHealth = 5
  of mkRockGolem:
    # RockGolem.cs:34-40: disguised and still until it sees the player.
    result.seenPlayer = false
    result.aiTimerMs = RockGolemEmergeMs
  of mkGrub:
    result.pupating = false
  of mkLeaper:
    # Leaper.cs:32: nextLeap starts at 1-1.5 s. A fixed value avoids consuming
    # an extra RNG draw and shifting every later spawn.
    result.shotCooldownMs = 1000
  else:
    discard

proc slimeAppliesDebuff*(rng: var CompatRandom): bool =
  ## GreenSlime.onDealContactDamage (GreenSlime.cs:471-478): 30% chance to
  ## apply buff 13 (slimed) when the farmer is not immune. Rings/immunity are
  ## out of the MVP, so only the chance draw remains.
  rng.nextDouble() < 0.3

proc setInvincible*(monster: var MonsterState, ms: int) =
  ## Monster.setInvincibleCountdown (Monster.cs:374-379).
  monster.invincibleMs = max(monster.invincibleMs, ms)

proc isInvincible*(monster: MonsterState): bool =
  monster.invincibleMs > 0

proc moveToward*(monster: var MonsterState, targetX, targetY: int,
                 dtMs: int) =
  let c = monster.center
  var dx = float32(targetX - c.x)
  var dy = float32(targetY - c.y)
  let length = sqrt(dx * dx + dy * dy)
  if length <= 0.0'f32:
    return
  dx /= length
  dy /= length
  let step = float32(monster.speed) * float32(dtMs) / 16.0'f32
  monster.positionX += dx * step
  monster.positionY += dy * step

proc awayVector(rng: var CompatRandom, monster: MonsterState,
                playerX, playerY: int): tuple[x, y: float32] =
  ## Local copy of the away trajectory without importing combat (combat
  ## imports items/weapon_data, not monster state). Same jitter draw order.
  let c = monster.center
  var x = float32(-(playerX - c.x))
  var y = float32(playerY - c.y)
  let length = sqrt(x * x + y * y)
  if length > 0:
    x /= length
    y /= length
  x *= float32(50 + int(rng.nextInt(-20, 20)))
  y *= float32(50 + int(rng.nextInt(-20, 20)))
  (x: x, y: y)

proc isDead*(monster: MonsterState): bool =
  monster.health <= 0 or monster.deathMs > 0

proc beginDeath*(monster: var MonsterState) =
  ## Starts the short corpse fade. A dying monster stops moving and stops
  ## dealing contact damage, but stays in the list until deathMs runs out so the
  ## renderer can fade it (Monster.cs's death shake/fade, GameLocation removes it
  ## afterwards).
  if monster.deathMs <= 0:
    monster.deathMs = MonsterDeathMs
    monster.damageToFarmer = 0
    monster.velocityX = 0
    monster.velocityY = 0
    monster.charging = false

proc velocityToward(fromX, fromY, toX, toY: float32,
                    speed: float32): tuple[x, y: float32] =
  var dx = toX - fromX
  var dy = toY - fromY
  let length = sqrt(dx * dx + dy * dy)
  if length <= 0.0'f32:
    return (x: 0.0'f32, y: 0.0'f32)
  dx /= length
  dy /= length
  (x: dx * speed, y: dy * speed)

proc shoot*(projectiles: var seq[MonsterProjectile], monster: MonsterState,
            playerX, playerY: int, damage, speed: int,
            kind = mpkBasic, debuffId = "",
            maxDistance = MonsterProjectileMaxDistance,
            height = 0) =
  ## Spawns one projectile from the monster centre toward the farmer. The
  ## per-class call sites pass their own damage/speed/debuff constants.
  let c = monster.center
  let velocity = velocityToward(float32(c.x), float32(c.y),
                                float32(playerX), float32(playerY),
                                float32(speed))
  if velocity.x == 0.0'f32 and velocity.y == 0.0'f32:
    return
  projectiles.add MonsterProjectile(
    kind: kind, x: float32(c.x), y: float32(c.y),
    vx: velocity.x, vy: velocity.y, damage: damage, debuffId: debuffId,
    maxDistance: float32(maxDistance), height: float32(height), alive: true)

proc updateProjectiles*(projectiles: var seq[MonsterProjectile], dtMs: int) =
  ## Advances every projectile and drops the ones past their travel limit.
  ## Pure: no map collision, because the mine floor's map lives in the host.
  let step = float32(dtMs) / 16.0'f32
  var index = 0
  while index < projectiles.len:
    var p = projectiles[index]
    if not p.alive:
      projectiles.delete(index)
      continue
    p.x += p.vx * step
    p.y += p.vy * step
    p.traveled += sqrt(p.vx * p.vx + p.vy * p.vy) * step
    if p.traveled >= p.maxDistance:
      p.alive = false
    projectiles[index] = p
    if not p.alive:
      projectiles.delete(index)
    else:
      inc index

proc projectileHitsFarmer*(p: MonsterProjectile, farmerX, farmerY: int,
                           width = 48, height = 32): bool =
  ## Farmer bounding box is 48x32 at the farmer position
  ## (Farmer.cs:5933-5941); the projectile is an 8x8 point box.
  let px = int(p.x)
  let py = int(p.y)
  px < farmerX + width and px + 8 > farmerX and
    py < farmerY + height and py + 8 > farmerY

proc beginAttack*(monster: var MonsterState) =
  ## Holds the attack row for one four-frame cycle.
  monster.attackMs = MonsterFrameMs * 4

proc animState*(monster: MonsterState): MonsterAnimState =
  if monster.isDead: masDeath
  elif monster.attackMs > 0: masAttack
  elif monster.invincibleMs > 0: masFlash
  else: masWalk

proc updateMonster*(monster: var MonsterState, dtMs, playerX, playerY: int,
                    rng: var CompatRandom,
                    projectiles: var seq[MonsterProjectile]) =
  ## One fixed-step update. Invincibility and stun always tick (Monster.cs:
  ## 688-718); the per-kind behaviour only runs while not stunned. Ranged
  ## kinds append to `projectiles`, which the host owns and advances with
  ## updateProjectiles.
  monster.animMs += dtMs
  if monster.attackMs > 0:
    monster.attackMs = max(0, monster.attackMs - dtMs)
  if monster.health <= 0 or monster.deathMs > 0:
    if monster.deathMs > 0:
      monster.deathMs = max(0, monster.deathMs - dtMs)
    return
  if monster.invincibleMs > 0:
    monster.invincibleMs = max(0, monster.invincibleMs - dtMs)
  if monster.stunMs > 0:
    monster.stunMs = max(0, monster.stunMs - dtMs)
    return
  let distance = monster.distanceToPlayer(playerX, playerY)
  let withinThreshold = monster.moveTowardPlayerThreshold == -1 or
    distance <= float64(monster.moveTowardPlayerThreshold * 64)
  case monster.kind
  of mkGreenSlime:
    # GreenSlime.cs:973-989: a jump is a 800 ms wind-up, then a trajectory
    # toward the player (the away vector is negated and halved).
    if monster.jumpTimerMs > 0:
      monster.jumpTimerMs -= dtMs
      if monster.jumpTimerMs <= 0:
        let away = awayVector(rng, monster, playerX, playerY)
        monster.velocityX = -away.x / 2.0'f32
        monster.velocityY = -away.y / 2.0'f32
        monster.jumpTimerMs = SlimeJumpIntervalMs
    monster.positionX += monster.velocityX * float32(dtMs) / 16.0'f32
    monster.positionY += monster.velocityY * float32(dtMs) / 16.0'f32
    monster.velocityX *= 0.92'f32
    monster.velocityY *= 0.92'f32
  of mkBat:
    # Bat is a glider: it ignores obstacles and chases in a straight line.
    if withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkDuggy:
    # Duggy.cs:118-170: hidden -> emerge (400 ms) -> exposed (880 ms, contact
    # damage 8) -> burrow (400 ms) -> hidden again.
    case monster.duggyPhase
    of dpBuried:
      if distance <= 128.0:
        monster.hidden = false
        monster.duggyPhase = dpEmerging
        monster.duggyTimerMs = DuggyEmergeMs
    of dpEmerging:
      monster.duggyTimerMs -= dtMs
      if monster.duggyTimerMs <= 0:
        monster.duggyPhase = dpExposed
        monster.duggyTimerMs = DuggyExposedMs
        monster.damageToFarmer = 8
    of dpExposed:
      monster.duggyTimerMs -= dtMs
      if monster.duggyTimerMs <= 0:
        monster.duggyPhase = dpBurrowing
        monster.duggyTimerMs = DuggyBurrowMs
        monster.damageToFarmer = 0
    of dpBurrowing:
      monster.duggyTimerMs -= dtMs
      if monster.duggyTimerMs <= 0:
        monster.duggyPhase = dpBuried
        monster.hidden = true
  of mkBug:
    # Bug.cs:35-57: straight-line walk; the host collision bounces it.
    if monster.velocityX == 0 and monster.velocityY == 0:
      monster.velocityX = float32(monster.speed)
    monster.positionX += monster.velocityX * float32(dtMs) / 16.0'f32
    monster.positionY += monster.velocityY * float32(dtMs) / 16.0'f32
  of mkGrub:
    # Grub.cs:141-250: below 8 HP it pupates, then becomes a Fly on the same
    # floor. The port keeps the health it had; Fly's own data would be applied
    # by a future full constructor.
    if not monster.pupating and monster.health <= 8:
      monster.pupating = true
      monster.pupateTimerMs = 500
    elif monster.pupating:
      monster.pupateTimerMs -= dtMs
      if monster.pupateTimerMs <= 0:
        monster.kind = mkFly
        monster.dataName = "Fly"
        monster.pupating = false
        monster.maxHealth = max(monster.maxHealth, 66)  # Fly.cs:64-66
        monster.health = monster.maxHealth
        monster.damageToFarmer = 12
    elif withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkFly:
    if withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkRockCrab:
    # RockCrab.cs: the crab stays disguised until the player is close.
    if monster.shelled and distance <= 4 * 64.0:
      monster.shelled = false
    if not monster.shelled and withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkRockGolem:
    # RockGolem.cs:230-260: waits for the player, emerges for 600 ms, then
    # walks slowly.
    if not monster.seenPlayer:
      if withinThreshold:
        monster.seenPlayer = true
    elif monster.aiTimerMs > 0:
      monster.aiTimerMs -= dtMs
    elif withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkBlueSquid, mkGhost:
    # Gliders: straight chase while the player is in range (Monster.cs:
    # 637-670 keeps the moveTowardPlayerThreshold gate).
    if withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkDustSpirit:
    # DustSpirit.cs:132-202: it bounces around until it sees the farmer, then
    # accelerates into a charge capped at 5 px/tick. Destroying adjacent
    # stones on a hop is a map action and stays in the host.
    if not monster.charging:
      if monster.spottedPlayer:
        monster.charging = true
      elif distance <= 8 * 64.0:
        monster.spottedPlayer = true
    if monster.charging:
      let c = monster.center
      let step = float32(dtMs) / 150.0'f32
      monster.velocityX += float32(playerX - c.x) / max(1.0'f32,
        sqrt(float32((playerX - c.x) * (playerX - c.x) +
                     (playerY - c.y) * (playerY - c.y)))) * step
      monster.velocityY += float32(playerY - c.y) / max(1.0'f32,
        sqrt(float32((playerX - c.x) * (playerX - c.x) +
                     (playerY - c.y) * (playerY - c.y)))) * step
      monster.velocityX = clamp(monster.velocityX, -5.0'f32, 5.0'f32)
      monster.velocityY = clamp(monster.velocityY, -5.0'f32, 5.0'f32)
      monster.positionX += monster.velocityX * float32(dtMs) / 16.0'f32
      monster.positionY += monster.velocityY * float32(dtMs) / 16.0'f32
      if rng.nextDouble() < 0.0001:      # DustSpirit.cs:170
        monster.charging = false
        monster.spottedPlayer = false
  of mkSquidKid:
    # SquidKid.cs:185-250: face the player, then every 1.2-3.5 s a 1% roll
    # launches a 15-damage fireball at speed 10.
    if monster.shotCooldownMs > 0:
      monster.shotCooldownMs -= dtMs
    if withinThreshold and monster.shotCooldownMs <= 0 and
       rng.nextDouble() < 0.01:
      shoot(projectiles, monster, playerX, playerY, SquidKidFireballDamage,
                    SquidKidFireballSpeed, maxDistance = 64 * 10,
                    height = 48)
      monster.shotCooldownMs = int(rng.nextInt(1200, 3500))
    elif withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkLeaper:
    # Leaper.cs:168-235: interpolates a 750 ms leap to a point near the
    # farmer, then rests 0.6-1.5 s.
    if monster.leapMs > 0:
      monster.leapMs -= dtMs
      let progress = 1.0'f32 -
        float32(max(0, monster.leapMs)) / float32(LeaperLeapMs)
      monster.positionX = monster.leapStartX +
        (monster.leapEndX - monster.leapStartX) * progress
      monster.positionY = monster.leapStartY +
        (monster.leapEndY - monster.leapStartY) * progress
      if monster.leapMs <= 0:
        monster.shotCooldownMs = int(rng.nextInt(600, 1500))
    elif monster.shotCooldownMs > 0:
      monster.shotCooldownMs -= dtMs
    elif withinThreshold:
      monster.leapMs = LeaperLeapMs
      monster.leapStartX = monster.positionX
      monster.leapStartY = monster.positionY
      monster.leapEndX = float32(playerX + int(rng.nextInt(-64, 64)))
      monster.leapEndY = float32(playerY + int(rng.nextInt(-64, 64)))
    else:
      monster.moveToward(playerX, playerY, dtMs)
  of mkSkeleton:
    # Skeleton.cs:167-245: line-of-sight spot, then a 600 ms wind-up before
    # throwing a bone (Skeleton Warrior/mage throws a flame spell instead).
    let isMage = monster.dataName == "Skeleton Warrior"
    if distance <= 8 * 64.0:
      monster.spottedPlayer = true
    if monster.castMs > 0:
      monster.castMs -= dtMs
      if monster.castMs <= 0:
        if isMage:
          shoot(projectiles, monster, playerX, playerY,
                        monster.damageToFarmer * 2, 9, mpkDebuff, "19")
        else:
          shoot(projectiles, monster, playerX, playerY,
                        monster.damageToFarmer, SkeletonProjectileSpeed)
    elif monster.spottedPlayer and
         rng.nextDouble() < (if isMage: 0.009 else: 0.003):
      monster.castMs = SkeletonThrowMs
    elif withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkShadowShaman:
    # ShadowShaman.cs:159-290: spots the farmer, casts for 500 ms, then either
    # lobs a debuff projectile (60%) or heals. The multi-monster heal target
    # selection is simplified to self-healing because updateMonster only sees
    # one monster (documented divergence).
    if distance <= 8 * 64.0:
      monster.spottedPlayer = true
    if monster.castMs > 0:
      monster.castMs -= dtMs
      if monster.castMs <= 0:
        if rng.nextDouble() < 0.6:
          shoot(projectiles, monster, playerX, playerY,
                        ShadowShamanProjectileDamage,
                        ShadowShamanProjectileSpeed, mpkDebuff, "14")
        else:
          monster.health = min(monster.maxHealth, monster.health + 60)
        monster.shotCooldownMs = ShadowShamanCooldownMs
    else:
      if monster.shotCooldownMs > 0:
        monster.shotCooldownMs -= dtMs
      elif monster.spottedPlayer and rng.nextDouble() < 0.02:
        monster.castMs = ShadowShamanCastMs
        monster.shotCooldownMs = ShadowShamanCastMs
      elif withinThreshold:
        monster.moveToward(playerX, playerY, dtMs)
  of mkMetalHead, mkShadowBrute:
    # Ground chasers (MetalHead.cs, ShadowBrute.cs).
    if withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkLavaCrab:
    # Same shell rule as RockCrab (RockCrab.cs:96-121); Lava Crab is the lava
    # area variant (MineShaft.cs:4212).
    if monster.shelled and distance <= 4 * 64.0:
      monster.shelled = false
    if not monster.shelled and withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)

proc updateMonster*(monster: var MonsterState, dtMs, playerX, playerY: int,
                    rng: var CompatRandom) =
  ## Convenience overload for callers that do not track projectiles (previews
  ## and unit tests). Ranged monsters still run their timers, but the spawned
  ## projectiles go to a local sequence and are dropped.
  var dropped: seq[MonsterProjectile]
  updateMonster(monster, dtMs, playerX, playerY, rng, dropped)

