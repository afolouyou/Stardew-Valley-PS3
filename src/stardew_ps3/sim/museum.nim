## Pure museum state and donation/reward rules.
##
## Vanilla keeps the donated pieces in Game1.netWorldState.MuseumPieces, a
## NetVector2Dictionary<string, NetString> exposed through
## LibraryMuseum.museumPieces (LibraryMuseum.cs:47-50). Each key is a tile in
## the donation grid and each value is the unqualified Object item id. This
## module owns that value type plus the donation and reward rules; the save
## layer maps it to/from the ArchaeologyHouse GameLocation and the host owns
## the menu.
##
## Donation eligibility mirrors LibraryMuseum.IsItemSuitableForDonation
## (LibraryMuseum.cs:91-116): an Object that is not tagged
## `not_museum_donatable`, has not been donated yet, and either carries
## `museum_donatable`/`item_type_arch` or is a mineral. The port derives the
## two type tags from Data/Objects' Type field because the asset dump does not
## emit the runtime base tags.
##
## Rewards come from Data/MuseumRewards (LibraryMuseum.cs:263-305). The table
## itself lives in content/museum_data; this module only evaluates a reward
## definition against the current donation state. No presentation, platform
## or save dependency.

import std/[algorithm, sets, strutils, tables]

const
  ## Grid bounds from LibraryMuseum.getMuseumDonationBounds
  ## (LibraryMuseum.cs:552-555): Rectangle(26, 5, 22, 13), inclusive on both
  ## ends in vanilla's loop at :558-569.
  MuseumGridX* = 26
  MuseumGridY* = 5
  MuseumGridWidth* = 22
  MuseumGridHeight* = 13
  ## LibraryMuseum.totalNotes (LibraryMuseum.cs:11).
  MuseumTotalNotes* = 21

type
  MuseumRequirement* = object
    ## MuseumDonationRequirement: a context tag and the number of donated
    ## pieces that must carry it. An empty tag with count -1 means "every
    ## artifact" (LibraryMuseum.cs:522-534).
    tag*: string
    count*: int

  MuseumRewardDef* = object
    ## One Data/MuseumRewards row (MuseumRewards in StardewValley.GameData).
    id*: string
    requirements*: seq[MuseumRequirement]
    rewardItemId*: string
    rewardItemCount*: int
    rewardItemIsSpecial*: bool
    rewardItemIsRecipe*: bool
    flagOnCompletion*: bool
    rewardActions*: seq[string]

  MuseumState* = object
    ## Typed view of LibraryMuseum's saved pieces plus the world-level lost
    ## book counter. Tile keys are (x, y) in the museum map.
    pieces*: Table[(int, int), string]
    lostBooksFound*: int

  MuseumDonation* = object
    accepted*: bool
    tileX*, tileY*: int
    itemId*: string
    totalDonated*: int

proc initMuseumState*(): MuseumState =
  MuseumState(pieces: initTable[(int, int), string]())

proc cloneMuseum*(state: MuseumState): MuseumState =
  ## Deep copy for SaveDocument.initialState: Table assignment shares the
  ## backing store, so an in-place donation would corrupt the baseline.
  result.lostBooksFound = state.lostBooksFound
  result.pieces = initTable[(int, int), string]()
  for tile, itemId in state.pieces:
    result.pieces[tile] = itemId

proc sortedPieces*(state: MuseumState): seq[tuple[x, y: int, itemId: string]] =
  ## Stable row-major order for menus and tests.
  for tile, itemId in state.pieces:
    result.add (tile[0], tile[1], itemId)
  result.sort(proc(a, b: tuple[x, y: int, itemId: string]): int =
    if a.y != b.y: cmp(a.y, b.y) else: cmp(a.x, b.x))

proc inDonationBounds*(x, y: int): bool =
  x >= MuseumGridX and x < MuseumGridX + MuseumGridWidth and
    y >= MuseumGridY and y < MuseumGridY + MuseumGridHeight

proc hasDonated*(state: MuseumState, itemId: string): bool =
  ## LibraryMuseum.HasDonatedArtifact (LibraryMuseum.cs:68-84), unqualified.
  for _, donated in state.pieces:
    if donated == itemId:
      return true
  false

proc isTileSuitable*(state: MuseumState, x, y: int): bool =
  ## LibraryMuseum.isTileSuitableForMuseumPiece (LibraryMuseum.cs:470-480)
  ## combined with the donation grid: inside the bounds and not occupied.
  inDonationBounds(x, y) and not state.pieces.hasKey((x, y))

proc freeDonationSpot*(state: MuseumState): tuple[x, y: int] =
  ## LibraryMuseum.getFreeDonationSpot (LibraryMuseum.cs:557-570): first free
  ## tile scanning x outer, y inner.
  for x in MuseumGridX ..< MuseumGridX + MuseumGridWidth:
    for y in MuseumGridY ..< MuseumGridY + MuseumGridHeight:
      if state.isTileSuitable(x, y):
        return (x, y)
  (MuseumGridX, MuseumGridY)

proc placePiece*(state: var MuseumState, itemId: string, x = -1,
                 y = -1): bool =
  ## Adds one donated piece. An explicit tile must be suitable; -1 lets the
  ## museum pick the first free spot. A repeated item id is refused because
  ## the donation rule already excludes it.
  if itemId.len == 0 or state.hasDonated(itemId):
    return false
  var tile = (x, y)
  if x < 0 or y < 0:
    tile = state.freeDonationSpot()
  elif not state.isTileSuitable(x, y):
    return false
  if not state.isTileSuitable(tile[0], tile[1]):
    return false
  state.pieces[tile] = itemId
  true

proc removePiece*(state: var MuseumState, x, y: int): string =
  ## Rearranging takes a piece back off the wall (MuseumMenu.cs:263-273).
  result = state.pieces.getOrDefault((x, y))
  state.pieces.del((x, y))

proc baseItemTags*(itemId: string, kind: string,
                   contextTags: seq[string]): seq[string] =
  ## ItemContextTagManager's base tags for an Object, limited to the ones the
  ## museum reads: `id_o_<id>` plus the type tag. Data/Objects' own
  ## ContextTags follow. Type strings are Object's internal type field
  ## ("Arch", "Minerals", ...), not the qualified item type id.
  result.add("id_o_" & itemId)
  case kind
  of "Arch": result.add "item_type_arch"
  of "Minerals": result.add "item_type_minerals"
  else: discard
  for tag in contextTags:
    result.add tag

proc isDonatable*(itemId: string, kind: string, contextTags: seq[string],
                  alreadyDonated: bool): bool =
  ## LibraryMuseum.IsItemSuitableForDonation (LibraryMuseum.cs:91-116).
  if itemId.len == 0 or alreadyDonated:
    return false
  if "not_museum_donatable" in contextTags:
    return false
  let tags = baseItemTags(itemId, kind, contextTags)
  if "museum_donatable" in tags or "item_type_arch" in tags:
    return true
  "item_type_minerals" in tags

proc donate*(state: var MuseumState, itemId: string, kind: string,
             contextTags: seq[string]): MuseumDonation =
  ## One donation from the menu: eligibility then placement.
  result.itemId = itemId
  if not isDonatable(itemId, kind, contextTags, state.hasDonated(itemId)):
    return
  let spot = state.freeDonationSpot()
  if not state.placePiece(itemId):
    return
  result.accepted = true
  result.tileX = spot.x
  result.tileY = spot.y
  result.totalDonated = state.pieces.len

proc countByTag*(state: MuseumState,
                 itemTags: Table[string, seq[string]]): Table[string, int] =
  ## LibraryMuseum.GetDonatedByContextTag (LibraryMuseum.cs:484-510). The
  ## empty tag counts every donated piece because it matches all of them.
  result = initTable[string, int]()
  result[""] = state.pieces.len
  for _, itemId in state.pieces:
    let tags = itemTags.getOrDefault(itemId)
    for tag in tags:
      result[tag] = result.getOrDefault(tag, 0) + 1

proc rewardItemKey*(itemId: string, stack: int): string =
  ## LibraryMuseum.getRewardItemKey (LibraryMuseum.cs:230-233) over
  ## Utility.getStandardDescriptionFromItem(item, 1, '_') (Utility.cs:3838-
   ## 3940). The prefix is the qualified type id mapped to its legacy letter:
  ## (O) -> O, (BC) -> BO, (F) -> F, (B) -> B, (H) -> H, (W) -> W, (S)/(P) ->
  ## C. Rings use R and recipes BL, but museum rewards are none of those.
  var prefix = ""
  if itemId.startsWith("(BC)"):
    prefix = "BO"
  elif itemId.startsWith("(O)"):
    prefix = "O"
  elif itemId.startsWith("(F)"):
    prefix = "F"
  elif itemId.startsWith("(B)"):
    prefix = "B"
  elif itemId.startsWith("(H)"):
    prefix = "H"
  elif itemId.startsWith("(W)"):
    prefix = "W"
  elif itemId.startsWith("(S)") or itemId.startsWith("(P)"):
    prefix = "C"
  var bare = itemId
  if itemId.len > 2 and itemId[0] == '(':
    let close = itemId.find(')')
    if close >= 0 and close + 1 < itemId.len:
      bare = itemId[close + 1 .. ^1]
  "museumCollectedReward" & prefix & "_" & bare & "_" & $stack

proc hasMail*(mail: seq[string], id: string): bool =
  for entry in mail:
    if entry == id:
      return true
  false

proc rewardReady*(def: MuseumRewardDef, state: MuseumState,
                  itemTags: Table[string, seq[string]],
                  mail: seq[string], totalArtifacts: int): bool =
  ## LibraryMuseum.CanCollectReward (LibraryMuseum.cs:512-550) without the
  ## multiplayer-only special-item checks: the completion flag and every
  ## target context tag count.
  if def.flagOnCompletion and hasMail(mail, def.id):
    return false
  let counts = countByTag(state, itemTags)
  for requirement in def.requirements:
    if requirement.tag.len == 0 and requirement.count == -1:
      if counts.getOrDefault("") < totalArtifacts:
        return false
    elif counts.getOrDefault(requirement.tag, 0) < requirement.count:
      return false
  if def.rewardItemId.len > 0 and
     hasMail(mail, rewardItemKey(def.rewardItemId, def.rewardItemCount)):
    return false
  true

proc pendingRewards*(defs: seq[MuseumRewardDef], state: MuseumState,
                     itemTags: Table[string, seq[string]],
                     mail: seq[string], totalArtifacts: int): seq[MuseumRewardDef] =
  ## LibraryMuseum.getRewardsForPlayer (LibraryMuseum.cs:263-292), in data
  ## order. The caller grants them; this proc never mutates.
  for def in defs:
    if rewardReady(def, state, itemTags, mail, totalArtifacts):
      result.add def

proc donatedItems*(state: MuseumState): HashSet[string] =
  ## The set the Collections tab marks as donated.
  result = initHashSet[string]()
  for _, itemId in state.pieces:
    result.incl itemId
