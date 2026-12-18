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

  MonsterState* = object
    kind*: MonsterKind
    dataName*: string
    positionX*, positionY*: float32
    velocityX*, velocityY*: float32
    health*, maxHealth*: int
    damageToFarmer*: int
    resilience*: int
    speed*: int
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

const
  MonsterBoxWidth* = 48
  MonsterBoxHeight* = 32
  SlimeJumpIntervalMs* = 800      ## GreenSlime readyToJump (:973-989)
  DuggyEmergeMs* = 400           ## 4 frames * 100 ms (Duggy.cs:145)
  DuggyExposedMs* = 880         ## 4 frames * 220 ms (Duggy.cs:154)
  DuggyBurrowMs* = 400
  RockGolemEmergeMs* = 600       ## 8 frames * 75 ms (RockGolem.cs:245)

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
  ## Starts the short corpse fade. The regular mine host removes a dead monster
  ## from its list immediately (GameLocation.removeMonster), so this stays a
  ## presentation helper for scenes that keep a corpse list.
  if monster.deathMs <= 0:
    monster.deathMs = MonsterDeathMs

proc beginAttack*(monster: var MonsterState) =
  ## Holds the attack row for one four-frame cycle.
  monster.attackMs = MonsterFrameMs * 4

proc animState*(monster: MonsterState): MonsterAnimState =
  if monster.isDead: masDeath
  elif monster.attackMs > 0: masAttack
  elif monster.invincibleMs > 0: masFlash
  else: masWalk

proc updateMonster*(monster: var MonsterState, dtMs, playerX, playerY: int,
                    rng: var CompatRandom) =
  ## One fixed-step update. Invincibility and stun always tick (Monster.cs:
  ## 688-718); the per-kind behaviour only runs while not stunned.
  monster.animMs += dtMs
  if monster.attackMs > 0:
    monster.attackMs = max(0, monster.attackMs - dtMs)
  if monster.deathMs > 0:
    monster.deathMs = max(1, monster.deathMs - dtMs)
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
  of mkBlueSquid, mkDustSpirit, mkGhost, mkSquidKid, mkLeaper:
    # Gliders / flying chargers: straight chase while the player is in range
    # (Monster.cs:637-670 keeps the moveTowardPlayerThreshold gate).
    if withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkSkeleton, mkMetalHead, mkShadowBrute, mkShadowShaman:
    # Ground chasers. Their projectiles/auras are separate systems and stay
    # out of this wave; the body still closes in and deals contact damage.
    if withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)
  of mkLavaCrab:
    # Same shell rule as RockCrab (RockCrab.cs:96-121); Lava Crab is the lava
    # area variant (MineShaft.cs:4212).
    if monster.shelled and distance <= 4 * 64.0:
      monster.shelled = false
    if not monster.shelled and withinThreshold:
      monster.moveToward(playerX, playerY, dtMs)

