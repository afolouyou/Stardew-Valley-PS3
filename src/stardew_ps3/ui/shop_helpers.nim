## Pure shop-menu helpers extracted from ps3_main.nim (Wave 0.5 Lane U).
## Only arithmetic and enum-to-string mappings live here; procs that read or
## mutate global state (openShopMenu, tickShopInput, drawShopMenu) stay in the
## facade so they can reach gShopEntries/gShopCursor/gShopScroll without
## dependency inversion. This split reduces the facade by ~25 lines while
## preserving behavior exactly.

proc shopIdForLocation*(locationKind: int): string =
  ## GameLocation.performAction picks the shop id by location context; Pierre's
  ## counter uses "SeedShop" regardless of the "General" stock hint.
  ## locationKind mirrors LocationKind ord(): SeedShop == 4.
  if locationKind == 4:
    "SeedShop"
  else:
    ""

proc shopActionAllowed*(playerTileY, tileY: int): bool =
  ## GameLocation.HandleBuyAction only opens the shop when the player stands on
  ## the counter's customer side, i.e. `who.TilePoint.Y >= tileLocation.Y`
  ## (GameLocation.cs:9905-9916). From behind (smaller Y) the action is a
  ## silent no-op in vanilla, so the port must not open the menu there.
  playerTileY >= tileY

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
