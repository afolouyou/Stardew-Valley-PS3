## Thin Nim declarations for the ps3_rsx2d C ABI and its UI helpers.
## The library is linked as a static archive; the PS3 entry point is in
## platform/ps3/main.c, which calls the exported sdv_* procs below.

type
  Rsx2dCmd* {.importc: "ps3_rsx2d_cmd", header: "ps3_rsx2d.h",
              bycopy.} = object
    kind*: uint32
    x*, y*, w*, h*: int32
    u0*, v0*, u1*, v1*: int32
    color*: uint32

const
  Rsx2dUvScale* = 65536
  Rsx2dFillRect* = 1'u32
  Rsx2dTexturedQuad* = 2'u32
  Rsx2dBlendRect* = 3'u32
  Rsx2dTexturedQuadUi* = 4'u32
  Rsx2dTexturedQuadAlpha* = 5'u32
  Rsx2dSetClip* = 6'u32
  Rsx2dResetClip* = 7'u32
  Rsx2dCommandKindMask* = 0xff'u32
  Rsx2dTextureSlotShift* = 8
  Rsx2dPresentation30* = 30
  Rsx2dPresentation60* = 60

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

proc rsx2dSetTextureSlot*(slot, width, height: cint,
                          rgba: pointer): cint
  {.importc: "ps3_rsx2d_set_texture_slot", header: "ps3_rsx2d.h".}
proc rsx2dClearTextureSlot*(slot: cint)
  {.importc: "ps3_rsx2d_clear_texture_slot", header: "ps3_rsx2d.h".}

proc uiFill*(commands: ptr Rsx2dCmd, index, maxCommands: cint,
             x, y, w, h: cint, rgb: uint32): cint
  {.importc: "ps3_rsx2d_ui_fill", header: "ps3_rsx2d_ui.h".}
proc uiBlend*(commands: ptr Rsx2dCmd, index, maxCommands: cint,
              x, y, w, h: cint, argb: uint32): cint
  {.importc: "ps3_rsx2d_ui_blend", header: "ps3_rsx2d_ui.h".}
proc uiText*(commands: ptr Rsx2dCmd, index, maxCommands: cint,
             x, y: cint, text: cstring, scale: cint,
             argb: uint32): cint
  {.importc: "ps3_rsx2d_ui_text", header: "ps3_rsx2d_ui.h".}
proc uiTextWidth*(text: cstring, scale: cint): cint
  {.importc: "ps3_rsx2d_ui_text_width", header: "ps3_rsx2d_ui.h".}
proc uiTextHeight*(scale: cint): cint
  {.importc: "ps3_rsx2d_ui_text_height", header: "ps3_rsx2d_ui.h".}
