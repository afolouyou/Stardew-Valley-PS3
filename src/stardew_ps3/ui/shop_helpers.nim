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

proc clampShopCursor*(entriesLen, cursor, scroll, visibleRows: int):
    tuple[cursor, scroll: int] =
  ## Keeps the highlighted row and window inside the stock list. Pure
  ## arithmetic over indices; no globals touched.
  if entriesLen == 0:
    return (0, 0)
  var cur = max(0, min(cursor, entriesLen - 1))
  var scr = scroll
  if scr > cur:
    scr = cur
  if scr + visibleRows <= cur:
    scr = cur - visibleRows + 1
  scr = max(0, min(scr, entriesLen - 1))
  (cur, scr)
