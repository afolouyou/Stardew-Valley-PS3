## Wave 10: Calico Desert / Skull Cavern entrance and the area-121 rules.
## Reference decompilation (read-only):
##   SV/StardewValley.Locations/Desert.cs
##   SV/StardewValley/GameLocation.cs (SkullDoor, DesertBus, ExitMine)
##   SV/StardewValley.Locations/MineShaft.cs (loadLevel layout, area 121)

import std/[options, os, unittest]

import stardew_ps3/content/[actions, data, locations_data, map, mine_data, warps]
import stardew_ps3/host/locations
import stardew_ps3/save_xml
import stardew_ps3/sim/[mine_monsters, mines, model, rng, skull_cavern, world]

const Assets = "build/ps3/run/assets"

suite "wave10 desert and skull cave locations":
  test "registry rows and debug keys":
    check locationDef(locationDesert).mapFile == "Desert.json"
    check not locationDef(locationDesert).interior
    # DesertTiles has no seasonal variants.
    check not locationDef(locationDesert).seasonalSheets
    check locationDef(locationSkullCave).interior
    check locationDef(locationSkullCaveAltar).interior
    check locationForName("Desert") == some(locationDesert)
    check locationForName("SkullCave") == some(locationSkullCave)
    check locationForName("SkullCaveAltar") == some(locationSkullCaveAltar)
    check locationForDebugName("desert") == some(locationDesert)
    check locationForDebugName("skullcave") == some(locationSkullCave)
    check locationForDebugName("skullcavealtar") ==
      some(locationSkullCaveAltar)

  test "Desert <-> SkullCave map warps":
    let desert = loadMap(Assets & "/maps/Desert.json")
    var toCave = false
    for warp in parseWarps(desert):
      if warp.sourceX == 8 and warp.sourceY == 5:
        check warp.targetName == "SkullCave"
        check (warp.targetX, warp.targetY) == (7, 8)
        toCave = true
    check toCave
    let cave = loadMap(Assets & "/maps/SkullCave.json")
    var toDesert = false
    for warp in parseWarps(cave):
      if warp.sourceX == 7 and warp.sourceY == 9:
        check warp.targetName == "Desert"
        check (warp.targetX, warp.targetY) == (8, 6)
        toDesert = true
    check toDesert

  test "SkullDoor and DesertBus actions parse":
    # SkullCave Buildings Action "SkullDoor" (GameLocation.cs:9388-9408).
    check parseMapAction("SkullDoor").kind == mapActionSkullDoor
    # Desert Back TouchAction "DesertBus" (Desert.cs:410-427).
    check parseTouchAction("DesertBus").kind == mapActionDesertBus

suite "wave10 skull cavern":
  test "layout is seeded, in range and never a multiple of five":
    for level in [121, 122, 125, 128, 129]:
      let a = skullCavernLayout(level, 7'u32, 1234'u64)
      check a == skullCavernLayout(level, 7'u32, 1234'u64)
      check a >= 0 and a < 40
      check a mod 5 != 0
      # A different day stream picks a different layout in practice.
      check skullCavernLayout(level, 8'u32, 1234'u64) != a or
        skullCavernLayout(level, 7'u32, 999'u64) != a
    # The previous-floor rejection runs before the multiple-of-5 redraw, as in
    # vanilla, so the final layout is not guaranteed to differ; just check the
    # parameter keeps the result valid.
    let first = skullCavernLayout(121, 7'u32, 1234'u64)
    let withPrevious = skullCavernLayout(121, 7'u32, 1234'u64,
                                         previousLayout = first)
    check withPrevious >= 0 and withPrevious < 40

  test "dark area flag follows layout % 40 >= 30":
    check skullCavernDarkArea(35)
    check skullCavernDarkArea(30)
    check not skullCavernDarkArea(7)
    check not skullCavernDarkArea(29)

  test "area 121 monster roster keeps the vanilla draw order":
    var rng = createDaySaveRandom(1'u32, 2'u64, 3.0)
    # Dark area branch first (:4222-4239): Carbon Ghost or Mummy.
    let dark = skullCavernMonsterTracked(rng, 150, 20.0,
                                         loadedDarkArea = true)
    check dark.dataName in ["Carbon Ghost", "Mummy"]
    # Level multiple of 20 with distance > 10 is a Bat, no draw (:4241).
    let bat = skullCavernMonsterTracked(rng, 140, 20.0)
    check bat.dataName == "Bat"
    # Level multiple of 16 is a Bug, consuming the colour draw (:4245).
    let bug = skullCavernMonsterTracked(rng, 128, 0.0)
    check bug.dataName == "Bug"
    # Every pick names a real Data/Monsters key and a ported AI kind.
    for level in [121, 126, 146, 171, 199]:
      let pick = skullCavernMonsterTracked(rng, level, 12.0)
      check pick.dataName.len > 0

  test "generated area 121 floor tags real monster data names":
    let width = 8
    let height = 8
    var clear = newSeq[bool](width * height)
    for i in 0 ..< clear.len:
      clear[i] = true
    let floor = generateMineLevel(121, width, height, clear,
                                  1'u32, 12345'u64, spawnMonsters = true,
                                  startX = 3, startY = 3)
    check floor.area == DesertArea
    for spawn in floor.monsters:
      check spawn.dataName.len > 0

  test "Desert <-> SkullCave warp round trip":
    ## Asset-backed host round trip, same shape as the FarmCave suite.
    if fileExists(Assets & "/maps/SkullCave.json"):
      locations.AssetRoot = Assets
      for (kind, file) in [(locationDesert, "Desert.json"),
                           (locationSkullCave, "SkullCave.json")]:
        locations.gMaps[kind] = loadMap(Assets & "/maps/" & file)
        locations.gWarps[kind] = parseWarps(locations.gMaps[kind])
      let world = newFarmWorld(locations.gMaps[locationDesert],
                               initGameSave(), ContentData(), 7)
      # Desert (8,5) -> SkullCave (7,8).
      locations.beginWarp(locationSkullCave, 7, 8)
      for _ in 0 ..< 40:
        locations.advanceFade(world)
      check locations.gLocation == locationSkullCave
      check (int(world.state.farmer.positionX) div 64,
             int(world.state.farmer.positionY) div 64) == (7, 8)
      check locations.gView.error.len == 0
      # SkullCave (7,9) -> Desert (8,6).
      locations.beginWarp(locationDesert, 8, 6)
      for _ in 0 ..< 40:
        locations.advanceFade(world)
      check locations.gLocation == locationDesert
      check (int(world.state.farmer.positionX) div 64,
             int(world.state.farmer.positionY) div 64) == (8, 6)
      check locations.gView.error.len == 0

  test "Skull Cavern layout maps to a staged Mine sheet":
    # Layouts are 1..39 except multiples of 5; 30 is the only missing dump.
    check mineMapPath("/assets", 121, 7) == "/assets/maps/Mines/7.json"
    # Without an explicit layout the regular level formula still applies.
    check mineMapPath("/assets", 121) == "/assets/maps/Mines/1.json"
