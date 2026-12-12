## Shared platform-service interface for the console and Linux hosts.
##
## The game core (and host/*) only sees these callbacks; platform/linux and
## platform/ps3 install the concrete implementations. Nothing here imports the
## PS3 ABI or the Linux filesystem helpers, so sim/host code stays portable.

import ../sim/types

type
  PlatformServices* = object
    monotonicMillis*: proc(): int64
    log*: proc(line: string)
    pump*: proc()
    assetRoot*: proc(): string
    saveRoot*: proc(): string
    pollInput*: proc(): PlayerInput
    presentHint*: proc(hz: int)

var platformServices*: PlatformServices

proc installPlatformServices*(services: PlatformServices) =
  platformServices = services

proc platformMonotonicMillis*(): int64 =
  if not platformServices.monotonicMillis.isNil:
    platformServices.monotonicMillis()
  else:
    0

proc platformLog*(line: string) =
  if not platformServices.log.isNil:
    platformServices.log(line)

proc platformLog*(line: cstring) =
  ## Compatibility for callers that still build a cstring literal.
  platformLog($line)

proc platformPump*() =
  if not platformServices.pump.isNil:
    platformServices.pump()

proc platformAssetRoot*(): string =
  if not platformServices.assetRoot.isNil:
    platformServices.assetRoot()
  else:
    ""

proc platformSaveRoot*(): string =
  if not platformServices.saveRoot.isNil:
    platformServices.saveRoot()
  else:
    ""

proc platformPollInput*(): PlayerInput =
  if not platformServices.pollInput.isNil:
    platformServices.pollInput()
  else:
    PlayerInput()

proc platformPresentHint*(hz: int) =
  if not platformServices.presentHint.isNil:
    platformServices.presentHint(hz)
