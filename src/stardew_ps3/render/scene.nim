## Presentation-independent scene construction for the Farm MVP.
##
## The output is submission-ordered quads in screen pixels. The PS3 runtime
## turns each quad into one ps3_rsx2d command; the host preview rasterizes the
## exact same list. Keeping that conversion in one place is what makes the
## emulator screenshot and the host preview comparable.

import std/[algorithm, options, strutils, tables]
import ../content/map
import ../sim/[crops, items, model, terrain_features, world]
import ../ui/[hud, machine_ui]
import ../ui/ui_scale
import ./[appearance, seat_view, slots, terrain_art, texture, ui_metrics]
export slots

type
  SceneQuadKind* = enum
    quadSprite
    quadFill
    quadBlend

  SceneQuad* = object
    kind*: SceneQuadKind
    slot*: int
    dstX*, dstY*, dstW*, dstH*: int
    srcX*, srcY*, srcW*, srcH*: int
    texW*, texH*: int
    color*: uint32       ## RGB tint for sprites, ARGB for fill/blend.
    alpha*: uint8
    flipX*: bool

  NpcDrawInfo* = object
    ## Flat primitive record passed from ps3_main (via sim/npc_facade) into the
    ## renderer. Deliberately free of Table/Option/composite types so scene.nim
    ## never pulls std/tables transitively and the explicit cint discipline in
    ## ps3_main stays intact. positionX/positionY are the NPC's raw pixel
    ## position (Character.Position, fed by npcPositionX/npcPositionY); a
    ## schedule-snapped NPC sits at tile * 64 (NPC.cs:7128-7131), identical to
    ## what tileX/tileY used to encode, so per-frame walking now slides the
    ## sprite smoothly.
    positionX*, positionY*: float32
    facing*: int        ## 0=up 1=right 2=down 3=left, same encoding as Farmer.
    srcX*, srcY*: int   ## Atlas origin of this character's 64x(rows*32) sheet.
                        ## srcX is the 64px column (0/64/128/192) and srcY the
                        ## top row; the direction cell is srcX + baseX at draw
                        ## time.
    sheet*: int         ## Legacy field from the split atlas; ignored now that
                        ## every character lives on Characters_NPCs_atlas.

  MachineDrawInfo* = object
    ## One placed big craftable. ps3_main builds this from machine_adapter /
    ## machine_ui and passes only flat primitives; scene.nim never imports sim.
    ## spriteIndex is Data/BigCraftables' SpriteIndex (the Object's
    ## parentSheetIndex) and offset is MachineFrame.offset (0 base, 1 next),
    ## matching Object.GetSourceRect(offset, ParentSheetIndex). The 16x32 cell
    ## is drawn at 4x with its foot at the tile base.
    tileX*, tileY*: int
    spriteIndex*, offset*: int
    flipX*: bool

  ChestDrawInfo* = object
    ## One placed Chest in the current location. The host filters GameSave
    ## chests by location name; the chest draws its 16x16 springobjects icon at
    ## 4x on the tile, the same fallback the mine containers use.
    tileX*, tileY*: int
    itemId*: string

  AnimalDrawInfo* = object
    ## One farm animal inside a Coop/Barn interior. Source cells are supplied
    ## by the host from Data/FarmAnimals (SpriteWidth/SpriteHeight) and the
    ## packed Animals atlas layout; scene only scales them 4x like vanilla
    ## (FarmAnimal.cs:1359-1361).
    tileX*, tileY*: int
    srcX*, srcY*, srcW*, srcH*: int
    flipX*: bool

  ChildDrawInfo* = object
    ## One Child in the FarmHouse. The real art lives on Characters/Baby* and
    ## Characters/Toddler* sheets (Child.cs:107-131), neither staged in the
    ## port, so scene draws a documented silhouette instead: `color` is the
    ## body fill and the head is a lighter square above it. When a Kids atlas
    ## is staged, srcX/srcY/srcW/srcH already describe the cell and can replace
    ## the fallback without changing this record.
    tileX*, tileY*: int
    srcX*, srcY*, srcW*, srcH*: int
    color*: uint32

  PetDrawInfo* = object
    ## One Pet in the FarmHouse. Pet art is Animals/cat or Animals/dog from
    ## Data/Pets (Pet.cs:293-300), not staged; same silhouette fallback.
    tileX*, tileY*: int
    srcX*, srcY*, srcW*, srcH*: int
    color*: uint32
    flipX*: bool

  FarmView* = object
    quads*: seq[SceneQuad]
    bank*: TextureBank
    mapSlots*: seq[int]
    playerSlot*: int
    cropSlot*: int
    dirtSlot*: int
    furnitureSlot*: int
    ## Wall/floor pattern atlas slot on indoor maps (Maps/walls_and_floors).
    ## Shares DirtSlot (6) because an indoor map binds no hoeDirt sheet; -1
    ## when the slot is claimed by a map sheet or the texture is missing.
    wallSlot*: int
    buildingSlot*: int
    craftablesSlot*: int ## Slot 10 on the Farm, -1 elsewhere. Machines only
                         ## exist in GameSave.machines for the Farm; a missing
                         ## TileSheets_craftables.rgba leaves width 0 and
                         ## addSprite skips every machine quad.
    npcSlot*: int       ## Slot 7 when Town, -1 elsewhere. Holds
                        ## Characters_NPCs_atlas.rgba; unbound slots emit zero
                        ## quads, so missing art is non-fatal.
    animalSlot*: int    ## Slot 7 while inside a Coop/Barn, -1 elsewhere. Shares
                        ## FurnitureSlot on purpose: an animal house has no
                        ## furniture. Bound lazily by the host; unbound slots
                        ## emit zero quads.
    hasPants*: bool
    hasShirt*: bool
    hasHair*: bool
    hasHat*: bool
    hasAccessory*: bool
    ## Farmer.bathingClothes (Farmer.cs:717): the bath house swimsuit, which
    ## replaces the shirt, pants and hat (FarmerRenderer.cs:663-785, :5471).
    bathingClothes*: bool
    cameraX*: int
    cameraY*: int
    viewportWidth*: int
    viewportHeight*: int
    error*: string

proc bindTexture(bank: var TextureBank, slot: int, path: string): bool =
  if slot < 0 or slot >= bank.len:
    return false
  bank[slot] = loadTexture(path)
  bank[slot].width > 0 and bank[slot].height > 0

proc seasonalImageName(image, season: string): string =
  ## GameLocation.GetSeasonalTilesheetName: any sheet whose file name starts
  ## with a season prefix is swapped for the current outdoor season.
  if season.len == 0:
    return image
  let slash = max(image.rfind('/'), image.rfind('\\'))
  let directory = if slash >= 0: image[0 .. slash] else: ""
  let base = if slash >= 0: image[slash + 1 .. ^1] else: image
  for prefix in ["spring_", "summer_", "fall_", "winter_"]:
    if base.startsWith(prefix):
      return directory & season & base[prefix.len - 1 .. ^1]
  image


proc loadFarmView*(assetDirectory: string, map: GameMap,
                   indoor = false, farmer = FarmerState(),
                   mapSlotStart = 2, loadFarmTextures = true,
                   season = "", npcAtlas = "",
                   npcSlotOverride = -1,
                   onSlot: proc(slot: int, tex: var Texture) = nil): FarmView =
  ## `onSlot` lets the host upload each bound texture as soon as it is loaded
  ## and drop its CPU pixels, keeping the PS3 heap peak to one sheet at a time.
  template notifySlot(slot: int) =
    if onSlot != nil:
      onSlot(slot, result.bank[slot])
  result.playerSlot = PlayerSlot
  result.cropSlot = if loadFarmTextures: CropSlot else: -1
  result.dirtSlot = if loadFarmTextures: DirtSlot else: -1
  result.furnitureSlot =
    if loadFarmTextures and indoor: FurnitureSlot else: -1
  result.buildingSlot =
    if loadFarmTextures and not indoor: BuildingSlot else: -1
  result.craftablesSlot = if loadFarmTextures: CraftablesSlot else: -1
  result.wallSlot = -1
  result.animalSlot = -1
  # Wave 2 NPC draw. Slot 7 is free only on non-farm outdoor maps (Town has
  # six map sheets at slots 1-6 and no crop/dirt/furniture/building textures),
  # so the atlas binds there and nowhere else. Missing file leaves width 0;
  # addSprite already skips zero-width slots, so absent art emits zero quads.
  result.npcSlot =
    if npcSlotOverride >= 0: npcSlotOverride
    elif not loadFarmTextures and not indoor: NpcSlot
    else: -1
  ## A map with more sheets than the regular layout can overlap the object
  ## icon slot (Town-Christmas has eight sheets at 1..8, i.e. slot 8). Binding
  ## springobjects over a map sheet would draw garbage tiles, so the object
  ## atlas is skipped when the map claims its slot; menus that need item icons
  ## do not open during the festival MVP.
  let mapClaimsObjectsSlot =
    ObjectsSlot >= mapSlotStart and
      ObjectsSlot < mapSlotStart + map.tileSheets.len
  result.mapSlots = newSeq[int](map.tileSheets.len)
  for i in 0 ..< result.mapSlots.len:
    result.mapSlots[i] = -1

  let textureDirectory = assetDirectory & "/textures/"
  let appearance = composeFarmerAppearance(textureDirectory, farmer)
  if appearance.hasBase:
    result.bank[PlayerSlot] = appearance.texture
    result.hasPants = appearance.hasPants
    result.hasShirt = appearance.hasShirt
    result.hasHair = appearance.hasHair
    result.hasHat = appearance.hasHat
    result.hasAccessory = appearance.hasAccessory
  elif not result.bank.bindTexture(PlayerSlot,
      textureDirectory & "Characters_Farmer_farmer_base.rgba"):
    result.error = "missing farmer_base.rgba"
  notifySlot(PlayerSlot)
  if loadFarmTextures:
    if not result.bank.bindTexture(CropSlot,
        textureDirectory & "TileSheets_crops.rgba"):
      result.error = "missing crops.rgba"
    notifySlot(CropSlot)
    if not result.bank.bindTexture(DirtSlot,
        textureDirectory & "TerrainFeatures_hoeDirt.rgba"):
      result.error = "missing hoeDirt.rgba"
    notifySlot(DirtSlot)
    # Big-craftable/machine sheet. Optional while the extractor catches up:
    # bindTexture leaves width 0 when absent, and addSprite skips the quads.
    discard result.bank.bindTexture(CraftablesSlot,
        textureDirectory & "TileSheets_craftables.rgba")
    notifySlot(CraftablesSlot)
    if indoor:
      discard result.bank.bindTexture(FurnitureSlot,
          textureDirectory & "TileSheets_furniture.rgba")
      notifySlot(FurnitureSlot)
    else:
      discard result.bank.bindTexture(BuildingSlot,
          textureDirectory & "Buildings_farm_atlas.rgba")
      notifySlot(BuildingSlot)
  # Lane A: real item icons in the hotbar. Maps/springobjects.rgba is a
  # 384x624 grid of 16x16 tiles, 24 columns wide; drawHotbar indexes it by
  # parentSheetIndex. Bound on every location so Town/SeedShop menus can reuse
  # it later; failure is non-fatal and falls back to colored squares.
  #
  # Maps_itemIcons.rgba (tools/pack_item_icons) is the same sheet with the
  # tools and weapons sheets appended below it, so tool/weapon stacks resolve
  # on the same slot (no second texture slot). When it is not staged the plain
  # springobjects sheet binds exactly as before and itemIconSourceRect rejects
  # the regions that are not there.
  if not mapClaimsObjectsSlot:
    if not result.bank.bindTexture(ObjectsSlot,
        textureDirectory & "Maps_itemIcons.rgba"):
      discard result.bank.bindTexture(ObjectsSlot,
          textureDirectory & "Maps_springobjects.rgba")
    notifySlot(ObjectsSlot)

  if indoor and not loadFarmTextures:
    # Wallpaper/flooring art for the interior. DirtSlot is unused indoors and
    # the map sheets were assigned from mapSlotStart, so bind only when the
    # slot is free (RHI_CONTRACT §8: one owner per slot).
    let claimed = DirtSlot >= mapSlotStart and
                  DirtSlot < mapSlotStart + map.tileSheets.len
    if not claimed and result.bank.bindTexture(DirtSlot,
        textureDirectory & "Maps_walls_and_floors.rgba"):
      result.wallSlot = DirtSlot
      notifySlot(DirtSlot)

  # Fase 0 UI: the Cursors atlas backs the vanilla clock/money HUD. Bound on
  # every location (not just the farm) so the clock persists across warps.
  discard result.bank.bindTexture(CursorsSlot,
      textureDirectory & "LooseSprites_Cursors.rgba")
  notifySlot(CursorsSlot)

  # Wave 2 NPC draw. Bind the atlas only where npcSlot is usable (non-farm
  # outdoor maps). Missing file leaves width 0; addSprite already skips
  # zero-width slots, so absent art emits zero quads and Town still renders.
  if result.npcSlot >= 0:
    let atlasName =
      if npcAtlas.len > 0: npcAtlas
      else: "Characters_NPCs_atlas"
    discard result.bank.bindTexture(result.npcSlot,
        textureDirectory & atlasName & ".rgba")
    notifySlot(result.npcSlot)

  for i in 0 ..< map.tileSheets.len:
    let slot = mapSlotStart + i
    if slot >= result.bank.len:
      result.error = "too many map sheets for the texture bank"
      break
    let name = textureName(seasonalImageName(map.tileSheets[i].image,
                                             season))
    if not result.bank.bindTexture(slot, textureDirectory & name & ".rgba"):
      result.error = "missing map sheet " & name & ".rgba"
      continue
    notifySlot(slot)
    result.mapSlots[i] = slot

proc addSprite*(view: var FarmView, slot: int,
                dstX, dstY, dstW, dstH: int,
                srcX, srcY, srcW, srcH: int,
                alpha = 255'u8, tint = 0x00FFFFFF'u32,
                flipX = false) =
  if slot < 0 or slot >= view.bank.len or view.bank[slot].width <= 0:
    return
  if dstW <= 0 or dstH <= 0 or srcW <= 0 or srcH <= 0:
    return
  view.quads.add SceneQuad(
    kind: quadSprite,
    slot: slot,
    dstX: dstX, dstY: dstY, dstW: dstW, dstH: dstH,
    srcX: srcX, srcY: srcY, srcW: srcW, srcH: srcH,
    texW: view.bank[slot].width, texH: view.bank[slot].height,
    color: tint, alpha: alpha, flipX: flipX
  )

proc addFill*(view: var FarmView, x, y, w, h: int, color: uint32) =
  if w > 0 and h > 0:
    view.quads.add SceneQuad(kind: quadFill, dstX: x, dstY: y,
                             dstW: w, dstH: h, color: color)

proc addBlend*(view: var FarmView, x, y, w, h: int, color: uint32) =
  if w > 0 and h > 0:
    view.quads.add SceneQuad(kind: quadBlend, dstX: x, dstY: y,
                             dstW: w, dstH: h, color: color)

proc cameraTarget(map: GameMap, world: FarmWorld,
                  viewportWidth, viewportHeight: int): tuple[x, y: int] =
  let mapWidth = map.width * map.tileWidth
  let mapHeight = map.height * map.tileHeight
  let centreX = int(world.state.farmer.positionX) + 32
  let centreY = int(world.state.farmer.positionY) + 32
  if mapWidth <= viewportWidth:
    result.x = (mapWidth - viewportWidth) div 2
  else:
    result.x = clamp(centreX - viewportWidth div 2, 0, mapWidth - viewportWidth)
  if mapHeight <= viewportHeight:
    result.y = (mapHeight - viewportHeight) div 2
  else:
    result.y = clamp(centreY - viewportHeight div 2, 0, mapHeight - viewportHeight)

proc drawTileLayer*(view: var FarmView, map: GameMap, layerId: string) =
  let index = map.findLayer(layerId)
  if index < 0:
    return
  let layer = map.layers[index]
  let tileW = map.tileWidth
  let tileH = map.tileHeight
  let camX = view.cameraX
  let camY = view.cameraY
  let firstX = max(0, camX div tileW - 1)
  let firstY = max(0, camY div tileH - 1)
  let lastX = min(layer.width - 1, (camX + view.viewportWidth) div tileW + 1)
  let lastY = min(layer.height - 1, (camY + view.viewportHeight) div tileH + 1)
  for y in firstY .. lastY:
    for x in firstX .. lastX:
      let tile = decodeTile(layer.tileCode(x, y))
      if not tile.present or tile.sheet < 0 or tile.sheet >= view.mapSlots.len:
        continue
      let slot = view.mapSlots[tile.sheet]
      if slot < 0:
        continue
      let sheet = map.tileSheets[tile.sheet]
      let srcX = (tile.index mod sheet.sheetWidth) * sheet.tileWidth
      let srcY = (tile.index div sheet.sheetWidth) * sheet.tileHeight
      view.addSprite(slot,
                     x * tileW - camX, y * tileH - camY, tileW, tileH,
                     srcX, srcY, sheet.tileWidth, sheet.tileHeight)

proc cropSourceRect(crop: CropState, tileX, tileY: int): tuple[x, y, w, h: int] =
  if crop.dead:
    let number = tileX * 7 + tileY * 11
    return (192 + (number mod 4) * 16, 384, 16, 32)
  let number = crop.rowInSpriteSheet
  var phase = crop.currentPhase
  if crop.phaseToShow != -1:
    phase = crop.phaseToShow
  let phaseColumn =
    if crop.fullyGrown:
      (if crop.dayOfCurrentPhase <= 0: 6 else: 7)
    else:
      phase + 1 + (if phase == 0 and number mod 2 == 0: -1 else: 0)
  let sourceX = min(240, phaseColumn * 16 + (if number mod 2 != 0: 128 else: 0))
  let sourceY = number div 2 * 32
  (sourceX, sourceY, 16, 32)

proc drawDirt(view: var FarmView, state: GameSave) =
  let camX = view.cameraX
  let camY = view.cameraY
  for dirt in state.farm.terrain:
    if dirt.state == DirtInvisible:
      continue
    let x = dirt.tileX * 64 - camX
    let y = dirt.tileY * 64 - camY
    view.addSprite(view.dirtSlot, x, y, 64, 64, 0, 0, 16, 16)
    if dirt.state == DirtWatered:
      view.addSprite(view.dirtSlot, x, y, 64, 64, 64, 0, 16, 16)

type BuildingSprite* = object
  sourceX*, sourceY*, sourceW*, sourceH*: int
  offsetX*, offsetY*: float
  sortOffset*: float

proc farmBuildingSprite*(buildingType: string): tuple[found: bool,
                                                     sprite: BuildingSprite] =
  ## The four vanilla buildings present on the standard farm. Source rects
  ## come from Data/Buildings and are packed, in this order, into
  ## Buildings_farm_atlas.rgba by tools/assetdump + the build recipe.
  case buildingType
  of "Farmhouse":
    (true, BuildingSprite(sourceX: 0, sourceY: 0, sourceW: 160,
                          sourceH: 144, offsetX: -16, offsetY: 2,
                          sortOffset: 2))
  of "Greenhouse":
    (true, BuildingSprite(sourceX: 0, sourceY: 144, sourceW: 112,
                          sourceH: 160, offsetX: 0, offsetY: 0,
                          sortOffset: 0))
  of "Shipping Bin":
    (true, BuildingSprite(sourceX: 160, sourceY: 0, sourceW: 32,
                          sourceH: 32, offsetX: 0, offsetY: 0,
                          sortOffset: 0))
  of "Pet Bowl":
    (true, BuildingSprite(sourceX: 192, sourceY: 0, sourceW: 32,
                          sourceH: 32, offsetX: 0, offsetY: 0,
                          sortOffset: 1))
  of "Fish Pond":
    # The 80x80 pond body packed at (0,304) (FishPond.draw,
    # FishPond.cs:986-1009). The building is 5x5 tiles, so the 320 px sprite
    # starts exactly on the building's top-left tile.
    (true, BuildingSprite(sourceX: 0, sourceY: 304, sourceW: 80,
                          sourceH: 80, offsetX: 0, offsetY: 0,
                          sortOffset: 0))
  else:
    (false, BuildingSprite())

const
  ObjectsGridColumns = 24   ## Maps/springobjects.rgba is 384px wide = 24 tiles.
  ObjectTilePx = 16         ## Vanilla sprite cells are 16x16 pixels.

type IconRect* = tuple[x, y, w, h: int]

proc objectSourceRect*(sheetIndex: string): Option[IconRect] =
  ## Maps/springobjects indexes items by parentSheetIndex on a 24-column grid
  ## of 16x16 cells (vanilla Item.parentSheetIndex semantics). Returns none for
  ## non-numeric or negative indices so callers fall back to colored squares
  ## instead of drawing garbage UVs.
  try:
    let index = parseInt(sheetIndex)
    if index < 0:
      return none(IconRect)
    let col = index mod ObjectsGridColumns
    let row = index div ObjectsGridColumns
    some((col * ObjectTilePx, row * ObjectTilePx, ObjectTilePx, ObjectTilePx))
  except ValueError:
    none(IconRect)

const
  ## Packed item atlas layout, shared by Maps_itemIcons (tools/pack_item_icons)
  ## and every icon consumer. The top region is the vanilla springobjects sheet
  ## verbatim, so existing object indices keep their exact UVs; the tools and
  ## weapons sheets are appended below it to avoid a second texture slot
  ## (RHI_CONTRACT §8 has no free one in every menu/world state).
  ItemAtlasObjectsY* = 0
  ItemAtlasToolsY* = 624     ## ObjectsGridColumns * ObjectTilePx rows.
  ItemAtlasWeaponsY* = 1008  ## + tools height (384).
  ItemAtlasHeight* = 1152    ## + weapons height (144).

proc itemIconSourceRect*(icon: ItemIcon,
                         sheetWidth, sheetHeight: int): Option[IconRect] =
  ## Maps a resolved ItemIcon to the packed atlas. Bounded against the live
  ## sheet: an unstaged/legacy springobjects atlas (624 rows) simply yields
  ## none for tools/weapons, and out-of-range ids never emit garbage UVs.
  let cell = itemIconCell(icon)
  if cell.col < 0 or cell.row < 0:
    return none(IconRect)
  let baseY =
    case icon.sheet
    of itemIconObjects: ItemAtlasObjectsY
    of itemIconTools: ItemAtlasToolsY
    of itemIconWeapons: ItemAtlasWeaponsY
    of itemIconNone: return none(IconRect)
  let x = cell.col * ItemIconCellPx
  let y = baseY + cell.row * ItemIconCellPx
  if x + ItemIconCellPx > sheetWidth or y + ItemIconCellPx > sheetHeight:
    return none(IconRect)
  some((x, y, ItemIconCellPx, ItemIconCellPx))

proc farmerSpriteTop*(positionY: int): int =
  ## Screen-space top of the farmer's 64x128 base frame for a raw Position.Y.
  ## Farmer.GetBoundingBox is (X+8, Y, 48, 32) (Farmer.cs:5933-5941), and
  ## FarmerRenderer draws the 16x32 frame with origin (0, 32) at 4x
  ## (Farmer.cs:6280, FarmerRenderer.cs:837-849: yOffset is 0 while walking),
  ## so the sprite spans Y-96 .. Y+32. Its feet sit exactly on the bounding
  ## box's bottom edge (Y+32), not on Position.Y.
  positionY - 96

proc farmerStandingPixelY*(positionY: int): int =
  ## Character.StandingPixel.Y, the centre of the farmer bounding box
  ## (Character.cs:346-355): (X+8, Y, 48, 32) centres at Y+16
  ## (Farmer.cs:5933-5941).
  positionY + 16

proc farmerClothingLayers*(bathing: bool): tuple[pants, shirt, hair: bool] =
  ## What FarmerRenderer draws over the base sprite. With bathing clothes on,
  ## the shirt and pants overlays are skipped (FarmerRenderer.cs:663-713) and
  ## the hat is not drawn (:5471); the hair stays.
  (pants: not bathing, shirt: not bathing, hair: true)

proc drawCropsAndPlayer*(view: var FarmView, state: GameSave,
                        includeCrops = true, includeBuildings = true,
                        includeFurniture = true,
                        npcs: openArray[NpcDrawInfo] = [],
                        machines: openArray[MachineDrawInfo] = [],
                        chests: openArray[ChestDrawInfo] = [],
                        animals: openArray[AnimalDrawInfo] = [],
                        children: openArray[ChildDrawInfo] = [],
                        pets: openArray[PetDrawInfo] = [],
                        extraObjects: openArray[MapObjectState] = [],
                        extraTrees: openArray[TreeState] = [],
                        seats: openArray[SeatOverlay] = [],
                        farmerWalkFrame = 1,
                        frontAt: proc(x, y: int): bool = nil) =
  ## Vanilla sorts dynamic entities by fractional draw depth
  ## StandingPixel.Y / 10000 + drawLayerDisambiguator (Farmer.cs:6254-6260,
  ## GameLocation.cs:4149). The integer sortY used before collapsed ties that
  ## vanilla resolves with sub-pixel offsets, so buildings, furniture, crops
  ## and the player could stack in the wrong order when their pixel rows were
  ## close. We keep the same Y basis but compare as float depth; the existing
  ## per-kind `order` stays as the final tie-breaker for identical depths.
  const DepthScale = 10000.0   ## GameLocation/Farmer layerDepth divisor.
  ## Small per-kind biases reproduce vanilla's disambiguators for objects that
  ## share a tile row: crops sit slightly above their dirt center, furniture
  ## sits slightly below its mid-line so a farmer standing on a bed draws in
  ## front of it, and buildings use their sprite sortOffset scaled to depth.
  const CropBias = 0.0032      ## ~32 px / 10000, crop sprite feet vs tile top.
  const FurnitureBias = -0.0008 ## keeps farmer-in-front-of-bed behavior.
  const BuildingBaseBias = 0.0001
  ## Wave 2 NPC draw depth. Matches sim/npc_runtime.NpcDepthBias (0.0024),
  ## between CropBias and FurnitureBias, so an NPC draws behind crops on its
  ## own row but in front of furniture, matching vanilla's character layer
  ## ordering (NPC bounding boxes participate in the same y-sort).
  const NpcDepthBias = 0.0024

  ## Terrain features sort in the same list as crops and characters, exactly
  ## like vanilla's Main.Draw feature loop (a tree canopy uses
  ## (boundingBox.Bottom + 2)/10000 - tile.X/1e6, so it hides the farmer who
  ## stands behind the trunk but not the one in front).
  type TerrainEntryKind = enum
    tekNone
    tekTreeBase
    tekTreeCanopy
    tekGrass
    tekBush
    tekForage
    tekFruitTree
    tekFruitTreeCanopy

  type Entry = object
    depth: float64
    order: int
    dirtIndex: int
    furnitureIndex: int
    buildingIndex: int
    npcIndex: int
    objectIndex: int
    machineIndex: int
    chestIndex: int
    animalIndex: int
    childIndex: int
    petIndex: int
    terrainKind: TerrainEntryKind
    terrainIndex: int
    terrainSub: int
    seatIndex: int

  var entries: seq[Entry]
  if includeBuildings:
    for i, building in state.buildings:
      let lookup = farmBuildingSprite(building.buildingType)
      if not lookup.found:
        continue
      let sprite = lookup.sprite
      # Building anchor is its bottom row minus the sprite's own sort offset,
      # matching how Data/Buildings heights interact with player Y.
      let anchorY = (float(building.tileY + building.tilesHigh) -
                     sprite.sortOffset) * 64.0
      entries.add Entry(depth: anchorY / DepthScale + BuildingBaseBias,
                        order: 0, dirtIndex: -1,
                        furnitureIndex: -1, buildingIndex: i, npcIndex: -1,
                        objectIndex: -1, machineIndex: -1)
  if includeFurniture:
    for i, furniture in state.furniture:
      # Mid-line of the bounding box, nudged down so a farmer overlapping the
      # same row still draws after the furniture (bed/table semantics).
      let midY = float(furniture.boxY + furniture.boxH div 2)
      entries.add Entry(depth: midY / DepthScale + FurnitureBias,
                        order: 0, dirtIndex: -1, furnitureIndex: i,
                        buildingIndex: -1, npcIndex: -1, objectIndex: -1,
                        machineIndex: -1)
  if includeCrops:
    for i, dirt in state.farm.terrain:
      if dirt.crop.isNone:
        continue
      # Crop sprite foot sits near the lower half of the tile; bias up so it
      # never hides behind the dirt tile itself at equal Y.
      let footY = float(dirt.tileY * 64 + 32)
      entries.add Entry(depth: footY / DepthScale + CropBias, order: 1,
                        dirtIndex: i, furnitureIndex: -1,
                        buildingIndex: -1, npcIndex: -1, objectIndex: -1,
                        machineIndex: -1)
    # Paths-layer litter. Vanilla draws a non-big-craftable object centred on
    # the tile at 4x scale with layer depth (boundingBox.Center.Y)/10000
    # (Object.cs:5599-5603); the 64x64 sprite therefore starts at the tile
    # origin exactly like crops.
    if view.bank[ObjectsSlot].width > 0:
      for i, obj in state.farm.objects:
        # Fences and gates draw from TileSheets/fences, which has no texture
        # slot yet (RHI_CONTRACT §8); drawing their item icon on the objects
        # sheet would be wrong, so they stay unrendered but simulated.
        if obj.kind == pkFence or obj.kind == pkGate:
          continue
        # Big-craftable torches live on TileSheets/craftables, not the
        # objects sheet (Torch.cs / Object.draw's bigCraftable branch).
        if obj.kind == pkTorch and obj.bigCraftable and
           (view.craftablesSlot < 0 or
            view.bank[view.craftablesSlot].width < 16):
          continue
        let footY = float(obj.tileY * 64 + 32)
        entries.add Entry(depth: footY / DepthScale, order: 1,
                          dirtIndex: -1, furnitureIndex: -1,
                          buildingIndex: -1, npcIndex: -1, objectIndex: i,
                          machineIndex: -1)
  # Non-farm location objects (the Mountain quarry). They reuse the Object
  # depth rule and are addressed after the farm list so objectIndex stays one
  # flat index; the draw branch splits on state.farm.objects.len.
  if extraObjects.len > 0 and view.bank[ObjectsSlot].width > 0:
    for i, obj in extraObjects:
      let footY = float(obj.tileY * 64 + 32)
      entries.add Entry(depth: footY / DepthScale, order: 1,
                        dirtIndex: -1, furnitureIndex: -1,
                        buildingIndex: -1, npcIndex: -1,
                        objectIndex: state.farm.objects.len + i,
                        machineIndex: -1)
  # Trees, grass, bushes and forage. The terrain atlas lives in the object-icon
  # atlas (slot 8, see terrain_art.nim), so these entries cost nothing when the
  # atlas is unstaged: addSprite skips an unbound slot.
  if view.bank[ObjectsSlot].width > 0:
    for i, tree in state.farm.trees:
      # Tree.draw sorts the trunk at boundingBox.Bottom/10000 and the canopy
      # two pixels lower in depth (Tree.cs:1648, :1692, :1701).
      entries.add Entry(depth: treeBaseDepth(tree.tileY), order: 1,
                        dirtIndex: -1, furnitureIndex: -1, buildingIndex: -1,
                        npcIndex: -1, objectIndex: -1, machineIndex: -1,
                        terrainKind: tekTreeBase, terrainIndex: i)
      if tree.growthStage >= TreeMaxStage and not tree.stump:
        entries.add Entry(depth: treeCanopyDepth(tree.tileX, tree.tileY),
                          order: 1, dirtIndex: -1, furnitureIndex: -1,
                          buildingIndex: -1, npcIndex: -1, objectIndex: -1,
                          machineIndex: -1, terrainKind: tekTreeCanopy,
                          terrainIndex: i)
    # Trees outside the Farm (the Mountain quarry), indexed after the farm list.
    for i, tree in extraTrees:
      let index = state.farm.trees.len + i
      entries.add Entry(depth: treeBaseDepth(tree.tileY), order: 1,
                        dirtIndex: -1, furnitureIndex: -1, buildingIndex: -1,
                        npcIndex: -1, objectIndex: -1, machineIndex: -1,
                        terrainKind: tekTreeBase, terrainIndex: index)
      if tree.growthStage >= TreeMaxStage and not tree.stump:
        entries.add Entry(depth: treeCanopyDepth(tree.tileX, tree.tileY),
                          order: 1, dirtIndex: -1, furnitureIndex: -1,
                          buildingIndex: -1, npcIndex: -1, objectIndex: -1,
                          machineIndex: -1, terrainKind: tekTreeCanopy,
                          terrainIndex: index)
    for i, grass in state.farm.grasses:
      let front = frontAt != nil and frontAt(grass.tileX, grass.tileY)
      let weeds = grassWeeds(grass, state.date.season, state.daysPlayed,
                             state.uniqueIdForThisGame, front)
      for sub in 0 ..< weeds.len:
        entries.add Entry(depth: weeds[sub].depth, order: 1, dirtIndex: -1,
                          furnitureIndex: -1, buildingIndex: -1, npcIndex: -1,
                          objectIndex: -1, machineIndex: -1,
                          terrainKind: tekGrass, terrainIndex: i,
                          terrainSub: sub)
    for i, bush in state.farm.bushes:
      entries.add Entry(depth: bushDepth(bush.tileX, bush.tileY), order: 1,
                        dirtIndex: -1, furnitureIndex: -1, buildingIndex: -1,
                        npcIndex: -1, objectIndex: -1, machineIndex: -1,
                        terrainKind: tekBush, terrainIndex: i)
    for i, tree in state.farm.fruitTrees:
      # FruitTree.draw sorts the trunk at boundingBox.Bottom/10000 and the
      # canopy 0.001 lower in depth (FruitTree.cs:1005, :1014, :1016).
      entries.add Entry(depth: fruitTreeDepth(tree.tileX, tree.tileY), order: 1,
                        dirtIndex: -1, furnitureIndex: -1, buildingIndex: -1,
                        npcIndex: -1, objectIndex: -1, machineIndex: -1,
                        terrainKind: tekFruitTree, terrainIndex: i)
      if tree.fruitTreeIsGrown:
        entries.add Entry(depth: fruitTreeCanopyDepth(tree.tileX, tree.tileY),
                          order: 1, dirtIndex: -1, furnitureIndex: -1,
                          buildingIndex: -1, npcIndex: -1, objectIndex: -1,
                          machineIndex: -1, terrainKind: tekFruitTreeCanopy,
                          terrainIndex: i)
    for i, f in state.farm.forage:
      entries.add Entry(depth: float(f.tileY * 64 + 32) / DepthScale,
                        order: 1, dirtIndex: -1, furnitureIndex: -1,
                        buildingIndex: -1, npcIndex: -1, objectIndex: -1,
                        machineIndex: -1, terrainKind: tekForage,
                        terrainIndex: i)
  # Wave 2 NPC draw. One entry per live character whose atlas row resolves;
  # depth is the tile-center Y plus NpcDepthBias so an NPC on the same row as
  # a crop draws behind it and ahead of furniture, matching vanilla's
  # character layer ordering. Entries are skipped entirely when npcSlot is
  # unbound (width 0) so missing art costs nothing at sort time.
  if npcs.len > 0 and view.npcSlot >= 0:
    for i, npc in npcs:
      # StandingPixel.Y (position + 32): bounding-box center, the vanilla
      # sort point for characters (Character.cs:352). A schedule-snapped NPC
      # at tile*64 keeps the same value the tile formula produced.
      let footY = npc.positionY + 32.0
      entries.add Entry(depth: footY / DepthScale + NpcDepthBias,
                        order: 2, dirtIndex: -1, furnitureIndex: -1,
                        buildingIndex: -1, npcIndex: i, objectIndex: -1,
                        machineIndex: -1)
  # Placed big craftables. Object.draw's big-craftable depth is
  # Math.Max(0, ((tileY + 1) * 64 - 24) / 10000) + tileX * 1E-05
  # (Object.cs:5500-5501), which puts the sprite foot at the tile base and
  # disambiguates same-row machines left-to-right. Missing craftables art
  # leaves the slot unbound and emits no quads.
  if machines.len > 0 and view.craftablesSlot >= 0 and
     view.bank[view.craftablesSlot].width >= 16:
    for i, machine in machines:
      let depth = float(max(0, (machine.tileY + 1) * 64 - 24)) /
                    DepthScale + float(machine.tileX) * 0.00001
      entries.add Entry(depth: depth, order: 2, dirtIndex: -1,
                        furnitureIndex: -1, buildingIndex: -1, npcIndex: -1,
                        objectIndex: -1, machineIndex: i)
  # Placed Chests: boundingBox.Center.Y depth like any Object, drawn from the
  # springobjects atlas at 4x on the tile.
  if chests.len > 0 and view.bank[ObjectsSlot].width >= 16:
    for i, chest in chests:
      let depth = float(chest.tileY * 64 + 32) / DepthScale
      entries.add Entry(depth: depth, order: 2, dirtIndex: -1,
                        furnitureIndex: -1, buildingIndex: -1, npcIndex: -1,
                        objectIndex: -1, machineIndex: -1, chestIndex: i + 1)
  # Farm animals in a Coop/Barn. FarmAnimal sorts with the character layer at
  # its standing pixel (FarmAnimal.cs:1359-1361); NpcDepthBias keeps the same
  # relation to crops and furniture as other characters.
  if animals.len > 0 and view.animalSlot >= 0:
    for i, animal in animals:
      let footY = float(animal.tileY * 64 + 64)
      entries.add Entry(depth: footY / DepthScale + NpcDepthBias,
                        order: 2, dirtIndex: -1, furnitureIndex: -1,
                        buildingIndex: -1, npcIndex: -1, objectIndex: -1,
                        machineIndex: -1, animalIndex: i + 1)
  # Children and pets are NPCs in the FarmHouse, so they sort on the same
  # character layer as villagers and farm animals (Character.cs:346-355).
  # Stage-2+ children walk around the house (Child.cs:348-356); babies sit in
  # the crib, but their Position is already saved, so one depth rule covers
  # both. Entries are 1-based like chests so an omitted field (0) means none.
  for i, child in children:
    let footY = float(child.tileY * 64 + 64)
    entries.add Entry(depth: footY / DepthScale + NpcDepthBias, order: 2,
                      dirtIndex: -1, furnitureIndex: -1, buildingIndex: -1,
                      npcIndex: -1, objectIndex: -1, machineIndex: -1,
                      childIndex: i + 1)
  for i, pet in pets:
    let footY = float(pet.tileY * 64 + 64)
    entries.add Entry(depth: footY / DepthScale + NpcDepthBias, order: 2,
                      dirtIndex: -1, furnitureIndex: -1, buildingIndex: -1,
                      npcIndex: -1, objectIndex: -1, machineIndex: -1,
                      petIndex: i + 1)
  # Occupied-seat overlay (MapSeat.Draw, MapSeat.cs:271-309). Its layer depth
  # ((tileY + sizeY) + 0.1) * 64 / 10000 sorts it against every other entity,
  # so a highback chair's back lands over the sitting farmer instead of being
  # painted afterwards. One-based index: an omitted field means no seat.
  for i, seat in seats:
    if not seat.draw:
      continue
    entries.add Entry(depth: seat.layerDepth, order: 2,
                      dirtIndex: -1, furnitureIndex: -1, buildingIndex: -1,
                      npcIndex: -1, objectIndex: -1, machineIndex: -1,
                      seatIndex: i + 1)
  # Player sort point is StandingPixel.Y, the bounding-box centre
  # (Character.cs:346-355). No extra bias beyond the default 0 disambiguator.
  let playerY = float(farmerStandingPixelY(int(state.farmer.positionY)))
  entries.add Entry(depth: playerY / DepthScale, order: 3,
                    dirtIndex: -1, furnitureIndex: -1,
                    buildingIndex: -1, npcIndex: -1, objectIndex: -1,
                    machineIndex: -1)
  entries.sort(proc (a, b: Entry): int =
    # Float compare first; NaN cannot appear here because every term is finite.
    if a.depth < b.depth:
      return -1
    if a.depth > b.depth:
      return 1
    cmp(a.order, b.order))

  let camX = view.cameraX
  let camY = view.cameraY
  for entry in entries:
    if entry.terrainKind != tekNone:
      let slot = ObjectsSlot
      let texW = view.bank[slot].width
      let texH = view.bank[slot].height
      case entry.terrainKind
      of tekTreeBase:
        let tree =
          if entry.terrainIndex < state.farm.trees.len:
            state.farm.trees[entry.terrainIndex]
          else: extraTrees[entry.terrainIndex - state.farm.trees.len]
        if tree.growthStage >= TreeMaxStage:
          let src = treeStumpSource(tree, state.date.season, texW, texH)
          if src.w > 0:
            let dst = treeStumpDest(tree.tileX, tree.tileY)
            view.addSprite(slot, dst.x - camX, dst.y - camY, dst.w, dst.h,
                           src.x, src.y, src.w, src.h)
        else:
          let src = treeGrowthSource(tree, state.date.season, texH)
          if src.w > 0:
            let dst = treeGrowthDest(tree.tileX, tree.tileY, tree.growthStage)
            view.addSprite(slot, dst.x - camX, dst.y - camY, dst.w, dst.h,
                           src.x, src.y, src.w, src.h)
      of tekTreeCanopy:
        let tree =
          if entry.terrainIndex < state.farm.trees.len:
            state.farm.trees[entry.terrainIndex]
          else: extraTrees[entry.terrainIndex - state.farm.trees.len]
        let src = treeCanopySource(tree, state.date.season, texW, texH)
        if src.w > 0:
          let dst = treeCanopyDest(tree.tileX, tree.tileY)
          view.addSprite(slot, dst.x - camX, dst.y - camY, dst.w, dst.h,
                         src.x, src.y, src.w, src.h)
      of tekGrass:
        let grass = state.farm.grasses[entry.terrainIndex]
        let front = frontAt != nil and frontAt(grass.tileX, grass.tileY)
        let weeds = grassWeeds(grass, state.date.season, state.daysPlayed,
                               state.uniqueIdForThisGame, front)
        if entry.terrainSub >= 0 and entry.terrainSub < weeds.len:
          let weed = weeds[entry.terrainSub]
          view.addSprite(slot, weed.dstX - camX, weed.dstY - camY,
                         weed.dstW, weed.dstH, weed.src.x, weed.src.y,
                         weed.src.w, weed.src.h, flipX = weed.flip)
      of tekBush:
        let bush = state.farm.bushes[entry.terrainIndex]
        let age = max(0, state.daysPlayed - bush.datePlanted)
        let src = bushSource(bush, state.date.season, age, texW, texH)
        if src.w > 0:
          let dst = bushDest(bush, bush.tileX, bush.tileY)
          view.addSprite(slot, dst.x - camX, dst.y - camY, dst.w, dst.h,
                         src.x, src.y, src.w, src.h)
      of tekFruitTree:
        let tree = state.farm.fruitTrees[entry.terrainIndex]
        if tree.growthStage < FruitTreeMaxStage:
          let src = fruitTreeGrowthSource(tree, texH)
          if src.w > 0:
            let dst = fruitTreeGrowthDest(tree)
            view.addSprite(slot, dst.x - camX, dst.y - camY, dst.w, dst.h,
                           src.x, src.y, src.w, src.h)
        else:
          let shadow = fruitTreeShadowSource(tree, state.date.season, texH)
          if shadow.w > 0:
            let dst = fruitTreeShadowDest(tree)
            view.addSprite(slot, dst.x - camX, dst.y - camY, dst.w, dst.h,
                           shadow.x, shadow.y, shadow.w, shadow.h)
          let src = fruitTreeTrunkSource(tree, state.date.season, texH)
          if src.w > 0:
            let dst = fruitTreeTrunkDest(tree)
            view.addSprite(slot, dst.x - camX, dst.y - camY, dst.w, dst.h,
                           src.x, src.y, src.w, src.h)
      of tekFruitTreeCanopy:
        let tree = state.farm.fruitTrees[entry.terrainIndex]
        let stump = fruitTreeStumpSource(tree, texH)
        if stump.w > 0:
          let dst = fruitTreeStumpDest(tree)
          view.addSprite(slot, dst.x - camX, dst.y - camY, dst.w, dst.h,
                         stump.x, stump.y, stump.w, stump.h)
        for i in 0 ..< fruitTreeFruitCount(tree):
          let item = fruitTreeFruitItem(tree, i)
          if item.len == 0:
            continue
          let source = objectSourceRect(item)
          if source.isNone:
            continue
          let s = source.get
          let pos = fruitTreeFruitPos(tree, i)
          view.addSprite(slot, pos.x - camX, pos.y - camY, 64, 64,
                         s.x, s.y, s.w, s.h)
      of tekForage:
        let f = state.farm.forage[entry.terrainIndex]
        let source = objectSourceRect(f.itemId)
        if source.isSome:
          let s = source.get
          view.addSprite(slot, f.tileX * 64 - camX, f.tileY * 64 - camY,
                         64, 64, s.x, s.y, s.w, s.h)
      of tekNone:
        discard
      continue
    if entry.buildingIndex >= 0:
      let building = state.buildings[entry.buildingIndex]
      let lookup = farmBuildingSprite(building.buildingType)
      if not lookup.found:
        continue
      let sprite = lookup.sprite
      let drawW = sprite.sourceW * 4
      let drawH = sprite.sourceH * 4
      let drawX = building.tileX * 64 + int(sprite.offsetX * 4.0)
      let drawY = building.tileY * 64 + building.tilesHigh * 64 +
        int(sprite.offsetY * 4.0) - drawH
      view.addSprite(view.buildingSlot, drawX - camX, drawY - camY,
                     drawW, drawH, sprite.sourceX, sprite.sourceY,
                     sprite.sourceW, sprite.sourceH)
      # Fish pond netting overlay (FishPond.cs:1062-1064): styles 0..2 draw the
      # 80x48 cell at (80, style * 48) 4x, 128 px above the pond's bottom.
      if building.buildingType == "Fish Pond" and
         building.pondNettingStyle < 3:
        view.addSprite(view.buildingSlot, drawX - camX,
                       drawY + drawH - 128 - camY,
                       uiSpan(0, 320), uiSpan(0, 192),
                       80, 304 + building.pondNettingStyle * 48, 80, 48)
      continue
    if entry.furnitureIndex >= 0:
      let furniture = state.furniture[entry.furnitureIndex]
      let drawW = furniture.sourceW * 4
      let drawH = furniture.sourceH * 4
      let drawX = furniture.boxX
      let drawY = furniture.boxY - (drawH - furniture.boxH)
      view.addSprite(view.furnitureSlot, drawX - camX, drawY - camY,
                     drawW, drawH, furniture.sourceX, furniture.sourceY,
                     furniture.sourceW, furniture.sourceH,
                     flipX = furniture.flipped)
      continue
    if entry.npcIndex >= 0:
      # Wave 2 NPC sprite. Atlas layout mirrors the farmer base sheet: four
      # directions on one row (up/right/down/left at x=0/16/32/48), source
      # cell 16x32 drawn at 64x128, flip for left-facing so a single column
      # serves both side directions like vanilla Characters/*.png sheets.
      let npc = npcs[entry.npcIndex]
      let baseX =
        case npc.facing
        of 0: 0
        of 1: 16
        of 2: 32
        else: 48
      let flip = npc.facing == 3
      # srcX is the sheet column (0 or 64) and srcY its top row; the direction
      # cell sits at srcX + baseX. Explicit origins come from the repacked
      # two-column atlas; legacy fixtures keep x=0 and a cumulative Y.
      let srcX = npc.srcX + baseX
      let srcY = npc.srcY
      # One 256-wide sheet: atlasX/atlasY already point at the right column.
      view.addSprite(view.npcSlot,
                     int(npc.positionX) - camX,
                     int(npc.positionY) - 128 - camY,
                     64, 128, srcX, srcY, 16, 32, flipX = flip)
      continue
    if entry.machineIndex >= 0:
      let machine = machines[entry.machineIndex]
      let texW = view.bank[view.craftablesSlot].width
      let texH = view.bank[view.craftablesSlot].height
      # machine_ui owns the big-craftable cell rule; scene only supplies the
      # sheet width and draws the returned 16x32 cell at 4x.
      let frame = MachineFrame(spriteIndex: machine.spriteIndex,
                               offset: machine.offset)
      let (srcX, srcY) = machineSourceRect(frame, texW)
      if srcX + BigCraftableCellWidth <= texW and
         srcY + BigCraftableCellHeight <= texH:
        view.addSprite(view.craftablesSlot,
                       machine.tileX * 64 - camX,
                       machine.tileY * 64 - 64 - camY,
                       64, 128, srcX, srcY, BigCraftableCellWidth,
                       BigCraftableCellHeight, flipX = machine.flipX)
      continue
    if entry.chestIndex > 0:
      let chest = chests[entry.chestIndex - 1]
      let source = objectSourceRect(
        if chest.itemId.len > 0: chest.itemId else: "130")
      if source.isSome:
        let s = source.get
        view.addSprite(ObjectsSlot, chest.tileX * 64 - camX,
                       chest.tileY * 64 - camY, 64, 64,
                       s.x, s.y, s.w, s.h)
      continue
    if entry.animalIndex > 0:
      let animal = animals[entry.animalIndex - 1]
      # 4x vanilla scale with the sprite's feet on the tile base
      # (FarmAnimal.cs:1359-1361).
      let drawW = animal.srcW * 4
      let drawH = animal.srcH * 4
      view.addSprite(view.animalSlot,
                     animal.tileX * 64 - camX,
                     animal.tileY * 64 + 64 - drawH - camY,
                     drawW, drawH,
                     animal.srcX, animal.srcY, animal.srcW, animal.srcH,
                     flipX = animal.flipX)
      continue
    if entry.childIndex > 0:
      let child = children[entry.childIndex - 1]
      # Fallback silhouette: head above a small body, feet on the tile base.
      # The real 22x16 baby / 16x32 toddler cells (Child.cs:107-131) replace
      # these two fills once a Kids atlas owns a texture slot.
      let body = if child.color != 0: child.color else: 0xFFE8B98A'u32
      let head = 0xFFF3D2B0'u32
      view.addFill(child.tileX * 64 + 18 - camX,
                   child.tileY * 64 + 30 - camY, 28, 34, body)
      view.addFill(child.tileX * 64 + 24 - camX,
                   child.tileY * 64 + 14 - camY, 16, 16, head)
      continue
    if entry.petIndex > 0:
      let pet = pets[entry.petIndex - 1]
      let body = if pet.color != 0: pet.color else: 0xFFB08040'u32
      let headX = if pet.flipX: pet.tileX * 64 + 8 else: pet.tileX * 64 + 34
      view.addFill(pet.tileX * 64 + 14 - camX,
                   pet.tileY * 64 + 38 - camY, 36, 22, body)
      view.addFill(headX - camX, pet.tileY * 64 + 24 - camY, 18, 18,
                   0xFFD8A868'u32)
      continue
    if entry.seatIndex > 0:
      let seat = seats[entry.seatIndex - 1]
      view.addSprite(seat.slot, seat.worldX - camX, seat.worldY - camY,
                     seat.srcW * SeatOverlayScale,
                     seat.srcH * SeatOverlayScale,
                     seat.srcX, seat.srcY, seat.srcW, seat.srcH)
      continue
    if entry.objectIndex >= 0:
      let obj =
        if entry.objectIndex < state.farm.objects.len:
          state.farm.objects[entry.objectIndex]
        else:
          extraObjects[entry.objectIndex - state.farm.objects.len]
      if obj.kind == pkTorch and obj.bigCraftable:
        # Same 16x32 big-craftable cell the machine path uses, drawn at 4x
        # with the sprite foot at the tile base (Object.cs:5500-5501).
        let texW = view.bank[view.craftablesSlot].width
        let texH = view.bank[view.craftablesSlot].height
        let torchSprite =
          try: parseInt(obj.spriteIndex)
          except ValueError: 0
        let frame = MachineFrame(spriteIndex: torchSprite, offset: 0)
        let (srcX, srcY) = machineSourceRect(frame, texW)
        if srcX + BigCraftableCellWidth <= texW and
           srcY + BigCraftableCellHeight <= texH:
          view.addSprite(view.craftablesSlot, obj.tileX * 64 - camX,
                         obj.tileY * 64 - 64 - camY, 64, 128, srcX, srcY,
                         BigCraftableCellWidth, BigCraftableCellHeight)
        continue
      let source = objectSourceRect(obj.spriteIndex)
      if source.isNone:
        continue
      let s = source.get
      view.addSprite(ObjectsSlot, obj.tileX * 64 - camX,
                     obj.tileY * 64 - camY, 64, 64,
                     s.x, s.y, s.w, s.h, flipX = obj.flipped)
      continue
    if entry.dirtIndex < 0:
      let direction = state.farmer.facing
      let playerX = int(state.farmer.positionX) - camX
      let playerY = farmerSpriteTop(int(state.farmer.positionY)) - camY
      let baseX =
        case direction
        of 0: BaseUpX
        of 2: BaseDownX
        else: BaseSideX
      let flip = direction == 3
      # The walk cycle is three atlas frames: step A, neutral/idle, step B.
      # Vanilla interleaves them as [A, N, B, N] (FarmerSprite.cs:1183-1211);
      # the caller advances the four-phase cycle.
      let walkFrame =
        if farmerWalkFrame >= 0 and farmerWalkFrame < WalkFrameCount:
          farmerWalkFrame
        else: 1
      # featureYOffsetPerFrame for the same frames (FarmerRenderer.cs:68-83):
      # down [1,0,2] -> 2,1,2; side [7,6,8] -> 2,1,2; up [13,12,14] -> 1,0,1.
      let featureY =
        case direction
        of 0: [1, 0, 1][walkFrame]
        else: [2, 1, 2][walkFrame]
      view.addSprite(view.playerSlot, playerX, playerY, 64, 128,
                     baseX, walkFrame * 32, 16, 32, flipX = flip)
      let layers = farmerClothingLayers(view.bathingClothes)
      if view.hasPants and layers.pants:
        view.addSprite(view.playerSlot, playerX, playerY, 64, 128,
                       baseX, PantsY + walkFrame * 32, 16, 32, flipX = flip)
      if view.hasShirt and layers.shirt:
        let shirtX =
          case direction
          of 0: 24
          of 1: 8
          of 3: 16
          else: 0
        view.addSprite(view.playerSlot, playerX + 16,
                       playerY + 56 + featureY * 4, 32, 32,
                       shirtX, ShirtY, 8, 8)
      # Hat (FarmerRenderer.cs:785-806): 20x20 cell at 4x, one cell per facing
      # (up 64, side 84, down 104 in the appearance atlas), never while
      # bathing. Position is the vanilla origin (-8, -12 + featureY*4) without
      # the hairstyle offset.
      if view.hasHat and not view.bathingClothes:
        let hatX =
          case direction
          of 0: appearance.HatUpX
          of 2: appearance.HatDownX
          else: appearance.HatSideX
        view.addSprite(view.playerSlot, playerX - 8,
                       playerY - 12 + featureY * 4, 80, 80,
                       hatX, appearance.HatY, appearance.HatCell,
                       appearance.HatCell, flipX = direction == 3)
      # Accessory (FarmerRenderer.cs:630, :703, :733, :779): 16x16 cell at 4x
      # at (0, 4 + featureY * 4), one row lower for the front/side views.
      if view.hasAccessory and not view.bathingClothes:
        let accX =
          case direction
          of 0: appearance.AccessoryUpX
          of 2: appearance.AccessoryDownX
          else: appearance.AccessorySideX
        view.addSprite(view.playerSlot, playerX,
                       playerY + 4 + featureY * 4, 64, 64,
                       accX, appearance.AccessoryY, appearance.AccessoryCell,
                       appearance.AccessoryCell, flipX = direction == 3)
      if view.hasHair and layers.hair:
        let genderOffset =
          if state.farmer.female and state.farmer.hairIndex < 16: 4
          elif not state.farmer.female and state.farmer.hairIndex >= 16: -4
          else: 0
        view.addSprite(view.playerSlot, playerX,
                       playerY + featureY * 4 + genderOffset, 64, 128,
                       baseX, HairY, 16, 32, flipX = flip)
      continue
    let dirt = state.farm.terrain[entry.dirtIndex]
    if dirt.crop.isNone:
      continue
    let crop = dirt.crop.get
    let source = cropSourceRect(crop, dirt.tileX, dirt.tileY)
    view.addSprite(view.cropSlot,
                   dirt.tileX * 64 - camX, dirt.tileY * 64 - 64 - camY,
                   64, 128, source.x, source.y, source.w, source.h,
                   flipX = crop.flip)

proc hotbarBackdropRect*(viewportWidth, viewportHeight: int,
                         atTop = false): tuple[x, y, w, h: int] =
  ## Toolbar.cs:197-205. The box is 800x96 at (W/2 - 400, y-104). At the bottom
  ## y is the viewport height; at the top it is the fixed 8 derived from
  ## Toolbar.cs:180-188 (see ui/hud.nim). The centre and the edge are exact
  ## anchors; the box and its offsets are 720p and go through uiPx once.
  (viewportWidth div 2 + uiPx(HotbarBackdropXOffset),
   if atTop: uiPx(ToolbarTopBackdropY)
   else: viewportHeight - uiPx(HotbarBackdropYOffset),
   uiPx(HotbarBackdropW), uiPx(HotbarBackdropH))

proc hotbarCellRect*(viewportWidth, viewportHeight, index: int,
                     atTop = false): tuple[x, y, w, h: int] =
  ## Toolbar.cs:31-36 / :142: cell i at (W/2 - 384 + 64*i, y-88), 64x64, no
  ## gap. One uiPx for the whole left offset keeps the 64 px pitch exact.
  (viewportWidth div 2 + uiPx(HotbarCellXOffset + index * HotbarSlotSize),
   if atTop: uiPx(ToolbarTopCellY)
   else: viewportHeight - uiPx(HotbarCellYOffset),
   uiPx(HotbarSlotSize), uiPx(HotbarSlotSize))

proc drawHotbar*(view: var FarmView, state: GameSave, viewportWidth,
                viewportHeight: int, pinnedToolbar = false) =
  if state.farmer.inventory.slots.len <= 0:
    return
  let selectedIndex = state.farmer.currentToolIndex
  # Toolbar.cs:159-197: the bar follows the farmer, flipping to the top while
  # the player is in the lower half of the viewport (unless "Pin Toolbar" is
  # on), and a pinned bar fades near the bottom edge. The farmer's screen Y is
  # its world Y minus the camera, exactly as the scene pass draws it.
  let playerScreenY = int(state.farmer.positionY) - view.cameraY
  let atTop = toolbarAtTop(playerScreenY, viewportHeight, pinnedToolbar)
  let transparency = toolbarTransparency(playerScreenY, viewportHeight,
                                        pinnedToolbar)
  let backdrop = hotbarBackdropRect(viewportWidth, viewportHeight, atTop)
  view.addBlend(backdrop.x, backdrop.y, backdrop.w, backdrop.h,
                scaleAlpha(0xA0101010'u32, transparency))
  # Lane A: real item icons from Maps/springobjects.rgba when the slot is bound
  # and the index resolves; otherwise keep the old colored-square placeholder so
  # scenes without the atlas still show something.
  let objectsBound = view.bank[ObjectsSlot].width > 0
  let cellArtBound = view.bank[CursorsSlot].width > 0
  let cellAlpha = uint8(255 * transparency div 100)
  for i in 0 ..< HotbarSlotCount:
    let cell = hotbarCellRect(viewportWidth, viewportHeight, i, atTop)
    let selected = i == selectedIndex
    if cellArtBound:
      # MenuTiles cell art packed into the UI atlas: normal or selected.
      let srcX = if selected: HotbarCellSelectedSrcX else: HotbarCellSrcX
      view.addSprite(CursorsSlot, cell.x, cell.y, cell.w, cell.h,
                     srcX, HotbarCellSrcY, HotbarCellSrcSize,
                     HotbarCellSrcSize, alpha = cellAlpha)
    else:
      view.addBlend(cell.x, cell.y, cell.w, cell.h,
                    scaleAlpha(if selected: 0xC0E8C870'u32
                               else: 0x80202020'u32, transparency))
    if i >= state.farmer.inventory.slots.len or
       state.farmer.inventory.slots[i].isNone:
      continue
    let item = state.farmer.inventory.slots[i].get
    var iconDrawn = false
    if objectsBound:
      let src = itemIconSourceRect(resolveItemIcon(item),
                                   view.bank[ObjectsSlot].width,
                                   view.bank[ObjectsSlot].height)
      if src.isSome:
        let s = src.get
        # Center the scaled icon inside the 64 px cell; vanilla lets oversized
        # tool sprites overflow the slot.
        let dstW = s.w * uiZoom(HotbarIconScale)
        let dstH = s.h * uiZoom(HotbarIconScale)
        let dstX = cell.x + (cell.w - dstW) div 2
        let dstY = cell.y + (cell.h - dstH) div 2
        view.addSprite(ObjectsSlot, dstX, dstY, dstW, dstH,
                       s.x, s.y, s.w, s.h, alpha = cellAlpha)
        iconDrawn = true
    if not iconDrawn:
      let colour =
        if item.itemType == "Hoe": 0xFFB08040'u32
        elif item.itemType == "WateringCan": 0xFF4080C0'u32
        else: 0xFF60B060'u32
      view.addBlend(cell.x + uiPx(HotbarPlaceholderInset),
                    cell.y + uiPx(HotbarPlaceholderInset),
                    cell.w - 2 * uiPx(HotbarPlaceholderInset),
                    cell.h - 2 * uiPx(HotbarPlaceholderInset),
                    scaleAlpha(colour, transparency))

proc drawLayerGroup(view: var FarmView, map: GameMap, group: string) =
  ## xTile layers are drawn by their effective Draw group. This covers
  ## Back2/Back3, Buildings2 and AlwaysFront2/3 on the town maps without
  ## hard-coding one layer-id list per location.
  for layer in map.layers:
    if layer.drawGroup == group:
      view.drawTileLayer(map, layer.id)

proc drawDecorations(view: var FarmView, map: GameMap, state: GameSave) =
  ## Applied wallpaper/flooring over the Back layer, matching
  ## DecoratableLocation.UpdateWallpaper/UpdateFloor (DecoratableLocation.cs:
  ## 362-455): the pattern id indexes Maps/walls_and_floors with 16x16 cells,
  ## walls use three vertical rows (z) and floors start at tile 336.
  if view.wallSlot < 0:
    return
  let texWidth = view.bank[view.wallSlot].width
  if texWidth <= 0:
    return
  let sheetTiles = max(1, texWidth div 16)
  let camX = view.cameraX
  let camY = view.cameraY
  proc patternValue(text: string): int =
    try: parseInt(text)
    except ValueError: -1
  for y in 0 ..< map.height:
    for x in 0 ..< map.width:
      let wallId = map.effectiveTileProperty("Back", x, y, "WallID")
      if wallId.len > 0 and state.appliedWallpaper.hasKey(wallId):
        let value = patternValue(state.appliedWallpaper[wallId])
        if value < 0:
          continue
        # z is the row within the wall strip (y - wallpaper top, clamped 0..2).
        var z = 0
        var yy = y - 1
        while yy >= 0 and z < 2 and
              map.effectiveTileProperty("Back", x, yy, "WallID") == wallId:
          inc z
          dec yy
        let index = value div sheetTiles * sheetTiles * 3 +
                    value mod sheetTiles + z * sheetTiles
        view.addSprite(view.wallSlot, x * 64 - camX, y * 64 - camY,
                       64, 64, (index mod sheetTiles) * 16,
                       (index div sheetTiles) * 16, 16, 16)
      else:
        let floorId = map.effectiveTileProperty("Back", x, y, "FloorID")
        if floorId.len > 0 and state.appliedFloor.hasKey(floorId):
          let value = patternValue(state.appliedFloor[floorId])
          if value < 0:
            continue
          let index = value * 2 + value div (sheetTiles div 2) * sheetTiles + 336
          view.addSprite(view.wallSlot, x * 64 - camX, y * 64 - camY,
                         64, 64, (index mod sheetTiles) * 16,
                         (index div sheetTiles) * 16, 16, 16)

proc buildFarmScene*(view: var FarmView, world: FarmWorld,
                     viewportWidth = 1280, viewportHeight = 720,
                     showFarmFeatures = true, showBuildings = true,
                     showFurniture = true,
                     npcs: openArray[NpcDrawInfo] = [],
                     machines: openArray[MachineDrawInfo] = [],
                     chests: openArray[ChestDrawInfo] = [],
                     animals: openArray[AnimalDrawInfo] = [],
                     children: openArray[ChildDrawInfo] = [],
                     pets: openArray[PetDrawInfo] = [],
                     extraObjects: openArray[MapObjectState] = [],
                     extraTrees: openArray[TreeState] = [],
                     seats: openArray[SeatOverlay] = [],
                     farmerWalkFrame = 1,
                     showHud = true) =
  view.quads.setLen(0)
  view.viewportWidth = viewportWidth
  view.viewportHeight = viewportHeight
  # Farmer.bathingClothes (Farmer.cs:717) comes from the live world, not the
  # save appearance atlas.
  view.bathingClothes = world.bathingClothes
  let camera = cameraTarget(world.map, world, viewportWidth, viewportHeight)
  view.cameraX = camera.x
  view.cameraY = camera.y

  view.drawLayerGroup(world.map, "Back")
  view.drawDecorations(world.map, world.state)
  view.drawLayerGroup(world.map, "Buildings")
  if showFarmFeatures:
    view.drawDirt(world.state)
  # Grass.setUpRandom nudges blades down by 7 px when the tile has a Front
  # layer tile (Grass.cs:340, :525), so the sorter needs the live map.
  proc frontAt(x, y: int): bool =
    world.map.tileAt("Front", x, y).present
  view.drawCropsAndPlayer(world.state, showFarmFeatures,
                          showBuildings, showFurniture, npcs, machines,
                          chests, animals, children, pets, extraObjects,
                          extraTrees, seats, farmerWalkFrame, frontAt)
  view.drawLayerGroup(world.map, "Front")
  view.drawLayerGroup(world.map, "AlwaysFront")
  if showHud:
    view.drawHotbar(world.state, viewportWidth, viewportHeight)
