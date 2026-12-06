## Processing machines: Furnace, Keg and Preserves Jar (host-only core).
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
## machine recipes — the same contract as shops without shops.json. Only the
## machine kinds this slice implements are parsed by default (Furnace "(BC)13"
## and Keg "(BC)12"); the Preserves Jar is deliberately left empty for the next
## slice, see parseMachineRuleSet. Row-level behaviour flags
## (ShowNextIndexWhileWorking/ShowNextIndexWhenReady/AllowLoadWhenFull/
## OnlyCompleteOvernight) are parsed into MachineRuleSet.flags with false
## defaults when absent.
##
## Placement sprites/flags come from Data/BigCraftables rows "12" and "13"
## (name, price 50, SpriteIndex equal to the id, Fragility 0,
## CanBePlacedOutdoors/Indoors true, IsLamp false); the save layer writes them
## into the Object node like the big-craftable constructor does
## (Object.cs:860-879).

import std/[json, options, strutils]
import ./items

const
  FurnaceBigCraftableId* = "13"
  KegBigCraftableId* = "12"
  PreservesJarBigCraftableId* = "15"
  ## BigCraftables category constant (Object.cs:860-879), shared by the three.
  MachineCategory* = -9

type
  MachineKind* = enum
    machineFurnace
    machineKeg
    machinePreservesJar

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
    itemId*: string         ## may be a FLAVORED_ITEM query string
    minStack*: int          ## -1 when absent
    maxStack*: int          ## -1 when absent
    outputMethod*: string
    preserveType*: string
    preserveId*: string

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
    ## Rules per machine kind, loaded from Data/Machines. Empty when the dump
    ## is missing or the kind is out of scope for this slice.
    rules*: array[MachineKind, seq[MachineRule]]
    ## Sprite/loading flags per machine kind, from the same row.
    flags*: array[MachineKind, MachineFlags]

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
    ## Object.cs:406-412, written by OutputMachine (:2586-2595). Kept for save
    ## fidelity even though none of the three machines has an OutputCollected
    ## rule that reads them.
    lastOutputRuleId*: string
    lastInputItem*: Option[ItemStack]

# --- Machine metadata --------------------------------------------------------

proc machineBigCraftableId*(kind: MachineKind): string =
  case kind
  of machineFurnace: FurnaceBigCraftableId
  of machineKeg: KegBigCraftableId
  of machinePreservesJar: PreservesJarBigCraftableId

proc machineName*(kind: MachineKind): string =
  ## Data/BigCraftables Name.
  case kind
  of machineFurnace: "Furnace"
  of machineKeg: "Keg"
  of machinePreservesJar: "Preserves Jar"

proc machineSpriteIndex*(kind: MachineKind): int =
  ## Data/BigCraftables SpriteIndex (equal to the item id for all three).
  case kind
  of machineFurnace: 13
  of machineKeg: 12
  of machinePreservesJar: 15

proc machinePrice*(kind: MachineKind): int =
  ## Data/BigCraftables Price.
  case kind
  of machineFurnace, machineKeg, machinePreservesJar: 50

proc machineKindForBigCraftable*(itemId: string): Option[MachineKind] =
  ## Accepts the local id ("13") or a qualified one ("(BC)13").
  var id = itemId.strip
  if id.startsWith("(BC)"):
    id = id[4 .. ^1]
  case id
  of FurnaceBigCraftableId: some(machineFurnace)
  of KegBigCraftableId: some(machineKeg)
  of PreservesJarBigCraftableId: some(machinePreservesJar)
  else: none(MachineKind)

proc initMachine*(kind: MachineKind, tileX, tileY: int): MachineState =
  ## A freshly placed big craftable: Data/BigCraftables payload, no held
  ## object, timer at the NetIntDelta default 0 (Object.cs:414-415).
  MachineState(
    tileX: tileX,
    tileY: tileY,
    kind: kind,
    name: kind.machineName,
    spriteIndex: kind.machineSpriteIndex,
    price: kind.machinePrice,
    minutesUntilReady: 0,
    readyForHarvest: false,
    showNextIndex: false,
    flipped: false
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
    preserveId: jsonString(node, "preserveId")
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
                          kinds: set[MachineKind] = {machineFurnace,
                                                     machineKeg}): MachineRuleSet =
  ## Parse Data/Machines from the assetdump JSON shape: an object keyed by
  ## qualified big-craftable id, each row holding an `outputRules` array.
  ## Missing rows leave the kind's list empty instead of failing.
  ##
  ## The default `kinds` is the scope of this slice: Furnace and Keg. The
  ## Preserves Jar is intentionally NOT parsed — its rows only have tag/
  ## condition triggers and FLAVORED_ITEM outputs (preservedParentSheetIndex,
  ## colour, doubled price), which the port cannot evaluate/produce yet. Its
  ## mechanics stay covered by tests with an explicit rule; the next slice
  ## brings the tag derivation and preserve pipeline.
  result = MachineRuleSet()
  if root.isNil or root.kind != JObject:
    raise newException(ValueError, "Data/Machines must be an object")
  for kind in MachineKind:
    if kind notin kinds:
      continue
    let key = "(BC)" & kind.machineBigCraftableId
    if not root.hasKey(key):
      continue
    let row = root[key]
    if row.kind != JObject:
      continue
    result.flags[kind] = MachineFlags(
      showNextIndexWhileWorking: jsonBool(row, "showNextIndexWhileWorking"),
      showNextIndexWhenReady: jsonBool(row, "showNextIndexWhenReady"),
      allowLoadWhenFull: jsonBool(row, "allowLoadWhenFull"),
      onlyCompleteOvernight: jsonBool(row, "onlyCompleteOvernight")
    )
    if not row.hasKey("outputRules") or
       row["outputRules"].kind != JArray:
      continue
    for entry in row["outputRules"]:
      if entry.kind == JObject:
        result.rules[kind].add parseRule(entry)

proc machineFlags*(rules: MachineRuleSet, kind: MachineKind): MachineFlags =
  ## Read-only view of the per-machine flags. The UI maps these into
  ## MachineSpriteData (showNextIndexWhileWorking / showNextIndexWhenReady);
  ## nothing is inferred when the dump omits them (false).
  rules.flags[kind]

proc machineRules*(rules: MachineRuleSet, kind: MachineKind): seq[MachineRule] =
  ## Read-only view of the loaded rules for one kind.
  rules.rules[kind]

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

let LegacyMachineRuleSet* = MachineRuleSet(rules: [
  @[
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
  @[
    fallbackRule("Default_Wheat", "(O)262", 1, 1750, "(O)346"),
    fallbackRule("Default_Hops", "(O)304", 1, 2250, "(O)303"),
    fallbackRule("Default_TeaLeaves", "(O)815", 1, 180, "(O)614"),
    fallbackRule("Default_CoffeeBeans", "(O)433", 5, 120, "(O)395"),
    fallbackRule("Default_Honey", "(O)340", 1, 600, "(O)459"),
    fallbackRule("Default_Rice", "(O)423", 1, 600, "(O)419",
                 outputStack = 2, outputMax = 2)
  ],
  @[]
])

# --- Rule matching -----------------------------------------------------------

proc placesItem*(trigger: MachineTrigger): bool =
  ## MachineOutputTrigger.ItemPlacedInMachine is the only trigger this cut
  ## acts on for loading. The dump writes the enum name; empty means absent.
  trigger.trigger.len == 0 or trigger.trigger == "ItemPlacedInMachine"

proc evaluableWithoutGameState*(trigger: MachineTrigger): bool =
  ## This slice can only evaluate a trigger pinned to a concrete RequiredItemId
  ## with no tag/condition. RequiredTags need derived context tags that the
  ## asset dump does not carry (category_vegetable/fruits/greens and
  ## preserves_pickle/jelly are derived from Object.Category and vanilla
  ## rules), and Condition is a GameStateQuery string. Such rows stay loaded
  ## but inert instead of being guessed.
  trigger.placesItem and trigger.condition.len == 0 and
    trigger.requiredTags.len == 0 and trigger.requiredItemId.len > 0

proc matchesInput*(trigger: MachineTrigger, input: ItemStack): bool =
  trigger.evaluableWithoutGameState and
    trigger.requiredItemId == input.qualifiedId

proc outputCount*(output: MachineOutput): int =
  ## ItemQueryResolver.ApplyItemFields stack rule (:914-938): both -1 keeps the
  ## created item's stack (1), a pinned max above 1 picks the range, a pinned
  ## min above 1 repeats it. Every Furnace/Keg row with a pinned range has
  ## min == max (Rice 2, Fire Quartz 3), so no RNG is needed; a genuinely
  ## random range would need the game stream and is not modelled.
  if output.minStack > 1:
    output.minStack
  elif output.maxStack > 1:
    output.maxStack
  else:
    1

proc directOutput*(rule: MachineRule): Option[MachineOutput] =
  ## The single concrete output of a rule. FLAVORED_ITEM queries and custom
  ## OutputMethod delegates need item resolution this slice does not have, so
  ## they are reported as unsupported instead of being approximated.
  if rule.outputs.len != 1:
    return none(MachineOutput)
  let output = rule.outputs[0]
  if output.outputMethod.len > 0 or
     output.itemId.len == 0 or output.itemId.startsWith("FLAVORED_ITEM"):
    return none(MachineOutput)
  some(output)

proc matchingTrigger*(rule: MachineRule,
                      input: ItemStack): Option[MachineTrigger] =
  for trigger in rule.triggers:
    if trigger.matchesInput(input):
      return some(trigger)
  none(MachineTrigger)

proc canRunNow*(rule: MachineRule): bool =
  ## OutputMachine resolves DaysUntilReady through
  ## Utility.CalculateMinutesUntilMorning(Game1.timeOfDay, days)
  ## (Object.cs:2576-2578). That needs the current clock time, which this
  ## rule matcher does not own; every Furnace/Keg row has daysUntilReady -1,
  ## so the guard only keeps a future data change honest.
  rule.daysUntilReady < 0 and rule.directOutput.isSome

proc findMachineRule*(kind: MachineKind, input: ItemStack,
                      rules: MachineRuleSet): Option[MachineRule] =
  ## MachineDataUtility.CanApplyOutput (MachineDataUtility.cs:195-229): the
  ## first rule with an evaluable trigger whose RequiredItemId matches and
  ## whose RequiredCount the dropped stack can cover.
  for rule in rules.rules[kind]:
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

# --- Machine actions ---------------------------------------------------------

proc outputItem*(output: MachineOutput): ItemStack =
  ## Fresh output stack. Data/Objects fields (name/price/edibility) are applied
  ## by the caller through applyObjectData, exactly like other producers.
  var itemId = output.itemId
  if itemId.startsWith("(O)"):
    itemId = itemId[3 .. ^1]
  initItemStack("Object", itemId, output.outputCount)

proc isReady*(machine: MachineState): bool =
  ## CheckForActionOnMachine only acts when readyForHarvest is set
  ## (Object.cs:4596); updateWhenCurrentLocation also clears the flag if the
  ## held object disappeared (Object.cs:2634-2637).
  machine.readyForHarvest and machine.heldObject.isSome

proc applyRule(machine: var MachineState, rule: MachineRule,
               output: MachineOutput, input: ItemStack) =
  ## State assignment shared by beginProcessing and loadIntoMachine:
  ## OutputMachine (:2544-2616) writes the held item, the timer and the last
  ## rule/input bookkeeping.
  machine.heldObject = some(output.outputItem)
  machine.minutesUntilReady = rule.minutesUntilReady
  # OutputMachine sets readyForHarvest immediately only when the ready time is
  # zero (:2581-2585); every modelled rule is positive.
  machine.readyForHarvest = rule.minutesUntilReady == 0
  machine.showNextIndex = false
  machine.lastOutputRuleId = rule.id
  # lastInputItem is a clone carrying the whole dropped stack (:2587-2590).
  machine.lastInputItem = some(input)

proc beginProcessing*(machine: var MachineState, rule: MachineRule,
                      input: ItemStack): bool =
  ## Low-level load with an explicit rule: Object.performObjectDropInAction
  ## (Object.cs:2003-2075) followed by PlaceInMachine (Object.cs:2422-2497)
  ## and OutputMachine (:2544-2616). All three machines ship with
  ## AllowLoadWhenFull = false, so a machine that still holds anything refuses
  ## the drop (:2058-2061, :2547-2550). The input is NOT removed here: vanilla
  ## consumes triggerRule.RequiredCount from the farmer's inventory after
  ## OutputMachine succeeds (PlaceInMachine :2492-2495), which is the caller's
  ## job. Prefer loadIntoMachine for player actions.
  if machine.heldObject.isSome or not rule.canRunNow:
    return false
  let trigger = rule.matchingTrigger(input)
  if trigger.isNone or input.stack < trigger.get.requiredCount:
    return false
  machine.applyRule(rule, rule.directOutput.get, input)
  true

proc checkLoad*(machine: MachineState, input: ItemStack,
                rules: MachineRuleSet): MachineLoadResult =
  ## Non-mutating probe of the "place item in machine" action, matching
  ## performObjectDropInAction's probe path (:2003-2075) and
  ## MachineDataUtility.CanApplyOutput (:195-229):
  ##   - non-Object input is refused before any rule runs (:2009-2012);
  ##   - a held object blocks the drop with AllowLoadWhenFull = false;
  ##   - no evaluable rule with this RequiredItemId -> wrong item;
  ##   - a rule matches but RequiredCount > stack -> not enough items.
  if machine.heldObject.isSome:
    return MachineLoadResult(status: machineUseBusy)
  if input.itemType != "Object":
    return MachineLoadResult(status: machineUseWrongItem)
  var matched = none(MachineRule)
  var matchedCount = 0
  for rule in rules.rules[machine.kind]:
    if not rule.canRunNow:
      continue
    let trigger = rule.matchingTrigger(input)
    if trigger.isNone:
      continue
    if matched.isNone:
      matched = some(rule)
      matchedCount = trigger.get.requiredCount
    if input.stack >= trigger.get.requiredCount:
      return MachineLoadResult(status: machineUseSuccess, rule: some(rule),
                               requiredCount: trigger.get.requiredCount)
  if matched.isSome:
    MachineLoadResult(status: machineUseNotEnoughItems, rule: matched,
                      requiredCount: matchedCount)
  else:
    MachineLoadResult(status: machineUseWrongItem)

proc loadIntoMachine*(machine: var MachineState, input: ItemStack,
                      rules: MachineRuleSet): MachineLoadResult =
  ## Typed "place item in machine" entry point for the interaction layer.
  ## Only mutates on machineUseSuccess; the caller still owns input
  ## consumption (PlaceInMachine :2492-2495).
  result = machine.checkLoad(input, rules)
  if result.status == machineUseSuccess:
    let rule = result.rule.get
    machine.applyRule(rule, rule.directOutput.get, input)

proc minutesElapsed*(machine: var MachineState, minutes: int) =
  ## Object.minutesElapsed (Object.cs:4936-4981). Only a machine holding an
  ## object ticks; all three machines have OnlyCompleteOvernight = false, so a
  ## zero timer becomes ready on the same tick (:4954-4961). The timer floors
  ## at 0 and the ready flag stays set for later ticks.
  if machine.heldObject.isNone:
    return
  machine.minutesUntilReady -= minutes
  if machine.minutesUntilReady <= 0:
    machine.minutesUntilReady = 0
    machine.readyForHarvest = true

proc passTimeForObjects*(machines: var seq[MachineState], minutes: int) =
  ## GameLocation.passTimeForObjects (GameLocation.cs:13647-13659): every
  ## object in the location gets Object.minutesElapsed(minutes). The ten-minute
  ## clock tick passes 10 (GameLocation.cs:13676); the overnight pass uses the
  ## minutes until 6am (Game1.cs:7791, :7906).
  for machine in machines.mitems:
    machine.minutesElapsed(minutes)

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
  result.item = some(item)

proc collectMachine*(machine: var MachineState,
                     inventory: var Inventory): Option[ItemStack] =
  ## Bool-style convenience used by callers that only need the item; the
  ## interaction layer should use collectMachineOutput for the typed status.
  collectMachineOutput(machine, inventory).item
