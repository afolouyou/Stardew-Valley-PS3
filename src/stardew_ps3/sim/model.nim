## Aggregate persistent state for the Farm MVP.

import std/[options, sets, tables]
import ./[animals, buffs, calendar, community_center, containers, crab_pot,
          crops, equipment, island, items, machines, mines, museum,
          profession_effects, progression, rng,
          shipping, special_orders, weather]
# The UI reads GameSave.shippingSummary, so expose the fixed ShippedLine /
# ShippingSummary surface through model (the state module callers already use).
export shipping
# MachineState/MachineKind are part of GameSave's public surface.
export machines
# ChestState/ChestSpecial are part of GameSave's public surface.
export containers
# CrabPotState is part of GameSave's public surface.
export crab_pot
# MailState is part of FarmerState's public surface.
export progression

type
  FishCaughtEntry* = object
    ## One <fishCaught> dictionary item: qualified id -> [count, max size].
    itemId*: string
    count*: int
    maxSize*: int

  ChildState* = object
    ## Typed view of one <NPC xsi:type="Child"> living in the FarmHouse
    ## (StardewValley.Characters.Child). The save layer retains the original
    ## node so unknown fields round-trip; this record carries only what the
    ## family system reads and writes.
    name*: string
    daysOld*: int          ## <daysOld>: drives the age stages (Child.cs:322-336).
    ageStage*: int         ## NPC.Age: 0 newborn, 1 baby, 2 crawler, 3 toddler.
    isMale*: bool          ## NPC.Gender == Male.
    darkSkinned*: bool     ## <darkSkinned>.
    idOfParent*: int64     ## <idOfParent>, farmer UniqueMultiplayerID.
    positionX*, positionY*: float32  ## <Position>, pixels.

  PetState* = object
    ## Typed view of the <NPC xsi:type="Pet"> in the FarmHouse
    ## (StardewValley.Characters.Pet).
    name*: string
    petType*: string       ## "Cat" | "Dog" (Pet.cs:21-25).
    breed*: string         ## <whichBreed> index into Data/Pets breeds.
    friendship*: int       ## <friendshipTowardFarmer>, 0..1000.
    tileX*, tileY*: int    ## Standing tile, kept in sync with <Position>.
    facing*: int

  JotpkProgressState* = object
    ## Typed view of Farmer.jotpkProgress (Farmer.cs:860, the
    ## <JOTPKProgress> element; JOTPKProgress fields AbigailGame.cs:64-115).
    ## The save layer keeps the original node so unknown fields round-trip;
    ## this record carries exactly the fields LoadGame/SaveGame copy
    ## (AbigailGame.cs:1677-1748).
    bulletDamage*: int
    fireSpeedLevel*: int
    ammoLevel*: int
    spreadPistol*: bool
    runSpeedLevel*: int
    lives*: int
    coins*: int
    score*: int
    died*: bool
    whichRound*: int
    whichWave*: int
    heldItem*: int
    world*: int
    waveTimer*: int
    monsterChances*: seq[tuple[x, y: float64]]

  FarmerState* = object
    name*: string
    farmName*: string
    money*: int64
    ## Farmer.clubCoins (Farmer.cs:619): the casino's Qi-coin wallet. A plain
    ## public int, so XmlSerializer persists it as <clubCoins>.
    clubCoins*: int
    ## Farmer.QiGems (Farmer.cs:854-855, :1976-1985): netQiGems is a public
    ## NetIntDelta field tagged [XmlElement("qiGems")] and registered in
    ## NetFields (:2207), so XmlSerializer persists it. The Qi Gem shop
    ## currency (ShopMenu.currency_qiGems = 4) spends it.
    qiGems*: int
    ## Journey of the Prairie King progress (Farmer.cs:860). None when the
    ## vanilla NetRef is null (fresh save, or cleared after a game over).
    jotpkProgress*: Option[JotpkProgressState]
    maxItems*: int
    maxStamina*: int
    stamina*: int
    ## Combat state (Farmer.cs:662-664): health/maxHealth start at 100, the
    ## combat skill is experiencePoints[4] with its own level.
    health*: int
    maxHealth*: int
    combatLevel*: int
    combatXp*: int
    positionX*: float32
    positionY*: float32
    speed*: int
    facing*: int
    farmingLevel*: int
    ## Skill levels used by farming tool formulas (Farmer.cs experiencePoints
    ## indices: 0 farming, 1 fishing, 2 foraging, 3 mining, 4 combat).
    foragingLevel*: int
    miningLevel*: int
    luckLevel*: int
    ## Farmer.professions (Farmer.cs:229, NetStringHashSet? actually
    ## NetIntList): the 5/10-level profession ids. Kept as a set for the tool
    ## bonuses the farming lane reads: 5 Agriculturist, 12 Forester,
    ## 14 Lumberjack, 16 Botanist.
    professions*: HashSet[int]
    ## experiencePoints[0]/[2]/[3]: farming, foraging and mining XP
    ## (Farmer.cs:211, :3027-3095). Fishing (index 1) and combat (index 4)
    ## keep their dedicated fields above; sim/skills.nim reads them as one
    ## SkillKind array.
    farmingXp*: int
    foragingXp*: int
    miningXp*: int
    ## Farmer.newLevels (Farmer.cs:203): level-ups waiting for the
    ## end-of-night LevelUpMenu. Runtime only, never serialized. A tuple keeps
    ## model free of an import from sim/skills (skill = ord(SkillKind)).
    pendingLevelUps*: seq[tuple[skill, level: int]]
    currentToolIndex*: int
    homeLocation*: string
    lastSleepLocation*: string
    lastSleepPointX*, lastSleepPointY*: int
    ## Movie theater bookkeeping, both serialized on <Farmer>.
    ## lastSeenMovieWeek is the TotalWeeks of the last screening (Farmer.cs:604,
    ## -1 when never); theaterBuildDate is the theater's TotalDays build date
    ## (Farmer.cs:1494-1503 proxies teamRoot.theaterBuildDate, -1 unbuilt).
    lastSeenMovieWeek*: int
    theaterBuildDate*: int
    shirtIndex*, pantsIndex*, hairIndex*: int
    ## Farmer.accessory (NetInt, Farmer.cs): index into
    ## Characters/Farmer/accessories, -1 for none.
    accessoryIndex*: int
    shirtColor*, pantsColor*, hairColor*: uint32
    ## Farmer.newEyeColor (Farmer.cs:504-505, default 122,68,52). The eye
    ## pixels of the base sheet are recoloured to this value
    ## (FarmerRenderer.ApplyEyeColor, FarmerRenderer.cs:361-371).
    eyeColor*: uint32
    female*: bool
    stepsTaken*: int64       ## Game1.stats.StepsTaken role: cumulative walk
                             ## counter feeding the daily weather seed
                             ## (_newDayAfterFade, Game1.cs:7854). Monotonic
                             ## across days like vanilla's Stats field
                             ## (StardewValley/Stats.cs:344); never reset at
                             ## sleep, only persisted with the save.
    inventory*: Inventory
    ## Typed view of <fishCaught> (Farmer.cs:757-758). Each entry is one
    ## dictionary item "(O)145" -> [count, maxSize] (:2993-3024); the order is
    ## the XML child order so an untouched save round-trips byte-for-byte.
    fishCaught*: seq[FishCaughtEntry]
    ## experiencePoints[1]: fishing XP (Farmer.cs:3048). Index 0 is farming.
    fishingExperience*: int
    ## The saved <fishingLevel> NetInt, recomputed from the XP on gain
    ## (Farmer.getBaseExperienceForLevel, Farmer.cs:3121-3137).
    fishingLevel*: int
    ## Wave 4 crafting: set of recipe names the farmer has learned. Populated
    ## from <craftingRecipes> at load; empty set for brand-new saves. Shop
    ## purchases with isRecipe=true add entries here instead of inventory.
    ## Mirrors Farmer.craftingRecipes (Farmer.cs:608, NetStringDictionary).
    knownRecipes*: HashSet[string]
    ## Farmer.cookingRecipes (Farmer.cs:220-221, NetStringDictionary): the
    ## cooking recipes the farmer has learned. The save layer keeps the int
    ## values (times crafted) in the retained DOM.
    knownCookingRecipes*: HashSet[string]
    ## Farmer.houseUpgradeLevel (NetInt). 0 is the starter cabin; the kitchen
    ## (stove + fridge) exists from level 1 onwards (FarmHouse.cs:108-118,
    ## :1804).
    houseUpgradeLevel*: int
    ## Farmer.trashCanLevel (Farmer.cs:621): the trash-can upgrade tier. A
    ## higher tier reclaims 15% of the store price per level when trashing
    ## (Utility.getTrashReclamationPrice, Utility.cs:3177-3192).
    trashCanLevel*: int
    ## Farmer.netSpouse (Farmer.cs:802, :1534-1552): internal NPC name of the
    ## spouse/roommate, "" when unmarried. Serialized as <spouse>.
    spouse*: string
    ## Farmer.favoriteThing (Farmer.cs:804-806): the answer from character
    ## creation, shown by dialogue's %favorite token. Serialized as
    ## <favoriteThing> on the player node.
    favoriteThing*: string
    ## Farmer.giftedItems (Farmer.cs:766, :2263): per-NPC item-id counts of
    ## every gift ever given. It is what hasItemBeenGifted /
    ## hasGiftTasteBeenRevealed read (Farmer.cs:3176-3200), so it also backs
    ## the ProfileMenu gift log. Outer key is the NPC name, inner key the
    ## item id, value the count. Typed view of <giftedItems>; the DOM keeps
    ## the original node and sync edits only the entries the port writes.
    giftedItems*: Table[string, Table[string, int]]
    ## FarmHouse.cribStyle (NetInt): 0 no crib, 1 the default crib, other
    ## values are the renovated styles. Loaded from the FarmHouse location.
    cribStyle*: int
    ## Children and pet living in the FarmHouse. They are NPC characters in
    ## vanilla; the save layer types their FarmHouse <characters> entries.
    children*: seq[ChildState]
    pet*: Option[PetState]
    ## Farmer.achievements (Farmer.cs:243): achievement indices the player has
    ## earned. Used by the shop owner/stock gates (PLAYER_HAS_ACHIEVEMENT).
    achievements*: HashSet[int]
    ## Derived convenience for PLAYER_HAS_ALL_ACHIEVEMENTS; false unless the
    ## save or a test explicitly says otherwise.
    hasAllAchievements*: bool
    ## Farmer.basicShipped (Farmer.cs:748-749): unqualified object ids that
    ## have ever been shipped. Perfection reads membership, not the counts.
    basicShipped*: HashSet[string]
    ## Farmer.recipesCooked keys (Farmer.cs:746-747): output item ids cooked
    ## at least once. Perfection reads membership only.
    recipesCooked*: HashSet[string]
    ## Crafting recipe names whose retained count is > 0 (crafted at least
    ## once), the value getCraftedRecipesPercent checks (Utility.cs:3068-3070).
    craftedRecipes*: HashSet[string]
    ## Farmer.hasCompletedAllMonsterSlayerQuests (Farmer.cs:827-828), the
    ## perfection requirement. Serialized as a player bool.
    hasCompletedAllMonsterSlayerQuests*: bool
    ## Farmer.stats counters by vanilla key ("Book_Roe", "ticketPrizesClaimed",
    ## "daysPlayed", ...). Shops read these through PLAYER_STAT.
    playerStats*: Table[string, int]
    ## Mail flags and queued letters (Farmer.cs:253-259). The save layer owns
    ## the DOM mapping; the daily transfer runs in beginNextDay.
    mail*: MailState
    ## Farmer.eventsSeen (Farmer.cs:237, serialized :2129): event ids already
    ## played. Persisted as repeated <string> children and consulted by
    ## GameLocation.checkEventPrecondition before any other precondition
    ## (GameLocation.cs:16489). Game1.eventsSeenSinceLastLocationChange is a
    ## separate in-memory set that is cleared on every location change
    ## (Game1.cs:663, :6401) and is intentionally not saved.
    eventsSeen*: HashSet[string]
    ## Typed view of the quest journal (Farmer.questLog, Farmer.cs:199).
    questLog*: seq[QuestEntry]
    ## Runtime buffs (Farmer.buffs, Farmer.cs:331). Never serialized: the
    ## BuffManager net fields are not part of the save XML, so a reload starts
    ## with an empty manager exactly like vanilla.
    buffs*: BuffManager
    ## Equipped gear read from <hat>/<boots>/<shirtItem>/<pantsItem>/
    ## <leftRing>/<rightRing>/<trinket>. The DOM keeps the original nodes; this
    ## is the typed view used for stat effects.
    equipment*: EquipmentState
  FurnitureState* = object
    name*: string
    itemId*: string
    tileX*, tileY*: int
    sourceX*, sourceY*, sourceW*, sourceH*: int
    boxX*, boxY*, boxW*, boxH*: int
    flipped*: bool
    ## Furniture settlement fields (Furniture.cs:62-81). rotations is the
    ## number of distinct orientations the item supports, currentRotation the
    ## active one; furnitureType drives seat/table/bed semantics and is kept
    ## so the host can decide what can be sat on.
    furnitureType*: int
    rotations*: int
    currentRotation*: int
    isTable*: bool

  SlimeSaveState* = object
    ## Typed view of one <GreenSlime> in a Slime Hutch interior's
    ## <characters>. GreenSlime.cs:40-97 declares the persisted NetFields
    ## (cute, ageUntilFullGrown, color, ...); Character.cs supplies name and
    ## Position. Unknown fields stay in the DOM.
    id*: int                  ## runtime id, not persisted
    name*: string
    ## "r,g,b,a" when the <color> node exposes R/G/B/A; otherwise empty and
    ## the colour node is preserved untouched.
    color*: string
    cute*: bool
    ageUntilFullGrown*: int
    health*: int
    tileX*, tileY*: int

  SlimeBall* = object
    ## One (BC)56 Slime Ball dropped by SlimeHutch.DayUpdate
    ## (SlimeHutch.cs:91-105). Vanilla persists it as an ordinary object in
    ## the hutch interior <objects>; save_xml types exactly those nodes and
    ## syncs collected/dropped balls back into that dictionary.
    x*, y*: int

  BuildingState* = object
    buildingType*: string
    tileX*, tileY*: int
    tilesWide*, tilesHigh*: int
    humanDoorX*, humanDoorY*: int
    ## Persisted Building fields the carpenter and the interior warps read
    ## (Building.cs:38-164). Defaults are the vanilla NetField defaults.
    id*: string              ## <id>, a GUID string
    skinId*: string
    maxOccupants*: int
    currentOccupants*: int
    daysOfConstructionLeft*: int
    daysUntilUpgrade*: int
    upgradeName*: string
    animalDoorX*, animalDoorY*: int
    animalDoorOpen*: bool
    animalDoorOpenAmount*: float
    hayCapacity*: int
    magical*: bool
    owner*: int64
    ## First warp of the interior GameLocation, read from
    ## <indoors><GameLocation><warps><Warp>. Empty targetName when there is no
    ## interior. Building.cs:1799-1816 derives the door warp from it.
    indoorsName*: string
    warpTargetName*: string
    warpTargetX*, warpTargetY*: int
    warpFromX*, warpFromY*: int
    ## Animals living in this building's <indoors> (Coop/Barn interiors).
    ## Typed view of the <animals> dictionary; the DOM layer preserves every
    ## unknown FarmAnimal field. Empty for buildings without an interior.
    animals*: seq[AnimalState]
    ## Feed trough hay: the number of (O)178 objects on Trough tiles of the
    ## interior (AnimalHouse.cs:195-225). Parsed from the indoors <objects>
    ## and written back into the existing hay nodes.
    hay*: int
    ## The interior map's AutoFeed property (AnimalHouse.cs:186-193). Filled
    ## by the host from the loaded Coop/Barn map.
    autoFeed*: bool
    ## Overnight produce dropped on the interior floor by dayUpdate
    ## (FarmAnimal.cs:1082-1092). Live state: vanilla persists these as
    ## GameLocation objects, which the port does not write yet.
    floor*: seq[FloorItem]
    ## Incubator egg currently warming in the house and its elapsed days
    ## (AnimalHouse.cs:108-160, MachineData.IsIncubator). Live state.
    incubatorEgg*: string
    incubatorDays*: int
    ## Slime Hutch interior (SlimeHutch.cs:14-18): the two persisted
    ## NetFields plus a typed view of its GreenSlime characters.
    slimeMatingsLeft*: int
    slimeWaterSpots*: array[4, bool]  ## SlimeHutch.cs:17 NetArray size 4
    slimes*: seq[SlimeSaveState]
    ## Live (BC)56 balls dropped by the day pass; collected on their tile.
    ## Loaded from and synced back into the hutch interior <objects>.
    slimeBalls*: seq[SlimeBall]
    ## Fish Pond NetFields (Buildings/FishPond.cs:36-65). fishCount is
    ## currentOccupants and the cap is maxOccupants, both shared with every
    ## Building; the rest are pond-only and default to vanilla's zero values.
    ## The save layer types exactly these fields and leaves <sign>,
    ## <overrideWaterColor> and unknown nodes untouched.
    pondFishType*: string
    pondLastUnlockedPopulationGate*: int
    pondHasCompletedRequest*: bool
    pondGoldenAnimalCracker*: bool
    pondNeededItemId*: string
    pondNeededItemCount*: int
    pondOutputItemId*: string
    pondOutputItemCount*: int
    pondDaysSinceSpawn*: int
    pondNettingStyle*: int
    pondSeedOffset*: int
    pondHasSpawnedFish*: bool

  FriendshipStatus* = enum
    ## Mirrors StardewValley.FriendshipStatus (Friendship.cs / the Status enum).
    ## Only Friendly and Married matter for the Wave 2 social core; Dated /
    ## Engaged / Divorced are parsed so an existing PC friendship round-trips
    ## unchanged but the port never advances them yet.
    friendFriendly
    friendDated
    friendEngaged
    friendMarried
    friendDivorced

  FriendshipState* = object
    ## Typed view of one <friendshipData> entry (Farmer.cs:771-772,
    ## NetStringDictionary<Friendship>; fields from Friendship.cs:9-30).
    ## Unknown sub-fields present in the XML are preserved verbatim by the
    ## DOM layer; this record only carries what the social core reads/writes.
    points*: int          # <Points>, capped at 2500 = 10 hearts * 250 pts
    giftsThisWeek*: int   # <GiftsThisWeek>, reset Monday by newDay
    giftsToday*: int      # <GiftsToday>
    talkedToToday*: bool  # <TalkedToToday>, set on first dialogue each day
    status*: FriendshipStatus
    ## Remaining scalar Friendship fields (Friendship.cs:9-30). The WorldDate
    ## fields (LastGiftDate, WeddingDate, NextBirthingDate) stay in the DOM
    ## untouched: they are composite <WorldDate> nodes, and a half-typed copy
    ## would risk the byte-for-byte round-trip. These three are plain scalars
    ## and round-trip through save_xml's selective sync.
    proposalRejected*: bool    # <ProposalRejected>
    proposer*: int64           # <Proposer>, farmer UniqueMultiplayerID
    roommateMarriage*: bool    # <RoommateMarriage>
    ## WorldDate fields (Friendship.cs:16-20). None means the XML node was
    ## absent or xsi:nil. The save layer edits an existing node in place and
    ## never fabricates one; see save_xml.syncFriendships.
    lastGiftDate*: Option[GameDate]     # <LastGiftDate>
    weddingDate*: Option[GameDate]      # <WeddingDate>
    nextBirthingDate*: Option[GameDate] # <NextBirthingDate>

  ShopPlayerItems* = object
    ## One ShopLocation's player-sold inventory (ShopLocation.cs:9-13): the
    ## items currently on sale plus the queue that joins them tomorrow.
    itemsFromPlayerToSell*: seq[ItemStack]
    itemsToStartSellingTomorrow*: seq[ItemStack]

  ShopBuyer* = object
    ## The NPC facts Game1.UpdateShopPlayerItemInventory reads through
    ## Utility.GetRandomNpc: Data/Characters order, HomeRegion, the
    ## CanCommentOnPurchasedShopItems override, Age and spouse state
    ## (Game1.cs:8902-8948, Utility.cs:6024-6047).
    name*: string
    homeRegion*: string
    canComment*: bool
    canSocialize*: bool
    age*: int              ## NPC.Age: 0 adult, 1 teen, 2 child
    married*: bool

  ShopBuyerComment* = object
    ## One unit the 4% branch assigned to a commenting NPC. The line text is
    ## resolved by the host (Data/ExtraDialogue); the pure layer only records
    ## who bought which item.
    npc*: string
    item*: ItemStack

  GameSave* = object
    date*: GameDate
    farmer*: FarmerState
    ## SaveGame root strings (SaveGame.cs:62-64, :370-378, :1082-1083):
    ## Game1.samBandName and Game1.elliottBookName. Dialogue's %band/%book
    ## tokens read them (Dialogue.cs:1149-1152). Kept on the root state because
    ## they are SaveGame fields, not Farmer fields.
    samBandName*: string
    elliottBookName*: string
    farm*: FarmState
    ## GameLocation.piecesOfHay on the Farm: the shared silo store that
    ## auto-feed and trough refills draw from (GameLocation.cs:193-194,
    ## :16505-16528). Typed view of the <piecesOfHay> node.
    piecesOfHay*: int
    ## Processing machines placed in the loaded location. The vanilla state is
    ## the three Object fields heldObject/readyForHarvest/minutesUntilReady
    ## (Object.cs:391-415); the save layer keeps them on the <Object> node at
    ## the tile key, so this seq is a typed view of that DOM, not a second
    ## serialized copy.
    machines*: seq[MachineState]
    shippingBin*: seq[ItemStack]
    ## FarmHouse fridge contents (FarmHouse.cs:26-33). Typed view of the
    ## `<fridge><items>` Chest dictionary; the save layer preserves every
    ## unknown chest field and rewrites only the item list.
    fridge*: seq[ItemStack]
    ## Runtime-only overnight shipping breakdown (ShippingMenu.parseItems).
    ## Populated by beginNextDay before the bin is sold/cleared and consumed
    ## by the UI, then cleared via clearShippingSummary. Never serialized.
    shippingSummary*: ShippingSummary
    furniture*: seq[FurnitureState]
    ## Placed Chests. Typed view of <Object xsi:type="Chest"> entries in each
    ## location's <objects> dictionary; the save layer keeps the Chest node so
    ## sync rewrites only <items> and a move edits only the tile key.
    chests*: seq[ChestState]
    ## Placed Crab Pots. Typed view of <Object> entries with itemId 710 in
    ## each location's <objects> dictionary (CrabPot.cs:59); the save layer
    ## keeps the node so sync rewrites only bait/heldObject/readyForHarvest.
    crabPots*: seq[CrabPotState]
    ## DecoratableLocation applied patterns, keyed by area id ("0", "1",
    ## "Bedroom", ...): FarmHouse.appliedWallpaper / appliedFloor
    ## (DecoratableLocation.cs:25-47). The DOM nodes are retained by the save
    ## layer so unknown pattern ids round-trip verbatim.
    appliedWallpaper*: Table[string, string]
    appliedFloor*: Table[string, string]
    buildings*: seq[BuildingState]
    ## NPC friendships keyed by internal character name ("Lewis", "Pierre").
    ## Populated from <friendshipData> at load; empty map when the node is
    ## absent (a brand-new save has no entries). Sync writes back only the
    ## typed fields listed above and leaves unknown nodes untouched.
    friendships*: Table[string, FriendshipState]
    ## Wave 3 weather seam. Vanilla keeps these on Game1 statics rebuilt daily
    ## by UpdateWeatherForNewDay -> LocationWeather.UpdateDailyWeather
    ## (Game1.cs:8832-8875); the port stores them in the save so a reload mid-
    ## day reopens with the same sky. weatherForTomorrow holds the forecast
    ## string ("Sun"/"Rain"/"Storm"/"Snow"/"Wind"/"GreenRain"/"Festival") that
    ## becomes tomorrow's Weather; isRaining is today's resolved flag consumed
    ## by the rainy-dialogue override (NPC.cs:3868-3880). Lightning/snow/debris
    ## are the other persisted sky flags; dailyLuck is Game1.dailyLuck.
    weatherForTomorrow*: string
    isRaining*: bool
    isLightning*: bool
    isSnowing*: bool
    isDebrisWeather*: bool
    dailyLuck*: float64
    ## GameLocation.lightLevel per location name, read from each saved
    ## <GameLocation><lightLevel> NetFloat (GameLocation.cs:342-343, :751).
    ## It is a runtime value (lamps, sleeping indoors) that feeds
    ## _updateAmbientLighting's dusk branch (:7186); the save layer keeps the
    ## node untouched and this table is a read-only view of its initial value.
    locationLightLevels*: Table[string, float]
    ## Game1.stats.DaysPlayed: 0 on Spring 1 of year 1, incremented exactly
    ## once per sleep (Game1.cs:7796). Seeded from <stats> on load because
    ## vanilla RNGs use the stored value directly, not a date derivation.
    daysPlayed*: int
    ## Game1.uniqueIDForThisGame, the fourth seed component of every
    ## Utility.CreateRandom call. Preserved from the save root.
    uniqueIdForThisGame*: uint64
    ## Mine progress. SaveGame carries the lowest level and the per-level
    ## MineInfo counters (SaveGame.cs:177-185); the Farmer carries the deepest
    ## level and the times the bottom was reached (Farmer.cs:1230-1240,
    ## :1507-1512). The current shaft level is the player's location name, not
    ## a save field (MineShaft.cs:364).
    mineLowestLevelReached*: int
    mineLowestLevelReachedForOrder*: int
    minePermanentChanges*: Table[int, MineInfo]
    deepestMineLevel*: int
    timesReachedMineBottom*: int
    ## Farmer.chestConsumedMineLevels (Farmer.cs:893-894,
    ## NetIntDictionary<bool, NetBool>): shaft levels whose treasure chest was
    ## already opened. Level 100 is one of Utility.numStardropsFound's
    ## stardrop sources (Utility.cs:6075-6083), so it is typed rather than
    ## left in the DOM.
    chestConsumedMineLevels*: Table[int, bool]
    ## Community Center / Joja progress, mapped to the CommunityCenter
    ## location's saved net fields (CommunityCenter.cs:42-51, :103-107).
    communityCenter*: CommunityCenterState
    ## Museum donations, mapped to the ArchaeologyHouse location's
    ## <museumPieces> dictionary (LibraryMuseum.cs:47-50), plus the root-level
    ## <lostBooksFound> counter (SaveGame.cs).
    museum*: MuseumState
    ## FarmerTeam.specialOrders (FarmerTeam.cs:93), the accepted special
    ## orders. The save layer keeps each <SpecialOrder> node and syncs only
    ## the fields this typed view owns; unknown fields stay verbatim.
    specialOrders*: seq[ActiveSpecialOrder]
    ## Ginger Island root counters and trackers (SaveGame.cs:78-80, :165,
    ## :214). Kept in one record so the save layer syncs them together and
    ## the island progression reads them from one place.
    island*: IslandState
    ## Ginger Island per-location progress (Field Office donations/surveys,
    ## mermaid and crystal puzzles). Vanilla keeps these on the island
    ## GameLocations; the save layer parses the nodes it owns and preserves
    ## every other location field verbatim.
    islandProgress*: IslandProgress
    ## Player-sold stock per ShopLocation, keyed by location name ("SeedShop",
    ## "FishShop"). Typed view of <itemsFromPlayerToSell> and
    ## <itemsToStartSellingTomorrow>; the save layer keeps the location nodes
    ## and rewrites only these two lists when they change.
    shopPlayerItems*: Table[string, ShopPlayerItems]

proc hasProfession*(farmer: FarmerState, id: int): bool =
  ## Farmer.professions.Contains(id).
  farmer.professions.contains(id)

const SpecialCharmMail* = "HasSpecialCharm"
  ## Mail flag behind Farmer.hasSpecialCharm (Farmer.cs:1416-1428).

proc hasSpecialCharm*(farmer: FarmerState): bool =
  ## Farmer.hasSpecialCharm is derived from mailReceived, not a saved bool
  ## (Farmer.cs:1416-1428). The obsolete <hasSpecialCharm> element
  ## (Farmer.cs:391-393) is kept verbatim by the save DOM but does not drive
  ## gameplay in 1.6.
  for mail in farmer.mail.received:
    if mail == SpecialCharmMail:
      return true
  false

proc effectiveDailyLuck*(state: GameSave): float64 =
  ## Farmer.DailyLuck (Farmer.cs:1618): team.sharedDailyLuck plus the Special
  ## Charm's 0.025, clamped to [-0.2, 0.2]. state.dailyLuck stays the raw
  ## <dailyLuck> value (SaveGame.cs:108,381 = team.sharedDailyLuck), so the
  ## save round-trips byte-for-byte and this is derived on read.
  let charm = if state.farmer.hasSpecialCharm: 0.025 else: 0.0
  min(0.2, max(-0.2, state.dailyLuck + charm))

proc initGameSave*(): GameSave =
  result.date = initGameDate(1, Spring, 1)
  result.island = initIslandState()
  result.islandProgress = initIslandProgress()
  result.farmer.maxItems = 36
  result.farmer.maxStamina = 270
  result.farmer.stamina = 270
  result.farmer.maxHealth = 100
  result.farmer.health = 100
  result.farmer.speed = 5
  result.farmer.facing = 2
  result.farmer.currentToolIndex = 0
  result.farmer.homeLocation = "FarmHouse"
  result.farmer.lastSleepLocation = "FarmHouse"
  result.farmer.shirtIndex = -1
  result.farmer.pantsIndex = 0
  result.farmer.hairIndex = 0
  result.farmer.accessoryIndex = -1
  result.farmer.shirtColor = 0xFFFFFF'u32
  result.farmer.pantsColor = 0x2E55B7'u32
  result.farmer.hairColor = 0x592717'u32
  result.farmer.inventory = initInventory(36)
  result.farmer.giftedItems = initTable[string, Table[string, int]]()
  result.farmer.knownRecipes = initHashSet[string]()
  result.farmer.knownCookingRecipes = initHashSet[string]()
  result.farmer.buffs = initBuffManager()
  result.farmer.equipment = initEquipmentState()
  result.friendships = initTable[string, FriendshipState]()
  result.shopPlayerItems = initTable[string, ShopPlayerItems]()
  result.minePermanentChanges = initTable[int, MineInfo]()
  result.communityCenter = initCommunityCenter()
  result.museum = initMuseumState()
  # SaveGame.mine_lowestLevelReachedForOrder defaults to -1 (SaveGame.cs:185).
  result.mineLowestLevelReachedForOrder = -1
  # Fresh saves always wake up under clear skies: Game1.newGame seeds
  # weatherForTomorrow = "Sun" (Game1.cs:3171) and the day-1 guard in
  # getWeatherModificationsForDate keeps it that way through day 4.
  result.weatherForTomorrow = "Sun"
  result.isRaining = false
  result.isLightning = false
  result.isSnowing = false
  result.isDebrisWeather = false
  result.dailyLuck = 0.001
  ## FarmerTeam.sharedDailyLuck's NetDouble default (FarmerTeam.cs:216);
  ## Game1.newGame sets it explicitly to 0.001 (Game1.cs:3354). The morning
  ## roll overwrites it (Game1.cs:7935), but a never-advanced save keeps it.

proc recordGiftGiven*(state: var GameSave, npcName, itemId: string) =
  ## Farmer.onGiftGiven (Farmer.cs:3154-3166): bump giftedItems[npc][item].
  ## The inner table is rebuilt rather than mutated in place because
  ## initialState shares the loaded tables; a fresh table keeps the
  ## change-detection in save_xml honest.
  if npcName.len == 0 or itemId.len == 0:
    return
  # Rebuild both dictionaries instead of assigning into a shallow copy:
  # initialState shares the loaded seq storage, and mutating it in place
  # would make the save layer think nothing changed.
  var outer = initTable[string, Table[string, int]]()
  for name, entries in state.farmer.giftedItems:
    var copy = initTable[string, int]()
    for key, value in entries:
      copy[key] = value
    outer[name] = copy
  var inner = outer.getOrDefault(npcName, initTable[string, int]())
  inner[itemId] = inner.getOrDefault(itemId, 0) + 1
  outer[npcName] = inner
  state.farmer.giftedItems = outer

proc hasItemBeenGifted*(state: GameSave, npcName, itemId: string): bool =
  ## Farmer.hasItemBeenGifted (Farmer.cs:3189-3200).
  state.farmer.giftedItems.hasKey(npcName) and
    state.farmer.giftedItems[npcName].getOrDefault(itemId, 0) > 0

proc hasGiftTasteBeenRevealed*(state: GameSave, npcName, itemId: string): bool =
  ## Farmer.hasGiftTasteBeenRevealed (Farmer.cs:3176-3187): a positive count
  ## means it was gifted; a zero entry means revealGiftTaste marked it seen.
  state.farmer.giftedItems.hasKey(npcName) and
    state.farmer.giftedItems[npcName].hasKey(itemId)

proc sellPrice*(item: ItemStack): int =
  item.sellToStorePrice() * item.stack

proc sellPrice*(item: ItemStack, professions: Professions): int =
  ## Profession-aware unit price (Object.getPriceAfterMultipliers), times the
  ## stack. `sellPrice(item)` keeps the bare price for callers without a save.
  professions.professionAwareSellPrice(item) * item.stack

proc sellShippingBin*(state: var GameSave): int64 =
  ## Game1.newDay ships the bin before location DayUpdate: each Object adds
  ## sellToStorePrice * stack after the profession multipliers, then the bin is
  ## cleared. Non-Object items add 0.
  for item in state.shippingBin:
    if item.itemType == "Object":
      result += int64(item.sellPrice(state.farmer.professions))
      # Farmer.shippedBasic (Farmer.cs:2848-2855) records the unqualified
      # object id for the shipped-items collection; perfection reads
      # membership (Utility.cs:1110-1134).
      state.farmer.basicShipped.incl item.itemId
  state.farmer.money += result
  state.shippingBin.setLen(0)

proc daysPlayedFromDate(date: GameDate): int =
  ## Same derivation talkToNpc uses for the dialogue seed: year*112 + season*
  ## 28 + day, with year 1 starting at 0 so spring-1 of year 1 is day 1.
  ## This is the 1-based day number; stats.DaysPlayed is one lower (0-based
  ## index of the day just finished), see statsDaysPlayedFromDate.
  (date.year - 1) * 112 + ord(date.season) * 28 + date.day

proc statsDaysPlayedFromDate*(date: GameDate): int =
  ## Fallback for save files without a <stats> block (hand-written fixtures):
  ## stats.DaysPlayed starts at 0 on Spring 1 and reaches day-1 on every later
  ## date, so the derivation is simply the 1-based day number minus one.
  max(0, daysPlayedFromDate(date) - 1)

proc rollWeatherForecast(date: GameDate, defaultWeather: string): string =
  ## Reproduces getWeatherModificationsForDate's deterministic anchors exactly
  ## (Game1.cs:8789-8830). The stochastic tail lives in Data/LocationContexts
  ## WeatherConditions and is deferred to Wave 3 alongside that dump; until
  ## then every other day inherits whatever forecast was already set.
  let played = daysPlayedFromDate(date)
  result = defaultWeather
  if date.day == 1 or played <= 4:
    result = "Sun"
  if played == 3:
    result = "Rain"
  if date.season == Summer and date.day mod 13 == 0:
    result = "Storm"

proc applyWeatherForNewDay(state: var GameSave) =
  ## LocationWeather.InitializeDayWeather + UpdateDailyWeather's switch
  ## (StardewValley.Network/LocationWeather.cs:126-158): today's sky comes from
  ## yesterday's forecast, then the forecast resets to Sun before the next roll.
  ##
  ## UpdateWeatherForNewDay runs getWeatherModificationsForDate on the field
  ## BEFORE UpdateDailyWeather consumes it (Game1.cs:8834 then :8851), so the
  ## deterministic anchors (first days Sun, day 3 Rain, green rain, summer
  ## storms) apply to TODAY's sky, not to tomorrow's roll. Applying them to the
  ## consumed forecast is what makes the day-3 tutorial rain land on day 3
  ## instead of day 4; the stochastic ladder then replaces tomorrow's forecast.
  let consumed = weatherOverridesForDate(state.date, state.daysPlayed,
                                         state.uniqueIdForThisGame,
                                         state.weatherForTomorrow)
  let flags = skyFlagsFor(consumed, state.date.season)
  state.isRaining = flags.raining
  state.isSnowing = flags.snowing
  state.isLightning = flags.lightning
  state.isDebrisWeather = flags.debris
  # Roll tomorrow AFTER resolving today's sky from yesterday's forecast,
  # matching _newDayAfterFade -> UpdateWeatherForNewDay ordering where
  # ApplyWeatherForNewDay consumes the old field and UpdateDailyWeather writes
  # the new one into netWorldState (Game1.cs:8834-8851). Installs with
  # Data/LocationContexts replace this anchor-only result with the stochastic
  # ladder through FarmWorld.weatherReroll.
  state.weatherForTomorrow = rollWeatherForecast(state.date, "Sun")

proc beginNextDay*(state: var GameSave) =
  ## Game1._newDayAfterFade up to (but not including) the location DayUpdate
  ## pass: date, daysPlayed, today's weather promotion + anchor forecast,
  ## shipping sale, stamina and friendship reset. Farm.updateDay runs
  ## separately because vanilla runs it after the stochastic weather roll and
  ## its water-retention draws come from that same shared morning stream
  ## (Game1.cs:8359 UpdateWeatherForNewDay, :8431 location.DayUpdate).
  state.date.advanceDay()
  # Game1._newDayAfterFade increments the day counter beside dayOfMonth
  # (Game1.cs:7793-7797); every per-day RNG seed sees the new value.
  inc state.daysPlayed
  # Mail queued yesterday becomes today's mailbox before the weather pass
  # (Game1.cs:7920 ReceiveMailForTomorrow, :8359 UpdateWeatherForNewDay).
  discard state.farmer.mail.receiveMailForTomorrow()
  # Timed quests lose a day and expired ones leave the journal (Farmer.cs:
  # 3553-3560 runs inside player.dayupdate, Game1.cs:7932).
  discard state.farmer.questLog.advanceQuestDays()
  # Wave 3 weather seam: resolve today's sky from yesterday's forecast and
  ## roll the next one before crops read moisture (vanilla applies weather
  ## inside _newDayAfterFade ahead of location DayUpdate, Game1.cs:7800+).
  state.applyWeatherForNewDay()
  # ShippingMenu.parseItems runs while the bin still holds the day's items;
  # capture the display summary BEFORE sellShippingBin clears it. The credited
  # money path is untouched (same sellToStorePrice * stack).
  state.shippingSummary = buildShippingSummary(
    state.shippingBin, state.farmer.professions)
  discard state.sellShippingBin()
  state.farmer.stamina = state.farmer.maxStamina
  # Wave 2 social core, upgraded to the faithful daily cycle of
  # Farmer.resetFriendshipsForNewDay (Farmer.cs:4102-4137). Per registered
  # entry, in vanilla's order:
  #   * datable-singleton flag (:4114-4117) lowers the decay threshold to 2000;
  #     the port does not store per-NPC datable in the save state, so it
  #     resolves false (threshold stays 2500) — seam to CharacterData.datable.
  #   * spouse -20 when not talked (:4120-4121). The port never advances
  #     marriage, but a loaded PC save can carry Status=Married; that entry IS
  #     the spouse (only the spouse holds Married status in friendshipData).
  #   * dating -8 when not talked and Points < 2500 (:4122-4124). IsDating()
  #     covers Dating, Engaged and Married (Friendship.cs:237-244); the spouse
  #     branch above takes precedence exactly like vanilla's else-if.
  #   * talked -> clear TalkedToToday (:4126-4128); otherwise decay -2 when
  #     (not flag and Points < 2500) or (flag and Points < 2000)
  #     (:4129-4133), floored at 0 like changeFriendship's Math.Max
  #     (Farmer.cs:5589).
  #   * GiftsToday clears every morning (updateFriendshipGifts sees a fresh
  #     date, Farmer.cs:4146-4150); GiftsThisWeek rolls over only on Mondays
  #     (:4152-4158) and stays untouched until the gifting system lands.
  # Deferred, inert without their subsystems: the datable flag above, wedding
  # dates, and the +10 point grant for gifts delivered by quests.
  for name, friendship in state.friendships.mpairs:
    var points = friendship.points
    let dating = friendship.status in
        {friendDated, friendEngaged, friendMarried}
    let isSpouse = friendship.status == friendMarried
    let talkedToToday = friendship.talkedToToday
    if isSpouse and not talkedToToday:
      points = max(0, points - 20)          # Farmer.cs:4120-4121
    elif dating and not talkedToToday and points < 2500:
      points = max(0, points - 8)           # Farmer.cs:4122-4124
    if talkedToToday:
      discard                               # TalkedToToday = false below
    elif points < 2500:
      # flag resolves false in the port (see seam above): the !flag arm only.
      points = max(0, points - 2)           # Farmer.cs:4129-4133
    # Copy the entry and only rewrite the fields the daily reset owns, so the
    # typed marriage scalars (proposalRejected/proposer/roommateMarriage) and
    # any future field survive the reset instead of being zeroed.
    var updated = friendship
    updated.points = points
    updated.giftsToday = 0
    updated.talkedToToday = false
    state.friendships[name] = updated

# --- ShopLocation player-sold stock -----------------------------------------
#
# SeedShop and FishShop are ShopLocation instances (ShopLocation.cs): anything
# the player sells there is queued on itemsToStartSellingTomorrow, joins the
# shelf on the next DayUpdate, and slowly "sells" to imaginary customers the
# following mornings. Both lists live per location in GameSave.shopPlayerItems
# and are persisted through the location XML.

const
  MaxItemsToSellFromPlayer* = 11
    ## ShopLocation.maxItemsToSellFromPlayer (ShopLocation.cs:9).

proc isShopLocation*(locationName: string): bool =
  ## The two locations vanilla types as ShopLocation and updates in
  ## Game1.UpdateShopPlayerItemInventory (Game1.cs:8446-8447).
  locationName == "SeedShop" or locationName == "FishShop"

proc mergeShopItem(list: var seq[ItemStack], item: ItemStack) =
  ## ShopLocation.DayUpdate merge (ShopLocation.cs:145-151): the first row with
  ## the same Name and Quality absorbs the stack, otherwise a new row is added.
  for row in list.mitems:
    if row.name == item.name and row.quality == item.quality:
      row.stack += item.stack
      return
  list.add item

proc shopLocationDayUpdate*(entry: var ShopPlayerItems) =
  ## ShopLocation.DayUpdate (ShopLocation.cs:135-160): the tomorrow queue moves
  ## onto the shelf while it has fewer than 11 rows, merging equal stacks. It
  ## walks the queue backwards like vanilla, so appended rows keep that order.
  if entry.itemsToStartSellingTomorrow.len == 0:
    return
  var keep = newSeq[bool](entry.itemsToStartSellingTomorrow.len)
  for i in countdown(entry.itemsToStartSellingTomorrow.len - 1, 0):
    if entry.itemsFromPlayerToSell.len < MaxItemsToSellFromPlayer:
      mergeShopItem(entry.itemsFromPlayerToSell,
                    entry.itemsToStartSellingTomorrow[i])
    else:
      keep[i] = true
  var remaining: seq[ItemStack]
  for i, item in entry.itemsToStartSellingTomorrow:
    if keep[i]:
      remaining.add item
  entry.itemsToStartSellingTomorrow = remaining

proc pickCommentBuyer(buyers: openArray[ShopBuyer],
                      rng: var CompatRandom): int =
  ## Utility.GetRandomNpc (Utility.cs:6024-6047) over the Data/Characters
  ## order: keep the buyers matching the shop predicate, draw an index, accept
  ## it when it can socialize, otherwise drop it and redraw. -1 mirrors the
  ## null return.
  var candidates: seq[int] = @[]
  for i, buyer in buyers:
    if buyer.canComment or buyer.homeRegion == "Town":
      candidates.add i
  while candidates.len > 0:
    let pick = int(rng.nextInt(int32(candidates.len)))
    let index = candidates[pick]
    if buyers[index].canSocialize:
      return index
    candidates.delete(pick)
  -1

proc updateShopPlayerItemInventory*(entry: var ShopPlayerItems,
                                    rng: var CompatRandom,
                                    buyers: openArray[ShopBuyer],
                                    purchased: var HashSet[string],
                                    comments: var seq[ShopBuyerComment]): int =
  ## Game1.UpdateShopPlayerItemInventory (Game1.cs:8902-8948). Non-Objects are
  ## dropped. The 4% branch picks a random NPC (consuming a unit when it is not
  ## a child and not married), then the 15% silent-sale roll runs only when no
  ## unit was consumed. Mirrors C#'s `for (i = 0; i < obj.Stack; i++)`: the
  ## bound re-reads the shrinking stack and ConsumeStack returns null without
  ## mutating at 1, so a multi-unit stack keeps its last unit after one pass.
  var index = entry.itemsFromPlayerToSell.len - 1
  while index >= 0:
    var item = entry.itemsFromPlayerToSell[index]
    if item.itemType != "Object":
      entry.itemsFromPlayerToSell.delete(index)
      dec index
      continue
    var removeRow = false
    var i = 0
    while i < item.stack:
      var consumed = false
      if item.edibility != -300 and rng.nextDouble() < 0.04:
        let buyerIndex = pickCommentBuyer(buyers, rng)
        if buyerIndex >= 0:
          let buyer = buyers[buyerIndex]
          if buyer.age != 2 and not buyer.married:
            # The line itself comes from getPurchasedItemDialogueForNPC; the
            # host owns that text, so record the assignment here.
            if buyer.name notin purchased:
              purchased.incl buyer.name
              comments.add ShopBuyerComment(npc: buyer.name, item: item)
            if item.stack - 1 <= 0:
              removeRow = true
              inc result
              break
            item.stack -= 1
            inc result
            consumed = true
      if not consumed and rng.nextDouble() < 0.15:
        if item.stack - 1 <= 0:
          removeRow = true
          inc result
          break
        item.stack -= 1
        inc result
      inc i
    if removeRow:
      entry.itemsFromPlayerToSell.delete(index)
    else:
      entry.itemsFromPlayerToSell[index] = item
    dec index

proc updateShopPlayerItemInventory*(entry: var ShopPlayerItems,
                                    rng: var CompatRandom): int =
  ## Roster-less overload: no NPC can be picked, so the 4% roll draws nothing
  ## extra (GetRandomNpc returns null without a Next call) and only the 15%
  ## silent sale consumes units.
  let noBuyers: seq[ShopBuyer] = @[]
  var purchased = initHashSet[string]()
  var comments: seq[ShopBuyerComment]
  updateShopPlayerItemInventory(entry, rng, noBuyers, purchased, comments)


proc advanceShopLocations*(state: var GameSave, rng: var CompatRandom,
                           buyers: openArray[ShopBuyer],
                           comments: var seq[ShopBuyerComment]): int =
  ## Overnight ShopLocation pass with an NPC roster. `comments` collects the
  ## units the 4% branch assigned to a villager so the host can queue their
  ## Data/ExtraDialogue line. purchased_item_npcs is shared between SeedShop
  ## and FishShop, exactly like the HashSet in Game1.cs:8445.
  var purchased = initHashSet[string]()
  for name in ["SeedShop", "FishShop"]:
    if not state.shopPlayerItems.hasKey(name):
      continue
    var entry = state.shopPlayerItems[name]
    shopLocationDayUpdate(entry)
    result += updateShopPlayerItemInventory(entry, rng, buyers, purchased,
                                            comments)
    state.shopPlayerItems[name] = entry

proc advanceShopLocations*(state: var GameSave, rng: var CompatRandom): int =
  ## Without a roster no NPC comments; only the silent 15% sales consume.
  let noBuyers: seq[ShopBuyer] = @[]
  var comments: seq[ShopBuyerComment]
  advanceShopLocations(state, rng, noBuyers, comments)


proc recordPlayerSoldItem*(state: var GameSave, locationName: string,
                           item: ItemStack, units: int) =
  ## ShopMenu's sell branch (ShopMenu.cs:1063-1078): an edible Object sold at a
  ## ShopLocation is queued for resale tomorrow. `units` is how many left the
  ## slot; vanilla queues the whole sold stack.
  if not isShopLocation(locationName) or units <= 0:
    return
  if item.itemType != "Object" or item.edibility == -300:
    return
  var one = item
  one.uid = 0
  one.stack = units
  var entry = state.shopPlayerItems.getOrDefault(locationName)
  entry.itemsToStartSellingTomorrow.add one
  state.shopPlayerItems[locationName] = entry

proc advanceToNextDay*(state: var GameSave) =
  ## Direct host/tool day advance for callers without a FarmWorld: seed the
  ## same morning Game1.random stream the world would build (new daysPlayed and
  ## new dayOfMonth, persisted StepsTaken), then run beginNextDay and the Farm
  ## terrain pass. The stochastic weather evaluator and the post-litter rain
  ## watering live in FarmWorld.advanceToNextDay, which threads the real shared
  ## stream through the same Farm.updateDay.
  var nextDate = state.date
  nextDate.advanceDay()
  var rng = createDailyRandom(state.uniqueIdForThisGame,
                              uint32(state.daysPlayed + 1),
                              state.farmer.stepsTaken, nextDate.day)
  state.beginNextDay()
  state.farm.updateDay(rng, state.date.season)
  # ShopLocation DayUpdate + morning item sales. Runs on a copy of the stream so
  # the already-pinned farm/litter draws do not move; the shop pass stays
  # deterministic from the same seed (see the stream-parity note on the family
  # pass in interaction.advanceToNextDay).
  var shopRng = rng
  discard state.advanceShopLocations(shopRng)

proc clearShippingSummary*(state: var GameSave) =
  ## Convenience wrapper for the UI: drop the runtime shipping breakdown.
  clearShippingSummary(state.shippingSummary)

proc advanceMachineMinutes*(state: var GameSave, minutes: int) =
  ## Feed the machines the elapsed in-game minutes. Vanilla reaches this from
  ## GameLocation.performTenMinuteUpdate, which ends with passTimeForObjects(10)
  ## on every ten-minute clock tick (GameLocation.cs:13661-13676); the overnight
  ## skip uses the same call with the minutes until 6am (Game1.cs:7791, :7906).
  passTimeForObjects(state.machines, minutes)

proc advanceMachineOvernight*(state: var GameSave, minutesUntilMorning: int) =
  ## The overnight pass (Game1.cs:7901-7909): minutes until 6am, then the
  ## whole-day outputs and OnlyCompleteOvernight machines finish.
  passOvernightForObjects(state.machines, max(minutesUntilMorning, 0))

proc machineIndexAt*(state: GameSave, tileX, tileY: int): int =
  ## Index of the machine on a tile, or -1. GameLocation.objects is keyed by
  ## the tile Vector2 and passTimeForObjects walks those pairs
  ## (GameLocation.cs:13647-13659), so a location holds one machine per tile.
  for index, machine in state.machines:
    if machine.tileX == tileX and machine.tileY == tileY:
      return index
  -1
