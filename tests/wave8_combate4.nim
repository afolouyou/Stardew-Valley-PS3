## Wave 8 combat lane 4: trinket runtime, slingshot and player projectiles.
## Host-only, no assets required.

import std/[options, unittest]
import stardew_ps3/sim/[equipment, items, projectiles_player, rng, slingshot,
                       trinkets_runtime]

proc trinketItem(id: string, seed: int): ItemStack =
  result = initItemStack("Trinket", id, 1)
  result.contextTags = @["trinketSeed:" & $seed]

suite "wave 8 combat 4: slingshot ammo":
  test "ammo damage table matches Slingshot.GetAmmoDamage":
    check ammoDamage("(O)388") == 2
    check ammoDamage("(O)390") == 5
    check ammoDamage("(O)378") == 10
    check ammoDamage("(O)380") == 20
    check ammoDamage("(O)384") == 30
    check ammoDamage("(O)382") == 15
    check ammoDamage("(O)386") == 50
    check ammoDamage("(O)441") == 20
    check ammoDamage("(O)999") == 1

  test "collision sound and explosive flag":
    check ammoCollisionSound("(O)441", 0) == "explosion"
    check ammoCollisionSound("(O)390", -5) == "slimedead"
    check ammoCollisionSound("(O)390", 0) == "hammer"
    check ammoExplodes("(O)441")
    check not ammoExplodes("(O)390")

  test "slingshot multiplier by id":
    check slingshotMultiplier(initItemStack("Slingshot", "32", 1)) == 1.0'f32
    check slingshotMultiplier(initItemStack("Slingshot", "33", 1)) == 2.0'f32
    check slingshotMultiplier(initItemStack("Slingshot", "34", 1)) == 4.0'f32

suite "wave 8 combat 4: slingshot firing":
  test "galaxy damage is four times the basic slingshot with the same draws":
    var basicRng = initCompatRandom(77)
    var galaxyRng = initCompatRandom(77)
    let basic = slingshotDamage(initItemStack("Slingshot", "32", 1),
                                "388", basicRng)
    let galaxy = slingshotDamage(initItemStack("Slingshot", "34", 1),
                                 "388", galaxyRng)
    check galaxy == basic * 4

  test "firing consumes one ammo and spawns a projectile":
    var inventory = Inventory(slots: @[
      some(initItemStack("Slingshot", "32", 1)),
      some(initItemStack("Object", "388", 3))])
    var rng = initCompatRandom(5)
    let shot = fireSlingshot(inventory, inventory.slots[0].get(),
                             10 * 64, 10 * 64, 12, 10, rng)
    check shot.isSome
    check shot.get.kind == ppkSlingshot
    check shot.get.damage >= 1
    check inventory.slots[1].get.stack == 2

  test "last ammo empties the slot":
    var inventory = Inventory(slots: @[
      some(initItemStack("Slingshot", "32", 1)),
      some(initItemStack("Object", "390", 1))])
    var rng = initCompatRandom(5)
    check fireSlingshot(inventory, inventory.slots[0].get(),
                        0, 0, 3, 3, rng).isSome
    check inventory.slots[1].isNone

  test "no ammo means no shot and no consumption":
    var inventory = Inventory(slots: @[
      some(initItemStack("Slingshot", "32", 1))])
    var rng = initCompatRandom(5)
    check fireSlingshot(inventory, inventory.slots[0].get(),
                        0, 0, 3, 3, rng).isNone
    check inventory.slots[0].get().stack == 1

  test "isSlingshot recognises the xml type and the weapon ids":
    check isSlingshot(initItemStack("Slingshot", "32", 1))
    check isSlingshot(initItemStack("MeleeWeapon", "(W)34", 1))
    check not isSlingshot(initItemStack("MeleeWeapon", "(W)47", 1))

suite "wave 8 combat 4: player projectiles":
  test "update advances by velocity per 16 ms step":
    var projectiles = @[spawnPlayerProjectile(ppkSlingshot, 0, 0, 10, -4)]
    updatePlayerProjectiles(projectiles, 16)
    check projectiles.len == 1
    check projectiles[0].x == 10
    check projectiles[0].y == -4

  test "acceleration and speed cap":
    var projectiles = @[spawnPlayerProjectile(
      ppkMagicQuiver, 0, 0, 2, 0, ax = 2, maxSpeed = 6)]
    for _ in 0 ..< 5:
      updatePlayerProjectiles(projectiles, 16)
    check projectiles[0].vx == 6

  test "hit box overlap":
    let p = spawnPlayerProjectile(ppkSlingshot, 32, 32, 1, 0)
    check p.playerProjectileHitsBox(36, 34, 48, 32)
    check not p.playerProjectileHitsBox(64, 64, 48, 32)

  test "piercing survives until the pierce counter runs out":
    var p = spawnPlayerProjectile(ppkIceOrb, 0, 0, 1, 0, pierceLeft = 2)
    p.pierceHit()
    check p.alive
    p.pierceHit()
    check not p.alive

  test "max distance expires a projectile":
    var projectiles = @[spawnPlayerProjectile(
      ppkIceOrb, 0, 0, 10, 0, maxDistance = 30)]
    updatePlayerProjectiles(projectiles, 16)
    check projectiles.len == 1
    updatePlayerProjectiles(projectiles, 16)
    check projectiles.len == 1
    updatePlayerProjectiles(projectiles, 16)
    check projectiles.len == 0

suite "wave 8 combat 4: trinket stats":
  test "magic quiver stats stay in their documented ranges":
    for seed in [0, 1, 2, 3, 99, 12345]:
      let stats = magicQuiverStats(seed)
      check stats.minDamage >= 8
      check stats.maxDamage == stats.minDamage + 5
      check stats.delayMs >= 600

  test "ice rod stats stay in range and the perfect roll is possible":
    var sawPerfect = false
    for seed in 0 ..< 200:
      let stats = iceRodStats(seed)
      check stats.delayMs >= 3000 and stats.delayMs <= 5000
      check stats.freezeMs >= 2000 and stats.freezeMs <= 4000
      if stats.delayMs == 3000 and stats.freezeMs == 4000:
        sawPerfect = true
    check sawPerfect

  test "fairy box stats follow 5000 - num*300 and 0.7 + num*0.1":
    for seed in 0 ..< 50:
      let stats = fairyBoxStats(seed)
      check stats.healDelayMs >= 3500 and stats.healDelayMs <= 4700
      check stats.power > 0.79 and stats.power < 1.21

  test "frog variants are in 0..7":
    for seed in 0 ..< 100:
      check frogVariantFor(seed) in 0 .. 7

  test "stats are deterministic per seed":
    check magicQuiverStats(42) == magicQuiverStats(42)
    check iceRodStats(42) == iceRodStats(42)
    check fairyBoxStats(42) == fairyBoxStats(42)

suite "wave 8 combat 4: trinket ticking":
  test "magic quiver fires at the closest target inside 500 px":
    var runtime = initTrinketRuntime(trinketItem("MagicQuiver", 42))
    var rng = initCompatRandom(9)
    let targets = @[TrinketTarget(x: 100, y: 100),
                    TrinketTarget(x: 2000, y: 2000)]
    let shots = runtime.tickTrinkets(
      int(runtime.projectileDelayMs), 0, 0, targets, rng)
    check shots.len == 1
    check shots[0].kind == ppkMagicQuiver
    check shots[0].damage >= runtime.minDamage
    check shots[0].damage <= runtime.maxDamage

  test "magic quiver does not fire without a target in range":
    var runtime = initTrinketRuntime(trinketItem("MagicQuiver", 42))
    var rng = initCompatRandom(9)
    let targets = @[TrinketTarget(x: 5000, y: 5000)]
    check runtime.tickTrinkets(
      int(runtime.projectileDelayMs), 0, 0, targets, rng).len == 0

  test "ice rod fires a freezing orb within 600 px":
    var runtime = initTrinketRuntime(trinketItem("IceRod", 7))
    var rng = initCompatRandom(9)
    let targets = @[TrinketTarget(x: 300, y: 30)]
    let shots = runtime.tickTrinkets(
      int(runtime.projectileDelayMs), 0, 0, targets, rng)
    check shots.len == 1
    check shots[0].kind == ppkIceOrb
    check shots[0].freezeMs == runtime.freezeMs
    check shots[0].pierceLeft == 99999

  test "fairy box heals only after its delay and resets the damage counter":
    var runtime = initTrinketRuntime(trinketItem("FairyBox", 11))
    var rng = initCompatRandom(3)
    runtime.onTrinketDamageTaken(1_000_000)
    check runtime.tickFairyHeal(int(runtime.healDelayMs) - 1,
                                10, 1000, rng) == 0
    let heal = runtime.tickFairyHeal(1, 10, 1000, rng)
    check heal > 0
    check runtime.damageSinceLastHeal == 0

  test "frog variant reaches the runtime":
    var runtime = initTrinketRuntime(trinketItem("FrogEgg", 42))
    check runtime.kind == tkFrogEgg
    check runtime.frogVariant == frogVariantFor(42)

suite "wave 8 combat 4: ring on-kill effects":
  test "vampire and soul sapper return their flat gains":
    var state = initEquipmentState()
    state.leftRing = some(initItemStack("Object", "522", 1))
    state.rightRing = some(initItemStack("Object", "862", 1))
    var rng = initCompatRandom(4)
    let effects = state.ringSlayEffects(rng)
    check effects.healthGain == 2
    check effects.staminaGain == 4

  test "warrior ring rolls its buff against luck":
    var state = initEquipmentState()
    state.leftRing = some(initItemStack("Object", "521", 1))
    var sawBuff = false
    for seed in 0 ..< 100:
      var rng = initCompatRandom(int32(seed))
      if state.ringSlayEffects(rng, luckLevel = 5).buffs.len > 0:
        sawBuff = true
        break
    check sawBuff

  test "hot java drops are deterministic":
    var state = initEquipmentState()
    state.leftRing = some(initItemStack("Object", "860", 1))
    var first = initCompatRandom(88)
    var second = initCompatRandom(88)
    check state.ringSlayEffects(first).drops ==
          state.ringSlayEffects(second).drops

  test "combined rings expand their nested ids":
    var state = initEquipmentState()
    var combined = initItemStack("Object", "880", 1)
    combined.contextTags = @["combinedRing:522"]
    state.leftRing = some(combined)
    check state.equippedRingIds() == @["880", "522"]

suite "wave 8 combat 4: static trinket flags":
  test "basilisk paw and rainbow hair are read from equipment":
    var state = initEquipmentState()
    state.trinket = some(trinketItem("BasiliskPaw", 1))
    check state.basiliskPawEquipped()
    check not state.prismaticHair()
    state.trinket = some(trinketItem("MagicHairDye", 1))
    check state.prismaticHair()
    check not state.basiliskPawEquipped()
    state.trinket = none(ItemStack)
    check not state.prismaticHair()

  test "parrot egg extra coins are deterministic":
    var first = initCompatRandom(123)
    var second = initCompatRandom(123)
    let item = trinketItem("ParrotEgg", 31)
    check trinketParrotExtraCoins(first, item, 2_000_000) ==
          trinketParrotExtraCoins(second, item, 2_000_000)
