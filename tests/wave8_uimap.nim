## Wave 8 UI-MAP lane: Data/WorldMap parsing, map-page cursor/marker math and
## the Collections counters, plus a command-budget check for both pages at
## 720p and 1080p.

import std/[json, options, os, tables, unittest]

import bones_rhi
import text

import stardew_ps3/content/world_map_data
import stardew_ps3/render/[font, pages_menu, slots, texture]
import stardew_ps3/ui/[game_menu, layout, menu_data, pages_collections,
                      pages_common, pages_map, pages_options, ui_scale]

const WorldMapFixture = """
{
  "Valley": {
    "BaseTexture": [
      {"Texture": "LooseSprites/map",
       "SourceRect": {"X": 0, "Y": 0, "Width": 300, "Height": 180},
       "MapPixelArea": {"X": 0, "Y": 0, "Width": 300, "Height": 180}}
    ],
    "MapAreas": [
      {"Id": "Farm",
       "PixelArea": {"X": 60, "Y": 80, "Width": 40, "Height": 30},
       "ScrollText": "[LocalizedText Strings\\StringsFromCSFiles:MapPage.cs.11064]",
       "Tooltips": [
         {"Id": "Default",
          "PixelArea": {"X": 0, "Y": 0, "Width": 0, "Height": 0},
          "Text": "[LocalizedText Strings\\StringsFromCSFiles:MapPage.cs.11064]"}
       ],
       "WorldPositions": [
         {"Id": "Farm", "LocationName": "Farm",
          "TileArea": {"X": 0, "Y": 0, "Width": 80, "Height": 60},
          "MapPixelArea": {"X": 60, "Y": 80, "Width": 40, "Height": 30}},
         {"Id": "FarmHouse", "LocationName": "FarmHouse",
          "TileArea": {"X": 0, "Y": 0, "Width": 0, "Height": 0},
          "MapPixelArea": {"X": 0, "Y": 0, "Width": 0, "Height": 0}}
       ]},
      {"Id": "Town",
       "PixelArea": {"X": 100, "Y": 90, "Width": 30, "Height": 20},
       "Tooltips": [
         {"Id": "Default",
          "PixelArea": {"X": 100, "Y": 90, "Width": 30, "Height": 20},
          "Text": "Town"}
       ],
       "WorldPositions": [
         {"Id": "Town", "LocationName": "Town",
          "TileArea": {"X": 0, "Y": 0, "Width": 0, "Height": 0},
          "MapPixelArea": {"X": 105, "Y": 95, "Width": 10, "Height": 10}}
       ]}
    ]
  },
  "GingerIsland": {
    "BaseTexture": [
      {"Texture": "LooseSprites/map_island",
       "SourceRect": {"X": 0, "Y": 0, "Width": 300, "Height": 180},
       "MapPixelArea": {"X": 0, "Y": 0, "Width": 300, "Height": 180}}
    ],
    "MapAreas": [
      {"Id": "East",
       "PixelArea": {"X": 181, "Y": 65, "Width": 31, "Height": 39},
       "Tooltips": [
         {"Id": "JungleHut",
          "PixelArea": {"X": 190, "Y": 67, "Width": 13, "Height": 12},
          "Text": "Jungle Hut"}
       ],
       "WorldPositions": [
         {"Id": "JungleHut", "LocationName": "IslandHut",
          "TileArea": {"X": 0, "Y": 0, "Width": 0, "Height": 0},
          "MapPixelArea": {"X": 190, "Y": 67, "Width": 13, "Height": 12}}
       ]}
    ]
  }
}
"""

proc sampleWorldMap(): WorldMapData =
  var strings = initTable[string, string]()
  strings["Strings\\StringsFromCSFiles:MapPage.cs.11064"] = "Your Farm"
  parseWorldMap(parseJson(WorldMapFixture), strings)

proc sampleData(): MenuData =
  result.locationName = "Farm"
  result.mapExits = @["Town", "FarmHouse", "Mountain"]
  result.collections.fish = @[
    CollectionEntry(name: "Pufferfish", detail: "Caught", got: true),
    CollectionEntry(name: "Anchovy", detail: "Not caught yet", got: false)]
  result.collections.crafting = @[
    CollectionEntry(name: "Chest", detail: "Learned", got: true)]

proc sampleCooking(): seq[CollectionEntry] =
  @[CollectionEntry(name: "Fried Egg", detail: "Known", got: true),
    CollectionEntry(name: "Omelet", detail: "Not learned", got: false)]

proc fixtureFont(atlasY: int): RhiFont =
  result = RhiFont(atlasSlot: FontSlot, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: 12, ascent: 10)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * 10),
      w: 8, h: 10, xOffset: 0, yOffset: 2, xAdvance: 8)

proc installFixtureFonts() =
  let atlas = texture.Texture(width: 128, height: 400,
                              rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272), atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0), atlas)

suite "wave8 world map data":
  test "parses regions, tooltips and resolves localized text":
    let map = sampleWorldMap()
    check map.regionCount == 2
    check map.regionIndex("Valley") == 0
    check map.regionIndex("GingerIsland") == 1
    check map.regionIndex("Missing") == -1
    let valley = map.regionAt(0)
    check valley.baseTexture.source.w == 300
    check valley.baseTexture.source.h == 180
    let refs = map.tooltipRefs(0)
    check refs.len == 2
    check refs[0].text == "Your Farm"
    check refs[1].text == "Town"
    # An empty tooltip rect falls back to its area rect (MapAreaTooltip.cs:37).
    check refs[0].rect.x == 60
    check refs[0].rect.w == 40

  test "player position interpolates inside the tile area":
    let map = sampleWorldMap()
    let point = map.playerPoint("Farm", 40, 30, 80, 60)
    check point.isSome
    # ratio 40/79 and 30/59 of a 40x30 rect at (60,80)
    let expectedX = 60 + int(40.0 / 79.0 * 40.0)
    let expectedY = 80 + int(30.0 / 59.0 * 30.0)
    check point.get.x == expectedX
    check point.get.y == expectedY
    check point.get.region == 0

  test "fixed and fallback positions match vanilla":
    let map = sampleWorldMap()
    # FarmHouse has an empty MapPixelArea, so it falls back to the Farm area
    # and reads as a fixed point at its centre (MapAreaPosition.cs:105-170).
    let house = map.playerPoint("FarmHouse", 0, 0)
    check house.isSome
    check house.get.x == 80
    check house.get.y == 95
    # Town's 10x10 fixed-ish rect (width > 1) still resolves from its own rect.
    let town = map.playerPoint("Town", 0, 0)
    check town.isSome
    check town.get.region == 0
    check town.get.x >= 105 and town.get.x <= 115
    check map.playerPoint("Nowhere", 0, 0).isNone

  test "tooltip hit testing uses region pixels":
    let map = sampleWorldMap()
    check map.areaTooltipAt(0, 105, 95) == 1
    check map.areaTooltipAt(0, 10, 10) == -1

  test "the staged world_map.json parses":
    const path = "build/ps3/run/assets/data/world_map.json"
    if not fileExists(path):
      echo "  [SKIP] staged world_map.json missing"
    else:
      let map = loadWorldMap(path)
      check map.regionCount == 2
      check map.regionIndex("Valley") == 0
      check map.regionIndex("GingerIsland") == 1
      check map.tooltipRefs(0).len > 0
      let farm = map.playerPoint("Farm", 64, 15)
      check farm.isSome
      check farm.get.region == 0
      let island = map.playerPoint("IslandHut", 0, 0)
      check island.isSome
      check island.get.region == 1

suite "wave8 map page":
  test "region and cursor navigation":
    var state = MapPageState(worldMap: sampleWorldMap())
    let data = sampleData()
    check state.regionCount == 2
    check handleMap(state, GameMenuInput(right: true), data)
    check state.region == 1
    # Clamps at the last region instead of wrapping.
    check not handleMap(state, GameMenuInput(right: true), data)
    check state.region == 1
    check state.tooltips.len == 1
    check handleMap(state, GameMenuInput(left: true), data)
    check state.region == 0
    for _ in 0 ..< 5:
      discard handleMap(state, GameMenuInput(down: true), data)
    check state.nav.cursor == 1          # two tooltips, clamps at the end
    check handleMap(state, GameMenuInput(confirm: true), data)
    check state.showExits

  test "without world-map data the old warp list still navigates":
    var state = MapPageState()
    let data = sampleData()
    for _ in 0 ..< 8:
      discard handleMap(state, GameMenuInput(down: true), data)
    check state.nav.cursor == 2          # three exits, clamps
    check handleMap(state, GameMenuInput(up: true), data)
    check state.nav.cursor == 1

  test "player marker follows the location":
    var state = MapPageState(worldMap: sampleWorldMap(), playerLocation: "Farm",
                             playerTileX: 10, playerTileY: 10)
    let point = state.playerPoint()
    check point.region == 0
    check point.x >= 60 and point.x <= 100
    state.playerLocation = "GingerIsland_Farm"
    check state.playerPoint().region == -1

suite "wave8 collections page":
  test "tabs cycle, counters add up and the missing filter works":
    var state = CollectionsPageState(tab: ctFish)
    let data = sampleData()
    check data.tabProgress(ctFish) == (got: 1, total: 2)
    check data.tabProgress(ctCrafting) == (got: 1, total: 1)
    check data.totalProgress == (got: 2, total: 3)
    check state.currentEntries(data).len == 2
    check handleCollections(state, GameMenuInput(confirm: true), data)
    check state.missingOnly
    check state.currentEntries(data).len == 1
    check state.currentEntries(data)[0].name == "Anchovy"
    check handleCollections(state, GameMenuInput(right: true), data)
    check state.tab == ctMinerals
    check state.nav.cursor == 0

  test "cooking entries keep their real got state":
    var data: MenuData
    data.collections.cooking = sampleCooking()
    let progress = data.tabProgress(ctCooking)
    check progress.got == 1
    check progress.total == 2

proc drawPage(tab: GameMenuTab, width: int): int =
  var pages = MenuPages()
  pages.map.worldMap = sampleWorldMap()
  pages.map.playerLocation = "Farm"
  pages.map.playerTileX = 10
  pages.map.playerTileY = 10
  pages.map.npcs = @[MapNpcMarker(name: "Abigail", tileX: 12, tileY: 12),
                     MapNpcMarker(name: "Lewis", tileX: 20, tileY: 20)]
  pages.collections.tab = ctFish
  var buffer = newSeq[RhiCmd](4096)
  result = int(drawMenuPages(addr buffer[0], 0, cint(buffer.len), tab,
                             pages, sampleData(), initMenuOptions(),
                             layout.gameMenuRectFor(width, 720,
                               if tab == gmMap: layout.MapTabExtraWidth
                               else: 0), 0,
                             MapAtlas(slot: 13, width: 300, height: 424)))
  check result > 0
  check result < 2048
  var mapQuads = 0
  for i in 0 ..< result:
    if rhiKind(buffer[i].kind) == RhiKindTexturedQuadAlpha and
       rhiCmdSlot(buffer[i].kind) == 13:
      inc mapQuads
  if tab == gmMap:
    check mapQuads >= 1
  else:
    check mapQuads == 0

suite "wave8 page render budget":
  setup:
    installFixtureFonts()
  teardown:
    setUiScale(1, 1)

  test "map page at 720p and 1080p":
    setUiScale(1, 1)
    discard drawPage(gmMap, 1280)
    setUiScale(3, 2)
    discard drawPage(gmMap, 1920)

  test "collections page at 720p and 1080p":
    setUiScale(1, 1)
    discard drawPage(gmCollections, 1280)
    setUiScale(3, 2)
    discard drawPage(gmCollections, 1920)

