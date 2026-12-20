## Wave 14 - weather/light/audio fidelity lane.
##
## Covers the map AmbientLight overrides, the persisted GameLocation
## lightLevel read, and the Farm-side lightning branch (rod charging and
## crop kill) added to sim/climate_visual.

import std/[options, tables, unittest]

import stardew_ps3/[save_xml]
import stardew_ps3/sim/[calendar, climate_visual, lighting, rng]

const
  SaveWithLights =
    "<?xml version=\"1.0\" encoding=\"utf-8\"?>" &
    "<SaveGame><player><name>Lin</name><money>10</money></player>" &
    "<dayOfMonth>1</dayOfMonth><currentSeason>spring</currentSeason>" &
    "<year>1</year><locations>" &
    "<GameLocation><name>FarmHouse</name><lightLevel>0.6</lightLevel></GameLocation>" &
    "<GameLocation><name>Town</name><lightLevel>0</lightLevel></GameLocation>" &
    "<GameLocation><name>SeedShop</name></GameLocation>" &
    "</locations></SaveGame>"

suite "wave14 map ambient light":
  test "no properties keeps the indoor defaults":
    let colors = ambientLightColors(initTable[string, string]())
    check colors.day == IndoorLight
    check colors.night == IndoorNightLight

  test "AmbientLight overrides and AmbientNightLight is optional":
    var props = initTable[string, string]()
    props["AmbientLight"] = "10 20 30"
    let dayOnly = ambientLightColors(props)
    check dayOnly.day == LightRgb(r: 10, g: 20, b: 30)
    # GameLocation.cs:6177: no night property copies the resolved day colour.
    check dayOnly.night == dayOnly.day
    props["AmbientNightLight"] = "40 50 60"
    let both = ambientLightColors(props)
    check both.day == LightRgb(r: 10, g: 20, b: 30)
    check both.night == LightRgb(r: 40, g: 50, b: 60)

  test "a white AmbientLight becomes black (GameLocation.cs:6166-6169)":
    var props = initTable[string, string]()
    props["AmbientLight"] = "255 255 255"
    let colors = ambientLightColors(props)
    check colors.day == LightBlack
    check colors.night == LightBlack

  test "malformed properties fall back instead of crashing":
    var props = initTable[string, string]()
    props["AmbientLight"] = "not a colour"
    check ambientLightColors(props).day == IndoorLight
    props["AmbientLight"] = "1 2"
    check ambientLightColors(props).day == IndoorLight
    props["AmbientLight"] = "300 -5 20"
    check ambientLightColors(props).day == LightRgb(r: 255, g: 0, b: 20)

suite "wave14 location lightLevel":
  test "the saved NetFloat is read per location and the save round-trips":
    let save = loadSaveXml(SaveWithLights)
    check save.state.locationLightLevels["FarmHouse"] == 0.6
    check save.state.locationLightLevels["Town"] == 0.0
    check not save.state.locationLightLevels.hasKey("SeedShop")
    check save.toXml() == SaveWithLights

  test "lightLevel feeds the indoor dusk branch through ambientLight":
    # At 09:00 the blend clamps to the day colour, but the `lightLevel > 0`
    # branch (GameLocation.cs:7186) is still exercised; near dusk the curve
    # has weight and the map override is what the blend starts from.
    let dusk = indoorAmbient(1930, 0.0, Spring, lightLevel = 0.6)
    check dusk != IndoorLight
    check ambientLight(false, false, false, 1930, 0.0, Spring,
                        lightLevel = 0.6) == dusk
    let darkMap = ambientLight(false, false, false, 1930, 0.0, Spring,
                               LightRgb(r: 0, g: 0, b: 0),
                               LightRgb(r: 0, g: 0, b: 0), lightLevel = 0.6)
    check darkMap == LightBlack

suite "wave14 farm lightning":
  test "a big strike charges an available rod before any terrain roll":
    var state: ClimateState
    initClimate(state)
    var targets = LightningFarmTargets(
      rodTiles: @[(3, 4)], rodAvailable: @[true], terrainCount: 50)
    let strike = rollLightningStrike(state, 42'u64, 7, 2100, 2.0,
                                     farm = targets)
    check strike == lsBig
    check state.struckRodSet
    check (state.struckRodX, state.struckRodY) == (3, 4)
    # Vanilla returns after charging, so the terrain pick never happened.
    check state.struckTerrainIndex == -1

  test "no available rod falls through to the terrain pick":
    # 0.25 - luck must stay positive for the terrain roll, so find a time
    # whose first roll is a big strike at zero luck (0.125 chance).
    var strikeTime = -1
    for t in countup(600, 2390, 10):
      var probe: ClimateState
      initClimate(probe)
      # Same rod draws as the real call: two picks over one occupied rod.
      if rollLightningStrike(
           probe, 42'u64, 7, t, 0.0,
           farm = LightningFarmTargets(rodTiles: @[(3, 4)],
                                       rodAvailable: @[false],
                                       terrainCount: 1)) == lsBig and
         probe.struckTerrainIndex == 0:
        strikeTime = t
        break
    check strikeTime >= 0
    var state: ClimateState
    initClimate(state)
    let targets = LightningFarmTargets(
      rodTiles: @[(3, 4)], rodAvailable: @[false], terrainCount: 50)
    check rollLightningStrike(state, 42'u64, 7, strikeTime, 0.0,
                              farm = targets) == lsBig
    check not state.struckRodSet
    check state.struckTerrainIndex in 0 ..< 50

  test "the terrain pick uses the world stream when one is supplied":
    var strikeTime = -1
    for t in countup(600, 2390, 10):
      var probe: ClimateState
      initClimate(probe)
      # The probe has no rods, so its draw sequence up to the terrain roll is
      # the same one the real call below consumes.
      if rollLightningStrike(probe, 42'u64, 7, t, 0.0,
                             farm = LightningFarmTargets(terrainCount: 1)) ==
           lsBig and probe.struckTerrainIndex == 0:
        strikeTime = t
        break
    check strikeTime >= 0
    var state: ClimateState
    initClimate(state)
    var worldRng = initCompatRandom(1234)
    let expected = int(worldRng.nextInt(50'i32))
    var replay = initCompatRandom(1234)
    let targets = LightningFarmTargets(terrainCount: 50)
    check rollLightningStrike(state, 42'u64, 7, strikeTime, 0.0,
                              farm = targets,
                              globalRng = addr replay) == lsBig
    check state.struckTerrainIndex == expected

  test "no farm context leaves the strike effects unset":
    var state: ClimateState
    initClimate(state)
    check rollLightningStrike(state, 42'u64, 7, 2100, 2.0) == lsBig
    check not state.struckRodSet
    check state.struckTerrainIndex == -1
