## Platform services declared by the PS3 C shim (platform/ps3/main.c), plus
## the headless-backend branch host tests use.
##
## Render modules import bones_rhi (src/bones_rhi.nim) directly for RhiCmd,
## the command kinds and the UI helpers; this module no longer re-declares the
## RSX ABI. What stays here: logging, sysutil pumping while the Nim side is
## busy loading, and - under -d:bonesRhiNull - the compatibility wrappers UX A
## added so a host test can reach the null backend through this module with the
## old cint signatures. Audio moved to platform/audio.nim (bones_audio).

proc sdvLog*(message: cstring) {.importc: "sdv_log".}

## Services sysutil events while the Nim side is busy loading (init runs for
## several seconds before the frame loop starts pumping).
proc sdvPump*() {.importc: "sdv_pump".}

when defined(bonesRhiNull):
  # Host tests link bones_rhi's pure-Nim headless backend instead of the C
  # ABI (`-d:bonesRhiNull --path:<bones_rhi>/src`). The wrappers keep the
  # cint signatures the render modules were originally written against, and
  # the command type is the backend's own.
  import bones_rhi
  export RhiCmd

  proc rhiSetTextureSlot*(slot, width, height: cint,
                          rgba: pointer): cint =
    cint(bones_rhi.rhiSetTextureSlot(int(slot), int(width), int(height),
                                    rgba))
  proc rhiClearTextureSlot*(slot: cint) =
    bones_rhi.rhiClearTextureSlot(int(slot))

  # The text helpers are gone: every label in the game is laid out by
  # render/font.nim through rhiTextFont, so there is no baked-font path left to
  # shim. What remains here is the texture-slot wrapper the render modules use
  # under this define.
