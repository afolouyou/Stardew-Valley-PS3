## One row per playable location.
##
## This is the single source for the host location registry: the enum, the
## display name used by warps and logs, the map file, and the per-location
## switches the host reads (`interior`, seasonal sheets, default spawn,
## debug_start acceptance, lazy loading).
##
## Adding a location should be one row here plus its warp targets in the map
## JSON (and the assetdump staging for its sheets). Nothing in host/locations
## should need a new `case` branch for it.
##
## What does NOT generalise and stays explicit in the host:
##   * Farm/FarmHouse load the farm texture set (`loadFarmTextures`), which is
##     a gameplay-texture concern, not a location property;
##   * Farm litter spawning, the FarmHouse bed action and Town festival / NPC
##     wiring are per-location logic in ps3_main and sim.
##
## No imports beyond the stdlib leaf: this module is what both the host and
## the tests read.

import std/[options, strutils]

type
  LocationKind* = enum
    ## Enum order is the array order below; appending keeps existing ordinals
    ## (and the warp table indices) stable.
    locationFarm
    locationFarmHouse
    locationBusStop
    locationTown
    locationSeedShop
    locationFarmCave
    locationForest
    locationBackwoods
    locationMine
    locationMountain
    # Town interiors (wave 2). Appended so the existing ordinals and the
    # shop-helper `LocationKind ord()` checks stay stable.
    locationSaloon
    locationBlacksmith
    locationArchaeologyHouse
    locationJojaMart
    locationHospital
    locationHarveyRoom
    locationManorHouse
    locationHaleyHouse
    locationJoshHouse
    locationSamHouse
    locationTrailer
    # Wave 5 interiors and outer maps. Appended so every existing ordinal
    # (and the warp table indices in saves/tests) stays stable.
    locationCommunityCenterRuins
    locationCommunityCenterRefurbished
    locationCommunityCenterJoja
    locationWizardHouse
    locationWizardHouseBasement
    locationSewer
    locationBeach
    locationWoods
    locationRailroad
    locationTent
    locationTunnel
    locationFishShop
    locationLeahHouse
    locationElliottHouse
    locationScienceHouse
    locationSebastianRoom
    locationMarnieBarn
    locationCoop
    locationCoop2
    locationCoop3
    locationBarn
    locationBarn2
    locationBarn3
    # Wave 6 house/greenhouse interiors. Appended so every existing ordinal
    # (and the warp table indices in saves/tests) stays stable.
    #
    # FarmHouse1/FarmHouse2 are deliberately NOT rows: the house stays one
    # logical location (locationFarmHouse) whose map is swapped by
    # houseUpgradeLevel (FarmHouse.cs:1801-1806). clock.nim, the bed and the
    # save all key off locationFarmHouse, so a second house location would
    # split that state. See houseMapFile/houseEntrySpawn below.
    locationGreenhouse
    locationCellar
    locationIslandFarmHouse
    locationIslandHut
    locationIslandS
    # Wave 8 Ginger Island maps. Appended so every existing ordinal (and the
    # warp table indices in saves/tests) stays stable. The warp-target
    # spellings are the LocationDef names (IslandEast, IslandWest, ...);
    # Island_S and Island_Hut keep their older names and are reached through
    # the alias table below.
    locationIslandEast
    locationIslandWest
    locationIslandNorth
    locationIslandSouthEast
    locationIslandShrine
    locationIslandFieldOffice
    locationIslandCaptainRoom
    locationIslandNorthCave1
    locationIslandWestCave1
    locationIslandSouthEastCave
    locationIslandPirateCave
    locationIslandResort
    locationIslandSecret
    locationIslandHouseBin
    locationIslandHouseCave
    locationIslandHouseRestored
    locationIslandBridgeBroken
    locationIslandBridgeRepaired
    locationIslandTrader
    locationIslandObelisk
    locationIslandFarmCave
    # Wave 10 Calico Desert / Skull Cavern entrance. Appended so every
    # existing ordinal (and the warp table indices in saves/tests) stays
    # stable. SkullCaveAltar is the map-override fragment the vanilla
    # SkullCave applies at (10,1) when the skull shrine is active
    # (GameLocation.cs:1060-1076); it is registered as a debug view only.
    locationDesert
    locationSkullCave
    locationSkullCaveAltar
    locationCaldera
    # Wave 12 destinations that were staged but had no row. Appended so
    # every existing ordinal (and warp table index) stays stable.
    locationBathHouseEntry
    locationBathHouseMensLocker
    locationBathHouseWomensLocker
    locationBathHousePool
    locationClub
    locationSubmarine
    locationStadium
    locationSummit
    locationWitchHut
    locationWitchSwamp
    locationWitchWarpCave
    locationBugLand
    locationMasteryCave
    locationQiNutRoom
    locationForestRaccoonHouse
    locationForestRaccoonStump
    locationSandyHouse
    locationMermaidHouse
    locationAnimalShop
    locationSlimeHutch
    locationBeachNightMarket
    # Wave 12 movie theater. Appended so every existing ordinal stays stable.
    # MovieTheater is the lobby (Maps/MovieTheater, two sheets) and
    # MovieTheaterScreen the auditorium the screening event switches to
    # (MovieTheaterScreeningEvent.cs:100). Both are interiors reached from the
    # Town theater door (GameLocation.cs:10100-10147).
    locationMovieTheater
    locationMovieTheaterScreen
    # Wave 12: generated Volcano Dungeon floors 0..9. Appended so every
    # existing ordinal stays stable. The maps are procedural (render/
    # volcano_view builds them from VolcanoLayouts/Layouts); mapFile is only
    # an identity/debug key here.
    locationVolcanoDungeon0
    locationVolcanoDungeon1
    locationVolcanoDungeon2
    locationVolcanoDungeon3
    locationVolcanoDungeon4
    locationVolcanoDungeon5
    locationVolcanoDungeon6
    locationVolcanoDungeon7
    locationVolcanoDungeon8
    locationVolcanoDungeon9

  LocationDef* = object
    id*: LocationKind
    name*: string           ## location/map name as warps spell it ("FarmCave")
    mapFile*: string       ## file under assets/maps/
    interior*: bool        ## indoor texture set, no seasonal sheets
    seasonalSheets*: bool  ## tile sheets have spring/summer/fall/winter variants
    spawnX*, spawnY*: int  ## defaultSpawn fallback, in pixels
    debugStart*: bool      ## debug_start.txt may name this location
    debugName*: string     ## debug_start.txt spelling override (default: mapFile)
    lazyLoad*: bool        ## map stays unloaded until the first use (heap)
    buildingInterior*: bool ## Coop/Barn interior reached from a farm building
                            ## door (Building.cs:1799-1816)

const
  LocationDefs*: array[LocationKind, LocationDef] = [
    # Farm and FarmHouse share the farm texture set; only FarmHouse is
    # interior. Farm's spawn is the farmhouse porch.
    LocationDef(id: locationFarm, name: "Farm", mapFile: "Farm.json",
                interior: false, seasonalSheets: true,
                spawnX: 64 * 64, spawnY: 16 * 64, debugStart: true),
    LocationDef(id: locationFarmHouse, name: "FarmHouse",
                mapFile: "FarmHouse.json", interior: true,
                seasonalSheets: false, spawnX: 3 * 64, spawnY: 11 * 64,
                debugStart: true),
    LocationDef(id: locationBusStop, name: "BusStop", mapFile: "BusStop.json",
                interior: false, seasonalSheets: true,
                spawnX: 11 * 64, spawnY: 23 * 64, debugStart: true),
    LocationDef(id: locationTown, name: "Town", mapFile: "Town.json",
                interior: false, seasonalSheets: true,
                spawnX: 0, spawnY: 54 * 64, debugStart: true),
    # SeedShop is deferred: Town is already near the PS3 heap limit at boot
    # (see ensureLocationMap in host/locations).
    LocationDef(id: locationSeedShop, name: "SeedShop",
                mapFile: "SeedShop.json", interior: true,
                seasonalSheets: false, spawnX: 6 * 64, spawnY: 29 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationFarmCave, name: "FarmCave",
                mapFile: "FarmCave.json", interior: true,
                seasonalSheets: false, spawnX: 8 * 64, spawnY: 11 * 64,
                debugStart: true),
    # Forest is the largest outdoor map (120x120). Its default spawn is the
    # Town entrance; the Farm and Woods warps are other edges of the same map.
    LocationDef(id: locationForest, name: "Forest", mapFile: "Forest.json",
                interior: false, seasonalSheets: true,
                spawnX: 118 * 64, spawnY: 25 * 64, debugStart: true),
    # Backwoods is a corridor between Farm and BusStop; its Mountain and
    # Tunnel warps are ignored (unsupported targets, logged by the host).
    LocationDef(id: locationBackwoods, name: "Backwoods",
                mapFile: "Backwoods.json", interior: false,
                seasonalSheets: true, spawnX: 14 * 64, spawnY: 39 * 64,
                debugStart: true),
    # Mine is the lobby of the regular mine (Maps/Mine, 77x20). The generated
    # UndergroundMine<level> floors are not locations in the port yet. It is a
    # cave interior: the map uses Maps/Mines/mine and Maps/paths, no seasonal
    # sheets. The default spawn is the tile Mountain warps to (Mine 18 13).
    LocationDef(id: locationMine, name: "Mine", mapFile: "Mine.json",
                interior: true, seasonalSheets: false,
                spawnX: 18 * 64, spawnY: 13 * 64, debugStart: true),
    # Mountain is the outdoor hub north of Town: Town, Mine and Backwoods
    # warps land here. Its sheets are the spring outdoor/paths/shadows/
    # waterfalls set already staged, so it is seasonal like Forest. The
    # default spawn is the Town entrance tile (Town.json warps to 15,40).
    LocationDef(id: locationMountain, name: "Mountain",
                mapFile: "Mountain.json", interior: false,
                seasonalSheets: true, spawnX: 15 * 64, spawnY: 40 * 64,
                debugStart: true),
    # Town interiors (wave 2). All reuse the already-staged townInterior,
    # townInterior_2 and paths sheets, so they add no texture slots. They are
    # lazy (heap: Town is already near the PS3 boot limit) and every spawn is
    # the tile Town's door action warps to. CommunityCenter is not listed yet:
    # its door uses the special "WarpCommunityCenter" action, which needs the
    # community-center completion state before it can pick a variant.
    LocationDef(id: locationSaloon, name: "Saloon", mapFile: "Saloon.json",
                interior: true, seasonalSheets: false,
                spawnX: 14 * 64, spawnY: 24 * 64, debugStart: true,
                lazyLoad: true),
    LocationDef(id: locationBlacksmith, name: "Blacksmith",
                mapFile: "Blacksmith.json", interior: true,
                seasonalSheets: false, spawnX: 5 * 64, spawnY: 19 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationArchaeologyHouse, name: "ArchaeologyHouse",
                mapFile: "ArchaeologyHouse.json", interior: true,
                seasonalSheets: false, spawnX: 3 * 64, spawnY: 14 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationJojaMart, name: "JojaMart",
                mapFile: "JojaMart.json", interior: true,
                seasonalSheets: false, spawnX: 13 * 64, spawnY: 29 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationHospital, name: "Hospital",
                mapFile: "Hospital.json", interior: true,
                seasonalSheets: false, spawnX: 10 * 64, spawnY: 19 * 64,
                debugStart: true, lazyLoad: true),
    # HarveyRoom is only reachable from Hospital's internal Warp (10 1 and
    # 9 1 -> HarveyRoom 6 12); its own warp is 6 13 -> Hospital 10 2.
    LocationDef(id: locationHarveyRoom, name: "HarveyRoom",
                mapFile: "HarveyRoom.json", interior: true,
                seasonalSheets: false, spawnX: 6 * 64, spawnY: 12 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationManorHouse, name: "ManorHouse",
                mapFile: "ManorHouse.json", interior: true,
                seasonalSheets: false, spawnX: 4 * 64, spawnY: 11 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationHaleyHouse, name: "HaleyHouse",
                mapFile: "HaleyHouse.json", interior: true,
                seasonalSheets: false, spawnX: 2 * 64, spawnY: 24 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationJoshHouse, name: "JoshHouse",
                mapFile: "JoshHouse.json", interior: true,
                seasonalSheets: false, spawnX: 9 * 64, spawnY: 24 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationSamHouse, name: "SamHouse",
                mapFile: "SamHouse.json", interior: true,
                seasonalSheets: false, spawnX: 4 * 64, spawnY: 23 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationTrailer, name: "Trailer",
                mapFile: "Trailer.json", interior: true,
                seasonalSheets: false, spawnX: 12 * 64, spawnY: 9 * 64,
                debugStart: true, lazyLoad: true),
    # --- wave 5: interiors, outer maps and farm-building interiors ----------
    # Community Center has three map variants chosen by save state at the
    # Town door (CommunityCenter.updateMap / resetSharedState,
    # CommunityCenter.cs:508-542). Each is its own row so debug_start and R2
    # can reach them; the door action picks one at runtime. The arrival tile
    # is Town's WarpCommunityCenter target (32,23) (GameLocation.cs:2231).
    LocationDef(id: locationCommunityCenterRuins, name: "CommunityCenter_Ruins",
                mapFile: "CommunityCenter_Ruins.json", interior: true,
                seasonalSheets: false, spawnX: 32 * 64, spawnY: 23 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationCommunityCenterRefurbished,
                name: "CommunityCenter_Refurbished",
                mapFile: "CommunityCenter_Refurbished.json", interior: true,
                seasonalSheets: false, spawnX: 32 * 64, spawnY: 23 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationCommunityCenterJoja,
                name: "CommunityCenter_Joja",
                mapFile: "CommunityCenter_Joja.json", interior: true,
                seasonalSheets: false, spawnX: 32 * 64, spawnY: 23 * 64,
                debugStart: true, lazyLoad: true),
    # Wizard's tower: Forest door warps to (8,24); the basement hatch is the
    # WizardHatch action (GameLocation.cs:10014-10027) landing at (4,4).
    LocationDef(id: locationWizardHouse, name: "WizardHouse",
                mapFile: "WizardHouse.json", interior: true,
                seasonalSheets: false, spawnX: 8 * 64, spawnY: 24 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationWizardHouseBasement, name: "WizardHouseBasement",
                mapFile: "WizardHouseBasement.json", interior: true,
                seasonalSheets: false, spawnX: 4 * 64, spawnY: 4 * 64,
                debugStart: true, lazyLoad: true),
    # Sewer: EnterSewer action from Town lands at (16,11)
    # (GameLocation.cs:10029-10044).
    LocationDef(id: locationSewer, name: "Sewer", mapFile: "Sewer.json",
                interior: true, seasonalSheets: false,
                spawnX: 16 * 64, spawnY: 11 * 64,
                debugStart: true, lazyLoad: true),
    # Outdoor maps: same spring/summer/fall/winter sheet set as Farm/Town, so
    # seasonalSheets must be true for the asset check to demand all four.
    LocationDef(id: locationBeach, name: "Beach", mapFile: "Beach.json",
                interior: false, seasonalSheets: true,
                spawnX: 38 * 64, spawnY: 0, debugStart: true, lazyLoad: true),
    LocationDef(id: locationWoods, name: "Woods", mapFile: "Woods.json",
                interior: false, seasonalSheets: true,
                spawnX: 59 * 64, spawnY: 15 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationRailroad, name: "Railroad",
                mapFile: "Railroad.json", interior: false,
                seasonalSheets: true, spawnX: 29 * 64, spawnY: 59 * 64,
                debugStart: true, lazyLoad: true),
    # Tent (Mountain 29,6 -> 2,5) and Tunnel (Backwoods -> 39,9) reuse the
    # interior sheet sets; Tunnel has no Outdoors property in its map JSON.
    LocationDef(id: locationTent, name: "Tent", mapFile: "Tent.json",
                interior: true, seasonalSheets: false,
                spawnX: 2 * 64, spawnY: 5 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationTunnel, name: "Tunnel", mapFile: "Tunnel.json",
                interior: true, seasonalSheets: false,
                spawnX: 39 * 64, spawnY: 9 * 64,
                debugStart: true, lazyLoad: true),
    # House interiors hanging off doors already in the maps: Beach -> FishShop
    # (5,9) / ElliottHouse (3,9), Forest -> LeahHouse (7,9),
    # Mountain -> ScienceHouse (6,24), ScienceHouse -> SebastianRoom (1,1).
    LocationDef(id: locationFishShop, name: "FishShop",
                mapFile: "FishShop.json", interior: true,
                seasonalSheets: false, spawnX: 5 * 64, spawnY: 9 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationLeahHouse, name: "LeahHouse",
                mapFile: "LeahHouse.json", interior: true,
                seasonalSheets: false, spawnX: 7 * 64, spawnY: 9 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationElliottHouse, name: "ElliottHouse",
                mapFile: "ElliottHouse.json", interior: true,
                seasonalSheets: false, spawnX: 3 * 64, spawnY: 9 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationScienceHouse, name: "ScienceHouse",
                mapFile: "ScienceHouse.json", interior: true,
                seasonalSheets: false, spawnX: 6 * 64, spawnY: 24 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationSebastianRoom, name: "SebastianRoom",
                mapFile: "SebastianRoom.json", interior: true,
                seasonalSheets: false, spawnX: 1 * 64, spawnY: 1 * 64,
                debugStart: true, lazyLoad: true),
    # Marnie's barn interior (AnimalShop is not staged yet; debug reachable).
    LocationDef(id: locationMarnieBarn, name: "MarnieBarn",
                mapFile: "MarnieBarn.json", interior: true,
                seasonalSheets: false, spawnX: 11 * 64, spawnY: 14 * 64,
                debugStart: true, lazyLoad: true),
    # Coop/Barn interiors: reached through a building's human door; the
    # arrival tile is the first interior warp minus one row
    # (Building.cs:1799-1816). Spawn is the fallback used by debug/R2.
    LocationDef(id: locationCoop, name: "Coop", mapFile: "Coop.json",
                interior: true, seasonalSheets: false,
                spawnX: 2 * 64, spawnY: 9 * 64, debugStart: true,
                lazyLoad: true, buildingInterior: true),
    LocationDef(id: locationCoop2, name: "Coop2", mapFile: "Coop2.json",
                interior: true, seasonalSheets: false,
                spawnX: 2 * 64, spawnY: 9 * 64, debugStart: true,
                lazyLoad: true, buildingInterior: true),
    LocationDef(id: locationCoop3, name: "Coop3", mapFile: "Coop3.json",
                interior: true, seasonalSheets: false,
                spawnX: 2 * 64, spawnY: 9 * 64, debugStart: true,
                lazyLoad: true, buildingInterior: true),
    LocationDef(id: locationBarn, name: "Barn", mapFile: "Barn.json",
                interior: true, seasonalSheets: false,
                spawnX: 11 * 64, spawnY: 14 * 64, debugStart: true,
                lazyLoad: true, buildingInterior: true),
    LocationDef(id: locationBarn2, name: "Barn2", mapFile: "Barn2.json",
                interior: true, seasonalSheets: false,
                spawnX: 11 * 64, spawnY: 14 * 64, debugStart: true,
                lazyLoad: true, buildingInterior: true),
    LocationDef(id: locationBarn3, name: "Barn3", mapFile: "Barn3.json",
                interior: true, seasonalSheets: false,
                spawnX: 11 * 64, spawnY: 14 * 64, debugStart: true,
                lazyLoad: true, buildingInterior: true),
    # --- wave 6: the house variants, greenhouse, cellar and island interiors --
    # Greenhouse is reached through the Greenhouse building's human door on
    # the Farm (Building.checkAction, Building.cs:947-963). Its first warp is
    # 10 24 -> Farm, so the door arrival is (10,23); buildingInterior lets the
    # exit warp be rewritten back to the remembered human door.
    LocationDef(id: locationGreenhouse, name: "Greenhouse",
                mapFile: "Greenhouse.json", interior: true,
                seasonalSheets: false, spawnX: 10 * 64, spawnY: 23 * 64,
                debugStart: true, lazyLoad: true, buildingInterior: true),
    # Cellar: the wine cellar under FarmHouse2 once houseUpgradeLevel == 3.
    # Cellar.json warps back to "FarmHouse" at (19,34)/(20,34); the matching
    # touch tiles come from the FarmHouse_Cellar map override merged into
    # FarmHouse2 by the host (see applyCellarOverride in host/locations).
    LocationDef(id: locationCellar, name: "Cellar", mapFile: "Cellar.json",
                interior: true, seasonalSheets: false,
                spawnX: 3 * 64, spawnY: 2 * 64,
                debugStart: true, lazyLoad: true),
    # Ginger Island interiors. Their outdoor warp targets (IslandWest,
    # IslandEast, ...) are not registered yet, so for now they are debug-only
    # views; the maps and their sheets are already staged.
    LocationDef(id: locationIslandFarmHouse, name: "IslandFarmHouse",
                mapFile: "IslandFarmHouse.json", interior: true,
                seasonalSheets: false, spawnX: 14 * 64, spawnY: 17 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandHut, name: "Island_Hut",
                mapFile: "Island_Hut.json", interior: true,
                seasonalSheets: false, spawnX: 7 * 64, spawnY: 13 * 64,
                debugStart: true, lazyLoad: true),
    # Island_S is outdoors and uses Maps/summer_outdoorsTileSheet, which the
    # renderer season-swaps like any other seasonal sheet.
    LocationDef(id: locationIslandS, name: "Island_S",
                mapFile: "Island_S.json", interior: false,
                seasonalSheets: true, spawnX: 20 * 64, spawnY: 42 * 64,
                debugStart: true, lazyLoad: true),
    # --- wave 8: the rest of Ginger Island -----------------------------------
    # Every map here is already staged. Spawns are the arrival tile another
    # island map warps to (checked passable with the port's own collision),
    # so a debug/R2 jump lands where a real warp would.
    LocationDef(id: locationIslandEast, name: "IslandEast",
                mapFile: "Island_E.json", interior: false,
                seasonalSheets: true, spawnX: 22 * 64, spawnY: 10 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandWest, name: "IslandWest",
                mapFile: "Island_W.json", interior: false,
                seasonalSheets: true, spawnX: 77 * 64, spawnY: 40 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandNorth, name: "IslandNorth",
                mapFile: "Island_N.json", interior: false,
                seasonalSheets: true, spawnX: 35 * 64, spawnY: 89 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandSouthEast, name: "IslandSouthEast",
                mapFile: "Island_SE.json", interior: false,
                seasonalSheets: true, spawnX: 30 * 64, spawnY: 19 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandShrine, name: "IslandShrine",
                mapFile: "Island_Shrine.json", interior: false,
                seasonalSheets: true, spawnX: 13 * 64, spawnY: 28 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandFieldOffice, name: "IslandFieldOffice",
                mapFile: "Island_FieldOffice.json", interior: true,
                seasonalSheets: false, spawnX: 4 * 64, spawnY: 10 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandCaptainRoom, name: "CaptainRoom",
                mapFile: "Island_CaptainRoom.json", interior: true,
                seasonalSheets: false, spawnX: 1 * 64, spawnY: 5 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandNorthCave1, name: "IslandNorthCave1",
                mapFile: "IslandNorthCave1.json", interior: true,
                seasonalSheets: false, spawnX: 6 * 64, spawnY: 11 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandWestCave1, name: "IslandWestCave1",
                mapFile: "IslandWestCave1.json", interior: true,
                seasonalSheets: false, spawnX: 6 * 64, spawnY: 11 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandSouthEastCave, name: "IslandSouthEastCave",
                mapFile: "IslandSouthEastCave.json", interior: true,
                seasonalSheets: false, spawnX: 1 * 64, spawnY: 8 * 64,
                debugStart: true, lazyLoad: true),
    # The pirates variant is a map override on the same vanilla location; a
    # separate row keeps it reachable for debugging without touching the
    # normal cave.
    LocationDef(id: locationIslandPirateCave,
                name: "IslandSouthEastCave_pirates",
                mapFile: "IslandSouthEastCave_pirates.json", interior: true,
                seasonalSheets: false, spawnX: 1 * 64, spawnY: 8 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandResort, name: "Island_Resort",
                mapFile: "Island_Resort.json", interior: false,
                seasonalSheets: true, spawnX: 12 * 64, spawnY: 8 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandSecret, name: "Island_Secret",
                mapFile: "Island_Secret.json", interior: false,
                seasonalSheets: true, spawnX: 47 * 64, spawnY: 60 * 64,
                debugStart: true, lazyLoad: true),
    # Map-override fragments applied onto IslandWest/IslandSouth in vanilla;
    # registered as debug views so the staged art is reachable and checked.
    LocationDef(id: locationIslandHouseBin, name: "Island_House_Bin",
                mapFile: "Island_House_Bin.json", interior: true,
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandHouseCave, name: "Island_House_Cave",
                mapFile: "Island_House_Cave.json", interior: true,
                seasonalSheets: false, spawnX: 1 * 64, spawnY: 2 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandHouseRestored,
                name: "Island_House_Restored",
                mapFile: "Island_House_Restored.json", interior: true,
                seasonalSheets: false, spawnX: 1 * 64, spawnY: 1 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandBridgeBroken, name: "Island_Bridge_Broken",
                mapFile: "Island_Bridge_Broken.json", interior: false,
                seasonalSheets: true, spawnX: 1 * 64, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandBridgeRepaired,
                name: "Island_Bridge_Repaired",
                mapFile: "Island_Bridge_Repaired.json", interior: false,
                seasonalSheets: true, spawnX: 1 * 64, spawnY: 1 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandTrader, name: "Island_N_Trader",
                mapFile: "Island_N_Trader.json", interior: false,
                seasonalSheets: true, spawnX: 4 * 64, spawnY: 8 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandObelisk, name: "Island_W_Obelisk",
                mapFile: "Island_W_Obelisk.json", interior: true,
                seasonalSheets: false, spawnX: 1 * 64, spawnY: 4 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationIslandFarmCave, name: "IslandFarmCave",
                mapFile: "Island_FarmCave.json", interior: true,
                seasonalSheets: false, spawnX: 4 * 64, spawnY: 10 * 64,
                debugStart: true, lazyLoad: true),
    # --- wave 10: Calico Desert and the Skull Cavern entrance --------------
    # Desert is outdoors (Desert.json has Outdoors=T) but its sheets
    # (Maps/DesertTiles, DesertTiles_Extended, paths) have no seasonal
    # variants, so seasonalSheets stays false. The spawn is the bus arrival
    # tile (BusStop.busLeftToDesert warps to Desert 16,24, BusStop.cs:302-306).
    LocationDef(id: locationDesert, name: "Desert", mapFile: "Desert.json",
                interior: false, seasonalSheets: false,
                spawnX: 16 * 64, spawnY: 24 * 64,
                debugStart: true, lazyLoad: true),
    # The little cave between Desert and the Skull Cavern shaft. Its map
    # warps back to Desert 8,6 and forward through the SkullDoor action
    # (GameLocation.cs:9388-9408). Spawn is the Desert warp target (7,8).
    LocationDef(id: locationSkullCave, name: "SkullCave",
                mapFile: "SkullCave.json", interior: true,
                seasonalSheets: false, spawnX: 7 * 64, spawnY: 8 * 64,
                debugStart: true, lazyLoad: true),
    # Map-override fragment applied onto SkullCave at (10,1); debug-only
    # view until the team's skull-shrine state is modelled.
    LocationDef(id: locationSkullCaveAltar, name: "SkullCaveAltar",
                mapFile: "SkullCaveAltar.json", interior: true,
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true),
    # --- wave 10: Caldera ----------------------------------------------------
    # The forge/shrine at the bottom of the Volcano Dungeon. Caldera.json
    # warps to VolcanoDungeon9/0, which are generated Volcano levels (handled
    # by sim/volcano, not by a map file). The default spawn is the tile
    # VolcanoDungeon0 warps back to (Caldera.json warp target 11 37).
    LocationDef(id: locationCaldera, name: "Caldera",
                mapFile: "Caldera.json", interior: false,
                seasonalSheets: false, spawnX: 11 * 64, spawnY: 37 * 64,
                debugStart: true, lazyLoad: true),
    # --- wave 12: staged destinations the registry did not have yet --------
    # Spawns are the arrival tile of the warp that enters each map (checked
    # passable with the port's own collision), so a real warp and a debug/R2
    # jump land in the same place. Every row is lazy: these maps are entered
    # on demand, never at boot.
    #
    # The bath house is entered from the Railroad's Warp action
    # (Railroad.json "Warp 5 9 BathHouse_Entry"); the lockers and pool are
    # linked by Warp/WarpMensLocker/WarpWomensLocker tiles
    # (GameLocation.cs:2237-2265, :9514-9565).
    LocationDef(id: locationBathHouseEntry, name: "BathHouse_Entry",
                mapFile: "BathHouse_Entry.json", interior: true,
                seasonalSheets: false, spawnX: 5 * 64, spawnY: 9 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationBathHouseMensLocker,
                name: "BathHouse_MensLocker",
                mapFile: "BathHouse_MensLocker.json", interior: true,
                seasonalSheets: false, spawnX: 3 * 64, spawnY: 27 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationBathHouseWomensLocker,
                name: "BathHouse_WomensLocker",
                mapFile: "BathHouse_WomensLocker.json", interior: true,
                seasonalSheets: false, spawnX: 13 * 64, spawnY: 27 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationBathHousePool, name: "BathHouse_Pool",
                mapFile: "BathHouse_Pool.json", interior: true,
                seasonalSheets: false, spawnX: 6 * 64, spawnY: 0,
                debugStart: true, lazyLoad: true),
    # The Casino, behind Sandy's shop (SandyHouse warp 17 1 -> Club 8 13).
    # Vanilla's bouncer only lets the player through with the club card
    # (mail "HasClubCard", Farmer.cs:1334-1344, NPC.cs:2770-2777); the host
    # applies that simple mail gate on the warp.
    LocationDef(id: locationClub, name: "Club", mapFile: "Club.json",
                interior: true, seasonalSheets: false,
                spawnX: 8 * 64, spawnY: 13 * 64,
                debugStart: true, lazyLoad: true),
    # Night Market attractions. Both are entered from BeachNightMarket
    # LockedDoorWarp tiles with their vanilla time windows
    # (Beach-NightMarket.json), and both warp back there.
    LocationDef(id: locationSubmarine, name: "Submarine",
                mapFile: "Submarine.json", interior: true,
                seasonalSheets: false, spawnX: 14 * 64, spawnY: 15 * 64,
                debugStart: true, lazyLoad: true),
    # The gridball field. It has no incoming warp in the dumped maps (vanilla
    # reaches it from events), so the spawn is a walkable midfield tile and
    # the row is a debug view.
    LocationDef(id: locationStadium, name: "Stadium",
                mapFile: "Stadium.json", interior: true,
                seasonalSheets: false, spawnX: 25 * 64, spawnY: 5 * 64,
                debugStart: true, lazyLoad: true),
    # Summit is the cliff top above the Railroad (Railroad.json edge warp
    # 32-34 -1 -> Summit 10 29); it is outdoors with the spring outdoor
    # sheets, so it is seasonal like Railroad.
    LocationDef(id: locationSummit, name: "Summit",
                mapFile: "Summit.json", interior: false,
                seasonalSheets: true, spawnX: 10 * 64, spawnY: 29 * 64,
                debugStart: true, lazyLoad: true),
    # Witch's Swamp chain: Railroad warp 54 33 -> WitchWarpCave 4 9; the
    # cave's MagicWarp TouchAction goes to the swamp; the swamp's Warp action
    # (7 15) opens the hut. The hut's own warp returns to the swamp.
    LocationDef(id: locationWitchHut, name: "WitchHut",
                mapFile: "WitchHut.json", interior: true,
                seasonalSheets: false, spawnX: 7 * 64, spawnY: 15 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationWitchSwamp, name: "WitchSwamp",
                mapFile: "WitchSwamp.json", interior: true,
                seasonalSheets: false, spawnX: 20 * 64, spawnY: 21 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationWitchWarpCave, name: "WitchWarpCave",
                mapFile: "WitchWarpCave.json", interior: true,
                seasonalSheets: false, spawnX: 4 * 64, spawnY: 9 * 64,
                debugStart: true, lazyLoad: true),
    # BugLand is the mutant bug lair off the Sewer (Sewer.json warp 3 18 ->
    # BugLand 15 53; BugLand warps back to Sewer 3 19). Vanilla's only extra
    # state is a one-time chest (GameLocation.cs:6436-6445).
    LocationDef(id: locationBugLand, name: "BugLand",
                mapFile: "BugLand.json", interior: true,
                seasonalSheets: false, spawnX: 15 * 64, spawnY: 53 * 64,
                debugStart: true, lazyLoad: true),
    # Mastery Cave: Forest's MasteryRoom action warps to (7,11) once the
    # five skills average one mastery each (GameLocation.cs:8801-8815).
    LocationDef(id: locationMasteryCave, name: "MasteryCave",
                mapFile: "MasteryCave.json", interior: true,
                seasonalSheets: false, spawnX: 7 * 64, spawnY: 11 * 64,
                debugStart: true, lazyLoad: true),
    # Mr. Qi's walnut room: IslandWest Buildings tile 1470 warps to (7,8)
    # after 100 golden walnuts (IslandWest.cs:330-344, :385-389).
    LocationDef(id: locationQiNutRoom, name: "QiNutRoom",
                mapFile: "QiNutRoom.json", interior: true,
                seasonalSheets: false, spawnX: 7 * 64, spawnY: 8 * 64,
                debugStart: true, lazyLoad: true),
    # Forest_RaccoonHouse/Stump are map-override fragments applied onto
    # Forest (Forest.cs:253, :384), not locations of their own. They are
    # registered as debug views so the staged art stays checked; the spawn
    # is a walkable tile of the 7x6 fragment.
    LocationDef(id: locationForestRaccoonHouse, name: "Forest_RaccoonHouse",
                mapFile: "Forest_RaccoonHouse.json", interior: false,
                seasonalSheets: true, spawnX: 3 * 64, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationForestRaccoonStump, name: "Forest_RaccoonStump",
                mapFile: "Forest_RaccoonStump.json", interior: false,
                seasonalSheets: true, spawnX: 3 * 64, spawnY: 0,
                debugStart: true, lazyLoad: true),
    # Sandy's oasis shop in the Desert (Desert LockedDoorWarp 4 9, 900-2350)
    # and its back door to the Casino (SandyHouse warp 17 1 -> Club).
    LocationDef(id: locationSandyHouse, name: "SandyHouse",
                mapFile: "SandyHouse.json", interior: true,
                seasonalSheets: false, spawnX: 4 * 64, spawnY: 9 * 64,
                debugStart: true, lazyLoad: true),
    # Mermaid show on the Night Market boat (LockedDoorWarp 4 10, 1700-2430).
    LocationDef(id: locationMermaidHouse, name: "MermaidHouse",
                mapFile: "MermaidHouse.json", interior: true,
                seasonalSheets: false, spawnX: 4 * 64, spawnY: 10 * 64,
                debugStart: true, lazyLoad: true),
    # Marnie's ranch (Forest LockedDoorWarp 13 19, 900-1800).
    LocationDef(id: locationAnimalShop, name: "AnimalShop",
                mapFile: "AnimalShop.json", interior: true,
                seasonalSheets: false, spawnX: 13 * 64, spawnY: 19 * 64,
                debugStart: true, lazyLoad: true),
    # The Slime Hutch is a farm building; its human door reaches this map and
    # the map's first warp (8 13 -> Farm 14 19) is the exit, so the arrival is
    # one row above it. It is NOT buildingInterior: that flag is the shared
    # Coop/Barn husbandry path (host/locations, session.tryHusbandryAction).
    LocationDef(id: locationSlimeHutch, name: "SlimeHutch",
                mapFile: "SlimeHutch.json", interior: true,
                seasonalSheets: false, spawnX: 8 * 64, spawnY: 12 * 64,
                debugStart: true, lazyLoad: true),
    # The Night Market is a passive-festival map override of Beach in vanilla
    # (GameLocation.cs:5899-5901); it is registered as its own location so the
    # Submarine and MermaidHouse warps, which spell it "BeachNightMarket",
    # resolve. The map file keeps the hyphenated dump name.
    LocationDef(id: locationBeachNightMarket, name: "BeachNightMarket",
                mapFile: "Beach-NightMarket.json", interior: false,
                seasonalSheets: false, spawnX: 5 * 64, spawnY: 35 * 64,
                debugStart: true, lazyLoad: true),
    # --- wave 12: the movie theater -----------------------------------------
    # Lobby. The entrance spawn is one row below the screen-map warp target
    # (MovieTheaterScreen warps to MovieTheater 10 4), and the exit tiles
    # (Theater_Exit) lead back to Town. Lazy like every other interior.
    LocationDef(id: locationMovieTheater, name: "MovieTheater",
                mapFile: "MovieTheater.json", interior: true,
                seasonalSheets: false, spawnX: 10 * 64, spawnY: 5 * 64,
                debugStart: true, lazyLoad: true),
    # Auditorium. The exit warp at (1,16) returns to MovieTheater 10 4
    # (MovieTheaterScreen.json Warp property), so the debug spawn sits in the
    # aisle just above it.
    LocationDef(id: locationMovieTheaterScreen, name: "MovieTheaterScreen",
                mapFile: "MovieTheaterScreen.json", interior: true,
                seasonalSheets: false, spawnX: 7 * 64, spawnY: 6 * 64,
                debugStart: true, lazyLoad: true),
    # --- wave 12: Volcano Dungeon floors -------------------------------------
    # Generated floors; host/locations builds each map from the layout
    # texture. The spawn is the entrance stair tile VolcanoDungeon0's start
    # marker lands on in the default layout; safeSpawn falls back to the
    # decoded start marker when a layout differs.
    LocationDef(id: locationVolcanoDungeon0, name: "VolcanoDungeon0",
                mapFile: "Mines/VolcanoTemplate.json", interior: true,
                debugName: "volcanodungeon0",
                seasonalSheets: false, spawnX: 6 * 64, spawnY: 48 * 64,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationVolcanoDungeon1, name: "VolcanoDungeon1",
                mapFile: "Mines/VolcanoTemplate.json", interior: true,
                debugName: "volcanodungeon1",
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationVolcanoDungeon2, name: "VolcanoDungeon2",
                mapFile: "Mines/VolcanoTemplate.json", interior: true,
                debugName: "volcanodungeon2",
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationVolcanoDungeon3, name: "VolcanoDungeon3",
                mapFile: "Mines/VolcanoTemplate.json", interior: true,
                debugName: "volcanodungeon3",
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationVolcanoDungeon4, name: "VolcanoDungeon4",
                mapFile: "Mines/VolcanoTemplate.json", interior: true,
                debugName: "volcanodungeon4",
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationVolcanoDungeon5, name: "VolcanoDungeon5",
                mapFile: "Mines/VolcanoTemplate.json", interior: true,
                debugName: "volcanodungeon5",
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationVolcanoDungeon6, name: "VolcanoDungeon6",
                mapFile: "Mines/VolcanoTemplate.json", interior: true,
                debugName: "volcanodungeon6",
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationVolcanoDungeon7, name: "VolcanoDungeon7",
                mapFile: "Mines/VolcanoTemplate.json", interior: true,
                debugName: "volcanodungeon7",
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationVolcanoDungeon8, name: "VolcanoDungeon8",
                mapFile: "Mines/VolcanoTemplate.json", interior: true,
                debugName: "volcanodungeon8",
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true),
    LocationDef(id: locationVolcanoDungeon9, name: "VolcanoDungeon9",
                mapFile: "Mines/VolcanoTemplate.json", interior: true,
                debugName: "volcanodungeon9",
                seasonalSheets: false, spawnX: 0, spawnY: 0,
                debugStart: true, lazyLoad: true)
  ]

static:
  # The table is indexed by the enum, so a row in the wrong place would
  # silently register the wrong location.
  for i, def in LocationDefs:
    doAssert ord(def.id) == ord(i), "LocationDefs must be in LocationKind order"

proc locationDef*(kind: LocationKind): LocationDef =
  LocationDefs[kind]

proc houseMapFile*(upgradeLevel: int): string =
  ## FarmHouse.updateMap (FarmHouse.cs:1801-1806): level 0 is the starter
  ## cabin, level 1 the kitchen, levels 2 and 3 both use FarmHouse2 (level 3
  ## adds the cellar override on top).
  case upgradeLevel
  of 0: "FarmHouse.json"
  of 1: "FarmHouse1.json"
  else: "FarmHouse2.json"

proc houseEntrySpawn*(upgradeLevel: int): tuple[x, y: int] =
  ## FarmHouse.getEntryLocation (FarmHouse.cs:632-646), in the port's 64px
  ## tile units. Level 0 (3,11), level 1 (9,11), levels 2/3 (27,30); each is
  ## one row above the map's exit warp, so the existing stair tile lines up.
  case upgradeLevel
  of 0: (3 * 64, 11 * 64)
  of 1: (9 * 64, 11 * 64)
  else: (27 * 64, 30 * 64)

proc debugKey*(def: LocationDef): string =
  ## debug_start.txt spelling: debugName when set, else the map file without
  ## .json, lowercased ("FarmCave.json" -> "farmcave").
  if def.debugName.len > 0:
    return def.debugName
  var name = def.mapFile
  if name.endsWith(".json"):
    name.setLen(name.len - 5)
  name.toLowerAscii()

const IslandAliases* = [
  ## Warp-target spellings that predate the wave-8 rows. The rows themselves
  ## keep their historical names so the enum ordinals and wave-6 tests stay
  ## untouched.
  ("IslandSouth", locationIslandS),
  ("IslandHut", locationIslandHut),
  # Island_N warps to "VolcanoEntrance"; GameLocation.cs:2152-2155 rewrites
  # that target to VolcanoDungeon0 at the warp's own target tile.
  ("VolcanoEntrance", locationVolcanoDungeon0)
]

proc locationForName*(name: string): Option[LocationKind] =
  ## Warp target name -> location ("FarmCave", "SeedShop", ...).
  for def in LocationDefs:
    if def.name == name:
      return some(def.id)
  # Older island rows keep their historical names; warp targets use the
  # vanilla location names. Aliases avoid renumbering the enum.
  for (alias, kind) in IslandAliases:
    if alias == name:
      return some(kind)
  none(LocationKind)

proc locationForDebugName*(name: string): Option[LocationKind] =
  ## debug_start.txt value -> location, only for rows that accept it.
  for def in LocationDefs:
    if def.debugStart and def.debugKey == name.toLowerAscii:
      return some(def.id)
  none(LocationKind)
