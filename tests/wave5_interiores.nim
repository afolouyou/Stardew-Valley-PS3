## Wave 5 lane INTERIORES3: the maps staged on 18/12 plus the Coop/Barn
## interiors reached from farm building doors.
##
## Every check is host-only. Map-backed tests skip themselves when
## build/ps3/run/assets is not staged, like the wave-2 location suites.

import std/[options, os, strutils, tables, unittest]
import stardew_ps3/content/[actions, asset_check, data, locations_data, map,
                            warps]
import stardew_ps3/host/locations
import stardew_ps3/render/scene
import stardew_ps3/sim/[collision, model, music_director, world]

const
  Assets = "build/ps3/run/assets"

  Wave5Rows = [
    (locationCommunityCenterRuins, "CommunityCenter_Ruins", true, false),
    (locationCommunityCenterRefurbished, "CommunityCenter_Refurbished", true,
     false),
    (locationCommunityCenterJoja, "CommunityCenter_Joja", true, false),
    (locationWizardHouse, "WizardHouse", true, false),
    (locationWizardHouseBasement, "WizardHouseBasement", true, false),
    (locationSewer, "Sewer", true, false),
    (locationBeach, "Beach", false, true),
    (locationWoods, "Woods", false, true),
    (locationRailroad, "Railroad", false, true),
    (locationTent, "Tent", true, false),
    (locationTunnel, "Tunnel", true, false),
    (locationFishShop, "FishShop", true, false),
    (locationLeahHouse, "LeahHouse", true, false),
    (locationElliottHouse, "ElliottHouse", true, false),
    (locationScienceHouse, "ScienceHouse", true, false),
    (locationSebastianRoom, "SebastianRoom", true, false),
    (locationMarnieBarn, "MarnieBarn", true, false),
    (locationCoop, "Coop", true, false),
    (locationCoop2, "Coop2", true, false),
    (locationCoop3, "Coop3", true, false),
    (locationBarn, "Barn", true, false),
    (locationBarn2, "Barn2", true, false),
    (locationBarn3, "Barn3", true, false)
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

suite "wave 5 location registry":
  test "every new row is a lazy, debug-reachable map":
    for (kind, name, interior, seasonal) in Wave5Rows:
      let def = locationDef(kind)
      check def.name == name
      check def.mapFile == name & ".json"
      check def.interior == interior
      check def.seasonalSheets == seasonal
      check def.debugStart
      check def.lazyLoad
      check locationForName(name) == some(kind)
      check locationForDebugName(def.debugKey) == some(kind)

  test "building interiors are exactly the Coop/Barn maps":
    for (kind, _, _, _) in Wave5Rows:
      let expected = kind in {locationCoop, locationCoop2, locationCoop3,
                              locationBarn, locationBarn2, locationBarn3}
      check locationDef(kind).buildingInterior == expected

  test "Community Center variants share the Town door arrival":
    for kind in [locationCommunityCenterRuins,
                 locationCommunityCenterRefurbished,
                 locationCommunityCenterJoja]:
      check locationDef(kind).spawnX == 32 * 64
      check locationDef(kind).spawnY == 23 * 64

suite "wave 5 action parsing":
  test "Community Center, sewer, hatch and doors map to their kinds":
    check parseMapAction("WarpCommunityCenter").kind ==
      mapActionCommunityCenter
    check parseMapAction("EnterSewer").kind == mapActionEnterSewer
    check parseMapAction("WizardHatch").kind == mapActionWizardHatch
    let door = parseMapAction("Door Maru")
    check door.kind == mapActionDoor
    check door.npcName == "Maru"
    check parseMapAction("Door").kind == mapActionDoor

  test "MagicWarp parses in both Action and TouchAction layouts":
    let action = parseMapAction("MagicWarp WitchHut 11 11 henchmanGone")
    check action.kind == mapActionMagicWarp
    check action.targetName == "WitchHut"
    check (action.targetX, action.targetY) == (11, 11)
    check action.mailRequired == "henchmanGone"
    let touch = parseTouchAction("MagicWarp WitchHut 11 11 henchmanGone")
    check touch.kind == mapActionMagicWarp
    check touch.targetName == "WitchHut"
    check parseTouchAction("MagicWarp nope").kind == mapActionUnsupported

suite "wave 5 music places":
  test "Beach, Woods and Railroad are outdoor, Tunnel is not":
    check placeBeach.isOutdoor
    check placeWoods.isOutdoor
    check placeRailroad.isOutdoor
    check not placeTunnel.isOutdoor

suite "wave 5 asset staging":
  test "every registry map and seasonal sheet is staged inside the slot policy":
    if not fileExists(Assets & "/maps/Town.json"):
      echo "  [SKIP] asset staging: missing ", Assets
    else:
      let report = checkStagedAssets(Assets)
      for problem in report.problems:
        echo "  ", formatProblem(problem)
      check report.problems.len == 0

suite "wave 5 warps and doors":
  test "interior door arrival is the first warp one row above":
    if not fileExists(Assets & "/maps/Coop.json"):
      echo "  [SKIP] interior door arrival: Coop.json not staged"
    else:
      let coop = loadMap(Assets & "/maps/Coop.json")
      check coop.interiorDoorArrival == some((2, 9))
      let barn = loadMap(Assets & "/maps/Barn.json")
      check barn.interiorDoorArrival == some((11, 14))

  test "registered neighbours warp into a walkable tile and back":
    ## Each pair is (source, target name, destination). The destination's
    ## return warp must also land on a walkable source tile.
    let pairs = [
      (locationTown, "Beach", locationBeach),
      (locationBeach, "Town", locationTown),
      (locationForest, "Woods", locationWoods),
      (locationWoods, "Forest", locationForest),
      (locationMountain, "Railroad", locationRailroad),
      (locationRailroad, "Mountain", locationMountain),
      (locationMountain, "Tent", locationTent),
      (locationTent, "Mountain", locationMountain),
      (locationBackwoods, "Tunnel", locationTunnel),
      (locationTunnel, "Backwoods", locationBackwoods)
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
          var back: Option[MapWarp]
          for warp in locations.gWarps[dst]:
            if warp.targetName == locationDef(src).name:
              back = some(warp)
              break
          check back.isSome
          if back.isSome:
            let exitWarp = back.get
            let approachX = min(max(exitWarp.sourceX, 0),
                               locations.gMaps[dst].width - 1)
            let approachY = min(max(exitWarp.sourceY, 0),
                               locations.gMaps[dst].height - 1)
            check locations.gMaps[dst].isRectPassable(
              farmerBox(approachX * 64, approachY * 64))
            check locations.gMaps[src].isRectPassable(
              farmerBox(exitWarp.targetX * 64, exitWarp.targetY * 64))

  test "door actions land on walkable interior tiles":
    if not fileExists(Assets & "/maps/Beach.json"):
      echo "  [SKIP] door actions: Beach.json not staged"
    else:
      for (doorMap, doorTarget, interior) in [
          (locationBeach, "FishShop", locationFishShop),
          (locationBeach, "ElliottHouse", locationElliottHouse),
          (locationForest, "LeahHouse", locationLeahHouse),
          (locationForest, "WizardHouse", locationWizardHouse),
          (locationMountain, "ScienceHouse", locationScienceHouse)]:
        check loadStaged(doorMap)
        check loadStaged(interior)
        var arrival: Option[tuple[x, y: int]]
        for layer in locations.gMaps[doorMap].layers:
          for key, props in layer.tileProperties:
            if not props.hasKey("Action"):
              continue
            let action = parseMapAction(props["Action"])
            if action.targetName == doorTarget and
               action.kind in {mapActionWarp, mapActionLockedDoorWarp,
                               mapActionMagicWarp}:
              arrival = some((action.targetX, action.targetY))
        check arrival.isSome
        if arrival.isSome:
          check locations.gMaps[interior].isRectPassable(
            farmerBox(arrival.get.x * 64, arrival.get.y * 64))

  test "Community Center door reaches a walkable tile in all three variants":
    if not fileExists(Assets & "/maps/Town.json"):
      echo "  [SKIP] Community Center: Town.json not staged"
    else:
      check loadStaged(locationTown)
      var doorFound = false
      for layer in locations.gMaps[locationTown].layers:
        for _, props in layer.tileProperties:
          if props.hasKey("Action") and
             parseMapAction(props["Action"]).kind == mapActionCommunityCenter:
            doorFound = true
      check doorFound
      for kind in [locationCommunityCenterRuins,
                   locationCommunityCenterRefurbished,
                   locationCommunityCenterJoja]:
        check loadStaged(kind)
        check locations.gMaps[kind].isRectPassable(farmerBox(32 * 64, 23 * 64))

suite "wave 5 command budget":
  test "each new map builds a scene well under the 8192 command cap":
    let world = newFarmWorld(loadMap(Assets & "/maps/Coop.json"),
                             initGameSave(), emptyContent(), 7)
    for (kind, name, interior, _) in Wave5Rows:
      if not fileExists(Assets & "/maps/" & name & ".json"):
        continue
      locations.AssetRoot = Assets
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
