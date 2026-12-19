## Wave 7 audio lane: terrain-aware footsteps, positional attenuation
## buckets and the music director's day/night/rain decisions. Pure host tests;
## the cue-registration check uses bones_audio's headless backend.

import std/[options, unittest]
import stardew_ps3/sim/[calendar, music_director, sound]
import stardew_ps3/host/locations
import stardew_ps3/platform/audio

suite "footsteps: vanilla terrain vocabulary":
  test "outdoor Type property picks the cue":
    check footstepSurface("Dirt", true, false, false) == fsSandy
    check footstepSurface("Stone", true, false, false) == fsStone
    check footstepSurface("Grass", true, false, false) == fsGrass
    check footstepSurface("Wood", true, false, false) == fsWood

  test "winter turns grass into snow":
    check footstepSurface("Grass", true, true, false) == fsSnow
    # Other surfaces are not seasonal (FarmerSprite.cs:910-919).
    check footstepSurface("Stone", true, true, false) == fsStone
    check footstepSurface("Dirt", true, true, false) == fsSandy

  test "case-insensitive, like doesTileHaveProperty":
    check footstepSurface("gRaSs", true, false, false) == fsGrass

  test "no Type property falls back to thud, or water slosh on water":
    check footstepSurface("", true, false, false) == fsThud
    check footstepSurface("", true, false, true) == fsWaterSlosh

  test "indoors is always a thud":
    # FarmerSprite.cs:921-925: the else branch ignores the terrain.
    check footstepSurface("Grass", false, false, false) == fsThud
    check footstepSurface("Stone", false, false, false) == fsThud

suite "positional attenuation buckets":
  test "close sources use the full cue":
    check attenuationBucket(1.0) == 1
    check attenuationBucket(PositionalFullGain) == 1

  test "mid distance uses the half-gain duplicate":
    check attenuationBucket(PositionalFullGain - 0.01) == 0
    check attenuationBucket(PositionalAudibleGain) == 0

  test "the far fringe is dropped":
    check attenuationBucket(PositionalAudibleGain - 0.01) == -1
    check attenuationBucket(0.0) == -1

  test "distance falloff still reaches zero at 12 tiles":
    check volumeForDistance(0.0) == 1.0
    check volumeForDistance(6.0) == 0.5
    check volumeForDistance(12.0) == 0.0

suite "music director: rain, town and night":
  test "rain wins over the season ambience":
    let input = MusicInput(place: placeFarm, season: Spring,
                           timeOfDay: 1200, raining: true)
    check chooseTrack(input).get == TrackRain

  test "town keeps its theme before 18:00":
    let input = MusicInput(place: placeTown, season: Spring,
                           timeOfDay: 1700, raining: false)
    check chooseTrack(input).get == TrackTown

  test "after dark the season's night loop plays":
    let input = MusicInput(place: placeFarm, season: Spring,
                           timeOfDay: 2100, raining: false)
    check chooseTrack(input).get == TrackNight

  test "winter night requests silence":
    let input = MusicInput(place: placeFarm, season: Winter,
                           timeOfDay: 1700, raining: false)
    check chooseTrack(input).get == TrackNone

  test "after 02:00 the request is dropped":
    let input = MusicInput(place: placeFarm, season: Spring,
                           timeOfDay: 2500, raining: false)
    check chooseTrack(input).isNone

suite "bones_audio cue table: positional duplicates":
  test "boot registers a half-gain duplicate for positional cues":
    check audioBoot("")
    let index = attenuatedCueIndex(sfxGrassStep)
    check index >= 0
    check audioCueFiles(index) == @["grassyStep.wav"]
    # The original cue still exists at its enum ordinal.
    check audioCueFiles(ord(sfxGrassStep)) == @["grassyStep.wav"]

  test "non-positional cues have no duplicate":
    check attenuatedCueIndex(sfxDoorOpen) == -1
    check attenuatedCueIndex(sfxSelect) == -1

  test "a mid-distance play hits the duplicate, a far one is dropped":
    check audioBoot("")
    let before = audioStats().plays
    audioPlayCueAt(sfxGrassStep, 0.5)
    check audioStats().plays == before + 1
    audioPlayCueAt(sfxGrassStep, 0.0)
    check audioStats().plays == before + 1
