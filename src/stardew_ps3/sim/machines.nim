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
## Rule data comes from the 1.6.15 install's `Data/Machines`, rows "(BC)13"
## (Furnace) and "(BC)12" (Keg). tools/assetdump does not emit
## machines.json yet, so the table below is transcribed read-only from that
## asset. Only triggers with an explicit `RequiredItemId`, `RequiredCount` and
## no `Condition`/`RequiredTags` are modelled. Tag/category triggers and
## `FLAVORED_ITEM` outputs (Keg juice/wine, the whole Preserves Jar set) need
## the preserve-item pipeline (ColoredObject colour, preservedParentSheetIndex,
## doubled price) and are deliberately absent instead of guessed.
##
## Placement sprites/flags come from Data/BigCraftables rows "12", "13" and
## "15" (name, price 50, SpriteIndex equal to the id, Fragility 0,
## CanBePlacedOutdoors/Indoors true, IsLamp false); the runtime save layer
## writes those into the Object node exactly like the big-craftable
## constructor does (Object.cs:860-879).

import std/[options, strutils]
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

  MachineRule* = object
    ## One Data/Machines output rule restricted to the fields this cut models.
    id*: string            ## MachineOutputRule.Id ("Default_CopperOre")
    inputItemId*: string   ## MachineOutputTriggerRule.RequiredItemId, qualified
    inputCount*: int       ## MachineOutputTriggerRule.RequiredCount
    outputItemId*: string  ## MachineItemOutput.Id, qualified
    outputStack*: int      ## MinStack when the rule pins it, else 1
    minutesUntilReady*: int ## MachineOutputRule.MinutesUntilReady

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
    ## output rule on success and on notEnoughItems, so the UX can name the
    ## required count without scanning Data/Machines again.
    status*: MachineUseStatus
    rule*: Option[MachineRule]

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

const
  FurnaceRules* = [
    MachineRule(id: "Default_CopperOre", inputItemId: "(O)378",
                inputCount: 5, outputItemId: "(O)334", outputStack: 1,
                minutesUntilReady: 30),
    MachineRule(id: "Default_IronOre", inputItemId: "(O)380",
                inputCount: 5, outputItemId: "(O)335", outputStack: 1,
                minutesUntilReady: 120),
    MachineRule(id: "Default_GoldOre", inputItemId: "(O)384",
                inputCount: 5, outputItemId: "(O)336", outputStack: 1,
                minutesUntilReady: 300),
    MachineRule(id: "Default_IridiumOre", inputItemId: "(O)386",
                inputCount: 5, outputItemId: "(O)337", outputStack: 1,
                minutesUntilReady: 480),
    MachineRule(id: "Default_Quartz", inputItemId: "(O)80",
                inputCount: 1, outputItemId: "(O)338", outputStack: 1,
                minutesUntilReady: 90),
    MachineRule(id: "Default_FireQuartz", inputItemId: "(O)82",
                inputCount: 1, outputItemId: "(O)338", outputStack: 3,
                minutesUntilReady: 90),
    MachineRule(id: "Default_Bouquet", inputItemId: "(O)458",
                inputCount: 1, outputItemId: "(O)277", outputStack: 1,
                minutesUntilReady: 10),
    MachineRule(id: "Default_RadioactiveOre", inputItemId: "(O)909",
                inputCount: 5, outputItemId: "(O)910", outputStack: 1,
                minutesUntilReady: 560)
  ]

  KegRules* = [
    MachineRule(id: "Default_Wheat", inputItemId: "(O)262",
                inputCount: 1, outputItemId: "(O)346", outputStack: 1,
                minutesUntilReady: 1750),
    MachineRule(id: "Default_Hops", inputItemId: "(O)304",
                inputCount: 1, outputItemId: "(O)303", outputStack: 1,
                minutesUntilReady: 2250),
    MachineRule(id: "Default_TeaLeaves", inputItemId: "(O)815",
                inputCount: 1, outputItemId: "(O)614", outputStack: 1,
                minutesUntilReady: 180),
    MachineRule(id: "Default_CoffeeBeans", inputItemId: "(O)433",
                inputCount: 5, outputItemId: "(O)395", outputStack: 1,
                minutesUntilReady: 120),
    MachineRule(id: "Default_Honey", inputItemId: "(O)340",
                inputCount: 1, outputItemId: "(O)459", outputStack: 1,
                minutesUntilReady: 600),
    MachineRule(id: "Default_Rice", inputItemId: "(O)423",
                inputCount: 1, outputItemId: "(O)419", outputStack: 2,
                minutesUntilReady: 600)
  ]

  ## Data/Machines "(BC)15" has only tag/condition triggers
  ## (Default_SturgeonRoe needs preserve_sheet_index_698; Default_Roe and the
  ## pickle/jelly rules resolve FLAVORED_ITEM outputs). None can be evaluated
  ## with the item data the port models yet, so the production table stays
  ## empty and the mechanics remain usable through MachineRule directly.
  PreservesJarRules*: array[0, MachineRule] = []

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

iterator machineRules*(kind: MachineKind): MachineRule =
  case kind
  of machineFurnace:
    for rule in FurnaceRules: yield rule
  of machineKeg:
    for rule in KegRules: yield rule
  of machinePreservesJar:
    for rule in PreservesJarRules: yield rule

proc findMachineRule*(kind: MachineKind, input: ItemStack): Option[MachineRule] =
  ## MachineDataUtility.CanApplyOutput (MachineDataUtility.cs:195-229): the
  ## first rule whose RequiredItemId matches and whose RequiredCount the input
  ## stack can cover. Rules are declared in Data/Machines order.
  for rule in machineRules(kind):
    if rule.inputItemId == input.qualifiedId and input.stack >= rule.inputCount:
      return some(rule)
  none(MachineRule)

proc outputItem*(rule: MachineRule): ItemStack =
  ## Fresh output stack. Data/Objects fields (name/price/edibility) are applied
  ## by the caller through applyObjectData, exactly like other producers.
  var itemId = rule.outputItemId
  if itemId.startsWith("(O)"):
    itemId = itemId[3 .. ^1]
  initItemStack("Object", itemId, rule.outputStack)

proc isReady*(machine: MachineState): bool =
  ## CheckForActionOnMachine only acts when readyForHarvest is set
  ## (Object.cs:4596); updateWhenCurrentLocation also clears the flag if the
  ## held object disappeared (Object.cs:2634-2637).
  machine.readyForHarvest and machine.heldObject.isSome

proc applyRule(machine: var MachineState, rule: MachineRule, input: ItemStack) =
  ## State assignment shared by beginProcessing and loadIntoMachine:
  ## OutputMachine (:2544-2616) writes the held item, the timer and the last
  ## rule/input bookkeeping.
  machine.heldObject = some(rule.outputItem())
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
  if machine.heldObject.isSome:
    return false
  if input.qualifiedId != rule.inputItemId or input.stack < rule.inputCount:
    return false
  machine.applyRule(rule, input)
  true

proc checkLoad*(machine: MachineState, input: ItemStack): MachineLoadResult =
  ## Non-mutating probe of the "place item in machine" action, matching
  ## performObjectDropInAction's probe path (:2003-2075) and
  ## MachineDataUtility.CanApplyOutput (:195-229):
  ##   - non-Object input is refused before any rule runs (:2009-2012);
  ##   - a held object blocks the drop with AllowLoadWhenFull = false;
  ##   - no rule with this RequiredItemId -> wrong item;
  ##   - a rule matches but RequiredCount > stack -> not enough items.
  if machine.heldObject.isSome:
    return MachineLoadResult(status: machineUseBusy)
  if input.itemType != "Object":
    return MachineLoadResult(status: machineUseWrongItem)
  var matched = none(MachineRule)
  for rule in machineRules(machine.kind):
    if rule.inputItemId != input.qualifiedId:
      continue
    if matched.isNone:
      matched = some(rule)
    if input.stack >= rule.inputCount:
      return MachineLoadResult(status: machineUseSuccess, rule: some(rule))
  if matched.isSome:
    MachineLoadResult(status: machineUseNotEnoughItems, rule: matched)
  else:
    MachineLoadResult(status: machineUseWrongItem)

proc loadIntoMachine*(machine: var MachineState,
                      input: ItemStack): MachineLoadResult =
  ## Typed "place item in machine" entry point for the interaction layer.
  ## Only mutates on machineUseSuccess; the caller still owns input
  ## consumption (PlaceInMachine :2492-2495).
  result = machine.checkLoad(input)
  if result.status == machineUseSuccess:
    machine.applyRule(result.rule.get, input)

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
