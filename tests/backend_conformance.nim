## Backend conformance on the REAL game command streams: title, HUD and
## GameMenu. The streams come from the same views tests/rhi_golden pins
## (91 / 39 / 159 commands at this HEAD), but they are submitted through the
## Vulkan offscreen backend and compared pixel by pixel against the contract
## oracle (bones_rhi tests/ref_raster.nim).
##
## Run on the host, no DISPLAY:
##
##   nim c -r --hints:off --warnings:off --path:src \
##     --path:../bones_rhi/tests --path:../bones_rhi/src \
##     -d:bonesRhiVulkan -d:release --opt:speed \
##     --nimcache:/tmp/opencode/nimcache-vkconf \
##     -o:/tmp/opencode/vkconf tests/backend_conformance.nim
##
## Expected: title 91 / hud 39 / menu 159 commands, geometry match and max
## channel diff <= 1 in every scene.
##
## The C files are the same set buildlinuxvk links (device.c + stream.c +
## present.c + src/ui.c, -lvulkan). Override the bones_rhi checkout with
## -d:BonesRhiRoot=/abs/path if it is not the sibling ../bones_rhi.
##
## Two details are deliberate, do not "simplify" them back:
##   * The oracle samples interpolated UVs in float64. Snapping them to int32
##     first (the old ref_raster behaviour) picks the previous texel whenever
##     the coordinate is within one 16.16 unit of a texel boundary, while the
##     GPU keeps the fraction; that produced thousands of false divergences.
##   * Atlases use the real staged dimensions (TitleButtons 400x655,
##     Clouds 512x1002, Cursors 704x2256, Objects 384x624), not the synthetic
##     fixtures rhi_golden uses for its UV pins. A different size can put a
##     2x upscale exactly on a NEAREST tie (e.g. coord 47.0), which is
##     implementation-defined; the device dimensions avoid that ambiguity
##     instead of masking it.
##
## Policy (docs/RHI_CONTRACT.md): the painted geometry must match exactly and
## colour may differ by at most 1 per channel (GPU blend rounding). Anything
## above that is reported with the first divergent pixel and the command that
## painted it last.

import std/[options, strutils]

import bones_rhi
import text
import ref_raster as oracle

import stardew_ps3/render/[font, hud_view, menu_view, texture, title_view]
import stardew_ps3/sim/items
import stardew_ps3/ui/[game_menu, hud]

const
  BonesRhiRoot {.strdefine.} = "../bones_rhi"

{.compile: BonesRhiRoot & "/src/vk/device.c".}
{.compile: BonesRhiRoot & "/src/vk/stream.c".}
{.compile: BonesRhiRoot & "/src/vk/present.c".}
{.compile: BonesRhiRoot & "/src/ui.c".}
{.passL: "-lvulkan -lm".}

const
  ScreenW = 1280
  ScreenH = 720
  CursorsSlot = 9
  ObjectsSlot = 7
  TitleButtonsSlot = 12
  CloudsSlot = 13
  Clear = 0xFF000000'u32
  ArenaSize = 16 * 1024 * 1024

type
  SlotTexture = object
    slot*: int
    width*, height*: int
    words*: seq[uint32]   ## 0xAARRGGBB, the upload format of every backend

  Scene = object
    name*: string
    cmds*: seq[RhiCmd]
    textures*: seq[SlotTexture]

proc bvkReadPixels(dst: pointer, outW, outH: ptr cint): cint
  {.importc: "bvk_read_pixels", cdecl.}
proc bvkReady(): cint {.importc: "bvk_ready", cdecl.}

# --- fixtures shared with tests/rhi_golden.nim -----------------------------

proc fixtureFont(atlasY: int): RhiFont =
  ## Every printable ASCII codepoint in an 8x10 cell with an 8 px advance.
  ## Kept identical to the golden suite so the command counts are the pinned
  ## 91 / 39 / 167, not a different layout.
  result = RhiFont(atlasSlot: FontSlot, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: 12, ascent: 10)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * 10),
      w: 8, h: 10, xOffset: 0, yOffset: 2, xAdvance: 8)

proc fixtureAtlasWords(): seq[uint32] =
  ## Deterministic opaque content. The golden suite uses an all-zero atlas,
  ## which would make every text quad invisible and hide backend differences;
  ## the metrics stay the same, only the sampled texels become meaningful.
  result = newSeq[uint32](128 * 400)
  for y in 0 ..< 400:
    for x in 0 ..< 128:
      let r = uint32((x * 3 + y * 5 + 17) and 0xFF)
      let g = uint32((x * 7 + y * 11 + 71) and 0xFF)
      let b = uint32((x * 13 + y * 2 + 129) and 0xFF)
      result[y * 128 + x] = 0xFF000000'u32 or (r shl 16) or (g shl 8) or b

proc installFixtureFonts() =
  ## beginText uploads this shared atlas to FontSlot. Build the RGBA8 bytes
  ## the game Texture needs from the same words the oracle samples.
  let words = fixtureAtlasWords()
  var rgba = newSeq[uint8](128 * 400 * 4)
  for i in 0 ..< words.len:
    let w = words[i]
    rgba[i * 4 + 0] = uint8((w shr 16) and 0xFF)
    rgba[i * 4 + 1] = uint8((w shr 8) and 0xFF)
    rgba[i * 4 + 2] = uint8(w and 0xFF)
    rgba[i * 4 + 3] = uint8((w shr 24) and 0xFF)
  let atlas = texture.Texture(width: 128, height: 400, rgba: rgba)
  installFont(fontSmall, fixtureFont(atlasY = 272), atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0), atlas)

proc patternWords(width, height: int): seq[uint32] =
  ## Opaque, position-dependent content so nearest sampling differences show.
  result = newSeq[uint32](width * height)
  for y in 0 ..< height:
    for x in 0 ..< width:
      let r = uint32((x * 5 + y * 3 + 11) and 0xFF)
      let g = uint32((x * 2 + y * 7 + 43) and 0xFF)
      let b = uint32((x * 11 + y * 13 + 97) and 0xFF)
      result[y * width + x] = 0xFF000000'u32 or (r shl 16) or (g shl 8) or b

proc tex(slot, width, height: int): SlotTexture =
  SlotTexture(slot: slot, width: width, height: height,
              words: patternWords(width, height))

# --- the three real scenes -------------------------------------------------

proc titleAtRest(): TitleView =
  TitleView(
    screenWidth: ScreenW, screenHeight: ScreenH, selected: 0,
    # Real staged atlas sizes, not the synthetic fixtures rhi_golden uses for
    # its UV pins: these are the dimensions the game binds on device.
    titleButtons: TitleAtlas(slot: TitleButtonsSlot, width: 400, height: 655),
    clouds: TitleAtlas(slot: CloudsSlot, width: 512, height: 1002),
    cursors: TitleAtlas(slot: CursorsSlot, width: 704, height: 2256),
    viewportY: -1000, logoSwipe: 1.0, buttonsDX: 1.0, ready: true,
    whiteAlpha: 0, cloudPhaseMs: 5000)

proc hudState(timePassing = true): HudViewState =
  HudViewState(
    screenWidth: ScreenW, screenHeight: ScreenH,
    cursorsSlot: CursorsSlot, cursorsTexW: 704, cursorsTexH: 2256,
    timeOfDay: 600, day: 1, season: 0, money: 500,
    stamina: 270, maxStamina: 270, raining: false,
    timePassing: timePassing, machinePrompt: "", machineNoticeTicks: 0,
    volumeHudTicks: 0)

proc menuView(): GameMenuView =
  var inv = initInventory(36)
  inv.slots[0] = some(initItemStack("Object", "24", stack = 3))
  GameMenuView(
    open: true, screenWidth: ScreenW, screenHeight: ScreenH,
    tab: gmInventory, selected: 0, notice: "", noticeTicks: 0,
    inventory: inv, held: none(ItemStack),
    objects: MenuIconTex(slot: ObjectsSlot, width: 384, height: 624))

proc buildScenes(): seq[Scene] =
  var buffer = newSeq[RhiCmd](RhiMaxCommands)

  let titleCount = int(drawTitle(addr buffer[0], 0, cint(buffer.len),
                                 titleAtRest()))
  result.add Scene(name: "title at rest", cmds: buffer[0 ..< titleCount],
    textures: @[tex(CursorsSlot, 704, 2256),
                tex(TitleButtonsSlot, 400, 655),
                tex(CloudsSlot, 512, 1002)])

  var cache = HudClockCache()
  let hudCount = int(drawHud(addr buffer[0], 0, cint(buffer.len),
                             hudState(), cache))
  result.add Scene(name: "hud clock and stamina", cmds: buffer[0 ..< hudCount],
    textures: @[tex(CursorsSlot, 704, 2256)])

  let menuCount = int(drawGameMenu(addr buffer[0], 0, cint(buffer.len),
                                   menuView()))
  result.add Scene(name: "game menu inventory", cmds: buffer[0 ..< menuCount],
    textures: @[tex(ObjectsSlot, 384, 624)])

# --- comparison ------------------------------------------------------------

proc kindName(kind: uint32): string =
  case rhiKind(kind)
  of RhiKindFillRect: "fill"
  of RhiKindBlendRect: "blend"
  of RhiKindTexturedQuad: "textured"
  of RhiKindTexturedQuadUi: "cutout"
  of RhiKindTexturedQuadAlpha: "textured-alpha"
  else: "kind-" & $rhiKind(kind)

proc commandAt(cmds: seq[RhiCmd], x, y: int): int =
  ## Last command whose rect covers the pixel under the clip state active when
  ## it was submitted. Used to name the command behind a divergent pixel.
  var cx, cy, cw, ch = 0
  cw = ScreenW
  ch = ScreenH
  result = -1
  for i, c in cmds:
    case rhiKind(c.kind)
    of RhiKindSetClip:
      cx = int(c.x); cy = int(c.y)
      cw = int(c.w); ch = int(c.h)
    of RhiKindResetClip:
      cx = 0; cy = 0; cw = ScreenW; ch = ScreenH
    else:
      let x0 = max(int(c.x), cx)
      let y0 = max(int(c.y), cy)
      let x1 = min(int(c.x) + int(c.w), cx + cw)
      let y1 = min(int(c.y) + int(c.h), cy + ch)
      if x >= x0 and x < x1 and y >= y0 and y < y1:
        result = i

proc channelDiff(a, b: uint32): int =
  for shift in [16, 8, 0]:
    let d = abs(int((a shr shift) and 0xFF) - int((b shr shift) and 0xFF))
    if d > result: result = d

proc setupVulkan() =
  let arena = alloc0(ArenaSize)
  doAssert arena != nil, "host arena allocation failed"
  doAssert rhiInit(ScreenW, ScreenH, arena, ArenaSize),
    "rhiInit failed (err " & $ord(rhiLastError()) & ")"
  doAssert rhiAddFramebuffer(0, ScreenW, ScreenH), "framebuffer 0 failed"

proc renderScene(scene: Scene): oracle.Framebuffer =
  for t in scene.textures:
    doAssert t.words.len == t.width * t.height
    doAssert rhiSetTextureSlot(t.slot, t.width, t.height,
                               addr t.words[0]),
      "texture upload failed for slot " & $t.slot

  rhiClear(Clear and 0x00FFFFFF'u32)
  rhiBeginFrame()
  let drawn = rhiDraw(addr scene.cmds[0], scene.cmds.len)
  doAssert drawn == scene.cmds.len,
    "backend accepted " & $drawn & " of " & $scene.cmds.len & " commands"
  doAssert rhiPresent(0), "rhiPresent failed"

  result = oracle.initFramebuffer(ScreenW, ScreenH, Clear)
  var w, h: cint
  doAssert bvkReadPixels(addr result.pixels[0], addr w, addr h) == 1,
    "bvk_read_pixels failed"
  doAssert int(w) == ScreenW and int(h) == ScreenH,
    "readback " & $w & "x" & $h & ", expected " & $ScreenW & "x" & $ScreenH
  # The device reads back RGBA8 bytes; the oracle stores 0xAARRGGBB words.
  for i in 0 ..< result.pixels.len:
    result.pixels[i] = oracle.rgbaToArgb(result.pixels[i]) and 0x00FFFFFF'u32

proc oracleTextures(scene: Scene): seq[oracle.Texture] =
  ## Slot-indexed, like the backend's texture unit: index 0..14, empty entries
  ## stay width 0 and sample as zero (the oracle skips them the same way an
  ## unbound backend slot samples nothing).
  result = newSeq[oracle.Texture](RhiTextureSlots)
  for t in scene.textures:
    result[t.slot] = oracle.initTexture(t.width, t.height, t.words)
  # FontSlot is uploaded by beginText from the same words; give the oracle the
  # matching atlas. (It is not re-bound here, so the backend keeps what the
  # view uploaded.)
  result[FontSlot] = oracle.initTexture(128, 400, fixtureAtlasWords())

proc truncatingIndex(c: RhiCmd, texW, texH, px, py: int): tuple[x, y: int] =
  ## The 16.16-truncating mapping used by the current ref_raster: float64 pixel
  ## centre, truncate to int32, then integer divide to a texel.
  let t = (float64(px - c.x) + 0.5) / float64(c.w)
  let s = (float64(py - c.y) + 0.5) / float64(c.h)
  let u = int32(float64(c.u0) + float64(c.u1 - c.u0) * t)
  let v = int32(float64(c.v0) + float64(c.v1 - c.v0) * s)
  (clamp(int((int64(u) * int64(texW)) div 65536), 0, texW - 1),
   clamp(int((int64(v) * int64(texH)) div 65536), 0, texH - 1))

proc fractionalIndex(c: RhiCmd, texW, texH, px, py: int): tuple[x, y: int] =
  ## The GPU path: normalized UVs interpolated in float32 at the pixel centre,
  ## keeping the fraction (no 16.16 truncation). Used only to explain a
  ## boundary flip, never to replace the oracle.
  let t = (float32(px - c.x) + 0.5'f32) / float32(c.w)
  let s = (float32(py - c.y) + 0.5'f32) / float32(c.h)
  let u = (float32(c.u0) + float32(c.u1 - c.u0) * t) / 65536'f32
  let v = (float32(c.v0) + float32(c.v1 - c.v0) * s) / 65536'f32
  (clamp(int(u * float32(texW)), 0, texW - 1),
   clamp(int(v * float32(texH)), 0, texH - 1))

proc compare(scene: Scene): tuple[ok: bool, diff: int] =
  let texs = scene.oracleTextures
  for i, c in scene.cmds:
    case rhiKind(c.kind)
    of RhiKindTexturedQuad, RhiKindTexturedQuadUi, RhiKindTexturedQuadAlpha:
      let slot = rhiCmdSlot(c.kind)
      doAssert slot >= 0 and slot < texs.len and texs[slot].width > 0,
        scene.name & " references unbound texture slot " & $slot &
        " at command " & $i
    else: discard
  let expected = oracle.rasterize(scene.cmds, texs, ScreenW, ScreenH, Clear)
  var exp = expected
  for i in 0 ..< exp.pixels.len:
    exp.pixels[i] = exp.pixels[i] and 0x00FFFFFF'u32
  var actual = renderScene(scene)

  let geo = oracle.geometryMatches(exp, actual, Clear and 0x00FFFFFF'u32)
  let diff = oracle.maxChannelDiff(exp, actual)

  var firstDiff = -1
  for i in 0 ..< exp.pixels.len:
    if exp.pixels[i] != actual.pixels[i]:
      firstDiff = i
      break

  echo scene.name, ": ", scene.cmds.len, " cmds, geometry ",
    (if geo: "match" else: "DIFF"), ", max channel diff ", diff

  if firstDiff >= 0:
    let x = firstDiff mod ScreenW
    let y = firstDiff div ScreenW
    let cmd = commandAt(scene.cmds, x, y)
    echo "  first differing pixel (", x, ", ", y, "): expected 0x",
      toHex(exp.pixels[firstDiff], 8), ", got 0x",
      toHex(actual.pixels[firstDiff], 8), ", channel diff ",
      channelDiff(exp.pixels[firstDiff], actual.pixels[firstDiff])
    if cmd >= 0:
      let c = scene.cmds[cmd]
      echo "  last command over that pixel: #", cmd, " ", kindName(c.kind),
        " slot ", rhiCmdSlot(c.kind), " rect (", c.x, ",", c.y, " ", c.w, "x",
        c.h, ") color 0x", toHex(c.color, 8)
    else:
      echo "  last command over that pixel: none (clear colour)"

  var over = 0
  var shown = 0
  for i in 0 ..< exp.pixels.len:
    let d = channelDiff(exp.pixels[i], actual.pixels[i])
    if d > 1:
      inc over
      if shown < 5:
        inc shown
        let x = i mod ScreenW
        let y = i div ScreenW
        let cmd = commandAt(scene.cmds, x, y)
        echo "  over tolerance (", x, ", ", y, "): expected 0x",
          toHex(exp.pixels[i], 8), ", got 0x", toHex(actual.pixels[i], 8),
          ", diff ", d, ", cmd #", cmd
        if cmd >= 0:
          let c = scene.cmds[cmd]
          let slot = rhiCmdSlot(c.kind)
          if slot >= 0 and slot < texs.len and texs[slot].width > 0:
            let o = truncatingIndex(c, texs[slot].width, texs[slot].height, x, y)
            let f = fractionalIndex(c, texs[slot].width, texs[slot].height, x, y)
            echo "    texel trunc16.16 (", o.x, ",", o.y, ") fractional (",
              f.x, ",", f.y, ") src rect (", c.u0, ",", c.v0, " ",
              c.u1, "x", c.v1, ")"
  if over > 0:
    echo "  pixels over tolerance: ", over, " of ", exp.pixels.len

  result = (ok: geo and diff <= 1, diff: diff)

when isMainModule:
  installFixtureFonts()
  setupVulkan()
  if bvkReady() == 0:
    echo "backend_conformance: SKIP (Vulkan device not ready: ",
      rhiLastError(), ")"
    quit(0)

  let scenes = buildScenes()
  # Counts mirror tests/rhi_golden.nim at the time of writing (91 / 39 / 159
  # after the tab strip moved to SmallFont). They are printed rather than
  # asserted so a view-side change does not masquerade as a backend failure.
  echo "streams: title ", scenes[0].cmds.len, ", hud ", scenes[1].cmds.len,
       ", menu ", scenes[2].cmds.len
  for i, scene in scenes:
    doAssert scene.cmds.len > 0, scene.name & " emitted no commands"

  var failures: seq[string]
  var worst = 0
  for scene in scenes:
    let check = compare(scene)
    if check.diff > worst: worst = check.diff
    if not check.ok:
      failures.add scene.name

  rhiShutdown()
  echo "backend_conformance: ", scenes.len, " game scenes, max channel diff ",
    worst, (if failures.len == 0: ", all match" else: ", DIVERGED: " &
            failures.join(", "))
  quit(if failures.len == 0: 0 else: 1)
