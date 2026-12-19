## Bath house pool rules, pure and host-testable.
##
## Vanilla anchors (Stardew Valley 1.6.15):
##   GameLocation.cs:3817-3843 PoolEntrance TouchAction: dive/climb toggles
##                            Farmer.swimming and seeds swimTimer = 800
##   Farmer.cs:7844-7888      Swimming update: while moving swimTimer resets to
##                            800; while idle it counts down, and every 100 ms
##                            below zero restores 1 stamina and 1 health
##   Farmer.cs:4528, :9063    No tools / no running in bathing clothes

proc toggleSwimming*(swimming: var bool; swimTimerMs: var int): bool =
  ## PoolEntrance. Returns the new swimming state. Vanilla sets the timer to
  ## 800 on both the dive and the climb-out (:3822, :3836).
  swimming = not swimming
  swimTimerMs = 800
  swimming

proc tickSwimming*(stamina, health, maxStamina, maxHealth: var int;
                   swimTimerMs: var int; moving: bool; dtMs: int):
    tuple[staminaGain, healthGain: int] =
  ## One Farmer.update tick while swimming. `moving` is "the farmer actually
  ## changed position this tick" (timerSinceLastMovement == 0 in C#).
  if moving:
    swimTimerMs -= dtMs
    if swimTimerMs < 0:
      # Farmer.cs:7875-7877: moving only resets the timer, no recovery.
      swimTimerMs = 800
  else:
    swimTimerMs -= dtMs
    if swimTimerMs < 0:
      # Farmer.cs:7877-7886: idle recovery, one point per 100 ms tick.
      swimTimerMs = 100
      if stamina < maxStamina:
        inc stamina
        result.staminaGain = 1
      if health < maxHealth:
        inc health
        result.healthGain = 1
