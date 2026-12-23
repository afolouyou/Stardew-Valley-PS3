## Display model for the perfection tracker panel (Collections page).
##
## The scoring itself lives in sim/perfection (Utility.percentGameComplete,
## Utility.cs:3134-3161) and sim/grandpa (Utility.getGrandpaScore,
## Utility.cs:6113-6196). This module only turns those numbers into the rows
## and candle positions the renderer draws, so the host suite can pin the
## presentation without RSX.
##
## Vanilla shows the perfection percentage in the Qi's walnut-room tracker and
## the Grandpa shrine shows the candle count (Utility.getGrandpaCandlesFromScore,
## Utility.cs:6198-6213). The port keeps both on one read-only page.

import math
import ../sim/perfection
import ./pages_common

const
  PerfectionMaxPercent* = 100.0
  ## Grandpa candles sit on the shrine in one arc; the layout is the port's
  ## own because the shrine art is not part of the tracker panel.
  GrandpaCandleCount* = 4
  PerfectionBarSegments* = 20

  ## Row geometry shared by the renderer and the input handler. The page body
  ## is 470 UI units tall at 720p (GameMenu 880x680 minus the page margins in
  ## render/pages_menu.contentRect).
  PerfectionRowPitch* = 34
  PerfectionRowsTop* = 56
  PerfectionFooterReserve* = 170
  PerfectionBodyHeight* = 470

proc perfectionLayout*(rowCount, bodyHeight: int):
    tuple[perColumn, columns: int] =
  ## Column-major split of the requirement rows. Every column keeps the same
  ## capacity, so the cursor maths in the input handler and the draw pass agree.
  let perColumn = max(1, (bodyHeight - PerfectionFooterReserve) div
                         PerfectionRowPitch)
  let columns = max(1, (max(rowCount, 1) + perColumn - 1) div perColumn)
  (perColumn: perColumn, columns: columns)

proc perfectionCell*(index, perColumn: int): tuple[column, row: int] =
  ## Column-major cell of one row index (the order the renderer draws).
  if perColumn <= 0:
    return (0, 0)
  (column: index div perColumn, row: index mod perColumn)

proc clampPerfectionCursor*(cursor, rowCount: int): int =
  if rowCount <= 0: 0
  else: max(0, min(cursor, rowCount - 1))

proc percentText*(value: float): string =
  ## 0..1 -> "NN%" with one decimal only when it is not a whole number, so a
  ## perfect save reads "100%" and a fresh one "0%".
  let pct = clamp(value, 0.0, 1.0) * 100.0
  let rounded = round(pct)
  if abs(pct - rounded) < 0.05:
    $int(rounded) & "%"
  else:
    $int(floor(pct)) & "." & $int(round((pct - floor(pct)) * 10.0)) & "%"

proc perfectionBarSegments*(value: float): int =
  ## Filled cells of the segmented bar; the renderer draws one cell per point.
  int(round(clamp(value, 0.0, 1.0) * float(PerfectionBarSegments)))

proc perfectionRows*(i: PerfectionInputs): seq[CollectionEntry] =
  ## One row per weighted requirement, in Utility.percentGameComplete's
  ## order (Utility.cs:3134-3161). `detail` carries the raw value so a player
  ## sees what is missing, not just a percentage.
  result = @[]
  result.add CollectionEntry(name: "Items shipped",
    detail: percentText(i.shippedPercent) & " of the shipping collection",
    got: i.shippedPercent >= 1.0)
  let obelisks = min(i.obeliskTypesBuilt, 4)
  result.add CollectionEntry(name: "Obelisks",
    detail: $obelisks & "/4 built", got: obelisks >= 4)
  result.add CollectionEntry(name: "Gold Clock",
    detail: (if i.hasGoldClock: "built" else: "not built"),
    got: i.hasGoldClock)
  result.add CollectionEntry(name: "Monster slayer",
    detail: (if i.completedAllMonsterSlayerQuests: "all quests done"
             else: "quests remaining"),
    got: i.completedAllMonsterSlayerQuests)
  result.add CollectionEntry(name: "Friendships",
    detail: percentText(i.maxedFriendshipPercent) & " maxed",
    got: i.maxedFriendshipPercent >= 1.0)
  let level = min(i.farmerLevel, 25)
  result.add CollectionEntry(name: "Farmer level",
    detail: $level & "/25", got: level >= 25)
  result.add CollectionEntry(name: "Stardrops",
    detail: (if i.foundAllStardrops: "all found" else: "missing some"),
    got: i.foundAllStardrops)
  result.add CollectionEntry(name: "Cooked recipes",
    detail: percentText(i.cookedRecipesPercent), got: i.cookedRecipesPercent >= 1.0)
  result.add CollectionEntry(name: "Crafted recipes",
    detail: percentText(i.craftedRecipesPercent),
    got: i.craftedRecipesPercent >= 1.0)
  result.add CollectionEntry(name: "Fish caught",
    detail: percentText(i.fishCaughtPercent), got: i.fishCaughtPercent >= 1.0)
  let walnuts = min(i.goldenWalnutsFound, GoldenWalnutsForPerfection)
  result.add CollectionEntry(name: "Golden walnuts",
    detail: $walnuts & "/" & $GoldenWalnutsForPerfection,
    got: walnuts >= GoldenWalnutsForPerfection)

proc grandpaCandlePositions*(candles: int,
                             spacing = 22, height = 16): seq[tuple[x, y: int]] =
  ## One (x, y) per lit candle, left to right on a shallow arc. Clamped to
  ## 0..4 because Farm.grandpaScore stores the candle count, not the raw score
  ## (Farm.cs:948-1001 stores Utility.getGrandpaCandlesFromScore).
  let n = max(0, min(candles, GrandpaCandleCount))
  for i in 0 ..< n:
    let centre = float(i) - float(GrandpaCandleCount - 1) / 2.0
    let lift = int(round(centre * centre * 0.6))
    result.add (x: i * spacing, y: height - lift)

proc grandpaRank*(candles: int): string =
  ## The four shrine evaluations (Event.GrandpaEvaluation, Event.cs:3224-3268).
  case max(0, min(candles, GrandpaCandleCount))
  of 0, 1: "A humble start"
  of 2: "A growing farm"
  of 3: "A thriving farm"
  else: "A perfect farm"

proc grandpaSummary*(score, candles: int, maxScore: int): string =
  ## "Grandpa: 3/4 candles (score 12/21)". The score is the raw 0..21 value,
  ## the candles the stored 1..4 count.
  "Grandpa: " & $candles & "/" & $GrandpaCandleCount & " candles (score " &
    $score & "/" & $maxScore & ")"

proc perfectionSummary*(value: float): string =
  "Perfection " & percentText(value)
