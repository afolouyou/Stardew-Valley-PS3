## Platform services declared by the PS3 C shim (platform/ps3/main.c).
##
## This module is no longer a renderer ABI: the RHI command type, kinds and
## UI helpers come from bones_rhi (src/bones_rhi.nim), which every render
## module imports directly. What stays here is what the C shim calls or
## provides outside rendering: logging, sysutil pumping while the Nim side is
## busy loading, and the audio bridge.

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
