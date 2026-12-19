## Crab pots as pure simulation: placement, baiting, the overnight catch and
## harvesting. The save layer binds the state to its <Object> DOM node and the
## host drives the menu; nothing here touches XML, RSX or input.
##
## Anchors (Stardew Valley 1.6.15 decompilation):
##   StardewValley.Objects/CrabPot.cs     placement, bait, DayUpdate, harvest
##   StardewValley/GameLocation.cs        crab-pot fish types / fish areas
##   StardewValley/Farm.cs               FarmOceanCrabPotOverride
##
## Leaf module: imports only content/map and sim leaf modules, never render,
## ui, host or platform.

import std/[math, options, strutils]
import ../content/map
import ./[containers, fishing, items, rng]

const
  CrabPotItemId* = "710"
    ## Data/BigCraftables id; CrabPot() calls base("710", 1) (CrabPot.cs:59).
  CrabPotBaitCategory* = -21
    ## Object category of bait; performObjectDropInAction checks `Category: -21`
    ## (CrabPot.cs:226).
  CrabPotReadySprite* = 714
    ## tileIndexToShow while a catch waits (CrabPot.cs:409, :302).
  CrabPotEmptySprite* = 710
    ## tileIndexToShow after harvesting / when empty (CrabPot.cs:315).
  MarinerProfession* = 10
    ## Profession 10 makes the pot never roll junk (CrabPot.cs:353, :389).
  LuremasterProfession* = 11
    ## Profession 11 means a pot needs no bait (CrabPot.cs:54-62).

type
  CrabPotState* = object
    ## Typed view of one placed CrabPot Object. `location` is the GameLocation
    ## name and `tileX/tileY` its key in <objects>, like ChestState.
    location*: string
    tileX*, tileY*: int
    ## CrabPot.bait (CrabPot.cs:20): qualified id plus SpecificBait's target
    ## (Object.preservedParentSheetIndex, CrabPot.cs:401-407).
    baitId*: string
    baitPreserve*: string
    ## CrabPot.heldObject: capacity 1 so the ItemGrabMenu rules apply unchanged.
    items*: Inventory
    readyForHarvest*: bool
    ## CrabPot.directionOffset (CrabPot.cs:18, :177-196). Runtime only; the
    ## save keeps the vanilla <directionOffset> node untouched.
    offsetX*, offsetY*: int

proc initCrabPot*(location: string, tileX, tileY: int): CrabPotState =
  ## A fresh crab pot: one held-item slot, no bait, nothing caught.
  result = CrabPotState(location: location, tileX: tileX, tileY: tileY)
  result.items.slots = newSeq[Option[ItemStack]](1)

proc isWater*(map: GameMap, x, y: int): bool =
  ## GameLocation.isWaterTile for the port's map model (the Water tile
  ## property on either layer the world draws).
  map.hasTileProperty("Back", x, y, "Water") or
    map.hasTileProperty("Buildings", x, y, "Water")

proc isValidCrabPotLocationTile*(map: GameMap, x, y: int): bool =
  ## CrabPot.IsValidCrabPotLocationTile (CrabPot.cs:152-165), minus the
  ## `location.objects.ContainsKey(key)` test which the caller does against
  ## the live object maps (chests, machines, other crab pots).
  ##
  ##   bool flag = (water(x+1,y) && water(x-1,y)) || (water(x,y+1) && water(x,y-1));
  ##   return flag && water(x,y) && Buildings "Passable" property is null;
  if not map.isTileOnMap(x, y):
    return false
  let sideWater =
    (map.isWater(x + 1, y) and map.isWater(x - 1, y)) or
    (map.isWater(x, y + 1) and map.isWater(x, y - 1))
  if not sideWater:
    return false
  if not map.isWater(x, y):
    return false
  if map.hasTileProperty("Buildings", x, y, "Passable"):
    return false
  true

proc updateOffset*(pot: var CrabPotState, map: GameMap) =
  ## CrabPot.updateOffset (CrabPot.cs:177-196): nudge the sprite away from
  ## adjacent land so the pot sits in the water opening. checkLocation returns
  ## true when the neighbour is NOT open water (CrabPot.cs:198-207).
  proc checkLocation(x, y: int): bool =
    not map.isWater(x, y) or map.hasTileProperty("Buildings", x, y, "Passable")
  var ox = 0
  var oy = 0
  if checkLocation(pot.tileX - 1, pot.tileY):
    ox += 32
  if checkLocation(pot.tileX + 1, pot.tileY):
    ox -= 32
  if ox != 0 and checkLocation(pot.tileX + sgn(ox), pot.tileY + 1):
    oy -= 42
  if checkLocation(pot.tileX, pot.tileY - 1):
    oy += 32
  if checkLocation(pot.tileX, pot.tileY + 1):
    oy -= 42
  pot.offsetX = ox
  pot.offsetY = oy

proc crabPotWaterTypes*(location: string, oceanOverride = false): seq[string] =
  ## GameLocation.GetCrabPotFishForTile (GameLocation.cs:13793-13810): the
  ## ocean list wins when the spot is an ocean spot, otherwise the fish area's
  ## types, otherwise freshwater. The port has no Data/Locations fish areas
  ## yet, so it uses the Farm map property (Farm.cs:609-622) plus the Beach
  ## convention.
  if oceanOverride or location == "Beach":
    @["ocean"]
  else:
    @["freshwater"]

proc needsBait*(pot: CrabPotState, hasLuremaster = false): bool =
  ## CrabPot.NeedsBait (CrabPot.cs:54-62): a pot with bait never needs more,
  ## and the Luremaster profession (11) removes the requirement.
  pot.baitId.len == 0 and not hasLuremaster

proc baitCrabPot*(pot: var CrabPotState, bait: ItemStack,
                  hasLuremaster = false): bool =
  ## CrabPot.performObjectDropInAction (CrabPot.cs:216-238): only a bait
  ## (category -21) goes in, and only when the pot needs it.
  if bait.category != CrabPotBaitCategory or not pot.needsBait(hasLuremaster):
    return false
  pot.baitId = bait.qualifiedId
  pot.baitPreserve = bait.preservedParentSheetIndex
  true

proc crabPotDayUpdate*(pot: var CrabPotState, rng: var CompatRandom,
                       table: FishTable,
                       waterTypes: openArray[string],
                       hasLuremaster = false,
                       hasMariner = false): bool =
  ## CrabPot.DayUpdate (CrabPot.cs:351-449): no catch while the pot needs
  ## bait or already holds something; otherwise the shared crabPotCatch roll
  ## fills heldObject. Returns true when the pot changed.
  if pot.needsBait(hasLuremaster) or not pot.items.isEmpty:
    return false
  let caught = crabPotCatch(rng, table, waterTypes, pot.baitId,
                            pot.baitPreserve, noJunk = hasMariner)
  if caught.itemId.len == 0:
    return false
  var item = initItemStack("Object", caught.itemId, caught.amount,
                           quality = caught.quality)
  pot.items.slots[0] = some(item)
  pot.readyForHarvest = true
  # Harvesting clears the bait (CrabPot.cs:316), so it is spent by the catch.
  pot.baitId = ""
  pot.baitPreserve = ""
  true

proc harvestCrabPot*(pot: var CrabPotState, rng: var CompatRandom,
                     bookCrabbing = false): Option[ItemStack] =
  ## The hold branch of CrabPot.checkForAction (CrabPot.cs:281-333): take the
  ## held stack, optionally doubling it with the Book_Crabbing stat
  ## (:294-300), clear the ready flag and the bait. The day's random is the
  ## caller's (Utility.CreateDaySaveRandom in vanilla, :290-292).
  if pot.items.isEmpty:
    return none(ItemStack)
  var item = pot.items.slots[0].get
  if bookCrabbing and rng.nextDouble() < 0.25:
    item.stack *= 2
  pot.items.slots[0] = none(ItemStack)
  pot.readyForHarvest = false
  some(item)

proc pickUpCrabPot*(pot: CrabPotState): ItemStack =
  ## An empty, unbaited pot is picked back up (CrabPot.cs:319-337).
  result = initItemStack("BigCraftable", CrabPotItemId, 1)
  result.name = "Crab Pot"
