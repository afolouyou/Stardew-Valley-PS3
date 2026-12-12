## Headless Linux platform services for the host entry point.
##
## The PS3 host gets log/pump/paths from platform/ps3_api and /app_home. The
## Linux host has no sysutil and no fixed install root, so this module owns the
## minimum platform surface the game core needs:
##   * log to stderr, pump as a no-op (there is no RSX event queue);
##   * a monotonic clock source for future pacing;
##   * XDG-based asset/save resolution with a build-tree fallback.
##
## Host-only: sim modules never import this file.

import std/[monotimes, os]
import ./services
import ../sim/types

const AppDirName* = "stardew-ps3"

proc xdgDataDir*(): string =
  ## $XDG_DATA_HOME/stardew-ps3, or ~/.local/share/stardew-ps3.
  let xdg = getEnv("XDG_DATA_HOME")
  if xdg.len > 0:
    xdg / AppDirName
  else:
    getHomeDir() / ".local" / "share" / AppDirName

proc linuxLog*(message: string) =
  stderr.writeLine("[linux] " & message)

proc linuxPump*() =
  ## No sysutil callbacks to service in the headless host.
  discard

proc monotonicMillis*(): int64 =
  ## Milliseconds from an arbitrary monotonic origin. Used by the frame loop
  ## when a caller wants wall-clock pacing; the 600-frame gate runs unpaced.
  getMonoTime().ticks div 1_000_000

proc resolveAssetRoot*(explicit = ""): string =
  ## First directory that contains both data/ and maps/. Order: explicit
  ## argument, SDV_ASSETS, XDG data dir, ./assets, the staged PS3 runtime.
  var candidates: seq[string]
  if explicit.len > 0:
    candidates.add explicit
  let envAssets = getEnv("SDV_ASSETS")
  if envAssets.len > 0:
    candidates.add envAssets
  candidates.add xdgDataDir() / "assets"
  candidates.add "assets"
  candidates.add "build/ps3/run/assets"
  for candidate in candidates:
    if dirExists(candidate / "data") and dirExists(candidate / "maps"):
      return absolutePath(candidate)
  ""

proc resolveSavePath*(assetsRoot, explicit = ""): string =
  ## Explicit --save wins, then SDV_SAVE, then the XDG data dir, then the
  ## working tree, then beside the staged assets. The returned path may not
  ## exist yet; the caller decides whether to seed or fail.
  if explicit.len > 0:
    return absolutePath(explicit)
  let envSave = getEnv("SDV_SAVE")
  if envSave.len > 0:
    return absolutePath(envSave)
  let xdgSave = xdgDataDir() / "save.xml"
  if fileExists(xdgSave):
    return xdgSave
  if fileExists("save.xml"):
    return absolutePath("save.xml")
  if assetsRoot.len > 0:
    let staged = parentDir(assetsRoot) / "save.xml"
    if fileExists(staged):
      return staged
  xdgSave

proc ensureParentDir*(path: string) =
  let parent = parentDir(path)
  if parent.len > 0 and not dirExists(parent):
    createDir(parent)

proc installLinuxPlatformServices*(assetRoot, saveRoot: string) =
  ## Fill the shared platform interface with the headless Linux behaviour.
  installPlatformServices(PlatformServices(
    monotonicMillis: monotonicMillis,
    log: linuxLog,
    pump: linuxPump,
    assetRoot: proc(): string = assetRoot,
    saveRoot: proc(): string = saveRoot,
    pollInput: proc(): PlayerInput = PlayerInput(),
    presentHint: proc(hz: int) = discard))
