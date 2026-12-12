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

import std/[algorithm, os, sets, strutils]
import bones_rhi
import bones_audio
import stardew_ps3/[fileio, save_xml]
import stardew_ps3/content/[data, map]
import stardew_ps3/render/[font, hud_view, menu_view, scene]
import stardew_ps3/host/[locations, services]
import stardew_ps3/platform/linux
import stardew_ps3/platform/services as platform_services
import stardew_ps3/sim/[calendar, model, types, world]
import stardew_ps3/ui/game_menu

const
  DefaultFrames = 600
  HostWidth = 1280
  HostHeight = 720

proc usage() =
  stderr.writeLine "usage: sdv_linux [--frames N] [--render-frames N] [--ppm FILE] [--window] [--menu-at N] [--screenshot FILE.ppm] [--write-save] [--spawn] [--save FILE] [--assets DIR] [--expect-identical]"
  stderr.writeLine "  defaults: frames=" & $DefaultFrames &
    ", assets resolved from SDV_ASSETS/XDG/./assets/build/ps3/run/assets"
  stderr.writeLine "  save resolved from SDV_SAVE/XDG/save.xml beside the assets"
  stderr.writeLine "  --render-frames/--window need the Vulkan build (buildlinuxvk)"

proc fnv1a64(s: string): uint64 =
  ## Stable content hash for the gate output (not persisted).
  result = 0xcbf29ce484222325'u64
  for ch in s:
    result = result xor uint64(ord(ch))
    result = result * 0x100000001b3'u64

proc parseArgs(): tuple[frames, renderFrames, menuAt: int,
                        save, assets, ppm, screenshot: string,
                        expect, window, writeSave, spawn: bool] =
  result = (DefaultFrames, 0, -1, "", "", "build/linux/frame.ppm", "",
            false, false, false, false)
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
    of "--write-save":
      result.writeSave = true
    of "--spawn":
      result.spawn = true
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
  proc bvkReadPixels(dst: pointer, outWidth, outHeight: ptr cint): cint
    {.importc: "bvk_read_pixels", cdecl.}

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
  installHostServices(HostServices(
    log: proc(message: string) = platformLog(message),
    pump: platformPump,
    playSfx: proc(cue: int) = discard,
    textWidth: proc(text: string, scale: int): int = 0))
  platformPresentHint(60)

  var display: pointer = nil
  var windowId: culong
  if args.window:
    when defined(bonesRhiVulkan):
      display = sdvX11Open(cint(HostWidth), cint(HostHeight),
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
  if not rhiInit(HostWidth, HostHeight, arena, arenaSize):
    stderr.writeLine "bones_rhi backend failed to init (last error " &
      $ord(rhiLastError()) & ")"
    quit 1
  let audioReady = audioInit(assets / "audio")
  if not audioReady:
    stderr.writeLine "audio: SKIP (no output device); continuing muted"

  let assetRoot = platformAssetRoot()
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
  let useRender = args.renderFrames > 0 or args.window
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
        if not rhiSetTextureSlot(slot, texture.width, texture.height,
                                 addr texture.rgba[0]):
          stderr.writeLine "rhi texture slot " & $slot & " upload failed"
          rhiShutdown()
          quit 1
      view.bank[slot].rgba = @[]
    if not rhiAddFramebuffer(0, HostWidth, HostHeight):
      stderr.writeLine "rhi framebuffer allocation failed"
      rhiShutdown()
      quit 1
    discard rhiSetPresentationHz(60)

  if args.window:
    when defined(bonesRhiVulkan):
      if not rhiAttachSurface(display, windowId, HostWidth, HostHeight):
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
  for frame in 0 ..< totalFrames:
    var frameInput = platformPollInput()
    if args.window:
      when defined(bonesRhiVulkan):
        if sdvX11Poll(display, windowId) != 0:
          break
        let keys = int(sdvX11Keys())
        let crossEdge = (keys and 0x10) != 0 and (previousKeys and 0x10) == 0
        let circleEdge = (keys and 0x20) != 0 and (previousKeys and 0x20) == 0
        previousKeys = keys
        if crossEdge:
          if menuState.open:
            discard menuState.closeMenu(farmWorld.state.farmer.inventory)
          else:
            menuState.openMenu()
        elif circleEdge and menuState.open:
          discard menuState.closeMenu(farmWorld.state.farmer.inventory)
        frameInput = PlayerInput(
          up: (keys and 0x01) != 0,
          down: (keys and 0x02) != 0,
          left: (keys and 0x04) != 0,
          right: (keys and 0x08) != 0,
          use: crossEdge and not menuState.open,
          running: false)
    if args.menuAt >= 0 and frame == args.menuAt and not menuState.open:
      menuState.openMenu()
    if not menuState.open:
      discard farmWorld.step(frameInput)
      discard farmWorld.advanceWorldClock(clock, FixedStepSeconds)
    if useRender:
      view.buildFarmScene(farmWorld, HostWidth, HostHeight,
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
      let hudState = HudViewState(
        screenWidth: HostWidth, screenHeight: HostHeight,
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
      if menuState.open:
        let inventory = farmWorld.state.farmer.inventory
        let objects = view.bank[ObjectsSlot]
        count = int(menu_view.drawGameMenu(
          addr commands[0], cint(count), cint(commands.len),
          menu_view.GameMenuView(
            open: true, screenWidth: HostWidth, screenHeight: HostHeight,
            tab: menuState.tab,
            selected: menuState.cursorClamp(inventory),
            notice: menuState.notice, noticeTicks: menuState.noticeTicks,
            inventory: inventory, held: menuState.held,
            objects: menu_view.MenuIconTex(
              slot: ObjectsSlot, width: objects.width,
              height: objects.height))))
      discard rhiDraw(addr commands[0], count)
      if not rhiPresent(0):
        stderr.writeLine "rhi present failed"
        rhiShutdown()
        quit 1
      if args.window:
        let now = platformMonotonicMillis()
        presentIntervals.add(now - lastPresent)
        lastPresent = now
      if args.screenshot.len > 0 and frame == totalFrames - 1:
        when defined(bonesRhiVulkan):
          var pixels = newSeq[uint8](HostWidth * HostHeight * 4)
          var readW, readH: cint
          if bvkReadPixels(addr pixels[0], addr readW, addr readH) != 0:
            ensureParentDir(args.screenshot)
            writePpmRgba(args.screenshot, pixels, int(readW), int(readH))
            echo "screenshot: ", args.screenshot

  if useRender:
    let stats = rhiStats()
    echo "rhi stats: submitted=", stats.submitted, " drawn=", stats.drawn,
         " dropped=", stats.dropped, " textures=", stats.textures
    when defined(bonesRhiVulkan):
      if not args.window:
        var pixels = newSeq[uint8](HostWidth * HostHeight * 4)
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
  if not audioReady:
    when defined(bonesAudioDesktop):
      quit 77
