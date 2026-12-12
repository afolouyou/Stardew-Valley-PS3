## Game-side adapter over bones_audio.
##
## The cue table is generated from the audio manifest (platform/audio_cues.nim),
## so the Sfx enum is the only cue id source and there is no second table in C.
## Registration happens once at boot; playing, music and volumes are forwarded
## to bones_audio with no allocation per cue afterwards.
##
## On the host the backend is bones_audio's headless one (-d:bonesAudioNull);
## on the PS3 it is bindings/audio.h backed by src/ps3/audio.c.

import bones_audio
import ../host/locations
import ./audio_cues

export bones_audio

proc audioBoot*(root: string): bool =
  ## Start the device, register every Sfx cue and restore the volumes the old
  ## PS3 bridge used to start with (master 0.85, sfx 0.90, music 0.55).
  ## bones_audio's own default master is 1.0, so setting 0.85 here keeps the
  ## existing loudness.
  if not audioInit(root):
    return false
  for sfx in Sfx:
    if sfx == sfxNone:
      continue
    let definition = AudioCueDefs[sfx]
    discard audioCue(ord(sfx), definition.gain, definition.files)
  audioSetMasterVolume(0.85)
  audioSetSfxVolume(0.90)
  audioSetMusicVolume(0.55)
  true

proc audioPlayCue*(sfx: Sfx) =
  ## Forward a game cue to the registered table (sfxNone is unregistered and
  ## therefore ignored by the backend).
  audioPlay(ord(sfx))

proc audioCueIndex*(sfx: Sfx): int =
  ## The cue id a Sfx maps to: its enum ordinal, shared by the C table, the
  ## manifest join and the save/log output.
  ord(sfx)
