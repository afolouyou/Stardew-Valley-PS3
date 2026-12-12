## Platform services declared by the PS3 C shim (platform/ps3/main.c), plus
## the headless-backend branch host tests use.
##
## Render modules import bones_rhi (src/bones_rhi.nim) directly for RhiCmd,
## the command kinds and the UI helpers; this module no longer re-declares the
## RSX ABI. What stays here: logging, sysutil pumping while the Nim side is
## busy loading, the audio bridge, and - under -d:bonesRhiNull - the
## compatibility wrappers UX A added so a host test can reach the null backend
## through this module with the old cint signatures.

proc sdvLog*(message: cstring) {.importc: "sdv_log".}

## Services sysutil events while the Nim side is busy loading (init runs for
## several seconds before the frame loop starts pumping).
proc sdvPump*() {.importc: "sdv_pump".}

proc sdvAudioPlay*(cue: cint) {.importc: "sdv_audio_play", cdecl.}
proc sdvAudioMusic*(name: cstring) {.importc: "sdv_audio_music", cdecl.}
proc sdvAudioSetMasterVolume*(volume: cfloat)
  {.importc: "sdv_audio_set_master_volume", cdecl.}
proc sdvAudioSetSfxVolume*(volume: cfloat)
  {.importc: "sdv_audio_set_sfx_volume", cdecl.}
proc sdvAudioSetMusicVolume*(volume: cfloat)
  {.importc: "sdv_audio_set_music_volume", cdecl.}
proc sdvAudioGetMasterVolume*(): cfloat
  {.importc: "sdv_audio_get_master_volume", cdecl.}
proc sdvAudioGetSfxVolume*(): cfloat
  {.importc: "sdv_audio_get_sfx_volume", cdecl.}
proc sdvAudioGetMusicVolume*(): cfloat
  {.importc: "sdv_audio_get_music_volume", cdecl.}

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

  proc uiFill*(commands: ptr RhiCmd, index, maxCommands: cint,
               x, y, w, h: cint, rgb: uint32): cint =
    cint(bones_rhi.uiFill(commands, int(index), int(maxCommands),
                          int32(x), int32(y), int32(w), int32(h), rgb))
  proc uiBlend*(commands: ptr RhiCmd, index, maxCommands: cint,
                x, y, w, h: cint, argb: uint32): cint =
    cint(bones_rhi.uiBlend(commands, int(index), int(maxCommands),
                          int32(x), int32(y), int32(w), int32(h), argb))
  proc uiText*(commands: ptr RhiCmd, index, maxCommands: cint,
               x, y: cint, text: cstring, scale: cint,
               argb: uint32): cint =
    cint(bones_rhi.uiText(commands, int(index), int(maxCommands),
                          int32(x), int32(y), text, int(scale), argb))
  proc uiTextWidth*(text: cstring, scale: cint): cint =
    cint(bones_rhi.uiTextWidth(text, int(scale)))
  proc uiTextHeight*(scale: cint): cint =
    cint(bones_rhi.uiTextHeight(int(scale)))
