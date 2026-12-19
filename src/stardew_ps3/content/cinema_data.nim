## Data/Movies, Data/Concessions, Data/ConcessionTastes and
## Data/MoviesReactions loaders for the movie theater.
##
## The assetdump keeps vanilla's field names, so this module is a direct
## flattening of the four tables:
##   * movies.json             -> Data/Movies (MovieData)
##   * concessions.json        -> Data/Concessions (ConcessionItemData)
##   * concession_tastes.json  -> Data/ConcessionTastes (ConcessionTaste)
##   * movie_reactions.json    -> Data/MoviesReactions (MovieCharacterReaction)
##
## Content module only: std/json plus the same optional-file contract as
## festival_data (fileExists from oscommon so the PS3 cross-build never sees
## posix_fadvise). Missing files leave empty tables and every lookup returns
## none, matching an install without the theater data.

import std/[json, options, strutils, tables]
from std/private/oscommon import fileExists

type
  MovieScene* = object
    ## One Data/Movies scene entry (the script MovieTheaterScreeningEvent
    ## walks). Field names follow the dump.
    id*: string
    image*: int
    text*: string
    responsePoint*: string
    shake*: bool
    messageDelay*: int

  MovieDef* = object
    ## One Data/Movies row (StardewValley.GameData.Movies.MovieData).
    id*: string
    seasons*: seq[int]          ## 0=spring .. 3=winter; empty = every season
    yearModulus*: int          ## 0 = no year restriction (nullable in JSON)
    yearRemainder*: int
    sheetIndex*: int
    title*: string
    description*: string
    tags*: seq[string]
    scenes*: seq[MovieScene]
    ## CranePrizes flattened to the item ids and rarities; the crane
    ## minigame itself is not ported (see sim/cinema).
    cranePrizeItemIds*: seq[string]
    cranePrizeRarities*: seq[int]

  ConcessionDef* = object
    ## One Data/Concessions row (ConcessionItemData).
    id*: string
    name*: string
    displayName*: string
    description*: string
    price*: int
    spriteIndex*: int
    tags*: seq[string]

  ConcessionTaste* = object
    ## One Data/ConcessionTastes row. Name may be "*" (the fallback row).
    name*: string
    lovedTags*: seq[string]
    likedTags*: seq[string]
    dislikedTags*: seq[string]

  MovieSpecialText* = object
    beforeMovie*: string
    duringMovie*: string
    afterMovie*: string

  MovieReaction* = object
    ## One reaction inside a Data/MoviesReactions row. `tag` is matched
    ## against the movie id, its tags or "*" (see sim/cinema).
    tag*: string
    response*: string          ## love / like / dislike / reject
    whitelist*: seq[string]    ## other patrons that must be present
    special*: MovieSpecialText

  MovieCharacterReaction* = object
    npcName*: string
    reactions*: seq[MovieReaction]

  CinemaData* = object
    movies*: seq[MovieDef]
    movieById*: Table[string, MovieDef]
    concessions*: seq[ConcessionDef]
    concessionById*: Table[string, ConcessionDef]
    tastes*: Table[string, ConcessionTaste]
    reactionByNpc*: Table[string, MovieCharacterReaction]

proc stringList(node: JsonNode): seq[string] =
  if node.kind != JArray:
    return @[]
  for item in node:
    if item.kind == JString:
      result.add item.getStr

proc intOr(node: JsonNode, key: string, fallback: int): int =
  if node.hasKey(key) and node[key].kind == JInt:
    node[key].getInt
  else:
    fallback

proc strOr(node: JsonNode, key: string, fallback: string): string =
  if node.hasKey(key) and node[key].kind == JString:
    node[key].getStr
  else:
    fallback

proc readArray(path: string): JsonNode =
  ## Optional dump: absent file behaves like an empty table. The JSON shape is
  ## always an array of rows (assetdump writes one node per data entry).
  if not fileExists(path):
    return newJArray()
  let stream = open(path, fmRead)
  defer: stream.close()
  result = parseJson(stream.readAll())
  if result.kind != JArray:
    raise newException(ValueError, "cinema data must be an array: " & path)

proc parseMovies(root: JsonNode, data: var CinemaData) =
  for node in root:
    if node.kind != JObject:
      continue
    var movie = MovieDef(
      id: strOr(node, "Id", ""),
      seasons: @[],
      yearModulus: intOr(node, "YearModulus", 0),
      yearRemainder: intOr(node, "YearRemainder", 0),
      sheetIndex: intOr(node, "SheetIndex", 0),
      title: strOr(node, "Title", ""),
      description: strOr(node, "Description", ""),
      tags: stringList(node{"Tags"}))
    if movie.id.len == 0 or data.movieById.hasKey(movie.id):
      # MovieTheater.GetMovieData ignores blank and duplicate ids
      # (MovieTheater.cs:606-629).
      continue
    if node.hasKey("Seasons"):
      for season in node["Seasons"]:
        if season.kind == JInt:
          movie.seasons.add season.getInt
    if node.hasKey("Scenes") and node["Scenes"].kind == JArray:
      for scene in node["Scenes"]:
        if scene.kind != JObject:
          continue
        movie.scenes.add MovieScene(
          id: strOr(scene, "Id", ""),
          image: intOr(scene, "Image", 0),
          text: strOr(scene, "Text", ""),
          responsePoint: strOr(scene, "ResponsePoint", ""),
          shake: scene.hasKey("Shake") and scene["Shake"].kind == JBool and
                 scene["Shake"].getBool,
          messageDelay: intOr(scene, "MessageDelay", 0))
    if node.hasKey("CranePrizes") and node["CranePrizes"].kind == JArray:
      for prize in node["CranePrizes"]:
        if prize.kind != JObject:
          continue
        movie.cranePrizeItemIds.add strOr(prize, "ItemId", "")
        movie.cranePrizeRarities.add intOr(prize, "Rarity", 1)
    data.movies.add movie
    data.movieById[movie.id] = movie

proc parseConcessions(root: JsonNode, data: var CinemaData) =
  for node in root:
    if node.kind != JObject:
      continue
    var concession = ConcessionDef(
      id: strOr(node, "Id", ""),
      name: strOr(node, "Name", ""),
      displayName: strOr(node, "DisplayName", ""),
      description: strOr(node, "Description", ""),
      price: intOr(node, "Price", 0),
      spriteIndex: intOr(node, "SpriteIndex", 0),
      tags: stringList(node{"ItemTags"}))
    if concession.id.len == 0 or data.concessionById.hasKey(concession.id):
      continue
    data.concessions.add concession
    data.concessionById[concession.id] = concession

proc parseConcessionTastes(root: JsonNode, data: var CinemaData) =
  for node in root:
    if node.kind != JObject:
      continue
    let taste = ConcessionTaste(
      name: strOr(node, "Name", ""),
      lovedTags: stringList(node{"LovedTags"}),
      likedTags: stringList(node{"LikedTags"}),
      dislikedTags: stringList(node{"DislikedTags"}))
    if taste.name.len == 0 or data.tastes.hasKey(taste.name):
      continue
    data.tastes[taste.name] = taste

proc parseReactions(root: JsonNode, data: var CinemaData) =
  for node in root:
    if node.kind != JObject:
      continue
    var character = MovieCharacterReaction(
      npcName: strOr(node, "NPCName", strOr(node, "Id", "")))
    if character.npcName.len == 0 or
       data.reactionByNpc.hasKey(character.npcName):
      continue
    if node.hasKey("Reactions") and node["Reactions"].kind == JArray:
      for reactionNode in node["Reactions"]:
        if reactionNode.kind != JObject:
          continue
        var reaction = MovieReaction(
          tag: strOr(reactionNode, "Tag", ""),
          response: strOr(reactionNode, "Response", ""),
          whitelist: stringList(reactionNode{"Whitelist"}))
        let special = reactionNode{"SpecialResponses"}
        if special.kind == JObject:
          for pair in [("BeforeMovie", "before"),
                       ("DuringMovie", "during"),
                       ("AfterMovie", "after")]:
            let key = pair[0]
            if special.hasKey(key) and special[key].kind == JObject:
              let text = strOr(special[key], "Text", "")
              case pair[1]
              of "before": reaction.special.beforeMovie = text
              of "during": reaction.special.duringMovie = text
              else: reaction.special.afterMovie = text
        character.reactions.add reaction
    data.reactionByNpc[character.npcName] = character

proc loadCinemaData*(dataDir: string): CinemaData =
  ## Loads all four optional tables from one data directory. Empty tables are
  ## valid: the cinema menus simply have no rows.
  result = CinemaData(
    movies: @[], movieById: initTable[string, MovieDef](),
    concessions: @[], concessionById: initTable[string, ConcessionDef](),
    tastes: initTable[string, ConcessionTaste](),
    reactionByNpc: initTable[string, MovieCharacterReaction]())
  parseMovies(readArray(dataDir & "/movies.json"), result)
  parseConcessions(readArray(dataDir & "/concessions.json"), result)
  parseConcessionTastes(readArray(dataDir & "/concession_tastes.json"), result)
  parseReactions(readArray(dataDir & "/movie_reactions.json"), result)

proc movieData*(data: CinemaData, id: string): Option[MovieDef] =
  if data.movieById.hasKey(id):
    some(data.movieById[id])
  else:
    none(MovieDef)

proc concessionData*(data: CinemaData, id: string): Option[ConcessionDef] =
  if data.concessionById.hasKey(id):
    some(data.concessionById[id])
  else:
    none(ConcessionDef)

proc reactionData*(data: CinemaData, npcName: string): Option[MovieCharacterReaction] =
  if data.reactionByNpc.hasKey(npcName):
    some(data.reactionByNpc[npcName])
  else:
    none(MovieCharacterReaction)
