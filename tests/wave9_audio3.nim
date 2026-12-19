## Wave 9 audio lane: the full wave8 cue table, snow/water footsteps and the
## mine ambience decision. Pure host tests; cue registration uses bones_audio's
## headless backend through platform/audio.

import std/[options, unittest]
import stardew_ps3/sim/[calendar, music_director, sound]
import stardew_ps3/host/locations
import stardew_ps3/platform/audio

suite "wave8 cue table":
  test "every Sfx has a registered cue and fits BA_MAX_CUES":
    check audioBoot("")
    for sfx in Sfx:
      if sfx == sfxNone:
        continue
      check audioCueFiles(ord(sfx)).len > 0
    # The positional duplicates start after the enum and still fit the
    # backend's 64-cue contract (BA_MAX_CUES, bindings/audio.h).
    check ord(high(Sfx)) < 64
    check attenuatedCueIndex(sfxHoe) >= 0
    check attenuatedCueIndex(sfxHoe) < 64

  test "new terrain and tool cues resolve to the wave8 clips":
    check audioBoot("")
    check audioCueFiles(ord(sfxSnowStep)) == @["snowyStep.wav"]
    check audioCueFiles(ord(sfxAxe)) == @["axchop.wav"]
    check audioCueFiles(ord(sfxHammer)) == @["hammer.wav"]
    check audioCueFiles(ord(sfxThunder)) == @["thunder.wav"]
    check audioCueFiles(ord(sfxWaterSlosh)).len == 3

suite "mine ambience":
  test "area ranges follow MineShaft.getMineArea":
    # MineShaft.cs:3290-3313 (checkForMusic) and :3787 (getMineArea).
    check mineAmbience(0) == ""
    check mineAmbience(1) == "Upper_Ambient"
    check mineAmbience(39) == "Upper_Ambient"
    check mineAmbience(40) == "Frost_Ambient"
    check mineAmbience(79) == "Frost_Ambient"
    check mineAmbience(80) == "Lava_Ambient"
    check mineAmbience(119) == "Lava_Ambient"
    check mineAmbience(120) == ""          # checkForMusic skips level 120
    check mineAmbience(121) == "Upper_Ambient"

  test "chooseTrack routes placeMine through the mine ambience":
    let input = MusicInput(place: placeMine, season: Spring, timeOfDay: 1200,
                           mineLevel: 45)
    check chooseTrack(input).get == "Frost_Ambient"
