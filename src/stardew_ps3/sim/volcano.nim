## Pure Volcano Dungeon and Caldera rules.
##
## Reference decompilation (read-only), every branch cites the real line:
##   StardewValley.Locations/VolcanoDungeon.cs
##   StardewValley.Locations/Caldera.cs
##   StardewValley.Locations/DwarfGate.cs
##
## Presentation-free: imports only simulation modules and the stdlib, so host
## tests exercise the whole core without RSX/audio.
##
## Scope and honesty about the missing input
## -----------------------------------------
## Vanilla builds Volcano floors from a 64x64 *layout texture*
## (`VolcanoLayouts/Layouts`): each pixel is a colour code (wall, floor, start,
## end, set piece, switch, lava). That PNG is not staged by assetdump, so this
## module does not invent a layout. Instead it takes a decoded
## `VolcanoLayout` from the caller (the host will decode the PNG once it is
## staged) and runs the vanilla algorithms on it: set-piece detection, layout
## choice, dirt patches, lava blobs, level chances, entity placement, dwarf
## gates and shop/Caldera interactions. A synthetic layout in the tests
## exercises the same code the real one will.

import std/[math, options, sets, strutils, tables]
import ./[combat, mines, monster, monster_data, progression, rng]
import ../content/volcano_data
export volcano_data

# ---------------------------------------------------------------------------
# Layout pixels
# ---------------------------------------------------------------------------

type
  VolcanoPixelKind* = enum
    ## The colours GenerateLevel compares against with Color equality.
    vpWall      ## Color.Black: solid rock / outside the room
    vpFloor     ## Color.White: walkable floor
    vpStart     ## Color(0,255,0): entrance marker
    vpEnd       ## Color(255,0,0): exit marker
    vpSetPiece  ## Color(255,255,0): set-piece stamp
    vpSwitch    ## Color(128,128,128): possible dwarf switch
    vpLava      ## Color.Blue: lava pool source
    vpMonster   ## Color(0,255,255): monster spawn point
    vpSpiker    ## Color(0,128,255): spiker spawn point
    vpOther     ## any other colour (chartreuse wall marker, ...)

  VolcanoRect* = object
    x*, y*, w*, h*: int

  VolcanoLayout* = object
    ## Decoded layout texture. `pixels` is row-major, width * height.
    width*: int
    height*: int
    pixels*: seq[VolcanoPixelKind]
    startPosition*, endPosition*: Option[VolcanoPoint]
    setPieceAreas*: seq[VolcanoRect]
    switchPositions*: seq[VolcanoPoint]
    monsterSpawnPoints*: seq[VolcanoPoint]
    spikerSpawnPoints*: seq[VolcanoPoint]

proc pixelKindAt*(layout: VolcanoLayout, x, y: int): VolcanoPixelKind =
  ## GetPixel (:2625-2632): out of bounds reads as Color.Black (wall).
  if x < 0 or y < 0 or x >= layout.width or y >= layout.height:
    return vpWall
  layout.pixels[y * layout.width + x]

proc classifyColor*(r, g, b: int): VolcanoPixelKind =
  ## The exact Color values GenerateLevel matches.
  if (r, g, b) == (0, 0, 0): vpWall
  elif (r, g, b) == (255, 255, 255): vpFloor
  elif (r, g, b) == (0, 255, 0): vpStart
  elif (r, g, b) == (255, 0, 0): vpEnd
  elif (r, g, b) == (255, 255, 0): vpSetPiece
  elif (r, g, b) == (128, 128, 128): vpSwitch
  elif (r, g, b) == (0, 0, 255): vpLava
  elif (r, g, b) == (0, 255, 255): vpMonster
  elif (r, g, b) == (0, 128, 255): vpSpiker
  else: vpOther

type Rgb* = tuple[r, g, b: int]

proc decodeLayout*(width, height: int, colors: openArray[Rgb]): VolcanoLayout =
  ## Port of GenerateLevel's ApplyToColor passes (:690-780) for everything
  ## that is pure data: start/end markers, yellow set-piece squares and the
  ## switch/spawn markers. Tile drawing and wall heights are presentation.
  doAssert width > 0 and height > 0
  doAssert colors.len == width * height
  result.width = width
  result.height = height
  result.pixels = newSeq[VolcanoPixelKind](colors.len)
  for i, color in colors:
    result.pixels[i] = classifyColor(color.r, color.g, color.b)

  # ApplyToColor loops x outer, y inner (VolcanoDungeon.cs:1981-1993), so the
  # first marker in that order wins for start/end.
  for y in 0 ..< height:
    for x in 0 ..< width:
      let kind = result.pixelKindAt(x, y)
      case kind
      of vpStart:
        if result.startPosition.isNone:
          result.startPosition = some((x: x, y: y))
      of vpEnd:
        if result.endPosition.isNone:
          result.endPosition = some((x: x, y: y))
      of vpSwitch:
        result.switchPositions.add (x: x, y: y)
      of vpMonster:
        result.monsterSpawnPoints.add (x: x, y: y)
      of vpSpiker:
        result.spikerSpawnPoints.add (x: x, y: y)
      else:
        discard

  # Yellow set pieces (:740-760): from the top-left corner, grow l while both
  # the row and the column stay yellow, record an l*l rectangle, then paint
  # the whole square white so later passes see plain floor.
  for x in 0 ..< width:
    for y in 0 ..< height:
      if result.pixelKindAt(x, y) != vpSetPiece:
        continue
      var l = 0
      while l < 32 and result.pixelKindAt(x + l, y) == vpSetPiece and
            result.pixelKindAt(x, y + l) == vpSetPiece:
        inc l
      result.setPieceAreas.add VolcanoRect(x: x, y: y, w: l, h: l)
      for m in 0 ..< l:
        for n in 0 ..< l:
          result.pixels[(y + n) * width + (x + m)] = vpFloor

proc contains*(area: VolcanoRect, x, y: int): bool =
  x >= area.x and y >= area.y and x < area.x + area.w and y < area.y + area.h

# ---------------------------------------------------------------------------
# Level identity and layout choice
# ---------------------------------------------------------------------------

proc isGeneratedLevel*(name: string, level: var int): bool =
  ## VolcanoDungeon.IsGeneratedLevel (:2753-2761): prefix check is
  ## case-insensitive, the suffix must parse as an int.
  level = 0
  if not name.toLowerAscii.startsWith(VolcanoLevelPrefix.toLowerAscii):
    return false
  let rest = name.substr(VolcanoLevelPrefix.len)
  try:
    level = parseInt(rest)
    true
  except ValueError:
    false

proc isGeneratedLevel*(name: string): bool =
  var level: int
  isGeneratedLevel(name, level)

proc generationSeed*(daysPlayed: uint32, uniqueIdForThisGame: uint64,
                     level: int): int32 =
  ## GenerateContents (:294-297):
  ##   Utility.CreateRandomSeed(DaysPlayed * (level + 1), level * 5152,
  ##                            uniqueIDForThisGame / 2)
  ## The first product is a uint in C#; computing it in uint64 avoids the
  ## host's overflow trap while keeping the same value for real saves.
  createRandomSeed(float64(uint64(daysPlayed) * uint64(level + 1)),
                   float64(level * 5152),
                   float64(uniqueIdForThisGame div 2))

proc rollLayout*(level: int, seed: int32,
                 averageLuckLevel, averageDailyLuck: float64,
                 activeLayouts: openArray[int] = [],
                 previousLayout = -1,
                 shortcutUnlocked = false): int =
  ## GenerateContents layout switch (:298-375). `activeLayouts` are the
  ## layout indices of the currently loaded VolcanoDungeon levels.
  case level
  of 0: return 0
  of VolcanoWellLevel: return 31
  of VolcanoCalderaLevel: return 30
  else: discard

  var candidates: seq[int]
  for i in 1 ..< VolcanoMaxRoomLayouts:
    candidates.add i
  var random = initCompatRandom(seed)
  let luckFactor = 1.0 + averageLuckLevel * 0.035 + averageDailyLuck / 2.0
  if level > 1 and random.nextDouble() < 0.5 * luckFactor:
    var hasHighLayout = false
    for layout in activeLayouts:
      if layout >= VolcanoMushroomLayoutFirst:
        hasHighLayout = true
        break
    if not hasHighLayout:
      for k in VolcanoMushroomLayoutFirst .. VolcanoMonsterLayoutLast:
        candidates.add k
  if level > 0 and shortcutUnlocked and random.nextDouble() < 0.75:
    for l in VolcanoShortcutLayoutFirst .. VolcanoShortcutLayoutLast:
      candidates.add l
  if previousLayout >= 0:
    # List.Remove removes the first match only.
    for i, value in candidates:
      if value == previousLayout:
        candidates.delete i
        break
  random.choose(candidates)

proc layoutFlipX*(seed: int32, layoutIndex: int): bool =
  ## GenerateLevel (:637-666): the generation random burns one draw, then
  ## flip_x = Next(2) == 1, forced false for the special layouts 0 and 31.
  var random = initCompatRandom(seed)
  discard random.nextInt()
  result = random.nextInt(2) == 1
  if layoutIndex == 0 or layoutIndex == 31:
    result = false

# ---------------------------------------------------------------------------
# Lava: blob masks, cooling and watering-can refill
# ---------------------------------------------------------------------------

proc lavaNeighborMask*(layout: VolcanoLayout, x, y: int,
                       isLavaPool = true): int =
  ## GetNeighborValue (:2642-2673) with the lava source as the matched
  ## colour. NW/NE only count for a full 4-neighbour pool.
  if layout.pixelKindAt(x, y - 1) == vpLava: result += 1
  if layout.pixelKindAt(x, y + 1) == vpLava: result += 2
  if layout.pixelKindAt(x + 1, y) == vpLava: result += 4
  if layout.pixelKindAt(x - 1, y) == vpLava: result += 8
  if isLavaPool and result == 15:
    if layout.pixelKindAt(x - 1, y - 1) == vpLava: result += 16
    if layout.pixelKindAt(x + 1, y - 1) == vpLava: result += 32
  result

type LavaBlob* = object
  x*, y*: int
  neighborMask*: int
  blobTile*: Option[VolcanoPoint]

proc lavaBlobs*(layout: VolcanoLayout): seq[LavaBlob] =
  ## GenerateBlobs(Color.Blue, ..., is_lava_pool: true) (:2013-2038) without
  ## the tile writes: every lava pixel gets its mask and 4x4 blob lookup.
  for y in 0 ..< layout.height:
    for x in 0 ..< layout.width:
      if layout.pixelKindAt(x, y) != vpLava:
        continue
      let mask = layout.lavaNeighborMask(x, y)
      let lookup = LavaBlobLookup[mask]
      result.add LavaBlob(x: x, y: y, neighborMask: mask,
                          blobTile: (if lookup.x >= 0: some(lookup)
                                     else: none(VolcanoPoint)))

type VolcanoState* = object
  ## Runtime/save state of one VolcanoDungeon level. The map-generated parts
  ## (tiles, objects) stay in the host; this is what survives a save.
  level*: int
  layoutIndex*: int
  generationSeed*: int32
  flipX*: bool
  cooledLava*: HashSet[VolcanoPoint]  ## VolcanoDungeon.cooledLavaTiles
  bridgeUnlocked*: bool              ## Island_VolcanoBridge
  shortcutOutUnlocked*: bool         ## Island_VolcanoShortcutOut

proc initVolcanoState*(level: int): VolcanoState =
  VolcanoState(level: level, cooledLava: initHashSet[VolcanoPoint]())

proc isCooledLava*(state: VolcanoState, x, y: int): bool =
  ## IsCooledLava (:255-266) is bounds-checked against the map; the caller
  ## owns the dimensions, so `withinMap` mirrors that check here.
  state.cooledLava.contains((x: x, y: y))

proc coolLava*(state: var VolcanoState, x, y: int) =
  ## CoolLava (:198-224). The steam animation and delayed sound are
  ## presentation; the network event's payload is the tile.
  state.cooledLava.incl (x: x, y: y)

proc cooledBlobTile*(state: VolcanoState, x, y: int): Option[VolcanoPoint] =
  ## UpdateLavaNeighbor (:226-253): mask from *cooled* 4-neighbours, then the
  ## plain GetBlobLookup table (not the lava-pool one).
  var mask = 0
  if state.isCooledLava(x, y - 1): mask += 1
  if state.isCooledLava(x, y + 1): mask += 2
  if state.isCooledLava(x - 1, y): mask += 8
  if state.isCooledLava(x + 1, y): mask += 4
  let lookup = BlobLookup[mask]
  if lookup.x >= 0: some(lookup) else: none(VolcanoPoint)

proc canRefillWateringCan*(level, tileX, tileY: int): bool =
  ## CanRefillWateringCanOnTile (:624-635). Level 5 has the well square,
  ## level 0 the pool near the island entrance.
  if level == VolcanoWellLevel and
     tileX >= WellRefillX and tileX < WellRefillX + WellRefillW and
     tileY >= WellRefillY and tileY < WellRefillY + WellRefillH:
    return true
  if level == 0 and tileX > EntranceRefillMinX and
     tileX < EntranceRefillMaxX and tileY > EntranceRefillMinY and
     tileY < EntranceRefillMaxY:
    return true
  false

proc wateringCanCoolsLava*(level: int, hasWateringCan, isWaterTile,
                           alreadyCooled: bool): bool =
  ## VolcanoDungeon.performToolAction (:2004-2011): level 5 is excluded and
  ## the tile must be water that is not cooled yet.
  level != VolcanoWellLevel and hasWateringCan and isWaterTile and
    not alreadyCooled

# ---------------------------------------------------------------------------
# Level chances
# ---------------------------------------------------------------------------

proc adjustLevelChances*(level, layoutIndex: int,
                         stoneChance, monsterChance,
                         itemChance, gemStoneChance: var float64,
                         monsterBuff = false) =
  ## adjustLevelChances (:1208-1252). The buff-23 branch only affects the
  ## gem divisor through the final `gemStoneChance /= 2`, which is
  ## unconditional, so only buff 24 is modelled explicitly.
  if level == 0 or level == VolcanoWellLevel:
    monsterChance = 0.0
    itemChance = 0.0
    gemStoneChance = 0.0
    stoneChance = 0.0
  if isMushroomLayout(layoutIndex):
    monsterChance = 0.025
    itemChance *= 35.0
    stoneChance = 0.0
  elif isMonsterLayout(layoutIndex):
    stoneChance = 0.0
    itemChance = 0.0
    monsterChance *= 2.0
  if monsterBuff:
    monsterChance *= 2.0
  gemStoneChance /= 2.0

# ---------------------------------------------------------------------------
# Dirt patches
# ---------------------------------------------------------------------------

const DirtNeighborOffsets = [
  (x: -1, y: -1), (x: 0, y: -1), (x: 1, y: -1),
  (x: -1, y: 0), (x: 1, y: 0),
  (x: -1, y: 1), (x: 0, y: 1), (x: 1, y: 1)
]

proc getDirtNeighborTile*(dirt: HashSet[VolcanoPoint], layout: VolcanoLayout,
                          tileX, tileY: int): Option[VolcanoPoint] =
  ## GetDirtNeighborTile (:1091-1158). The Buildings-layer checks are absent
  ## from the mask model (no tile layers), so they read as "no tile".
  if layout.pixelKindAt(tileX, tileY) != vpFloor:
    return none(VolcanoPoint)
  if dirt.contains((x: tileX, y: tileY - 1)) and
     dirt.contains((x: tileX, y: tileY + 1)):
    return none(VolcanoPoint)
  if dirt.contains((x: tileX - 1, y: tileY)) and
     dirt.contains((x: tileX + 1, y: tileY)):
    return none(VolcanoPoint)
  if dirt.contains((x: tileX - 1, y: tileY)) and
     not dirt.contains((x: tileX + 1, y: tileY)):
    if dirt.contains((x: tileX, y: tileY - 1)): return some((x: 3, y: 3))
    if dirt.contains((x: tileX, y: tileY + 1)): return some((x: 3, y: 1))
    return some((x: 2, y: 1))
  if dirt.contains((x: tileX + 1, y: tileY)) and
     not dirt.contains((x: tileX - 1, y: tileY)):
    if dirt.contains((x: tileX, y: tileY - 1)): return some((x: 3, y: 2))
    if dirt.contains((x: tileX, y: tileY + 1)): return some((x: 3, y: 0))
    return some((x: 0, y: 1))
  if dirt.contains((x: tileX, y: tileY - 1)) and
     not dirt.contains((x: tileX, y: tileY + 1)):
    return some((x: 1, y: 2))
  if dirt.contains((x: tileX, y: tileY + 1)) and
     not dirt.contains((x: tileX, y: tileY - 1)):
    return some((x: 1, y: 0))
  if dirt.contains((x: tileX - 1, y: tileY - 1)): return some((x: 2, y: 2))
  if dirt.contains((x: tileX + 1, y: tileY - 1)): return some((x: 0, y: 2))
  if dirt.contains((x: tileX - 1, y: tileY + 1)): return some((x: 0, y: 2))
  if dirt.contains((x: tileX + 1, y: tileY + 1)): return some((x: 2, y: 2))
  none(VolcanoPoint)

proc erodeInvalidDirtTiles*(dirt: var HashSet[VolcanoPoint],
                            layout: VolcanoLayout) =
  ## ErodeInvalidDirtTiles (:1012-1080). The memo keeps the C# semantics:
  ## a cached `true` means "valid neighbour", `false` means "invalid".
  var memo = initTable[VolcanoPoint, bool]()
  var doomed: seq[VolcanoPoint]
  for dirtTile in dirt:
    var invalid = false
    for area in layout.setPieceAreas:
      if area.contains(dirtTile.x, dirtTile.y):
        invalid = true
        break
    if not invalid:
      for offset in DirtNeighborOffsets:
        let neighbour = (x: dirtTile.x + offset.x, y: dirtTile.y + offset.y)
        if memo.hasKey(neighbour):
          if not memo[neighbour]:
            invalid = true
            break
        elif neighbour notin dirt:
          if getDirtNeighborTile(dirt, layout, neighbour.x, neighbour.y).isNone:
            invalid = true
          memo[neighbour] = not invalid
          if invalid:
            break
    if invalid:
      doomed.add dirtTile
  for tile in doomed:
    dirt.excl tile

proc generateDirtTiles*(layout: VolcanoLayout, rng: var CompatRandom,
                        level: int): HashSet[VolcanoPoint] =
  ## GenerateDirtTiles (:845-932). Level 5 is skipped (the well floor).
  ## Uses the caller's generation stream exactly like vanilla; the caller
  ## decides how many draws happened before this phase.
  result = initHashSet[VolcanoPoint]()
  if level == VolcanoWellLevel:
    return
  for _ in 0 ..< 8:
    var num = int(rng.nextInt(0, 64))
    var num2 = int(rng.nextInt(0, 64))
    var num3 = int(rng.nextInt(2, 8))
    var num4 = int(rng.nextInt(1, 3))
    var num5 = if rng.nextInt(2) != 0: 1 else: -1
    var num6 = if rng.nextInt(2) != 0: 1 else: -1
    let horizontal = rng.nextInt(2) == 0
    for _ in 0 ..< num3:
      for k in num - num4 .. num + num4:
        for l in num2 - num4 .. num2 + num4:
          if layout.pixelKindAt(k, l) == vpFloor:
            result.incl (x: k, y: l)
      if horizontal:
        num6 += (if rng.nextInt(2) != 0: 1 else: -1)
      else:
        num5 += (if rng.nextInt(2) != 0: 1 else: -1)
      num += num5
      num2 += num6
      num4 += (if rng.nextInt(2) != 0: 1 else: -1)
      num4 = clamp(num4, 1, 4)
  for _ in 0 ..< 2:
    erodeInvalidDirtTiles(result, layout)

# ----------------------------------------------------------------------
# Objects and monsters
# ----------------------------------------------------------------------

type
  VolcanoObjectKind* = enum
    vokStone       ## mine stone (dungeon tile index in `spriteIndex`)
    vokOre         ## copper/iron/gold/iridium/coal clump
    vokBarrel      ## BreakableContainer.GetBarrelForVolcanoDungeon
    vokPlant       ## cosmetic mushroom-level plant
    vokItem        ## loose (O)851

  VolcanoObject* = object
    x*, y*: int
    kind*: VolcanoObjectKind
    id*: string          ## Object id / stone text ("845", "VolcanoGoldNode")
    spriteIndex*: int
    minutesUntilReady*: int

  VolcanoMonsterKind* = enum
    vmBat, vmDuggy, vmRockCrab, vmLavaLurk, vmHotHead, vmTigerSlime,
    vmSpiker, vmDwarvishSentry

  ## LavaLurk.State (LavaLurk.cs:13-20).
  VolcanoLurkState* = enum
    vlsSubmerged, vlsLurking, vlsEmerged, vlsFiring, vlsDiving

  VolcanoMonster* = object
    x*, y*: int
    kind*: VolcanoMonsterKind
    direction*: int

  VolcanoEntities* = object
    objects*: seq[VolcanoObject]
    monsters*: seq[VolcanoMonster]

proc canItemBePlacedHere*(layout: VolcanoLayout,
                          objects: Table[VolcanoPoint, VolcanoObject],
                          x, y: int): bool =
  ## CanItemBePlacedHere on a mask: floor and not already occupied. Lava is
  ## water collision in vanilla, so it is not placeable either.
  layout.pixelKindAt(x, y) == vpFloor and
    not objects.hasKey((x: x, y: y))

proc isTileOnClearAndSolidGround*(layout: VolcanoLayout, x, y: int): bool =
  ## isTileOnClearAndSolidGround (:1291-1302): a Back tile exists and the
  ## Front/Buildings layers are empty. In the mask model a floor pixel is the
  ## Back tile and carries no overlay.
  layout.pixelKindAt(x, y) == vpFloor

proc isTileClearForMineObjects*(layout: VolcanoLayout,
                                objects: Table[VolcanoPoint, VolcanoObject],
                                startPos, endPos: Option[VolcanoPoint],
                                x, y: int, ignoreRuins = false): bool =
  ## isTileClearForMineObjects (:1253-1289). `ignoreRuins` keeps the same
  ## conservative result: the mask cannot distinguish ruins tiles, so they
  ## are treated as ordinary stone.
  if startPos.isSome and abs(startPos.get.x - x) <= 2 and
     abs(startPos.get.y - y) <= 2:
    return false
  if endPos.isSome and abs(endPos.get.x - x) <= 2 and
     abs(endPos.get.y - y) <= 2:
    return false
  if layout.pixelKindAt(x, y) == vpSwitch:
    return false
  if not canItemBePlacedHere(layout, objects, x, y):
    return false
  if not isTileOnClearAndSolidGround(layout, x, y):
    return false
  if objects.hasKey((x: x, y: y)):
    return false
  discard ignoreRuins
  true

proc adjacentHas(objects: Table[VolcanoPoint, VolcanoObject],
                 x, y: int, ids: openArray[string],
                 prefix = false): bool =
  for (dx, dy) in [(0, -1), (0, 1), (1, 0), (-1, 0)]:
    let point = (x: x + dx, y: y + dy)
    if not objects.hasKey(point):
      continue
    let id = objects[point].id
    if prefix:
      if id.startsWith(ids[0]):
        return true
    else:
      for wanted in ids:
        if id == wanted:
          return true
  false

proc chooseStoneTypeIndex*(rng: var CompatRandom, level: int,
                           luckFactor: float64,
                           objects: Table[VolcanoPoint, VolcanoObject],
                           x, y: int): int =
  ## chooseStoneTypeIndexOnly (:1560-1666), including every adjacency bonus.
  result = rng.nextInt(845, 848)
  let num = 1.0 + float(level) / 7.0
  let num2 = 0.8
  var num4 = 0.008 * num * num2 * luckFactor
  if objects.adjacentHas(x, y, ["843", "844"]): num4 += 0.15
  if rng.nextDouble() < num4:
    result = rng.nextInt(843, 845)
  else:
    num4 = 0.0025 * num * num2 * luckFactor
    if objects.adjacentHas(x, y, ["765"]): num4 += 0.1
    if rng.nextDouble() < num4:
      result = 765
    else:
      num4 = 0.01 * num * num2
      if objects.adjacentHas(x, y, ["VolcanoGoldNode"]): num4 += 0.2
      if rng.nextDouble() < num4:
        result = 764
      else:
        num4 = 0.012 * num * num2
        if objects.adjacentHas(x, y, ["VolcanoCoalNode"], prefix = true):
          num4 += 0.2
        if rng.nextDouble() < num4:
          result = 1095382
        else:
          num4 = 0.015 * num * num2
          if objects.adjacentHas(x, y, ["850"]): num4 += 0.25
          if rng.nextDouble() < num4:
            result = 850
          else:
            num4 = 0.018 * num * num2
            if objects.adjacentHas(x, y, ["849"]): num4 += 0.25
            if rng.nextDouble() < num4:
              result = 849
  if rng.nextDouble() < 0.0005: result = 819
  if rng.nextDouble() < 0.0007: result = 44
  if level > 2 and rng.nextDouble() < 0.0002: result = 46

proc stoneObject(stoneIndex: int): VolcanoObject =
  ## createStone (:1518-1550). The C# code recomputes the index (a vanilla
  ## quirk we mirror at the call site) and then only adjusts the id for the
  ## coal placeholder and the gold node.
  result.spriteIndex = stoneIndex
  result.id = $stoneIndex
  result.minutesUntilReady = 1
  case stoneIndex
  of 1095382:
    result.id = "VolcanoCoalNode0"
    result.minutesUntilReady = 10
  of 845, 846, 847:
    result.minutesUntilReady = 6
  of 843, 844:
    result.minutesUntilReady = 12
  of 765:
    result.minutesUntilReady = 16
  of 764:
    result.id = "VolcanoGoldNode"
    result.minutesUntilReady = 8
  of 290, 751, 819:
    result.minutesUntilReady = 8
  else:
    discard

proc volcanoMonsterChance*(rng: var CompatRandom): float64 =
  ## GenerateEntities (:1334-1338): monsterChance = 0.0008 + Next(70)/10000.
  0.0008 + float64(rng.nextInt(70)) / 10000.0

proc generateEntities*(layout: VolcanoLayout, level, layoutIndex: int,
                       rng: var CompatRandom,
                       averageLuckLevel, averageDailyLuck: float64,
                       monsterBuff = false): VolcanoEntities =
  ## GenerateEntities (:1304-1517) for the mask model. The cyan/blue spawn
  ## points and all chance rolls are vanilla; tile-index-only decorations
  ## (cosmetic plants, sprites) are reduced to their gameplay object.
  var objects = initTable[VolcanoPoint, VolcanoObject]()
  var stoneChance = float64(rng.nextInt(11, 18)) / 150.0
  var monsterChance = volcanoMonsterChance(rng)
  var itemChance = 0.001
  var gemStoneChance = 0.003
  adjustLevelChances(level, layoutIndex, stoneChance, monsterChance,
                     itemChance, gemStoneChance, monsterBuff)
  let luckFactor = 1.0 + averageLuckLevel * 0.035 + averageDailyLuck / 2.0

  # Breakable barrels along the room edges (:1340-1378).
  if level > 0 and level != VolcanoWellLevel and
     (rng.nextBool() or isMushroomLayout(layoutIndex)):
    var count = rng.nextInt(5) + int(averageDailyLuck * 20.0)
    if isMushroomLayout(layoutIndex):
      count += 50
    for _ in 0 ..< count:
      var point: VolcanoPoint
      var direction: VolcanoPoint
      if rng.nextDouble() < 0.33:
        point = (x: int(rng.nextInt(int32(layout.width))), y: 0)
        direction = (x: 0, y: 1)
      elif rng.nextBool():
        point = (x: 0, y: int(rng.nextInt(int32(layout.height))))
        direction = (x: 1, y: 0)
      else:
        point = (x: layout.width - 1, y: int(rng.nextInt(int32(layout.height))))
        direction = (x: -1, y: 0)
      while point.x >= 0 and point.y >= 0 and
            point.x < layout.width and point.y < layout.height:
        if isTileClearForMineObjects(layout, objects, layout.startPosition,
                                     layout.endPosition, point.x, point.y):
          objects[point] = VolcanoObject(
            x: point.x, y: point.y,
            kind: (if isMushroomLayout(layoutIndex): vokPlant else: vokBarrel),
            id: "VolcanoBarrel", spriteIndex: 118)
          break
        point.x += direction.x
        point.y += direction.y

  # Dense object/monster pass (:1379-1451).
  if level != VolcanoWellLevel:
    for x in 0 ..< layout.width:
      for y in 0 ..< layout.height:
        if layout.startPosition.isSome and
           abs(layout.startPosition.get.x - x) <= 5 and
           abs(layout.startPosition.get.y - y) <= 5:
          continue
        if layout.endPosition.isSome and
           abs(layout.endPosition.get.x - x) <= 5 and
           abs(layout.endPosition.get.y - y) <= 5:
          continue
        if canItemBePlacedHere(layout, objects, x, y) and
           rng.nextDouble() < monsterChance:
          if layout.pixelKindAt(x, y) == vpFloor:
            if isMushroomLayout(layoutIndex):
              result.monsters.add VolcanoMonster(x: x, y: y, kind: vmRockCrab)
            else:
              result.monsters.add VolcanoMonster(x: x, y: y, kind: vmBat)
          continue
        if not isTileClearForMineObjects(layout, objects, layout.startPosition,
                                        layout.endPosition, x, y,
                                        ignoreRuins = true):
          continue
        var localStoneChance = stoneChance
        if localStoneChance > 0.0:
          for (dx, dy) in [(0, -1), (0, 1), (1, 0), (-1, 0)]:
            if objects.hasKey((x: x + dx, y: y + dy)):
              localStoneChance += 0.1
        let firstStone = chooseStoneTypeIndex(rng, level, luckFactor,
                                              objects, x, y)
        let isRuins = firstStone >= 845 and firstStone <= 847
        if localStoneChance > 0.0 and
           (not isRuins or rng.nextDouble() < localStoneChance):
          # createStone calls chooseStoneTypeIndexOnly a second time.
          let stoneIndex = chooseStoneTypeIndex(rng, level, luckFactor,
                                                objects, x, y)
          var obj = stoneObject(stoneIndex)
          obj.x = x
          obj.y = y
          obj.kind = vokStone
          objects[(x, y)] = obj
          result.objects.add obj
        elif rng.nextDouble() < itemChance:
          objects[(x: x, y: y)] = VolcanoObject(
            x: x, y: y, kind: vokItem, id: "851", spriteIndex: 851)
          result.objects.add objects[(x: x, y: y)]

  # Ore clumps (:1452-1458): tryToAddOreClumps, simplified placement.
  while stoneChance != 0.0 and rng.nextDouble() < 0.2:
    if rng.nextDouble() < 0.55 + averageDailyLuck:
      var tries = 0
      while tries < 8:
        inc tries
        let x = int(rng.nextInt(int32(layout.width)))
        let y = int(rng.nextInt(int32(layout.height)))
        if isTileClearForMineObjects(layout, objects, layout.startPosition,
                                     layout.endPosition, x, y):
          let id = $rng.nextInt(843, 845)
          let obj = VolcanoObject(x: x, y: y, kind: vokOre, id: id,
                                  spriteIndex: parseInt(id),
                                  minutesUntilReady: 12)
          objects[(x, y)] = obj
          result.objects.add obj
          break
        if rng.nextDouble() >= 0.25 + averageDailyLuck:
          break

  # Cyan spawn points (:1459-1515): seven picks.
  var spawnPoints = layout.monsterSpawnPoints
  for _ in 0 ..< 7:
    if spawnPoints.len == 0:
      break
    let index = int(rng.nextInt(0, int32(spawnPoints.len)))
    let point = spawnPoints[index]
    spawnPoints.delete index
    if not canItemBePlacedHere(layout, objects, point.x, point.y):
      continue
    var monster: Option[VolcanoMonster]
    if rng.nextDouble() <= 0.25:
      for _ in 0 ..< 20:
        let px = point.x + int(rng.nextInt(-10, 11))
        let py = point.y + int(rng.nextInt(-10, 11))
        var anyNonLava = false
        for dx in -1 .. 1:
          for dy in -1 .. 1:
            if layout.pixelKindAt(px + dx, py + dy) != vpLava:
              anyNonLava = true
        if not anyNonLava:
          monster = some(VolcanoMonster(x: px, y: py, kind: vmLavaLurk))
          break
    if monster.isNone and rng.nextDouble() <= 0.2:
      monster = some(VolcanoMonster(x: point.x, y: point.y, kind: vmHotHead))
    if monster.isNone:
      monster = some(VolcanoMonster(x: point.x, y: point.y,
                                    kind: vmTigerSlime))
    if monster.isSome:
      result.monsters.add monster.get

  for point in layout.spikerSpawnPoints:
    result.monsters.add VolcanoMonster(x: point.x, y: point.y, kind: vmSpiker,
                                      direction: 1)

# ---------------------------------------------------------------------------
# Chests
# ---------------------------------------------------------------------------

type VolcanoChest* = object
  x*, y*: int
  rare*: bool
  items*: seq[string]

proc populateVolcanoChest*(rng: var CompatRandom, rare: bool,
                           goldenCoconutCracked = true): seq[string] =
  ## PopulateChest (:1853-1979) without the multiplayer special-order branch
  ## (DROP_QI_BEANS), which has no port state. Item ids keep vanilla's
  ## qualified spelling.
  if rare:
    let num = rng.nextInt(9)
    var roll = num
    if not goldenCoconutCracked:
      while roll == 3:
        roll = rng.nextInt(9)
    case roll
    of 0:
      for _ in 0 ..< 10: result.add "(O)848"
    of 1: result.add "(B)854"
    of 2: result.add "(B)855"
    of 3:
      for _ in 0 ..< 3: result.add "(O)791"
    of 4: result.add "(O)863"   # Ring 863
    of 5: result.add "(O)860"   # Ring 860
    of 6: result.add "(W)" & $rng.nextInt(57, 60)
    of 7: result.add "(H)76"
    else: result.add "(O)289"
  else:
    let num = rng.nextInt(7)
    var roll = num
    if not goldenCoconutCracked:
      while roll == 1:
        roll = rng.nextInt(7)
    case roll
    of 0:
      for _ in 0 ..< 3: result.add "(O)848"
    of 1: result.add "(O)791"
    of 2:
      for _ in 0 ..< 8: result.add "(O)831"
    of 3:
      for _ in 0 ..< 5: result.add "(O)833"
    of 4: result.add "(O)861"   # Ring 861
    of 5: result.add "(O)862"   # Ring 862
    else: result.add "(W)" & $rng.nextInt(54, 57)

proc spawnVolcanoChest*(rng: var CompatRandom, level: int,
                        averageLuckLevel, averageDailyLuck: float64,
                        goldenCoconutCracked = true): VolcanoChest =
  ## SpawnChest (:1805-1828): the chest's own random is seeded from the
  ## generation stream, then rare chance is 0.5+luck on level 9, else 0.1+luck.
  var chestRandom = initCompatRandom(rng.nextInt())
  let luck = float32(averageLuckLevel) * 0.035'f32 +
             float32(averageDailyLuck) / 2.0'f32
  result.rare = chestRandom.nextDouble() <
    (if level == VolcanoCalderaLevel: 0.5 + float64(luck)
     else: 0.1 + float64(luck))
  result.items = populateVolcanoChest(chestRandom, result.rare,
                                     goldenCoconutCracked)

# ---------------------------------------------------------------------------
# Dwarf gates
# ---------------------------------------------------------------------------

type DwarfGate* = object
  ## DwarfGate.cs:2-40. Only the gameplay fields are kept; tiles/animation
  ## are presentation.
  gateIndex*: int
  position*: VolcanoPoint
  switches*: seq[VolcanoPoint]
  pressed*: seq[bool]
  opened*: bool

proc createDwarfGate*(rng: var CompatRandom, gateIndex: int,
                      position: VolcanoPoint,
                      possibleSwitches: seq[VolcanoPoint],
                      isMonsterLevel: bool): DwarfGate =
  ## DwarfGate(VolcanoDungeon, gate_index, x, y, seed) (DwarfGate.cs:52-92).
  ## VolcanoDungeon.CreateDwarfGate consumes generationRandom.Next() for the
  ## seed (:1670-1690).
  result.gateIndex = gateIndex
  result.position = position
  let seed = rng.nextInt()
  var gateRandom = createRandom(float64(seed))
  var count = min(possibleSwitches.len, 3)
  if gateIndex > 0:
    count = 1
  var candidates = possibleSwitches
  gateRandom.shuffle(candidates)
  var chosen = int(gateRandom.nextInt(1, int32(max(1, count))))
  chosen = min(chosen, count)
  if isMonsterLevel:
    chosen = count
  for i in 0 ..< chosen:
    result.switches.add candidates[i]
    result.pressed.add false

proc pressDwarfSwitch*(gate: var DwarfGate, point: VolcanoPoint): bool =
  ## DwarfGate.OnPress + ApplyTiles (:94-110, :181-250): returns true when the
  ## press was new; the gate opens once every switch is pressed.
  for i, switchPoint in gate.switches:
    if switchPoint == point and not gate.pressed[i]:
      gate.pressed[i] = true
      result = true
  if gate.switches.len > 0:
    var allPressed = true
    for pressed in gate.pressed:
      if not pressed:
        allPressed = false
        break
    if allPressed:
      gate.opened = true

# ---------------------------------------------------------------------------
# Shops, Caldera and mail
# ---------------------------------------------------------------------------

proc volcanoShopForTile*(buildingsTileIndex: int,
                         canUnderstandDwarves: bool): Option[string] =
  ## VolcanoDungeon.checkAction (:2824-2845): tile 77 is the volcano shop
  ## counter; without the Dwarvish translation guide the player only emotes.
  if buildingsTileIndex == 77 and canUnderstandDwarves:
    return some("VolcanoShop")
  none(string)

type CalderaAction* = enum
  caNone, caForge, caChest, caMask

proc calderaTileAction*(buildingsTileIndex: int, tile: VolcanoPoint,
                        mail: MailState): CalderaAction =
  ## Caldera.checkAction (:160-171). Tile indices are on Buildings.
  if mail.hasOrWillReceiveMail(MailFarmEternal) and
     not mail.hasOrWillReceiveMail(MailGotCAMask) and
     tile.x == CalderaMaskTile.x and tile.y == CalderaMaskTile.y:
    return caMask
  if buildingsTileIndex in CalderaForgeTiles:
    return caForge
  if tile.x == CalderaChestTile.x and tile.y == CalderaChestTile.y and
     not mail.hasOrWillReceiveMail(MailCalderaTreasure):
    return caChest
  caNone

proc calderaOnEnter*(mail: var MailState) =
  ## Caldera.resetLocalState (:43-52): reachedCaldera is queued for tomorrow.
  if not mail.hasOrWillReceiveMail(MailReachedCaldera):
    discard mail.addMailForTomorrow(MailReachedCaldera, noLetter = true)

proc calderaDayUpdate*(mail: var MailState, visited: bool) =
  ## Caldera.DayUpdate (:113-120): after a visit, the volcano shortcut mail
  ## is queued for tomorrow.
  if visited and not mail.hasOrWillReceiveMail(MailVolcanoShortcutUnlocked):
    discard mail.addMailForTomorrow(MailVolcanoShortcutUnlocked, noLetter = true)

# ---------------------------------------------------------------------------
# One generated floor
# ---------------------------------------------------------------------------

type VolcanoDrawStats* = object
  ## Command estimate for the PS3 budget (8192 commands/frame, target 6000).
  ## It counts one quad per visible map tile, object, monster and chest.
  mapTiles*, lavaTiles*, objectTiles*, monsterTiles*, chestTiles*: int
  totalQuads*: int

type VolcanoFloor* = object
  state*: VolcanoState
  layout*: VolcanoLayout
  dirt*: HashSet[VolcanoPoint]
  lava*: seq[LavaBlob]
  entities*: VolcanoEntities
  gates*: seq[DwarfGate]
  chests*: seq[VolcanoChest]
  flipX*: bool
  entry*, exit*: Option[VolcanoPoint]

proc volcanoDrawStats*(floor: VolcanoFloor): VolcanoDrawStats =
  for y in 0 ..< floor.layout.height:
    for x in 0 ..< floor.layout.width:
      if floor.layout.pixelKindAt(x, y) != vpWall:
        inc result.mapTiles
  result.lavaTiles = floor.lava.len
  result.objectTiles = floor.entities.objects.len
  result.monsterTiles = floor.entities.monsters.len
  result.chestTiles = floor.chests.len
  result.totalQuads = result.mapTiles + result.lavaTiles +
    result.objectTiles + result.monsterTiles + result.chestTiles

proc generateVolcanoContents*(layout: VolcanoLayout, level: int, seed: int32,
                              averageLuckLevel = 0.0,
                              averageDailyLuck = 0.0,
                              activeLayouts: openArray[int] = [],
                              previousLayout = -1,
                              shortcutUnlocked = false,
                              monsterBuff = false,
                              goldenCoconutCracked = true,
                              chestTiles: seq[VolcanoPoint] = @[]): VolcanoFloor =
  ## Runs the pure phases of GenerateContents/GenerateLevel/GenerateEntities
  ## in vanilla order (layout -> dirt -> lava -> entities -> gates -> chests)
  ## on a decoded layout. Wall stamping and tile writes are presentation and
  ## stay in the host.
  result.layout = layout
  result.state = initVolcanoState(level)
  result.state.generationSeed = seed
  result.state.layoutIndex = rollLayout(level, seed, averageLuckLevel,
                                        averageDailyLuck, activeLayouts,
                                        previousLayout, shortcutUnlocked)
  result.state.bridgeUnlocked = false
  result.state.shortcutOutUnlocked = false
  result.flipX = layoutFlipX(seed, result.state.layoutIndex)
  result.entry = layout.startPosition
  result.exit = layout.endPosition

  var rng = initCompatRandom(seed)
  result.dirt = generateDirtTiles(layout, rng, level)
  result.lava = lavaBlobs(layout)
  result.entities = generateEntities(layout, level, result.state.layoutIndex,
                                     rng, averageLuckLevel, averageDailyLuck,
                                     monsterBuff)

  # Dwarf gates (:780-805): the exit hosts a gate on level 9 or with a
  # monster/0.2 roll; the entrance's special gate index -1 is fixed.
  let isMonster = isMonsterLayout(result.state.layoutIndex)
  if layout.endPosition.isSome:
    let endPos = layout.endPosition.get
    if (level == VolcanoCalderaLevel or
        (level > 0 and rng.nextDouble() < (if isMonster: 1.0 else: 0.2))) and
       layout.switchPositions.len > 0:
      result.gates.add createDwarfGate(rng, 0, endPos, layout.switchPositions,
                                       isMonster)
  if level == 0 and layout.switchPositions.len > 0:
    result.gates.add createDwarfGate(rng, -1, (x: 40, y: 48),
                                     layout.switchPositions, false)

  # Chests: the real set-piece maps encode chest positions. When the host
  # stamped them from the Paths markers (chestTiles) those exact tiles win;
  # otherwise fall back to the centre of every set piece at least 8x8, using
  # SpawnChest's own rare/loot rules.
  if chestTiles.len > 0:
    for point in chestTiles:
      if layout.pixelKindAt(point.x, point.y) != vpFloor:
        continue
      var chest = spawnVolcanoChest(rng, level, averageLuckLevel,
                                   averageDailyLuck, goldenCoconutCracked)
      chest.x = point.x
      chest.y = point.y
      result.chests.add chest
  else:
    for area in layout.setPieceAreas:
      if area.w < 8 or area.h < 8:
        continue
      let x = area.x + area.w div 2
      let y = area.y + area.h div 2
      if layout.pixelKindAt(x, y) != vpFloor:
        continue
      var chest = spawnVolcanoChest(rng, level, averageLuckLevel,
                                   averageDailyLuck, goldenCoconutCracked)
      chest.x = x
      chest.y = y
      result.chests.add chest

# ---------------------------------------------------------------------------
# Runtime monsters, combat, object breaking and floor transitions
# ---------------------------------------------------------------------------
##
## The generation pass above decides *where* a monster or node sits; this part
## is the per-frame state that follows. It stays presentation-free like the
## rest of sim/ and mirrors the vanilla classes named in each doc comment.

type
  VolcanoMonsterState* = object
    ## Runtime view of one `VolcanoMonster`. Stats come from Data/Monsters
    ## through Monster.parseMonsterInfo (Monster.cs:424-464).
    kind*: VolcanoMonsterKind
    dataName*: string
    x*, y*: int
    health*, maxHealth*: int
    damageToFarmer*, resilience*: int
    missChance*: float64
    experience*: int
    drops*: seq[string]        ## objectsToDrop, rolled at construction
    invincibleMs*: int
    stunMs*: int             ## Frozen by an Ice Orb (DebuffingProjectile.cs:139-164)
    dead*: bool
    hotHeadFuseMs*: int       ## -1 until a Hot Head is hit below 25 HP
    submerged*: bool         ## LavaLurk.State.Submerged blocks hits
    ## --- Runtime AI, mirroring the vanilla behaviour methods ---------------
    ## Pixel position: the generation pass stores tile x/y, the runtime moves
    ## in pixels exactly like Monster.Position.
    positionX*, positionY*: float32
    speed*: int
    facing*: int
    ## LavaLurk (LavaLurk.cs:259-399).
    lurkState*: VolcanoLurkState
    stateTimerMs*: int
    fireTimerMs*: int
    swimSpeed*: int
    approachFarmer*: bool
    velocityX*, velocityY*: int
    ## GreenSlime jump (GreenSlime.cs:972-1030).
    jumpTimerMs*: int
    ## Spiker (Spiker.cs:44-160).
    spikerDirection*: int
    spikerMoving*: bool
    spikerMoveCheckMs*: int
    ## DwarvishSentry (DwarvishSentry.cs:106-119).
    sentryPauseMs*: int
    ## HotHead.angry (HotHead.cs:20, :47).
    angry*: bool
    ## GreenSlime.specialNumber (GreenSlime.cs:67-68, :136): the slime hutch
    ## extra drop keys off value 1 (:721-734).
    specialNumber*: int
    ## AnimatedSprite timer (AnimatedSprite.cs:28, :175 ms default interval).
    ## Presentation-only: render/volcano_view picks the frame column from it.
    animMs*: int

  VolcanoMonsterDeath* = object
    xp*: int
    drops*: seq[MineLoot]

  VolcanoBreakResult* = object
    broke*: bool
    itemId*: string
    loot*: seq[MineLoot]
    xp*: int
    spawnDwarvishSentry*: bool
    requestLimitedNuts*: bool
    special851Quality2*: bool

proc volcanoMonsterDataName*(kind: VolcanoMonsterKind): string =
  ## Data/Monsters key each constructor reads. VolcanoDungeon.cs:1384-1513
  ## spawns Duggy, Rock Crab ("False Magma Cap"), Bat, Lava Lurk, Hot Head,
  ## Tiger Slime and Spiker.
  case kind
  of vmBat: "Bat"
  of vmDuggy: "Duggy"
  of vmRockCrab: "Rock Crab"
  of vmLavaLurk: "Lava Lurk"
  of vmHotHead: "Hot Head"
  of vmTigerSlime: "Tiger Slime"
  of vmSpiker: "Spiker"
  of vmDwarvishSentry: "Dwarvish Sentry"

proc spikerDirectionFromBackTile*(tileIndex: int): int =
  ## VolcanoDungeon.cs:1504-1513: the Back-layer dungeon tile at the spawn
  ## point chooses the Spiker's initial target direction (default 1 = right).
  ## Expressed through volcanoTileIndex so the mapping stays tied to the real
  ## 16-column dungeon sheet.
  case tileIndex
  of volcanoTileIndex(9, 33), volcanoTileIndex(10, 33): 2   # 537, 538 down
  of volcanoTileIndex(8, 34), volcanoTileIndex(9, 35): 3    # 552, 569 left
  of volcanoTileIndex(9, 34), volcanoTileIndex(10, 35): 0   # 553, 570 up
  else: 1

proc initVolcanoMonster*(kind: VolcanoMonsterKind, data: MonsterData,
                         x, y: int, rng: var CompatRandom,
                         timesReachedMineBottom = 0): VolcanoMonsterState =
  ## Monster(string, Vector2) -> parseMonsterInfo (Monster.cs:424-464).
  ## Drop chances roll at construction (:432-440), then the "reached bottom"
  ## buff (:442-448) draws its own numbers; keeping that order matters for the
  ## shared stream.
  result.kind = kind
  result.dataName = volcanoMonsterDataName(kind)
  result.x = x
  result.y = y
  result.hotHeadFuseMs = -1
  result.submerged = kind == vmLavaLurk   # LavaLurk.State defaults to Submerged
  for drop in data.drops:
    if rng.nextDouble() < drop.chance:
      result.drops.add drop.itemId
  var buffed = data
  applyMineBottomBonus(buffed, rng, timesReachedMineBottom)
  result.maxHealth = buffed.health
  result.health = buffed.health
  result.damageToFarmer = buffed.damageToFarmer
  result.resilience = buffed.resilience
  result.missChance = buffed.missChance
  result.experience = buffed.experience
  result.positionX = float32(x * 64)
  result.positionY = float32(y * 64)
  result.speed = buffed.speed
  # Constructor side effects that drive behaviour, in vanilla order.
  case kind
  of vmLavaLurk:
    # LavaLurk.cs:72-82: SetRandomMovement (two Next(2) draws) then
    # stateTimer = RandomFloat(3, 5).
    result.lurkState = vlsSubmerged
    result.velocityX = if rng.nextInt(2) != 1: 1 else: -1
    result.velocityY = if rng.nextInt(2) != 1: 1 else: -1
    result.stateTimerMs = int(3000.0 + rng.nextDouble() * 2000.0)
  of vmHotHead:
    # HotHead.cs:32-36 is a MetalHead: Slipperiness doubles, nothing random.
    result.speed = max(result.speed, 1)
  of vmTigerSlime:
    # GreenSlime.cs:136 specialNumber, then :973-989 jump timer.
    result.specialNumber = int(rng.nextInt(100))
    result.jumpTimerMs = SlimeJumpIntervalMs
  of vmSpiker:
    # Spiker.cs:26-36: direction from the map tile, speed 14.
    result.spikerDirection = 1
    result.speed = 14
  of vmDwarvishSentry:
    # DwarvishSentry.cs:21-32: hovers, starts with a 10 s pause timer.
    result.sentryPauseMs = 10000
  else:
    discard

proc takeVolcanoMonsterDamage*(m: var VolcanoMonsterState, damage: int,
                               isBomb: bool, addedPrecision: float64,
                               rng: var CompatRandom): int =
  ## Monster.takeDamage (Monster.cs:596-618), plus LavaLurk's submerged guard
  ## (LavaLurk.cs:250-256) and Hot Head's fuse (HotHead.cs:38-51).
  ## `isBomb` only changes presentation in vanilla; it is kept for the API.
  discard isBomb
  if m.dead:
    return -1
  if m.kind == vmSpiker:
    # Spiker.cs:92-95: takeDamage always returns -1, so neither a weapon nor
    # a bomb nor the pickaxe can hurt it.
    return -1
  if m.kind == vmLavaLurk and m.submerged:
    return -1
  let num = max(1, damage - m.resilience)
  if rng.nextDouble() < m.missChance - m.missChance * addedPrecision:
    return -1
  m.health -= num
  if m.kind == vmHotHead and m.hotHeadFuseMs < 0 and m.health < 25:
    m.hotHeadFuseMs = 2400             # 2.4 s fuse (HotHead.cs:44-49)
    m.angry = true                    # :47
    m.speed = 5                       # :46
  if m.health <= 0:
    m.dead = true
  num

proc updateVolcanoMonster*(m: var VolcanoMonsterState, dtMs: int): bool =
  ## HotHead.behaviorAtGameTick fuse countdown (HotHead.cs:54-75). Returns
  ## true on the tick the fuse expires: the bomb is dropped and the monster
  ## dies (`Health = -9999`).
  if m.kind == vmHotHead and m.hotHeadFuseMs >= 0:
    m.hotHeadFuseMs -= dtMs
    if m.hotHeadFuseMs <= 0:
      m.hotHeadFuseMs = 0
      m.health = -9999
      m.dead = true
      return true
  false

# ---------------------------------------------------------------------------
# Runtime AI for the Volcano monsters
# ---------------------------------------------------------------------------
## Every rule below cites its decompiled method. The port keeps the vanilla
## timers and draws; map collision is the decoded VolcanoLayout (a lava pixel is
## the "water" LavaLurk swims in, a wall/void pixel is solid for Spiker), since
## that layout is the only map representation this pure module has.

const
  LavaLurkRangePx* = 640       ## LavaLurk.cs:234
  LavaLurkFireballDamage* = 25 ## LavaLurk.cs:330
  LavaLurkFireballSpeed* = 7   ## LavaLurk.cs:328
  LavaLurkFireballMs* = 250    ## LavaLurk.cs:306, :322
  TigerSlimeJumpMs* = 800      ## GreenSlime.cs:1030

proc volcanoMonsterCenter*(m: VolcanoMonsterState): tuple[x, y: int] =
  ## Character.GetBoundingBox (Character.cs:1347-1353): a 48x32 box at
  ## position + (8, 16) for a 16px-wide sprite.
  (x: int(m.positionX) + 8 + 24, y: int(m.positionY) + 16 + 16)

proc volcanoMonsterBox*(m: VolcanoMonsterState): tuple[x, y, w, h: int] =
  (x: int(m.positionX) + 8, y: int(m.positionY) + 16, w: 48, h: 32)

proc targetInRange*(m: VolcanoMonsterState, farmerX, farmerY: int): bool =
  ## LavaLurk.TargetInRange (LavaLurk.cs:228-239).
  abs(farmerX - int(m.positionX)) <= LavaLurkRangePx and
    abs(farmerY - int(m.positionY)) <= LavaLurkRangePx

proc moveTowardFarmer(m: var VolcanoMonsterState, farmerX, farmerY, dtMs,
                      speedOverride = -1) =
  ## The chase shared by MetalHead/Hot Head and the glider kinds
  ## (Monster.behaviorAtGameTick, Monster.cs:637-740).
  let c = m.volcanoMonsterCenter
  var dx = float32(farmerX - c.x)
  var dy = float32(farmerY - c.y)
  let length = sqrt(dx * dx + dy * dy)
  if length <= 0.0'f32:
    return
  dx /= length
  dy /= length
  let speed = float32(if speedOverride >= 0: speedOverride else: m.speed)
  let step = speed * float32(dtMs) / 16.0'f32
  m.positionX += dx * step
  m.positionY += dy * step

proc volcanoAwayVector(rng: var CompatRandom, m: VolcanoMonsterState,
                       farmerX, farmerY: int): tuple[x, y: float32] =
  ## Utility.getAwayFromPlayerTrajectory reduced to the two jitter draws
  ## (Utility.cs:3953-3980); GreenSlime negates and halves it.
  let c = m.volcanoMonsterCenter
  var x = float32(-(farmerX - c.x))
  var y = float32(farmerY - c.y)
  let length = sqrt(x * x + y * y)
  if length > 0:
    x /= length
    y /= length
  x *= float32(50 + int(rng.nextInt(-20, 20)))
  y *= float32(50 + int(rng.nextInt(-20, 20)))
  (x: x, y: y)

proc checkInLava(layout: VolcanoLayout, x, y: float32): bool =
  ## LavaLurk.CheckInWater (LavaLurk.cs:406-419): every tile touched by the
  ## inflated bounding box must be lava.
  let boxX = int(x) + 8
  let boxY = int(y) + 16
  let left = boxX - 48
  let right = boxX + 48 + 48
  let top = boxY - 48
  let bottom = boxY + 32 + 48
  for i in left div 64 .. right div 64:
    for j in top div 64 .. bottom div 64:
      if layout.pixelKindAt(i, j) != vpLava:
        return false
  true

proc shootVolcanoProjectile(m: VolcanoMonsterState, farmerX, farmerY: int,
                            projectiles: var seq[MonsterProjectile],
                            damage, speed: int, maxDistance = 640,
                            height = 0) =
  ## BasicProjectile spawn from LavaLurk.Firing (LavaLurk.cs:325-334): the
  ## origin is position + (0, -32) and the velocity is normalised * speed.
  let originX = m.positionX
  let originY = m.positionY - 32.0'f32
  var dx = float32(farmerX) - originX
  var dy = float32(farmerY) - originY
  let length = sqrt(dx * dx + dy * dy)
  if length <= 0.0'f32:
    return
  dx = dx / length * float32(speed)
  dy = dy / length * float32(speed)
  projectiles.add MonsterProjectile(
    kind: mpkBasic, x: originX, y: originY, vx: dx, vy: dy,
    damage: damage, maxDistance: float32(maxDistance),
    height: float32(height), alive: true)

type VolcanoTick* = object
  ## Gameplay events one AI step produced. The host reacts to them with
  ## existing systems (farmer damage, bomb explosion, drops).
  exploded*: bool        ## HotHead fuse expired: drop the bomb
  fired*: bool           ## LavaLurk launched a fireball

proc updateVolcanoMonsterAI*(m: var VolcanoMonsterState, dtMs,
                             farmerX, farmerY: int, layout: VolcanoLayout,
                             rng: var CompatRandom,
                             projectiles: var seq[MonsterProjectile]):
                               VolcanoTick =
  ## One fixed-step behaviour tick for a Volcano monster. Faithful to each
  ## class's behaviorAtGameTick; presentation-only animation is skipped.
  if m.dead or m.health <= 0:
    return
  m.animMs += dtMs
  if m.invincibleMs > 0:
    m.invincibleMs = max(0, m.invincibleMs - dtMs)
  if m.stunMs > 0:
    # Frozen monsters skip their behaviour while the stun lasts
    # (DebuffingProjectile.cs:139-164 sets the freeze debuff).
    m.stunMs = max(0, m.stunMs - dtMs)
    return
  case m.kind
  of vmLavaLurk:
    # LavaLurk.behaviorAtGameTick (LavaLurk.cs:259-399).
    if m.stateTimerMs > 0:
      m.stateTimerMs = max(0, m.stateTimerMs - dtMs)
    case m.lurkState
    of vlsSubmerged:
      m.swimSpeed = 2
      if m.stateTimerMs == 0:
        m.lurkState = vlsLurking
        m.stateTimerMs = 1000
    of vlsLurking:
      m.swimSpeed = 1
      if m.stateTimerMs == 0:
        if m.targetInRange(farmerX, farmerY):
          m.lurkState = vlsEmerged
          m.stateTimerMs = 1000
          m.swimSpeed = 0
        else:
          m.lurkState = vlsDiving
          m.stateTimerMs = 1000
    of vlsEmerged:
      if m.stateTimerMs == 0:
        m.lurkState = vlsFiring
        m.stateTimerMs = 1000
        m.fireTimerMs = LavaLurkFireballMs
    of vlsFiring:
      if m.stateTimerMs == 0:
        m.lurkState = vlsDiving
        m.stateTimerMs = 1000
      if m.fireTimerMs > 0:
        m.fireTimerMs -= dtMs
        if m.fireTimerMs <= 0:
          m.fireTimerMs = LavaLurkFireballMs
          m.shootVolcanoProjectile(farmerX, farmerY, projectiles,
                                   LavaLurkFireballDamage,
                                   LavaLurkFireballSpeed)
          result.fired = true
    of vlsDiving:
      if m.stateTimerMs == 0:
        m.lurkState = vlsSubmerged
        m.stateTimerMs = int(3000.0 + rng.nextDouble() * 2000.0)
        m.approachFarmer = not m.approachFarmer
        m.velocityX = if rng.nextInt(2) != 1: 1 else: -1
        m.velocityY = if rng.nextInt(2) != 1: 1 else: -1
    m.submerged = m.lurkState == vlsSubmerged
    # Steering toward the farmer while approachFarmer (LavaLurk.cs:352-372).
    if m.approachFarmer:
      let tileX = int(m.positionX) div 64
      let tileY = int(m.positionY) div 64
      let farmerTileX = farmerX div 64
      let farmerTileY = farmerY div 64
      if tileX > farmerTileX: m.velocityX = -1
      elif tileX < farmerTileX: m.velocityX = 1
      if tileY > farmerTileY: m.velocityY = -1
      elif tileY < farmerTileY: m.velocityY = 1
    # Swim with lava collision (LavaLurk.cs:373-398).
    if m.velocityX != 0 or m.velocityY != 0:
      var nextX = m.positionX + float32(m.velocityX * m.swimSpeed)
      if not checkInLava(layout, nextX, m.positionY):
        m.velocityX = -m.velocityX
        nextX = m.positionX + float32(m.velocityX * m.swimSpeed)
      var nextY = m.positionY + float32(m.velocityY * m.swimSpeed)
      if not checkInLava(layout, nextX, nextY):
        m.velocityY = -m.velocityY
        nextY = m.positionY + float32(m.velocityY * m.swimSpeed)
      m.positionX = nextX
      m.positionY = nextY
  of vmHotHead:
    # HotHead.cs:52-67: the fuse ticks, then MetalHead's chase continues.
    # The bomb itself drops when the fuse reaches zero.
    if m.hotHeadFuseMs >= 0:
      m.hotHeadFuseMs -= dtMs
      if m.hotHeadFuseMs <= 0:
        m.hotHeadFuseMs = 0
        m.health = -9999
        m.dead = true
        result.exploded = true
        return
    m.moveTowardFarmer(farmerX, farmerY, dtMs,
                       speedOverride = (if m.angry: 5 else: -1))
  of vmTigerSlime:
    # GreenSlime.behaviorAtGameTick (GreenSlime.cs:972-1030): 800 ms wind-up,
    # then a jump away from the farmer (negated and halved), decaying.
    if m.jumpTimerMs > 0:
      m.jumpTimerMs -= dtMs
      if m.jumpTimerMs <= 0:
        let away = volcanoAwayVector(rng, m, farmerX, farmerY)
        m.velocityX = int(-away.x / 2.0'f32)
        m.velocityY = int(-away.y / 2.0'f32)
        m.jumpTimerMs = TigerSlimeJumpMs
    m.positionX += float32(m.velocityX) * float32(dtMs) / 16.0'f32
    m.positionY += float32(m.velocityY) * float32(dtMs) / 16.0'f32
    m.velocityX = int(float32(m.velocityX) * 0.92'f32)
    m.velocityY = int(float32(m.velocityY) * 0.92'f32)
  of vmSpiker:
    # Spiker.behaviorAtGameTick (Spiker.cs:97-160).
    if m.spikerMoveCheckMs > 0:
      m.spikerMoveCheckMs -= dtMs
    if m.spikerMoveCheckMs <= 0:
      m.spikerMoveCheckMs = 250
      let farmerTileX = farmerX div 64
      let farmerTileY = farmerY div 64
      let tileX = int(m.positionX) div 64
      let tileY = int(m.positionY) div 64
      if (m.spikerDirection == 0 or m.spikerDirection == 2) and
         abs(farmerTileX - tileX) <= 1:
        if m.spikerDirection == 0 and farmerY < int(m.positionY):
          m.spikerMoving = true
        if m.spikerDirection == 2 and farmerY > int(m.positionY):
          m.spikerMoving = true
      if (m.spikerDirection == 3 or m.spikerDirection == 1) and
         abs(farmerTileY - tileY) <= 1:
        if m.spikerDirection == 3 and farmerX < int(m.positionX):
          m.spikerMoving = true
        if m.spikerDirection == 1 and farmerX > int(m.positionX):
          m.spikerMoving = true
    if m.spikerMoving:
      var dx = 0
      var dy = 0
      case m.spikerDirection
      of 0: dy = -1
      of 2: dy = 1
      of 3: dx = -1
      of 1: dx = 1
      else: discard
      let step = m.speed * dtMs div 16
      let nextTileX = (int(m.positionX) + dx * step) div 64
      let nextTileY = (int(m.positionY) + dy * step) div 64
      if layout.pixelKindAt(nextTileX, nextTileY) == vpFloor:
        m.positionX += float32(dx * step)
        m.positionY += float32(dy * step)
      else:
        # Spiker.collide (Spiker.cs:70-86): reverse and wait 0.75 s.
        m.spikerMoving = false
        m.spikerDirection = (m.spikerDirection + 2) mod 4
        m.spikerMoveCheckMs = 750
    m.facing = 2
  of vmDwarvishSentry:
    # DwarvishSentry.behaviorAtGameTick (DwarvishSentry.cs:106-119).
    m.sentryPauseMs += dtMs
    if float32(m.sentryPauseMs) < 10000.0'f32:
      # setTrajectory(velocityToward(player, 1) * (1, -1)): the Y flip is
      # vanilla's own oddity and is kept.
      let c = m.volcanoMonsterCenter
      var dx = float32(farmerX - c.x)
      var dy = float32(-(farmerY - c.y))
      let length = sqrt(dx * dx + dy * dy)
      if length > 0:
        dx /= length
        dy /= length
        m.positionX += dx * float32(dtMs) / 16.0'f32
        m.positionY += dy * float32(dtMs) / 16.0'f32
    elif rng.nextDouble() < 0.01:
      m.sentryPauseMs = int(rng.nextInt(5000))
  of vmBat, vmRockCrab, vmDuggy:
    # Bat is a glider (Bat.cs:524-560); Rock Crab walks when its shell is off
    # and Duggy resurfaces next to the farmer. The port keeps the shared chase
    # for all three and leaves their per-class phases to sim/monster.
    m.moveTowardFarmer(farmerX, farmerY, dtMs)

proc hotHeadBombHits*(m: VolcanoMonsterState, farmerX, farmerY: int): bool =
  ## HotHead.DropBomb bombRadius 2 (HotHead.cs:86-97): the explosion reaches
  ## two tiles around the bomb tile.
  let bombX = int(m.positionX) div 64
  let bombY = int(m.positionY) div 64
  abs(farmerX div 64 - bombX) <= 2 and abs(farmerY div 64 - bombY) <= 2

proc hotHeadBombHitsMonster*(bomb, target: VolcanoMonsterState): bool =
  ## Same bombRadius 2 blast, measured against another monster's tile. The
  ## caller feeds the hit through takeVolcanoMonsterDamage(isBomb = true):
  ## Spiker returns -1 (Spiker.cs:92-95) and a submerged Lava Lurk ignores it
  ## (LavaLurk.cs:250-256), so both immunities fall out of the damage path.
  if target.dead:
    return false
  let bombX = int(bomb.positionX) div 64
  let bombY = int(bomb.positionY) div 64
  abs(int(target.positionX) div 64 - bombX) <= 2 and
    abs(int(target.positionY) div 64 - bombY) <= 2


proc volcanoMonsterExplosionDamage*(m: VolcanoMonsterState): int =
  ## HotHead.DropBomb (HotHead.cs:78-130): bombRadius 2, bombDamage is the
  ## monster's DamageToFarmer.
  if m.kind == vmHotHead: m.damageToFarmer else: 0

proc volcanoMonsterContactDamage*(m: VolcanoMonsterState,
                                  rng: var CompatRandom): int =
  ## Farmer.checkDamage range for a monster touch (Farmer.cs:7416-7441);
  ## the caller feeds this to combat.farmerTakeDamage for defense and the
  ## 1200 ms invulnerability window.
  if m.dead: return 0
  contactDamage(rng, m.damageToFarmer)

proc volcanoMonsterDeath*(m: VolcanoMonsterState, rng: var CompatRandom,
                          slimeHutchBuilt = false): VolcanoMonsterDeath =
  ## GameLocation.monsterDrop (GameLocation.cs:4485-4518) plus
  ## GameLocation.damageMonster's XP hand-off (:4900-4904). Negative ids are
  ## money debris: `Debris(Math.Abs(id), Next(1,4), ...)` (:4505-4508).
  ## Tiger Slime's extra drops come from GreenSlime.getExtraDropItems
  ## (GreenSlime.cs:736-767).
  result.xp = m.experience
  for id in m.drops:
    if id.startsWith("-"):
      var parsed = 0
      try:
        parsed = parseInt(id)
      except ValueError:
        parsed = 0
      if parsed != 0:
        result.drops.add MineLoot(kind: mlkMoney, itemId: "",
                                  count: int(rng.nextInt(1, 4)))
        continue
    result.drops.add MineLoot(kind: mlkObject, itemId: id, count: 1)
  if m.kind == vmTigerSlime:
    if rng.nextDouble() < 0.001:
      result.drops.add MineLoot(kind: mlkObject, itemId: "(H)91", count: 1)
    if rng.nextDouble() < 0.1:
      result.drops.add MineLoot(kind: mlkObject, itemId: "831", count: 1)
      while rng.nextBool():
        result.drops.add MineLoot(kind: mlkObject, itemId: "831", count: 1)
    elif rng.nextDouble() < 0.1:
      result.drops.add MineLoot(kind: mlkObject, itemId: "829", count: 1)
    elif rng.nextDouble() < 0.02:
      result.drops.add MineLoot(kind: mlkObject, itemId: "833", count: 1)
      while rng.nextBool():
        result.drops.add MineLoot(kind: mlkObject, itemId: "833", count: 1)
    elif rng.nextDouble() < 0.006:
      result.drops.add MineLoot(kind: mlkObject, itemId: "835", count: 1)
    if slimeHutchBuilt:
      # GreenSlime.cs:721-734: only a slime whose specialNumber is 1 rolls
      # the hutch drop; Tiger Slime's is 857.
      if m.specialNumber == 1:
        result.drops.add MineLoot(kind: mlkObject, itemId: "(O)857", count: 1)

proc hasId(ids: openArray[int], id: int): bool =
  for value in ids:
    if value == id:
      return true
  false

proc breakVolcanoStone*(stoneId: string, rng: var CompatRandom, level: int,
                        miningLevel = 0, luckLevel = 0, dailyLuck = 0.0,
                        professions: openArray[int] = [],
                        dwarfStatueBuffs: openArray[int] = [],
                        masteryMining = false):
    tuple[loot: seq[MineLoot], xp: int] =
  ## GameLocation.breakStone (GameLocation.cs:14884-15114) for the node ids
  ## the Volcano generator produces, falling back to the regular-mine drop
  ## code (sim/mines.rollStoneDrops) for every id it already handles.
  var id = stoneId
  if id == "44":                       # :14890-14893
    id = $(int(rng.nextInt(1, 8)) * 2)
  let miner = if hasId(professions, 18): 1 else: 0
  var extra = miner
  if hasId(dwarfStatueBuffs, 0):       # dwarfStatue_0
    inc extra
  let luckRoll = float64(luckLevel) / 100.0
  let miningRoll = float64(miningLevel) / 100.0
  template addLoot(lootId: string, lootCount: int) =
    if lootCount > 0:
      result.loot.add MineLoot(kind: mlkObject, itemId: lootId,
                               count: lootCount)
  template standard(itemId: string) =
    addLoot(itemId, extra + int(rng.nextInt(1, 4)) +
      (if rng.nextDouble() < luckRoll: 1 else: 0) +
      (if rng.nextDouble() < miningRoll: 1 else: 0))
  let masteryCount = if masteryMining: 2 else: 1
  var handled = true
  case id
  of "843", "844":                    # :14906-14912
    addLoot("848", extra + int(rng.nextInt(1, 3)) +
      (if rng.nextDouble() < luckRoll: 1 else: 0) +
      (if rng.nextDouble() < miningRoll / 2.0: 1 else: 0))
    result.xp = 12
  of "845", "846", "847", "668", "670": # :14984-15004
    standard("390")
    result.xp = 3
    if rng.nextDouble() < 0.08:
      addLoot("382", 1 + extra)
      result.xp = 4
  of "849", "751":                    # :15005-15013
    standard("378")
    result.xp = 5
  of "850", "290":                    # :15014-15022
    standard("380")
    result.xp = 12
  of "VolcanoCoalNode0", "VolcanoCoalNode1",
     "BasicCoalNode0", "BasicCoalNode1": # :15011-15017
    standard("382")
    result.xp = 10
  of "764", "VolcanoGoldNode":        # :15017-15023
    standard("384")
    result.xp = 18
  of "765":                           # :15023-15030
    standard("386")
    result.xp = 50
    if rng.nextDouble() < 0.035:
      addLoot("74", 1)
  of "819":                           # :14945-14950
    addLoot("749", 1)
    result.xp = 64
  of "8":                             # :14951-14957
    addLoot("66", masteryCount); result.xp = 16
  of "10":
    addLoot("68", masteryCount); result.xp = 16
  of "12":
    addLoot("60", masteryCount); result.xp = 80
  of "14":
    addLoot("62", masteryCount); result.xp = 40
  of "6":
    addLoot("70", masteryCount); result.xp = 40
  of "4":
    addLoot("64", masteryCount); result.xp = 80
  of "2":
    addLoot("72", masteryCount); result.xp = 150
  else:
    handled = false
  if not handled:
    return mines.rollStoneDrops(rng, id, level, miningLevel, luckLevel,
                                dailyLuck, professions, dwarfStatueBuffs)
  # Geologist (19) duplication (:15064-15100). None of the ids above is a gem
  # stone, but vanilla still draws the NextBool whenever the profession is
  # owned, so the shared stream advances here too.
  if hasId(professions, 19):
    discard rng.nextBool()

proc breakVolcanoObject*(floor: var VolcanoFloor, x, y: int,
                         rng: var CompatRandom, daysPlayed = 0,
                         miningLevel = 0, luckLevel = 0, dailyLuck = 0.0,
                         professions: openArray[int] = [],
                         dwarfStatueBuffs: openArray[int] = [],
                         masteryMining = false): VolcanoBreakResult =
  ## Pickaxe/bomb on one generated Volcano object. Stones and ore use
  ## breakStone; barrels use BreakableContainer's "174" case; loose items are
  ## just picked up.
  var index = -1
  for i, obj in floor.entities.objects:
    if obj.x == x and obj.y == y:
      index = i
      break
  if index < 0:
    return
  let obj = floor.entities.objects[index]
  floor.entities.objects.delete(index)
  result.broke = true
  result.itemId = obj.id
  case obj.kind
  of vokBarrel:
    let barrel = rollVolcanoBarrelLoot(x, y, daysPlayed,
                                      wellLevel5 = floor.state.level ==
                                                   VolcanoWellLevel)
    result.loot = barrel.loot
    result.spawnDwarvishSentry = barrel.spawnDwarvishSentry
    result.requestLimitedNuts = barrel.requestLimitedNuts
    result.special851Quality2 = barrel.special851Quality2
  of vokItem:
    result.loot.add MineLoot(kind: mlkObject, itemId: "851", count: 1)
  of vokStone, vokOre:
    let drops = breakVolcanoStone(obj.id, rng, floor.state.level,
                                  miningLevel, luckLevel, dailyLuck,
                                  professions, dwarfStatueBuffs, masteryMining)
    result.loot = drops.loot
    result.xp = drops.xp
  of vokPlant:
    discard

# ---------------------------------------------------------------------------
# Floor transitions and lava passability
# ---------------------------------------------------------------------------

proc volcanoNextLevel*(level: int): Option[int] =
  ## Warp target of a floor's exit stairs (:699-735): the next floor, or the
  ## Caldera after level 9 (VolcanoCalderaLevel).
  if level >= VolcanoCalderaLevel: none(int) else: some(level + 1)

proc volcanoPreviousLevel*(level: int): Option[int] =
  ## Warp target of a floor's entrance stairs; level 0 goes back to IslandNorth.
  if level <= 0: none(int) else: some(level - 1)

proc volcanoExitTarget*(level: int): string =
  ## Location name a floor's exit warp points at.
  if level >= VolcanoCalderaLevel: "Caldera" else: volcanoLevelName(level + 1)

proc volcanoEntryTarget*(level: int): string =
  ## Location name a floor's entrance warp points at.
  if level <= 0: "IslandNorth" else: volcanoLevelName(level - 1)

proc volcanoLavaIsPassable*(kind: VolcanoPixelKind, cooled: bool): bool =
  ## Lava is water collision (VolcanoDungeon.cs:750-763 sets "Water" on the
  ## tile) and only a cooled tile loses the water property (:198-224). There
  ## is no lava contact damage in vanilla: a farmer can never stand in it, so
  ## nothing is invented here. Damage comes from monsters and Hot Head bombs.
  kind != vpLava or cooled
