## Wave 15 performance lane: heap reductions and the map-cache budget.
##
## The save document keeps the typed state plus the original XML bytes, but
## the parsed XmlNode tree (~37 MB on a real 1.6 save) can be dropped between
## saves and rebuilt identically. These tests pin that contract: byte-exact
## round-trip, summary without the tree, stable output across release/rebuild
## cycles, and the small-fixture exemption.

import std/[os, strutils, unittest]

import bones_rhi

import stardew_ps3/[fileio, save_xml]
import stardew_ps3/content/[data, map]
import stardew_ps3/host/locations
import stardew_ps3/render/[hud_view, scene, texture]
import stardew_ps3/sim/[model, world]

const
  SeedPath = "assets/save_seed.xml"
  Assets = "build/ps3/run/assets"
  ScreenW = 1280
  ScreenH = 720
  SceneCommandCeiling = 6000
    ## The 8192-command FIFO truncates silently; the project target is
    ## <= 6000, and the measured Town scene on device is ~1032.
  SmallSave = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>" &
    "<SaveGame><player><name>Ana</name><items /></player></SaveGame>"

suite "wave15 performance: save tree release":
  test "releasing the parsed tree keeps summary, state and bytes usable":
    if not fileExists(SeedPath):
      skip()
    else:
      var save = loadSaveXml(readTextFile(SeedPath))
      check not save.root.isNil
      let summary = save.summary
      let original = save.originalXml
      let before = getOccupiedMem()
      check save.releaseDom()
      let after = getOccupiedMem()
      check save.root.isNil
      check after < before
      # The seed's tree is tens of MB; a weak bound keeps the assertion
      # meaningful without depending on allocator details across machines.
      check before - after > 10 * 1024 * 1024
      # summary survives on the captured disconnectLocation.
      check save.summary.currentLocation == summary.currentLocation
      check save.summary.money == summary.money
      # An untouched document still returns the exact original bytes.
      check save.toXml() == original
      # A typed change rebuilds the tree and serializes it.
      save.state.farmer.money = summary.money + 12345
      let written = save.toXml()
      check written != original
      check ("<money>" & $(summary.money + 12345) & "</money>") in written
      let reloaded = loadSaveXml(written)
      check reloaded.state.farmer.money == summary.money + 12345
      # The rebuilt document can be released again.
      check save.releaseDom()
      check save.root.isNil

  test "release and rebuild cycles are byte-stable":
    if not fileExists(SeedPath):
      skip()
    else:
      var save = loadSaveXml(readTextFile(SeedPath))
      let money = save.state.farmer.money + 7
      save.state.farmer.money = money
      let first = save.toXml()
      for _ in 0 .. 2:
        check save.releaseDom()
        check save.root.isNil
        check save.toXml() == first
      check loadSaveXml(first).state.farmer.money == money

  test "small documents stay resident":
    var save = loadSaveXml(SmallSave)
    check not save.root.isNil
    check not save.releaseDom()
    check not save.root.isNil
    check save.toXml() == SmallSave

suite "wave15 performance: map cache":
  test "LRU selection keeps pinned entries and leaves untracked maps alone":
    let loaded = [true, true, true, true, true, true, true, true]
    let lastUsed = [uint32 1, 2, 3, 4, 5, 6, 0, 8]
    let pinned = [true, false, false, false, false, false, false, false]
    let victims = selectMapEvictions(loaded, lastUsed, pinned, 4)
    check victims.len == 4
    check 0 notin victims          # current location is pinned
    check 6 notin victims          # no LRU history: injected map, untouched
    check victims == @[1, 2, 3, 4]  # least recently used tracked maps

  test "nothing is evicted under the limit":
    let loaded = [true, true, false]
    let lastUsed = [uint32 1, 2, 0]
    let pinned = [true, false, false]
    check selectMapEvictions(loaded, lastUsed, pinned, 6).len == 0

# --- scene budget harness ----------------------------------------------------
#
# Assembles the real staged maps through the same useLocation path the game
# uses, builds the world command stream with the headless bones_rhi backend and
# checks the 8192 FIFO budget (project target <= 6000) plus the 15 texture
# slots. Counts are a floor of the device scenes: NPCs, particles, overlays and
# the HUD widgets drawn by ps3_main are not part of buildFarmScene.

proc measureScene(location: LocationKind): tuple[commands, textures: int] =
  AssetRoot = Assets
  locationHooks.uploadSlot =
    proc(slot: int, tex: var Texture) = tex.rgba = @[]
  let farmMap = loadMap(Assets & "/maps/Farm.json")
  let content = loadContent(Assets & "/data", lazyShops = true)
  var state = initGameSave()
  state.farmer.positionX = 64 * 32
  state.farmer.positionY = 64 * 20
  let world = newFarmWorld(farmMap, state, content, 7)
  useLocation(world, location, 0, 0, initial = true)
  if gView.error.len > 0:
    return (0, 0)
  discard rhiInit(ScreenW, ScreenH, nil, 0)
  var buffer = newSeq[RhiCmd](RhiMaxCommands)
  gView.buildFarmScene(world, ScreenW, ScreenH)
  var n = 0
  for quad in gView.quads:
    if n >= buffer.len:
      break
    emitSceneQuad(addr buffer[0], n, quad)
    inc n
  discard rhiDraw(addr buffer[0], n)
  let stats = rhiStats()
  check stats.dropped == 0
  for tex in gView.bank:
    if tex.width > 0 and tex.height > 0:
      inc result.textures
  result.commands = int(stats.submitted)

suite "wave15 performance: scene budget":
  test "Town, Volcano, Cinema, AnimalShop and MasteryCave fit the budget":
    if not fileExists(Assets & "/maps/Town.json"):
      skip()
    else:
      # The live game always keeps the Farm parsed (world.farmMap and the day
      # pass read it), so the cache test starts from the same baseline.
      AssetRoot = Assets
      ensureLocationMap(locationFarm)
      let scenes = [
        (locationTown, "Town"),
        (locationVolcanoDungeon5, "Volcano5"),
        (locationMovieTheater, "MovieTheater"),
        (locationAnimalShop, "AnimalShop"),
        (locationMasteryCave, "MasteryCave")]
      for (location, label) in scenes:
        let cost = measureScene(location)
        checkpoint(label)
        check cost.commands > 0
        check cost.commands <= SceneCommandCeiling
        check cost.textures <= RhiTextureSlots
      # Visiting more locations than the cache holds must not grow it: the
      # current map and the Farm stay pinned, the rest reload lazily.
      discard measureScene(locationSeedShop)
      discard measureScene(locationScienceHouse)
      check loadedMapCount() <= MapCacheLimit
      check gMaps[locationFarm].width > 0
