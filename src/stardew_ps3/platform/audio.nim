## Game-side adapter over bones_audio.
##
## The cue table is generated from the audio manifest (platform/audio_cues.nim),
## so the Sfx enum is the only cue id source and there is no second table in C.
## Registration happens once at boot; playing, music and volumes are forwarded
## to bones_audio with no allocation per cue afterwards.
##
## On the host the backend is bones_audio's headless one (-d:bonesAudioNull);
## on the PS3 it is bindings/audio.h backed by src/ps3/audio.c.
##
## A machine without the bones_audio checkout builds with -d:sdvNoAudio
## (tools/build_ps3.sh adds it when the checkouts are missing) and this module
## exposes the same surface as no-ops, so the game boots silent.

import ../host/locations

when defined(sdvNoAudio):
  proc audioBoot*(root: string): bool =
    ## No audio backend in this build; the caller keeps running muted.
    false

  proc audioPlayCue*(sfx: Sfx) = discard
  proc audioPlayCueAt*(sfx: Sfx, volume: float) = discard
  proc audioCueIndex*(sfx: Sfx): int = ord(sfx)
  proc audioMusic*(name: string) = discard
  proc audioUpdate*() = discard
  proc audioSetMasterVolume*(volume: float) = discard
  proc audioSetSfxVolume*(volume: float) = discard
  proc audioSetMusicVolume*(volume: float) = discard
  proc audioGetMasterVolume*(): float = 0.0
  proc audioGetSfxVolume*(): float = 0.0
  proc audioGetMusicVolume*(): float = 0.0
  proc audioReady*(): bool = false
  proc audioShutdown*() = discard
else:
  import bones_audio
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

  proc audioPlayCueAt*(sfx: Sfx, volume: float) =
    ## Positional play. bones_audio's ABI only exposes `ba_play(int cue)`
    ## (bindings/audio.h), with no per-voice gain, so the distance factor can
    ## only gate silence today: a sound beyond 12 tiles is dropped instead of
    ## played at the wrong volume. Once the backend grows `ba_play_at(cue,
    ## gain)` this is the one place that forwards `volume`.
    if volume <= 0.0:
      return
    audioPlay(ord(sfx))

  proc audioCueIndex*(sfx: Sfx): int =
    ## The cue id a Sfx maps to: its enum ordinal, shared by the C table, the
    ## manifest join and the save/log output.
    ord(sfx)
