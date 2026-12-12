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

import std/[os, strutils]
import bones_rhi
import bones_audio
import stardew_ps3/[fileio, save_xml]
import stardew_ps3/content/[data, map]
import stardew_ps3/host/services
import stardew_ps3/platform/linux
import stardew_ps3/platform/services as platform_services
import stardew_ps3/sim/[calendar, model, types, world]

const
  DefaultFrames = 600
  HostWidth = 1280
  HostHeight = 720

proc usage() =
  stderr.writeLine "usage: sdv_linux [--frames N] [--save FILE] [--assets DIR] [--expect-identical]"
  stderr.writeLine "  defaults: frames=" & $DefaultFrames &
    ", assets resolved from SDV_ASSETS/XDG/./assets/build/ps3/run/assets"
  stderr.writeLine "  save resolved from SDV_SAVE/XDG/save.xml beside the assets"

proc fnv1a64(s: string): uint64 =
  ## Stable content hash for the gate output (not persisted).
  result = 0xcbf29ce484222325'u64
  for ch in s:
    result = result xor uint64(ord(ch))
    result = result * 0x100000001b3'u64

proc parseArgs(): tuple[frames: int, save, assets: string, expect: bool] =
  result = (DefaultFrames, "", "", false)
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
    of "-h", "--help":
      usage(); quit 0
    else:
      stderr.writeLine "unknown argument: " & paramStr(i)
      usage(); quit 2
    inc i

proc seasonTitle(date: GameDate): string =
  capitalizeAscii(seasonName(date.season)) & " " & $date.day &
    ", Year " & $date.year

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

  if not rhiInit(HostWidth, HostHeight, nil, 0):
    stderr.writeLine "bones_rhi null backend failed to init"
    quit 1
  if not audioInit(assets / "audio"):
    stderr.writeLine "bones_audio null backend failed to init"
    quit 1

  let assetRoot = platformAssetRoot()
  let content = loadContent(assetRoot / "data")
  let farmMap = loadMap(assetRoot / "maps" / "Farm.json")
  let document = loadSaveXml(originalXml)
  let summary = document.summary()
  let seed = int32(summary.uniqueIDForThisGame and 0x7fff_ffff'u64)
  let farmWorld = newFarmWorld(farmMap, document.state, content, seed)
  var clock = newGameClock()

  echo "linux host: assets=", assets
  echo "linux host: save=", savePath
  echo "linux host: frames=", args.frames

  let started = platformMonotonicMillis()
  for _ in 0 ..< args.frames:
    # No pad in this gate: the platform's empty poll still drives the same
    # fixed-step movement/NPC path, and the clock dispatch ticks machines once
    # per ten-minute boundary.
    discard farmWorld.step(platformPollInput())
    discard farmWorld.advanceWorldClock(clock, FixedStepSeconds)

  document.setGameState(farmWorld.state)
  let written = document.toXml()
  let identical = written == originalXml

  echo "game date: ", seasonTitle(farmWorld.state.date)
  echo "game time: ", clock.timeString(), " (", clock.timeOfDay, ")"
  echo "loop millis: ", platformMonotonicMillis() - started

  ensureParentDir(savePath)
  if not writeAtomic(savePath, written):
    stderr.writeLine "saveNow failed: " & savePath
    rhiShutdown()
    quit 1
  echo "save bytes: ", written.len
  echo "save hash: 0x", toHex(fnv1a64(written), 16)
  echo "save roundtrip: ", (if identical: "identical" else: "changed")

  rhiShutdown()
  if args.expect and not identical:
    stderr.writeLine "save changed but --expect-identical was requested"
    quit 1
