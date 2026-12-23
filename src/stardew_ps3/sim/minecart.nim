## Minecart transport networks, kept pure so the host and the tests share it.
##
## Data/Minecarts rows are loaded by DataLoader.Minecarts
## (DataLoader.cs:355-359) and consumed by GameLocation.ShowMineCartMenu /
## MinecartWarp (GameLocation.cs:10240-10338). Every map that has a minecart
## passes its own network id and the id of the destination to leave out, so
## the cart you stand at never lists itself:
##   Mountain.cs:83  ShowMineCartMenu("Default", "Quarry")
##   BusStop.cs:76   ShowMineCartMenu("Default", "Bus")
##   Town.cs:329     ShowMineCartMenu("Default", "Town")
##   Mine.json tile  MinecartTransport Default Mines
##
## Conditions are GameStateQuery strings. The port only implements the
## PLAYER_HAS_MAIL form used by Data/Minecarts; an unknown query is treated as
## unmet (fail closed) and documented instead of silently unlocking.

import std/[json, strutils, tables]

type
  MinecartDestination* = object
    id*: string
    displayName*: string      ## raw token, e.g. [LocalizedText ...:Quarry]
    condition*: string
    price*: int
    targetLocation*: string
    targetX*, targetY*: int
    targetDirection*: string

  MinecartNetwork* = object
    id*: string
    unlockCondition*: string
    lockedMessage*: string
    chooseDestinationMessage*: string
    buyTicketMessage*: string
    destinations*: seq[MinecartDestination]

  MinecartMenu* = object
    ## Runtime menu state. The host draws it through its existing notice line
    ## (documented deviation: vanilla uses a PagedResponses dialogue). It only
    ## owns the pad while open.
    open*: bool
    networkId*: string
    excludeId*: string
    options*: seq[MinecartDestination]
    cursor*: int
    justOpened*: bool

proc minecartDisplayName*(destination: MinecartDestination): string =
  ## The DisplayName token is resolved by the host with its string table. The
  ## id is the vanilla fallback when the token cannot be resolved
  ## (GameLocation.cs:10275), so the pure layer always has a readable label.
  if destination.id.len > 0: destination.id else: destination.displayName

proc parseMinecartDestination(node: JsonNode): MinecartDestination =
  result.id = node{"Id"}.getStr("")
  result.displayName = node{"DisplayName"}.getStr("")
  result.condition = node{"Condition"}.getStr("")
  result.price = node{"Price"}.getInt(0)
  result.targetLocation = node{"TargetLocation"}.getStr("")
  let tile = node{"TargetTile"}
  if tile.kind == JObject:
    result.targetX = tile{"X"}.getInt(0)
    result.targetY = tile{"Y"}.getInt(0)
  result.targetDirection = node{"TargetDirection"}.getStr("")

proc parseMinecartNetworks*(root: JsonNode): Table[string, MinecartNetwork] =
  ## One Data/Minecarts asset object, keyed by network id.
  result = initTable[string, MinecartNetwork]()
  if root.kind != JObject:
    return
  for id, node in root:
    if node.kind != JObject:
      continue
    var network = MinecartNetwork(id: id)
    network.unlockCondition = node{"UnlockCondition"}.getStr("")
    network.lockedMessage = node{"LockedMessage"}.getStr("")
    network.chooseDestinationMessage =
      node{"ChooseDestinationMessage"}.getStr("")
    network.buyTicketMessage = node{"BuyTicketMessage"}.getStr("")
    let destinations = node{"Destinations"}
    if destinations.kind == JArray:
      for entry in destinations:
        if entry.kind == JObject:
          network.destinations.add parseMinecartDestination(entry)
    result[id] = network

proc hasMail*(mail: openArray[string], flag: string): bool =
  for entry in mail:
    if entry == flag:
      return true
  false

proc gameStateQueryMet*(condition: string, mail: openArray[string],
                        worldStates: openArray[string] = []): bool =
  ## GameStateQuery.CheckConditions subset. Grammar handled:
  ##   PLAYER_HAS_MAIL [Host|Any] <flag> [Received]
  ## An empty condition is always true. Anything else fails closed.
  let parts = condition.splitWhitespace()
  if parts.len == 0:
    return true
  case parts[0]
  of "PLAYER_HAS_MAIL":
    var index = 1
    if index < parts.len and parts[index] in ["Host", "Any", "All"]:
      inc index
    if index >= parts.len:
      return false
    let flag = parts[index]
    # The trailing "Received" is the query's source selector; the port only
    # has the farmer's received mail list.
    if hasMail(mail, flag):
      return true
    # Some 1.6 checks name a NetWorldState id instead of a mail flag; the
    # caller passes those ids separately (NetWorldState.checkAnywhereForWorldStateID).
    return hasMail(worldStates, flag)
  else:
    false

proc networkUnlocked*(network: MinecartNetwork,
                       mail: openArray[string],
                       worldStates: openArray[string] = []): bool =
  gameStateQueryMet(network.unlockCondition, mail, worldStates)

proc destinationAvailable*(destination: MinecartDestination,
                           mail: openArray[string],
                           worldStates: openArray[string] = []): bool =
  gameStateQueryMet(destination.condition, mail, worldStates)

proc availableDestinations*(network: MinecartNetwork, excludeId: string,
                            mail: openArray[string],
                            worldStates: openArray[string] = []):
    seq[MinecartDestination] =
  ## GameLocation.ShowMineCartMenu's filter (:10259-10281): skip the excluded
  ## id, unmet conditions and duplicate ids (first one wins).
  result = @[]
  for destination in network.destinations:
    if destination.targetLocation.len == 0:
      continue
    if destination.id.len == 0:
      continue
    if cmpIgnoreCase(destination.id, excludeId) == 0:
      continue
    if not destinationAvailable(destination, mail, worldStates):
      continue
    var duplicate = false
    for existing in result:
      if cmpIgnoreCase(existing.id, destination.id) == 0:
        duplicate = true
        break
    if not duplicate:
      result.add destination

proc openMinecartMenu*(networkId, excludeId: string,
                       networks: Table[string, MinecartNetwork],
                       mail: openArray[string],
                       worldStates: openArray[string] = []):
    tuple[menu: MinecartMenu, opened: bool, locked: bool] =
  ## Builds the menu for one cart. `locked` is true when the network exists
  ## but its UnlockCondition fails; `opened` is false when there is nothing to
  ## ride to.
  result.menu = MinecartMenu(networkId: networkId, excludeId: excludeId)
  if not networks.hasKey(networkId):
    return
  let network = networks[networkId]
  if not networkUnlocked(network, mail, worldStates):
    result.locked = true
    return
  let options = availableDestinations(network, excludeId, mail, worldStates)
  if options.len == 0:
    return
  result.menu.options = options
  result.menu.cursor = 0
  result.menu.open = true
  result.menu.justOpened = true
  result.opened = true

proc moveMinecartCursor*(menu: var MinecartMenu, delta: int) =
  if menu.options.len == 0:
    menu.cursor = 0
    return
  menu.cursor = (menu.cursor + delta) mod menu.options.len
  if menu.cursor < 0:
    menu.cursor += menu.options.len

proc selectedDestination*(menu: MinecartMenu): int =
  ## Index into menu.options, or -1 when closed/empty.
  if not menu.open or menu.cursor < 0 or menu.cursor >= menu.options.len:
    return -1
  menu.cursor

proc closeMinecartMenu*(menu: var MinecartMenu) =
  menu.open = false
  menu.options = @[]
  menu.cursor = 0
  menu.justOpened = false
