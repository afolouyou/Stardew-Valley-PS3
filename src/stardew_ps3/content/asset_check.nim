## Static checker for the staged assets and the texture-slot policy.
##
## Catches the silent failure class: a texture referenced by a map or by the
## renderer is not staged, `rhiSetTextureSlot` rejects it, and the game boots
## without the art. Runs as a host test (no device, no GPU) and reads the same
## `sdv-map-1` loader the game uses, so a map that loads at runtime is checked
## with exactly its runtime tile sheets.
##
## The slot policy is normative in `bones_rhi/docs/RHI_CONTRACT.md` §8; the
## measured budget is `.opencode/plan/TEXTURE_BUDGET.md`.

import std/[os, sequtils, strutils]
import ./[locations_data, map]

const
  DefaultAssetRoot* = "build/ps3/run/assets"

  ## RSX binds at most 4096 px per axis (RHI_TEXTURE_MAX_DIM in
  ## bones_rhi/bindings/rhi.h).
  MaxTextureDimension* = 4096

  ## Map-capable slots per context (RHI_CONTRACT §8.4): the contiguous map
  ## range plus the overlay pool, excluding every fixed atlas. Farm-like maps
  ## start at 2 because slot 1 carries crops; non-farm maps start at 1.
  MapSlotsFarmTextures* = [2, 3, 4, 5, 12, 14]
  MapSlotsWorld* = [1, 2, 3, 4, 5, 6, 12, 14]

type
  AssetProblem* = object
    location*: string   ## Location name, or "global" for a fixed atlas.
    asset*: string      ## Texture name or map file.
    reason*: string

  AssetCheck* = object
    problems*: seq[AssetProblem]
    reports*: seq[string]  ## One line per location, for the test log.

  FixedAtlas* = object
    ## One renderer role that binds a texture. `files` lists the SDVTEX1
    ## basenames the role reads (the farmer role composes four sheets at
    ## runtime into one 64x256 atlas, so it has more than one file).
    label*: string
    files*: seq[string]

proc defaultFixedAtlases*(): seq[FixedAtlas] =
  ## Every fixed atlas a render path can bind, with the slot it targets
  ## documented in `render/slots.nim`. Keep in step when a new role lands.
  result = @[
    FixedAtlas(label: "player (composed)", files: @[
      "Characters_Farmer_farmer_base", "Characters_Farmer_pants",
      "Characters_Farmer_shirts", "Characters_Farmer_hairstyles"]),
    FixedAtlas(label: "crops", files: @["TileSheets_crops"]),
    FixedAtlas(label: "dirt", files: @["TerrainFeatures_hoeDirt"]),
    FixedAtlas(label: "furniture", files: @["TileSheets_furniture"]),
    FixedAtlas(label: "buildings", files: @["Buildings_farm_atlas"]),
    FixedAtlas(label: "npc", files: @["Characters_NPCs_atlas"]),
    FixedAtlas(label: "objects", files: @["Maps_springobjects"]),
    FixedAtlas(label: "cursors", files: @["LooseSprites_Cursors"]),
    FixedAtlas(label: "craftables", files: @["TileSheets_craftables"]),
    FixedAtlas(label: "font", files: @["Fonts_UiFont"]),
    FixedAtlas(label: "title buttons", files: @["Minigames_TitleButtons"]),
    FixedAtlas(label: "title clouds", files: @["Minigames_Clouds"]),
    FixedAtlas(label: "splash", files: @["Minigames_TitleButtons_intro"]),
    FixedAtlas(label: "shop portrait", files: @["Portraits_Pierre"]),
    # Reserved on PS3 (slots.nim), bound by the Linux target, and planned by
    # EXPANSION_FISHING; checked so the art cannot silently disappear.
    FixedAtlas(label: "fishing bobbers", files: @["TileSheets_bobbers"])
  ]

type TextureSize = object
  present, valid: bool
  width, height: int

proc readTextureSize(path: string): TextureSize =
  ## Reads just the SDVTEX1 header written by assetdump: 7-byte magic, then
  ## little-endian u32 width and height. Same layout as
  ## `render/texture.loadTexture`, without loading the pixels.
  result.present = fileExists(path)
  if not result.present:
    return
  var header: array[15, char]
  let f = open(path, fmRead)
  let got = f.readBuffer(addr header[0], header.len)
  f.close()
  if got < header.len or header[0 .. 6].join != "SDVTEX1":
    return
  var width, height: uint32
  for i in 0 .. 3:
    width = width or (uint32(uint8(header[7 + i])) shl (8 * i))
    height = height or (uint32(uint8(header[11 + i])) shl (8 * i))
  if width == 0 or height == 0:
    return
  result.valid = true
  result.width = int(width)
  result.height = int(height)

proc textureName(image: string): string =
  ## `Maps/spring_town` -> `Maps_spring_town`: the assetdump file naming
  ## (separators become '_', a trailing image extension is dropped).
  result = image.replace('\\', '_').replace('/', '_')
  for ext in [".png", ".xnb", ".bmp"]:
    if result.toLowerAscii.endsWith(ext):
      result.setLen(result.len - ext.len)
      break

proc seasonalVariants(image: string, seasonal: bool): seq[string] =
  ## Every image a map can reference across the year. Seasonal locations swap
  ## the season prefix at runtime (`render/scene.seasonalImageName`), so all
  ## four variants must be staged, not just the current season's.
  let normalized = image.replace('\\', '/')
  if not seasonal:
    return @[normalized]
  let slash = normalized.rfind('/')
  let directory = if slash >= 0: normalized[0 .. slash] else: ""
  let base = if slash >= 0: normalized[slash + 1 .. ^1] else: normalized
  for prefix in ["spring_", "summer_", "fall_", "winter_"]:
    if base.startsWith(prefix):
      for season in ["spring", "summer", "fall", "winter"]:
        result.add directory & season & base[prefix.len - 1 .. ^1]
      return
  @[normalized]

proc usesFarmTextures*(def: LocationDef): bool =
  ## Farm and FarmHouse bind the farm texture set (`loadFarmTextures` in the
  ## host), which shifts their map slots to 2 and fixes slots 1/6/10.
  def.id == locationFarm or def.id == locationFarmHouse

proc checkTexture(root: string, name, location: string,
                  problems: var seq[AssetProblem]) =
  let path = root / "textures" / (name & ".rgba")
  let size = readTextureSize(path)
  if not size.present:
    problems.add AssetProblem(location: location, asset: name,
                              reason: "texture not staged")
  elif not size.valid:
    problems.add AssetProblem(location: location, asset: name,
                              reason: "invalid SDVTEX1 header")
  elif size.width > MaxTextureDimension or
       size.height > MaxTextureDimension:
    problems.add AssetProblem(
      location: location, asset: name,
      reason: "dimension " & $size.width & "x" & $size.height &
              " above the RSX ceiling of " & $MaxTextureDimension)

proc checkStagedAssets*(root = DefaultAssetRoot,
                        locations: openArray[LocationDef] = LocationDefs,
                        fixed: seq[FixedAtlas] = defaultFixedAtlases()
                       ): AssetCheck =
  ## Walk every LocationDef: load its map JSON, expand seasonal sheet names,
  ## and verify each referenced texture exists with a sane header. Then do the
  ## same for the fixed renderer atlases. Empty problems means the staging is
  ## complete and inside the slot policy.
  result.problems = @[]
  result.reports = @[]

  for def in locations:
    let mapPath = root / "maps" / def.mapFile
    if not fileExists(mapPath):
      result.problems.add AssetProblem(
        location: def.name, asset: "maps/" & def.mapFile,
        reason: "map JSON not staged")
      continue
    var gameMap: GameMap
    try:
      gameMap = loadMap(mapPath)
    except CatchableError as error:
      result.problems.add AssetProblem(
        location: def.name, asset: "maps/" & def.mapFile,
        reason: "map JSON unreadable: " & error.msg)
      continue

    let allowed: seq[int] =
      if usesFarmTextures(def): @MapSlotsFarmTextures else: @MapSlotsWorld
    var used: seq[int] = @[]
    if gameMap.tileSheets.len > allowed.len:
      result.problems.add AssetProblem(
        location: def.name, asset: def.mapFile,
        reason: "map asks for " & $gameMap.tileSheets.len &
                " tile sheets but the slot policy allows " & $allowed.len &
                " map slots here (RHI_CONTRACT §8.4)")
    for i, sheet in gameMap.tileSheets:
      if i >= allowed.len:
        break
      used.add allowed[i]
      for image in seasonalVariants(sheet.image, def.seasonalSheets):
        checkTexture(root, textureName(image), def.name, result.problems)
    result.reports.add def.name & ": " & $gameMap.tileSheets.len &
      " sheets -> slots " & used.mapIt($it).join(",") & " (" &
      $allowed.len & " available)"

  for atlas in fixed:
    for name in atlas.files:
      checkTexture(root, name, "global", result.problems)

proc formatProblem*(problem: AssetProblem): string =
  ## Human-readable one-liner for the test log; always names the asset and the
  ## location it is needed for.
  problem.location & ": " & problem.asset & ": " & problem.reason
