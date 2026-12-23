## Parsing for the vanilla Action property stored on Buildings map tiles.
## This remains pure so action syntax and locked-door timing can be tested on
## the host without importing the PS3 entry point.

import std/[strutils]

type
  MapActionKind* = enum
    mapActionNone
    mapActionWarp
    mapActionLockedDoorWarp
    mapActionOpenShop
    mapActionMailbox
    ## Door tiles (ScienceHouse "Door", "Door Maru"): vanilla opens/closes the
    ## door sprite; the port already treats the Doors property as walkable.
    mapActionDoor
    ## Interior interaction tiles that open a menu:
    ##   Tailoring / DyePot   HaleyHouse (GameLocation.cs:9194-9219)
    ##   Forge                Volcano Caldera anvil / MiniForge object
    ##                        (GameLocation.cs:9006-9009, Caldera.cs:133-136,
    ##                        Object.cs:3958-3965)
    ##   Blacksmith           Clint's counter (GameLocation.cs:9896-9898)
    ##   Gunther              ArchaeologyHouse desk (LibraryMuseum.cs:238-252)
    ##   SpecialOrders        orders board (GameLocation.cs:9044-9052)
    mapActionTailoring
    mapActionDyePot
    mapActionForge
    mapActionBlacksmith
    mapActionGunther
    mapActionSpecialOrders
    ## MagicWarp <location> <x> <y> [mail] (TouchAction, GameLocation.cs:3670-3685).
    mapActionMagicWarp
    ## Town's Community Center door (GameLocation.cs:9484-9494).
    mapActionCommunityCenter
    ## Town's manhole (GameLocation.cs:10029-10044).
    mapActionEnterSewer
    ## WizardHouse hatch down to the basement (GameLocation.cs:10014-10027).
    mapActionWizardHatch
    ## JojaMart's membership counter (JojaMart.checkAction, JojaMart.cs:61-141).
    mapActionJoinJoja
    ## JojaMart's shop counter (GameLocation.performAction "JojaShop",
    ## GameLocation.cs:9251-9253).
    mapActionJojaShop
    ## Ginger Island interaction tiles (wave 8). The host decides how much of
    ## each is playable; the parser only names them so they never fall into the
    ## generic "Unavailable" branch.
    mapActionParrot          ## Island_Hut walnut hint (IslandHut.cs:61-280)
    mapActionBananaShrine    ## IslandEast/IslandSecret shrine (IslandEast.cs:161)
    mapActionGourmand        ## IslandFarmCave requests (IslandFarmCave.cs:431)
    mapActionFieldOfficeSurvey
    mapActionFieldOfficeDesk
    mapActionCrystal         ## IslandWestCave1 crystal notes
    mapActionCrystalActivate ## Simon's puzzle start
    mapActionResortSign      ## IslandSouth resort toggle (IslandSouth.cs:738)
    mapActionFarmObelisk     ## Island_W_Obelisk teleport home
    mapActionBoatTunnel      ## FishShop's Willy boat tile
    mapActionLeaveIsland     ## IslandSouth dock TouchAction
    ## Skull Cavern entrance (SkullCave Buildings Action "SkullDoor",
    ## GameLocation.cs:9388-9408): key/unlock gate then Game1.enterMine(121).
    mapActionSkullDoor
    ## Desert bus return (Desert Back TouchAction "DesertBus",
    ## Desert.cs:410-427): ride back to BusStop.
    mapActionDesertBus
    mapActionUnsupported
    ## Wave 12. Appended after the catch-all so every existing ordinal is
    ## unchanged. The bath house locker doors are Warp-shaped but carry a
    ## gender gate (GameLocation.cs:9514-9565); Forest's mastery door is a
    ## plain action (GameLocation.cs:8801-8815).
    mapActionWarpMensLocker
    mapActionWarpWomensLocker
    mapActionMasteryRoom
    ## Wave 13. Appended after every wave-12 ordinal so old values never move.
    ## Casino tiles (GameLocation.cs:9929-9975, :12267-12498) and the bath
    ## house's TouchAction tiles (GameLocation.cs:3806-3844, :4002-4021).
    mapActionClubSlots
    mapActionClubShop
    mapActionClubCards
    mapActionBuyQiCoins
    mapActionQiCoins
    mapActionClubSeller
    mapActionClubComputer
    mapActionMessage
    mapActionPoolEntrance
    mapActionChangeIntoSwimsuit
    mapActionChangeOutOfSwimsuit
    mapActionMensLocker
    mapActionWomensLocker
    ## Mastery Cave pedestals (GameLocation.cs:8769-8798): the centre stone
    ## opens the overview and the five skill pedestals open one reward track.
    mapActionMasteryPedestal
    mapActionMasteryTrack
    ## Wave 15. Appended after every wave-13 ordinal. MinecartTransport is the
    ## Data/Minecarts menu (GameLocation.cs:10240-10321); Mine.json tiles carry
    ## "MinecartTransport Default Mines". FixRaccoonStump is Forest's stump
    ## action (Forest.cs:878-900).
    mapActionMinecart
    mapActionFixRaccoonStump
    ## Wave 16. Town's bulletin board (GameLocation.cs:9810-9811):
    ##   "Billboard 1" -> the calendar page,
    ##   "Billboard 3" -> the daily "Help Wanted" quest page.
    mapActionBillboard

  MapAction* = object
    kind*: MapActionKind
    name*: string
    targetName*: string   ## warp destination or shop stock hint (e.g. "General")
    targetX*, targetY*: int
    openTime*, closeTime*: int
    npcName*: string
    minFriendship*: int
    ## OpenShop carries an explicit Data/Shops id plus an optional owner-facing
    ## direction and counter area (GameLocation.cs:9086-9134).
    shopId*: string
    direction*: string
    shopAreaX*, shopAreaY*, shopAreaW*, shopAreaH*: int
    ## MagicWarp's optional fourth argument: the mail flag that must be in
    ## mailReceived for the warp to fire (GameLocation.cs:3676-3680).
    mailRequired*: string
    ## MinecartTransport's second word: the destination id the cart omits so
    ## the menu never offers where the player already stands
    ## (GameLocation.ShowMineCartMenu excludeDestinationId, :10253).
    excludeDestination*: string

proc parseIntAt(parts: seq[string], index: int, value: var int): bool =
  if index >= parts.len:
    return false
  try:
    value = parseInt(parts[index])
    true
  except ValueError:
    false

proc parseMapAction*(value: string): MapAction =
  let parts = value.splitWhitespace
  if parts.len == 0:
    return MapAction(kind: mapActionNone)

  result.name = parts[0]
  # Optional time windows default to "no gate"; LockedDoorWarp and OpenShop
  # overwrite them when the action carries times.
  result.openTime = -1
  result.closeTime = -1
  case result.name
  of "Warp":
    if parts.len < 4 or
       not parseIntAt(parts, 1, result.targetX) or
       not parseIntAt(parts, 2, result.targetY):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    result.kind = mapActionWarp
    result.targetName = parts[3]
  of "LockedDoorWarp":
    if parts.len < 6 or
       not parseIntAt(parts, 1, result.targetX) or
       not parseIntAt(parts, 2, result.targetY) or
       not parseIntAt(parts, 4, result.openTime) or
       not parseIntAt(parts, 5, result.closeTime):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    result.kind = mapActionLockedDoorWarp
    result.targetName = parts[3]
    if parts.len > 6:
      result.npcName = parts[6]
    if parts.len > 7 and not parseIntAt(parts, 7, result.minFriendship):
      return MapAction(kind: mapActionUnsupported, name: result.name)
  of "Buy":
    # GameLocation.performAction treats the second word as a stock hint
    # ("General", "Bookseller", "QiCoins", ...). The shop id itself is chosen
    # by the owning location at runtime, so keep the hint verbatim.
    result.kind = mapActionOpenShop
    if parts.len > 1:
      result.targetName = parts[1]
  of "OpenShop":
    # OpenShop <shopId> [direction] [openTime] [closeTime] [x y w h]
    # (GameLocation.cs:9086-9134). Missing optional args keep their sentinel.
    result.kind = mapActionOpenShop
    result.openTime = -1
    result.closeTime = -1
    result.shopAreaX = -1
    result.shopAreaY = -1
    result.shopAreaW = -1
    result.shopAreaH = -1
    if parts.len < 2:
      return MapAction(kind: mapActionUnsupported, name: result.name)
    result.shopId = parts[1]
    result.targetName = parts[1]
    if parts.len > 2:
      result.direction = parts[2]
    if parts.len > 3 and not parseIntAt(parts, 3, result.openTime):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    if parts.len > 4 and not parseIntAt(parts, 4, result.closeTime):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    if parts.len > 5:
      if parts.len < 9 or
         not parseIntAt(parts, 5, result.shopAreaX) or
         not parseIntAt(parts, 6, result.shopAreaY) or
         not parseIntAt(parts, 7, result.shopAreaW) or
         not parseIntAt(parts, 8, result.shopAreaH):
        return MapAction(kind: mapActionUnsupported, name: result.name)
  of "Bookseller", "IceCreamStand":
    # Location-owned shop actions: the id is implied by the action name
    # (GameLocation.cs:8751-8768, :9257-9262).
    result.kind = mapActionOpenShop
    result.targetName = result.name
  of "Mailbox":
    # Buildings.Action on the farm's mailbox (Buildings.json Default_Mailbox).
    # GameLocation.mailbox opens the next queued letter (GameLocation.cs:10570).
    result.kind = mapActionMailbox
  of "WarpCommunityCenter":
    # GameLocation.cs:9484-9494: only opens after ccDoorUnlock/JojaMember.
    result.kind = mapActionCommunityCenter
  of "EnterSewer":
    # GameLocation.cs:10029-10044: OpenedSewer, else the rusty key.
    result.kind = mapActionEnterSewer
  of "WizardHatch":
    # GameLocation.cs:10014-10027: 1000 friendship points with the Wizard.
    result.kind = mapActionWizardHatch
  of "JoinJoja":
    # JojaMart.checkAction matches the Buildings Action property
    # (JojaMart.cs:63); the dialogue branch is JojaMart.cs:64-141.
    result.kind = mapActionJoinJoja
  of "JojaShop":
    # GameLocation.performAction opens Data/Shops "Joja"
    # (GameLocation.cs:9251-9253).
    result.kind = mapActionJojaShop
  of "MagicWarp":
    # MagicWarp <location> <x> <y> [mail] in both Action and TouchAction
    # (GameLocation.cs:3670-3685).
    if parts.len < 4 or
       not parseIntAt(parts, 2, result.targetX) or
       not parseIntAt(parts, 3, result.targetY):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    result.kind = mapActionMagicWarp
    result.targetName = parts[1]
    if parts.len > 4:
      result.mailRequired = parts[4]
  of "Door":
    # Door [npc ...]: the tile is an interior door. The port only needs the
    # recognition (walkability comes from the map Doors property).
    result.kind = mapActionDoor
    if parts.len > 1:
      result.npcName = parts[1]
  of "Tailoring":
    # HaleyHouse sewing machine (GameLocation.cs:9194-9202). The event and
    # clothing gates are host state, not action syntax.
    result.kind = mapActionTailoring
  of "DyePot":
    # HaleyHouse dye pots (GameLocation.cs:9204-9219).
    result.kind = mapActionDyePot
  of "Forge":
    # Caldera anvil / MiniForge (GameLocation.cs:9006-9009).
    result.kind = mapActionForge
  of "Blacksmith":
    # Clint's counter (GameLocation.cs:9896-9898); the shop/upgrade/geode
    # choice is a host decision.
    result.kind = mapActionBlacksmith
  of "Gunther":
    # ArchaeologyHouse desk (LibraryMuseum.cs:238-252).
    result.kind = mapActionGunther
  of "SpecialOrders":
    # Orders board (GameLocation.cs:9044-9052); Qi's board shares the parser
    # and the host picks the board page.
    result.kind = mapActionSpecialOrders
  of "Parrot":
    result.kind = mapActionParrot
  of "BananaShrine":
    result.kind = mapActionBananaShrine
  of "Gourmand":
    result.kind = mapActionGourmand
  of "FieldOfficeSurvey":
    result.kind = mapActionFieldOfficeSurvey
  of "FieldOfficeDesk":
    result.kind = mapActionFieldOfficeDesk
  of "Crystal":
    result.kind = mapActionCrystal
    if parts.len > 1:
      result.targetName = parts[1]
  of "CrystalCaveActivate":
    result.kind = mapActionCrystalActivate
  of "ResortSign":
    result.kind = mapActionResortSign
  of "FarmObelisk":
    result.kind = mapActionFarmObelisk
  of "WarpBoatTunnel":
    result.kind = mapActionBoatTunnel
  of "WarpMensLocker", "WarpWomensLocker":
    # Same "x y target" layout as Warp (GameLocation.cs:9514-9565). The gender
    # gate is applied by the host, not here.
    if parts.len < 4 or
       not parseIntAt(parts, 1, result.targetX) or
       not parseIntAt(parts, 2, result.targetY):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    result.kind =
      if result.name == "WarpMensLocker": mapActionWarpMensLocker
      else: mapActionWarpWomensLocker
    result.targetName = parts[3]
  of "MasteryRoom":
    # Forest's mastery door (GameLocation.cs:8801-8815).
    result.kind = mapActionMasteryRoom
  of "ClubSlots":
    # GameLocation.cs:9929-9931 opens the Slots minigame.
    result.kind = mapActionClubSlots
  of "ClubShop":
    # GameLocation.cs:9932-9934 opens Data/Shops "Casino".
    result.kind = mapActionClubShop
  of "ClubCards", "BlackJack":
    # GameLocation.cs:9935-9954: "ClubCards 1000" is the high-stakes table,
    # the bare action the normal one. The stake rides in targetName.
    result.kind = mapActionClubCards
    if parts.len > 1:
      result.targetName = parts[1]
  of "BuyQiCoins":
    # GameLocation.cs:9303-9305 / :12267-12278: 100 club coins for 1000g.
    result.kind = mapActionBuyQiCoins
  of "QiCoins":
    # GameLocation.cs:9955-9964: balance line, or the 10-coin starter
    # purchase when the wallet is empty (:12488-12498).
    result.kind = mapActionQiCoins
  of "ClubSeller":
    # GameLocation.cs:9969-9975 / :12254-12266: one rare item for 1,000,000g.
    result.kind = mapActionClubSeller
  of "ClubComputer", "FarmerFile":
    # GameLocation.cs:9965-9968 opens the farmer file page.
    result.kind = mapActionClubComputer
  of "Message":
    # Message "key" shows a Strings/Locations line. Keep the key verbatim
    # minus the surrounding quotes; the host resolves or displays it.
    result.kind = mapActionMessage
    if parts.len > 1:
      result.targetName = parts[1].strip(chars = {'"', '\''})
  of "MasteryCave_Pedestal":
    # Centre stone: MasteryTrackerMenu() with whichSkill == -1
    # (GameLocation.cs:8769-8773).
    result.kind = mapActionMasteryPedestal
  of "MasteryCave_Farming", "MasteryCave_Fishing", "MasteryCave_Foraging",
     "MasteryCave_Mining", "MasteryCave_Combat":
    # One pedestal per track (GameLocation.cs:8774-8798). The suffix names the
    # skill; the host maps it with masterySkillFromName.
    result.kind = mapActionMasteryTrack
    result.targetName = result.name["MasteryCave_".len .. ^1]
  of "SkullDoor":
    # GameLocation.cs:9388-9408.
    result.kind = mapActionSkullDoor
  of "MinecartTransport":
    # MinecartTransport <network> [exclude]: GameLocation.cs:10240-10321.
    result.kind = mapActionMinecart
    if parts.len > 1:
      result.targetName = parts[1]
    if parts.len > 2:
      result.excludeDestination = parts[2]
  of "FixRaccoonStump":
    # Forest.cs:878-900; the seed count and world state are host decisions.
    result.kind = mapActionFixRaccoonStump
  of "Billboard":
    # GameLocation.cs:9810-9811: new Billboard(ArgUtility.Get(action, 1) ==
    # "3"). The argument selects the daily-quest page; the bare "Billboard 1"
    # is the calendar. Keep the raw argument so the host can decide.
    result.kind = mapActionBillboard
    result.targetName = if parts.len > 1: parts[1] else: "1"
  else:
    result.kind = mapActionUnsupported

proc parseTouchAction*(value: string): MapAction =
  ## TouchAction.Warp is not the same layout as Buildings.Action.Warp:
  ## GameLocation.performTouchAction expects "Warp <location> <x> <y>".
  ## Keep the parsers separate so a map action can never silently warp to an
  ## argument interpreted in the wrong position.
  let parts = value.splitWhitespace
  if parts.len == 0:
    return MapAction(kind: mapActionNone)
  result.name = parts[0]
  if result.name == "MagicWarp":
    # TouchAction MagicWarp <location> <x> <y> [mail]
    # (GameLocation.cs:3670-3685).
    if parts.len < 4 or
       not parseIntAt(parts, 2, result.targetX) or
       not parseIntAt(parts, 3, result.targetY):
      return MapAction(kind: mapActionUnsupported, name: result.name)
    result.kind = mapActionMagicWarp
    result.targetName = parts[1]
    if parts.len > 4:
      result.mailRequired = parts[4]
    return
  if result.name == "LeaveIsland":
    # IslandSouth dock (IslandSouth.cs:749-760): the vanilla path asks a yes/no
    # question and runs the departure event; the host handles the warp.
    result.kind = mapActionLeaveIsland
    return
  if result.name == "DesertBus":
    # Desert.cs:410-427: vanilla asks "return to the valley?"; the host skips
    # the prompt like LeaveIsland and warps straight back to BusStop.
    result.kind = mapActionDesertBus
    return
  if result.name == "PoolEntrance":
    # GameLocation.cs:3817-3843: dive into / climb out of the bath house pool.
    result.kind = mapActionPoolEntrance
    return
  if result.name == "ChangeIntoSwimsuit":
    # GameLocation.cs:4010-4015.
    result.kind = mapActionChangeIntoSwimsuit
    return
  if result.name == "ChangeOutOfSwimsuit":
    # GameLocation.cs:4016-4021.
    result.kind = mapActionChangeOutOfSwimsuit
    return
  if result.name == "MensLocker":
    # GameLocation.cs:4002-4009: wrong-gender bump on the pool exit tiles.
    result.kind = mapActionMensLocker
    return
  if result.name == "WomensLocker":
    # GameLocation.cs:3806-3816.
    result.kind = mapActionWomensLocker
    return
  if result.name != "Warp" or parts.len < 4 or
     not parseIntAt(parts, 2, result.targetX) or
     not parseIntAt(parts, 3, result.targetY):
    return MapAction(kind: mapActionUnsupported, name: result.name)
  result.kind = mapActionWarp
  result.targetName = parts[1]

proc isOpen*(action: MapAction, timeOfDay: int): bool =
  ## LockedDoorWarp uses open <= time < close (GameLocation.lockedDoorWarp).
  ## OpenShop applies the same half-open window only when a time was given
  ## (GameLocation.cs:9105-9109); other action kinds are always open here.
  case action.kind
  of mapActionLockedDoorWarp:
    timeOfDay >= action.openTime and timeOfDay < action.closeTime
  of mapActionOpenShop:
    (action.openTime < 0 or timeOfDay >= action.openTime) and
      (action.closeTime < 0 or timeOfDay < action.closeTime)
  else:
    true

proc clockLabel*(timeOfDay: int): string =
  let hour24 = timeOfDay div 100
  let minute = timeOfDay mod 100
  let hour12 = if hour24 mod 12 == 0: 12 else: hour24 mod 12
  let suffix = if hour24 < 12: "am" else: "pm"
  $hour12 & ":" & (if minute < 10: "0" else: "") & $minute & suffix
