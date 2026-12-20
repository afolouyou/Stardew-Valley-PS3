## Night Market content rules, kept pure so the host and the tests share them.
##
## Vanilla anchors (Stardew Valley 1.6.15):
##   Submarine.cs:14        submergeTime = 20000 ms
##   Submarine.cs:94-108    Buildings tile 217 action (submerge/ascend prompts)
##   Submarine.cs:119-134   ticket costs 1000g and locks the world submarine
##   Submarine.cs:185-188   canFishHere only when the curtain is fully open
##   Submarine.cs:222-379   curtain/timer state machine
##   MermaidHouse.cs:95-115 clam tiles 56..60 on the "mermaid_tiles" sheet
##   MermaidHouse.cs:126    clam tones only play after 68 s of show
##   MermaidHouse.cs:132-192 tone pitches 300/600/800/1000/1200
##   MermaidHouse.cs:213   puzzle is the last five tones 0,4,3,1,2
##   MermaidHouse.cs:608-609 pearl rewards (O)797 once, mail "gotPearl"
##   BeachNightMarket.cs:37 painting mail key
##   BeachNightMarket.cs:125-150 warper 250g, painting 1200g
##   BeachNightMarket.cs:219 free gift (O)395
##
## This module never touches the save or the renderer; the host applies the
## results to the farmer and the inventory.

import std/[math, options, tables]
import ./calendar
import ./festival

const
  SubmergeTimeMs* = 20000        ## Submarine.cs:14
  SubmarineTicketPrice* = 1000   ## Submarine.cs:123-129
  CurtainStepPerMs* = 0.0002     ## Submarine.cs:270, :314

  MermaidShowGateMs* = 68000     ## MermaidHouse.cs:126
  MermaidPearlItemId* = "797"    ## (O)797, MermaidHouse.cs:608
  MermaidPearlMail* = "gotPearl" ## MermaidHouse.cs:609
  MermaidToneCount* = 5
  MermaidSequence* = [0, 4, 3, 1, 2] ## MermaidHouse.cs:213

  NightMarketPaintingPrice* = 1200 ## BeachNightMarket.cs:143-148
  NightMarketWarperPrice* = 250     ## BeachNightMarket.cs:125-131
  NightMarketWarperItemId* = "688"  ## (O)688, BeachNightMarket.cs:133
  NightMarketGiftItemId* = "395"    ## (O)395, BeachNightMarket.cs:219
  NightMarketShopOpenTime* = 1700   ## shops/painter/gift open at 5 pm

type
  SubmarineState* = object
    ## Mirrors Submarine's net fields plus the local-only timer values that
    ## drive the curtain (Submarine.cs:24-40).
    submerged*: bool
    ascending*: bool
    curtainOpenPercent*: float
    curtainMovement*: float
    submergeTimer*: float
    hasLitSubmergeLight*: bool
    hasLitAscendLight*: bool
    doneUntilReset*: bool
    localAscending*: bool

  SubmarineBoardResult* = enum
    sbBoarded, sbNoMoney, sbDone, sbAlreadySubmerged

  MermaidState* = object
    ## The show clock and the five-note clam history (MermaidHouse.cs:15-47).
    showElapsedMs*: float
    clamTones*: seq[int]
    pearlAwarded*: bool

  NightMarketState* = object
    ## Per-visit state. `locationKey` lets the host reset it on a location
    ## change exactly like GameLocation.resetLocalState.
    locationKey*: string
    submarine*: SubmarineState
    mermaid*: MermaidState
    freeGiftTaken*: bool

proc initSubmarineState*(): SubmarineState =
  SubmarineState(curtainOpenPercent: 0.0, curtainMovement: 0.0)

proc initMermaidState*(): MermaidState =
  MermaidState(showElapsedMs: 0.0, clamTones: @[], pearlAwarded: false)

proc initNightMarketState*(): NightMarketState =
  NightMarketState(submarine: initSubmarineState(),
                    mermaid: initMermaidState())

proc canFishSubmarine*(st: SubmarineState): bool =
  ## Submarine.cs:185-188.
  st.curtainOpenPercent >= 1.0

proc canBoardSubmarine*(st: SubmarineState, money: int64): bool =
  ## The ticket prompt only appears while the boat has not submerge-d.
  not st.submerged and not st.doneUntilReset and money >= SubmarineTicketPrice

proc boardSubmarine*(st: var SubmarineState, money: var int64):
    SubmarineBoardResult =
  ## Submarine.cs:119-134. The host owns the yes/no prompt; this applies the
  ## confirmed answer.
  if st.doneUntilReset:
    return sbDone
  if st.submerged:
    return sbAlreadySubmerged
  if money < int64(SubmarineTicketPrice):
    return sbNoMoney
  money -= int64(SubmarineTicketPrice)
  st.submerged = true
  sbBoarded

proc canAscendSubmarine*(st: SubmarineState): bool =
  ## Submarine.cs:100: the ascend prompt needs the timer finished and the
  ## curtain fully open.
  st.submerged and st.submergeTimer <= 0.0 and st.curtainOpenPercent >= 1.0

proc ascendSubmarine*(st: var SubmarineState): bool =
  if not st.canAscendSubmarine():
    return false
  st.ascending = true
  true

proc stepSubmarine*(st: var SubmarineState, dtMs: int) =
  ## Submarine.UpdateWhenCurrentLocation, Submarine.cs:222-379, restricted to
  ## the deterministic state machine (no particles or lighting).
  if dtMs <= 0:
    return
  if st.curtainMovement != 0.0:
    let before = st.curtainOpenPercent
    st.curtainOpenPercent = max(0.0, min(1.0,
      st.curtainOpenPercent + st.curtainMovement * float(dtMs)))
    if st.curtainOpenPercent >= 1.0 and before < 1.0:
      st.curtainMovement = 0.0
  if st.submerged and not st.hasLitSubmergeLight:
    st.hasLitSubmergeLight = true
    st.submergeTimer = SubmergeTimeMs.float
  if st.ascending and not st.hasLitAscendLight:
    st.hasLitAscendLight = true
    st.submergeTimer = 1.0
    st.curtainMovement = -CurtainStepPerMs
  if st.submergeTimer > 0.0:
    if st.ascending and not st.localAscending:
      st.localAscending = true
    st.submergeTimer += (if st.localAscending: float(dtMs)
                         else: -float(dtMs))
    if st.submergeTimer <= 0.0:
      st.curtainMovement = CurtainStepPerMs
    if st.submergeTimer >= SubmergeTimeMs.float:
      # Back at the surface: every per-trip value resets
      # (Submarine.cs:364-379).
      st = initSubmarineState()

proc mermaidTonePitch*(which: int): int =
  ## MermaidHouse.cs:128-192: default 1200, then 300/600/800/1000/1200.
  case which
  of 0: 300
  of 1: 600
  of 2: 800
  of 3: 1000
  of 4: 1200
  else: 1200

proc canPlayClams*(st: MermaidState): bool =
  ## MermaidHouse.cs:126: the clams are inert until 68 s into the show.
  st.showElapsedMs >= float(MermaidShowGateMs)

proc playClam*(st: var MermaidState, which: int, alreadyHasPearl: bool):
    bool =
  ## MermaidHouse.playClamTone, MermaidHouse.cs:126-326. Returns true when the
  ## clam sequence just completed and the pearl should be handed out.
  if which < 0 or which > 4 or not st.canPlayClams():
    return false
  st.clamTones.add which
  if st.clamTones.len > MermaidToneCount:
    st.clamTones.delete(0)
  if st.clamTones.len == MermaidToneCount and not alreadyHasPearl and
     not st.pearlAwarded:
    for i in 0 ..< MermaidToneCount:
      if st.clamTones[i] != MermaidSequence[i]:
        return false
    st.pearlAwarded = true
    return true
  false

proc stepMermaid*(st: var MermaidState, dtMs: int) =
  ## The show clock is the Stopwatch in UpdateWhenCurrentLocation
  ## (MermaidHouse.cs:376-431); it only advances while the host says time
  ## passes.
  if dtMs > 0:
    st.showElapsedMs += float(dtMs)

proc nightMarketDayOf*(passives: Table[string, PassiveFestivalInfo],
                       date: GameDate): int =
  ## Utility.GetDayOfPassiveFestival("NightMarket") (Utility.cs:5570-5578):
  ## 1-based day inside the window, or -1 when the market is not running.
  if not passives.isPassiveActiveToday(date):
    return -1
  for _, info in passives:
    if info.condition.len != 0:
      continue
    if info.season == date.season and date.day >= info.startDay and
       date.day <= info.endDay:
      return date.day - info.startDay + 1
  -1

proc paintingMailKey*(year, dayOfNightMarket: int): string =
  ## BeachNightMarket.cs:37.
  "NightMarketYear" & $year & "Day" & $dayOfNightMarket & "_paintingSold"

proc paintingFurnitureItemId*(year, dayOfNightMarket: int): string =
  ## BeachNightMarket.cs:150: (F)(1838 + (day-1)*2 + ((year-1) mod 3)*6).
  $(1838 + (dayOfNightMarket - 1) * 2 + ((year - 1) mod 3) * 6)

proc paintingItemId*(year, dayOfNightMarket: int): string =
  "(F)" & paintingFurnitureItemId(year, dayOfNightMarket)

proc nightMarketShopOpen*(timeOfDay: int): bool =
  ## BeachNightMarket.cs:45, :66-74, :93-99: stalls, gift giver and painter
  ## are closed before 5 pm.
  timeOfDay >= NightMarketShopOpenTime

proc canBuyPainting*(money: int64, alreadySold: bool): bool =
  ## BeachNightMarket.cs:140-150.
  not alreadySold and money >= int64(NightMarketPaintingPrice)

proc buyPainting*(money: var int64): bool =
  if money < int64(NightMarketPaintingPrice):
    return false
  money -= int64(NightMarketPaintingPrice)
  true

proc canUseWarper*(money: int64): bool =
  ## BeachNightMarket.cs:125-131.
  money >= int64(NightMarketWarperPrice)

proc buyWarperWarp*(money: var int64): bool =
  if money < int64(NightMarketWarperPrice):
    return false
  money -= int64(NightMarketWarperPrice)
  true

proc magicBoatShopId*(dayOfNightMarket: int): string =
  ## BeachNightMarket.cs:88.
  "Festival_NightMarket_MagicBoat_Day" & $dayOfNightMarket

proc mapReplacementFor*(passives: Table[string, PassiveFestivalInfo],
                        date: GameDate,
                        locationName: string): Option[string] =
  ## Game1.cs:9692/:9796: an active passive festival can redirect a location
  ## to its festival map (Night Market: Beach -> BeachNightMarket).
  if not passives.isPassiveActiveToday(date):
    return none(string)
  for _, info in passives:
    if info.condition.len != 0:
      continue
    if info.season != date.season or date.day < info.startDay or
       date.day > info.endDay:
      continue
    if info.mapReplacements.hasKey(locationName):
      return some(info.mapReplacements[locationName])
  none(string)
