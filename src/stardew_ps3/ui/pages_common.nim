## Shared vocabulary for the GameMenu pages (Skills, Social, Map, Collections,
## Animals, Powers, Options). Pure data and cursor rules only: no RSX, no
## platform, no world mutation, so the host suite can pin every rule.
##
## Vanilla anchors used by this file:
## - SocialPage shows five entries per page (`slotsOnPage = 5`,
##   SocialPage.cs:145).
## - PowersTab lays its icons out in a 9-column grid (PowersTab.cs:65-76).
## - CollectionsPage keeps one tab per collection and moves between them with
##   the shoulder buttons (CollectionsPage.cs tab list).
## - SkillsPage draws five skill bars plus luck (SkillsPage.cs:152-197, :521).

type
  GameMenuInput* = object
    ## Edge-triggered actions for one host tick. The host derives these from
    ## the pad press edges, never from held state. Lives here (not in
    ## game_menu) so the page modules can take it without a circular import.
    up*, down*, left*, right*: bool
    confirm*, secondary*, back*: bool
    prevTab*, nextTab*: bool

  SkillInfo* = object
    ## One of the five skills. `tracked` is false when the save model does not
    ## carry that skill's experience yet; the page then says so instead of
    ## inventing a level.
    name*: string
    level*: int
    xp*: int
    tracked*: bool
    ## Vanilla grid column (SkillsPage.cs:152-197): 0 Farming, 1 Mining,
    ## 2 Foraging, 3 Fishing, 4 Combat, 5 Luck.
    kind*: int

  GiftLogItem* = object
    ## One item in a ProfileMenu gift-log category. `taste` is the English
    ## taste name ("Loved", "Liked", ...), empty when the item is only listed
    ## by its item category.
    itemId*: string
    name*: string
    taste*: string

  GiftLogCategory* = object
    ## One ProfileMenu category tab (ProfileMenu.cs:133-145). `key` is the
    ## vanilla string key, `items` only holds tastes the player has revealed.
    key*: string
    name*: string
    items*: seq[GiftLogItem]

  SocialEntry* = object
    ## One <friendshipData> row (Friendship.cs:9-30).
    name*: string
    points*: int
    hearts*: int
    status*: string
    giftsThisWeek*: int
    giftsToday*: int
    talkedToToday*: bool
    birthday*: string       ## "Fall 13"; "" when Data/Characters has no row
    lastGift*: string       ## "<Season> <day>, Year <n>"; "" when never gifted
    giftLog*: seq[GiftLogCategory] ## ProfileMenu gift log (revealed tastes)

  AnimalEntry* = object
    ## One FarmAnimal from a building's <indoors> (FarmAnimal.cs:77-156).
    name*: string
    species*: string
    building*: string
    ## Position of the owning building in <buildings>. Two coops share the
    ## type string "Coop", so grouping must use this index, not `building`.
    buildingIndex*: int
    id*: int
    friendship*: int
    happiness*: int
    age*: int
    daysOwned*: int
    wasPet*, wasAutoPet*: bool
    ## FarmAnimal.moodMessage (FarmAnimal.cs:152, :1148-1185): 1 happy,
    ## 2 fine, 3 sad, 4 hungry, 5 disturbed, 6 left outside.
    mood*: int
    produce*: string       ## currentProduce item id, "" when none
    produceReady*: bool

  PowerEntry* = object
    ## A special item/power. `owned` comes from the mail flag the vanilla
    ## property checks (Farmer.cs:1324-1450).
    name*: string
    mailId*: string
    owned*: bool

  CollectionEntry* = object
    name*: string
    detail*: string
    got*: bool
    ## Product id for the icon (crafting/cooking entries); "" = no icon.
    itemId*: string

  CollectionTab* = enum
    ctShipped, ctFish, ctMinerals, ctArtifacts, ctCooking, ctCrafting,
    ctAchievements, ctLetters

  CollectionsData* = object
    ## One list per tab. Empty lists are honest "not tracked in this save"
    ## states; the renderer prints a note instead of a fake grid.
    shipped*, fish*, minerals*, artifacts*, cooking*, crafting*,
      achievements*, letters*: seq[CollectionEntry]

  MenuData* = object
    ## Everything the GameMenu pages read about the player, gathered once by
    ## the host from real save state.
    playerName*, farmName*, dateText*, locationName*: string
    money*: int64
    ## Farmer.totalMoneyEarned as persisted in stats, for InventoryPage's
    ## "Total Earnings" line (InventoryPage.cs:888).
    totalEarnings*: int64
    skills*: seq[SkillInfo]
    professions*: seq[string]
    ## Raw profession ids (Farmer.professions), sorted. The Skills page maps
    ## id div 6 back to its skill column (LevelUpMenu.cs:425-436).
    professionIds*: seq[int]
    ## Game1.dailyLuck, already adjusted by the Special Charm
    ## (effectiveDailyLuck, Game1.cs daily luck). Shown as a percentage.
    luck*: float64
    ## LuckLevel from professions/rings/buffs (Farmer.cs:1615). Luck is not
    ## one of the five XP skills, so the page shows it separately.
    luckLevel*: int
    social*: seq[SocialEntry]
    animals*: seq[AnimalEntry]
    powers*: seq[PowerEntry]
    collections*: CollectionsData
    mapExits*: seq[string]
    ## Perfection tracker (Collections page, Square toggles it). Filled by the
    ## host from sim/perfection and sim/grandpa; pure pages never compute it.
    perfectionPercent*: float
    perfectionRows*: seq[CollectionEntry]
    grandpaScore*: int
    grandpaCandles*: int
    grandpaMaxScore*: int

  PageNav* = object
    ## Cursor plus the first visible row of a scrolling list.
    cursor*: int
    scroll*: int

const
  SocialSlotsPerPage* = 5   ## SocialPage.cs:145
  PowersGridColumns* = 9    ## PowersTab.cs:65
  ## PowersTab spaces its 64x64 icons 76 px apart in both axes
  ## (PowersTab.cs:66 `int num = 9`, :71-72 `64x64`, :73 `num2 % num * 76`).
  PowersCellPitch* = 76
  PowersIconSize* = 64
  ## CollectionsPage lays its 64x64 item icons in a 10-column grid with a
  ## 68 px pitch (CollectionsPage.cs:180 `int num4 = 10`, :290-291 `* 68`,
  ## :305 `new Rectangle(x2, num7, 64, 64)`).
  CollectionsGridColumns* = 10
  CollectionsCellPitch* = 68
  CollectionsIconSize* = 64

proc collectionTabName*(tab: CollectionTab): string =
  case tab
  of ctShipped: "Shipped"
  of ctFish: "Fish"
  of ctMinerals: "Minerals"
  of ctArtifacts: "Artifacts"
  of ctCooking: "Cooking"
  of ctCrafting: "Crafting"
  of ctAchievements: "Achievements"
  of ctLetters: "Letters"

proc collectionTabCount*(): int =
  ord(high(CollectionTab)) + 1

proc entriesFor*(data: CollectionsData, tab: CollectionTab): seq[CollectionEntry] =
  case tab
  of ctShipped: data.shipped
  of ctFish: data.fish
  of ctMinerals: data.minerals
  of ctArtifacts: data.artifacts
  of ctCooking: data.cooking
  of ctCrafting: data.crafting
  of ctAchievements: data.achievements
  of ctLetters: data.letters

proc gotCount*(entries: seq[CollectionEntry]): int =
  for entry in entries:
    if entry.got:
      inc result

proc learnedCrafting*(data: MenuData): seq[CollectionEntry] =
  ## The crafting tab of the GameMenu lists only recipes the farmer knows
  ## (CraftingPage.GetRecipesToDisplay keeps Farmer.craftingRecipes); the
  ## Collections tab still shows every recipe with its learned flag.
  for entry in data.collections.crafting:
    if entry.got:
      result.add entry

proc heartsForPoints*(points: int): int =
  ## Friendship.cs: one heart per 250 points, ten hearts maximum.
  max(0, min(10, points div 250))

proc ensureVisible*(nav: var PageNav, visible: int) =
  ## Keeps the cursor inside the visible window; callers pass the row count
  ## their page actually draws.
  if visible <= 0:
    nav.scroll = 0
    return
  if nav.cursor < nav.scroll:
    nav.scroll = nav.cursor
  elif nav.cursor >= nav.scroll + visible:
    nav.scroll = nav.cursor - visible + 1
  if nav.scroll < 0:
    nav.scroll = 0

proc moveCursor*(nav: var PageNav, count, delta: int, visible: int) =
  ## Up/down on a list. Clamps at the ends (vanilla lists do not wrap) and
  ## scrolls just enough to keep the selection on screen.
  if count <= 0:
    nav.cursor = 0
    nav.scroll = 0
    return
  nav.cursor = max(0, min(nav.cursor + delta, count - 1))
  nav.ensureVisible(visible)

proc clampCursor*(nav: var PageNav, count, visible: int) =
  ## Re-clamps after the underlying list changed (e.g. a new day).
  nav.cursor = if count <= 0: 0 else: max(0, min(nav.cursor, count - 1))
  nav.ensureVisible(visible)

proc moveGridCursor*(nav: var PageNav, count, columns, dCol, dRow, visible: int) =
  ## Grid cursor for the Powers page: columns wrap inside a row, rows clamp.
  if count <= 0 or columns <= 0:
    nav.cursor = 0
    return
  var col = nav.cursor mod columns
  var row = nav.cursor div columns
  col = ((col + dCol) mod columns + columns) mod columns
  row = max(0, row + dRow)
  let next = row * columns + col
  nav.cursor = if next >= count: count - 1 else: next
  nav.ensureVisible(visible)
