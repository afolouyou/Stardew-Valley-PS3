## Callback surface between the host layer and the PS3 platform ABI.
##
## host/* modules (locations, dialogue, clock) must stay free of
## platform/ps3_api imports so they can be compiled and reasoned about without
## the PS3 C ABI. The console entry point (ps3_main) installs the concrete
## implementations once at boot; host tests simply leave them unset and the
## helpers become no-ops (textWidth falls back to 0).
##
## Cues travel as plain ints on purpose: the Sfx enum lives in host/locations,
## and services must not import the module that imports it.

type
  HostServices* = object
    log*: proc(message: string)
    pump*: proc()
    playSfx*: proc(cue: int)
    textWidth*: proc(text: string, scale: int): int

var hostServices*: HostServices

proc installHostServices*(services: HostServices) =
  ## Set once from sdvInit before any location/dialogue work starts.
  hostServices = services

proc hostLog*(message: string) =
  if not hostServices.log.isNil:
    hostServices.log(message)

proc hostPump*() =
  if not hostServices.pump.isNil:
    hostServices.pump()

proc hostPlaySfx*(cue: int) =
  if not hostServices.playSfx.isNil:
    hostServices.playSfx(cue)

proc hostTextWidth*(text: string, scale: int): int =
  ## Font width for wrapping. Unset in host tests (returns 0) because the real
  ## measurement is the bones_rhi UI helper owned by the platform layer.
  if not hostServices.textWidth.isNil:
    hostServices.textWidth(text, scale)
  else:
    0
