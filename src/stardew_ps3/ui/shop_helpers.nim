## Pure shop-menu helpers extracted from ps3_main.nim (Wave 0.5 Lane U).
## Only arithmetic, action-to-shop-id mapping and date rules live here; procs
## that read or mutate global state (openShopMenu, tickShopInput,
## drawShopMenu) stay in the host facade so they can reach the live session.
##
## The mapping generalises the old SeedShop-only bridge:
##   * Buy <hint>          -> GameLocation.HandleBuyAction (hardcoded by place)
##   * OpenShop <shopId>   -> the id is explicit (GameLocation.cs:9086-9134)
##   * Bookseller / IceCreamStand -> location-owned action names
##     (GameLocation.cs:8751-8768, :9257-9262)

import std/strutils

import ../content/actions
import ../content/locations_data
import ../sim/[calendar, rng]

proc shopIdForHint*(location: LocationKind, hint: string): string =
  ## Resolve a Buy stock hint, or an action name, to a Data/Shops id.
  ## HandleBuyAction is hardcoded
  ## (GameLocation.cs:10774-10801): "Fish" is FishShop, SeedShop always opens
  ## its own shop, SandyHouse opens Sandy. Only the locations the port has are
  ## represented; an unknown pair returns "" and the caller reports it.
  case hint.toLowerAscii
  of "bookseller": "Bookseller"
  of "booksellertrade": "BooksellerTrade"
  of "icecreamstand": "IceCreamStand"
  of "fish":
    if location == locationSeedShop: "FishShop" else: ""
  of "general":
    if location == locationSeedShop: "SeedShop" else: ""
  else:
    if location == locationSeedShop: "SeedShop" else: ""

proc shopIdForAction*(location: LocationKind, action: MapAction): string =
  ## Explicit OpenShop ids win; otherwise the tile hint decides, with the
  ## owning location as the fallback context.
  if action.shopId.len > 0:
    return action.shopId
  shopIdForHint(location, action.targetName)

proc shopActionAllowed*(playerTileY, tileY: int): bool =
  ## GameLocation.HandleBuyAction only opens the shop when the player stands on
  ## the counter's customer side, i.e. `who.TilePoint.Y >= tileLocation.Y`
  ## (GameLocation.cs:9905-9916). From behind (smaller Y) the action is a
  ## silent no-op in vanilla, so the port must not open the menu there.
  playerTileY >= tileY

proc shopDirectionAllowed*(playerX, playerY, tileX, tileY: int,
                           direction: string): bool =
  ## OpenShop's optional facing gate (GameLocation.cs:9092-9103). An empty or
  ## unknown direction has no gate.
  case direction.toLowerAscii
  of "down": playerY >= tileY
  of "up": playerY <= tileY
  of "left": playerX <= tileX
  of "right": playerX >= tileX
  else: true

proc shopAreaContains*(x, y, areaX, areaY, areaW, areaH: int): bool =
  ## Rectangle.Contains for the optional OpenShop counter area. A missing area
  ## (any dimension < 0) contains everything, matching forceOpen.
  areaW < 0 or areaH < 0 or
    (x >= areaX and x < areaX + areaW and
     y >= areaY and y < areaY + areaH)

proc travelingMerchantDay*(dayOfMonth: int): bool =
  ## Forest.ShouldTravelingMerchantVisitToday (Forest.cs:625-628).
  dayOfMonth mod 7 mod 5 == 0

proc booksellerDaysThisSeason*(date: GameDate, uniqueId: uint64): seq[int] =
  ## Utility.getDaysOfBooksellerThisSeason (Utility.cs:4893-4918): the season's
  ## day table, two days picked by a season-seeded Random. The second day is
  ## the first offset by half the table length.
  var days: seq[int]
  case date.season
  of Spring: days = @[11, 12, 21, 22, 25]
  of Summer: days = @[9, 12, 18, 25, 27]
  of Fall: days = @[4, 7, 8, 9, 12, 19, 22, 25]
  of Winter: days = @[5, 11, 12, 19, 22, 24]
  var random = createRandom(float64(date.year * 11), float64(uniqueId),
                            float64(ord(date.season)))
  let first = int(random.nextInt(int32(days.len)))
  result = @[days[first], days[(first + days.len div 2) mod days.len]]

proc shopCloseRequested*(advanceDay, circlePressed: bool): bool =
  ## Menu-button cancellation for the shop overlay. On the console pad Circle
  ## is the menu button, so it backs out exactly like the base clickable-menu
  ## menuButton path (IClickableMenu.cs:776-778) and the click-outside close in
  ## ShopMenu.cs:1144-1146. Triangle stays the debug hard-close. The caller
  ## checks this before processing any menu action, so the same press can never
  ## buy an item, open the crafting page, or reach the world.
  advanceDay or circlePressed

proc clampSlotIndex*(cursor, slotCount: int): int =
  ## Clamp a pane cursor to [0, slotCount - 1]. An empty pane maps to 0; callers
  ## that index the list must still guard slotCount == 0.
  if slotCount <= 0:
    0
  else:
    max(0, min(cursor, slotCount - 1))

proc clampShopCursor*(entriesLen, cursor, scroll, visibleRows: int):
    tuple[cursor, scroll: int] =
  ## Keeps the highlighted row and window inside the active pane list. Pure
  ## arithmetic over indices; no globals touched. The sell pane must pass
  ## inventory.slots.len, not the shop stock length.
  if entriesLen == 0:
    return (0, 0)
  var cur = clampSlotIndex(cursor, entriesLen)
  var scr = scroll
  if scr > cur:
    scr = cur
  if scr + visibleRows <= cur:
    scr = cur - visibleRows + 1
  scr = max(0, min(scr, entriesLen - 1))
  (cur, scr)
