## Return Scepter (Wand) destination. Pure simulation: it only reads the Farm
## map's warp table, the host performs the actual location switch.
##
## Vanilla anchors:
##   Wand.cs:26-70    DoFunction: fade, freeze 2000 ms, then wandWarpForReal
##   Wand.cs:72-84    wandWarpForReal: warp to FarmHouse.getFrontDoorSpot()
##                    on the Farm
##   Wand.cs:35       bathing clothes and the bridge suppress the warp
##   FarmHouse.cs     getFrontDoorSpot is the Farm-side door tile, which the
##                    Farm map's Warp property records as the source of its
##                    FarmHouse warp

import std/options
import ../content/warps
import ./types

type
  WandDestination* = object
    ## The Farm tile the farmer appears on after the scepter warp.
    x*, y*: int

proc canUseWand*(bathingClothes, onBridge: bool): bool =
  ## Wand.DoFunction's guard (Wand.cs:35): no warp in bathing clothes or while
  ## standing on the bridge.
  not bathingClothes and not onBridge

proc wandDestination*(world: FarmWorld): Option[WandDestination] =
  ## The Farm-side front door spot: source tile of the Farm map warp that
  ## targets FarmHouse. Uses world.farmMap so it also works while the farmer
  ## is standing in Town or a building interior.
  let map = if world.farmMap.width > 0: world.farmMap else: world.map
  for warp in parseWarps(map):
    if warp.targetName == "FarmHouse":
      return some(WandDestination(x: warp.sourceX, y: warp.sourceY))
  none(WandDestination)
