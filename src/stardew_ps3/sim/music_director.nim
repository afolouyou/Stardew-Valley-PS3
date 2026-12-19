## Pure music director: which track plays for a (place, season, time, rain)
## combination, plus the vanilla fade-out/fade-in envelope.
##
## No render, audio or platform imports: the host reads the returned frame and
## feeds ba_music / ba_set_music_volume. The decision table mirrors
## GameLocation.checkForMusic (GameLocation.cs:3305-3400):
##
##   - indoors: nothing (vanilla only asks for ambience from outdoor maps);
##   - rain: "rain" (GameLocation.cs:3396-3399);
##   - Town before 18:00 keeps its own theme (GameLocation.cs:3314-3324);
##   - outdoors by day: the season's day ambience (GameLocation.cs:3336-3361);
##   - outdoors after dark: the night ambience; spring's loop is reused for
##     summer and fall and winter is "none" (GameLocation.cs:3363-3393);
##   - at 02:00 or later vanilla returns without requesting anything
##     (GameLocation.cs:3355-3358), which this module reports as `none`.
##
## Darkness comes from Game1.isDarkOut (Game1.cs:4486-4489):
## getStartingToGetDarkTime is 1800 except Fall (1700) and Winter (1500)
## (Game1.cs:4501-4513), and getTrulyDarkTime adds 200 (Game1.cs:4553-4556).
##
## The envelope mirrors UpdateRequestedMusicTrack (Game1.cs:6852-6926): the
## volume drops 0.01 per update until it reaches 0, the new cue starts, then
## it rises 0.01 per update. That is ~100 updates each way and deliberately
## not a crossfade: vanilla stops the old cue before playing the new one.

import std/options

import ./[calendar, rng]

type
  MusicPlace* = enum
    ## The locations the port loads today (host/locations.nim), kept as a
    ## sim-local enum so the director never imports the host layer.
    placeFarm, placeFarmHouse, placeTown, placeBusStop, placeForest,
    placeBackwoods, placeSeedShop, placeFarmCave, placeMine, placeMountain,
    ## Shared bucket for the Town interiors (Saloon, Blacksmith, ...). They are
    ## all indoor and have no extracted track, so chooseTrack returns silence.
    placeInterior
    ## Wave 5 outdoor maps. Beach keeps its own place so the beach ambience
    ## guards (isBeach) can be fed separately; all three are outdoor.
    placeBeach, placeWoods, placeRailroad, placeTunnel
    ## Ginger Island outdoors (Island_S). Same outdoor ambience rules; no
    ## island-specific track is extracted yet, so it uses the season's day
    ## ambience like any other outdoor map.
    placeIsland

  MusicInput* = object
    ## One frame's worth of world state the director reacts to.
    place*: MusicPlace
    season*: Season
    timeOfDay*: int       ## HHMM, exactly as GameClock stores it.
    raining*: bool
    ## Ginger Island context: daylight is season-independent there
    ## (Game1.getStartingToGetDarkTime, Game1.cs:4501-4513).
    inIslandContext*: bool
    ## Mine shaft depth when place is placeMine; 0 means the lobby.
    mineLevel*: int

  MusicPhase* = enum
    musicIdle, musicFadingOut, musicFadingIn

  MusicDirector* = object
    ## Envelope state. `track` is what is audible now, `target` what the
    ## decision table wants, `level` the volume in 1/100 units (0..100).
    track*: string
    target*: string
    level*: int
    phase*: MusicPhase

  MusicFrame* = object
    ## What the host applies this update: the audible track and its volume.
    track*: string
    volume*: float
    phase*: MusicPhase

  AmbientSound* = enum
    ## The one-shot ambience GameLocation.Update can request.
    ambientNone, ambientBirds, ambientCrickets, ambientRain

  AmbienceInput* = object
    ## One update's world state for the random ambience
    ## (GameLocation.cs:4228-4243). Booleans mirror the vanilla guards so the
    ## sim never imports the host's location types.
    outdoor*: bool
    playRandomAmbient*: bool   ## GetLocationContext().PlayRandomAmbientSounds
    raining*: bool
    season*: Season
    timeOfDay*: int            ## HHMM.
    musicActiveButNotPlaying*: bool
    musicVolume*: float       ## 0..1; the rainsound guard needs > 0.
    eventUp*: bool
    isTown*: bool
    isBeach*: bool
    temporaryLocation*: bool

const
  MusicFadeSteps* = 100
    ## 0.01 per update, both directions (Game1.cs:6854, :6926).

  TrackSilence* = ""
  TrackNone* = "none"
  TrackRain* = "rain"
  TrackTown* = "springtown"
  TrackNight* = "spring_night_ambient"

  DayAmbience*: array[Season, string] = [
    "spring_day_ambient", "summer_day_ambient",
    "fall_day_ambient", "winter_day_ambient"]

  TownMusicUntil* = 1800
    ## GameLocation.cs:3314: the town theme only before 6pm.
  KeepTrackFrom* = 2500
    ## GameLocation.cs:3355: after 2am vanilla stops asking.

proc isOutdoor*(place: MusicPlace): bool =
  ## Maps on the outdoor side of GameLocation.IsOutdoors for the port's maps.
  place in {placeFarm, placeTown, placeBusStop, placeForest, placeBackwoods,
            placeMountain, placeBeach, placeWoods, placeRailroad, placeIsland}

proc mineAmbience*(mineLevel: int): string =
  ## MineShaft.checkForMusic (MineShaft.cs:3290-3313) picks an ambient loop by
  ## getMineArea(): 0/10/121/77377 -> Upper_Ambient, 40 -> Frost_Ambient,
  ## 80 -> Lava_Ambient. It runs only when `mineLevel != 120` (MineShaft.cs
  ## :3292), and the lobby (level 0) is not a shaft, so both are silence. The
  ## separate mine-song playlist (getMineSong, MineShaft.cs:3315-3342) is not
  ## modelled: the backend has one music track and the ambience is the layer
  ## the port can reproduce without a second channel.
  if mineLevel <= 0 or mineLevel == 120:
    return TrackSilence
  if mineLevel >= 40 and mineLevel < 80:
    return "Frost_Ambient"
  if mineLevel >= 80 and mineLevel < 120:
    return "Lava_Ambient"
  "Upper_Ambient"

proc startingToGetDarkTime*(season: Season, inIslandContext = false): int =
  ## Game1.getStartingToGetDarkTime (Game1.cs:4501-4513): the island context
  ## is always 18:00.
  if inIslandContext:
    return 1800
  case season
  of Fall: 1700
  of Winter: 1500
  else: 1800

proc trulyDarkTime*(season: Season, inIslandContext = false): int =
  ## Game1.getTrulyDarkTime (Game1.cs:4553-4556).
  startingToGetDarkTime(season, inIslandContext) + 200

proc isDarkOut*(input: MusicInput): bool =
  ## Game1.isDarkOut (Game1.cs:4486-4489).
  input.timeOfDay >= trulyDarkTime(input.season, input.inIslandContext)

proc isSilent(track: string): bool =
  track == TrackSilence or track == TrackNone or track == "silence"

proc chooseTrack*(input: MusicInput): Option[string] =
  ## The decision table. `none` means "keep whatever is playing" (after 2am);
  ## `some("")` means silence.
  if input.place == placeMine:
    return some(mineAmbience(input.mineLevel))
  if not input.place.isOutdoor:
    return some(TrackSilence)
  if input.raining:
    return some(TrackRain)
  if input.place == placeTown and input.timeOfDay < TownMusicUntil:
    return some(TrackTown)
  if input.timeOfDay >= KeepTrackFrom:
    return none(string)
  if input.isDarkOut:
    if input.season == Winter:
      return some(TrackNone)
    return some(TrackNight)
  some(DayAmbience[input.season])

proc initMusicDirector*(input: MusicInput): MusicDirector =
  ## Starts on the table's track at full volume; there is nothing to fade
  ## from on the first frame.
  let chosen = chooseTrack(input)
  let track = if chosen.isSome: chosen.get else: TrackSilence
  MusicDirector(track: track, target: track, level: MusicFadeSteps,
                phase: musicIdle)

proc volume*(director: MusicDirector): float =
  float(director.level) / float(MusicFadeSteps)

proc frame*(director: MusicDirector): MusicFrame =
  MusicFrame(track: director.track, volume: director.volume,
             phase: director.phase)

proc updateMusicDirector*(director: var MusicDirector,
                          input: MusicInput): MusicFrame =
  ## One update: re-evaluate the table, run the envelope, return the frame.
  let chosen = chooseTrack(input)
  if chosen.isSome:
    director.target = chosen.get
  # `none` keeps the previous target, matching vanilla's early return.

  if director.target != director.track and
     director.phase != musicFadingOut:
    director.phase = musicFadingOut
  elif director.target == director.track and
       director.phase == musicFadingOut and director.track.len > 0:
    # The request reverted before the switch: fade the current cue back in.
    director.phase = musicFadingIn

  case director.phase
  of musicFadingOut:
    dec director.level
    if director.level <= 0:
      director.level = 0
      director.track = director.target
      director.phase =
        if isSilent(director.track): musicIdle else: musicFadingIn
  of musicFadingIn:
    inc director.level
    if director.level >= MusicFadeSteps:
      director.level = MusicFadeSteps
      director.phase = musicIdle
  of musicIdle:
    discard

  director.frame

const
  BirdsChance* = 0.002
    ## GameLocation.cs:4230: SpringBirds before 20:00.
  CricketsChance* = 0.0005
    ## GameLocation.cs:4235: summer crickets after 21:00.
  RainSoundChance* = 0.00015
    ## GameLocation.cs:4240: rainsound while it rains.

proc needsAmbientRoll*(input: AmbienceInput): bool =
  ## Whether vanilla would reach a `Game1.random.NextDouble()` this update.
  ## Keeping the short-circuit order exact means the shared RNG stream stays
  ## in step with the original (GameLocation.cs:4228-4243).
  if not input.outdoor or not input.playRandomAmbient:
    return false
  if not input.raining:
    if input.timeOfDay < 2000:
      return input.musicActiveButNotPlaying and input.season != Winter
    if input.timeOfDay > 2100 and not input.isBeach and
       input.season == Summer and not input.temporaryLocation:
      return true
    return false
  not input.eventUp and input.musicVolume > 0.0 and not input.isTown

proc ambienceFor*(input: AmbienceInput, roll: float): AmbientSound =
  ## The branch result for one already-drawn random value.
  if not input.outdoor or not input.playRandomAmbient:
    return ambientNone
  if not input.raining:
    if input.timeOfDay < 2000:
      if input.musicActiveButNotPlaying and input.season != Winter and
         roll < BirdsChance:
        return ambientBirds
    elif input.timeOfDay > 2100 and not input.isBeach and
         input.season == Summer and not input.temporaryLocation and
         roll < CricketsChance:
      return ambientCrickets
  elif not input.eventUp and input.musicVolume > 0.0 and
       not input.isTown and roll < RainSoundChance:
    return ambientRain
  ambientNone

proc updateAmbience*(input: AmbienceInput,
                     rng: var CompatRandom): AmbientSound =
  ## One update of the shared sim RNG stream: draw only when a vanilla branch
  ## would, then return the requested one-shot.
  if not needsAmbientRoll(input):
    return ambientNone
  ambienceFor(input, float(rng.nextDouble()))
