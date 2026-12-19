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

import std/[math, strutils]

const
  MaxSoundDistanceTiles* = 12.0
    ## SoundsHelper.MaxDistanceFromScreen (SoundsHelper.cs:16-17), in tiles.
  PixelsPerTile* = 64.0

  PositionalFullGain* = 0.66
    ## Above this the source is close enough to play the cue at its registered
    ## gain. The one attenuated variant sits between the two thresholds.
  PositionalAudibleGain* = 0.10
    ## Below this the source is dropped. The linear falloff reaches it at
    ## ~10.8 of 12 tiles, so only the far fringe goes silent.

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

type
  FootstepSurface* = enum
    ## The step cues vanilla can choose. Two of them (snow, water slosh) have
    ## no extracted WAV yet; the host substitutes the closest staged cue and
    ## the missing assets are listed in docs/AUDIO.md.
    fsThud, fsSandy, fsStone, fsGrass, fsSnow, fsWood, fsWaterSlosh

proc footstepSurface*(terrainType: string, outdoors, winter,
                      water: bool): FootstepSurface =
  ## The farmer's step cue: FarmerSprite.cs:905-925 decides indoors vs the
  ## terrain-aware branch, then switches on the tile's `Type` property
  ## (Buildings layer first, Back as fallback, at the call site). GameLocation
  ## .playTerrainSound (GameLocation.cs:7578-7605) uses the same vocabulary.
  ## Water only matters when there is no Type property.
  if not outdoors:
    return fsThud
  case terrainType.toLowerAscii
  of "dirt": fsSandy
  of "stone": fsStone
  of "grass": (if winter: fsSnow else: fsGrass)
  of "wood": fsWood
  else: (if water: fsWaterSlosh else: fsThud)

proc attenuationBucket*(volume: float): int =
  ## How a positional source maps onto the cue table bones_audio exposes:
  ## 1 = the registered cue, 0 = its half-gain duplicate, -1 = inaudible.
  ## The ABI has no per-voice gain (bindings/audio.h), so this is the closest
  ## fallback without changing the external backend: a second registration of
  ## the same clips at half gain, selected by distance.
  if volume <= 0.0:
    return -1
  if volume >= PositionalFullGain:
    return 1
  if volume >= PositionalAudibleGain:
    return 0
  -1
