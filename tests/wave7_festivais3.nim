## Wave 7 festival lane: real festival maps, their Set-Up actor rosters and
## the Data/Shops rows the map Shop tiles open. Pure host tests; the maps and
## tables come from the staged build/ps3/run/assets output.

import std/[algorithm, json, options, os, sets, strutils, tables, unittest]

import stardew_ps3/content/[festival_data, map]
import stardew_ps3/sim/event_script

const
  AssetRoot = "build/ps3/run/assets"
  MapsDir = AssetRoot & "/maps"
  DataDir = AssetRoot & "/data"
  ## Festival temporary maps named by Data/Festivals but not staged in this
  ## checkout. Town-Christmas2 is the year-2 Feast of the Winter Star map.
  ## Reported to the asset owner rather than silently guessed at.
  DocumentedMissingMaps = ["Town-Christmas2"]

proc stagedMaps(): HashSet[string] =
  result = initHashSet[string]()
  if not dirExists(MapsDir):
    return
  for kind, path in walkDir(MapsDir):
    if kind == pcFile and path.endsWith(".json"):
      result.incl splitFile(path).name

proc referencedFestivalMaps(dataset: FestivalDataset): seq[string] =
  ## Every temporary map a Set-Up script can name, across the full _yN cycle.
  var seen = initHashSet[string]()
  for id in allFestivalIds(dataset):
    let row = festivalData(dataset, id).get
    for year in 1 .. 3:
      let name = row.temporaryMapForYear(year)
      if name.isSome and name.get notin seen:
        seen.incl name.get
        result.add name.get
  result.sort()

suite "festival shops: Event.checkAction mapping":
  test "the seven legacy festival shops resolve to Data/Shops ids":
    # Event.cs:12395-12415, switch keyed on "festival_<id>".
    check festivalShopId("fall27") == "Festival_SpiritsEve_Pierre"
    check festivalShopId("spring13") == "Festival_EggFestival_Pierre"
    check festivalShopId("spring24") == "Festival_FlowerDance_Pierre"
    check festivalShopId("summer11") == "Festival_Luau_Pierre"
    check festivalShopId("summer28") ==
      "Festival_DanceOfTheMoonlightJellies_Pierre"
    check festivalShopId("winter8") ==
      "Festival_FestivalOfIce_TravelingMerchant"
    check festivalShopId("winter25") ==
      "Festival_FeastOfTheWinterStar_Pierre"

  test "the Fair has no legacy shop row and unknown ids stay empty":
    check festivalShopId("fall16") == ""
    check festivalShopId("") == ""
    check festivalShopId("not-a-festival") == ""

  test "Shop shop is rewritten only through the active festival":
    check festivalShopForAction("Shop shop", "spring13") ==
      "Festival_EggFestival_Pierre"
    check festivalShopForAction("Shop shop", "winter25") ==
      "Festival_FeastOfTheWinterStar_Pierre"
    # No mapping for the Fair: the literal survives, exactly like vanilla,
    # which then falls through to a missing-shop message.
    check festivalShopForAction("Shop shop", "fall16") == "shop"

  test "explicit shop ids pass through unchanged":
    check festivalShopForAction("Shop Festival_Luau_Pierre", "summer11") ==
      "Festival_Luau_Pierre"
    check festivalShopForAction("OpenShop Festival_FlowerDance_Pierre",
                                "spring24") == "Festival_FlowerDance_Pierre"

  test "non-shop actions never resolve":
    check festivalShopForAction("LuauSoup", "summer11") == ""
    check festivalShopForAction("Shop", "summer11") == ""
    check festivalShopForAction("", "spring13") == ""

  test "every resolved id exists in the staged Data/Shops dump":
    let path = DataDir & "/shops.json"
    if not fileExists(path):
      echo "  [SKIP] missing ", path
    else:
      let shops = parseFile(path)
      for id in ["Festival_SpiritsEve_Pierre", "Festival_EggFestival_Pierre",
                 "Festival_FlowerDance_Pierre", "Festival_Luau_Pierre",
                 "Festival_DanceOfTheMoonlightJellies_Pierre",
                 "Festival_FestivalOfIce_TravelingMerchant",
                 "Festival_FeastOfTheWinterStar_Pierre"]:
        check shops.hasKey(id)

suite "festival maps: Data/Festivals names against staged files":
  test "every referenced temporary map is staged or documented missing":
    let path = DataDir & "/festivals.json"
    if not fileExists(path):
      echo "  [SKIP] missing ", path
    else:
      let dataset = loadFestivalData(path)
      let maps = stagedMaps()
      var missing: seq[string] = @[]
      for name in referencedFestivalMaps(dataset):
        if name notin maps:
          missing.add name
      check missing == @DocumentedMissingMaps
      # The eight festival maps that are staged carry the real Set-Up layers
      # the day scripts expect.
      for name in ["Town-EggFestival", "Town-EggFestival2", "Town-Fair",
                   "Town-Fair2", "Beach-Luau", "Beach-Luau2",
                   "Beach-Jellies", "Beach-Jellies2", "Forest-FlowerFestival",
                   "Forest-FlowerFestival2", "Forest-IceFestival",
                   "Forest-IceFestival2", "Town-Halloween", "Town-Halloween2",
                   "Town-Christmas"]:
        check name in maps

  test "year 2 selects the _2 map variants":
    let path = DataDir & "/festivals.json"
    if not fileExists(path):
      echo "  [SKIP] missing ", path
    else:
      let dataset = loadFestivalData(path)
      let row = festivalData(dataset, "spring13").get
      check row.temporaryMapForYear(1).get == "Town-EggFestival"
      check row.temporaryMapForYear(2).get == "Town-EggFestival2"
      check row.temporaryMapForYear(3).get == "Town-EggFestival"

suite "festival maps: PS3 cost and Set-Up rosters":
  test "map sheets stay inside the 15-slot policy":
    let maps = stagedMaps()
    for name in ["Town-EggFestival", "Beach-Luau", "Town-Fair",
                 "Forest-FlowerFestival", "Beach-Jellies",
                 "Forest-IceFestival", "Town-Halloween", "Town-Halloween2",
                 "Town-Christmas"]:
      if name notin maps:
        echo "  [SKIP] missing map ", name
        continue
      let gameMap = loadMap(MapsDir & "/" & name & ".json")
      check gameMap.width > 0
      check gameMap.height > 0
      # useFestivalMap binds the map at slots 1.. and reserves slot 13 for
      # the NPC atlas (render/slots.nim FestivalNpcSlot), so twelve sheets is
      # the hard ceiling and the staged maps use at most eight.
      check gameMap.tileSheets.len <= 12
      check gameMap.tileSheets.len <= 8

  test "every staged festival map has a decodable Set-Up actor layer":
    let maps = stagedMaps()
    for name in ["Town-EggFestival", "Beach-Luau", "Town-Fair",
                 "Forest-FlowerFestival", "Beach-Jellies",
                 "Forest-IceFestival", "Town-Halloween", "Town-Halloween2",
                 "Town-Christmas"]:
      if name notin maps:
        echo "  [SKIP] missing map ", name
        continue
      let gameMap = loadMap(MapsDir & "/" & name & ".json")
      let layer = actorLayer(gameMap, "Set-Up")
      check layer.isSome
      let actors = parseActorLayer(layer.get)
      check actors.len > 0
      for actor in actors:
        check actor.actorIndex >= 0
        check actor.direction in 0 .. 3
        check actor.tileX >= 0 and actor.tileX < gameMap.width
        check actor.tileY >= 0 and actor.tileY < gameMap.height

  test "festival actor indices resolve against Data/Characters":
    # assetdump only dumps characters whose HomeRegion is Town, so a Set-Up
    # actor whose vanilla index belongs to a visitor has no name and is
    # skipped by the draw/talk paths. Indices 30, 31, 33 and 34 are that
    # documented gap (Spirit's Eve adds 31/33); anything new here means the
    # roster or a map changed.
    let charsPath = DataDir & "/characters.json"
    let maps = stagedMaps()
    if not fileExists(charsPath):
      echo "  [SKIP] missing ", charsPath
    else:
      var known = initHashSet[int]()
      for node in parseFile(charsPath):
        known.incl node{"festivalActorIndex"}.getInt(-1)
      var unresolved = initHashSet[int]()
      for name in ["Town-EggFestival", "Beach-Luau", "Town-Fair",
                   "Forest-FlowerFestival", "Beach-Jellies",
                   "Forest-IceFestival", "Town-Halloween", "Town-Halloween2",
                 "Town-Christmas"]:
        if name notin maps:
          continue
        let gameMap = loadMap(MapsDir & "/" & name & ".json")
        let actors = parseActorLayer(actorLayer(gameMap, "Set-Up").get)
        for actor in actors:
          if actor.actorIndex notin known:
            unresolved.incl actor.actorIndex
      var documented = initHashSet[int]()
      for index in [30, 31, 33, 34]:
        documented.incl index
      check unresolved == documented
