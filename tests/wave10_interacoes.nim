## Wave 10 lane INTERACOES: the vanilla tile Actions that open the Tailoring,
## Dye, Forge, Blacksmith/Geode, Gunther and Special Orders menus, plus the
## real Data/TailoringRecipes loader. The menus themselves are already covered
## by wave8_forja / wave8_museu; this file pins the new wiring surface.
##
## Vanilla anchors:
##   GameLocation.cs:9006-9009   Action Forge
##   GameLocation.cs:9044-9052   Action SpecialOrders
##   GameLocation.cs:9194-9219   Action Tailoring / DyePot
##   GameLocation.cs:9896-9898   Action Blacksmith
##   LibraryMuseum.cs:238-252    Action Gunther
##   Caldera.cs:133-136          Forge by Buildings tile index

import std/[json, options, os, unittest]
import stardew_ps3/content/[actions, forge_data]
import stardew_ps3/sim/[items, tailoring]

suite "wave10 menu action parsing":
  test "each menu tile keeps its own MapActionKind":
    check parseMapAction("Tailoring").kind == mapActionTailoring
    check parseMapAction("DyePot").kind == mapActionDyePot
    check parseMapAction("Forge").kind == mapActionForge
    check parseMapAction("Blacksmith").kind == mapActionBlacksmith
    check parseMapAction("Gunther").kind == mapActionGunther
    check parseMapAction("SpecialOrders").kind == mapActionSpecialOrders

  test "menu actions are never the generic unsupported branch":
    for value in ["Tailoring", "DyePot", "Forge", "Blacksmith", "Gunther",
                  "SpecialOrders"]:
      let action = parseMapAction(value)
      check action.kind != mapActionUnsupported
      check action.name == value

  test "an empty Action stays none and an unknown one stays unsupported":
    check parseMapAction("").kind == mapActionNone
    check parseMapAction("TotallyUnknownThing").kind == mapActionUnsupported

  test "menu actions have no time gate":
    for kind in [mapActionTailoring, mapActionDyePot, mapActionForge,
                 mapActionBlacksmith, mapActionGunther,
                 mapActionSpecialOrders]:
      check isOpen(MapAction(kind: kind), 600)
      check isOpen(MapAction(kind: kind), 2500)

suite "wave10 tailoring data":
  proc writeTemp(name, body: string): string =
    result = getTempDir() / name
    writeFile(result, body)

  test "Data/TailoringRecipes PascalCase rows load":
    let path = writeTemp("w10-tailor-pascal.json", """[
      {"FirstItemTags": ["cloth"], "SecondItemTags": ["color_red"],
       "CraftedItemId": "(S)1001", "CraftedItemIds": [],
       "CraftedItemIdFeminine": "(S)1002"}]""")
    let recipes = loadTailorRecipes(path)
    check recipes.len == 1
    check recipes[0].firstItemTags == @["cloth"]
    check recipes[0].secondItemTags == @["color_red"]
    check recipes[0].craftedItemId == "(S)1001"
    check recipes[0].craftedItemIdFeminine == "(S)1002"

  test "camelCase rows load too, so an assetdump rename cannot empty the menu":
    let path = writeTemp("w10-tailor-camel.json", """[
      {"firstItemTags": ["cloth"], "secondItemTags": ["color_blue"],
       "craftedItemId": "(P)12", "craftedItemIds": ["(P)13"]}]""")
    let recipes = loadTailorRecipes(path)
    check recipes.len == 1
    check recipes[0].firstItemTags == @["cloth"]
    check recipes[0].craftedItemIds == @["(P)13"]

  test "a loaded recipe actually drives the tailoring craft":
    let path = writeTemp("w10-tailor-craft.json", """[
      {"FirstItemTags": ["cloth"], "SecondItemTags": ["color_red"],
       "CraftedItemId": "(S)1001"}]""")
    let recipes = loadTailorRecipes(path)
    var cloth = initItemStack("Object", "338", 1)
    cloth.contextTags = @["cloth"]
    var red = initItemStack("Object", "390", 1)
    red.contextTags = @["color_red"]
    let made = craftItem(cloth, red, recipes)
    check made.kind == trkItem
    check made.item.get.itemType == "Shirt"
    check made.item.get.itemId == "1001"

  test "a missing recipe file is an empty list, not a crash":
    check loadTailorRecipes(getTempDir() / "w10-no-such-tailor.json").len == 0

  test "loadForgeData reports whether the tailoring asset was staged":
    let dir = getTempDir() / "w10-forge-data"
    if dirExists(dir):
      removeDir(dir)
    createDir(dir)
    writeFile(dir / "objects.json", """{}""")
    let without = loadForgeData(dir)
    check not without.tailoringLoaded
    writeFile(dir / "tailoring_recipes.json", """[
      {"FirstItemTags": ["cloth"], "SecondItemTags": ["color_red"],
       "CraftedItemId": "(S)1001"}]""")
    let with = loadForgeData(dir)
    check with.tailoringLoaded
    check with.tailorRecipes.len == 1
