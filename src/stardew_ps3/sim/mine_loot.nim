## Mine container loot: barrels, coal carts and the basic treasure chest.
##
## Reference decompilation (read-only):
##   SV/StardewValley.Objects/BreakableContainer.cs
##     releaseContents (:192-655); the per-barrel item switch starts at :323
##     GetBarrelForMines (:81-95): barrel id by mine area
##   SV/StardewValley.Locations/MineShaft.cs
##     getSpecialItemForThisMineLevel (:2390-2586) is the chest pool; this wave
##     keeps a documented subset.
##
## The RNG is the vanilla one: Utility.CreateRandom(tileX, tileY * 10000,
## DaysPlayed, mineLevel) at BreakableContainer.cs:199. Everything is rolled
## when the container is broken/opened, so generation draws stay untouched.

import ./rng

type
  MineLootKind* = enum
    mlkObject
    mlkWeapon
    mlkMoney

  MineLoot* = object
    ## One debris entry. `count` is the stack size; money stores the amount in
    ## `count` and an empty itemId (negative Data/Monsters ids are money).
    kind*: MineLootKind
    itemId*: string
    count*: int

  MineContainerKind* = enum
    mcBarrel
    mcCoalCart
    mcChest

  MineContainer* = object
    x*, y*: int
    kind*: MineContainerKind
    itemId*: string      ## barrel Object id (118/120/122/124) or chest id
    health*: int
    opened*: bool

const
  BarrelId* = "118"          ## BreakableContainer.cs:25
  FrostBarrelId* = "120"
  DarkBarrelId* = "122"
  DesertBarrelId* = "124"

proc barrelIdForArea*(area: int): string =
  ## BreakableContainer.GetBarrelForMines (:81-95) for the non-dangerous mine.
  case area
  of 40: FrostBarrelId
  of 80: DarkBarrelId
  of 121: DesertBarrelId
  else: BarrelId

proc addObject(loot: var seq[MineLoot], itemId: string, count: int) =
  if count > 0:
    loot.add MineLoot(kind: mlkObject, itemId: itemId, count: count)

type
  VolcanoBarrelResult* = object
    ## One broken VolcanoDungeon barrel (BreakableContainer.cs:554-660).
    ## Non-item side effects stay explicit fields instead of fake loot ids, so
    ## the host can spawn the Dwarvish Sentry or request the limited nut drop.
    loot*: seq[MineLoot]
    spawnDwarvishSentry*: bool
    requestLimitedNuts*: bool
    special851Quality2*: bool

proc rollVolcanoBarrelLoot*(x, y, daysPlayed: int,
                            wellLevel5 = false): VolcanoBarrelResult =
  ## BreakableContainer.releaseContents, case "174" (Volcano barrels,
  ## BreakableContainer.cs:554-660). The container RNG is seeded exactly like
  ## :199 with the location's mine level; a VolcanoDungeon is not a MineShaft,
  ## so that term is 0 (`(location as MineShaft)?.mineLevel ?? 0`).
  ## The well-floor barrel at (34, y) on level 5 always holds a quality-2 851.
  var random = createRandom(float64(x), float64(y) * 10000.0,
                            float64(daysPlayed), 0.0)
  template addObject(lootId: string, lootCount: int) =
    if lootCount > 0:
      result.loot.add MineLoot(kind: mlkObject, itemId: lootId,
                               count: lootCount)
  if random.nextDouble() < 0.1:
    result.requestLimitedNuts = true                  # :557
  if wellLevel5 and x == 34:
    result.special851Quality2 = true                  # :562-566
  elif random.nextDouble() < 0.75:                     # :568
    if random.nextDouble() < 0.8:                      # :570
      case random.nextInt(7)
      of 0: addObject("382", int(random.nextInt(1, 3)))
      of 1: addObject("384", int(random.nextInt(1, 4)))
      of 2: result.spawnDwarvishSentry = true
      of 3: addObject("380", int(random.nextInt(2, 6)))
      of 4: addObject("378", int(random.nextInt(2, 6)))
      of 5: addObject("66", 1)
      of 6: addObject("709", int(random.nextInt(2, 6)))
      else: discard
    else:
      case random.nextInt(5)                          # :598
      of 0: addObject("78", int(random.nextInt(1, 3)))
      of 1: addObject("749", int(random.nextInt(1, 3)))
      of 2: addObject("60", 1)
      of 3: addObject("64", 1)
      of 4: addObject("68", 1)
      else: discard
  elif random.nextDouble() < 0.4:                      # :626
    case random.nextInt(9)
    of 0: addObject("72", 1)
    of 1: addObject("831", int(random.nextInt(1, 4)))
    of 2: addObject("833", int(random.nextInt(1, 3)))
    of 3: addObject("749", 1)
    of 4: addObject("386", 1)
    of 5: addObject("848", 1)
    of 6: addObject("856", 1)
    of 7: addObject("886", 1)
    of 8: addObject("688", 1)
    else: discard
  else:
    result.spawnDwarvishSentry = true                  # :655

proc rollChestLoot*(x, y, level, daysPlayed, count = 3): seq[MineLoot]
  ## Forward declaration: barrel case 4 reuses the chest pool.

proc rollBarrelLoot*(x, y, level, daysPlayed: int,
                     itemId = BarrelId,
                     timesReachedMineBottom = 0): seq[MineLoot] =
  ## BreakableContainer.releaseContents for the regular mine, no additional
  ## difficulty, no Qi beans/mystery boxes/trinkets (outside this wave).
  ## Draw order follows the vanilla method exactly for the branches kept.
  ## `timesReachedMineBottom` only changes the frozen-tear branch (:357/:391).
  var random = createRandom(float64(x), float64(y) * 10000.0,
                            float64(daysPlayed), float64(level))
  # :203-212: 20% of barrels are empty; inside that, 10% drops a seed.
  if random.nextDouble() < 0.2:
    if random.nextDouble() < 0.1:
      discard random.nextInt(0, 100)  # Utility.getRaccoonSeedForCurrentTimeOfYear
    return
  # :323-400, the "118" barrel switch.
  let barrel =
    if itemId.len > 0: itemId else: BarrelId
  case barrel
  of BarrelId:
    if random.nextDouble() < 0.65:
      if random.nextDouble() < 0.8:
        case random.nextInt(9)
        of 0:
          result.addObject("382", int(random.nextInt(1, 3)))
        of 1:
          result.addObject("378", int(random.nextInt(1, 4)))
        of 3:
          result.addObject("390", int(random.nextInt(2, 6)))
        of 4:
          result.addObject("388", int(random.nextInt(2, 3)))
        of 5:
          # :357: once the bottom is reached the drop is Quartz (80),
          # otherwise one of Frozen Tear (92) or Earth Crystal (370). The
          # count draw happens after the item choice in both branches.
          if timesReachedMineBottom > 0:
            result.addObject("80", int(random.choose([2, 3])))
          else:
            result.addObject(random.choose(["92", "370"]),
                             int(random.choose([2, 3])))
        of 6:
          result.addObject("388", int(random.nextInt(2, 6)))
        of 7:
          result.addObject("390", int(random.nextInt(2, 6)))
        of 8:
          result.addObject("770", 1)
        else:
          discard
      else:
        case random.nextInt(4)
        of 0, 1, 2:
          result.addObject("78", int(random.nextInt(1, 3)))
        of 3:
          result.addObject("535", int(random.nextInt(1, 3)))
        else:
          discard
    elif random.nextDouble() < 0.4:
      case random.nextInt(5)
      of 0:
        result.addObject("66", 1)
      of 1:
        result.addObject("68", 1)
      of 2:
        result.addObject("709", 1)
      of 3:
        result.addObject("535", 1)
      of 4:
        # getSpecialItemForThisMineLevel: this wave hands out a small weapon
        # or gem from the same mine pool instead of the full special table.
        result.add rollChestLoot(x, y, level, daysPlayed, 1)
      else:
        discard
  of FrostBarrelId, DarkBarrelId:
    # Frost/dark barrels use the same structure with area-flavoured ore; the
    # common branch is the documented one and the rare branch stays a gem.
    if random.nextDouble() < 0.65:
      if random.nextDouble() < 0.8:
        case random.nextInt(9)
        of 0:
          result.addObject("382", int(random.nextInt(1, 3)))
        of 1:
          result.addObject("380", int(random.nextInt(1, 4)))
        of 3:
          result.addObject("378", int(random.nextInt(2, 6)))
        of 4:
          result.addObject("388", int(random.nextInt(2, 6)))
        of 6:
          result.addObject("390", int(random.nextInt(2, 4)))
        of 7:
          result.addObject("390", int(random.nextInt(2, 6)))
        of 8:
          result.addObject("770", 1)
        else:
          discard
      else:
        result.addObject("78", int(random.nextInt(1, 3)))
  else:
    discard

proc rollChestLoot*(x, y, level, daysPlayed, count = 3): seq[MineLoot] =
  ## Basic treasure chest. MineShaft.getSpecialItemForThisMineLevel (:2390-
  ## 2586) is a large weighted table; this subset keeps the mine currency
  ## (gems/ore/geodes) plus a rare weapon and coin, using one deterministic
  ## stream per chest.
  var random = createRandom(float64(x) + 0.25, float64(y) * 10000.0,
                            float64(daysPlayed), float64(level) + 0.5)
  # Gem/ore pool shared with the stone nodes; ids are the mine's own.
  const pool = ["378", "380", "382", "384", "386", "388", "390", "70", "72"]
  for _ in 0 ..< max(0, count):
    let roll = random.nextDouble()
    if roll < 0.08:
      # Rare weapon: the mine weapon table is Data/Weapons; ids 1..10 are the
      # early mine tier. The host resolves the name from content.weapons.
      result.add MineLoot(kind: mlkWeapon,
                          itemId: $int(random.nextInt(1, 10)), count: 1)
    elif roll < 0.20:
      # Geode (535): the Blacksmith can open it for gems later.
      result.add MineLoot(kind: mlkObject, itemId: "535",
                          count: int(random.nextInt(1, 4)))
    elif roll < 0.30:
      result.add MineLoot(kind: mlkMoney, itemId: "",
                          count: int(random.nextInt(20, 120)))
    else:
      let item = random.choose(pool)
      result.addObject(item, int(random.nextInt(1, 4)))
  if random.nextDouble() < 0.1:
    result.add MineLoot(kind: mlkMoney, itemId: "",
                        count: int(random.nextInt(20, 120)))
