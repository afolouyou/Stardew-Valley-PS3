## Headless Linux host: the same simulation/save/clock core the PS3 entry point
## drives, without a pad, sysutil or a window.
##
## The renderer and audio backends are bones_rhi's null backend
## (-d:bonesRhiNull) and bones_audio's null backend (-d:bonesAudioNull); this
## entry point only initialises them so the headless link is exercised.
## Nothing is drawn and no input is read.
##
## Usage:
##   build/linux/sdv_linux --frames 600 --save /tmp/sdv/save.xml \
##     --assets build/ps3/run/assets --expect-identical
##
## Exit codes: 0 = frames ran and (when requested) the save round-tripped
## byte-for-byte; 1 = bad arguments, missing assets/save, or a changed save
## under --expect-identical.

import std/[algorithm, options, os, sets, strutils, tables]
import bones_rhi
import stardew_ps3/[fileio, save_xml]
import stardew_ps3/content/[data, map]
import stardew_ps3/render/[fishing_view, font, hud_view, menu_draw, menu_layout, menu_view, scene, texture, title_view]
import stardew_ps3/host/[locations, services]
import stardew_ps3/platform/[audio, linux]
import stardew_ps3/platform/services as platform_services
import stardew_ps3/sim/[calendar, fishing, items, model, music_director, shop,
                        types, world]
import stardew_ps3/ui/[game_menu, layout, shop_page, shop_session, title, ui_scale]
import stardew_ps3/render/shop_view

const
  DefaultFrames = 600
  DefaultHostWidth = 1280
  DefaultHostHeight = 720
  ## --size bounds. bones_rhi refuses to init when the device
  ## maxImageDimension2D is below 4096 (BVK_MAX_DIM), so 4096 is the ceiling.
  ## 16 is only the friendly alignment (texture pitch): Vulkan does not
  ## require it for a render target, and 1920x1080 (1080 = 67.5 * 16) is a
  ## supported size, so a non-multiple is a warning, not an error.
  HostSizeAlign = 16
  HostMinDimension = 64
  HostMaxDimension = 4096
var
  ## Effective render target, window and UI layout size. Headless runs keep
  ## 1280x720 for determinism; --window applies --size and follows resizes.
  hostWidth = DefaultHostWidth
  hostHeight = DefaultHostHeight
  ## Same texture slots as the console host: the world owns 0..11, the title
  ## takes 12/13 and the splash 14.
  TitleSlot = 13
  CloudsSlot = 12

proc usage() =
  stderr.writeLine "usage: sdv_linux [--frames N] [--render-frames N] [--ppm FILE] [--window] [--title] [--size WxH] [--menu-at N] [--clock HHMM] [--shop SHOP_ID] [--fishing] [--fish ID] [--fishing-hold N] [--pad-script SCRIPT] [--screenshot FILE.ppm] [--write-save] [--spawn] [--save FILE] [--assets DIR] [--expect-identical] [--verify-present]"
  stderr.writeLine "  defaults: frames=" & $DefaultFrames &
    ", assets resolved from SDV_ASSETS/XDG/./assets/build/ps3/run/assets"
  stderr.writeLine "  save resolved from SDV_SAVE/XDG/save.xml beside the assets"
  stderr.writeLine "  --render-frames/--window need the Vulkan build (buildlinuxvk)"
  stderr.writeLine "  --title starts on the title screen (window mode); New enters the world, Exit quits"
  stderr.writeLine "  --fishing opens the BobberBar minigame; --fishing-hold N holds Cross for N frames (offscreen PPM evidence)"

proc fnv1a64(s: string): uint64 =
  ## Stable content hash for the gate output (not persisted).
  result = 0xcbf29ce484222325'u64
  for ch in s:
    result = result xor uint64(ord(ch))
    result = result * 0x100000001b3'u64

const
  ## --pad-script pseudo-buttons for hot-plug: dispatch to sdv_sdl_test_pad_event.
  PadRemoved = -1
  PadAdded = -2
  PadUnknown = -1000

proc padButtonByName(name: string): int =
  ## SDL_GamepadButton values from SDL_gamepad.h, keyed by the names the
  ## --pad-script gate uses. Positional, so south is the bottom face button
  ## on every pad layout.
  case name
  of "south": 0
  of "east": 1
  of "west": 2
  of "north": 3
  of "back": 4
  of "start": 6
  of "l1": 9
  of "r1": 10
  of "dpad_up": 11
  of "dpad_down": 12
  of "dpad_left": 13
  of "dpad_right": 14
  of "removed": PadRemoved
  of "added": PadAdded
  else: PadUnknown

proc parseArgs(): tuple[frames, renderFrames, menuAt, clock: int,
                        save, assets, ppm, screenshot, shopId, fishId: string,
                        fishingHold: int,
                        padScript: seq[(int, int, bool)],
                        sizeW, sizeH: int,
                        expect, window, writeSave, spawn, showTitle,
                        verifyPresent, fishing: bool] =
  result = (DefaultFrames, 0, -1, 0, "", "", "build/linux/frame.ppm", "",
            "", "130", 0,
            @[], DefaultHostWidth, DefaultHostHeight,
            false, false, false, false, false, false, false)
  var i = 1
  while i <= paramCount():
    case paramStr(i)
    of "--frames":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      try:
        result.frames = parseInt(paramStr(i))
      except ValueError:
        usage(); quit 2
      if result.frames < 0:
        usage(); quit 2
    of "--render-frames":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      try:
        result.renderFrames = parseInt(paramStr(i))
      except ValueError:
        usage(); quit 2
      if result.renderFrames < 0:
        usage(); quit 2
    of "--ppm":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      result.ppm = paramStr(i)
    of "--save":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      result.save = paramStr(i)
    of "--assets":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      result.assets = paramStr(i)
    of "--expect-identical":
      result.expect = true
    of "--window":
      result.window = true
    of "--menu-at":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      try:
        result.menuAt = parseInt(paramStr(i))
      except ValueError:
        usage(); quit 2
    of "--screenshot":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      result.screenshot = paramStr(i)
    of "--clock":
      ## Test hook: start the game clock at HHMM instead of 6:00, so a short
      ## run can cross a music transition (e.g. 1950 -> 2000 at 1080).
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      try:
        result.clock = parseInt(paramStr(i))
      except ValueError:
        usage(); quit 2
      if result.clock < 600 or result.clock > 2600:
        stderr.writeLine "--clock must be between 600 and 2600"
        usage(); quit 2
    of "--write-save":
      result.writeSave = true
    of "--spawn":
      result.spawn = true
    of "--title":
      result.showTitle = true
    of "--verify-present":
      ## One-shot fidelity check: present the last frame through the capture
      ## path and compare it with the offscreen readback.
      result.verifyPresent = true
    of "--size":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      let parts = paramStr(i).toLowerAscii.split('x')
      var parsedW, parsedH: int
      try:
        if parts.len != 2:
          raise newException(ValueError, "not WxH")
        parsedW = parseInt(parts[0])
        parsedH = parseInt(parts[1])
      except ValueError:
        stderr.writeLine "invalid --size (expected WxH, e.g. 1920x1080)"
        usage(); quit 2
      if parsedW < HostMinDimension or parsedH < HostMinDimension or
         parsedW > HostMaxDimension or parsedH > HostMaxDimension:
        stderr.writeLine "--size must be within ", HostMinDimension, "..",
          HostMaxDimension, " on both axes"
        quit 2
      if parsedW mod HostSizeAlign != 0 or parsedH mod HostSizeAlign != 0:
        echo "size: warning: ", parsedW, "x", parsedH,
             " is not a multiple of ", HostSizeAlign,
             "; Vulkan accepts it but texture pitch is friendlier aligned"
      result.sizeW = parsedW
      result.sizeH = parsedH
    of "--shop":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      result.shopId = paramStr(i)
    of "--fishing":
      result.fishing = true
    of "--fish":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      result.fishId = paramStr(i)
    of "--fishing-hold":
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      try:
        result.fishingHold = parseInt(paramStr(i))
      except ValueError:
        usage(); quit 2
    of "--pad-script":
      ## Test hook: "frame:button:down;..." with SDL gamepad button names.
      ## Injects events into the normal SDL queue, the same path hardware
      ## presses take (SDL_EVENT_GAMEPAD_BUTTON_*).
      if i + 1 > paramCount():
        usage(); quit 2
      inc i
      for entry in paramStr(i).split(';'):
        let parts = entry.split(':')
        if parts.len != 3:
          usage(); quit 2
        let button = padButtonByName(parts[1])
        if button == PadUnknown:
          stderr.writeLine "unknown pad button: " & parts[1]
          usage(); quit 2
        result.padScript.add (parseInt(parts[0]), button, parts[2] == "1")
    of "-h", "--help":
      usage(); quit 0
    else:
      stderr.writeLine "unknown argument: " & paramStr(i)
      usage(); quit 2
    inc i

proc seasonTitle(date: GameDate): string =
  capitalizeAscii(seasonName(date.season)) & " " & $date.day &
    ", Year " & $date.year

proc writePpmRgba(path: string, rgba: seq[uint8], width, height: int) =
  ## Same P6 shape as farm_preview: drop alpha and prefix the header.
  var data = "P6\n" & $width & " " & $height & "\n255\n"
  data.setLen(data.len + width * height * 3)
  var cursor = data.len - width * height * 3
  for i in 0 ..< width * height:
    let base = i * 4
    data[cursor] = char(rgba[base])
    data[cursor + 1] = char(rgba[base + 1])
    data[cursor + 2] = char(rgba[base + 2])
    cursor += 3
  writeFile(path, data)

when defined(bonesRhiVulkan):
  proc sdvX11Open(width, height: cint, title: cstring,
                  outWindow: ptr culong): pointer
    {.importc: "sdv_x11_open", cdecl.}
  proc sdvX11Poll(display: pointer, window: culong): cint
    {.importc: "sdv_x11_poll", cdecl.}
  proc sdvX11Close(display: pointer, window: culong)
    {.importc: "sdv_x11_close", cdecl.}
  proc sdvX11Keys(): cint
    {.importc: "sdv_x11_keys", cdecl.}
  proc sdvX11Size(display: pointer, window: culong,
                  width, height: ptr cint)
    {.importc: "sdv_x11_size", cdecl.}
  proc bvkReadPixels(dst: pointer, outWidth, outHeight: ptr cint): cint
    {.importc: "bvk_read_pixels", cdecl.}
  proc bvkEndFrame(framebufferId: cint): cint
    {.importc: "bvk_end_frame", cdecl.}
  proc bvkPresentCapture(framebufferId: cint, dst: pointer,
                         outWidth, outHeight: ptr cint): cint
    {.importc: "bvk_present_capture", cdecl.}
  proc bvkSwapchainFormat(): cint
    {.importc: "bvk_swapchain_format", cdecl.}
  when defined(sdvSdlHost):
    ## SDL3 host shim (platform/linux/sdl_host.c). Input is folded into the
    ## same held-key bitmask as the X11 shim.
    proc sdvSdlOpen(width, height: cint, title: cstring): cint
      {.importc: "sdv_sdl_open", cdecl.}
    proc sdvSdlCreateVkSurface(instance: uint64): uint64
      {.importc: "sdv_sdl_create_vk_surface", cdecl.}
    proc sdvSdlPoll(): cint
      {.importc: "sdv_sdl_poll", cdecl.}
    proc sdvSdlKeys(): cint
      {.importc: "sdv_sdl_keys", cdecl.}
    proc sdvSdlWidth(): cint
      {.importc: "sdv_sdl_width", cdecl.}
    proc sdvSdlHeight(): cint
      {.importc: "sdv_sdl_height", cdecl.}
    proc sdvSdlClose()
      {.importc: "sdv_sdl_close", cdecl.}
    proc sdvSdlTestPadButton(button, down: cint)
      {.importc: "sdv_sdl_test_pad_button", cdecl.}
    proc sdvSdlTestPadEvent(added: cint)
      {.importc: "sdv_sdl_test_pad_event", cdecl.}

var presentFidelityFailed = false

proc verifyPresentFrame(): bool =
  ## Presents the current frame through the capture path and compares the
  ## presented swapchain image with the offscreen readback of the same frame.
  ## Prints exactly one stdout line and returns false on a mismatch, so the
  ## caller can make the process exit non-zero.
  when defined(bonesRhiVulkan):
    if bvkEndFrame(0) == 0:
      echo "present fidelity FAIL: end_frame"
      return false
    let format = int(bvkSwapchainFormat())
    var swap = newSeq[uint8](hostWidth * hostHeight * 4)
    var swapW, swapH: cint
    if bvkPresentCapture(0, addr swap[0], addr swapW, addr swapH) == 0:
      echo "present fidelity SKIP: swapchain capture unavailable"
      return true
    var off = newSeq[uint8](hostWidth * hostHeight * 4)
    var offW, offH: cint
    if bvkReadPixels(addr off[0], addr offW, addr offH) == 0:
      echo "present fidelity FAIL: readback"
      return false
    # Offscreen is RGBA8. B8G8R8A8 (44/50) stores B,G,R,A in memory; every
    # other format we choose stores R,G,B,A.
    let bgra = format == 44 or format == 50
    let w = min(int(swapW), int(offW))
    let h = min(int(swapH), int(offH))
    var maxDiff = 0
    var badX = -1
    var badY = -1
    var badOff = (0, 0, 0)
    var badSwap = (0, 0, 0)
    for y in 0 ..< h:
      for x in 0 ..< w:
        let o = (y * int(offW) + x) * 4
        let q = (y * int(swapW) + x) * 4
        let sr = if bgra: int(swap[q + 2]) else: int(swap[q])
        let sg = int(swap[q + 1])
        let sb = if bgra: int(swap[q]) else: int(swap[q + 2])
        let dr = abs(sr - int(off[o]))
        let dg = abs(sg - int(off[o + 1]))
        let db = abs(sb - int(off[o + 2]))
        let d = max(dr, max(dg, db))
        if d > maxDiff:
          maxDiff = d
          badX = x
          badY = y
          badOff = (int(off[o]), int(off[o + 1]), int(off[o + 2]))
          badSwap = (sr, sg, sb)
    if maxDiff <= 1:
      echo "present fidelity ok: ", w * h, " pixels, max channel diff ",
           maxDiff, ", format ", format
      true
    else:
      echo "present fidelity MISMATCH at (", badX, ",", badY, ") offscreen ",
           badOff, " swapchain ", badSwap, " (swapchain ", swapW, "x", swapH,
           " vs offscreen ", offW, "x", offH,
           "; differing sizes mean the blit scaled)"
      false
  else:
    echo "present fidelity SKIP: needs -d:bonesRhiVulkan"
    true

# --- pad-shaped input --------------------------------------------------------
# The X11 shim reports held keys as a bitmask (platform/linux/x11_window.c);
# menu/world code wants press edges, so one tick diffs against the previous mask.

const
  KeyUp = 0x01
  KeyDown = 0x02
  KeyLeft = 0x04
  KeyRight = 0x08
  KeyCross = 0x10
  KeyCircle = 0x20
  KeySquare = 0x40
  KeyTriangle = 0x80
  KeyL1 = 0x100
  KeyR1 = 0x200
  KeyStart = 0x400
  KeySelect = 0x800
  KeyL2 = 0x1000
  KeyR2 = 0x2000

type
  KeyEdges = object
    ## One fixed tick of press edges, named like the pad buttons they mirror.
    up, down, left, right: bool
    cross, circle, square, triangle: bool
    l1, r1, start, select: bool
    l2, r2: bool

proc edge(keys, previous, bit: int): bool =
  (keys and bit) != 0 and (previous and bit) == 0

proc keyEdges(keys, previous: int): KeyEdges =
  KeyEdges(
    up: edge(keys, previous, KeyUp),
    down: edge(keys, previous, KeyDown),
    left: edge(keys, previous, KeyLeft),
    right: edge(keys, previous, KeyRight),
    cross: edge(keys, previous, KeyCross),
    circle: edge(keys, previous, KeyCircle),
    square: edge(keys, previous, KeySquare),
    triangle: edge(keys, previous, KeyTriangle),
    l1: edge(keys, previous, KeyL1),
    r1: edge(keys, previous, KeyR1),
    start: edge(keys, previous, KeyStart),
    select: edge(keys, previous, KeySelect),
    l2: edge(keys, previous, KeyL2),
    r2: edge(keys, previous, KeyR2))

# --- shop session ------------------------------------------------------------
# The console host owns the legacy shop overlay; on Linux the same rules are
# driven through the extracted pure page (ui/shop_page) and drawn by
# render/menu_draw, so the two hosts agree on navigation, purchase and sale.

when defined(bonesRhiVulkan):
  proc surfaceSize(display: pointer, windowId: culong): tuple[w, h: int] =
    ## Current drawable size of the window, from whichever host owns it.
    when defined(sdvSdlHost):
      (int(sdvSdlWidth()), int(sdvSdlHeight()))
    else:
      var w, h: cint
      sdvX11Size(display, windowId, addr w, addr h)
      (int(w), int(h))

  proc applySurfaceResize(surface: uint64, display: pointer,
                          windowId: culong): bool =
    ## Recreate the render target and swapchain at the window's current size so
    ## the UI relayouts instead of stretching. rhi_add_framebuffer tears the old
    ## image down and allocates the new one; detaching first waits for the GPU so
    ## no in-flight frame references the old image. False means the size was
    ## rejected and the previous target stays valid.
    let (width, height) = surfaceSize(display, windowId)
    if width == hostWidth and height == hostHeight:
      return true
    if width < HostMinDimension or height < HostMinDimension or
       width > HostMaxDimension or height > HostMaxDimension:
      return false
    hostWidth = width
    hostHeight = height
    rhiDetachSurface()
    if not rhiAddFramebuffer(0, hostWidth, hostHeight):
      return false
    when defined(sdvSdlHost):
      if surface != 0 and not rhiAttachVkSurface(surface, hostWidth, hostHeight):
        return false
    else:
      if not rhiAttachSurface(display, windowId, hostWidth, hostHeight):
        return false
    echo "window: resized to ", hostWidth, "x", hostHeight
    true

proc menuLog(menu: GameMenuState) =
  ## One line per menu-state change so a keyboard gate can be checked from the
  ## captured output instead of only from a screenshot.
  var held = "-"
  if menu.held.isSome:
    held = menu.held.get.name & " x" & $menu.held.get.stack
  echo "menu: open=", menu.open, " tab=", menu.tab, " cursor=", menu.cursor,
       " held=", held, " notice=", menu.notice

proc playSfx(sfx: Sfx) =
  ## Same forwarding as ps3_main: the Sfx ordinal is the registered cue id.
  ## The backend ignores plays before audioBoot or without a device.
  if sfx != sfxNone:
    audioPlayCue(sfx)

proc actionCue(kind: ActionKind): Sfx =
  ## ActionResult -> cue, mirroring ps3_main's tool feedback.
  case kind
  of actionHoed: sfxHoe
  of actionWatered, actionRefilled: sfxWater
  of actionPlanted: sfxSeeds
  of actionHarvested: sfxHarvest
  of actionChopped, actionMined: sfxHoe
  of actionShipped: sfxShip
  of actionCast: sfxWater
  of actionBite: sfxSelect
  of actionHooked: sfxBigSelect
  of actionFishCaught: sfxCoin
  of actionFishEscaped: sfxCancel
  of actionBlocked, actionNone: sfxNone

const MusicBaseVolume = 0.55
  ## The music level audioBoot sets; the director's 0..1 envelope multiplies
  ## it, so a completed fade lands exactly on today's loudness.

proc driveMusic(director: var MusicDirector, input: MusicInput,
                playing: var string, appliedLevel: var int,
                loggedTrack: var string, loggedDecile: var int) =
  ## One update of the pure director, applied to the backend only when
  ## something changed. Logs the cue and volume at track changes and every
  ## 10% of the fade, never once per steady frame.
  let frame = updateMusicDirector(director, input)
  if frame.track != playing:
    audioMusic(frame.track)
    playing = frame.track
  if director.level != appliedLevel:
    audioSetMusicVolume(MusicBaseVolume * frame.volume)
    appliedLevel = director.level
  let decile = director.level div 10
  if frame.track != loggedTrack or decile != loggedDecile:
    echo "music: ", (if frame.track.len == 0: "(silence)" else: frame.track),
         " vol=", formatFloat(frame.volume, ffDecimal, 2)
    loggedTrack = frame.track
    loggedDecile = decile

when isMainModule:
  let args = parseArgs()
  let assets = resolveAssetRoot(args.assets)
  if assets.len == 0:
    stderr.writeLine "assets not found (need data/ and maps/); pass --assets or set SDV_ASSETS"
    quit 1
  let savePath = resolveSavePath(assets, args.save)
  if not fileExists(savePath):
    stderr.writeLine "save not found: " & savePath
    quit 1
  let originalXml = readTextFile(savePath)
  if originalXml.len == 0:
    stderr.writeLine "save is unreadable or empty: " & savePath
    quit 1

  # Install the shared platform services before any host module uses them,
  # then point host/services at the same log/pump callbacks.
  installLinuxPlatformServices(assets, savePath)
  let assetRoot = platformAssetRoot()
  installHostServices(HostServices(
    log: proc(message: string) = platformLog(message),
    pump: platformPump,
    playSfx: proc(cue: int) = playSfx(Sfx(cue)),
    textWidth: proc(text: string, scale: int): int = 0))
  platformPresentHint(60)

  if args.window:
    hostWidth = args.sizeW
    hostHeight = args.sizeH
  elif args.sizeW != DefaultHostWidth or args.sizeH != DefaultHostHeight:
    echo "size: --size applies to --window runs only; staying ",
         hostWidth, "x", hostHeight
  # The UI is authored at 720p; the video mode's HEIGHT picks the scale
  # (ui/ui_scale.nim: 100% at 720 lines, 150% at 1080). Logged once so a
  # capture that looks different can be blamed on layout vs scale.
  setUiScaleForScreenHeight(hostHeight)
  echo "ui scale ", uiScaleNum * 100 div uiScaleDen, "% (", hostHeight, " lines)"

  var display: pointer = nil
  var windowId: culong
  var vkSurface: uint64 = 0
  if args.window:
    when defined(bonesRhiVulkan):
      when defined(sdvSdlHost):
        if sdvSdlOpen(cint(hostWidth), cint(hostHeight),
                      "Stardew Valley PS3 (Linux SDL3 Vulkan)") == 0:
          echo "window: SKIP (SDL3 could not open a window)"
          quit 0
      else:
        display = sdvX11Open(cint(hostWidth), cint(hostHeight),
                             "Stardew Valley PS3 (Linux Vulkan)", addr windowId)
        if display.isNil:
          echo "window: SKIP (no X11 display)"
          quit 0
    else:
      echo "window: SKIP (needs the Vulkan build, buildlinuxvk)"
      quit 0

  var arena: pointer = nil
  var arenaSize = 0
  when defined(bonesRhiVulkan):
    arenaSize = 16 * 1024 * 1024
    arena = allocShared0(arenaSize)
  if not rhiInit(hostWidth, hostHeight, arena, arenaSize):
    stderr.writeLine "bones_rhi backend failed to init (last error " &
      $ord(rhiLastError()) & ")"
    quit 1
  let audioReady = audioBoot(assetRoot / "audio")
  if not audioReady:
    stderr.writeLine "audio: SKIP (no output device); continuing muted"
  fontLogHook = proc(message: string) = platformLog("[font] " & message)
  let fontCount = loadFonts(assetRoot & "/textures", assetRoot & "/fonts")
  echo "fonts loaded: ", fontCount
  let content = loadContent(assetRoot / "data")
  let farmMap = loadMap(assetRoot / "maps" / "Farm.json")
  let document = loadSaveXml(originalXml)
  let summary = document.summary()
  let seed = int32(summary.uniqueIDForThisGame and 0x7fff_ffff'u64)
  let farmWorld = newFarmWorld(farmMap, document.state, content, seed)
  if args.spawn and farmWorld.state.farmer.positionX == 0 and
     farmWorld.state.farmer.positionY == 0:
    # A fixture without a Position node would sit on the Farm corner; use the
    # same safe default spawn the console host applies on location entry.
    let spawn = safeSpawn(farmMap, 64 * 64, 16 * 64, 64 * 64, 16 * 64)
    farmWorld.state.farmer.positionX = float32(spawn.x)
    farmWorld.state.farmer.positionY = float32(spawn.y)
  var clock = newGameClock()
  if args.clock > 0:
    clock.timeOfDay = args.clock
  var fishingState: FishingState
  if args.fishing:
    # Harness entry point: open the BobberBar for the chosen fish so a PPM can
    # show the real physics state. Fishing skill is not modelled yet (task 9).
    fishingState = initFishingState(farmWorld.rng)
    let fish = fishById(args.fishId)
    if fish.isNone:
      stderr.writeLine "unknown fish id: " & args.fishId
      quit 2
    fishingState.startMinigame(fish.get, 0, hasCaughtFish = true)
    echo "fishing: ", fish.get.name, " difficulty=", fish.get.difficulty,
         " behavior=", fish.get.behavior
  let useRender = args.renderFrames > 0 or args.window or args.fishing
  var view: FarmView
  if useRender:
    view = loadFarmView(assetRoot, farmMap,
                        indoor = false,
                        farmer = farmWorld.state.farmer,
                        mapSlotStart = 2,
                        loadFarmTextures = true,
                        season = seasonName(farmWorld.state.date.season))
    for slot in 0 ..< view.bank.len:
      let texture = view.bank[slot]
      if texture.width > 0 and texture.height > 0 and
         texture.rgba.len >= texture.width * texture.height * 4:
        # rhiSetTextureSlot wants 0xAARRGGBB words; the file holds RGBA bytes.
        var words = argbWords(texture)
        if not rhiSetTextureSlot(slot, texture.width, texture.height,
                                 addr words[0]):
          stderr.writeLine "rhi texture slot " & $slot & " upload failed"
          rhiShutdown()
          quit 1
      view.bank[slot].rgba = @[]
    if args.fishing:
      # Bobber atlas into its reserved slot (slots.nim: BobbersSlot=13).
      # Title and shop never draw while fishing, so sharing 13 is safe.
      view.bank[BobbersSlot] = loadTexture(assetRoot &
        "/textures/TileSheets_bobbers.rgba")
      let bobbers = view.bank[BobbersSlot]
      if bobbers.width > 0 and bobbers.height > 0:
        var words = argbWords(bobbers)
        if not rhiSetTextureSlot(BobbersSlot, bobbers.width, bobbers.height,
                                 addr words[0]):
          stderr.writeLine "rhi bobber slot upload failed"
      view.bank[BobbersSlot].rgba = @[]
    if args.showTitle:
      # Same slots as the console host: TitleButtons 13, Clouds 12; Cursors 9
      # is already resident from the farm view.
      view.bank[TitleSlot] = loadTexture(assetRoot &
        "/textures/Minigames_TitleButtons.rgba")
      view.bank[CloudsSlot] = loadTexture(assetRoot &
        "/textures/Minigames_Clouds.rgba")
      for slot in [TitleSlot, CloudsSlot]:
        let texture = view.bank[slot]
        if texture.width > 0 and texture.height > 0:
          var words = argbWords(texture)
          discard rhiSetTextureSlot(slot, texture.width, texture.height,
                                    addr words[0])
        view.bank[slot].rgba = @[]
    if not rhiAddFramebuffer(0, hostWidth, hostHeight):
      stderr.writeLine "rhi framebuffer allocation failed"
      rhiShutdown()
      quit 1
    discard rhiSetPresentationHz(60)

  if args.window:
    when defined(bonesRhiVulkan):
      when defined(sdvSdlHost):
        vkSurface = sdvSdlCreateVkSurface(rhiVkInstance())
        if vkSurface == 0:
          stderr.writeLine "sdl: no Vulkan surface; continuing headless"
        elif not rhiAttachVkSurface(vkSurface, hostWidth, hostHeight):
          stderr.writeLine "rhiAttachVkSurface failed"
          rhiShutdown()
          quit 1
      else:
        if not rhiAttachSurface(display, windowId, hostWidth, hostHeight):
          stderr.writeLine "rhiAttachSurface failed"
          rhiShutdown()
          quit 1

  echo "linux host: assets=", assets
  echo "linux host: save=", savePath
  let totalFrames =
    if args.window: args.frames
    elif useRender: args.renderFrames
    else: args.frames
  echo "linux host: frames=", totalFrames

  var commands = newSeq[RhiCmd](RhiMaxCommands)
  var presentIntervals: seq[int64]
  var menuState: GameMenuState
  var hudCache: HudClockCache
  var previousKeys = 0
  let started = platformMonotonicMillis()
  var lastPresent = started
  var shopState: ShopSession
  var menuChromeLoaded = false
  var keysHeld = 0
  var fishingHeld = false
  # The director owns track choice and the fade envelope. The backend state
  # starts empty so the first update issues the opening cue.
  var musicCtl = initMusicDirector(MusicInput(
    place: placeFarm, season: farmWorld.state.date.season,
    timeOfDay: clock.timeOfDay, raining: farmWorld.state.isRaining))
  var currentMusic = ""
  var appliedMusicLevel = -1
  var loggedMusicTrack = ""
  var loggedMusicDecile = -1
  when defined(bonesRhiVulkan):
    if args.showTitle and args.window:
      # Same pure state as ps3_main (ui/title.nim): the entrance runs on the
      # fixed step, Cross/Start skips it, arrows move the four rows and Cross
      # activates. New enters the world, Exit leaves cleanly; Load needs a save
      # list and Co-op does not exist in this build.
      var titleState = initTitle()
      titleState.openTitle()
      var titleAction = taNone
      var titleMusic = false
      for titleFrame in 0 ..< totalFrames:
        audioUpdate()
        var edges = KeyEdges()
        when defined(sdvSdlHost):
          for (at, button, down) in args.padScript:
            if at == titleFrame:
              if button == PadRemoved:
                sdvSdlTestPadEvent(cint(0))
              elif button == PadAdded:
                sdvSdlTestPadEvent(cint(1))
              else:
                sdvSdlTestPadButton(cint(button), cint(ord(down)))
        when defined(sdvSdlHost):
          if sdvSdlPoll() != 0:
            titleAction = taExit
            break
          if int(sdvSdlWidth()) != hostWidth or
             int(sdvSdlHeight()) != hostHeight:
            if not applySurfaceResize(vkSurface, display, windowId):
              echo "window: resize to ", sdvSdlWidth(), "x",
                   sdvSdlHeight(), " rejected"
          let keys = int(sdvSdlKeys())
          edges = keyEdges(keys, previousKeys)
          previousKeys = keys
        else:
          if sdvX11Poll(display, windowId) != 0:
            titleAction = taExit
            break
          let keys = int(sdvX11Keys())
          edges = keyEdges(keys, previousKeys)
          previousKeys = keys
        if not titleMusic:
          titleMusic = true
          audioMusic("MainTheme")
        titleState.stepTitleEntrance(int(FixedStepSeconds * 1000.0))
        if not titleState.titleReady():
          if edges.cross or edges.start:
            titleState.skipTitleEntrance()
        else:
          if edges.up or edges.left:
            titleState.moveTitleCursor(-1)
          elif edges.down or edges.right:
            titleState.moveTitleCursor(1)
          if edges.cross or edges.start:
            case titleState.activate()
            of taNew:
              titleAction = taNew
            of taExit:
              titleAction = taExit
            of taLoad:
              # The host already loaded the one save named by --save, so the
              # title's Load is a second way into that same world. Vanilla
              # opens a save list; there is no list here, only this save.
              titleAction = taLoad
            of taCoop:
              echo "title: Co-op is not available in this build"
            of taNone:
              discard
        if titleAction != taNone:
          break
        rhiBeginFrame()
        rhiBindFramebuffer(0)
        rhiClear(0x00101418'u32)
        let titleView = TitleView(
          screenWidth: hostWidth, screenHeight: hostHeight,
          selected: titleState.cursor,
          titleButtons: TitleAtlas(slot: TitleSlot,
            width: view.bank[TitleSlot].width,
            height: view.bank[TitleSlot].height),
          clouds: TitleAtlas(slot: CloudsSlot,
            width: view.bank[CloudsSlot].width,
            height: view.bank[CloudsSlot].height),
          cursors: TitleAtlas(slot: CursorsSlot,
            width: view.bank[CursorsSlot].width,
            height: view.bank[CursorsSlot].height),
          viewportY: titleState.entranceViewportY(),
          logoSwipe: titleState.entranceLogoSwipe(),
          buttonsDX: titleState.entranceButtonsDX(),
          ready: titleState.titleReady(),
          whiteAlpha: titleState.entranceWhiteAlpha(),
          cloudPhaseMs: titleState.entranceCloudPhaseMs())
        let titleCount = int(drawTitle(addr commands[0], cint(0),
                                       cint(commands.len), titleView))
        discard rhiDraw(addr commands[0], titleCount)
        if args.verifyPresent and titleFrame == totalFrames - 1:
          if not verifyPresentFrame():
            presentFidelityFailed = true
        elif not rhiPresent(0):
          stderr.writeLine "title present failed"
          break
        let now = platformMonotonicMillis()
        presentIntervals.add(now - lastPresent)
        lastPresent = now
      if presentIntervals.len > 0:
        var titleIntervals = presentIntervals
        sort(titleIntervals)
        let n = titleIntervals.len
        echo "title presents: n=", n, " min=", titleIntervals[0], "ms",
             " median=", titleIntervals[n div 2], "ms",
             " max=", titleIntervals[^1], "ms"
      # One readback after the title loop, not per frame: the framebuffer still
      # holds the last presented title frame (the world loop does the same).
      if args.screenshot.len > 0:
        when defined(bonesRhiVulkan):
          var pixels = newSeq[uint8](hostWidth * hostHeight * 4)
          var readW, readH: cint
          if bvkReadPixels(addr pixels[0], addr readW, addr readH) != 0:
            ensureParentDir(args.screenshot)
            writePpmRgba(args.screenshot, pixels, int(readW), int(readH))
        echo "screenshot: ", args.screenshot, " (title)"
      if titleAction != taNew and titleAction != taLoad:
        # Exit, or the frame budget ran out without a choice: leave instead of
        # dropping into the world without pressing New.
        rhiDetachSurface()
        when defined(sdvSdlHost):
          sdvSdlClose()
        else:
          sdvX11Close(display, windowId)
        rhiShutdown()
        echo "title: exit selected; quitting"
        quit 0
      titleState.closeTitle()
      if titleAction == taLoad:
        echo "title: load selected; entering the world with the loaded save"
      else:
        echo "title: new game selected; entering the world"

  # Fixed-step accumulator, same contract as platform/ps3/main.c:576-588: the
  # window is paced by the display (FIFO present), so the simulation runs on
  # real elapsed time, 0..30 steps of 1/60 per present, and a late frame drops
  # the backlog instead of spiralling. Without --window each iteration is
  # exactly one deterministic step (tests, uicap and --frames N rely on that).
  const
    TickMs = 1000.0 / 60.0
    MaxCatchupSteps = 30
  var simStep = 0
  var accumulatorMs = 0.0
  var lastTimeMs = platformMonotonicMillis()
  var pressedMask = 0
  while simStep < totalFrames:
    # bones_audio's ba_update: pump the voice pool and the music ring exactly
    # once per present, the same place platform/ps3/main.c calls ba_update
    # around sdv_tick. A missing device makes every call a no-op.
    audioUpdate()
    var frameInput = platformPollInput()
    if args.window:
      when defined(bonesRhiVulkan):
        when defined(sdvSdlHost):
          if sdvSdlPoll() != 0:
            break
          let keys = int(sdvSdlKeys())
          keysHeld = keys
          pressedMask = pressedMask or keys
          if int(sdvSdlWidth()) != hostWidth or
             int(sdvSdlHeight()) != hostHeight:
            if applySurfaceResize(vkSurface, display, windowId):
              # The clock cache is keyed by content, not geometry.
              hudCache.valid = false
            else:
              echo "window: resize to ", sdvSdlWidth(), "x",
                   sdvSdlHeight(), " rejected"
        else:
          if sdvX11Poll(display, windowId) != 0:
            break
          let keys = int(sdvX11Keys())
          keysHeld = keys
          pressedMask = pressedMask or keys
          let (winW, winH) = surfaceSize(display, windowId)
          if winW > 0 and (winW != hostWidth or winH != hostHeight):
            if applySurfaceResize(0'u64, display, windowId):
              hudCache.valid = false
            else:
              echo "window: resize to ", winW, "x", winH, " rejected"

    var stepsToRun = 1
    if args.window:
      let now = platformMonotonicMillis()
      accumulatorMs += float64(now - lastTimeMs)
      lastTimeMs = now
      stepsToRun = 0
      while accumulatorMs >= TickMs and stepsToRun < MaxCatchupSteps:
        accumulatorMs -= TickMs
        inc stepsToRun
      if stepsToRun == MaxCatchupSteps:
        # Too far behind (suspend, debugger, slow present): discard the
        # backlog, keeping only the fraction under one tick.
        accumulatorMs -= TickMs * float(int(accumulatorMs / TickMs))
    var quitNow = false
    for _ in 0 ..< stepsToRun:
      if simStep >= totalFrames:
        break
      when defined(sdvSdlHost):
        if args.window:
          for (at, button, down) in args.padScript:
            if at == simStep:
              if button == PadRemoved:
                sdvSdlTestPadEvent(cint(0))
              elif button == PadAdded:
                sdvSdlTestPadEvent(cint(1))
              else:
                sdvSdlTestPadButton(cint(button), cint(ord(down)))
          if sdvSdlPoll() != 0:
            quitNow = true
            break
          keysHeld = int(sdvSdlKeys())
          pressedMask = pressedMask or keysHeld
      # A tap shorter than one present still counts: the mask latches any key
      # seen down since the last step, while previousKeys stays on the
      # latched state so a held key never repeats its edge.
      let effective = keysHeld or pressedMask
      pressedMask = 0
      let edges = keyEdges(effective, previousKeys)
      previousKeys = effective
      if args.window:
        frameInput = PlayerInput(
          up: (effective and KeyUp) != 0,
          down: (effective and KeyDown) != 0,
          left: (effective and KeyLeft) != 0,
          right: (effective and KeyRight) != 0,
          use: edges.cross and not menuState.open and not shopState.open,
          useHeld: (keysHeld and KeyCross) != 0,
          running: false)
      if not args.fishing and args.menuAt >= 0 and simStep == args.menuAt and
         not menuState.open:
        menuState.openMenu()
        menuLog(menuState)
      if not menuState.open and not shopState.open and
         (edges.l1 or edges.r1):
        # Q/E (L1/R1) cycle the hotbar like ps3_main's prev/next slot; without
        # this the window harness could only ever use slot 0.
        farmWorld.setSelectedSlot(
          farmWorld.selectedSlot + (if edges.r1: 1 else: -1))
        playSfx(sfxToolSwap)
      if not args.fishing and args.shopId.len > 0 and simStep == 0 and
         not shopState.open:
        if openShopSession(shopState, args.shopId, farmWorld, content):
          echo "shop: open ", args.shopId, " rows=", shopState.entries.len
          # Same portrait binding as the console host: the merchant sheet
          # goes into the shop slot while the shop is open.
          if shopState.ownerName.len > 0:
            let portrait = loadTexture(
              assets / "textures" / ("Portraits_" & shopState.ownerName & ".rgba"))
            if portrait.width > 0 and portrait.height > 0:
              view.bank[ShopPortraitSlot] = portrait
              if not rhiSetTextureSlot(ShopPortraitSlot, portrait.width,
                                       portrait.height, addr portrait.rgba[0]):
                stderr.writeLine "shop portrait upload failed"
        else:
          echo "shop: nothing in stock for ", args.shopId
      if args.fishing:
        # BobberBar.update: one fixed 60 Hz step per tick, consuming the HELD
        # Cross state (window) or the scripted hold (offscreen PPM evidence).
        let held =
          if args.window: frameInput.useHeld
          else: simStep < args.fishingHold
        if held != fishingHeld:
          echo "fishing hold: ", held
          fishingHeld = held
        fishingState.updateMinigame(held)
      elif menuState.open:
        # Same rules as ps3_main's GameMenu branch: Cross confirms, Square is
        # the secondary click, Start/Circle go back (closing when the hand is
        # empty), L1/R1 shift the tab.
        let action = menuState.handle(
          farmWorld.state.farmer.inventory,
          GameMenuInput(up: edges.up, down: edges.down,
                        left: edges.left, right: edges.right,
                        confirm: edges.cross, secondary: edges.square,
                        back: edges.start or edges.circle,
                        prevTab: edges.l1, nextTab: edges.r1))
        case action
        of gmaClose, gmaCloseBlocked, gmaRequestExit, gmaChanged:
          menuLog(menuState)
        of gmaNone:
          discard
      elif shopState.open:
        let event = tickShopSession(
          shopState, farmWorld,
          ShopPageInput(up: edges.up, down: edges.down, left: edges.left,
                        right: edges.right, confirm: edges.cross,
                        secondary: edges.square,
                        back: edges.circle or edges.start),
          modifierFor(edges.l1, edges.r1))
        if event.note.len > 0:
          echo "shop: ", event.note, " money=", farmWorld.state.farmer.money,
               " cursor=", shopState.page.stockCursor,
               " stock=", (if shopState.page.stockCursor >= 0 and
                              shopState.page.stockCursor < shopState.entries.len:
                             $shopState.entries[shopState.page.stockCursor].stock
                           else: "-")
        discard farmWorld.advanceWorldClock(clock, FixedStepSeconds)
      else:
        if edges.start or edges.circle:
          playSfx(sfxSelect)
          menuState.openMenu()
          menuLog(menuState)
        else:
          farmWorld.fishingLocation = "Farm"
          farmWorld.timeOfDay = clock.timeOfDay
          let action = farmWorld.step(frameInput)
          playSfx(actionCue(action.kind))
          if action.kind != actionNone:
            echo "action: ", action.kind, " tile=", action.tileX, ",",
                 action.tileY, " ", action.message
          discard farmWorld.advanceWorldClock(clock, FixedStepSeconds)
      inc simStep
    if quitNow:
      break
    # Music director: time/rain/season decide the cue and the per-update
    # fade. The backend is only touched when the cue or the fade level moves.
    driveMusic(musicCtl, MusicInput(
      place: placeFarm, season: farmWorld.state.date.season,
      timeOfDay: clock.timeOfDay, raining: farmWorld.state.isRaining),
      currentMusic, appliedMusicLevel, loggedMusicTrack, loggedMusicDecile)
    if useRender:
      view.buildFarmScene(farmWorld, hostWidth, hostHeight,
                          showFarmFeatures = true,
                          showBuildings = true,
                          showFurniture = false)
      rhiBeginFrame()
      rhiBindFramebuffer(0)
      rhiClear(0x00101418'u32)
      var count = 0
      for quad in view.quads:
        if count >= commands.len:
          break
        emitSceneQuad(addr commands[0], count, quad)
        inc count
      let fishingView = FishingViewState(
        screenWidth: hostWidth, screenHeight: hostHeight,
        cursorsSlot: CursorsSlot,
        cursorsTexW: view.bank[CursorsSlot].width,
        cursorsTexH: view.bank[CursorsSlot].height,
        # The world camera keeps the farmer centred in this host.
        playerX: hostWidth div 2, playerY: hostHeight div 2,
        facing: farmWorld.state.farmer.facing,
        bobberX: hostWidth div 2 + 80, bobberY: hostHeight div 2 + 160,
        bobberInWater: args.fishing,
        bobbersSlot: BobbersSlot,
        bobbersTexW: view.bank[BobbersSlot].width,
        bobbersTexH: view.bank[BobbersSlot].height,
        bobberStyle: 0,   # Farmer.bobberStyle is not in the save model yet
        bar: fishingState.bar,
        # BobberBar's pulse is driven by the real-time millisecond clock
        # (BobberBar.cs:669-671); the host already tracks monotonic millis.
        pulseMs: int(platformMonotonicMillis() - started))
      if args.fishing:
        count = int(drawBobber(addr commands[0], cint(count),
                               cint(commands.len), fishingView))
      let hudState = HudViewState(
        screenWidth: hostWidth, screenHeight: hostHeight,
        cursorsSlot: CursorsSlot,
        cursorsTexW: view.bank[CursorsSlot].width,
        cursorsTexH: view.bank[CursorsSlot].height,
        timeOfDay: clock.timeOfDay,
        day: farmWorld.state.date.day,
        season: ord(farmWorld.state.date.season),
        money: farmWorld.state.farmer.money,
        stamina: farmWorld.state.farmer.stamina,
        maxStamina: farmWorld.state.farmer.maxStamina,
        raining: farmWorld.state.isRaining,
        timePassing: not menuState.open,
        machinePrompt: "", machineNoticeTicks: 0,
        volumeHudTicks: 0,
        volumeMasterPercent: 0, volumeMusicPercent: 0, volumeSfxPercent: 0)
      count = int(drawHud(addr commands[0], cint(count),
                          cint(commands.len), hudState, hudCache))
      # Maps/MenuTiles on the overlay slot while a menu is open; released after
      # (RHI_CONTRACT §8.3 R2/R5) so the title never inherits stale art.
      let chromeWanted = shopState.open or menuState.open
      if chromeWanted and not menuChromeLoaded:
        view.bank[MenuChromeSlot] = loadTexture(assetRoot &
          "/textures/Maps_MenuTiles.rgba")
        if view.bank[MenuChromeSlot].width > 0:
          var chromeWords = argbWords(view.bank[MenuChromeSlot])
          discard rhiSetTextureSlot(MenuChromeSlot,
            view.bank[MenuChromeSlot].width,
            view.bank[MenuChromeSlot].height, addr chromeWords[0])
          menuChromeLoaded = true
      elif not chromeWanted and menuChromeLoaded:
        rhiClearTextureSlot(MenuChromeSlot)
        view.bank[MenuChromeSlot] = default(Texture)
        menuChromeLoaded = false
      if args.fishing:
        count = int(drawFishingBar(addr commands[0], cint(count),
                                   cint(commands.len), fishingView))
      elif farmWorld.fishing.phase == fpMinigame:
        # The rod flow opened the BobberBar: same panel, state straight from
        # the world (no harness).
        let liveView = FishingViewState(
          screenWidth: hostWidth, screenHeight: hostHeight,
          cursorsSlot: CursorsSlot,
          cursorsTexW: view.bank[CursorsSlot].width,
          cursorsTexH: view.bank[CursorsSlot].height,
          playerX: hostWidth div 2, playerY: hostHeight div 2,
          facing: farmWorld.state.farmer.facing,
          bobberInWater: farmWorld.fishing.bobberX >= 0,
          bobberX: farmWorld.fishing.bobberX * 64,
          bobberY: farmWorld.fishing.bobberY * 64,
          bar: farmWorld.fishing.bar)
        count = int(drawFishingBar(addr commands[0], cint(count),
                                   cint(commands.len), liveView))
      if shopState.open:
        let modifier = modifierFor((keysHeld and KeyL1) != 0,
                                   (keysHeld and KeyR1) != 0)
        count = int(drawShopPage(addr commands[0], cint(count),
                                 cint(commands.len),
                                 shopPageView(shopState, farmWorld,
                                              view.bank, modifier,
                                              hostWidth, hostHeight)))
      if menuState.open:
        let inventory = farmWorld.state.farmer.inventory
        let objects = view.bank[ObjectsSlot]
        count = int(menu_view.drawGameMenu(
          addr commands[0], cint(count), cint(commands.len),
          menu_view.GameMenuView(
            open: true, screenWidth: hostWidth, screenHeight: hostHeight,
            tab: menuState.tab,
            selected: menuState.cursorClamp(inventory),
            notice: menuState.notice, noticeTicks: menuState.noticeTicks,
            inventory: inventory, held: menuState.held,
            menuTiles: menu_view.MenuBoxAtlas(slot: MenuChromeSlot,
              width: view.bank[MenuChromeSlot].width,
              height: view.bank[MenuChromeSlot].height),
            objects: menu_view.MenuIconTex(
              slot: ObjectsSlot, width: objects.width,
              height: objects.height))))
      discard rhiDraw(addr commands[0], count)
      if args.verifyPresent and simStep >= totalFrames:
        if not verifyPresentFrame():
          presentFidelityFailed = true
      elif not rhiPresent(0):
        stderr.writeLine "rhi present failed"
        rhiShutdown()
        quit 1
      if args.window:
        let now = platformMonotonicMillis()
        presentIntervals.add(now - lastPresent)
        lastPresent = now
      if args.screenshot.len > 0 and simStep >= totalFrames:
        when defined(bonesRhiVulkan):
          var pixels = newSeq[uint8](hostWidth * hostHeight * 4)
          var readW, readH: cint
          if bvkReadPixels(addr pixels[0], addr readW, addr readH) != 0:
            ensureParentDir(args.screenshot)
            writePpmRgba(args.screenshot, pixels, int(readW), int(readH))
            echo "screenshot: ", args.screenshot

  # Stop the device before tearing down the renderer: the desktop backend
  # logs the per-cue play counts and music underruns here, which is the
  # evidence the window gate reads. A muted run (no device) is a no-op.
  audioShutdown()

  if useRender:
    let stats = rhiStats()
    echo "rhi stats: submitted=", stats.submitted, " drawn=", stats.drawn,
         " dropped=", stats.dropped, " textures=", stats.textures
    when defined(bonesRhiVulkan):
      if not args.window:
        var pixels = newSeq[uint8](hostWidth * hostHeight * 4)
        var readW, readH: cint
        if bvkReadPixels(addr pixels[0], addr readW, addr readH) == 0:
          stderr.writeLine "bvk_read_pixels failed"
          rhiShutdown()
          quit 1
        let outW = int(readW)
        let outH = int(readH)
        ensureParentDir(args.ppm)
        writePpmRgba(args.ppm, pixels, outW, outH)
        var colors = initHashSet[uint32]()
        var nonBackground = 0
        for i in 0 ..< outW * outH:
          let base = i * 4
          let rgb = (uint32(pixels[base]) shl 16) or
                    (uint32(pixels[base + 1]) shl 8) or
                    uint32(pixels[base + 2])
          if rgb != 0x00101418'u32:
            inc nonBackground
          if colors.len < 4096:
            colors.incl rgb
        echo "ppm: ", args.ppm, " ", outW, "x", outH,
             " bytes=", outW * outH * 3,
             " colors=", colors.len, " nonBackground=", nonBackground
        if colors.len < 2 or nonBackground == 0:
          stderr.writeLine "rendered frame is empty or a single colour"
          rhiShutdown()
          quit 1
    else:
      echo "ppm: skipped (null backend has no readback)"

  if args.window:
    when defined(bonesRhiVulkan):
      rhiDetachSurface()
      when defined(sdvSdlHost):
        sdvSdlClose()
      else:
        sdvX11Close(display, windowId)
      if presentIntervals.len > 0:
        sort(presentIntervals)
        let n = presentIntervals.len
        let median = presentIntervals[n div 2]
        echo "window presents: n=", n,
             " min=", presentIntervals[0], "ms",
             " median=", median, "ms",
             " max=", presentIntervals[^1], "ms"

  document.setGameState(farmWorld.state)
  let written = document.toXml()
  let identical = written == originalXml

  echo "game date: ", seasonTitle(farmWorld.state.date)
  echo "game time: ", clock.timeString(), " (", clock.timeOfDay, ")"
  echo "loop millis: ", platformMonotonicMillis() - started

  if args.writeSave:
    ensureParentDir(savePath)
    if not writeAtomic(savePath, written):
      stderr.writeLine "saveNow failed: " & savePath
      rhiShutdown()
      quit 1
  else:
    echo "save write: skipped (use --write-save)"
  echo "farmer: x=", farmWorld.state.farmer.positionX,
       " y=", farmWorld.state.farmer.positionY
  echo "save bytes: ", written.len
  echo "save hash: 0x", toHex(fnv1a64(written), 16)
  echo "save roundtrip: ", (if identical: "identical" else: "changed")

  rhiShutdown()
  when defined(bonesRhiVulkan):
    if not arena.isNil:
      deallocShared(arena)
  if args.expect and not identical:
    stderr.writeLine "save changed but --expect-identical was requested"
    quit 1
  if presentFidelityFailed:
    stderr.writeLine "present fidelity check failed"
    quit 1
  if not audioReady:
    when defined(bonesAudioDesktop):
      quit 77
