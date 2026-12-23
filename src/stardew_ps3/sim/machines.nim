## Processing machines (host-only core).
##
## Vanilla keeps a machine's whole runtime state on three `Object` fields:
## `heldObject`, `readyForHarvest` and `minutesUntilReady`
## (Object.cs:391-415, property at :770-780). The only writer of the timer is
## `Object.minutesElapsed` (Object.cs:4936-5010), driven by
## `GameLocation.passTimeForObjects` from the ten-minute clock tick
## (GameLocation.cs:13661-13676) and by the overnight pass
## (Game1.cs:7901-7909). Loading goes through
## `performObjectDropInAction` -> `PlaceInMachine` -> `OutputMachine`
## (Object.cs:2003-2115, :2422-2497, :2544-2616); collecting is
## `CheckForActionOnMachine` (Object.cs:4593-4667).
##
## Rules are DATA: parseMachineRuleSet turns the assetdump Data/Machines JSON
## (39 rows keyed by qualified big-craftable id) into typed rules. The sim
## never opens files; content/machines.nim owns the I/O and calls the parser.
## There is no embedded rule table, so an install that lacks the dump has no
## machine recipes - the same contract as shops without shops.json.
##
## Machines are identified by their Data/BigCraftables id string ("13",
## "Dehydrator", ...), never by a closed enum: Data/Machines is the registry and
## every row in the dump is reachable. MachineKind is a string alias so save,
## UI and tests can keep naming machines with the same constants
## (machineFurnace, ...).
##
## Row-level behaviour flags (ShowNextIndexWhileWorking/ShowNextIndexWhenReady/
## AllowLoadWhenFull/OnlyCompleteOvernight) are parsed into MachineFlags with
## false defaults when absent.

import std/[json, options, strutils, tables]
import ./calendar
import ./items
import ./rng

const
  FurnaceBigCraftableId* = "13"
  KegBigCraftableId* = "12"
  PreservesJarBigCraftableId* = "15"
  CheesePressBigCraftableId* = "16"
  LoomBigCraftableId* = "17"
  OilMakerBigCraftableId* = "19"
  RecyclingMachineBigCraftableId* = "20"
  CrystalariumBigCraftableId* = "21"
  MayonnaiseMachineBigCraftableId* = "24"
  SeedMakerBigCraftableId* = "25"
  BoneMillBigCraftableId* = "90"
  CharcoalKilnBigCraftableId* = "114"
  SlimeEggPressBigCraftableId* = "158"
  DehydratorBigCraftableId* = "Dehydrator"
  ## Wave 8: the special machines whose output is produced by a C# method
  ## (Object.cs:2141-2402) or by the DayUpdate pass instead of a plain rule.
  LightningRodBigCraftableId* = "9"
  BeeHouseBigCraftableId* = "10"
  IncubatorBigCraftableId* = "101"
  StatueOfEndlessFortuneBigCraftableId* = "127"
  StatueOfPerfectionBigCraftableId* = "160"
  CaskBigCraftableId* = "163"
  GeodeCrusherBigCraftableId* = "182"
  WoodChipperBigCraftableId* = "211"
  SolarPanelBigCraftableId* = "231"
  CoffeeMakerBigCraftableId* = "246"
  OstrichIncubatorBigCraftableId* = "254"
  DeconstructorBigCraftableId* = "265"
  StatueOfTruePerfectionBigCraftableId* = "280"
  AnvilBigCraftableId* = "Anvil"
  MushroomLogBigCraftableId* = "MushroomLog"

  ## Named handles used by the save/UI/tests. They are plain strings, so the
  ## registry below is open: any id in Data/Machines resolves the same way.
  machineFurnace* = FurnaceBigCraftableId
  machineKeg* = KegBigCraftableId
  machinePreservesJar* = PreservesJarBigCraftableId
  machineCheesePress* = CheesePressBigCraftableId
  machineLoom* = LoomBigCraftableId
  machineOilMaker* = OilMakerBigCraftableId
  machineRecycling* = RecyclingMachineBigCraftableId
  machineCrystalarium* = CrystalariumBigCraftableId
  machineMayonnaise* = MayonnaiseMachineBigCraftableId
  machineSeedMaker* = SeedMakerBigCraftableId
  machineBoneMill* = BoneMillBigCraftableId
  machineCharcoalKiln* = CharcoalKilnBigCraftableId
  machineSlimePress* = SlimeEggPressBigCraftableId
  machineDehydrator* = DehydratorBigCraftableId
  machineSolarPanel* = SolarPanelBigCraftableId
  machineStatueOfEndlessFortune* = StatueOfEndlessFortuneBigCraftableId
  machineStatueOfPerfection* = StatueOfPerfectionBigCraftableId
  machineDeconstructor* = DeconstructorBigCraftableId
  machineAnvil* = AnvilBigCraftableId
  machineGeodeCrusher* = GeodeCrusherBigCraftableId
  machineIncubator* = IncubatorBigCraftableId
  machineOstrichIncubator* = OstrichIncubatorBigCraftableId
  machineMushroomLog* = MushroomLogBigCraftableId
  machineCask* = CaskBigCraftableId
  machineWoodChipper* = WoodChipperBigCraftableId
  machineBeeHouse* = BeeHouseBigCraftableId
  machineLightningRod* = LightningRodBigCraftableId
  machineCoffeeMaker* = CoffeeMakerBigCraftableId
  machineStatueOfTruePerfection* = StatueOfTruePerfectionBigCraftableId

  ## BigCraftables category constant (Object.cs:860-879).
  MachineCategory* = -9

type
  ## Machine identity: the unqualified Data/BigCraftables id. Kept as a string
  ## alias (not an enum) so Data/Machines is the only registry.
  MachineKind* = string

  MachineTrigger* = object
    ## MachineOutputTriggerRule fields the assetdump carries. Absent optional
    ## fields stay empty/zero instead of being invented.
    id*: string
    trigger*: string        ## MachineOutputTrigger enum name
    requiredItemId*: string ## empty when the rule matches by tag instead
    requiredCount*: int
    requiredTags*: seq[string]
    condition*: string      ## GameStateQuery string, empty when absent

  MachineAdditionalItem* = object
    ## MachineItemAdditionalConsumedItems: an extra stack the player must hold
    ## (and that is consumed) besides the dropped item.
    itemId*: string
    requiredCount*: int
    invalidCountMessage*: string
      ## MachineItemAdditionalConsumedItems.InvalidCountMessage, shown by
      ## PlaceInMachine when this requirement is missing (Object.cs:2441-2448).

  MachineQuantityModifier* = object
    ## QuantityModifier as used by MachineItemOutput quality/price lists
    ## (Utility.cs:4335-4395). `modification` is the enum name from the data.
    modification*: string
    amount*: float
    randomAmount*: seq[float]
    condition*: string

  MachineStatIncrement* = object
    ## StatIncrement entries from MachineData.StatsToIncrementWhenLoaded /
    ## ...WhenHarvested (MachineDataUtility.cs:295-312).
    statName*: string
    requiredItemId*: string
    requiredTags*: seq[string]

  MachineSound* = object
    ## MachineSoundData: sound cue + delay in milliseconds.
    id*: string
    delay*: int

  MachineEffect* = object
    ## MachineEffects: the animation/sound/shake bundle played on load or
    ## while working (MachineDataUtility.cs:318-362, Object.cs:2660-2700).
    id*: string
    condition*: string
    shakeDuration*: int
    interval*: int
    frames*: seq[int]
    sounds*: seq[MachineSound]

  MachineOutput* = object
    ## MachineItemOutput fields the assetdump carries.
    id*: string
    itemId*: string         ## may be DROP_IN, a token query or FLAVORED_ITEM
    minStack*: int          ## -1 when absent
    maxStack*: int          ## -1 when absent
    outputMethod*: string
    preserveType*: string
    preserveId*: string
    objectInternalName*: string
    copyColor*: bool
    copyQuality*: bool
    copyPrice*: bool
    condition*: string
    ## ISpawnItemData.StackModifiers / StackModifierMode, applied to the stack
    ## after the min/max roll (ItemQueryResolver.cs:926-948).
    stackModifiers*: seq[MachineQuantityModifier]
    stackModifierMode*: string
    qualityModifiers*: seq[MachineQuantityModifier]
    qualityModifierMode*: string
    priceModifiers*: seq[MachineQuantityModifier]
    priceModifierMode*: string
    incrementMachineParentSheetIndex*: int

  MachineRule* = object
    ## One Data/Machines output rule, unmodified.
    id*: string
    minutesUntilReady*: int
    daysUntilReady*: int    ## -1 when absent
    useFirstValidOutput*: bool
    triggers*: seq[MachineTrigger]
    outputs*: seq[MachineOutput]
    invalidCountMessage*: string
      ## MachineOutputRule.InvalidCountMessage, shown when the trigger's
      ## RequiredCount is not met (Object.cs:2452-2469).

  MachineFlags* = object
    ## Per-machine behaviour flags from the Data/Machines row, outside
    ## outputRules. Missing keys parse as false (MachineData defaults in
    ## StardewValley.GameData.Machines/MachineData.cs).
    showNextIndexWhileWorking*: bool  ## MachineData.ShowNextIndexWhileWorking
    showNextIndexWhenReady*: bool     ## MachineData.ShowNextIndexWhenReady
    allowLoadWhenFull*: bool          ## MachineData.AllowLoadWhenFull
    onlyCompleteOvernight*: bool      ## MachineData.OnlyCompleteOvernight
    wobbleWhileWorking*: bool        ## MachineData.WobbleWhileWorking
    isIncubator*: bool               ## MachineData.IsIncubator
    allowFairyDust*: bool            ## MachineData.AllowFairyDust
    workingEffectChance*: float      ## MachineData.WorkingEffectChance
    additionalConsumedItems*: seq[MachineAdditionalItem]
    workingEffects*: seq[MachineEffect]
    loadEffects*: seq[MachineEffect]
    statsToIncrementWhenLoaded*: seq[MachineStatIncrement]
    statsToIncrementWhenHarvested*: seq[MachineStatIncrement]
    clearContentsOvernightCondition*: string
    ## MachineData.InvalidCountMessage / InvalidItemMessage(+Condition), the
    ## last-resort messages PlaceInMachine shows (Object.cs:2452-2469). The
    ## port keeps the raw data text; the UI resolves it.
    invalidCountMessage*: string
    invalidItemMessage*: string
    invalidItemMessageCondition*: string

  MachineRuleSet* = object
    ## Rules per machine id, loaded from Data/Machines. Empty when the dump is
    ## missing. Keyed by unqualified id (machineKey).
    rules*: Table[string, seq[MachineRule]]
    ## Behaviour flags per machine id, from the same row.
    flags*: Table[string, MachineFlags]

  MachineTree* = object
    ## The slice of a Tree the Mushroom Log output reads (Object.cs:2273-2315).
    treeType*: string
    growthStage*: int
    hasMoss*: bool

  MachineContext* = object
    ## Everything output resolution needs beyond the rule itself. The RNG is
    ## the shared Game1.random stream (random output choice and stack ranges);
    ## timeOfDay feeds the Seed Maker's CreateDaySaveRandom; harvestToSeed maps
    ## a crop's harvest item id to its seed id (Data/Crops).
    rng*: CompatRandom
    timeOfDay*: int
    harvestToSeed*: Table[string, string]
    ## World facts read by the special OutputMethods below. Every field has a
    ## neutral default, so a caller that does not model the feature gets the
    ## vanilla "not applicable" branch instead of a wrong positive.
    isOutdoors*: bool              ## Solar Panel (Object.cs:2153)
    isRaining*: bool               ## Solar Panel (Object.cs:2153)
    nearbyFlowerItemId*: string    ## NEARBY_FLOWER_ID (MachineDataUtility.cs:411-414)
    nearbyTrees*: seq[MachineTree]  ## Mushroom Log (Object.cs:2273-2290)
    geodeLoot*: Table[string, string] ## Geode Crusher (Object.cs:2242-2260)
    craftingRecipes*: Table[string, string]
      ## Recipe name -> space-delimited ingredient list, e.g.
      ## "388 25 390 3" (OutputDeconstructor, Object.cs:2190-2222).
    birthdayFavoriteItem*: string  ## Statue of Endless Fortune (Object.cs:2165)
    eggAnimalHouse*: Table[string, string]
      ## Egg item id -> animal house name (OutputIncubator, Object.cs:2265-2290).
    validOccupantTypes*: seq[string]
      ## Parent building's ValidOccupantTypes (Object.cs:2263-2275).
    eggIncubationTime*: Table[string, int]
      ## Egg item id -> FarmAnimalData.IncubationTime (Object.cs:2280-2284).
    trinketCanBeReforged*: Table[string, bool]
      ## Trinket id -> TrinketData.CanBeReforged (Object.cs:2240-2248).
    isCaskLocation*: bool          ## Cask.IsValidCaskLocation (Cask.cs:58-70)
    caskAgingMultiplier*: int      ## MachineItemOutput CustomData, ×100 (Cask.cs:88-96)
    objectNames*: Table[string, string]
      ## Unqualified item id -> display name, for token-formatted outputs that
      ## are not the dropped item (NEARBY_FLOWER_ID honey, deconstructor).
    objectPrices*: Table[string, int]
      ## Unqualified item id -> Data/Objects Price (OutputDeconstructor,
      ## Object.cs:2207-2220).
    inventory*: Inventory
      ## Player inventory, for MachineData.AdditionalConsumedItems
      ## (MachineDataUtility.cs:44-60).
  
  MachineUseStatus* = enum
    ## Typed outcome of the two player actions on a machine. The UX layer maps
    ## one status to one message; it never has to re-derive machine rules.
    machineUseSuccess
    machineUseBusy             ## load: a held object blocks the drop
    machineUseWrongItem        ## load: no rule accepts this item
    machineUseNotEnoughItems   ## load: rule matched, RequiredCount > stack
    machineUseNotReady         ## collect: still processing
    machineUseEmpty            ## collect: nothing held
    machineUseInventoryFull    ## collect: the output does not fit

  MachineLoadResult* = object
    ## performObjectDropInAction result (:2003-2075). `rule` is the matched
    ## output rule on success and on notEnoughItems; `requiredCount` is the
    ## trigger's RequiredCount so the UX can name the missing amount without
    ## scanning Data/Machines again.
    status*: MachineUseStatus
    rule*: Option[MachineRule]
    requiredCount*: int
    stats*: seq[string]    ## MachineData.StatsToIncrementWhenLoaded names
    invalidMessage*: string
      ## The data-driven refusal text for this attempt: the failed additional
      ## item's InvalidCountMessage, the rule's, or MachineData's
      ## InvalidCountMessage / InvalidItemMessage (Object.cs:2441-2469). Empty
      ## when vanilla shows no message.
    sounds*: seq[MachineSound]
      ## Delayed sounds of the load effect that played, for the host to queue.
    effectId*: string      ## Id of the load effect that played, "" if none.

  MachineCollectResult* = object
    ## CheckForActionOnMachine ready branch result (:4596-4640).
    status*: MachineUseStatus
    item*: Option[ItemStack]
    stats*: seq[string]    ## MachineData.StatsToIncrementWhenHarvested names

  MachineState* = object
    ## One placed machine at a tile of the current location.
    tileX*, tileY*: int
    kind*: MachineKind
    ## Data/BigCraftables payload, kept so an untouched save round-trips its
    ## own values instead of being re-derived.
    name*: string          ## <name>, e.g. "Furnace"
    spriteIndex*: int      ## <parentSheetIndex>, Data SpriteIndex
    price*: int
    ## Object.cs:391-415.
    minutesUntilReady*: int
    readyForHarvest*: bool
    showNextIndex*: bool
    ## MachineData flags cached at load so minutesElapsed can flip the sprite
    ## without the ruleset (Object.cs:4956, :2607-2610).
    showNextIndexWhenReady*: bool
    showNextIndexWhileWorking*: bool
    flipped*: bool
    heldObject*: Option[ItemStack]
    ## Whole-day rules (MachineOutputRule.DaysUntilReady, Object.cs:2576-2578).
    ## Converted by the overnight pass, never by the ten-minute tick.
    daysUntilReady*: int
    ## MachineData.OnlyCompleteOvernight: the timer may reach zero but the
    ## harvest flag only flips on the overnight pass (:4947-4952).
    onlyCompleteOvernight*: bool
    ## Object.cs:406-412, written by OutputMachine (:2586-2595).
    lastOutputRuleId*: string
    lastInputItem*: Option[ItemStack]
    ## Wave 8 runtime animation/aging state. These mirror Object's transient
    ## fields (shakeTimer, _machineAnimation*) and Cask's aging fields; none of
    ## them is a new save field, the save keeps its own <shakeTimer> etc.
    shakeTimer*: int
    animationFrame*: int
    animationInterval*: int
    animationFrames*: int
    ## Cask.cs:14-18: days left until the held item's next quality step and the
    ## per-day aging rate (1 = normal). 0 means "not aging".
    caskDaysToMature*: int
    caskAgingRate*: int

# --- Machine metadata --------------------------------------------------------

proc machineBigCraftableId*(kind: MachineKind): string =
  ## Accepts the local id ("13") or a qualified one ("(BC)13").
  if kind.startsWith("(BC)"): kind[4 .. ^1] else: kind

proc qualifiedMachineId*(kind: MachineKind): string =
  "(BC)" & kind.machineBigCraftableId

const KnownMachineIds* = [
  FurnaceBigCraftableId, KegBigCraftableId, PreservesJarBigCraftableId,
  CheesePressBigCraftableId, LoomBigCraftableId, OilMakerBigCraftableId,
  RecyclingMachineBigCraftableId, CrystalariumBigCraftableId,
  MayonnaiseMachineBigCraftableId, SeedMakerBigCraftableId,
  BoneMillBigCraftableId, CharcoalKilnBigCraftableId,
  SlimeEggPressBigCraftableId, DehydratorBigCraftableId,
  # Wave 8 special machines.
  LightningRodBigCraftableId, BeeHouseBigCraftableId, IncubatorBigCraftableId,
  StatueOfEndlessFortuneBigCraftableId, StatueOfPerfectionBigCraftableId,
  CaskBigCraftableId, GeodeCrusherBigCraftableId, WoodChipperBigCraftableId,
  SolarPanelBigCraftableId, CoffeeMakerBigCraftableId,
  OstrichIncubatorBigCraftableId, DeconstructorBigCraftableId,
  StatueOfTruePerfectionBigCraftableId, AnvilBigCraftableId,
  MushroomLogBigCraftableId]

proc machineName*(kind: MachineKind): string =
  ## Data/BigCraftables Name for the machines the port ships.
  case kind.machineBigCraftableId
  of FurnaceBigCraftableId: "Furnace"
  of KegBigCraftableId: "Keg"
  of PreservesJarBigCraftableId: "Preserves Jar"
  of CheesePressBigCraftableId: "Cheese Press"
  of LoomBigCraftableId: "Loom"
  of OilMakerBigCraftableId: "Oil Maker"
  of RecyclingMachineBigCraftableId: "Recycling Machine"
  of CrystalariumBigCraftableId: "Crystalarium"
  of MayonnaiseMachineBigCraftableId: "Mayonnaise Machine"
  of SeedMakerBigCraftableId: "Seed Maker"
  of BoneMillBigCraftableId: "Bone Mill"
  of CharcoalKilnBigCraftableId: "Charcoal Kiln"
  of SlimeEggPressBigCraftableId: "Slime Egg-Press"
  of DehydratorBigCraftableId: "Dehydrator"
  of LightningRodBigCraftableId: "Lightning Rod"
  of BeeHouseBigCraftableId: "Bee House"
  of IncubatorBigCraftableId: "Incubator"
  of StatueOfEndlessFortuneBigCraftableId: "Statue Of Endless Fortune"
  of StatueOfPerfectionBigCraftableId: "Statue Of Perfection"
  of CaskBigCraftableId: "Cask"
  of GeodeCrusherBigCraftableId: "Geode Crusher"
  of WoodChipperBigCraftableId: "Wood Chipper"
  of SolarPanelBigCraftableId: "Solar Panel"
  of CoffeeMakerBigCraftableId: "Coffee Maker"
  of OstrichIncubatorBigCraftableId: "Ostrich Incubator"
  of DeconstructorBigCraftableId: "Deconstructor"
  of StatueOfTruePerfectionBigCraftableId: "Statue Of True Perfection"
  of AnvilBigCraftableId: "Anvil"
  of MushroomLogBigCraftableId: "Mushroom Log"
  else: kind.machineBigCraftableId

proc machineSpriteIndex*(kind: MachineKind): int =
  ## Data/BigCraftables SpriteIndex. Most rows use the numeric id; the
  ## string-id rows use their dumped sheet cell.
  let id = kind.machineBigCraftableId
  case id
  of AnvilBigCraftableId: 293
  of MushroomLogBigCraftableId: 283
  of DehydratorBigCraftableId: 286
  else:
    if id.len > 0 and id.allCharsInSet({'0'..'9'}): parseInt(id)
    else: 0

proc machinePrice*(kind: MachineKind): int =
  ## Data/BigCraftables Price.
  case kind.machineBigCraftableId
  of BoneMillBigCraftableId, CharcoalKilnBigCraftableId,
     SlimeEggPressBigCraftableId, IncubatorBigCraftableId,
     StatueOfEndlessFortuneBigCraftableId, CaskBigCraftableId,
     GeodeCrusherBigCraftableId, SolarPanelBigCraftableId,
     CoffeeMakerBigCraftableId, OstrichIncubatorBigCraftableId,
     DeconstructorBigCraftableId, StatueOfPerfectionBigCraftableId,
     StatueOfTruePerfectionBigCraftableId, LightningRodBigCraftableId,
     BeeHouseBigCraftableId: 0
  of WoodChipperBigCraftableId: 500
  else: 50

proc machineKindForBigCraftable*(itemId: string): Option[MachineKind] =
  ## Accepts the local id ("13") or a qualified one ("(BC)13"). Only ids the
  ## port knows are machines; chests, casks and other big craftables stay
  ## untouched in the save DOM.
  let id =
    if itemId.startsWith("(BC)"): itemId[4 .. ^1]
    else: itemId.strip
  if id in KnownMachineIds: some(id) else: none(MachineKind)

proc initMachine*(kind: MachineKind, tileX, tileY: int): MachineState =
  ## A freshly placed big craftable: Data/BigCraftables payload, no held
  ## object, timer at the NetIntDelta default 0 (Object.cs:414-415).
  MachineState(
    tileX: tileX,
    tileY: tileY,
    kind: kind.machineBigCraftableId,
    name: kind.machineName,
    spriteIndex: kind.machineSpriteIndex,
    price: kind.machinePrice,
    minutesUntilReady: 0,
    readyForHarvest: false,
    showNextIndex: false,
    flipped: false,
    daysUntilReady: 0,
    onlyCompleteOvernight: false
  )

# --- Loader ------------------------------------------------------------------

proc jsonString(node: JsonNode, key: string): string =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return ""
  let value = node[key]
  if value.kind == JString: value.getStr else: ""

proc jsonInt(node: JsonNode, key: string, missing: int): int =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return missing
  let value = node[key]
  if value.kind == JInt: value.getInt else: missing

proc jsonBool(node: JsonNode, key: string): bool =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return false
  let value = node[key]
  if value.kind == JBool: value.getBool else: false

proc jsonStringArray(node: JsonNode, key: string): seq[string] =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return @[]
  let value = node[key]
  if value.kind != JArray:
    return @[]
  for entry in value:
    if entry.kind == JString:
      result.add entry.getStr

proc jsonFloat(node: JsonNode, key: string, missing: float): float =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return missing
  let value = node[key]
  case value.kind
  of JFloat: value.getFloat
  of JInt: float(value.getInt)
  else: missing

proc jsonFloatArray(node: JsonNode, key: string): seq[float] =
  if node.isNil or node.kind != JObject or not node.hasKey(key):
    return @[]
  let value = node[key]
  if value.kind != JArray:
    return @[]
  for entry in value:
    case entry.kind
    of JFloat: result.add entry.getFloat
    of JInt: result.add float(entry.getInt)
    else: discard

proc parseQuantityModifier(node: JsonNode): MachineQuantityModifier =
  ## QuantityModifier fields (modification/mode names are enum names in the
  ## data, so they stay strings here and are resolved by applyQuantityModifier).
  MachineQuantityModifier(
    modification: jsonString(node, "modification"),
    amount: jsonFloat(node, "amount", 0.0),
    randomAmount: jsonFloatArray(node, "randomAmount"),
    condition: jsonString(node, "condition")
  )

proc parseQuantityModifiers(node: JsonNode,
                            key: string): seq[MachineQuantityModifier] =
  if node.isNil or node.kind != JObject or not node.hasKey(key) or
     node[key].kind != JArray:
    return @[]
  for entry in node[key]:
    if entry.kind == JObject:
      result.add parseQuantityModifier(entry)

proc parseAdditionalItem(node: JsonNode): MachineAdditionalItem =
  MachineAdditionalItem(itemId: jsonString(node, "itemId"),
                        requiredCount: jsonInt(node, "requiredCount", 1),
                        invalidCountMessage: jsonString(node, "invalidCountMessage"))

proc parseStatIncrement(node: JsonNode): MachineStatIncrement =
  MachineStatIncrement(statName: jsonString(node, "statName"),
                       requiredItemId: jsonString(node, "requiredItemId"),
                       requiredTags: jsonStringArray(node, "requiredTags"))

proc parseMachineSound(node: JsonNode): MachineSound =
  MachineSound(id: jsonString(node, "id"), delay: jsonInt(node, "delay", 0))

proc parseMachineEffect(node: JsonNode): MachineEffect =
  result.id = jsonString(node, "id")
  result.condition = jsonString(node, "condition")
  result.shakeDuration = jsonInt(node, "shakeDuration", -1)
  result.interval = jsonInt(node, "interval", 0)
  if node.kind == JObject and node.hasKey("frames") and
     node["frames"].kind == JArray:
    for entry in node["frames"]:
      if entry.kind == JInt:
        result.frames.add entry.getInt
  if node.kind == JObject and node.hasKey("sounds") and
     node["sounds"].kind == JArray:
    for entry in node["sounds"]:
      if entry.kind == JObject:
        result.sounds.add parseMachineSound(entry)

proc parseMachineEffects(node: JsonNode, key: string): seq[MachineEffect] =
  if node.isNil or node.kind != JObject or not node.hasKey(key) or
     node[key].kind != JArray:
    return @[]
  for entry in node[key]:
    if entry.kind == JObject:
      result.add parseMachineEffect(entry)

proc parseAdditionalItems(node: JsonNode): seq[MachineAdditionalItem] =
  if node.isNil or node.kind != JObject or not node.hasKey("additionalConsumedItems") or
     node["additionalConsumedItems"].kind != JArray:
    return @[]
  for entry in node["additionalConsumedItems"]:
    if entry.kind == JObject:
      result.add parseAdditionalItem(entry)

proc parseStatIncrements(node: JsonNode,
                         key: string): seq[MachineStatIncrement] =
  if node.isNil or node.kind != JObject or not node.hasKey(key) or
     node[key].kind != JArray:
    return @[]
  for entry in node[key]:
    if entry.kind == JObject:
      result.add parseStatIncrement(entry)

proc parseTrigger(node: JsonNode): MachineTrigger =
  MachineTrigger(
    id: jsonString(node, "id"),
    trigger: jsonString(node, "trigger"),
    requiredItemId: jsonString(node, "requiredItemId"),
    requiredCount: jsonInt(node, "requiredCount", 1),
    requiredTags: jsonStringArray(node, "requiredTags"),
    condition: jsonString(node, "condition")
  )

proc parseOutput(node: JsonNode): MachineOutput =
  MachineOutput(
    id: jsonString(node, "id"),
    itemId: jsonString(node, "itemId"),
    minStack: jsonInt(node, "minStack", -1),
    maxStack: jsonInt(node, "maxStack", -1),
    outputMethod: jsonString(node, "outputMethod"),
    preserveType: jsonString(node, "preserveType"),
    preserveId: jsonString(node, "preserveId"),
    objectInternalName: jsonString(node, "objectInternalName"),
    copyColor: jsonBool(node, "copyColor"),
    copyQuality: jsonBool(node, "copyQuality"),
    copyPrice: jsonBool(node, "copyPrice"),
    condition: jsonString(node, "condition"),
    stackModifiers: parseQuantityModifiers(node, "stackModifiers"),
    stackModifierMode: jsonString(node, "stackModifierMode"),
    qualityModifiers: parseQuantityModifiers(node, "qualityModifiers"),
    qualityModifierMode: jsonString(node, "qualityModifierMode"),
    priceModifiers: parseQuantityModifiers(node, "priceModifiers"),
    priceModifierMode: jsonString(node, "priceModifierMode"),
    incrementMachineParentSheetIndex:
      jsonInt(node, "incrementMachineParentSheetIndex", 0)
  )

proc parseRule(node: JsonNode): MachineRule =
  result.id = jsonString(node, "id")
  result.minutesUntilReady = jsonInt(node, "minutesUntilReady", -1)
  result.daysUntilReady = jsonInt(node, "daysUntilReady", -1)
  result.useFirstValidOutput = jsonBool(node, "useFirstValidOutput")
  result.invalidCountMessage = jsonString(node, "invalidCountMessage")
  if node.kind == JObject and node.hasKey("triggers") and
     node["triggers"].kind == JArray:
    for entry in node["triggers"]:
      if entry.kind == JObject:
        result.triggers.add parseTrigger(entry)
  if node.kind == JObject and node.hasKey("outputs") and
     node["outputs"].kind == JArray:
    for entry in node["outputs"]:
      if entry.kind == JObject:
        result.outputs.add parseOutput(entry)

proc parseMachineRuleSet*(root: JsonNode,
                          kinds: openArray[string]): MachineRuleSet =
  ## Parse the selected Data/Machines rows. An empty `kinds` means every row.
  ## Missing rows leave the machine's list empty instead of failing.
  result = MachineRuleSet(rules: initTable[string, seq[MachineRule]](),
                          flags: initTable[string, MachineFlags]())
  if root.isNil or root.kind != JObject:
    raise newException(ValueError, "Data/Machines must be an object")
  for key, row in root:
    if not key.startsWith("(BC)"):
      continue
    let kind = key[4 .. ^1]
    if kinds.len > 0 and kind notin kinds:
      continue
    if row.kind != JObject:
      continue
    result.flags[kind] = MachineFlags(
      showNextIndexWhileWorking: jsonBool(row, "showNextIndexWhileWorking"),
      showNextIndexWhenReady: jsonBool(row, "showNextIndexWhenReady"),
      allowLoadWhenFull: jsonBool(row, "allowLoadWhenFull"),
      onlyCompleteOvernight: jsonBool(row, "onlyCompleteOvernight"),
      wobbleWhileWorking: jsonBool(row, "wobbleWhileWorking"),
      isIncubator: jsonBool(row, "isIncubator"),
      allowFairyDust: jsonBool(row, "allowFairyDust"),
      workingEffectChance: jsonFloat(row, "workingEffectChance", 0.0),
      additionalConsumedItems: parseAdditionalItems(row),
      workingEffects: parseMachineEffects(row, "workingEffects"),
      loadEffects: parseMachineEffects(row, "loadEffects"),
      statsToIncrementWhenLoaded:
        parseStatIncrements(row, "statsToIncrementWhenLoaded"),
      statsToIncrementWhenHarvested:
        parseStatIncrements(row, "statsToIncrementWhenHarvested"),
      clearContentsOvernightCondition:
        jsonString(row, "clearContentsOvernightCondition"),
      invalidCountMessage: jsonString(row, "invalidCountMessage"),
      invalidItemMessage: jsonString(row, "invalidItemMessage"),
      invalidItemMessageCondition: jsonString(row, "invalidItemMessageCondition")
    )
    result.rules[kind] = @[]
    if not row.hasKey("outputRules") or row["outputRules"].kind != JArray:
      continue
    for entry in row["outputRules"]:
      if entry.kind == JObject:
        result.rules[kind].add parseRule(entry)

proc parseMachineRuleSet*(root: JsonNode): MachineRuleSet =
  ## Every machine row in the dump.
  parseMachineRuleSet(root, [])

proc machineFlags*(rules: MachineRuleSet, kind: MachineKind): MachineFlags =
  ## Read-only view of the per-machine flags. Missing rows return the false
  ## defaults, never a guessed value.
  rules.flags.getOrDefault(kind.machineBigCraftableId)

proc machineRules*(rules: MachineRuleSet,
                   kind: MachineKind): seq[MachineRule] =
  ## Read-only view of the loaded rules for one machine.
  rules.rules.getOrDefault(kind.machineBigCraftableId)

# --- Deprecated embedded fallback -------------------------------------------
# The loader above is the source of truth. This compact table exists only so
# callers of findMachineRule(kind, input) (the pre-loader API) keep working
# until they thread the loaded MachineRuleSet through; it must not grow and it
# is not consulted by the explicit-ruleset procs. Values are the explicit
# RequiredItemId rows of the same machines.json (Furnace 8, Keg 6; the two
# tag-based Keg rows are omitted because their triggers are not evaluable).

proc fallbackRule(id, inputItemId: string, inputCount, minutes: int,
                  outputItemId: string, outputStack = 1,
                  outputMax = -1): MachineRule =
  MachineRule(
    id: id,
    minutesUntilReady: minutes,
    daysUntilReady: -1,
    useFirstValidOutput: false,
    triggers: @[MachineTrigger(trigger: "ItemPlacedInMachine",
                               requiredItemId: inputItemId,
                               requiredCount: inputCount)],
    outputs: @[MachineOutput(id: outputItemId, itemId: outputItemId,
                             minStack: (if outputStack > 1: outputStack
                                        else: -1),
                             maxStack: outputMax)])

let LegacyMachineRuleSet* = MachineRuleSet(rules: {
  FurnaceBigCraftableId: @[
    fallbackRule("Default_CopperOre", "(O)378", 5, 30, "(O)334"),
    fallbackRule("Default_IronOre", "(O)380", 5, 120, "(O)335"),
    fallbackRule("Default_GoldOre", "(O)384", 5, 300, "(O)336"),
    fallbackRule("Default_IridiumOre", "(O)386", 5, 480, "(O)337"),
    fallbackRule("Default_Quartz", "(O)80", 1, 90, "(O)338"),
    fallbackRule("Default_FireQuartz", "(O)82", 1, 90, "(O)338",
                 outputStack = 3),
    fallbackRule("Default_Bouquet", "(O)458", 1, 10, "(O)277"),
    fallbackRule("Default_RadioactiveOre", "(O)909", 5, 560, "(O)910")
  ],
  KegBigCraftableId: @[
    fallbackRule("Default_Wheat", "(O)262", 1, 1750, "(O)346"),
    fallbackRule("Default_Hops", "(O)304", 1, 2250, "(O)303"),
    fallbackRule("Default_TeaLeaves", "(O)815", 1, 180, "(O)614"),
    fallbackRule("Default_CoffeeBeans", "(O)433", 5, 120, "(O)395"),
    fallbackRule("Default_Honey", "(O)340", 1, 600, "(O)459"),
    fallbackRule("Default_Rice", "(O)423", 1, 600, "(O)419",
                 outputStack = 2, outputMax = 2)
  ]
}.toTable)

# --- Context tags ------------------------------------------------------------

proc categoryTag*(category: int): string =
  ## ItemContextTagManager.GetBaseContextTags category switch
  ## (ItemContextTagManager.cs:188-300).
  case category
  of -26: "category_artisan_goods"
  of -21: "category_bait"
  of -9: "category_big_craftable"
  of -97: "category_boots"
  of -100: "category_clothing"
  of -7: "category_cooking"
  of -8: "category_crafting"
  of -5: "category_egg"
  of -29: "category_equipment"
  of -19: "category_fertilizer"
  of -4: "category_fish"
  of -80: "category_flowers"
  of -79: "category_fruits"
  of -24: "category_furniture"
  of -2: "category_gem"
  of -81: "category_greens"
  of -95: "category_hat"
  of -25: "category_ingredients"
  of -20: "category_junk"
  of -999: "category_litter"
  of -14: "category_meat"
  of -6: "category_milk"
  of -12: "category_minerals"
  of -28: "category_monster_loot"
  of -96: "category_ring"
  of -74: "category_seeds"
  of -23: "category_sell_at_fish_shop"
  of -27: "category_syrup"
  of -22: "category_tackle"
  of -99: "category_tool"
  of -75: "category_vegetable"
  of -98: "category_weapon"
  of -17: "category_sell_at_pierres"
  of -18: "category_sell_at_pierres_and_marnies"
  of -15: "category_metal_resources"
  of -16: "category_building_resources"
  of -101: "category_trinket"
  else: ""

proc sanitizeContextTag*(tag: string): string =
  ## ItemContextTagManager.SanitizeContextTag (:385-389): trim, lower-case,
  ## spaces to underscores, drop apostrophes.
  tag.strip.toLowerAscii.replace(" ", "_").replace("'", "")

proc contextTags*(item: ItemStack): seq[string] =
  ## The tags a machine trigger sees: the Data/Objects ContextTags carried by
  ## the stack, the category-derived tag (Object.Category) and the dynamic
  ## preserve tags (Object.cs:980-1003).
  result = item.contextTags
  let category = categoryTag(item.category)
  if category.len > 0 and category notin result:
    result.add category
  if item.preserve.len > 0:
    let preserveTag = case item.preserve
      of "Honey": "honey_item"
      of "Jelly": "jelly_item"
      of "Juice": "juice_item"
      of "Wine": "wine_item"
      of "Pickle": "pickle_item"
      of "Roe": "roe_item"
      of "AgedRoe": "aged_roe_item"
      of "DriedFruit": "dried_fruit_item"
      of "DriedMushroom": "dried_mushroom_item"
      else: ""
    if preserveTag.len > 0 and preserveTag notin result:
      result.add preserveTag
  if item.preservedParentSheetIndex.len > 0:
    let tag = "preserve_sheet_index_" &
      sanitizeContextTag(item.preservedParentSheetIndex)
    if tag notin result:
      result.add tag

const KnownColorTags* = [
  ## ItemContextTagManager.GetColorFromTags switch (:391-475), in source order.
  "color_black", "color_gray", "color_white", "color_pink", "color_red",
  "color_orange", "color_yellow", "color_green", "color_blue", "color_purple",
  "color_brown", "color_light_cyan", "color_cyan", "color_aquamarine",
  "color_sea_green", "color_lime", "color_yellow_green",
  "color_pale_violet_red", "color_salmon", "color_jade", "color_sand",
  "color_poppyseed", "color_dark_red", "color_dark_orange",
  "color_dark_yellow", "color_dark_green", "color_dark_blue",
  "color_dark_purple", "color_dark_pink", "color_dark_cyan",
  "color_dark_gray", "color_dark_brown", "color_gold", "color_copper",
  "color_iron", "color_iridium"]

proc colorFromTags*(tags: seq[string]): string =
  ## The first recognised `color_*` tag, lower-cased. The port keeps the tag
  ## name as the color identity instead of an RGB triple, since nothing on the
  ## PS3 path draws it; an unknown color_ tag yields "" like vanilla's switch.
  for tag in tags:
    let lower = tag.toLowerAscii
    if lower.startsWith("color_") and lower in KnownColorTags:
      return lower
  ""

proc itemColor*(item: ItemStack): string =
  ## ColoredObject color if the item carries one, else its color tag
  ## (MachineDataUtility.cs:246-253). CopyColor copies this onto the output.
  if item.color.len > 0: item.color
  else: colorFromTags(contextTags(item))

proc tagQueryMatches*(query: string, tags: seq[string]): bool =
  ## ItemContextTagManager.DoesTagQueryMatch: comma-delimited AND list, each
  ## entry optionally negated with '!'.
  for entry in query.split(','):
    let tag = entry.strip
    if tag.len == 0:
      continue
    if tag[0] == '!':
      if tag[1 .. ^1] in tags:
        return false
    elif tag notin tags:
      return false
  true

# --- Rule matching -----------------------------------------------------------

proc triggerHas*(trigger: MachineTrigger, flag: string): bool =
  ## MachineOutputTrigger is a flags enum, so a data string can list several
  ## values ("OutputCollected, MachinePutDown, DayUpdate"). An empty trigger is
  ## the legacy fixture shorthand for ItemPlacedInMachine.
  if trigger.trigger.len == 0:
    return flag == "ItemPlacedInMachine"
  for part in trigger.trigger.split(','):
    if part.strip == flag:
      return true

proc placesItem*(trigger: MachineTrigger): bool =
  ## MachineOutputTrigger.ItemPlacedInMachine is the trigger the load path
  ## acts on. The dump writes the enum name(s); empty means absent.
  trigger.triggerHas("ItemPlacedInMachine")

proc conditionMatches*(condition: string, input: ItemStack): bool =
  ## The one GameStateQuery these machines use: ITEM_EDIBILITY
  ## (GameStateQuery.cs:1908-1919). Any other query is inert (false) instead
  ## of being guessed.
  if condition.len == 0:
    return true
  let trimmed = condition.strip
  if trimmed == "TRUE":
    return true
  if trimmed == "FALSE":
    return false
  let parts = condition.splitWhitespace
  if parts.len >= 3 and parts[0] == "ITEM_EDIBILITY" and parts[1] == "Input":
    var minimum = -299
    var maximum = high(int)
    try:
      minimum = parseInt(parts[2])
      if parts.len >= 4:
        maximum = parseInt(parts[3])
    except ValueError:
      return false
    return input.edibility >= minimum and input.edibility <= maximum
  false

proc matchesInput*(trigger: MachineTrigger, input: ItemStack): bool =
  ## MachineDataUtility.CanApplyOutput trigger check (MachineDataUtility.cs:
  ## 65-100): item id and tag queries are ANDed, all tags in a query must match,
  ## and the condition must pass.
  if not trigger.placesItem:
    return false
  if trigger.requiredItemId.len > 0 and
     trigger.requiredItemId != input.qualifiedId:
    return false
  if trigger.requiredTags.len > 0:
    let tags = contextTags(input)
    for query in trigger.requiredTags:
      if not tagQueryMatches(query, tags):
        return false
  conditionMatches(trigger.condition, input)

proc outputCount*(output: MachineOutput, rng: var CompatRandom): int =
  ## ItemQueryResolver.ApplyItemFields stack rule
  ## (ItemQueryResolver.cs:926-941): both -1 reports the created item's stack
  ## (the caller's base is 1 here; resolveOutputEx reuses the item's own stack),
  ## maxStack > 1 draws Next(min, max + 1); else minStack > 1 repeats it.
  if output.minStack == -1 and output.maxStack == -1:
    return 1
  if output.maxStack > 1:
    let minimum = max(output.minStack, 1)
    let maximum = max(output.maxStack, minimum)
    return int(rng.nextInt(int32(minimum), int32(maximum + 1)))
  if output.minStack > 1:
    return output.minStack
  1

proc matchingTrigger*(rule: MachineRule,
                      input: ItemStack): Option[MachineTrigger] =
  for trigger in rule.triggers:
    if trigger.matchesInput(input):
      return some(trigger)
  none(MachineTrigger)

proc baseItemId(output: MachineOutput): string =
  var itemId = output.itemId
  if itemId.startsWith("(O)"):
    itemId = itemId[3 .. ^1]
  itemId

proc directOutput*(rule: MachineRule): Option[MachineOutput] =
  ## Compatibility helper for callers/tests that only handle a rule with one
  ## plain item output. FLAVORED_ITEM, DROP_IN, custom OutputMethod and random
  ## multi-output rules must go through resolveRuleOutput instead.
  if rule.outputs.len != 1:
    return none(MachineOutput)
  let output = rule.outputs[0]
  if output.outputMethod.len > 0 or output.itemId.len == 0 or
     output.itemId == "DROP_IN" or output.itemId.startsWith("FLAVORED_ITEM"):
    return none(MachineOutput)
  some(output)

proc chooseOutput*(rule: MachineRule,
                   rng: var CompatRandom): Option[MachineOutput] =
  ## MachineDataUtility.GetOutputData (MachineDataUtility.cs:164-199): first
  ## valid output when UseFirstValidOutput, otherwise a random one from the
  ## valid list (Game1.random.ChooseFrom).
  if rule.outputs.len == 0:
    return none(MachineOutput)
  if rule.useFirstValidOutput or rule.outputs.len == 1:
    return some(rule.outputs[0])
  some(rng.choose(rule.outputs))

# --- Output resolution -------------------------------------------------------

type
  MachineResolution* = object
    ## MachineDataUtility.GetOutputItem result plus the two timer overrides
    ## OutputMachine honours (Object.cs:2568-2585). -1 means "not overridden".
    item*: Option[ItemStack]
    overrideMinutes*: int
    overrideDays*: int

proc itemFromId*(id: string, stack = 1): ItemStack =
  ## ItemRegistry.Create reduced to the port's object model: "(O)334" and
  ## "334" are both the Object 334; "(BC)13" is a big craftable.
  var local = id
  var itemType = "Object"
  if local.startsWith("(O)"):
    local = local[3 .. ^1]
  elif local.startsWith("(BC)"):
    itemType = "BigCraftable"
    local = local[4 .. ^1]
  initItemStack(itemType, local, stack)

proc localItemId*(id: string): string =
  ## Unqualified form of an item id ("(O)24" -> "24").
  if id.startsWith("(O)"): id[3 .. ^1]
  elif id.startsWith("(BC)"): id[4 .. ^1]
  else: id

proc tokenValue(token: string, input: ItemStack,
                context: MachineContext): string =
  ## MachineDataUtility.GetTokenValue (MachineDataUtility.cs:386-399).
  case token
  of "DROP_IN_ID":
    if input.itemId.len > 0: input.qualifiedId else: "0"
  of "DROP_IN_PRESERVE":
    if input.preservedParentSheetIndex.len > 0:
      input.preservedParentSheetIndex
    else:
      "0"
  of "NEARBY_FLOWER_ID":
    if context.nearbyFlowerItemId.len > 0: context.nearbyFlowerItemId
    else: "-1"
  of "DROP_IN_QUALITY":
    if input.itemId.len > 0: $input.quality else: ""
  else:
    token

proc formatOutputId*(id: string, input: ItemStack,
                     context: MachineContext): string =
  ## MachineDataUtility.FormatOutputId (:370-384): replace the known tokens in
  ## a space-delimited item id query, leaving the string untouched when no
  ## token changed.
  if id.len == 0:
    return id
  var parts = id.splitWhitespace
  var changed = false
  for index, part in parts:
    let value = tokenValue(part, input, context)
    if value != part:
      parts[index] = value
      changed = true
  if not changed: id else: parts.join(" ")

proc applyQuantityModifier(value: float,
                           modifier: MachineQuantityModifier,
                           rng: var CompatRandom): float =
  ## QuantityModifier.Apply: the modifier enum names are data, so unknown
  ## names leave the value unchanged instead of guessing. Add/Multiply/Set are
  ## the three operations the machine output fields use.
  var amount = modifier.amount
  if modifier.randomAmount.len > 0:
    amount = rng.choose(modifier.randomAmount)
  case modifier.modification
  of "Add": value + amount
  of "Multiply": value * amount
  of "Set": amount
  else: value

proc applyQuantityModifiers(value: float,
                            modifiers: seq[MachineQuantityModifier],
                            mode: string,
                            rng: var CompatRandom): float =
  ## Utility.ApplyQuantityModifiers (Utility.cs:4335-4395): Stack applies each
  ## modifier to the running value; Minimum/Maximum keep the smallest/largest
  ## candidate computed from the original value.
  if modifiers.len == 0:
    return value
  var candidate: Option[float]
  for modifier in modifiers:
    case mode
    of "Minimum":
      let modified = applyQuantityModifier(value, modifier, rng)
      if candidate.isNone or modified < candidate.get: candidate = some(modified)
    of "Maximum":
      let modified = applyQuantityModifier(value, modifier, rng)
      if candidate.isNone or modified > candidate.get: candidate = some(modified)
    else:
      let current = if candidate.isSome: candidate.get else: value
      candidate = some(applyQuantityModifier(current, modifier, rng))
  if candidate.isSome: candidate.get else: value

proc applyQuantityModifiers(value: int,
                            modifiers: seq[MachineQuantityModifier],
                            mode: string,
                            rng: var CompatRandom): int =
  int(applyQuantityModifiers(float(value), modifiers, mode, rng))

proc flavoredItemId(preserveType: string): string =
  ## ObjectDataDefinition.CreateFlavoredItem id map
  ## (ObjectDataDefinition.cs:407-441).
  case preserveType
  of "Honey": "340"
  of "Jelly": "344"
  of "Pickle": "342"
  of "Juice": "350"
  of "Wine": "348"
  of "Roe": "812"
  of "AgedRoe": "447"
  of "DriedFruit": "DriedFruit"
  of "DriedMushroom": "DriedMushrooms"
  of "SmokedFish": "SmokedFish"
  else: ""

proc flavoredOutput*(query: string, input: ItemStack,
                    context: MachineContext): Option[ItemStack] =
  ## FLAVORED_ITEM <PreserveType> <PreserveIdToken> [<PreserveId>]
  ## (MachineDataUtility.cs:253-289 + ObjectDataDefinition.cs:132-374). The
  ## caller has already expanded DROP_IN_*/NEARBY_FLOWER_ID tokens
  ## (FormatOutputId), so the tokens here are concrete ids.
  let tokens = query.splitWhitespace
  if tokens.len < 3 or tokens[0] != "FLAVORED_ITEM":
    return none(ItemStack)
  let preserveType = tokens[1]
  let baseId = flavoredItemId(preserveType)
  if baseId.len == 0:
    return none(ItemStack)
  let ingredientId = localItemId(tokens[2])
  var preserveId = ingredientId
  if tokens.len >= 4 and tokens[3].len > 0:
    preserveId = tokens[3]
  var item = initItemStack("Object", baseId, 1)
  item.preserve = preserveType
  item.preservedParentSheetIndex = preserveId
  # The flavor's display name comes from the dropped item when it is the
  # ingredient, else from the ObjectData name table (a nearby flower has no
  # item instance here).
  let sourceName =
    if input.itemId.len > 0 and input.itemId == ingredientId: input.name
    elif context.objectNames.hasKey(ingredientId): context.objectNames[ingredientId]
    elif ingredientId.len > 0 and ingredientId != "-1": ingredientId
    else: ""
  item.quality = input.quality
  case preserveType
  of "Pickle":
    item.name = "Pickled " & sourceName
    item.price = input.price * 2 + 50
    item.edibility =
      if input.edibility > 0: int(float64(input.edibility) * 1.75)
      elif input.edibility == -300: int(float64(input.price) * 0.25)
      else: input.edibility
  of "Jelly":
    item.name = sourceName & " Jelly"
    item.price = input.price * 2 + 50
    item.edibility =
      if input.edibility > 0: input.edibility * 2
      elif input.edibility == -300: int(float64(input.price) * 0.2)
      else: input.edibility
  of "AgedRoe":
    item.name = "Aged " & sourceName
    item.price = input.price * 2
    item.edibility = input.edibility
  of "DriedFruit":
    item.name = "Dried " & sourceName
    item.price = int(float64(input.price * 5) * 1.5) + 25
    item.edibility =
      if input.edibility > 0: input.edibility * 3
      elif input.edibility == -300: int(float64(input.price) * 0.5)
      else: input.edibility
  of "DriedMushroom":
    item.name = "Dried " & sourceName
    item.price = int(float64(input.price * 5) * 1.5) + 25
    item.edibility = input.edibility * 3
  of "Honey":
    ## ObjectDataDefinition.CreateFlavoredHoney (:153-172): base price 100,
    ## plus twice the flower's price; "-1" is wild honey.
    if sourceName.len == 0:
      item.name = "Wild Honey"
      item.preservedParentSheetIndex = "-1"
    else:
      item.name = sourceName & " Honey"
      item.price = 100 + context.objectPrices.getOrDefault(ingredientId) * 2
    item.edibility = input.edibility
  else:
    item.name = sourceName
    item.price = input.price
    item.edibility = input.edibility
  some(item)

proc seedMakerOutput(input: ItemStack, tileX, tileY, timeOfDay: int,
                     harvestToSeed: Table[string, string],
                     rng: var CompatRandom): Option[ItemStack] =
  ## Object.OutputSeedMaker (Object.cs:2307-2338): resolve the crop by harvest
  ## item id, then CreateDaySaveRandom(tileX, tileY * 77, timeOfDay) and three
  ## weighted outcomes (ancient seeds 0.5%, mixed seeds 2%, crop seed 1-3).
  if input.itemType != "Object":
    return none(ItemStack)
  let seed = harvestToSeed.getOrDefault(input.itemId)
  if seed.len == 0:
    return none(ItemStack)
  var rng = createRandom(float64(tileX), float64(tileY) * 77.0,
                         float64(timeOfDay))
  if rng.nextDouble() < 0.005:
    return some(initItemStack("Object", "499", 1))
  if rng.nextDouble() < 0.02:
    return some(initItemStack("Object", "770", int(rng.nextInt(1'i32, 5'i32))))
  some(initItemStack("Object", seed, int(rng.nextInt(1'i32, 4'i32))))

proc outputSolarPanel(machine: MachineState,
                      context: MachineContext): MachineResolution =
  ## Object.OutputSolarPanel (Object.cs:2141-2163): the held accumulator is
  ## (O)787; it needs seven days of morning minutes and a sunny outdoor day
  ## shaves 2400 minutes (one day) off.
  result.overrideMinutes = -1
  result.overrideDays = -1
  var minutes = machine.minutesUntilReady
  if machine.heldObject.isSome:
    result.item = machine.heldObject
  else:
    result.item = some(initItemStack("Object", "787", 1))
    minutes = calculateMinutesUntilMorning(context.timeOfDay, 7)
  if minutes > 0 and context.isOutdoors and not context.isRaining:
    minutes = max(0, minutes - 2400)
  if minutes != machine.minutesUntilReady:
    result.overrideMinutes = minutes

proc outputStatueOfEndlessFortune*(context: var MachineContext): MachineResolution =
  ## Object.OutputStatueOfEndlessFortune (Object.cs:2166-2189): the birthday
  ## NPC's favorite item, else one of four fixed items from Game1.random.Next(4).
  result.overrideMinutes = -1
  result.overrideDays = -1
  var id = context.birthdayFavoriteItem
  if id.len == 0:
    case context.rng.nextInt(4'i32)
    of 0: id = "72"
    of 1: id = "337"
    of 2: id = "749"
    of 3: id = "336"
    else: id = "80"
  result.item = some(itemFromId(id))

proc outputDeconstructor*(input: ItemStack,
                         context: MachineContext): MachineResolution =
  ## Object.OutputDeconstructor (Object.cs:2191-2222): the crafting recipe of
  ## the input, its ingredient with the highest sell value, or 2 copper bars
  ## for (O)710.
  result.overrideMinutes = -1
  result.overrideDays = -1
  if input.itemType notin ["Object", "BigCraftable"]:
    return
  let recipe = context.craftingRecipes.getOrDefault(input.name)
  if recipe.len == 0:
    return
  let fields = recipe.split('/')
  if fields.len < 3 or fields[2].splitWhitespace.len > 1:
    return
  if input.qualifiedId == "(O)710":
    result.item = some(itemFromId("(O)334", 2))
    return
  let pairs = fields[0].splitWhitespace
  var best: Option[ItemStack]
  var bestValue = 0
  var index = 0
  while index < pairs.len:
    var ingredient = itemFromId(pairs[index], 1)
    var stack = 1
    if index + 1 < pairs.len:
      try: stack = parseInt(pairs[index + 1])
      except ValueError: stack = 1
    ingredient.stack = stack
    let value = context.objectPrices.getOrDefault(
      localItemId(pairs[index])) * stack
    if best.isNone or value > bestValue:
      best = some(ingredient)
      bestValue = value
    index += 2
  result.item = best

proc outputAnvil*(input: ItemStack,
                 context: MachineContext): MachineResolution =
  ## Object.OutputAnvil (Object.cs:2224-2254). Trinket stat rerolling lives in
  ## the trinket system (TrinketData stat tables, not in the sim), so the port
  ## models the accepted-input branch and its 10-minute reforge time; the
  ## returned trinket keeps its identity.
  result.overrideMinutes = -1
  result.overrideDays = -1
  if input.itemType != "Trinket":
    return
  if not context.trinketCanBeReforged.getOrDefault(input.itemId):
    return
  var copy = input
  copy.stack = 1
  result.item = some(copy)
  result.overrideMinutes = 10

proc outputGeodeCrusher*(input: ItemStack,
                        context: MachineContext): MachineResolution =
  ## Object.OutputGeodeCrusher (Object.cs:2256-2274). The geode loot table is
  ## world content, threaded in through MachineContext.geodeLoot keyed by the
  ## geode's qualified or local id; an unknown geode yields no output.
  result.overrideMinutes = -1
  result.overrideDays = -1
  if input.itemType != "Object" or "geode_crusher_ignored" in input.contextTags:
    return
  var loot = context.geodeLoot.getOrDefault(input.qualifiedId)
  if loot.len == 0:
    loot = context.geodeLoot.getOrDefault(input.itemId)
  if loot.len == 0:
    return
  result.item = some(itemFromId(loot))

proc outputIncubator*(input: ItemStack,
                     context: MachineContext): MachineResolution =
  ## Object.OutputIncubator (Object.cs:2276-2295): an egg whose animal house is
  ## accepted by the parent building incubates; the incubation time comes from
  ## FarmAnimalData, defaulting to 9000 minutes.
  result.overrideMinutes = -1
  result.overrideDays = -1
  let house = context.eggAnimalHouse.getOrDefault(input.itemId)
  if house.len == 0 or house notin context.validOccupantTypes:
    return
  var copy = input
  copy.stack = 1
  result.item = some(copy)
  let time = context.eggIncubationTime.getOrDefault(input.itemId)
  result.overrideMinutes = if time > 0: time else: 9000

proc outputMushroomLog*(machine: MachineState,
                       context: var MachineContext): MachineResolution =
  ## Object.OutputMushroomLog (Object.cs:2297-2360): trees within 3 tiles feed
  ## the pool, tree type overrides the generic roll, moss counts raise the
  ## quality chance, and the stack is 1-5 scaled by half the tree count.
  result.overrideMinutes = -1
  result.overrideDays = -1
  let treeCount = context.nearbyTrees.len
  var pool: seq[string]
  var mossCount = 0
  for tree in context.nearbyTrees:
    if tree.growthStage >= 5:
      var id =
        if context.rng.nextBool(0.05): "(O)422"
        elif context.rng.nextBool(0.15): "(O)420"
        else: "(O)404"
      case tree.treeType
      of "2":
        id = if context.rng.nextBool(0.1): "(O)422" else: "(O)420"
      of "1": id = "(O)257"
      of "3": id = "(O)281"
      of "13": id = "(O)422"
      else: discard
      pool.add id
      if tree.hasMoss:
        inc mossCount
  for _ in 0 ..< max(1, int(float(treeCount) * 0.75)):
    pool.add(
      if context.rng.nextBool(0.05): "(O)422"
      elif context.rng.nextBool(0.15): "(O)420"
      else: "(O)404")
  let amount = max(1, min(5, int(context.rng.nextInt(1'i32, 3'i32)) *
                            (treeCount div 2)))
  var quality = 0
  let chance = float(mossCount) * 0.025 + float(treeCount) * 0.025
  while context.rng.nextDouble() < chance:
    inc quality
    if quality == 3:
      quality = 4
      break
  var item = itemFromId(context.rng.choose(pool), amount)
  item.quality = quality
  result.item = some(item)

proc outputCask*(input: ItemStack,
                context: MachineContext): MachineResolution =
  ## Cask.OutputCask (Cask.cs:78-110): only in a cellar/CanCaskHere location,
  ## and items below iridium age one quality step. The port stores the whole
  ## remaining maturation as daysUntilReady and hands out the next-quality copy
  ## when it completes (the per-day in-place aging of Cask.DayUpdate :166-176
  ## is collapsed into that countdown).
  result.overrideMinutes = -1
  result.overrideDays = -1
  if not context.isCaskLocation:
    return
  if input.quality >= 4:
    return
  var copy = input
  copy.stack = 1
  let days =
    case input.quality
    of 1: 42
    of 2: 28
    else: 56
  copy.quality =
    case input.quality
    of 1, 2: 4
    else: 1
  result.item = some(copy)
  let rate =
    if context.caskAgingMultiplier > 0: context.caskAgingMultiplier else: 100
  result.overrideDays = max(1, int(float(days) * 100.0 / float(rate)))

proc resolveOutputMethod(outputMethodName: string, input: ItemStack,
                         machine: MachineState,
                         context: var MachineContext): MachineResolution =
  result.overrideMinutes = -1
  result.overrideDays = -1
  if outputMethodName.endsWith("OutputSeedMaker"):
    result.item = seedMakerOutput(input, machine.tileX, machine.tileY,
                                  context.timeOfDay, context.harvestToSeed,
                                  context.rng)
  elif outputMethodName.endsWith("OutputSolarPanel"):
    result = outputSolarPanel(machine, context)
  elif outputMethodName.endsWith("OutputStatueOfEndlessFortune"):
    result = outputStatueOfEndlessFortune(context)
  elif outputMethodName.endsWith("OutputDeconstructor"):
    result = outputDeconstructor(input, context)
  elif outputMethodName.endsWith("OutputAnvil"):
    result = outputAnvil(input, context)
  elif outputMethodName.endsWith("OutputGeodeCrusher"):
    result = outputGeodeCrusher(input, context)
  elif outputMethodName.endsWith("OutputIncubator"):
    result = outputIncubator(input, context)
  elif outputMethodName.endsWith("OutputMushroomLog"):
    result = outputMushroomLog(machine, context)
  elif outputMethodName.endsWith("OutputCask"):
    result = outputCask(input, context)
  # Any other OutputMethod name is a method this build does not model; the
  # empty result fails the load instead of inventing an item.

proc resolveOutputEx*(output: MachineOutput, input: ItemStack,
                      machine: MachineState,
                      context: var MachineContext): MachineResolution =
  ## MachineDataUtility.GetOutputItem (MachineDataUtility.cs:202-289).
  result.overrideMinutes = -1
  result.overrideDays = -1
  if not conditionMatches(output.condition, input):
    return
  if output.outputMethod.len > 0:
    result = resolveOutputMethod(output.outputMethod, input, machine, context)
  elif output.itemId == "DROP_IN":
    var copy = input
    copy.stack = 1
    result.item = some(copy)
  elif output.itemId.len > 0:
    let formatted = formatOutputId(output.itemId, input, context)
    if formatted.startsWith("FLAVORED_ITEM"):
      result.item = flavoredOutput(formatted, input, context)
    else:
      result.item = some(itemFromId(formatted))
  if result.item.isNone:
    return
  let count = output.outputCount(context.rng)
  var resolved = result.item.get
  # ItemQueryResolver.ApplyItemFields (ItemQueryResolver.cs:926-948): the
  # stack starts at the created item's stack when no range is pinned, is
  # overwritten by a min/max roll, then StackModifiers are always applied (even
  # with no range) before the final assignment.
  var stack = count
  if output.minStack == -1 and output.maxStack == -1:
    stack = resolved.stack
  if output.stackModifiers.len > 0:
    stack = applyQuantityModifiers(stack, output.stackModifiers,
                                   output.stackModifierMode, context.rng)
  if output.minStack != -1 or output.maxStack != -1 or
     output.stackModifiers.len > 0:
    resolved.stack = stack
  if output.copyQuality:
    resolved.quality = input.quality
    if output.qualityModifiers.len > 0:
      resolved.quality = applyQuantityModifiers(
        resolved.quality, output.qualityModifiers,
        output.qualityModifierMode, context.rng)
  if output.copyPrice:
    resolved.price = input.price
  if output.priceModifiers.len > 0:
    resolved.price = applyQuantityModifiers(
      resolved.price, output.priceModifiers, output.priceModifierMode,
      context.rng)
  if output.copyColor:
    # Only a ColoredObject can take the color in vanilla
    # (MachineDataUtility.cs:246-253); the port's ItemStack carries it as
    # metadata instead of branching on the item type.
    let color = itemColor(input)
    if color.len > 0:
      resolved.color = color
  if output.preserveType.len > 0:
    resolved.preserve = output.preserveType
  if output.preserveId.len > 0:
    case output.preserveId
    of "DROP_IN": resolved.preservedParentSheetIndex = input.itemId
    of "DROP_IN_PRESERVE":
      resolved.preservedParentSheetIndex = input.preservedParentSheetIndex
    else: resolved.preservedParentSheetIndex =
      formatOutputId(output.preserveId, input, context)
  if output.objectInternalName.len > 0:
    resolved.name = output.objectInternalName.replace("{0}", input.name)
  result.item = some(resolved)

proc resolveOutput*(output: MachineOutput, input: ItemStack,
                    machine: MachineState,
                    context: var MachineContext): Option[ItemStack] =
  ## Item-only view of resolveOutputEx for callers that do not need the
  ## timer overrides.
  resolveOutputEx(output, input, machine, context).item

proc resolveRuleOutputEx*(rule: MachineRule, input: ItemStack,
                          machine: MachineState,
                          context: var MachineContext): MachineResolution =
  ## MachineDataUtility.GetOutputData (MachineDataUtility.cs:138-162): keep
  ## only the outputs whose condition passes, then first-valid or random.
  var valid: seq[MachineOutput]
  for output in rule.outputs:
    if conditionMatches(output.condition, input):
      valid.add output
  if valid.len == 0:
    result.overrideMinutes = -1
    result.overrideDays = -1
    return
  let chosen =
    if rule.useFirstValidOutput: valid[0]
    else: context.rng.choose(valid)
  resolveOutputEx(chosen, input, machine, context)

proc resolveRuleOutput*(rule: MachineRule, input: ItemStack,
                        machine: MachineState,
                        context: var MachineContext): Option[ItemStack] =
  resolveRuleOutputEx(rule, input, machine, context).item

proc canRunNow*(rule: MachineRule): bool =
  ## A rule is structurally usable when it has an output. Triggers and the
  ## concrete output are checked against the dropped item during load.
  rule.outputs.len > 0

proc findMachineRule*(kind: MachineKind, input: ItemStack,
                      rules: MachineRuleSet): Option[MachineRule] =
  ## MachineDataUtility.CanApplyOutput (MachineDataUtility.cs:195-229): the
  ## first rule with a matching trigger whose RequiredCount the dropped stack
  ## covers.
  for rule in rules.machineRules(kind):
    if not rule.canRunNow:
      continue
    let trigger = rule.matchingTrigger(input)
    if trigger.isSome and input.stack >= trigger.get.requiredCount:
      return some(rule)
  none(MachineRule)

proc findMachineRule*(kind: MachineKind,
                      input: ItemStack): Option[MachineRule] =
  ## Deprecated: embedded fallback for callers that predate the loader. New
  ## code must pass the MachineRuleSet built by the content layer
  ## (content/machines.loadMachineRuleSet); this overload is the only reader
  ## of LegacyMachineRuleSet.
  findMachineRule(kind, input, LegacyMachineRuleSet)

proc defaultMachineContext*(): MachineContext =
  ## Deterministic context for callers that do not thread the world stream.
  MachineContext(rng: initCompatRandom(0), timeOfDay: 600)

# --- Machine actions ---------------------------------------------------------

proc applyRule(machine: var MachineState, rule: MachineRule,
               resolution: MachineResolution, input: ItemStack) =
  ## State assignment shared by beginProcessing and loadIntoMachine:
  ## OutputMachine (:2544-2616) writes the held item, the timer and the last
  ## rule/input bookkeeping. The resolution carries the OutputMethod timer
  ## overrides (Solar Panel, Incubator, Cask).
  if resolution.item.isNone:
    return
  machine.heldObject = resolution.item
  var days = 0
  if resolution.overrideDays >= 0:
    days = resolution.overrideDays
  elif rule.daysUntilReady >= 0:
    days = rule.daysUntilReady
  machine.daysUntilReady = days
  if days > 0:
    # DaysUntilReady is resolved by the overnight pass, not the minute tick.
    machine.minutesUntilReady = -1
  elif resolution.overrideMinutes >= 0:
    machine.minutesUntilReady = resolution.overrideMinutes
  else:
    machine.minutesUntilReady = max(rule.minutesUntilReady, 0)
  # OutputMachine sets readyForHarvest immediately only when the ready time is
  # zero (:2581-2585).
  machine.readyForHarvest =
    machine.daysUntilReady == 0 and machine.minutesUntilReady == 0
  machine.showNextIndex = false
  machine.lastOutputRuleId = rule.id
  # lastInputItem is a clone carrying the whole dropped stack (:2587-2590).
  machine.lastInputItem = some(input)

proc beginProcessing*(machine: var MachineState, rule: MachineRule,
                      input: ItemStack,
                      context: var MachineContext): bool =
  ## Low-level load with an explicit rule: Object.performObjectDropInAction
  ## (Object.cs:2003-2075) followed by PlaceInMachine (Object.cs:2422-2497)
  ## and OutputMachine (:2544-2616). AllowLoadWhenFull is read from the flag
  ## stored on the machine (false for every machine in this dump). The input is
  ## NOT removed here: vanilla consumes triggerRule.RequiredCount from the
  ## farmer's inventory after OutputMachine succeeds (PlaceInMachine
  ## :2492-2495), which is the caller's job.
  if machine.heldObject.isSome:
    return false
  let trigger = rule.matchingTrigger(input)
  if trigger.isNone or input.stack < trigger.get.requiredCount:
    return false
  let resolution = rule.resolveRuleOutputEx(input, machine, context)
  if resolution.item.isNone:
    return false
  machine.applyRule(rule, resolution, input)
  true

proc beginProcessing*(machine: var MachineState, rule: MachineRule,
                      input: ItemStack): bool =
  var context = defaultMachineContext()
  beginProcessing(machine, rule, input, context)

proc countId*(inventory: Inventory, itemId: string): int =
  ## IInventory.CountId for the port's inventory: sum the stacks whose
  ## qualified/local id matches (ItemRegistry comparison in items.nim).
  for slot in inventory.slots:
    if slot.isSome and
       itemIdMatches(itemId, slot.get.qualifiedId, slot.get.category):
      result += slot.get.stack

proc additionalRequirementMissing*(flags: MachineFlags,
                                   inventory: Inventory): Option[MachineAdditionalItem] =
  ## MachineDataUtility.HasAdditionalRequirements (MachineDataUtility.cs:44-60):
  ## the first extra stack the inventory cannot cover.
  for requirement in flags.additionalConsumedItems:
    if countId(inventory, requirement.itemId) < requirement.requiredCount:
      return some(requirement)
  none(MachineAdditionalItem)

proc consumeAdditionalItems*(inventory: var Inventory, flags: MachineFlags) =
  ## PlaceInMachine (:2496-2502) reduces each AdditionalConsumedItems stack
  ## after the output was produced.
  for requirement in flags.additionalConsumedItems:
    var left = requirement.requiredCount
    for slot in inventory.slots.mitems:
      if left <= 0: break
      if slot.isSome and
         itemIdMatches(requirement.itemId, slot.get.qualifiedId,
                       slot.get.category):
        let moved = min(left, slot.get.stack)
        var item = slot.get
        item.stack -= moved
        left -= moved
        slot = if item.stack > 0: some(item) else: none(ItemStack)

proc statsToIncrement*(stats: seq[MachineStatIncrement],
                       item: ItemStack): seq[string] =
  ## MachineDataUtility.UpdateStats (MachineDataUtility.cs:295-312): a stat is
  ## incremented when its RequiredItemId/tags match the item.
  for stat in stats:
    if stat.requiredItemId.len > 0 and
       not itemIdMatches(stat.requiredItemId, item.qualifiedId, item.category):
      continue
    if stat.requiredTags.len > 0:
      let tags = contextTags(item)
      var allMatch = true
      for query in stat.requiredTags:
        if not tagQueryMatches(query, tags):
          allMatch = false
          break
      if not allMatch:
        continue
    result.add stat.statName

proc checkLoad*(machine: MachineState, input: ItemStack,
                rules: MachineRuleSet,
                context: var MachineContext): MachineLoadResult =
  ## Non-mutating probe of the "place item in machine" action, matching
  ## performObjectDropInAction's probe path (:2003-2075) and
  ## MachineDataUtility.CanApplyOutput (:195-229):
  ##   - non-Object input is refused before any rule runs (:2009-2012);
  ##   - a held object blocks the drop with AllowLoadWhenFull = false;
  ##   - no evaluable rule with this RequiredItemId/tags -> wrong item;
  ##   - a rule matches but RequiredCount > stack -> not enough items;
  ##   - a rule matches but its output cannot resolve -> wrong item.
  if machine.heldObject.isSome:
    return MachineLoadResult(status: machineUseBusy)
  let flags = rules.machineFlags(machine.kind)
  if input.itemType != "Object":
    return MachineLoadResult(status: machineUseWrongItem,
                             invalidMessage: flags.invalidItemMessage)
  let missing = additionalRequirementMissing(flags, context.inventory)
  if missing.isSome:
    return MachineLoadResult(status: machineUseNotEnoughItems,
                             requiredCount: missing.get.requiredCount,
                             invalidMessage: missing.get.invalidCountMessage)
  var matched = none(MachineRule)
  var matchedCount = 0
  var probeContext = context
  for rule in rules.machineRules(machine.kind):
    if not rule.canRunNow:
      continue
    let trigger = rule.matchingTrigger(input)
    if trigger.isNone:
      continue
    if matched.isNone:
      matched = some(rule)
      matchedCount = trigger.get.requiredCount
    if input.stack >= trigger.get.requiredCount and
       rule.resolveRuleOutputEx(input, machine, probeContext).item.isSome:
      return MachineLoadResult(status: machineUseSuccess, rule: some(rule),
                               requiredCount: trigger.get.requiredCount)
  if matched.isSome:
    let ruleMessage = matched.get.invalidCountMessage
    MachineLoadResult(status: machineUseNotEnoughItems, rule: matched,
                      requiredCount: matchedCount,
                      invalidMessage: (if ruleMessage.len > 0: ruleMessage
                                       else: flags.invalidCountMessage))
  elif conditionMatches(flags.invalidItemMessageCondition, input):
    MachineLoadResult(status: machineUseWrongItem,
                      invalidMessage: flags.invalidItemMessage)
  else:
    MachineLoadResult(status: machineUseWrongItem)

proc checkLoad*(machine: MachineState, input: ItemStack,
                rules: MachineRuleSet): MachineLoadResult =
  var context = defaultMachineContext()
  checkLoad(machine, input, rules, context)

# Effect helpers are defined with the animation section below; these forwards
# let the load path use them without reordering the file.
proc firstApplicableEffect(effects: seq[MachineEffect],
                           input: ItemStack): Option[MachineEffect]
proc applyMachineEffect(machine: var MachineState, effect: MachineEffect)

proc loadIntoMachine*(machine: var MachineState, input: ItemStack,
                      rules: MachineRuleSet,
                      context: var MachineContext): MachineLoadResult =
  ## Typed "place item in machine" entry point for the interaction layer.
  ## Only mutates on machineUseSuccess; the caller still owns input
  ## consumption (PlaceInMachine :2492-2495).
  result = machine.checkLoad(input, rules, context)
  if result.status == machineUseSuccess:
    let rule = result.rule.get
    let resolution = rule.resolveRuleOutputEx(input, machine, context)
    if resolution.item.isSome:
      let flags = rules.machineFlags(machine.kind)
      machine.onlyCompleteOvernight = flags.onlyCompleteOvernight
      machine.showNextIndexWhenReady = flags.showNextIndexWhenReady
      machine.showNextIndexWhileWorking = flags.showNextIndexWhileWorking
      machine.applyRule(rule, resolution, input)
      # OutputMachine flips the working sprite (:2607-2610) and PlaceInMachine
      # runs the first applicable load effect (:2504-2515).
      machine.showNextIndex = flags.showNextIndexWhileWorking
      let inputForEffect = machine.lastInputItem.get(input)
      let effect = firstApplicableEffect(flags.loadEffects, inputForEffect)
      if effect.isSome:
        applyMachineEffect(machine, effect.get)
        result.effectId = effect.get.id
        result.sounds = effect.get.sounds
      result.stats = statsToIncrement(flags.statsToIncrementWhenLoaded, input)
    else:
      result.status = machineUseWrongItem

proc loadIntoMachine*(machine: var MachineState, input: ItemStack,
                      rules: MachineRuleSet): MachineLoadResult =
  var context = defaultMachineContext()
  loadIntoMachine(machine, input, rules, context)

proc minutesElapsed*(machine: var MachineState, minutes: int) =
  ## Object.minutesElapsed (Object.cs:4936-5010). Only a machine holding an
  ## object ticks; whole-day outputs wait for the overnight pass, and
  ## OnlyCompleteOvernight delays the harvest flag until then even after the
  ## timer reaches zero.
  if machine.heldObject.isNone:
    return
  if machine.daysUntilReady > 0:
    return
  machine.minutesUntilReady -= minutes
  if machine.minutesUntilReady <= 0:
    machine.minutesUntilReady = 0
    if not machine.onlyCompleteOvernight:
      machine.readyForHarvest = true
      machine.showNextIndex = machine.showNextIndexWhenReady

proc completeOvernight*(machine: var MachineState) =
  ## The overnight pass (Game1.cs:7906) is where OnlyCompleteOvernight flips
  ## readyForHarvest, and where a DaysUntilReady output burns one day.
  if machine.heldObject.isNone:
    return
  if machine.daysUntilReady > 0:
    dec machine.daysUntilReady
    if machine.daysUntilReady == 0:
      machine.minutesUntilReady = 0
      machine.readyForHarvest = true
      machine.showNextIndex = machine.showNextIndexWhenReady
    return
  if machine.minutesUntilReady <= 0 and machine.onlyCompleteOvernight:
    machine.readyForHarvest = true
    machine.showNextIndex = machine.showNextIndexWhenReady

proc passTimeForObjects*(machines: var seq[MachineState], minutes: int) =
  ## GameLocation.passTimeForObjects (GameLocation.cs:13647-13659): every
  ## object in the location gets Object.minutesElapsed(minutes). The ten-minute
  ## clock tick passes 10 (GameLocation.cs:13676); the overnight pass uses the
  ## minutes until 6am (Game1.cs:7791, :7906).
  for machine in machines.mitems:
    machine.minutesElapsed(minutes)

proc passOvernightForObjects*(machines: var seq[MachineState], minutes: int) =
  ## Overnight pass: minutes until 6am first, then the day-based completion
  ## (DaysUntilReady / OnlyCompleteOvernight).
  for machine in machines.mitems:
    machine.minutesElapsed(minutes)
    machine.completeOvernight()

proc dayUpdateMachines*(machines: var seq[MachineState], rules: MachineRuleSet,
                        context: var MachineContext) =
  ## Object.DayUpdate machine branch (Object.cs:1757-1771): clear the contents
  ## when the row's condition is literally TRUE, then let a DayUpdate-triggered
  ## rule produce into an empty machine. Other GameStateQuery conditions are
  ## not evaluated here (fail-closed, so nothing is cleared by mistake).
  let noInput = ItemStack()
  for machine in machines.mitems:
    let flags = rules.machineFlags(machine.kind)
    if flags.clearContentsOvernightCondition.strip == "TRUE":
      machine.heldObject = none(ItemStack)
      machine.readyForHarvest = false
      machine.showNextIndex = false
      machine.minutesUntilReady = -1
    if machine.heldObject.isSome:
      continue
    for rule in rules.machineRules(machine.kind):
      var matches = false
      for trigger in rule.triggers:
        if trigger.triggerHas("DayUpdate") and
           conditionMatches(trigger.condition, noInput):
          matches = true
          break
      if not matches:
        continue
      let resolution = rule.resolveRuleOutputEx(noInput, machine, context)
      if resolution.item.isSome:
        machine.applyRule(rule, resolution, noInput)
        machine.showNextIndexWhenReady = flags.showNextIndexWhenReady
        machine.showNextIndexWhileWorking = flags.showNextIndexWhileWorking
        machine.showNextIndex = if machine.readyForHarvest:
          flags.showNextIndexWhenReady else: flags.showNextIndexWhileWorking
      break

# --- Working effects ---------------------------------------------------------

proc effectApplies*(effect: MachineEffect, input: ItemStack): bool =
  ## MachineDataUtility.PlayEffects condition gate (:318-330). The port's
  ## GameStateQuery evaluator is limited (conditionMatches), so an unsupported
  ## condition fails closed rather than animating wrongly.
  conditionMatches(effect.condition, input)

proc firstApplicableEffect(effects: seq[MachineEffect],
                           input: ItemStack): Option[MachineEffect] =
  for effect in effects:
    if effectApplies(effect, input):
      return some(effect)
  none(MachineEffect)

proc applyMachineEffect(machine: var MachineState, effect: MachineEffect) =
  ## PlayEffects applies the shake (:340-343); PlaceInMachine then makes it the
  ## current animation (:2504-2515). Sounds are returned to the host, which
  ## queues each one after its Delay (MachineDataUtility.cs:331-339).
  if effect.shakeDuration >= 0:
    machine.shakeTimer = effect.shakeDuration
  machine.animationFrame = 0
  machine.animationInterval = effect.interval
  machine.animationFrames = effect.frames.len

proc applyLoadEffects*(machine: var MachineState, flags: MachineFlags) =
  ## PlaceInMachine (:2504-2515) picks the first load effect whose condition
  ## applies and makes it the current one-shot machine animation. The delayed
  ## sounds are read with effectSounds by the caller.
  let input = machine.lastInputItem.get(ItemStack())
  let effect = firstApplicableEffect(flags.loadEffects, input)
  if effect.isSome:
    applyMachineEffect(machine, effect.get)

proc tryApplyWorkingEffect*(machine: var MachineState,
                            flags: MachineFlags): bool =
  ## updateWhenCurrentLocation (:2660-2700) loops a working effect while the
  ## machine holds an item and is not ready. WorkingEffectChance is rolled by
  ## the time tick (Object.cs:4972), exposed as rollWorkingEffect.
  if machine.heldObject.isNone or machine.readyForHarvest:
    return false
  let input = machine.lastInputItem.get(ItemStack())
  let effect = firstApplicableEffect(flags.workingEffects, input)
  if effect.isSome:
    applyMachineEffect(machine, effect.get)
    return true
  false

proc applyWorkingEffect*(machine: var MachineState, flags: MachineFlags) =
  ## Void form kept for the existing animation callers.
  discard machine.tryApplyWorkingEffect(flags)

proc rollWorkingEffect*(machine: var MachineState, flags: MachineFlags,
                        rng: var CompatRandom): bool =
  ## Object.minutesElapsed's chance gate (:4970-4976): a working machine has
  ## WorkingEffectChance to start the animation on each elapsed tick.
  if machine.heldObject.isNone or machine.readyForHarvest:
    return false
  if rng.nextDouble() < flags.workingEffectChance:
    return machine.tryApplyWorkingEffect(flags)
  false

proc effectSounds*(effect: MachineEffect): seq[MachineSound] =
  ## The delayed sounds the host must queue for an effect
  ## (MachineDataUtility.cs:331-339). Delay 0 plays immediately.
  effect.sounds

proc tickMachineAnimation*(machine: var MachineState, elapsedMs: int) =
  ## Advance the current effect animation the way updateWhenCurrentLocation
  ## (:2661-2695) does: interval-bounded index, wrap for looping effects. The
  ## shake timer runs down independently of the animation (:2655-2695).
  if machine.shakeTimer > 0:
    machine.shakeTimer = max(0, machine.shakeTimer - elapsedMs)
  if machine.animationFrames <= 0 or machine.animationInterval <= 0:
    return
  machine.animationFrame += elapsedMs div machine.animationInterval
  machine.animationFrame = machine.animationFrame mod machine.animationFrames

proc wobbles*(machine: MachineState, flags: MachineFlags): bool =
  ## Object.OutputMachine sets scale.X = 5 while WobbleWhileWorking and the
  ## machine is processing (:2599-2602); the render side reads this predicate.
  flags.wobbleWhileWorking and machine.heldObject.isSome and
    not machine.readyForHarvest

proc isReady*(machine: MachineState): bool =
  ## CheckForActionOnMachine only acts when readyForHarvest is set
  ## (Object.cs:4596); updateWhenCurrentLocation also clears the flag if the
  ## held object disappeared (Object.cs:2634-2637).
  machine.readyForHarvest and machine.heldObject.isSome

proc checkCollect*(machine: MachineState,
                   inventory: Inventory): MachineUseStatus =
  ## Non-mutating probe of the "collect output" action, so the interaction
  ## layer can show the affordance and its refusal message before pressing:
  ## CheckForActionOnMachine requires readyForHarvest (:4596); the item must
  ## fit the inventory or vanilla refuses (:4628-4633).
  if machine.heldObject.isNone:
    return machineUseEmpty
  if not machine.readyForHarvest:
    return machineUseNotReady
  var probe = inventory
  if probe.add(machine.heldObject.get) > 0:
    return machineUseInventoryFull
  machineUseSuccess

proc collectMachineOutputImpl(machine: var MachineState,
                              inventory: var Inventory,
                              flags: MachineFlags): MachineCollectResult =
  result.status = machine.checkCollect(inventory)
  if result.status != machineUseSuccess:
    return
  let item = machine.heldObject.get
  discard inventory.add(item)
  machine.heldObject = none(ItemStack)
  machine.readyForHarvest = false
  machine.showNextIndex = false
  machine.daysUntilReady = 0
  machine.caskDaysToMature = 0
  result.item = some(item)
  result.stats = statsToIncrement(flags.statsToIncrementWhenHarvested, item)

proc collectMachineOutput*(machine: var MachineState,
                           inventory: var Inventory): MachineCollectResult =
  ## Typed "collect output" entry point. On success the held item moves to the
  ## inventory, heldObject and readyForHarvest clear (:4639-4641) and the timer
  ## stays at 0 because the harvest path never resets it. On any refusal the
  ## machine is left exactly as it was (:4628-4633).
  collectMachineOutputImpl(machine, inventory, MachineFlags())

proc collectMachineOutput*(machine: var MachineState,
                           inventory: var Inventory,
                           flags: MachineFlags): MachineCollectResult =
  ## Same, but reports the MachineData.StatsToIncrementWhenHarvested names so
  ## the caller can increment the farmer's stats (MachineDataUtility.cs:295-312).
  collectMachineOutputImpl(machine, inventory, flags)

proc collectMachine*(machine: var MachineState,
                     inventory: var Inventory): Option[ItemStack] =
  ## Bool-style convenience used by callers that only need the item; the
  ## interaction layer should use collectMachineOutput for the typed status.
  collectMachineOutput(machine, inventory).item
