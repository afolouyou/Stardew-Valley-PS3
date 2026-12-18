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

  MachineOutput* = object
    ## MachineItemOutput fields the assetdump carries.
    id*: string
    itemId*: string         ## may be DROP_IN or a FLAVORED_ITEM query string
    minStack*: int          ## -1 when absent
    maxStack*: int          ## -1 when absent
    outputMethod*: string
    preserveType*: string
    preserveId*: string
    objectInternalName*: string
    copyColor*: bool
    copyQuality*: bool
    copyPrice*: bool

  MachineRule* = object
    ## One Data/Machines output rule, unmodified.
    id*: string
    minutesUntilReady*: int
    daysUntilReady*: int    ## -1 when absent
    useFirstValidOutput*: bool
    triggers*: seq[MachineTrigger]
    outputs*: seq[MachineOutput]

  MachineFlags* = object
    ## Per-machine behaviour flags from the Data/Machines row, outside
    ## outputRules. Missing keys parse as false (MachineData defaults in
    ## StardewValley.GameData.Machines/MachineData.cs).
    showNextIndexWhileWorking*: bool  ## MachineData.ShowNextIndexWhileWorking
    showNextIndexWhenReady*: bool     ## MachineData.ShowNextIndexWhenReady
    allowLoadWhenFull*: bool          ## MachineData.AllowLoadWhenFull
    onlyCompleteOvernight*: bool      ## MachineData.OnlyCompleteOvernight

  MachineRuleSet* = object
    ## Rules per machine id, loaded from Data/Machines. Empty when the dump is
    ## missing. Keyed by unqualified id (machineKey).
    rules*: Table[string, seq[MachineRule]]
    ## Behaviour flags per machine id, from the same row.
    flags*: Table[string, MachineFlags]

  MachineContext* = object
    ## Everything output resolution needs beyond the rule itself. The RNG is
    ## the shared Game1.random stream (random output choice and stack ranges);
    ## timeOfDay feeds the Seed Maker's CreateDaySaveRandom; harvestToSeed maps
    ## a crop's harvest item id to its seed id (Data/Crops).
    rng*: CompatRandom
    timeOfDay*: int
    harvestToSeed*: Table[string, string]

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

  MachineCollectResult* = object
    ## CheckForActionOnMachine ready branch result (:4596-4640).
    status*: MachineUseStatus
    item*: Option[ItemStack]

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
  SlimeEggPressBigCraftableId, DehydratorBigCraftableId]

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
  else: kind.machineBigCraftableId

proc machineSpriteIndex*(kind: MachineKind): int =
  ## Data/BigCraftables SpriteIndex. Most rows use the numeric id; the
  ## Dehydrator's string id maps to sheet cell 286.
  let id = kind.machineBigCraftableId
  if id == DehydratorBigCraftableId: 286
  elif id.len > 0 and id.allCharsInSet({'0'..'9'}): parseInt(id)
  else: 0

proc machinePrice*(kind: MachineKind): int =
  ## Data/BigCraftables Price.
  case kind.machineBigCraftableId
  of BoneMillBigCraftableId, CharcoalKilnBigCraftableId,
     SlimeEggPressBigCraftableId: 0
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
    copyPrice: jsonBool(node, "copyPrice")
  )

proc parseRule(node: JsonNode): MachineRule =
  result.id = jsonString(node, "id")
  result.minutesUntilReady = jsonInt(node, "minutesUntilReady", -1)
  result.daysUntilReady = jsonInt(node, "daysUntilReady", -1)
  result.useFirstValidOutput = jsonBool(node, "useFirstValidOutput")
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
      onlyCompleteOvernight: jsonBool(row, "onlyCompleteOvernight")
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

proc placesItem*(trigger: MachineTrigger): bool =
  ## MachineOutputTrigger.ItemPlacedInMachine is the only trigger this cut
  ## acts on for loading. The dump writes the enum name; empty means absent.
  trigger.trigger.len == 0 or trigger.trigger == "ItemPlacedInMachine"

proc conditionMatches*(condition: string, input: ItemStack): bool =
  ## The one GameStateQuery these machines use: ITEM_EDIBILITY
  ## (GameStateQuery.cs:1908-1919). Any other query is inert (false) instead
  ## of being guessed.
  if condition.len == 0:
    return true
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
  if trigger.requiredItemId.len == 0 and trigger.requiredTags.len == 0:
    return false
  conditionMatches(trigger.condition, input)

proc outputCount*(output: MachineOutput, rng: var CompatRandom): int =
  ## ItemQueryResolver.ApplyItemFields stack rule
  ## (ItemQueryResolver.cs:926-941): both -1 keeps the created item's stack
  ## (1); maxStack > 1 draws Next(min, max + 1); else minStack > 1 repeats it.
  if output.minStack == -1 and output.maxStack == -1:
    return 1
  if output.maxStack > 1:
    let minimum = max(output.minStack, 1)
    let maximum = max(output.maxStack, minimum)
    return int(rng.nextInt(int32(minimum), int32(maximum + 1)))
  if output.minStack > 1:
    return output.minStack
  1

proc outputCount*(output: MachineOutput): int =
  ## Deterministic shortcut for rules whose range is pinned (min == max) or
  ## absent. Prefer the RNG overload for a genuine range.
  var rng = initCompatRandom(0)
  output.outputCount(rng)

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

proc flavoredOutput(query: string, input: ItemStack): Option[ItemStack] =
  ## FLAVORED_ITEM <PreserveType> <PreserveIdToken> [<PreserveId>]
  ## (MachineDataUtility.cs:253-289 + ObjectDataDefinition.cs:132-374).
  let tokens = query.splitWhitespace
  if tokens.len < 3 or tokens[0] != "FLAVORED_ITEM":
    return none(ItemStack)
  let preserveType = tokens[1]
  let baseId = flavoredItemId(preserveType)
  if baseId.len == 0:
    return none(ItemStack)
  var preserveId = ""
  case tokens[2]
  of "DROP_IN_ID": preserveId = input.itemId
  of "DROP_IN_PRESERVE": preserveId = input.preservedParentSheetIndex
  else: preserveId = tokens[2]
  if tokens.len >= 4 and tokens[3].len > 0:
    preserveId = tokens[3]
  var item = initItemStack("Object", baseId, 1)
  item.preserve = preserveType
  item.preservedParentSheetIndex = preserveId
  let sourceName = if input.name.len > 0: input.name else: input.qualifiedId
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

proc resolveOutput*(output: MachineOutput, input: ItemStack,
                    machine: MachineState,
                    context: var MachineContext): Option[ItemStack] =
  ## MachineDataUtility.GetOutputItem (MachineDataUtility.cs:202-289).
  let count = output.outputCount(context.rng)
  var item: Option[ItemStack]
  if output.outputMethod.len > 0:
    if output.outputMethod.endsWith("OutputSeedMaker"):
      item = seedMakerOutput(input, machine.tileX, machine.tileY,
                             context.timeOfDay, context.harvestToSeed,
                             context.rng)
    else:
      return none(ItemStack)  # another OutputMethod this slice does not model
  elif output.itemId == "DROP_IN":
    var copy = input
    copy.stack = 1
    item = some(copy)
  elif output.itemId.startsWith("FLAVORED_ITEM"):
    item = flavoredOutput(output.itemId, input)
  elif output.baseItemId.len > 0:
    item = some(initItemStack("Object", output.baseItemId, 1))
  if item.isNone:
    return none(ItemStack)
  var resolved = item.get
  # ItemQueryResolver.ApplyItemFields: a pinned range overwrites the created
  # stack; otherwise the item keeps its own stack (1 for a fresh output, the
  # Seed Maker's 1-3, DROP_IN's copied 1).
  if output.minStack != -1 or output.maxStack != -1:
    resolved.stack = count
  if output.copyQuality:
    resolved.quality = input.quality
  if output.copyPrice:
    resolved.price = input.price
  if output.preserveType.len > 0:
    resolved.preserve = output.preserveType
  if output.preserveId.len > 0:
    case output.preserveId
    of "DROP_IN": resolved.preservedParentSheetIndex = input.itemId
    of "DROP_IN_PRESERVE":
      resolved.preservedParentSheetIndex = input.preservedParentSheetIndex
    else: resolved.preservedParentSheetIndex = output.preserveId
  if output.objectInternalName.len > 0:
    resolved.name = output.objectInternalName.replace("{0}", input.name)
  some(resolved)

proc resolveRuleOutput*(rule: MachineRule, input: ItemStack,
                        machine: MachineState,
                        context: var MachineContext): Option[ItemStack] =
  let output = rule.chooseOutput(context.rng)
  if output.isNone:
    return none(ItemStack)
  resolveOutput(output.get, input, machine, context)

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
               output: ItemStack, input: ItemStack) =
  ## State assignment shared by beginProcessing and loadIntoMachine:
  ## OutputMachine (:2544-2616) writes the held item, the timer and the last
  ## rule/input bookkeeping.
  machine.heldObject = some(output)
  machine.daysUntilReady = max(rule.daysUntilReady, 0)
  if machine.daysUntilReady > 0:
    # DaysUntilReady is resolved by the overnight pass, not the minute tick.
    machine.minutesUntilReady = -1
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
  let output = rule.resolveRuleOutput(input, machine, context)
  if output.isNone:
    return false
  machine.applyRule(rule, output.get, input)
  true

proc beginProcessing*(machine: var MachineState, rule: MachineRule,
                      input: ItemStack): bool =
  var context = defaultMachineContext()
  beginProcessing(machine, rule, input, context)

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
  if input.itemType != "Object":
    return MachineLoadResult(status: machineUseWrongItem)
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
       rule.resolveRuleOutput(input, machine, probeContext).isSome:
      return MachineLoadResult(status: machineUseSuccess, rule: some(rule),
                               requiredCount: trigger.get.requiredCount)
  if matched.isSome:
    MachineLoadResult(status: machineUseNotEnoughItems, rule: matched,
                      requiredCount: matchedCount)
  else:
    MachineLoadResult(status: machineUseWrongItem)

proc checkLoad*(machine: MachineState, input: ItemStack,
                rules: MachineRuleSet): MachineLoadResult =
  var context = defaultMachineContext()
  checkLoad(machine, input, rules, context)

proc loadIntoMachine*(machine: var MachineState, input: ItemStack,
                      rules: MachineRuleSet,
                      context: var MachineContext): MachineLoadResult =
  ## Typed "place item in machine" entry point for the interaction layer.
  ## Only mutates on machineUseSuccess; the caller still owns input
  ## consumption (PlaceInMachine :2492-2495).
  result = machine.checkLoad(input, rules, context)
  if result.status == machineUseSuccess:
    let rule = result.rule.get
    let output = rule.resolveRuleOutput(input, machine, context)
    if output.isSome:
      machine.onlyCompleteOvernight =
        rules.machineFlags(machine.kind).onlyCompleteOvernight
      machine.applyRule(rule, output.get, input)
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
    return
  if machine.minutesUntilReady <= 0 and machine.onlyCompleteOvernight:
    machine.readyForHarvest = true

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

proc collectMachineOutput*(machine: var MachineState,
                           inventory: var Inventory): MachineCollectResult =
  ## Typed "collect output" entry point. On success the held item moves to the
  ## inventory, heldObject and readyForHarvest clear (:4639-4641) and the timer
  ## stays at 0 because the harvest path never resets it. On any refusal the
  ## machine is left exactly as it was (:4628-4633).
  result.status = machine.checkCollect(inventory)
  if result.status != machineUseSuccess:
    return
  let item = machine.heldObject.get
  discard inventory.add(item)
  machine.heldObject = none(ItemStack)
  machine.readyForHarvest = false
  machine.showNextIndex = false
  machine.daysUntilReady = 0
  result.item = some(item)

proc collectMachine*(machine: var MachineState,
                     inventory: var Inventory): Option[ItemStack] =
  ## Bool-style convenience used by callers that only need the item; the
  ## interaction layer should use collectMachineOutput for the typed status.
  collectMachineOutput(machine, inventory).item
