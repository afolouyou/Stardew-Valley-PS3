## Pure Ginger Island data: walnut totals, parrot perches, buried nuts and the
## Field Office fossil/survey tables.
##
## Every constant cites the vanilla source it was read from. Nothing here
## imports the host, the renderer or the platform layer, so both the sim and
## the host can use it (and the host tests can check it without assets).

import std/strutils

type
  ParrotPerch* = object
    ## One ParrotUpgradePerch: the tile that sells it, its walnut price and
    ## the mail flag the upgrade writes. `cost == -1` is the Golden Parrot,
    ## which is not bought but claimed once every walnut is found.
    key*: string          ## stable id used by tests and notices
    mapFile*: string      ## location map the perch lives in
    tileX*, tileY*: int   ## perch tile (front tile the player faces)
    cost*: int            ## GoldenWalnuts price; -1 for the Golden Parrot
    mailFlag*: string     ## mail written by the upgrade ("" for the parrot)

  FossilGroup* = enum
    fossilSkeleton, fossilSnake, fossilBat, fossilFrog

  FossilPiece* = object
    index*: int           ## IslandFieldOffice.piece_* ordinal (0..10)
    group*: FossilGroup
    label*: string        ## source constant name, for logs

  BuriedNut* = object
    ## One IslandLocation.buriedNutPoints entry. mapFile selects the location;
    ## vanillaName is the save key prefix ("Buried_<Name>_x_y", see
    ## IslandLocation.cs:304 and Multiplayer.cs:750-755).
    mapFile*: string
    vanillaName*: string
    x*, y*: int

  SurveyQuestion* = object
    ## One Professor Snail survey: every answer from low..high is offered and
    ## exactly one is correct (IslandFieldOffice.cs:632-671).
    low*, high*, correct*: int

  WalnutReward* = object
    ## A Field Office group reward. The walnut amount is only granted while
    ## fewer than 130 walnuts were found; at 130 the fallback item is given
    ## instead (IslandFieldOffice.cs:405-458).
    walnuts*: int
    itemId*: string
    maxWalnutItemId*: string

const
  ## IslandLocation.TOTAL_WALNUTS (IslandLocation.cs:19).
  TotalWalnuts* = 130

  ## IslandWest.IsQiWalnutRoomDoorUnlocked: max(0, found - 1) >= 100
  ## (IslandWest.cs:385-389).
  QiDoorWalnuts* = 100

  ## Field Office pieces (IslandFieldOffice.cs:17-39).
  TotalFossilPieces* = 11

  FossilPieces*: array[TotalFossilPieces, FossilPiece] = [
    FossilPiece(index: 0, group: fossilSkeleton, label: "piece_Skeleton_Back_Leg"),
    FossilPiece(index: 1, group: fossilSkeleton, label: "piece_Skeleton_Ribs"),
    FossilPiece(index: 2, group: fossilSkeleton, label: "piece_Skeleton_Front_Leg"),
    FossilPiece(index: 3, group: fossilSkeleton, label: "piece_Skeleton_Tail"),
    FossilPiece(index: 4, group: fossilSkeleton, label: "piece_Skeleton_Spine"),
    FossilPiece(index: 5, group: fossilSkeleton, label: "piece_Skeleton_Skull"),
    FossilPiece(index: 6, group: fossilSnake, label: "piece_Snake_Tail"),
    FossilPiece(index: 7, group: fossilSnake, label: "piece_Snake_Spine"),
    FossilPiece(index: 8, group: fossilSnake, label: "piece_Snake_Skull"),
    FossilPiece(index: 9, group: fossilBat, label: "piece_Bat"),
    FossilPiece(index: 10, group: fossilFrog, label: "piece_Frog")
  ]

  ## Group rewards (IslandFieldOffice.cs:405-458). Skeleton needs pieces
  ## 0..5, snake 6..8, bat 9 and frog 10.
  SkeletonReward* = WalnutReward(walnuts: 6, itemId: "69")
  SnakeReward* = WalnutReward(walnuts: 3, itemId: "835")
  BatReward* = WalnutReward(walnuts: 1, itemId: "TentKit")
  FrogReward* = WalnutReward(walnuts: 1, itemId: "926")

  ## Surveys offered by the Field Office desk (IslandFieldOffice.cs:632-671).
  PurpleFlowerSurvey* = SurveyQuestion(low: 18, high: 24, correct: 22)
  PurpleStarfishSurvey* = SurveyQuestion(low: 11, high: 18, correct: 18)

  ## ParrotUpgradePerch construction sites. Costs and flags are the literals
  ## in the perch constructors:
  ##   IslandNorth.cs:262-281  (Bridge 10, Trader 10, GoldenParrot -1)
  ##   IslandSouth.cs:286-296  (Resort 20, Turtle 10)
  ##   IslandWest.cs:160-181   (Obelisk 20, House_Mailbox 5, House 20,
  ##                            ParrotPlatforms 10)
  ##   IslandHut.cs:353-359    (Hut 1)
  ParrotPerches*: array[10, ParrotPerch] = [
    ParrotPerch(key: "Hut", mapFile: "Island_Hut.json", tileX: 7, tileY: 6,
                cost: 1, mailFlag: "Island_FirstParrot"),
    ParrotPerch(key: "Bridge", mapFile: "Island_N.json", tileX: 35, tileY: 52,
                cost: 10, mailFlag: "Island_UpgradeBridge"),
    ParrotPerch(key: "Trader", mapFile: "Island_N.json", tileX: 32, tileY: 72,
                cost: 10, mailFlag: "Island_UpgradeTrader"),
    ParrotPerch(key: "GoldenParrot", mapFile: "Island_N.json",
                tileX: 14, tileY: 14, cost: -1, mailFlag: ""),
    ParrotPerch(key: "Resort", mapFile: "Island_S.json", tileX: 17, tileY: 22,
                cost: 20, mailFlag: "Island_Resort"),
    ParrotPerch(key: "Turtle", mapFile: "Island_S.json", tileX: 5, tileY: 9,
                cost: 10, mailFlag: "Island_Turtle"),
    ParrotPerch(key: "Obelisk", mapFile: "Island_W.json", tileX: 72,
                tileY: 37, cost: 20, mailFlag: "Island_W_Obelisk"),
    ParrotPerch(key: "House_Mailbox", mapFile: "Island_W.json", tileX: 81,
                tileY: 40, cost: 5, mailFlag: "Island_UpgradeHouse_Mailbox"),
    ParrotPerch(key: "House", mapFile: "Island_W.json", tileX: 81, tileY: 40,
                cost: 20, mailFlag: "Island_UpgradeHouse"),
    ParrotPerch(key: "ParrotPlatforms", mapFile: "Island_W.json", tileX: 72,
                tileY: 10, cost: 10, mailFlag: "Island_UpgradeParrotPlatform"),
  ]

  ## IslandLocation.buriedNutPoints (IslandLocation.cs:66-73, set in each
  ## location's SetBuriedNutLocations):
  ##   IslandNorth.cs:95-101, IslandWest.cs:52-57, IslandSecret.cs:290-291,
  ##   IslandSouthEast.cs:168, IslandSouthEastCave.cs:223.
  BuriedNuts*: array[17, BuriedNut] = [
    BuriedNut(mapFile: "Island_N.json", vanillaName: "IslandNorth", x: 57, y: 79),
    BuriedNut(mapFile: "Island_N.json", vanillaName: "IslandNorth", x: 19, y: 39),
    BuriedNut(mapFile: "Island_N.json", vanillaName: "IslandNorth", x: 19, y: 13),
    BuriedNut(mapFile: "Island_N.json", vanillaName: "IslandNorth", x: 54, y: 21),
    BuriedNut(mapFile: "Island_N.json", vanillaName: "IslandNorth", x: 42, y: 77),
    BuriedNut(mapFile: "Island_N.json", vanillaName: "IslandNorth", x: 62, y: 54),
    BuriedNut(mapFile: "Island_N.json", vanillaName: "IslandNorth", x: 26, y: 81),
    BuriedNut(mapFile: "Island_W.json", vanillaName: "IslandWest", x: 21, y: 81),
    BuriedNut(mapFile: "Island_W.json", vanillaName: "IslandWest", x: 62, y: 76),
    BuriedNut(mapFile: "Island_W.json", vanillaName: "IslandWest", x: 39, y: 24),
    BuriedNut(mapFile: "Island_W.json", vanillaName: "IslandWest", x: 88, y: 14),
    BuriedNut(mapFile: "Island_W.json", vanillaName: "IslandWest", x: 43, y: 74),
    BuriedNut(mapFile: "Island_W.json", vanillaName: "IslandWest", x: 30, y: 75),
    BuriedNut(mapFile: "Island_Secret.json", vanillaName: "IslandSecret", x: 23, y: 47),
    BuriedNut(mapFile: "Island_Secret.json", vanillaName: "IslandSecret", x: 61, y: 21),
    BuriedNut(mapFile: "Island_SE.json", vanillaName: "IslandSouthEast", x: 25, y: 17),
    BuriedNut(mapFile: "IslandSouthEastCave.json",
              vanillaName: "IslandSouthEastCave", x: 36, y: 26)
  ]

proc isIslandMapFile*(mapFile: string): bool =
  ## Every Ginger Island map staged by assetdump starts with "Island"
  ## (Island_S/E/N/W/SE, IslandFarmHouse, IslandNorthCave1, ...).
  mapFile.startsWith("Island")

proc buriedNutAt*(mapFile: string, x, y: int): bool =
  for nut in BuriedNuts:
    if nut.mapFile == mapFile and nut.x == x and nut.y == y:
      return true
  false

proc buriedNutKey*(mapFile: string, x, y: int): string =
  ## Multiplayer.cs:750-755: location name + "_" + x + "_" + y is the
  ## foundBuriedNuts key. The location's vanilla name is used, not the port's
  ## map file spelling.
  for nut in BuriedNuts:
    if nut.mapFile == mapFile and nut.x == x and nut.y == y:
      return nut.vanillaName & "_" & $x & "_" & $y
  ""

proc perchAt*(mapFile: string, tileX, tileY: int): int =
  ## Index into ParrotPerches, or -1. Several perches share a tile (the west
  ## house perch sells the mailbox before the house), so the first still
  ## unmatched one is returned by the caller looping over candidates.
  for i, perch in ParrotPerches:
    if perch.mapFile == mapFile and perch.tileX == tileX and
       perch.tileY == tileY:
      return i
  -1

proc perchIndicesAt*(mapFile: string, tileX, tileY: int): seq[int] =
  for i, perch in ParrotPerches:
    if perch.mapFile == mapFile and perch.tileX == tileX and
       perch.tileY == tileY:
      result.add i

# ---------------------------------------------------------------------------
# Wave 9: parrot hint categories, the shrine/mermaid/crystal/darts puzzles and
# the Field Office's persisted flags.
# ---------------------------------------------------------------------------

type
  NutHintCategory* = enum
    ## One entry of IslandHut.ShowNutHint's list (IslandHut.cs:61-280).
    nhVolcanoLava, nhBuriedArch, nhArch, nhNorthBuried, nhNorthHidden,
    nhHutTree, nhTigerSlime, nhWestBuried, nhMusselStone, nhIslandFarming,
    nhWestHidden, nhIslandFishing, nhVolcanoTreasure, nhVolcanoBarrel,
    nhVolcanoMining, nhVolcanoMonsters, nhJournal, nhSouthEastBuried,
    nhStardropPool, nhCaldera, nhGourmand, nhIslandShrine, nhGoldenCoconut

  NutHint* = object
    ## `count` is what the vanilla string would interpolate (0 when the
    ## message has no number).
    category*: NutHintCategory
    count*: int

  GemBirdType* = enum
    ## IslandGemBird.GemBirdType order (IslandGemBird.cs:112-123).
    gemEmerald, gemAquamarine, gemRuby, gemAmethyst, gemTopaz

const
  ## IslandHut.ShowNutHint key groups. Each list is copied verbatim from the
  ## MissingTheseNuts calls; comments point at the grouping that matters.
  HintVolcanoLavaKeys* = ["Bush_IslandNorth_13_33", "Bush_IslandNorth_5_30"]
  HintBuriedArchKeys* = ["Buried_IslandNorth_19_39"]
  HintArchPlantKeys* = ["IslandLeftPlantRestored", "IslandRightPlantRestored",
                        "IslandBatRestored", "IslandFrogRestored"]
  HintNorthBuriedKeys* = ["Buried_IslandNorth_19_13",
                          "Buried_IslandNorth_57_79",
                          "Buried_IslandNorth_54_21",
                          "Buried_IslandNorth_42_77",
                          "Buried_IslandNorth_62_54",
                          "Buried_IslandNorth_26_81"]
  HintNorthHiddenKeys* = ["Bush_IslandNorth_4_42",
                          "Bush_IslandNorth_45_38",
                          "Bush_IslandNorth_47_40",
                          "Bush_IslandNorth_20_26",
                          "Bush_IslandNorth_9_84",
                          "Bush_IslandNorth_56_27",
                          "Bush_IslandSouth_31_5"]
  HintWestBuriedKeys* = ["Buried_IslandWest_21_81",
                         "Buried_IslandWest_62_76",
                         "Buried_IslandWest_39_24",
                         "Buried_IslandWest_88_14",
                         "Buried_IslandWest_43_74",
                         "Buried_IslandWest_30_75"]
  HintWestHiddenKeys* = ["Bush_IslandWest_104_3", "Bush_IslandWest_31_24",
                         "Bush_IslandWest_38_56", "Bush_IslandWest_75_29",
                         "Bush_IslandWest_64_30", "Bush_IslandWest_54_18",
                         "Bush_IslandWest_25_30", "Bush_IslandWest_15_3"]
  HintCalderaKeys* = ["Bush_Caldera_28_36", "Bush_Caldera_9_34"]
  HintGourmandKeys* = ["IslandGourmand1", "IslandGourmand2",
                       "IslandGourmand3"]
  HintJournalBuriedKeys* = ["Island_N_BuriedTreasureNut",
                            "Island_W_BuriedTreasureNut",
                            "Island_W_BuriedTreasureNut2", "TreeNutShot"]
  HintSouthEastBuriedKeys* = ["Buried_IslandSouthEastCave_36_26",
                              "Buried_IslandSouthEast_25_17"]

  ## Limited-drop pools (FarmerTeam.RequestLimitedNutDrops call sites).
  DartsDropKey* = "Darts"
  DartsNutLimit* = 3
  IslandFishingNutLimit* = 5       ## IslandLocation.cs:379
  MusselStoneNutLimit* = 5        ## IslandHut.cs:132
  IslandFarmingNutLimit* = 5      ## IslandHut.cs:134
  VolcanoBarrelNutLimit* = 5      ## IslandHut.cs:166
  VolcanoMiningNutLimit* = 5      ## IslandHut.cs:172
  VolcanoMonsterNutLimit* = 5     ## IslandHut.cs:178
  TigerSlimeNutLimit* = 1         ## IslandHut.cs:121

  ## Gem birds (IslandGemBird.cs:112-138). The shrine pedestal at
  ## IslandShrine.cs:48-60 wants the gem of the bird assigned to its location.
  GemBirdLocations* = ["IslandNorth", "IslandSouth", "IslandEast",
                       "IslandWest"]
  GemBirdItemIndex*: array[GemBirdType, string] = ["60", "62", "64", "66", "68"]

  ## Shrine pedestals (IslandShrine.cs:55-58): tile -> bird location.
  ShrinePedestals*: array[4, tuple[x, y: int, location: string]] = [
    (x: 21, y: 27, location: "IslandWest"),
    (x: 27, y: 27, location: "IslandEast"),
    (x: 24, y: 28, location: "IslandSouth"),
    (x: 24, y: 25, location: "IslandNorth")
  ]

  ## Mermaid flute song (IslandSouthEast.cs:319-381): each note is compared
  ## with the previous pitch and must match these deltas in order.
  MermaidSongDeltas* = [900, -200, -400, 200]
  MermaidWalnutReward* = 5        ## five (O)73 debris, IslandSouthEast.cs:87-95

  ## Simon crystal cave (IslandWestCave1.cs:276-420).
  CrystalCount* = 5
  CrystalMaxDifficulty* = 7
  CrystalEasyMaxDifficulty* = 6   ## after 8 failures
  CrystalFailuresToEase* = 8
  CrystalWalnutReward* = 3        ## three (O)73 debris

  ## IslandFieldOffice GameLocation name and persisted fields
  ## (IslandFieldOffice.cs:42-88).
  FieldOfficeLocationName* = "IslandFieldOffice"
