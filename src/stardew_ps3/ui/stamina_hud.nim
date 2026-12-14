## Pure stamina HUD policy. No PS3 ABI and no world mutation.
##
## Vanilla paints the stamina bar from the stamina/maxStamina ratio and colours
## it with Utility.getRedToGreenLerpColor (Game1.cs:14497-14531, colour call at
## :14520; Utility.cs:5113-5116). drawHUD draws the bar unconditionally, so a
## full bar is visible at fraction 1.0 (green) rather than hidden. The exhausted
## marker is gated on player.exhausted (Game1.cs:14526-14530), which
## Farmer.checkForExhaustion sets whenever stamina <= 0 (Farmer.cs:6861-6875).
## The port draws the same vertical gauge at the right edge of the screen.

type
  StaminaRgb* = tuple[r, g, b: int]

proc staminaVisible*(stamina, maxStamina: int): bool =
  ## Game1.drawHUD:14497-14531 is unconditional. The bar is only skipped when
  ## the save has no stamina capacity to normalize against. `stamina` stays in
  ## the signature so the caller's gate and tests read like the ratio policy.
  maxStamina > 0

proc staminaFraction*(stamina, maxStamina: int): float =
  ## Ratio used by the vanilla colour lerp, clamped so exhausted values
  ## (including the -15 floor) stay at the red end instead of going negative.
  if maxStamina <= 0:
    return 0.0
  let fraction = float(stamina) / float(maxStamina)
  if fraction < 0.0: 0.0
  elif fraction > 1.0: 1.0
  else: fraction

proc staminaExhausted*(stamina: int): bool =
  ## Farmer.checkForExhaustion's threshold (Farmer.cs:6861-6875).
  stamina <= 0

proc staminaColor*(fraction: float): StaminaRgb =
  ## Utility.getRedToGreenLerpColor (Utility.cs:5113-5116): below half the red
  ## channel stays 255 while green rises; above half green stays 255 while red
  ## falls. Returns the single-player HUD colour, not the health-bar variant.
  let ratio =
    if fraction < 0.0: 0.0
    elif fraction > 1.0: 1.0
    else: fraction
  let red =
    if ratio <= 0.5: 255
    else: int((1.0 - ratio) * 2.0 * 255.0)
  let green =
    if ratio <= 0.5: int(ratio * 2.0 * 255.0)
    else: 255
  (r: max(0, min(255, red)), g: max(0, min(255, green)), b: 0)
