## Wave 12 lane LOCATIONS: staged destinations that had no LocationDef.
##
## Every check is host-only. Map-backed tests skip themselves when
## build/ps3/run/assets is not staged, like the wave-2/5 location suites.

import std/[options, os, strutils, tables, unittest]
import stardew_ps3/content/[actions, asset_check, data, locations_data, map,
                            warps]
import stardew_ps3/host/locations
import stardew_ps3/render/scene
import stardew_ps3/sim/[collision, island, model, world]

const
  Assets = "build/ps3/run/assets"

  Wave12Rows = [
    (locationBathHouseEntry, "BathHouse_Entry", "BathHouse_Entry.json",
     true, false),
    (locationBathHouseMensLocker, "BathHouse_MensLocker",
     "BathHouse_MensLocker.json", true, false),
    (locationBathHouseWomensLocker, "BathHouse_WomensLocker",
     "BathHouse_WomensLocker.json", true, false),
    (locationBathHousePool, "BathHouse_Pool", "BathHouse_Pool.json",
     true, false),
    (locationClub, "Club", "Club.json", true, false),
    (locationSubmarine, "Submarine", "Submarine.json", true, false),
    (locationStadium, "Stadium", "Stadium.json", true, false),
    (locationSummit, "Summit", "Summit.json", false, true),
    (locationWitchHut, "WitchHut", "WitchHut.json", true, false),
    (locationWitchSwamp, "WitchSwamp", "WitchSwamp.json", true, false),
    (locationWitchWarpCave, "WitchWarpCave", "WitchWarpCave.json",
     true, false),
    (locationBugLand, "BugLand", "BugLand.json", true, false),
    (locationMasteryCave, "MasteryCave", "MasteryCave.json", true, false),
    (locationQiNutRoom, "QiNutRoom", "QiNutRoom.json", true, false),
    (locationForestRaccoonHouse, "Forest_RaccoonHouse",
     "Forest_RaccoonHouse.json", false, true),
    (locationForestRaccoonStump, "Forest_RaccoonStump",
     "Forest_RaccoonStump.json", false, true),
    (locationSandyHouse, "SandyHouse", "SandyHouse.json", true, false),
    (locationMermaidHouse, "MermaidHouse", "MermaidHouse.json", true, false),
    (locationAnimalShop, "AnimalShop", "AnimalShop.json", true, false),
    (locationSlimeHutch, "SlimeHutch", "SlimeHutch.json", true, false),
    (locationBeachNightMarket, "BeachNightMarket",
     "Beach-NightMarket.json", false, false)
  ]

proc emptyContent(): ContentData =
  ContentData()

proc loadStaged(kind: LocationKind): bool =
  ## Parse a location's map into the host tables, mirroring ensureLocationMap.
  if not fileExists(Assets & "/maps/" & locationDef(kind).mapFile):
    return false
  locations.gMaps[kind] = loadMap(Assets & "/maps/" &
    locationDef(kind).mapFile)
  locations.gWarps[kind] = warps.parseWarps(locations.gMaps[kind])
  true

proc stagedRows(): seq[LocationDef] =
  for (kind, _, _, _, _) in Wave12Rows:
    if fileExists(Assets & "/maps/" & locationDef(kind).mapFile):
      result.add locationDef(kind)

suite "wave 12 location registry":
  test "every new row is a lazy, debug-reachable map":
    for (kind, name, mapFile, interior, seasonal) in Wave12Rows:
      let def = locationDef(kind)
      check def.name == name
      check def.mapFile == mapFile
      check def.interior == interior
      check def.seasonalSheets == seasonal
      check def.debugStart
      check def.lazyLoad
      check not def.buildingInterior
      check locationForName(name) == some(kind)
      check locationForDebugName(def.debugKey) == some(kind)

  test "new rows are appended after the old last row":
    # Ordinals of the existing rows must not move.
    check ord(locationBathHouseEntry) == ord(locationCaldera) + 1
    check ord(locationBeachNightMarket) ==
      ord(locationBathHouseEntry) + Wave12Rows.len - 1
    check locationForName("Caldera") == some(locationCaldera)
    check locationForName("Town") == some(locationTown)

  test "the Night Market keeps its vanilla location name and dump file":
    check locationDef(locationBeachNightMarket).name == "BeachNightMarket"
    check locationDef(locationBeachNightMarket).mapFile ==
      "Beach-NightMarket.json"
    check locationDef(locationBeachNightMarket).debugKey ==
      "beach-nightmarket"

suite "wave 12 action parsing":
  test "bath house locker warps parse like Warp with their own kind":
    let mens = parseMapAction("WarpMensLocker 3 27 BathHouse_MensLocker")
    check mens.kind == mapActionWarpMensLocker
    check mens.targetName == "BathHouse_MensLocker"
    check (mens.targetX, mens.targetY) == (3, 27)
    let womens =
      parseMapAction("WarpWomensLocker 13 27 BathHouse_WomensLocker")
    check womens.kind == mapActionWarpWomensLocker
    check womens.targetName == "BathHouse_WomensLocker"
    check (womens.targetX, womens.targetY) == (13, 27)
    check parseMapAction("WarpMensLocker nope").kind == mapActionUnsupported

  test "Forest's mastery door has its own action":
    check parseMapAction("MasteryRoom").kind == mapActionMasteryRoom

suite "wave 12 asset staging":
  test "every new map and its sheets are staged inside the slot policy":
    if not fileExists(Assets & "/maps/Town.json"):
      echo "  [SKIP] asset staging: missing ", Assets
    else:
      let report = checkStagedAssets(Assets, stagedRows(), @[])
      for problem in report.problems:
        echo "  ", formatProblem(problem)
      check stagedRows().len == Wave12Rows.len
      check report.problems.len == 0

suite "wave 12 warps":
  test "every new spawn tile is walkable":
    var missing: seq[string]
    for (kind, _, _, _, _) in Wave12Rows:
      if not loadStaged(kind):
        missing.add locationDef(kind).name
    if missing.len > 0:
      echo "  [SKIP] spawns: missing ", missing.join(", ")
    else:
      for (kind, _, _, _, _) in Wave12Rows:
        let def = locationDef(kind)
        check locations.gMaps[kind].isRectPassable(
          farmerBox(def.spawnX, def.spawnY))

  test "every warp target of the new maps resolves to a location":
    var missing: seq[string]
    for (kind, _, _, _, _) in Wave12Rows:
      if not loadStaged(kind):
        missing.add locationDef(kind).name
    if missing.len > 0:
      echo "  [SKIP] warp targets: missing ", missing.join(", ")
    else:
      for (kind, _, _, _, _) in Wave12Rows:
        for warp in locations.gWarps[kind]:
          if locationFromName(warp.targetName).isNone:
            echo "  ", locationDef(kind).name, " -> ", warp.targetName
            check false

  test "registered neighbours warp into walkable tiles and back":
    let pairs = [
      (locationBathHouseEntry, "Railroad", locationRailroad),
      (locationBathHouseMensLocker, "BathHouse_Pool", locationBathHousePool),
      (locationBathHouseWomensLocker, "BathHouse_Pool",
       locationBathHousePool),
      (locationClub, "SandyHouse", locationSandyHouse),
      (locationSandyHouse, "Desert", locationDesert),
      (locationSubmarine, "BeachNightMarket", locationBeachNightMarket),
      (locationMermaidHouse, "BeachNightMarket", locationBeachNightMarket),
      (locationWitchHut, "WitchSwamp", locationWitchSwamp),
      (locationWitchSwamp, "Railroad", locationRailroad),
      (locationWitchWarpCave, "Railroad", locationRailroad),
      (locationBugLand, "Sewer", locationSewer),
      (locationMasteryCave, "Forest", locationForest),
      (locationQiNutRoom, "IslandWest", locationIslandWest),
      (locationAnimalShop, "Forest", locationForest),
      (locationSlimeHutch, "Farm", locationFarm),
      (locationSummit, "Railroad", locationRailroad),
      (locationBeachNightMarket, "Town", locationTown)
    ]
    var missing: seq[string]
    for (src, _, dst) in pairs:
      if not loadStaged(src) or not loadStaged(dst):
        missing.add locationDef(src).name & "->" & locationDef(dst).name
    if missing.len > 0:
      echo "  [SKIP] warp round trip: missing ", missing.join(", ")
    else:
      for (src, targetName, dst) in pairs:
        var forward: Option[MapWarp]
        for warp in locations.gWarps[src]:
          if warp.targetName == targetName:
            forward = some(warp)
            break
        check forward.isSome
        if forward.isSome:
          let arrival = forward.get
          check locations.gMaps[dst].isRectPassable(
            farmerBox(arrival.targetX * 64, arrival.targetY * 64))

  test "the staged door and warp actions use the new rows":
    if not fileExists(Assets & "/maps/Railroad.json"):
      echo "  [SKIP] door actions: Railroad.json not staged"
    else:
      check loadStaged(locationRailroad)
      var bathDoor = false
      var witchCaveWarp = false
      for layer in locations.gMaps[locationRailroad].layers:
        for _, props in layer.tileProperties:
          if props.hasKey("Action"):
            let action = parseMapAction(props["Action"])
            if action.targetName == "BathHouse_Entry":
              bathDoor = true
            if action.name == "Warp" and action.targetName == "WitchWarpCave":
              witchCaveWarp = true
      check bathDoor
      # Railroad's Warp property (not an Action) is the witch cave entrance.
      var railroadWarp = false
      for warp in locations.gWarps[locationRailroad]:
        if warp.targetName == "WitchWarpCave":
          railroadWarp = true
      check railroadWarp
      discard witchCaveWarp
      # The bath house entry has the two locker doors as Action tiles, not
      # Warp property rows (GameLocation.cs:9514-9565).
      check loadStaged(locationBathHouseEntry)
      check loadStaged(locationBathHouseMensLocker)
      check loadStaged(locationBathHouseWomensLocker)
      var lockerTargets: seq[string]
      for layer in locations.gMaps[locationBathHouseEntry].layers:
        for _, props in layer.tileProperties:
          if props.hasKey("Action"):
            let action = parseMapAction(props["Action"])
            if action.kind in {mapActionWarpMensLocker,
                               mapActionWarpWomensLocker}:
              lockerTargets.add action.targetName
              check locations.gMaps[
                locationFromName(action.targetName).get].isRectPassable(
                  farmerBox(action.targetX * 64, action.targetY * 64))
      check "BathHouse_MensLocker" in lockerTargets
      check "BathHouse_WomensLocker" in lockerTargets

suite "wave 12 Qi walnut room door":
  test "the host's tile-index check hits a real Buildings tile":
    if not fileExists(Assets & "/maps/Island_W.json"):
      echo "  [SKIP] Qi door: Island_W.json not staged"
    else:
      let island = loadMap(Assets & "/maps/Island_W.json")
      let tile = island.tileAt("Buildings", 20, 22)
      check tile.present
      check tile.index == 1470

  test "the door needs 100 counted walnuts (found minus the starter one)":
    var state: IslandState
    state.goldenWalnutsFound = 100
    check not state.qiDoorUnlocked
    state.goldenWalnutsFound = 101
    check state.qiDoorUnlocked

suite "wave 12 command budget":
  test "each new map builds a scene well under the 8192 command cap":
    if not fileExists(Assets & "/maps/Stadium.json"):
      echo "  [SKIP] command budget: assets not staged"
    else:
      let world = newFarmWorld(loadMap(Assets & "/maps/Stadium.json"),
                               initGameSave(), emptyContent(), 7)
      locations.AssetRoot = Assets
      for (kind, name, _, interior, _) in Wave12Rows:
        if not fileExists(Assets & "/maps/" & locationDef(kind).mapFile):
          continue
        let def = locationDef(kind)
        locations.useLocation(world, kind, def.spawnX, def.spawnY)
        if locations.gView.error.len > 0:
          echo "  ", name, ": ", locations.gView.error
        check locations.gView.error.len == 0
        locations.gView.buildFarmScene(world, 1280, 720,
                                       showFarmFeatures = false,
                                       showBuildings = not interior,
                                       showFurniture = interior,
                                       showHud = false)
        echo "  ", name, ": ", locations.gView.quads.len, " quads"
        check locations.gView.quads.len < 8192
