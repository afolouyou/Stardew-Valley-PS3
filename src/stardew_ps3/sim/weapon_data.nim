## Pure melee-weapon types and the speed/invulnerability helpers.
##
## Reference decompilation (read-only): SV/StardewValley.Tools/MeleeWeapon.cs.
## Data/Weapons is a typed table in 1.6; the content loader maps its JSON fields
## into WeaponData, and this module owns the rules that do not depend on assets.

type
  WeaponType* = enum
    ## MeleeWeapon.cs:31-37. The numeric values are the serialized `type` field.
    wtStabbingSword = 0
    wtDagger = 1
    wtClub = 2
    wtDefenseSword = 3

  WeaponData* = object
    ## Data/Weapons fields used by the MVP (WeaponDataDefinition.cs:32-75).
    itemId*: string
    name*: string
    minDamage*: int
    maxDamage*: int
    knockback*: float64
    speed*: int
    precision*: int
    defense*: int
    kind*: WeaponType
    areaOfEffect*: int
    critChance*: float64
    critMultiplier*: float64
    canBeLostOnDeath*: bool
    spriteIndex*: int
    texture*: string

const
  DefaultSpeed* = 400              ## MeleeWeapon.cs:21
  MillisecondsPerSpeedPoint* = 40  ## MeleeWeapon.cs:22
  BaseClubSpeed* = -8             ## MeleeWeapon.cs:23
  DaggerCooldownMs* = 3000        ## MeleeWeapon.cs:24
  ClubCooldownMs* = 6000          ## MeleeWeapon.cs:25

proc normalizeWeaponType*(raw: int): WeaponType =
  ## MeleeWeapon load: `type 0` is rewritten to `3` (MeleeWeapon.cs:143-161).
  if raw == 0:
    wtDefenseSword
  else:
    case raw
    of 1: wtDagger
    of 2: wtClub
    else: wtDefenseSword

proc defaultKnockback*(kind: WeaponType): float64 =
  ## MeleeWeapon.cs:678-690: dagger 0.5, sword 1.0, club 1.5.
  case kind
  of wtDagger: 0.5
  of wtClub: 1.5
  else: 1.0

proc swipeSpeedMs*(weapon: WeaponData): float64 =
  ## MeleeWeapon.cs:1246-1253 with no buffs: 400 - speed*40, then divided by
  ## 8 (sword), 5 (club) or 4 (dagger). The club also carries baseClubSpeed -8.
  var speed = weapon.speed
  if weapon.kind == wtClub:
    speed += BaseClubSpeed
  let raw = DefaultSpeed - speed * MillisecondsPerSpeedPoint
  result = float64(raw)
  case weapon.kind
  of wtDagger: result /= 4.0
  of wtClub: result /= 5.0
  else: result /= 8.0

proc swingCooldownMs*(kind: WeaponType): int =
  ## Dagger and club have their own cooldowns (MeleeWeapon.cs:24-25); swords
  ## use the animation length instead.
  case kind
  of wtDagger: DaggerCooldownMs
  of wtClub: ClubCooldownMs
  else: 0

proc invulnerabilityMs*(kind: WeaponType): int =
  ## GameLocation.damageMonster sets 450/(dagger ? 3 : 2) (GameLocation.cs:
  ## 4780-4783): 225 ms for sword/club, 150 ms for a dagger.
  if kind == wtDagger: 150 else: 225
