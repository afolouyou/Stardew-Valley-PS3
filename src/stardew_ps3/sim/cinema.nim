## Pure movie theater rules.
##
## Vanilla anchors (read from the 1.6.15 decompilation):
##   * MovieTheater.cs:967-1101   today's movie rotation (season/year filters,
##                               28 movies per season, day index)
##   * MovieTheater.cs:1236-1288  reaction lookup and the love/like/dislike
##                               response (default "like")
##   * MovieTheater.cs:328-413   concession taste ladder (NPC row, then "*",
##                               then the concession's own tags)
##   * MovieTheater.cs:1721-1803 concession list for a guest (1 love, 2 like,
##                               1 dislike, fill to 5, shuffle)
##   * MovieTheater.cs:69-83     friendship constants and the 9:00-21:00 hours
##   * MovieTheaterScreeningEvent.cs:754-851  movie and concession friendship
##
## Everything here is deterministic and presentation-free: no map, no save
## and no RSX. The host owns the menu, the wallet and the friendship table.

import std/[algorithm, math, options, strutils, tables]

import ../content/cinema_data
import ./[calendar, rng]

const
  MovieLoveFriendship* = 200      ## MovieTheater.cs:71
  MovieLikeFriendship* = 100      ## MovieTheater.cs:73
  MovieDislikeFriendship* = 0     ## MovieTheater.cs:75
  ConcessionLoveFriendship* = 50  ## MovieTheater.cs:77
  ConcessionLikeFriendship* = 25  ## MovieTheater.cs:79
  ConcessionDislikeFriendship* = 0 ## MovieTheater.cs:81
  TheaterOpenTime* = 900          ## MovieTheater.cs:81
  TheaterCloseTime* = 2100        ## MovieTheater.cs:83
  MovieTicketPrice* = 500         ## Data/Objects (O)809 "Movie Ticket"
  CraneGamePrice* = 500          ## MovieTheater.cs:1907-1918
  ConcessionsPerGuest* = 5       ## MovieTheater.cs:1729-1731 (num4)

type
  ScreeningPlan* = object
    ## One guest's whole visit: movie response plus the concession response.
    npcName*: string
    movieId*: string
    response*: string           ## love / like / dislike / reject
    movieFriendship*: int
    concessionId*: string
    concessionTaste*: string    ## love / like / dislike
    concessionFriendship*: int
    beforeText*: string
    duringText*: string
    afterText*: string

  CinemaVisit* = object
    ## Runtime visit state the host keeps between ticks (never saved).
    guest*: string
    movieId*: string
    patrons*: seq[string]
    concessions*: Table[string, string]  ## NPC name -> concession id
    plans*: seq[ScreeningPlan]
    sceneIndex*: int
    ticketBought*: bool

proc cinemaTotalDays*(date: GameDate): int =
  ## WorldDate.TotalDays: day 1 of year 1 is day 1 in vanilla, but only the
  ## differences matter here (week and relative-year math).
  (date.year - 1) * DaysPerSeason * 4 +
    ord(date.season) * DaysPerSeason + (date.day - 1)

proc cinemaTotalWeeks*(date: GameDate): int =
  ## Farmer.lastSeenMovieWeek is compared against Game1.Date.TotalWeeks.
  cinemaTotalDays(date) div 7

proc seasonIndex*(season: Season): int = ord(season)

proc movieSeasonMatches*(movie: MovieDef, season: Season): bool =
  ## MovieTheater.MovieSeasonMatches (MovieTheater.cs:1091-1099): an empty
  ## Season list plays in every season.
  if movie.seasons.len == 0:
    return true
  seasonIndex(season) in movie.seasons

proc movieYearMatches*(movie: MovieDef, relativeYear: int): bool =
  ## MovieTheater.MovieYearMatches (MovieTheater.cs:1071-1089). The relative
  ## year is 0 in the year the theater was built. A modulus below 1 is invalid
  ## and excludes the movie (the game logs a warning).
  if movie.yearModulus == 0:
    return true
  if movie.yearModulus < 1:
    return false
  relativeYear mod movie.yearModulus == movie.yearRemainder

proc moviesForSeason*(data: CinemaData, date: GameDate,
                      theaterBuilt: GameDate,
                      uniqueGameId: int): seq[string] =
  ## MovieTheater.GetMoviesForSeason: season+year matches, then season only,
  ## then every movie. More than 28 entries are shuffled with
  ## Utility.CreateRandom(uniqueIDForThisGame, season, year) and truncated.
  let relativeYear = date.year - theaterBuilt.year
  var list: seq[string]
  for movie in data.movies:
    if movieSeasonMatches(movie, date.season) and
       movieYearMatches(movie, relativeYear):
      list.add movie.id
  if list.len == 0:
    for movie in data.movies:
      if movieSeasonMatches(movie, date.season):
        list.add movie.id
  if list.len == 0:
    for movie in data.movies:
      list.add movie.id
  if list.len > 28:
    var rng = createRandom(float(uniqueGameId), float(seasonIndex(date.season)),
                           float(date.year))
    rng.shuffle(list)
    list.setLen(28)
  list

proc movieForDate*(data: CinemaData, date: GameDate,
                   theaterBuilt: GameDate,
                   uniqueGameId: int): string =
  ## MovieTheater.GetMovieForDate (MovieTheater.cs:1020-1032):
  ## index = ceil(day / (28 / count)) - 1, modulo count.
  var list = moviesForSeason(data, date, theaterBuilt, uniqueGameId)
  if list.len == 0:
    return ""
  let num = 28.0 / float(list.len)
  let index = (int(math.ceil(float(date.day) / num)) - 1) mod list.len
  list[(index + list.len) mod list.len]

proc upcomingMovieForDate*(data: CinemaData, date: GameDate,
                           theaterBuilt: GameDate,
                           uniqueGameId: int): string =
  ## MovieTheater.GetUpcomingMovieForDate (MovieTheater.cs:1041-1069): the
  ## next different movie in this season's list, else the first different one
  ## of the season 28 days later.
  let today = movieForDate(data, date, theaterBuilt, uniqueGameId)
  var list = moviesForSeason(data, date, theaterBuilt, uniqueGameId)
  var seen = false
  for id in list:
    if id == today:
      seen = true
    elif seen:
      return id
  var later = date
  for _ in 0 ..< DaysPerSeason:
    advanceDay(later)
  list = moviesForSeason(data, later, theaterBuilt, uniqueGameId)
  for id in list:
    if id != today:
      return id
  if list.len > 0:
    list[0]
  else:
    ""

proc theaterOpen*(timeOfDay: int): bool =
  ## GameLocation.cs:10100-10108 rejects `< 900` and `> 2100`.
  timeOfDay >= TheaterOpenTime and timeOfDay <= TheaterCloseTime

proc hasSeenMovieThisWeek*(lastSeenMovieWeek, currentWeek: int): bool =
  ## GameLocation.cs:10109-10113: one movie per week per farmer.
  lastSeenMovieWeek >= currentWeek

proc reactionApplies*(movie: MovieDef, reaction: MovieReaction,
                     patronNames: openArray[string],
                     response = "", priorResponse = ""): bool =
  ## The tag matcher behind MovieReaction.ShouldApplyToMovie. The GameData
  ## assembly is not part of the decompilation, so the rules below are
  ## inferred from the shipped data and the call sites
  ## (MovieTheater.cs:1275, :1303):
  ##   * "*" always matches;
  ##   * the movie id and any of its Tags match;
  ##   * "love"/"like"/"dislike" match the already resolved response (only
  ##     passed by the 3-argument call);
  ##   * "seen_<x>" matches a previous response (kept by the caller);
  ##   * a non-empty Whitelist requires every named NPC to be a patron.
  for name in reaction.whitelist:
    if name notin patronNames:
      return false
  let tag = reaction.tag
  if tag == "*" or tag == movie.id:
    return true
  if tag in movie.tags:
    return true
  if tag in ["love", "like", "dislike"]:
    return response.len > 0 and response == tag
  if tag.startsWith("seen_"):
    return priorResponse.len > 0 and priorResponse == tag[5 .. ^1]
  false

proc responseForMovie*(data: CinemaData, movie: MovieDef, npcName: string,
                       patronNames: openArray[string],
                       priorResponse = ""): string =
  ## MovieTheater.GetResponseForMovie (MovieTheater.cs:1257-1288): the first
  ## applicable reaction with a non-empty Response wins; the default is
  ## "like". A character with no reaction row keeps the default.
  result = "like"
  let character = data.reactionData(npcName)
  if character.isNone:
    return
  for reaction in character.get.reactions:
    if reactionApplies(movie, reaction, patronNames, priorResponse = priorResponse):
      if reaction.response.len > 0:
        result = reaction.response
        break

proc movieFriendship*(response: string): int =
  case response
  of "love": MovieLoveFriendship
  of "like": MovieLikeFriendship
  of "dislike", "reject": MovieDislikeFriendship
  else: MovieLikeFriendship

proc concessionFriendship*(taste: string): int =
  case taste
  of "love": ConcessionLoveFriendship
  of "like": ConcessionLikeFriendship
  of "dislike": ConcessionDislikeFriendship
  else: ConcessionLikeFriendship

proc concessionTasteFor*(data: CinemaData, npcName: string,
                         concession: ConcessionDef): string =
  ## MovieTheater.GetConcessionTasteForCharacter (MovieTheater.cs:328-413).
  ## The named NPC row wins, then the "*" row, and each step checks the
  ## concession's Name before its Tags. The default is "like".
  result = "like"
  let fallback = data.tastes.getOrDefault("*")
  var hasFallback = data.tastes.hasKey("*")
  if not data.tastes.hasKey(npcName):
    return
  let taste = data.tastes[npcName]
  # 1. Name against the NPC row.
  if taste.lovedTags.contains(concession.name): return "love"
  if taste.likedTags.contains(concession.name): return "like"
  if taste.dislikedTags.contains(concession.name): return "dislike"
  # 2. Name against the "*" row.
  if hasFallback:
    if fallback.lovedTags.contains(concession.name): return "love"
    if fallback.likedTags.contains(concession.name): return "like"
    if fallback.dislikedTags.contains(concession.name): return "dislike"
  # 3. Tags against the NPC row, then the "*" row.
  for tag in concession.tags:
    if taste.lovedTags.contains(tag): return "love"
    if taste.likedTags.contains(tag): return "like"
    if taste.dislikedTags.contains(tag): return "dislike"
    if hasFallback:
      if fallback.lovedTags.contains(tag): return "love"
      if fallback.likedTags.contains(tag): return "like"
      if fallback.dislikedTags.contains(tag): return "dislike"

proc concessionsForGuest*(data: CinemaData, npcName: string,
                          rng: var CompatRandom,
                          isJojaTheater = false): seq[string] =
  ## MovieTheater.GetConcessionsForGuest(string) (MovieTheater.cs:1721-1803):
  ## shuffle the catalogue, take 1 loved, 2 liked, 1 disliked, fill to five,
  ## optionally force Joja Corn, then shuffle the result. Stardrop Sorbet is
  ## only accepted as a love 33% of the time.
  var pool = data.concessions
  rng.shuffle(pool)
  var chosen: seq[string]
  for _ in 0 ..< 1:
    for i in 0 ..< pool.len:
      let concession = pool[i]
      if concessionTasteFor(data, npcName, concession) == "love" and
         (concession.name != "Stardrop Sorbet" or rng.nextDouble() < 0.33):
        chosen.add concession.id
        pool.delete i
        break
  for _ in 0 ..< 2:
    for i in 0 ..< pool.len:
      if concessionTasteFor(data, npcName, pool[i]) == "like":
        chosen.add pool[i].id
        pool.delete i
        break
  for _ in 0 ..< 1:
    for i in 0 ..< pool.len:
      if concessionTasteFor(data, npcName, pool[i]) == "dislike":
        chosen.add pool[i].id
        pool.delete i
        break
  while chosen.len < ConcessionsPerGuest and pool.len > 0:
    chosen.add pool[0].id
    pool.delete 0
  if isJojaTheater and "JojaCorn" notin chosen:
    for concession in pool:
      if concession.name == "JojaCorn":
        chosen.add concession.id
        break
  rng.shuffle(chosen)
  chosen

proc specialTextFor*(data: CinemaData, movie: MovieDef, npcName: string,
                      patronNames: openArray[string],
                      response: string): MovieSpecialText =
  ## BeforeMovie/DuringMovie/AfterMovie text from the first applicable
  ## reaction that carries one (MovieTheater.cs:1290-1339).
  let character = data.reactionData(npcName)
  if character.isNone:
    return
  for reaction in character.get.reactions:
    if not reactionApplies(movie, reaction, patronNames, response):
      continue
    if reaction.special.beforeMovie.len > 0 or
       reaction.special.duringMovie.len > 0 or
       reaction.special.afterMovie.len > 0:
      return reaction.special
  MovieSpecialText()

proc planScreening*(data: CinemaData, movie: MovieDef, guests: openArray[string],
                    patrons: openArray[string],
                    concessions: Table[string, string],
                    priorResponses: Table[string, string] = initTable[string, string]()): seq[ScreeningPlan] =
  ## One plan per guest, in the order given. The guest is a patron too, so the
  ## whitelist sees the whole audience. `concessions` maps NPC name -> the
  ## concession id bought for them.
  for guest in guests:
    var plan = ScreeningPlan(npcName: guest, movieId: movie.id)
    plan.response = responseForMovie(data, movie, guest, patrons,
                                     priorResponses.getOrDefault(guest))
    plan.movieFriendship = movieFriendship(plan.response)
    if concessions.hasKey(guest):
      plan.concessionId = concessions[guest]
      let concession = data.concessionData(plan.concessionId)
      if concession.isSome:
        plan.concessionTaste = concessionTasteFor(data, guest, concession.get)
        plan.concessionFriendship =
          concessionFriendship(plan.concessionTaste)
    let special = specialTextFor(data, movie, guest, patrons, plan.response)
    plan.beforeText = special.beforeMovie
    plan.duringText = special.duringMovie
    plan.afterText = special.afterMovie
    result.add plan

proc cranePrizeItemIds*(movie: MovieDef): seq[string] =
  ## The crane prize catalogue for this movie. The minigame itself is not
  ## ported; this exposes Data/Movies' CranePrizes rows without inventing
  ## CraneGame.cs selection rules.
  for id in movie.cranePrizeItemIds:
    if id.len > 0:
      result.add id

const
  ## Where the screening event draws the movie frame over MovieTheaterScreen:
  ## `new Vector2(4f, 1f) * 64f + new Vector2(3f, 7f) * 4f` at 4x scale
  ## (Event.cs:7937-7948). These are world pixels, not UI pixels.
  MovieScreenX* = 4 * 64 + 3 * 4
  MovieScreenY* = 1 * 64 + 7 * 4
  MovieScreenScale* = 4
  MovieScreenCellW* = 90   ## GetSourceRectForScreen width  (MovieTheater.cs:680)
  MovieScreenCellH* = 61   ## GetSourceRectForScreen height

proc screenSourceRect*(movie: MovieDef, frame: int):
    tuple[x, y, w, h: int] =
  ## MovieTheater.GetSourceRectForScreen (MovieTheater.cs:675-681): five
  ## frames per 128px row, 96px apart, 90x61 each.
  let f = max(0, frame)
  (16 + (f mod 5) * 96, movie.sheetIndex * 128 + (f div 5) * 64,
   MovieScreenCellW, MovieScreenCellH)

proc posterSourceRect*(movie: MovieDef): tuple[x, y, w, h: int] =
  ## MovieTheater.GetSourceRectForPoster (MovieTheater.cs:685-688).
  (0, movie.sheetIndex * 128, 13, 19)

proc sceneImage*(movie: MovieDef, sceneIndex: int): int =
  ## The `Image` index of one scene, or -1 when the scene has no frame.
  if sceneIndex < 0 or sceneIndex >= movie.scenes.len:
    return -1
  movie.scenes[sceneIndex].image

type
  ScreeningPhase* = enum
    spIdle, spPlaying, spFinished

  ScreeningState* = object
    ## The auditorium session. Pure: the host advances it and reads the
    ## frame to draw, but nothing here touches render or save.
    phase*: ScreeningPhase
    movieId*: string
    sceneIndex*: int
    tickInScene*: int
    shake*: bool

proc startScreening*(state: var ScreeningState, movieId: string) =
  state = ScreeningState(phase: spPlaying, movieId: movieId, sceneIndex: 0)

proc currentImage*(state: ScreeningState, data: CinemaData): int =
  ## Frame index for the current scene, -1 when nothing should be drawn.
  if state.phase == spIdle:
    return -1
  let movie = data.movieData(state.movieId)
  if movie.isNone:
    return -1
  sceneImage(movie.get, state.sceneIndex)

proc advanceScene*(state: var ScreeningState, data: CinemaData) =
  ## Moves to the next scene; after the last one the screening is finished
  ## (the vanilla event ends with /requestMovieEnd, MovieTheaterScreeningEvent
  ## .cs:655-657).
  if state.phase != spPlaying:
    return
  let movie = data.movieData(state.movieId)
  if movie.isNone:
    state.phase = spFinished
    return
  if state.sceneIndex + 1 < movie.get.scenes.len:
    inc state.sceneIndex
    state.tickInScene = 0
    state.shake = movie.get.scenes[state.sceneIndex].shake
  else:
    state.phase = spFinished

proc movieText*(text: string): string =
  ## Strip the [LocalizedText Asset:Key] wrapper down to its key so a caller
  ## without the string table still shows something readable. The host
  ## resolves the real string first through content/data.resolveLocalizedText.
  if text.startsWith("[LocalizedText ") and text.endsWith("]"):
    let inner = text["[LocalizedText ".len ..< text.len - 1]
    let space = inner.find(' ')
    let key = if space >= 0: inner[0 ..< space] else: inner
    return key
  text
