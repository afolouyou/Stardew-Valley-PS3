## Slingshot firing rules and ammunition table.
##
## Reference decompilation (read-only):
##   SV/StardewValley.Tools/Slingshot.cs
##     ammo damage    :169-183
##     collision sound:187-199
##     collision logic:202-209
##     PerformFire    :120-167
##     shoot origin   :212-224
##
## Pure module: no map, host or render imports. The host supplies the farmer
## position, the aimed tile and the shared CompatRandom, then owns the spawned
## PlayerProjectile list. Ammunition is modelled the way sim/fishing_flow.nim
## models rod attachments: the port has no attachment menu, so the first
## matching ammo stack in the inventory stands in for Slingshot.attachments[0]
## and is consumed on fire (Slingshot.cs:134-138).

import std/[math, options, strutils]
import ./[items, projectiles_player, rng]

const
  SlingshotBasicDamage* = 5   ## Slingshot.basicDamage (Slingshot.cs:15)
  SlingshotBasicId* = "32"
  SlingshotMasterId* = "33"
  SlingshotGalaxyId* = "34"
  SlingshotDrawBackSoundThreshold* = 8

proc unqualifiedId(itemId: string): string =
  ## "(O)388" -> "388", "(W)32" -> "32".
  result = itemId
  if result.startsWith("("):
    let close = result.find(')')
    if close >= 0:
      result = result[close + 1 .. ^1]

proc isSlingshot*(item: ItemStack): bool =
  ## Slingshot is a Tool of type "(W)" (Slingshot.cs:18, :64-91). The XML
  ## xsi:type is "Slingshot"; hand-written fixtures may only carry the id.
  if item.itemType == "Slingshot":
    return true
  unqualifiedId(item.itemId) in [SlingshotBasicId, SlingshotMasterId,
                                 SlingshotGalaxyId] and
    (item.itemType == "MeleeWeapon" or item.itemType == "Slingshot" or
     item.itemId.startsWith("(W)"))

proc slingshotMultiplier*(item: ItemStack): float32 =
  ## PerformFire's `num` (Slingshot.cs:145-148): 1 for the basic slingshot,
  ## 2 for the master and 4 for the galaxy one.
  case unqualifiedId(item.itemId)
  of SlingshotMasterId: 2.0'f32
  of SlingshotGalaxyId: 4.0'f32
  else: 1.0'f32

proc ammoDamage*(itemId: string): int =
  ## Slingshot.GetAmmoDamage (Slingshot.cs:169-183). Anything else is 1.
  case unqualifiedId(itemId)
  of "388": 2
  of "390": 5
  of "378": 10
  of "380": 20
  of "384": 30
  of "382": 15
  of "386": 50
  of "441": 20
  else: 1

proc ammoCollisionSound*(itemId: string, category: int): string =
  ## Slingshot.GetAmmoCollisionSound (Slingshot.cs:187-199).
  if unqualifiedId(itemId) == "441":
    return "explosion"
  if category == -5:
    return "slimedead"
  "hammer"

proc ammoExplodes*(itemId: string): bool =
  ## GetAmmoCollisionBehavior: only (O)441 is explodeOnImpact
  ## (Slingshot.cs:202-209).
  unqualifiedId(itemId) == "441"

proc isSlingshotAmmo*(item: ItemStack): bool =
  ## Ammunition candidates. Vanilla accepts any Object in the attachment
  ## slot; without an attachment UI the port restricts the automatic pick to
  ## the eight known ammo ids plus monster-loot Objects (category -5), so a
  ## valuable inventory item is never eaten by accident.
  if item.itemType != "Object":
    return false
  unqualifiedId(item.itemId) in
    ["388", "390", "378", "380", "384", "382", "386", "441"] or
    item.category == -5

proc findSlingshotAmmo*(inventory: Inventory): Option[int] =
  ## Slot index of the first ammo stack, or none.
  for index, slot in inventory.slots:
    if slot.isSome and isSlingshotAmmo(slot.get):
      return some(index)

proc shootOriginX*(farmerX: int): float32 = float32(farmerX)
proc shootOriginY*(farmerY: int): float32 = float32(farmerY - 40)
  ## Farmer.getStandingPosition() = position + (32, 32); PerformFire subtracts
  ## (32, 32) and AdjustForHeight subtracts another 32 + 8
  ## (Slingshot.cs:126-128, :212-224).

proc velocityToward(fromX, fromY, toX, toY, speed: float32):
    tuple[x, y: float32] =
  ## Utility.getVelocityTowardPoint (Utility.cs:7131-7140).
  var dx = toX - fromX
  var dy = toY - fromY
  let length = sqrt(dx * dx + dy * dy)
  if length <= 0.0'f32:
    return (x: 0.0'f32, y: 0.0'f32)
  dx /= length
  dy /= length
  (x: dx * speed, y: dy * speed)

proc slingshotDamage*(slingshot: ItemStack, ammoId: string,
                      rng: var CompatRandom,
                      attackMultiplier = 0.0'f32): int =
  ## PerformFire's damage expression (Slingshot.cs:152-154):
  ##   (int)(num * (float)(ammoDamage + random.Next(-(ammoDamage/2), ammoDamage+2))
  ##         * (1f + who.buffs.AttackMultiplier))
  ## Draw order: the -ammo/2..ammo+2 roll is the first draw, then the
  ## velocity-speed roll (15 + Next(4, 6)) happens in the caller.
  let ammo = ammoDamage(ammoId)
  let rolled = ammo + int(rng.nextInt(int32(-(ammo div 2)),
                                     int32(ammo + 2)))
  int(float32(rolled) * slingshotMultiplier(slingshot) *
      (1.0'f32 + attackMultiplier))

proc consumeAmmo*(inventory: var Inventory, slot: int): Option[ItemStack] =
  ## Slingshot.cs:134-138: ConsumeStack(1); the attachment empties when the
  ## stack runs out. Returns the ammo that was fired.
  if slot < 0 or slot >= inventory.slots.len or inventory.slots[slot].isNone:
    return none(ItemStack)
  var ammo = inventory.slots[slot].get
  result = some(ammo)
  dec ammo.stack
  inventory.slots[slot] =
    if ammo.stack <= 0: none(ItemStack) else: some(ammo)

proc fireSlingshot*(inventory: var Inventory, slingshot: ItemStack,
                    farmerX, farmerY, targetTileX, targetTileY: int,
                    rng: var CompatRandom,
                    attackMultiplier = 0.0'f32,
                    weaponSpeedMultiplier = 0.0'f32): Option[PlayerProjectile] =
  ## One PerformFire. Returns the spawned projectile, or none when there is no
  ## ammo. The damage roll and the speed roll consume the shared stream in
  ## vanilla order (Slingshot.cs:152-159).
  let ammoSlot = inventory.findSlingshotAmmo()
  if ammoSlot.isNone:
    return none(PlayerProjectile)
  let ammoOpt = inventory.slots[ammoSlot.get]
  if ammoOpt.isNone:
    return none(PlayerProjectile)
  let ammoId = ammoOpt.get.itemId
  let category = ammoOpt.get.category
  let damage = slingshotDamage(slingshot, ammoId, rng, attackMultiplier)
  let speed = float32(15 + int(rng.nextInt(4, 6))) *
              (1.0'f32 + weaponSpeedMultiplier)
  let originX = shootOriginX(farmerX)
  let originY = shootOriginY(farmerY)
  let targetX = float32(targetTileX * 64 + 32)
  let targetY = float32(targetTileY * 64 + 32)
  let velocity = velocityToward(originX, originY, targetX, targetY, speed)
  if velocity.x == 0.0'f32 and velocity.y == 0.0'f32:
    return none(PlayerProjectile)
  discard inventory.consumeAmmo(ammoSlot.get)
  some(spawnPlayerProjectile(
    ppkSlingshot, originX, originY, velocity.x, velocity.y,
    damage = max(1, damage),
    pierceLeft = 1,
    maxDistance = -1.0'f32,
    explosive = ammoExplodes(ammoId)))
