## Wave 10 cinema lane: movie rotation, reactions, concession tastes and the
## theater panel. Pure rules plus one asset-backed load of the staged tables.

import std/[options, os, tables, unittest]

import stardew_ps3/content/cinema_data
import stardew_ps3/sim/[calendar, cinema, rng]
import stardew_ps3/ui/cinema_ui

proc testData(): CinemaData =
  var movies: seq[MovieDef]
  var movieById = initTable[string, MovieDef]()
  for (id, seasons, tags) in [("spring_movie_0", @[0], @["family", "comedy"]),
                              ("summer_movie_0", @[1], @["horror"]),
                              ("fall_movie_0", @[2], @["art"]),
                              ("winter_movie_0", @[3], @["classic"])]:
    let movie = MovieDef(id: id, seasons: seasons, tags: tags,
                         title: id, description: id,
                         scenes: @[MovieScene(id: id & "_0", text: "scene " & id)],
                         cranePrizeItemIds: @["(F)1952"],
                         cranePrizeRarities: @[1])
    movies.add movie
    movieById[id] = movie
  var concessions: seq[ConcessionDef]
  var concessionById = initTable[string, ConcessionDef]()
  for row in [("0", "Cotton Candy", @["Sweet"]),
              ("1", "Jasmine Tea", @["Earthy"]),
              ("2", "Sour Slush", @["Sour"]),
              ("3", "Popcorn", @["Salty"]),
              ("4", "Ice Cream", @["Sweet"]),
              ("5", "JojaCorn", @["Salty"])]:
    let concession = ConcessionDef(id: row[0], name: row[1],
                                   displayName: row[1], price: 50,
                                   tags: row[2])
    concessions.add concession
    concessionById[row[0]] = concession
  var tastes = initTable[string, ConcessionTaste]()
  tastes["*"] = ConcessionTaste(name: "*", likedTags: @["Salty"],
                                dislikedTags: @["Sour"])
  tastes["Penny"] = ConcessionTaste(name: "Penny",
                                    lovedTags: @["Cotton Candy"],
                                    likedTags: @["Sweet"],
                                    dislikedTags: @["Sour"])
  var reactions = initTable[string, MovieCharacterReaction]()
  reactions["Penny"] = MovieCharacterReaction(npcName: "Penny", reactions: @[
    MovieReaction(tag: "*", response: "love", whitelist: @["Pam"]),
    MovieReaction(tag: "spring_movie_0", response: "love"),
    MovieReaction(tag: "family", response: "like"),
    MovieReaction(tag: "horror", response: "dislike"),
    MovieReaction(tag: "love", response: "like")])
  reactions["Abigail"] = MovieCharacterReaction(npcName: "Abigail", reactions: @[
    MovieReaction(tag: "horror", response: "love")])
  CinemaData(movies: movies, movieById: movieById, concessions: concessions,
             concessionById: concessionById, tastes: tastes,
             reactionByNpc: reactions)

suite "cinema rules":
  test "season and relative-year filters":
    let data = testData()
    let spring = data.movieData("spring_movie_0").get
    check movieSeasonMatches(spring, Spring)
    check not movieSeasonMatches(spring, Summer)
    check movieYearMatches(spring, 0)
    var odd = spring
    odd.yearModulus = 2
    odd.yearRemainder = 1
    check not movieYearMatches(odd, 0)
    check movieYearMatches(odd, 1)
    check not movieYearMatches(odd, 2)   # relative year keeps growing
    var invalid = spring
    invalid.yearModulus = -1
    check not movieYearMatches(invalid, 0)

  test "movie for the date rotates through the season list":
    let data = testData()
    # Only spring_movie_0 matches spring with year 0 (modulus 0 = any year),
    # so every spring day plays it.
    check movieForDate(data, initGameDate(1, Spring, 1),
                       initGameDate(1, Spring, 1), 1) == "spring_movie_0"
    check movieForDate(data, initGameDate(28, Spring, 1),
                       initGameDate(1, Spring, 1), 1) == "spring_movie_0"
    # Summer has a single movie too; the index formula must stay in range.
    check movieForDate(data, initGameDate(28, Summer, 1),
                       initGameDate(1, Spring, 1), 1) == "summer_movie_0"

  test "movie index follows ceil(day / (28 / count)) - 1":
    # Four movies with empty Seasons => every season; day 1 -> 0, day 8 -> 1,
    # day 15 -> 2, day 22 -> 3, day 28 -> 3.
    var data = testData()
    for id in ["spring_movie_0", "summer_movie_0", "fall_movie_0",
               "winter_movie_0"]:
      var movie = data.movieById[id]
      movie.seasons = @[]
      data.movieById[id] = movie
      for i in 0 ..< data.movies.len:
        if data.movies[i].id == id:
          data.movies[i].seasons = @[]
    let built = initGameDate(1, Spring, 1)
    check movieForDate(data, initGameDate(1, Spring, 1), built, 1) ==
      data.movies[0].id
    check movieForDate(data, initGameDate(8, Spring, 1), built, 1) ==
      data.movies[1].id
    check movieForDate(data, initGameDate(15, Spring, 1), built, 1) ==
      data.movies[2].id
    check movieForDate(data, initGameDate(22, Spring, 1), built, 1) ==
      data.movies[3].id

  test "theater hours and the once-a-week ticket":
    check not theaterOpen(859)
    check theaterOpen(900)
    check theaterOpen(2100)
    check not theaterOpen(2101)
    check not hasSeenMovieThisWeek(4, 5)
    check hasSeenMovieThisWeek(5, 5)
    check hasSeenMovieThisWeek(6, 5)

  test "reaction whitelist, movie id and movie tags":
    let data = testData()
    let movie = data.movieData("spring_movie_0").get
    # No Pam: the "*" love reaction is rejected by its whitelist, the movie id
    # reaction still applies.
    check responseForMovie(data, movie, "Penny", @[]) == "love"
    # With Pam the "*" reaction wins first.
    check responseForMovie(data, movie, "Penny", @["Pam"]) == "love"
    # A tag reaction applies when no id/star reaction does.
    var summer = data.movieData("summer_movie_0").get
    check responseForMovie(data, summer, "Penny", @[]) == "dislike"
    check responseForMovie(data, summer, "Abigail", @[]) == "love"
    # Unknown NPC keeps the default.
    check responseForMovie(data, summer, "Nobody", @[]) == "like"

  test "friendship values match the vanilla constants":
    check movieFriendship("love") == 200
    check movieFriendship("like") == 100
    check movieFriendship("dislike") == 0
    check movieFriendship("reject") == 0
    check movieFriendship("unknown") == 100
    check concessionFriendship("love") == 50
    check concessionFriendship("like") == 25
    check concessionFriendship("dislike") == 0

  test "concession taste ladder: NPC name, star row, then tags":
    let data = testData()
    # NPC name first.
    check concessionTasteFor(data, "Penny",
                             data.concessionData("0").get) == "love"
    # NPC tag.
    check concessionTasteFor(data, "Penny",
                             data.concessionData("4").get) == "like"
    # "*" row is consulted only inside an existing NPC row; an NPC with no
    # row at all keeps the default like (MovieTheater.cs:343-410).
    check concessionTasteFor(data, "Penny",
                             data.concessionData("2").get) == "dislike"
    check concessionTasteFor(data, "Abigail",
                             data.concessionData("3").get) == "like"
    # No row at all -> default like.
    check concessionTasteFor(data, "Nobody",
                             data.concessionData("2").get) == "like"

  test "guest concession list is five items and deterministic":
    let data = testData()
    var a = createRandom(7.0)
    var b = createRandom(7.0)
    let first = concessionsForGuest(data, "Penny", a)
    let second = concessionsForGuest(data, "Penny", b)
    check first.len == 5
    check first == second

  test "screening plan combines movie and concession friendship":
    let data = testData()
    let movie = data.movieData("spring_movie_0").get
    var concessions = initTable[string, string]()
    concessions["Penny"] = "0"        # Cotton Candy, loved
    let plans = planScreening(data, movie, @["Penny"], @["Penny"],
                             concessions)
    check plans.len == 1
    check plans[0].response == "love"
    check plans[0].movieFriendship == 200
    check plans[0].concessionTaste == "love"
    check plans[0].concessionFriendship == 50

  test "crane prize catalogue keeps only non-empty item ids":
    var movie = MovieDef(id: "m", cranePrizeItemIds: @["(F)1952", "", "(O)1"],
                         cranePrizeRarities: @[1, 1, 2])
    check cranePrizeItemIds(movie) == @["(F)1952", "(O)1"]

suite "cinema panel":
  test "lobby rows and page transitions":
    var state: CinemaMenuState
    state.openCinemaMenu()
    check state.page == cipLobby
    # Down to "Invite a guest", confirm opens the guest page.
    discard state.handle(CinemaMenuInput(down: true), 3, 6, 4, 1)
    check state.handle(CinemaMenuInput(confirm: true), 3, 6, 4, 1) ==
      cmaChanged
    check state.page == cipGuest
    # Back returns to the lobby.
    check state.handle(CinemaMenuInput(back: true), 3, 6, 4, 1) ==
      cmaChanged
    check state.page == cipLobby

  test "buy ticket, crane and leave actions":
    var state: CinemaMenuState
    state.openCinemaMenu()
    check state.handle(CinemaMenuInput(confirm: true), 0, 0, 0, 0) ==
      cmaBuyTicket
    discard state.handle(CinemaMenuInput(down: true), 0, 0, 0, 0)
    discard state.handle(CinemaMenuInput(down: true), 0, 0, 0, 0)
    discard state.handle(CinemaMenuInput(down: true), 0, 0, 0, 0)
    discard state.handle(CinemaMenuInput(down: true), 0, 0, 0, 0)
    check state.handle(CinemaMenuInput(confirm: true), 0, 0, 0, 0) == cmaCrane
    discard state.handle(CinemaMenuInput(down: true), 0, 0, 0, 0)
    check state.handle(CinemaMenuInput(confirm: true), 0, 0, 0, 0) == cmaClose
    check not state.open

  test "screening advances scene by scene into the reaction page":
    var state: CinemaMenuState
    state.openCinemaMenu()
    state.page = cipScreening
    check state.handle(CinemaMenuInput(confirm: true), 0, 0, 2, 1) ==
      cmaAdvance
    check state.page == cipScreening
    check state.handle(CinemaMenuInput(confirm: true), 0, 0, 2, 1) ==
      cmaAdvance
    check state.page == cipAfter
    check state.handle(CinemaMenuInput(confirm: true), 0, 0, 2, 1) ==
      cmaClose

if fileExists("build/ps3/run/assets/data/movies.json") and
   fileExists("build/ps3/run/assets/data/concessions.json") and
   fileExists("build/ps3/run/assets/data/concession_tastes.json") and
   fileExists("build/ps3/run/assets/data/movie_reactions.json"):
  suite "cinema staged data":
    let data = loadCinemaData("build/ps3/run/assets/data")
    test "all four tables are non-empty":
      check data.movies.len == 8
      check data.concessions.len == 24
      check data.tastes.len == 34
      check data.reactionByNpc.len == 34
    test "every season resolves to a movie":
      for season in Season:
        let date = initGameDate(15, season, 1)
        check movieForDate(data, date, initGameDate(1, Spring, 1), 42).len > 0
    test "Penny's rows keep their vanilla shape":
      let penny = data.reactionData("Penny")
      check penny.isSome
      check penny.get.reactions.len > 0
      check penny.get.reactions[0].tag == "*"
      check penny.get.reactions[0].whitelist == @["Pam"]
      check data.tastes.hasKey("Penny")
    test "concession tastes resolve for every concession":
      for concession in data.concessions:
        check concessionTasteFor(data, "Penny", concession) in
          ["love", "like", "dislike"]
