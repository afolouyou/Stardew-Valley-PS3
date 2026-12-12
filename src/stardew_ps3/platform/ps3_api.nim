## Thin Nim declarations for the bones_rhi C ABI and its UI helpers.
## The backend (bones_rhi/src/rsx) is compiled into the build; the PS3 entry
## point is platform/ps3/main.c, which calls the exported sdv_* procs below.
##
## Host tests can link the headless backend instead of the C ABI with
## `-d:bonesRhiNull --path:<bones_rhi>/src`; the command type and the UI
## helpers then come straight from bones_rhi's pure-Nim null backend.

const
  RhiUvScale* = 65536
  RhiFillRect* = 1'u32
  RhiTexturedQuad* = 2'u32
  RhiBlendRect* = 3'u32
  RhiTexturedQuadUi* = 4'u32
  RhiTexturedQuadAlpha* = 5'u32
  RhiSetClip* = 6'u32
  RhiResetClip* = 7'u32
  RhiCommandKindMask* = 0xff'u32
  RhiTextureSlotShift* = 8
  RhiPresentation30* = 30
  RhiPresentation60* = 60

when defined(bonesRhiNull):
  # Host tests link bones_rhi's pure-Nim headless backend instead of the C
  # ABI (`-d:bonesRhiNull --path:<bones_rhi>/src`). The wrappers keep the
  # cint signatures the render modules were written against, and the command
  # type is the backend's own.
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
else:
  type
    RhiCmd* {.importc: "RhiCmd", header: "rhi.h", bycopy.} = object
      kind*: uint32
      x*, y*, w*, h*: int32
      u0*, v0*, u1*, v1*: int32
      color*: uint32

  proc rhiSetTextureSlot*(slot, width, height: cint,
                          rgba: pointer): cint
    {.importc: "rhi_set_texture_slot", header: "rhi.h".}
  proc rhiClearTextureSlot*(slot: cint)
    {.importc: "rhi_clear_texture_slot", header: "rhi.h".}

  proc uiFill*(commands: ptr RhiCmd, index, maxCommands: cint,
               x, y, w, h: cint, rgb: uint32): cint
    {.importc: "rhi_ui_fill", header: "rhi.h".}
  proc uiBlend*(commands: ptr RhiCmd, index, maxCommands: cint,
                x, y, w, h: cint, argb: uint32): cint
    {.importc: "rhi_ui_blend", header: "rhi.h".}
  proc uiText*(commands: ptr RhiCmd, index, maxCommands: cint,
               x, y: cint, text: cstring, scale: cint,
               argb: uint32): cint
    {.importc: "rhi_ui_text", header: "rhi.h".}
  proc uiTextWidth*(text: cstring, scale: cint): cint
    {.importc: "rhi_ui_text_width", header: "rhi.h".}
  proc uiTextHeight*(scale: cint): cint
    {.importc: "rhi_ui_text_height", header: "rhi.h".}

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
