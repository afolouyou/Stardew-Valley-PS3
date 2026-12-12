## PS3 implementation of the shared platform services.
##
## Thin adapter over the C ABI (sdv_log/sdv_pump) plus the roots resolved in
## ps3_main's sdvInit. The pad is delivered as sdv_tick arguments by
## platform/ps3/main.c, so pollInput stays an empty stub here; the frame loop
## keeps owning input.

import ../sim/types
import ./[ps3_api, services]

var
  ps3AssetRoot = ""
  ps3SaveRoot = ""

proc setPs3Paths*(assetRoot, saveRoot: string) =
  ## Called by ps3_main once the install root has been resolved.
  ps3AssetRoot = assetRoot
  ps3SaveRoot = saveRoot

proc installPs3PlatformServices*() =
  installPlatformServices(PlatformServices(
    monotonicMillis: proc(): int64 = 0,  # the C frame loop owns pacing
    log: proc(line: string) = sdvLog(line.cstring),
    pump: sdvPump,
    assetRoot: proc(): string = ps3AssetRoot,
    saveRoot: proc(): string = ps3SaveRoot,
    pollInput: proc(): PlayerInput = PlayerInput(),
    presentHint: proc(hz: int) = discard))
