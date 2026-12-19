## Wave 10 lane NPCWORLD: NPCs inside the registered interiors.
##
## Covers the schedule map-name translation (AnimalShop -> MarnieBarn,
## CommunityCenter -> the live variant, Sunroom -> SeedShop), per-location
## runtime queries, spawning characters whose home region is not Town, the
## off-screen snap that keeps schedule pathing off the player's map, and the
## two talk-opened shops (Krobus/Dwarf).
##
## Host-only; no assets and no renderer needed.

import std/[json, options, tables, unittest]
import stardew_ps3/content/npc as npcdoc
import stardew_ps3/sim/[calendar, npc, npc_runtime]

suite "npcworld: schedule map-name translation":
  test "vanilla interior names map to the port's location rows":
    check canonicalNpcLocation("AnimalShop") == "MarnieBarn"
    check canonicalNpcLocation("Sunroom") == "SeedShop"
    check canonicalNpcLocation("CommunityCenter") == "CommunityCenter_Ruins"
    check canonicalNpcLocation("CommunityCenter", "CommunityCenter_Joja") ==
      "CommunityCenter_Joja"
    # Registered names pass through untouched.
    check canonicalNpcLocation("Saloon") == "Saloon"
    check canonicalNpcLocation("MarnieBarn") == "MarnieBarn"
    # An unported map keeps its vanilla spelling instead of being invented.
    check canonicalNpcLocation("BathHouse_Entry") == "BathHouse_Entry"

  test "applyLocationAliases rewrites entries and the default spawn":
    var schedule = ParsedSchedule(
      entries: @[
        ScheduleEntry(time: 830, locationName: "AnimalShop", tileX: 17, tileY: 5),
        ScheduleEntry(time: 2100, locationName: "AnimalShop", tileX: 12,
                      tileY: 5, behavior: "sleep")],
      defaultLocation: "AnimalShop", defaultX: 12, defaultY: 5)
    schedule.applyLocationAliases()
    check schedule.entries[0].locationName == "MarnieBarn"
    check schedule.entries[1].locationName == "MarnieBarn"
    check schedule.defaultLocation == "MarnieBarn"
    # Coordinates are untouched: the alias only renames the map.
    check schedule.entries[0].tileX == 17

suite "npcworld: runtime spawning in interiors":
  const interiorFixture = """[
    {"name":"Marnie","displayName":"Marnie","homeLocation":"Town",
     "schedules":{"spring":"830 AnimalShop 17 5 0/2100 AnimalShop 12 5 3 marnie_sleep"}},
    {"name":"Gus","displayName":"Gus","homeLocation":"Town",
     "schedules":{"spring":"800 Saloon 16 4 2/2400 Saloon 23 4 1 gus_sleep"}},
    {"name":"Sandy","displayName":"Sandy","homeLocation":"Desert",
     "schedules":{"spring":"900 Desert 12 5 2/2100 Desert 10 4 1 sandy_sleep"}}
  ]"""

  test "schedule location aliases put Marnie on the MarnieBarn map":
    let chars = loadCharactersJson(parseJson(interiorFixture))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Spring)
    check runtime.npcCountInLocation("MarnieBarn") == 1
    check runtime.npcCountInLocation("AnimalShop") == 0
    check runtime.npcByName("Marnie") == 0
    check runtime.npcsInLocation("Saloon") == @[1]

  test "a non-Town home region still spawns when it has a schedule":
    # Sandy's HomeRegion is Desert; the old Town-only filter dropped her.
    let chars = loadCharactersJson(parseJson(interiorFixture))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Spring)
    check runtime.npcByName("Sandy") == 2
    check runtime.npcCountInLocation("Desert") == 1

  test "the Community Center variant follows the runtime override":
    const fixture = """[
      {"name":"Lewis","displayName":"Lewis","homeLocation":"Town",
       "schedules":{"spring":"1040 CommunityCenter 55 6 0"}}
    ]"""
    let chars = loadCharactersJson(parseJson(fixture))
    var runtime = newNpcRuntime()
    runtime.communityCenterLocation = "CommunityCenter_Refurbished"
    runtime.spawnCharacters(chars, Spring)
    check runtime.npcCountInLocation("CommunityCenter_Refurbished") == 1
    check runtime.npcCountInLocation("CommunityCenter_Ruins") == 0

suite "npcworld: off-screen schedule pathing":
  const walkerFixture = """[
    {"name":"Walker","displayName":"Walker","homeLocation":"Town",
     "schedules":{"spring":"600 Saloon 5 5 2/900 Saloon 8 8 2"}}
  ]"""

  test "an off-screen same-map entry snaps instead of pathing the wrong map":
    let chars = loadCharactersJson(parseJson(walkerFixture))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Spring)
    let blocked = proc(tx, ty: int): bool = false
    # The player is on the Farm, so Saloon collision is unknown: snap.
    runtime.updateAll(blocked, 900, currentLocation = "Farm")
    let entity = runtime.npcAt(0).get
    check entity.locationName == "Saloon"
    check entity.standingTileX == 8
    check entity.standingTileY == 8
    check entity.entryIndex == 2

  test "the same entry walks when the NPC is on the player's map":
    let chars = loadCharactersJson(parseJson(walkerFixture))
    var runtime = newNpcRuntime()
    runtime.spawnCharacters(chars, Spring)
    let open = proc(tx, ty: int): bool = true
    runtime.updateAll(open, 900, currentLocation = "Saloon")
    let entity = runtime.npcAt(0).get
    check entity.activeRoute.len > 0
    check entity.entryIndex == 1

suite "npcworld: talk-opened shops":
  test "Krobus opens ShadowShop only in the Sewer":
    check npcTalkShopId("Krobus", "Sewer") == "ShadowShop"
    check npcTalkShopId("Krobus", "Town") == ""

  test "the Dwarf opens Dwarf only in the Mine":
    check npcTalkShopId("Dwarf", "Mine") == "Dwarf"
    check npcTalkShopId("Dwarf", "Sewer") == ""

  test "ordinary villagers have no talk shop":
    check npcTalkShopId("Marnie", "MarnieBarn") == ""
    check npcTalkShopId("Gus", "Saloon") == ""
