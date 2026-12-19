## Host visual harness for the Farm scene. It loads the same converted map,
## content, save, and SDVTEX1 textures as the PS3 build, builds the exact quad
## list, and rasterizes it to a PPM for inspection.

import std/[options, os, strformat, strutils]
import stardew_ps3/[save_xml]
import stardew_ps3/content/data
import stardew_ps3/content/map as sdvmap
import stardew_ps3/content/mine_data
import stardew_ps3/render/[mine_view, scene, texture]
import stardew_ps3/sim/[calendar, mines, model, world as sdvworld]

type
  Image = object
    width, height: int
    rgb: seq[uint8]

proc newImage(width, height: int): Image =
  Image(width: width, height: height, rgb: newSeq[uint8](width * height * 3))

proc blendPixel(image: var Image, x, y: int,
                r, g, b, a: uint8) =
  if x < 0 or y < 0 or x >= image.width or y >= image.height or a == 0:
    return
  let offset = (y * image.width + x) * 3
  let alpha = int(a)
  let inverse = 255 - alpha
  image.rgb[offset] = uint8((int(r) * alpha + int(image.rgb[offset]) * inverse) div 255)
  image.rgb[offset + 1] = uint8((int(g) * alpha + int(image.rgb[offset + 1]) * inverse) div 255)
  image.rgb[offset + 2] = uint8((int(b) * alpha + int(image.rgb[offset + 2]) * inverse) div 255)

proc fillPixel(image: var Image, x, y: int, color: uint32) =
  let a = uint8((color shr 24) and 0xff)
  let r = uint8((color shr 16) and 0xff)
  let g = uint8((color shr 8) and 0xff)
  let b = uint8(color and 0xff)
  image.blendPixel(x, y, r, g, b, a)

proc rgbaFor(quad: SceneQuad): tuple[r, g, b, a: uint32] =
  ((quad.color shr 16) and 0xff, (quad.color shr 8) and 0xff,
   quad.color and 0xff, (quad.color shr 24) and 0xff)

proc rasterize(view: FarmView, width, height: int): Image =
  result = newImage(width, height)
  for quad in view.quads:
    if quad.kind in {quadFill, quadBlend}:
      let colour = rgbaFor(quad)
      for y in max(0, quad.dstY) ..< min(height, quad.dstY + quad.dstH):
        for x in max(0, quad.dstX) ..< min(width, quad.dstX + quad.dstW):
          result.blendPixel(x, y, uint8(colour.r), uint8(colour.g),
                            uint8(colour.b), uint8(colour.a))
      continue
    if quad.slot < 0 or quad.slot >= view.bank.len:
      continue
    let texture = view.bank[quad.slot]
    if texture.width <= 0:
      continue
    for y in max(0, quad.dstY) ..< min(height, quad.dstY + quad.dstH):
      let v = (y - quad.dstY) * quad.srcH div quad.dstH
      for x in max(0, quad.dstX) ..< min(width, quad.dstX + quad.dstW):
        var u = (x - quad.dstX) * quad.srcW div quad.dstW
        if quad.flipX:
          u = quad.srcW - 1 - u
        var r, g, b, a: uint8
        texture.sampleRgba(quad.srcX + u, quad.srcY + v, r, g, b, a)
        if a < 128:
          continue
        let tintR = uint32((quad.color shr 16) and 0xff)
        let tintG = uint32((quad.color shr 8) and 0xff)
        let tintB = uint32(quad.color and 0xff)
        r = uint8(int(r) * int(tintR) div 255)
        g = uint8(int(g) * int(tintG) div 255)
        b = uint8(int(b) * int(tintB) div 255)
        if quad.alpha != 255:
          a = uint8(int(a) * int(quad.alpha) div 255)
        result.blendPixel(x, y, r, g, b, a)

proc writePpm(image: Image, path: string) =
  var data = "P6\n" & $image.width & " " & $image.height & "\n255\n"
  data.setLen(data.len + image.rgb.len)
  var cursor = data.len - image.rgb.len
  for value in image.rgb:
    data[cursor] = char(value)
    inc cursor
  writeFile(path, data)

proc usage() =
  stderr.writeLine "usage: farm_preview <save> <assets-dir> <out.ppm> [player-x player-y] [--house|--town|--busstop]"
  quit 2

when isMainModule:
  if paramCount() < 3:
    usage()
  let savePath = paramStr(1)
  let assetDirectory = paramStr(2)
  let outputPath = paramStr(3)
  var house = false
  var town = false
  var busStop = false
  var mine = false
  var mineLevel = 5
  var festival = false
  var coords: seq[string]
  for i in 4 .. paramCount():
    case paramStr(i)
    of "--house": house = true
    of "--town": town = true
    of "--busstop": busStop = true
    of "--mine": mine = true
    of "--festival": festival = true
    else:
      if paramStr(i).startsWith("--mine-level="):
        mineLevel = parseInt(paramStr(i).split('=')[1])
      else:
        coords.add paramStr(i)
  let mapName =
    if mine: "Mine"
    elif festival: "Town-Christmas"
    elif house: "FarmHouse"
    elif town: "Town"
    elif busStop: "BusStop"
    else: "Farm"
  let outdoorFarm = not house and not town and not busStop and not mine and not festival

  var save = loadSaveXml(readFile(savePath))
  let map = loadMap(assetDirectory & "/maps/" & mapName & ".json")
  let content = loadContent(assetDirectory & "/data")
  var world = newFarmWorld(map, save.state, content, 12345)
  if coords.len >= 2:
    world.state.farmer.positionX = float32(parseFloat(coords[0]))
    world.state.farmer.positionY = float32(parseFloat(coords[1]))
  elif house:
    world.state.farmer.positionX =
      float32(save.state.farmer.lastSleepPointX * 64)
    world.state.farmer.positionY =
      float32(save.state.farmer.lastSleepPointY * 64)
  elif town:
    world.state.farmer.positionX = 0
    world.state.farmer.positionY = 54 * 64
  elif busStop:
    world.state.farmer.positionX = 11 * 64
    world.state.farmer.positionY = 23 * 64
  elif mine:
    world.state.farmer.positionX = 18 * 64
    world.state.farmer.positionY = 13 * 64
  elif festival:
    # The winter25 set-up header: farmer 12 54 1.
    world.state.farmer.positionX = 12 * 64
    world.state.farmer.positionY = 54 * 64
    world.state.farmer.facing = 1
  if world.state.farmer.positionX <= 0 or world.state.farmer.positionY <= 0:
    world.state.farmer.positionX = 576
    world.state.farmer.positionY = 608

  var view = loadFarmView(assetDirectory, map, indoor = house or mine,
                          farmer = world.state.farmer,
                          mapSlotStart = (if festival: 1
                                          elif outdoorFarm or house: 2
                                          else: 1),
                          loadFarmTextures = outdoorFarm or house,
                          season = (if house or mine: ""
                                    elif festival: "winter"
                                    else: seasonName(save.state.date.season)),
                          npcSlotOverride = (if festival: FestivalNpcSlot else: -1))
  if view.error.len > 0:
    stderr.writeLine "asset error: ", view.error

  if mine:
    let floor = createMineFloorForMap(mineLevel, map, uint32(world.state.daysPlayed),
                                      world.state.uniqueIdForThisGame,
                                      0, effectiveDailyLuck(world.state))
    view.buildMineScene(map, floor, world.state.farmer)
    echo &"mine level {floor.level} area {floor.area} layout {floor.layout}: " &
      &"{floor.objects.len} objects, {floor.stonesLeft} stones, " &
      &"ladder {floor.ladder.isSome}"
  else:
    view.buildFarmScene(world, showFarmFeatures = outdoorFarm,
                        showBuildings = outdoorFarm,
                        showFurniture = house,
                        showHud = not festival)
  let image = view.rasterize(1280, 720)
  image.writePpm(outputPath)
  var sprites = 0
  for quad in view.quads:
    if quad.kind == quadSprite:
      inc sprites
  echo &"save {save.state.farmer.name}: {save.state.farmer.inventory.slots.len} slots, {save.state.farm.terrain.len} dirt"
  echo &"player {world.state.farmer.positionX:.0f},{world.state.farmer.positionY:.0f} facing {world.state.farmer.facing}"
  echo &"camera {view.cameraX},{view.cameraY}, quads {view.quads.len} ({sprites} sprites)"
  for i in 0 ..< view.bank.len:
    if view.bank[i].width > 0:
      echo &"slot {i}: {view.bank[i].width}x{view.bank[i].height}"
  echo &"wrote {outputPath}"
