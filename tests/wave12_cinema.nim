## Wave 12 cinema lane: the real MovieTheater/MovieTheaterScreen locations,
## the screening state machine, the movie-frame source rects, the crane round
## and the two typed save fields.

import std/[options, strutils, tables, unittest]

import stardew_ps3/content/[cinema_data, locations_data]
import stardew_ps3/save_xml
import stardew_ps3/sim/[calendar, cinema]
import stardew_ps3/sim/minigames/cranegame
import stardew_ps3/sim/rng

proc testData(): CinemaData =
  var movie = MovieDef(id: "spring_movie_0", seasons: @[0], sheetIndex: 0,
                       title: "Test Movie",
                       scenes: @[MovieScene(id: "s0", image: 0, text: "one"),
                                 MovieScene(id: "s1", image: 6, text: "two"),
                                 MovieScene(id: "s2", image: 7, text: "three")],
                       cranePrizeItemIds: @["(F)1952", "(O)809"],
                       cranePrizeRarities: @[1, 1])
  result.movies = @[movie]
  result.movieById = initTable[string, MovieDef]()
  result.movieById["spring_movie_0"] = movie

suite "wave12 cinema locations":
  test "MovieTheater and MovieTheaterScreen are registered":
    check locationForName("MovieTheater") == some(locationMovieTheater)
    check locationForName("MovieTheaterScreen") ==
      some(locationMovieTheaterScreen)
    check locationDef(locationMovieTheater).mapFile == "MovieTheater.json"
    check locationDef(locationMovieTheaterScreen).mapFile ==
      "MovieTheaterScreen.json"
    check locationDef(locationMovieTheater).interior
    check locationForDebugName("movietheater") == some(locationMovieTheater)
    check locationForDebugName("movietheaterscreen") ==
      some(locationMovieTheaterScreen)

suite "wave12 movie frames":
  test "screen source rect matches GetSourceRectForScreen":
    let movie = testData().movieData("spring_movie_0").get
    # frame 0 -> first cell of the 128px row: (16, sheetIndex*128, 90, 61)
    check screenSourceRect(movie, 0) == (16, 0, 90, 61)
    # frame 5 wraps to the next row and back to the first column.
    check screenSourceRect(movie, 5) == (16, 64, 90, 61)
    # frame 6 -> second column of the second row.
    check screenSourceRect(movie, 6) == (112, 64, 90, 61)
  test "poster source rect matches GetSourceRectForPoster":
    let movie = testData().movieData("spring_movie_0").get
    check posterSourceRect(movie) == (0, 0, 13, 19)

suite "wave12 screening":
  test "scenes advance in order and finish after the last":
    let data = testData()
    var state: ScreeningState
    check state.phase == spIdle
    check state.currentImage(data) == -1
    startScreening(state, "spring_movie_0")
    check state.phase == spPlaying
    check state.currentImage(data) == 0
    advanceScene(state, data)
    check state.currentImage(data) == 6
    advanceScene(state, data)
    check state.currentImage(data) == 7
    advanceScene(state, data)
    check state.phase == spFinished
    # Further advances are no-ops once finished.
    advanceScene(state, data)
    check state.sceneIndex == 2
  test "unknown movie finishes instead of indexing out of bounds":
    let data = testData()
    var state: ScreeningState
    startScreening(state, "missing")
    check state.currentImage(data) == -1
    advanceScene(state, data)
    check state.phase == spFinished

suite "wave12 cinema save fields":
  test "lastSeenMovieWeek and theaterBuildDate are typed and round-trip":
    let xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?><SaveGame><player>" &
      "<name>Ana</name><lastSeenMovieWeek>42</lastSeenMovieWeek>" &
      "<theaterBuildDate>130</theaterBuildDate></player></SaveGame>"
    let save = loadSaveXml(xml)
    check save.state.farmer.lastSeenMovieWeek == 42
    check save.state.farmer.theaterBuildDate == 130
    let reloaded = loadSaveXml(save.toXml())
    check reloaded.state.farmer.lastSeenMovieWeek == 42
    check reloaded.state.farmer.theaterBuildDate == 130
  test "a save without the nodes does not gain them":
    let xml = "<?xml version=\"1.0\" encoding=\"utf-8\"?><SaveGame><player>" &
      "<name>Ana</name></player></SaveGame>"
    let save = loadSaveXml(xml)
    # Vanilla sentinels when the elements are absent.
    check save.state.farmer.lastSeenMovieWeek == -1
    check save.state.farmer.theaterBuildDate == -1
    let written = save.toXml()
    check "lastSeenMovieWeek" notin written
    check "theaterBuildDate" notin written

suite "wave12 crane":
  test "prize map is 68 cells and matches CraneGame.cs":
    check CraneArenaCells == 68
    check prizeMapRarity(4) == 1
    check prizeMapRarity(33) == 2
    check prizeMapRarity(67) == 3
    check prizeMapRarity(0) == 0
    check prizeMapRarity(68) == 0
  test "claw moves within bounds and drops a prize":
    var rng = initCompatRandom(1)
    var game = initCraneGame(rng, none(MovieDef))
    # The fallback ticket sits at cell 33; walk the claw there.
    while game.clawCell < 33:
      moveClaw(game, 1)
    check game.clawCell == 33
    dropClaw(game)
    check game.phase == cpDropClaw
    for _ in 0 ..< 40:
      tickCrane(game)
    check game.isDone()
    check game.wonItemIds() == @["(O)809"]
  test "500g gate":
    check canPlay(500)
    check not canPlay(499)
