## Pure positional-sound maths.
##
## Mirrors SoundsHelper.GetVolumeForDistance (SoundsHelper.cs:52-77): a sound
## from another location is inaudible, a sound without a position plays at full
## volume, and a positioned sound fades linearly to silence at 12 tiles. There
## is no stereo pan in vanilla, only this volume factor (SoundsHelper.cs:98-101).
##
## Distances are in tiles. Utility.distanceFromScreen works in pixels
## (Utility.cs:7655-7662), so the viewport helper clamps the source to the
## viewport rectangle and divides the pixel distance by 64.

import std/math

const
  MaxSoundDistanceTiles* = 12.0
    ## SoundsHelper.MaxDistanceFromScreen (SoundsHelper.cs:16-17), in tiles.
  PixelsPerTile* = 64.0

proc volumeForDistance*(distanceTiles: float): float =
  ## The linear falloff after the location/position checks: 1 at the listener,
  ## 0 at 12 tiles and beyond (SoundsHelper.cs:67-76).
  if distanceTiles <= 0.0:
    return 1.0
  if distanceTiles >= MaxSoundDistanceTiles:
    return 0.0
  1.0 - distanceTiles / MaxSoundDistanceTiles

proc volumeForPosition*(sameLocation: bool, hasPosition: bool,
                        distanceTiles: float): float =
  ## The full GetVolumeForDistance decision, in tiles.
  if not sameLocation:
    return 0.0
  if not hasPosition:
    return 1.0
  volumeForDistance(distanceTiles)

proc tileDistance*(ax, ay, bx, by: float): float =
  ## Euclidean distance between two tile positions.
  hypot(ax - bx, ay - by)

proc distanceFromViewport*(tileX, tileY: float,
                           left, top, width, height: float): float =
  ## Utility.distanceFromScreen in tile units: 0 inside the viewport, growing
  ## by the Euclidean distance to the nearest viewport edge outside it. The
  ## vanilla clamp stops one pixel short of the right/bottom edge
  ## (Utility.cs:7659-7662); in tiles that is 1/64.
  let right = left + width - 1.0 / PixelsPerTile
  let bottom = top + height - 1.0 / PixelsPerTile
  let clampedX = clamp(tileX, left, right)
  let clampedY = clamp(tileY, top, bottom)
  tileDistance(tileX, tileY, clampedX, clampedY)
