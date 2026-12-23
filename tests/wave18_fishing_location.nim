## Wave 18: the fishing location name covers every registered map.
##
## Vanilla keys fish spawn data by GameLocation.Name (GameLocation.cs:
## 13974-14042). The port used to answer only Farm/Town/BusStop, which
## silently disabled splash points and location fish elsewhere.

import std/[unittest]

import stardew_ps3/content/locations_data
import stardew_ps3/host/session

suite "wave18 fishing location names":
  test "the three original maps keep their Data/Locations names":
    check fishingLocationNameFor(locationFarm) == "Farm"
    check fishingLocationNameFor(locationTown) == "Town"
    check fishingLocationNameFor(locationBusStop) == "BusStop"

  test "outdoor maps with water now resolve too":
    check fishingLocationNameFor(locationMountain) == "Mountain"
    check fishingLocationNameFor(locationForest) == "Forest"
    check fishingLocationNameFor(locationBeach) == "Beach"
    check fishingLocationNameFor(locationDesert) == "Desert"

  test "interiors resolve by name but only water tiles can fish":
    check fishingLocationNameFor(locationFarmHouse) == "FarmHouse"
    check fishingLocationNameFor(locationSewer) == "Sewer"
    check fishingLocationNameFor(locationIslandSouthEast) == "IslandSouthEast"
