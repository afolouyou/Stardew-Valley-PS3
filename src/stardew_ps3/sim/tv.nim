## Pure TV program selection.
##
## Vanilla's TV is a furniture object (TV.cs) whose channels are chosen from
## Data/TV/CookingChannel and Data/TV/TipChannel. The port has no furniture
## placement yet, so the same rules are exposed through the progression panel:
## this module decides which program airs on a given day and returns plain
## text the panel can draw. No RSX, no platform, no save dependency.

import std/[options, strutils, tables]

const
  TvFurnitureIds* = ["1466", "1468", "1680", "2326", "RetroTV"]
    ## Furniture ids that are TVs: Budget/Plasma/Floor/Tropical TV and the
    ## Retro TV rows of Data/Furniture (TV.cs:11 subclasses Furniture). The
    ## Broken Television (id 2 in furniture.json) is deliberately absent: it
    ## has no channels.

proc isTvFurniture*(itemId: string): bool =
  ## Whether a furniture item id is a working television.
  itemId in TvFurnitureIds

type
  TvChannel* = enum
    ## TV.cs:14-27 channel constants, in menu order.
    tvcWeather
    tvcFortune
    tvcCooking     ## "The Queen of Sauce" (cookingChannel = 5)
    tvcTip         ## "Livin' Off The Land" (tipsChannel = 4)
    tvcFishing

  TvProgram* = object
    channel*: TvChannel
    title*: string
    text*: string
    ## Cooking channel only: the recipe shown, so the host can learn it.
    recipeName*: string
    ## True when the farmer already knew the recipe.
    knownRecipe*: bool

  TvData* = object
    ## Data/TV parsed by content/tv_data. Keys are the raw dictionary keys
    ## (day numbers as strings).
    cooking*: Table[string, string]
    tips*: Table[string, string]

proc channelTitle*(channel: TvChannel): string =
  case channel
  of tvcWeather: "Weather"
  of tvcFortune: "Fortune Teller"
  of tvcCooking: "The Queen of Sauce"
  of tvcTip: "Livin' Off The Land"
  of tvcFishing: "Fishing"

proc dayName*(dayOfWeek: int): string =
  ## Game1.shortDayNameFromDayOfSeason: 0 = Mon (TV.cs:56-84).
  case ((dayOfWeek mod 7) + 7) mod 7
  of 0: "Mon"
  of 1: "Tue"
  of 2: "Wed"
  of 3: "Thu"
  of 4: "Fri"
  of 5: "Sat"
  else: "Sun"

proc channelsFor*(dayOfWeek: int, daysPlayed: int,
                  hasPamChannel = false): seq[TvChannel] =
  ## TV.checkForAction's response list (TV.cs:46-84), reduced to the channels
  ## this port can show. Weather and Fortune always air; the cooking show is
  ## the Sunday program, the tip show airs Monday and Thursday, and the
  ## Wednesday cooking rerun needs more than one week played.
  result = @[tvcWeather, tvcFortune]
  case dayName(dayOfWeek)
  of "Mon", "Thu":
    result.add tvcTip
  of "Sun":
    result.add tvcCooking
  of "Wed":
    if daysPlayed > 7:
      result.add tvcCooking
  else:
    discard
  if hasPamChannel:
    result.add tvcFishing

proc cookingKey*(daysPlayed: int): string =
  ## TV.getWeeklyRecipe (TV.cs:530-535): `num = DaysPlayed % 224 / 7`, and the
  ## key is 32 when `DaysPlayed % 224 == 0`.
  let cycle = ((daysPlayed mod 224) + 224) mod 224
  if cycle == 0:
    "32"
  else:
    $(cycle div 7)

proc tipKey*(daysPlayed: int): string =
  ## TV.getTodaysTip (TV.cs:474-480): key is `DaysPlayed % 224`.
  $(((daysPlayed mod 224) + 224) mod 224)

proc cookingProgram*(data: TvData, daysPlayed: int,
                    knownRecipes: openArray[string]): Option[TvProgram] =
  ## Splits the "Name/Description" cooking entry (TV.cs:543-567). The recipe
  ## is the part before the first '/'.
  let key = cookingKey(daysPlayed)
  if not data.cooking.hasKey(key):
    return none(TvProgram)
  let raw = data.cooking[key]
  let slash = raw.find('/')
  let recipe = if slash >= 0: raw[0 ..< slash] else: raw
  let text = if slash >= 0: raw[slash + 1 .. ^1] else: ""
  var known = false
  for entry in knownRecipes:
    if entry == recipe:
      known = true
      break
  some(TvProgram(channel: tvcCooking, title: channelTitle(tvcCooking),
                 text: text, recipeName: recipe, knownRecipe: known))

proc tipProgram*(data: TvData, daysPlayed: int): Option[TvProgram] =
  ## TV.getTodaysTip (TV.cs:474-481): a missing key shows the fallback line.
  let key = tipKey(daysPlayed)
  if data.tips.hasKey(key):
    some(TvProgram(channel: tvcTip, title: channelTitle(tvcTip),
                   text: data.tips[key]))
  else:
    none(TvProgram)

proc weatherProgram*(weather: string, tomorrow: string,
                     season: string, day: int): TvProgram =
  ## TV.getWeatherForecast is a long string table; the port keeps the essential
  ## forecast (today/tomorrow weather) in the same voice.
  result.channel = tvcWeather
  result.title = channelTitle(tvcWeather)
  result.text = "And now for the weather forecast... It's " & season &
    " " & $day & ". Today looks like " & weather & ", and tomorrow " &
    tomorrow & "."

proc fortuneProgram*(dailyLuck: float, isMale: bool): TvProgram =
  ## The fortune teller's opening depends on luck and gender
  ## (TV.cs:getFortuneTellerOpening); the port only needs the typed luck.
  result.channel = tvcFortune
  result.title = channelTitle(tvcFortune)
  var mood = "The spirits are quiet today."
  if dailyLuck >= 0.1:
    mood = "The spirits smile on you today!"
  elif dailyLuck <= -0.1:
    mood = "The spirits are restless. Be careful today."
  let pronoun = if isMale: "young man" else: "young woman"
  result.text = mood & " Listen closely, " & pronoun & "..."

proc fishingProgram*(location: string): TvProgram =
  ## TV.getFishingChannelOpening (TV.cs:455-470): water type by location.
  result.channel = tvcFishing
  result.title = channelTitle(tvcFishing)
  let water = case location
    of "Town", "Forest": "the river"
    of "Beach": "the ocean"
    of "Mountain": "the lake"
    else: "the water"
  result.text = "Welcome to the fishing show! Today we're casting into " &
    water & ". Tight lines!"

proc programLines*(program: TvProgram): seq[string] =
  ## The panel draws one line per row; wrap on the same 46-column budget the
  ## other text panels use.
  let body = program.text
  var line = ""
  for word in body.splitWhitespace:
    if line.len == 0:
      line = word
    elif line.len + 1 + word.len <= 46:
      line.add " " & word
    else:
      result.add line
      line = word
  if line.len > 0:
    result.add line
