## Geode cracking: the deterministic treasure roll GeodeMenu starts when the
## player pays Clint. Pure: no render, host or platform imports.
##
## Vanilla anchors:
##   GeodeMenu.startGeodeCrack        GeodeMenu.cs:102-120
##   GeodeMenu.receiveLeftClick       GeodeMenu.cs:122-170   (25g, inventory)
##   Utility.IsGeode                  Utility.cs:6509-6533
##   Utility.getTreasureFromGeode     Utility.cs:6607-6860
##
## The object drop graph comes from Data/Objects (`GeodeDropsDefaultItems`,
## `GeodeDrops`), which content/forge_data parses from the same objects.json
## the rest of the port already loads. Mystery boxes are recognised as geodes
## but only the shared tail of the roll is modelled; the bonus table above it
## needs player stats and mail the port does not track yet.

import std/[algorithm, options, strutils]
import ./[calendar, items, rng]

type
  GeodeDrop* = object
    ## One Data/Objects GeodeDrops entry. Only the fields that change the
    ## rolled item are typed; unknown query fields keep their defaults.
    id*: string
    chance*: float64
    precedence*: int
    condition*: string
    itemId*: string
    randomItemIds*: seq[string]
    minStack*: int
    maxStack*: int
    quality*: int

  GeodeInfo* = object
    ## The geode-relevant slice of one Data/Objects row.
    itemId*: string
    dropsDefaultItems*: bool
    drops*: seq[GeodeDrop]
    contextTags*: seq[string]

  GeodeContext* = object
    ## Everything Utility.getTreasureFromGeode reads from the live game.
    season*: Season
    deepestMineLevel*: int
    geodesCracked*: int
    uniqueGameId*: int
    multiplayerId*: int
    qiBeansActive*: bool
    ## Crop ids that can drop as the season's low-grade crop, resolved by the
    ## host from Data/Crops. Empty means the table is missing.
    lowGradeCrops*: seq[string]

const
  GeodeCost* = 25
    ## GeodeMenu.receiveLeftClick: Game1.player.Money >= 25 (GeodeMenu.cs:133).

proc isGeode*(item: ItemStack, geodes: openArray[GeodeInfo],
              disallowSpecial = false): bool =
  ## Utility.IsGeode (Utility.cs:6509-6533). Mystery boxes count as geodes
  ## even without a Data/Objects row.
  if item.itemType != "Object":
    return false
  if item.itemId.contains("MysteryBox"):
    return not disallowSpecial
  for info in geodes:
    if info.itemId != item.itemId:
      continue
    if disallowSpecial and info.contextTags.contains("geode_crusher_ignored"):
      return false
    if not info.dropsDefaultItems:
      return info.drops.len > 0
    return true
  false

proc geodeInfo*(geodes: openArray[GeodeInfo], itemId: string): Option[GeodeInfo] =
  for info in geodes:
    if info.itemId == itemId:
      return some(info)
  none(GeodeInfo)

proc geodeRandom*(item: ItemStack, ctx: GeodeContext): CompatRandom =
  ## Utility.cs:6616: CreateRandom(GeodesCracked, uniqueIDForThisGame / 2,
  ## uniqueMultiplayerID / 2). Mystery boxes use MysteryBoxesOpened, which the
  ## port passes in geodesCracked for that path.
  createRandom(float64(ctx.geodesCracked), float64(ctx.uniqueGameId div 2),
               float64(ctx.multiplayerId div 2))

proc conditionHolds*(condition: string, ctx: GeodeContext): bool =
  ## The GameStateQuery subset geode drops use. An unsupported condition is
  ## treated as false (the drop is skipped), never as true.
  let text = condition.strip
  if text.len == 0:
    return true
  let parts = text.splitWhitespace
  if parts.len >= 4 and parts[0] == "PLAYER_STAT":
    try:
      let required = parseInt(parts[3])
      if parts[1] == "Current" and parts[2] == "GeodesCracked":
        return ctx.geodesCracked >= required
    except ValueError:
      return false
  false

proc resolveDrop*(drop: GeodeDrop, rng: var CompatRandom): Option[ItemStack] =
  ## ItemQueryResolver.TryResolveRandomItem reduced to the fields the drop
  ## graph uses: a fixed ItemId or one RandomItemId, then the stack range.
  var itemId = drop.itemId
  if itemId.len == 0 and drop.randomItemIds.len > 0:
    itemId = rng.choose(drop.randomItemIds)
  if itemId.len == 0:
    return none(ItemStack)
  var stack = 1
  if drop.maxStack >= 0:
    let low = max(0, drop.minStack)
    stack = int(rng.nextInt(int32(low), int32(max(1, drop.maxStack) + 1)))
  var item = initItemStack("Object", itemId, max(1, stack))
  if drop.quality >= 0:
    item.quality = drop.quality
  some(item)

proc crackGeode*(item: ItemStack, info: Option[GeodeInfo],
                 ctx: GeodeContext, rng: var CompatRandom): Option[ItemStack] =
  ## Utility.getTreasureFromGeode (Utility.cs:6607-6860) for the standard
  ## geode path. Returns none only when a table the roll needs (the seasonal
  ## low-grade crop list) is missing.
  # The two warm-up draws happen before any branch (:6617-6626).
  var n = int(rng.nextInt(1, 10))
  for _ in 0 ..< n:
    discard rng.nextDouble()
  n = int(rng.nextInt(1, 10))
  for _ in 0 ..< n:
    discard rng.nextDouble()

  let mysteryBox = item.itemId.contains("MysteryBox")
  if not mysteryBox and info.isSome:
    let geode = info.get
    if geode.drops.len > 0 and
       (not geode.dropsDefaultItems or rng.nextBool()):
      var drops = geode.drops
      drops.sort(proc (a, b: GeodeDrop): int = cmp(a.precedence, b.precedence))
      for drop in drops:
        if not rng.nextBool(drop.chance):
          continue
        if not conditionHolds(drop.condition, ctx):
          continue
        let rolled = resolveDrop(drop, rng)
        if rolled.isSome:
          return rolled
  if not mysteryBox and ctx.qiBeansActive and rng.nextBool(0.1):
    return some(initItemStack("Object", "890",
                              if not rng.nextBool(0.25): 1 else: 5))

  if mysteryBox:
    # Shared tail of the mystery-box branch (Utility.cs:6725-6767). The bonus
    # table above it is not modelled.
    case int(rng.nextInt(14))
    of 0: return some(initItemStack("Object", "395", 3))
    of 1: return some(initItemStack("Object", "287", 5))
    of 2:
      if ctx.lowGradeCrops.len == 0: return none(ItemStack)
      return some(initItemStack("Object", rng.choose(ctx.lowGradeCrops), 8))
    of 3: return some(initItemStack("Object", $int(rng.nextInt(727, 734)), 1))
    of 4:
      var id = int(rng.nextInt(194, 240))
      while id == 217:
        id = int(rng.nextInt(194, 240))
      return some(initItemStack("Object", $id, 1))
    of 5: return some(initItemStack("Object", "709", 10))
    of 6: return some(initItemStack("Object", "369", 10))
    of 7: return some(initItemStack("Object", "466", 10))
    of 8: return some(initItemStack("Object", "688", 1))
    of 9: return some(initItemStack("Object", "689", 1))
    of 10: return some(initItemStack("Object", "770", 10))
    of 11: return some(initItemStack("Object", "MixedFlowerSeeds", 10))
    of 12:
      if rng.nextBool(0.4):
        case int(rng.nextInt(4))
        of 0: return some(initItemStack("Object", "525", 1))
        of 1: return some(initItemStack("Object", "529", 1))
        of 2: return some(initItemStack("Object", "888", 1))
        else: return some(initItemStack("Object", $int(rng.nextInt(531, 533)), 1))
      return some(initItemStack("Object", "MysteryBox", 2))
    of 13: return some(initItemStack("Object", "690", 1))
    else: return some(initItemStack("Object", "382", 1))

  # Generic stone/ore tail (:6799-6853).
  var count = int(rng.nextInt(3)) * 2 + 1
  if rng.nextBool(0.1): count = 10
  if rng.nextBool(0.01): count = 20
  if rng.nextBool():
    case int(rng.nextInt(4))
    of 0, 1: return some(initItemStack("Object", "390", count))
    of 2: return some(initItemStack("Object", "330", 1))
    else:
      case item.itemId
      of "749": return some(initItemStack("Object", $(82 + int(rng.nextInt(3)) * 2), 1))
      of "535": return some(initItemStack("Object", "86", 1))
      of "536": return some(initItemStack("Object", "84", 1))
      else: return some(initItemStack("Object", "82", 1))
  if item.itemId == "535":
    case int(rng.nextInt(3))
    of 0: return some(initItemStack("Object", "378", count))
    of 1:
      return some(initItemStack("Object",
        (if ctx.deepestMineLevel > 25: "380" else: "378"), count))
    else: return some(initItemStack("Object", "382", count))
  if item.itemId == "536":
    case int(rng.nextInt(4))
    of 0: return some(initItemStack("Object", "378", count))
    of 1: return some(initItemStack("Object", "380", count))
    of 2: return some(initItemStack("Object", "382", count))
    else:
      return some(initItemStack("Object",
        (if ctx.deepestMineLevel > 75: "384" else: "380"), count))
  case int(rng.nextInt(5))
  of 0: return some(initItemStack("Object", "378", count))
  of 1: return some(initItemStack("Object", "380", count))
  of 2: return some(initItemStack("Object", "382", count))
  of 3: return some(initItemStack("Object", "384", count))
  else: return some(initItemStack("Object", "386", count div 2 + 1))
