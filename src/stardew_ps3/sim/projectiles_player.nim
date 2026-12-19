## Player-owned projectiles: slingshot shots and the trinket projectiles
## (Magic Quiver arrow, Ice Orb).
##
## Reference decompilation (read-only):
##   SV/StardewValley.Projectiles/Projectile.cs       base physics (:15-549)
##   SV/StardewValley.Projectiles/BasicProjectile.cs  collision/damage (:12-260)
##   SV/StardewValley.Projectiles/DebuffingProjectile.cs  frozen stun (:100-164)
##   SV/StardewValley.Tools/Slingshot.cs              firing (:120-210)
##
## Pure module: no map, host or render imports. The host owns the list, the
## monster boxes and the damage application; this file only advances the
## projectiles and answers hit-box overlap questions. Velocities are pixels per
## 16 ms tick, the same unit sim/monster.nim uses for monster projectiles.

import std/math

type
  PlayerProjectileKind* = enum
    ppkSlingshot   ## ammo shot by a slingshot
    ppkMagicQuiver ## Magic Quiver's magic arrow (TrinketEffect:14)
    ppkIceOrb      ## Ice Rod's freezing orb (TrinketEffect:15)

  PlayerProjectile* = object
    ## One player projectile in flight. `damage` is already the final rolled
    ## amount (Slingshot.cs:169-183 rolls at fire time); the host only applies
    ## the monster resilience reduction.
    kind*: PlayerProjectileKind
    x*, y*: float32
    vx*, vy*: float32
    ax*, ay*: float32
    maxSpeed*: float32   ## -1 = no cap (Slingshot's BasicProjectile)
    damage*: int
    freezeMs*: int       ## Ice Orb's debuffIntensity (:62)
    pierceLeft*: int
    maxDistance*: float32 ## -1 = no limit (Projectile.cs:124)
    traveled*: float32
    explosive*: bool     ## ammo (O)441, explodeOnImpact
    alive*: bool

const
  PlayerProjectileSize* = 8
    ## Projectile bounding box is a point-ish 8x8 for the debug draw; the
    ## vanilla monster hit width is boundingBoxWidth + 8 = 29
    ## (Projectile.cs:491, BasicProjectile.cs:184-247).

proc spawnPlayerProjectile*(kind: PlayerProjectileKind,
                            x, y, vx, vy: float32,
                            damage = 0, freezeMs = 0, pierceLeft = 1,
                            maxDistance = -1.0'f32,
                            ax = 0.0'f32, ay = 0.0'f32,
                            maxSpeed = -1.0'f32,
                            explosive = false): PlayerProjectile =
  PlayerProjectile(kind: kind, x: x, y: y, vx: vx, vy: vy, ax: ax, ay: ay,
                   maxSpeed: maxSpeed, damage: damage, freezeMs: freezeMs,
                   pierceLeft: pierceLeft, maxDistance: maxDistance,
                   explosive: explosive, alive: true)

proc updatePlayerProjectiles*(projectiles: var seq[PlayerProjectile],
                              dtMs: int) =
  ## One fixed-step advance: acceleration, speed cap, position and travel
  ## budget (Projectile.cs:324-439). A projectile past its budget is dropped.
  let step = float32(dtMs) / 16.0'f32
  var index = 0
  while index < projectiles.len:
    var p = projectiles[index]
    if not p.alive:
      projectiles.delete(index)
      continue
    p.vx += p.ax * step
    p.vy += p.ay * step
    if p.maxSpeed >= 0:
      let speed = sqrt(p.vx * p.vx + p.vy * p.vy)
      if speed > p.maxSpeed and speed > 0:
        p.vx = p.vx / speed * p.maxSpeed
        p.vy = p.vy / speed * p.maxSpeed
    p.x += p.vx * step
    p.y += p.vy * step
    p.traveled += sqrt(p.vx * p.vx + p.vy * p.vy) * step
    if p.maxDistance >= 0 and p.traveled >= p.maxDistance:
      p.alive = false
    projectiles[index] = p
    if not p.alive:
      projectiles.delete(index)
    else:
      inc index

proc playerProjectileBox*(p: PlayerProjectile):
    tuple[x, y, w, h: int] =
  ## Draw/collision anchor: the projectile position is the top-left corner.
  (x: int(p.x), y: int(p.y), w: PlayerProjectileSize, h: PlayerProjectileSize)

proc playerProjectileHitsBox*(p: PlayerProjectile,
                              boxX, boxY, boxW, boxH: int): bool =
  ## BasicProjectile.behaviorOnCollisionWithMonster tests the monster's
  ## bounding box against the projectile box. The projectile is treated as an
  ## 8x8 box like the debug draw.
  let b = p.playerProjectileBox()
  b.x < boxX + boxW and b.x + b.w > boxX and
    b.y < boxY + boxH and b.y + b.h > boxY

proc pierceHit*(p: var PlayerProjectile) =
  ## One monster absorbed the hit (BasicProjectile.cs:207-210 decrements only
  ## when the monster is visible). Zero pierces kills the projectile.
  dec p.pierceLeft
  if p.pierceLeft <= 0:
    p.alive = false

proc slowDown*(p: var PlayerProjectile, factor: float32) =
  ## Slingshot ammo loses speed on impact in the vanilla debris animation;
  ## kept tiny so the host can stop a shot without deleting it mid-frame.
  p.vx *= factor
  p.vy *= factor
