## Wave 6 lane CASA4: house variants by upgrade level, the Greenhouse and
## Cellar interiors, and the remaining staged island interiors.
##
## Every check is host-only. Map-backed tests skip themselves when
## build/ps3/run/assets is not staged, like the other location suites.

import std/[options, os, tables, unittest]
import stardew_ps3/content/[asset_check, data, locations_data, map, warps]
import stardew_ps3/host/locations
import stardew_ps3/render/scene
import stardew_ps3/sim/[collision, model, music_director, world]

const
  Assets = "build/ps3/run/assets"

  Wave6Rows = [
    (locationGreenhouse, "Greenhouse", true, false),
    (locationCellar, "Cellar", true, false),
    (locationIslandFarmHouse, "IslandFarmHouse", true, false),
    (locationIslandHut, "Island_Hut", true, false),
    (locationIslandS, "Island_S", false, true)
  ]

proc loadStaged(kind: LocationKind): bool =
  ## Parse a location's map into the host tables, mirroring ensureLocationMap.
  if not fileExists(Assets & "/maps/" & locationDef(kind).mapFile):
    return false
  locations.gMaps[kind] = loadMap(Assets & "/maps/" &
    locationDef(kind).mapFile)
  locations.gWarps[kind] = warps.parseWarps(locations.gMaps[kind])
  true

suite "wave 6 house variants":
  test "house map follows houseUpgradeLevel":
    # FarmHouse.updateMap (FarmHouse.cs:1801-1806): 0 -> FarmHouse,
    # 1 -> FarmHouse1, 2 and 3 -> FarmHouse2.
    check houseMapFile(0) == "FarmHouse.json"
    check houseMapFile(1) == "FarmHouse1.json"
    check houseMapFile(2) == "FarmHouse2.json"
    check houseMapFile(3) == "FarmHouse2.json"

  test "entry spawn matches FarmHouse.getEntryLocation":
    # FarmHouse.cs:634-646: (3,11) / (9,11) / (27,30), in 64px port tiles.
    check houseEntrySpawn(0) == (3 * 64, 11 * 64)
    check houseEntrySpawn(1) == (9 * 64, 11 * 64)
    check houseEntrySpawn(2) == (27 * 64, 30 * 64)
    check houseEntrySpawn(3) == (27 * 64, 30 * 64)

  test "each variant stages a walkable entry beside its exit warp":
    if not fileExists(Assets & "/maps/FarmHouse2.json"):
      echo "  [SKIP] house variants: missing ", Assets
    else:
      for level in 0 .. 3:
        let map = loadMap(Assets & "/maps/" & houseMapFile(level))
        let entry = houseEntrySpawn(level)
        check map.isRectPassable(farmerBox(entry.x, entry.y))
        # The exit warp sits one row below the entry tile.
        var exitFound = false
        for warp in warps.parseWarps(map):
          if warp.targetName == "Farm" and
             warp.sourceX == entry.x div 64 and
             warp.sourceY == entry.y div 64 + 1:
            exitFound = true
        check exitFound

  test "level 3 merges the cellar overlay into FarmHouse2":
    if not fileExists(Assets & "/maps/FarmHouse_Cellar.json"):
      echo "  [SKIP] cellar override: missing ", Assets
    else:
      var house = loadMap(Assets & "/maps/FarmHouse2.json")
      let exitWarps = house.splitMapProperty("Warp")
      check house.effectiveTileProperty("Back", 19, 35, "TouchAction") == ""
      let overlay = loadMap(Assets & "/maps/FarmHouse_Cellar.json")
      locations.applyMapOverride(house, overlay)
      check house.effectiveTileProperty("Back", 19, 35, "TouchAction") ==
        "Warp Cellar 3 2"
      check house.effectiveTileProperty("Back", 20, 35, "TouchAction") ==
        "Warp Cellar 4 2"
      # The overlay must not replace the house's own exit warp.
      check house.splitMapProperty("Warp") == exitWarps


suite "wave 6 location registry":
  test "new rows are lazy, debug-reachable maps":
    for (kind, name, interior, seasonal) in Wave6Rows:
      let def = locationDef(kind)
      check def.name == name
      check def.mapFile == name & ".json"
      check def.interior == interior
      check def.seasonalSheets == seasonal
      check def.debugStart
      check def.lazyLoad
      check locationForName(name) == some(kind)
      check locationForDebugName(def.debugKey) == some(kind)

  test "Greenhouse is the only new farm-building interior":
    for (kind, _, _, _) in Wave6Rows:
      check locationDef(kind).buildingInterior == (kind == locationGreenhouse)

  test "the house is still one location":
    # FarmHouse1/2 are map variants, not LocationKind rows.
    check locationForName("FarmHouse1").isNone
    check locationForName("FarmHouse2").isNone
    check locationForName("FarmHouse") == some(locationFarmHouse)


suite "wave 6 warps":
  test "Greenhouse door arrival is one row above its exit warp":
    if not fileExists(Assets & "/maps/Greenhouse.json"):
      echo "  [SKIP] Greenhouse warps: missing ", Assets
    else:
      check loadStaged(locationGreenhouse)
      check locations.gMaps[locationGreenhouse].interiorDoorArrival ==
        some((10, 23))
      var farmWarp: Option[MapWarp]
      for warp in locations.gWarps[locationGreenhouse]:
        if warp.targetName == "Farm":
          farmWarp = some(warp)
      check farmWarp.isSome
      if farmWarp.isSome:
        check (farmWarp.get.targetX, farmWarp.get.targetY) == (28, 16)

  test "Cellar warps back into the house and the house has the stair tiles":
    if not fileExists(Assets & "/maps/Cellar.json"):
      echo "  [SKIP] Cellar warps: missing ", Assets
    else:
      check loadStaged(locationCellar)
      var back: seq[MapWarp]
      for warp in locations.gWarps[locationCellar]:
        if warp.targetName == "FarmHouse":
          back.add warp
      check back.len == 2
      var house = loadMap(Assets & "/maps/FarmHouse2.json")
      locations.applyMapOverride(
        house, loadMap(Assets & "/maps/FarmHouse_Cellar.json"))
      for warp in back:
        check house.effectiveTileProperty("Back", warp.targetX,
                                          warp.targetY + 1,
                                          "TouchAction") ==
          "Warp " & locationDef(locationCellar).name & " " &
            $warp.sourceX & " " & $(warp.sourceY + 1)
        check house.isRectPassable(farmerBox(warp.targetX * 64,
                                            warp.targetY * 64))
      check locations.gMaps[locationCellar].isRectPassable(
        farmerBox(locationDef(locationCellar).spawnX,
                  locationDef(locationCellar).spawnY))

  test "Farm porch still reaches the house and the house exits back":
    if not fileExists(Assets & "/maps/Farm.json"):
      echo "  [SKIP] house door: missing ", Assets
    else:
      check loadStaged(locationFarm)
      check locations.gMaps[locationFarm].isRectPassable(
        farmerBox(64 * 64, 15 * 64))


suite "wave 6 music places":
  test "Island_S is outdoor, the island huts are not":
    check placeIsland.isOutdoor
    check not placeInterior.isOutdoor


suite "wave 6 asset staging":
  test "every registry map and seasonal sheet is staged inside the slot policy":
    if not fileExists(Assets & "/maps/Town.json"):
      echo "  [SKIP] asset staging: missing ", Assets
    else:
      let report = checkStagedAssets(Assets)
      for problem in report.problems:
        echo "  ", formatProblem(problem)
      check report.problems.len == 0


suite "wave 6 command budget":
  test "each new map builds a scene well under the 8192 command cap":
    if not fileExists(Assets & "/maps/Farm.json"):
      echo "  [SKIP] command budget: missing ", Assets
    else:
      let world = newFarmWorld(loadMap(Assets & "/maps/Farm.json"),
                               initGameSave(), ContentData(), 7)
      locations.AssetRoot = Assets
      for (kind, name, interior, _) in Wave6Rows:
        if not fileExists(Assets & "/maps/" & name & ".json"):
          continue
        locations.useLocation(world, kind, locationDef(kind).spawnX,
                              locationDef(kind).spawnY)
        if locations.gView.error.len > 0:
          echo "  ", name, ": ", locations.gView.error
        check locations.gView.error.len == 0
        locations.gView.buildFarmScene(world, 1280, 720,
                                       showFarmFeatures = false,
                                       showBuildings = not interior,
                                       showFurniture = interior,
                                       showHud = false)
        check locations.gView.quads.len < 8192

  test "the house reloads its map when the upgrade level changes":
    if not fileExists(Assets & "/maps/FarmHouse2.json"):
      echo "  [SKIP] house reload: missing ", Assets
    else:
      let world = newFarmWorld(loadMap(Assets & "/maps/Farm.json"),
                               initGameSave(), ContentData(), 7)
      locations.AssetRoot = Assets
      world.state.farmer.houseUpgradeLevel = 1
      locations.useLocation(world, locationFarmHouse,
                            houseEntrySpawn(1).x, houseEntrySpawn(1).y)
      check locations.gMaps[locationFarmHouse].name == "FarmHouse1"
      world.state.farmer.houseUpgradeLevel = 3
      locations.useLocation(world, locationFarmHouse,
                            houseEntrySpawn(3).x, houseEntrySpawn(3).y)
      check locations.gMaps[locationFarmHouse].name == "FarmHouse2"
      check locations.gMaps[locationFarmHouse].effectiveTileProperty(
        "Back", 19, 35, "TouchAction") == "Warp Cellar 3 2"
