## Staged-asset and texture-slot checker.
##
## Runs inside `nimble test` (see the test task in StardewValleyPS3.nimble).
## The real check reads build/ps3/run/assets exactly like the game; the
## hermetic cases below prove the checker fails with a useful message instead
## of passing silently.

import std/[os, strutils, unittest]
import stardew_ps3/content/[asset_check, locations_data]

const
  FarmMapJson = """{"format":"sdv-map-1","width":1,"height":1,
    "tileWidth":64,"tileHeight":64,
    "tileSheets":[{"id":"0","image":"Maps/spring_outdoorsTileSheet",
      "sheetWidth":16,"sheetHeight":16,"tileWidth":16,"tileHeight":16,
      "tileCount":1}],"layers":[]}"""

proc writeTexture(path: string, width, height: uint32) =
  ## SDVTEX1 header exactly as render/texture.loadTexture and asset_check
  ## read it: magic, then little-endian u32 width and height.
  var data = "SDVTEX1"
  for value in [width, height]:
    for shift in [0, 8, 16, 24]:
      data.add char((value shr shift) and 0xFF)
  writeFile(path, data)

proc writeMap(path, json: string) =
  writeFile(path, json)

proc makeStaging(name: string): string =
  result = getTempDir() / name
  if dirExists(result):
    removeDir(result)
  createDir(result / "maps")
  createDir(result / "textures")
  writeMap(result / "maps" / "Farm.json", FarmMapJson)

suite "staged assets and texture slots":
  test "every staged location and fixed atlas is present and inside policy":
    ## Skips only when the whole staging tree is absent (clean checkout);
    ## a complete staging with one referenced asset missing fails below.
    if not dirExists(DefaultAssetRoot):
      echo "  [SKIP] no ", DefaultAssetRoot, " in this checkout"
    else:
      let result = checkStagedAssets()
      for line in result.reports:
        echo "  ", line
      for problem in result.problems:
        echo "  ", formatProblem(problem)
      check result.problems.len == 0
      # All LocationDefs rows are covered, including the newer maps.
      check result.reports.len == LocationDefs.len

  test "a missing seasonal variant names the texture and the location":
    let root = makeStaging("sdv_asset_check_missing")
    for season in ["spring", "summer", "fall"]:
      writeTexture(root / "textures" / ("Maps_" & season &
                                        "_outdoorsTileSheet.rgba"), 16, 16)
    let result = checkStagedAssets(
      root, locations = @[LocationDefs[locationFarm]],
      fixed = newSeq[FixedAtlas]())
    check result.problems.len == 1
    let text = formatProblem(result.problems[0])
    check text.contains("Maps_winter_outdoorsTileSheet")
    check text.contains("Farm")
    check text.contains("not staged")
    removeDir(root)

  test "a complete staging passes the hermetic check":
    let root = makeStaging("sdv_asset_check_ok")
    for season in ["spring", "summer", "fall", "winter"]:
      writeTexture(root / "textures" / ("Maps_" & season &
                                        "_outdoorsTileSheet.rgba"), 16, 16)
    let result = checkStagedAssets(
      root, locations = @[LocationDefs[locationFarm]],
      fixed = newSeq[FixedAtlas]())
    check result.problems.len == 0
    check result.reports.len == 1
    check result.reports[0].contains("Farm: 1 sheets -> slots 2")
    removeDir(root)

  test "a texture over 4096 px is rejected by name":
    let root = makeStaging("sdv_asset_check_big")
    for season in ["spring", "summer", "fall", "winter"]:
      writeTexture(root / "textures" / ("Maps_" & season &
                                        "_outdoorsTileSheet.rgba"), 8192, 16)
    let result = checkStagedAssets(
      root, locations = @[LocationDefs[locationFarm]],
      fixed = newSeq[FixedAtlas]())
    check result.problems.len == 4
    check formatProblem(result.problems[0]).contains("4096")
    removeDir(root)

  test "more tile sheets than the slot policy allows is reported":
    let root = makeStaging("sdv_asset_check_slots")
    var sheets: seq[string] = @[]
    for i in 0 .. 6:
      sheets.add("""{"id":""" & $i & ""","image":"Maps/spring_outdoorsTileSheet"""" &
                 ""","sheetWidth":16,"sheetHeight":16,"tileWidth":16,""" &
                 """"tileHeight":16,"tileCount":1}""")
    writeMap(root / "maps" / "Farm.json",
             """{"format":"sdv-map-1","width":1,"height":1,"tileSheets":[""" &
             sheets.join(",") &
             """],"layers":[]}""")
    for season in ["spring", "summer", "fall", "winter"]:
      writeTexture(root / "textures" / ("Maps_" & season &
                                        "_outdoorsTileSheet.rgba"), 16, 16)
    let result = checkStagedAssets(
      root, locations = @[LocationDefs[locationFarm]],
      fixed = newSeq[FixedAtlas]())
    check result.problems.len == 1
    check formatProblem(result.problems[0]).contains("slot policy")
    removeDir(root)
