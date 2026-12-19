## Friendship ceilings and `changeFriendship` arithmetic.
##
## Pure simulation module: no render, platform or content imports. It exists
## so the dialogue and gifting paths share one implementation of the rules in
## Farmer.changeFriendship and Utility.GetMaximumHeartsForCharacter instead of
## each hard-coding the 2749 ordinary-villager cap.
##
## Vanilla references (1.6.15 decompilation):
##   Utility.cs:2399-2422   GetMaximumHeartsForCharacter: 10 base, 8 for a
##                          datable NPC, 14 when married, 10 when dating.
##   Farmer.cs:5583        Points = Math.Max(0, Math.Min(Points + amount,
##                          (GetMaximumHeartsForCharacter(n) + 1) * 250 - 1)).
##   Farmer.cs:5565-5582    Book_Friendship multiplies positive amounts by
##                          1.1, then the spouse multiplies by 0.66.
##
## The two multipliers truncate like C#'s (int)float cast, so the port keeps
## the same integer results (80 love x1.1 = 88, x0.66 = 58 for a spouse).

import std/[options, tables]
import ./[calendar, model]

const
  PointsPerHeart* = 250
  ## Base heart ceiling for an ordinary villager (Utility.cs:2401).
  BaseMaxHearts* = 10
  ## Datable but unmarried (Utility.cs:2405).
  DatableMaxHearts* = 8
  ## Married (Utility.cs:2413).
  MarriedMaxHearts* = 14
  ## Ordinary-villager cap: (10 + 1) * 250 - 1 (Farmer.cs:5583).
  VillagerFriendshipCap* = 2749

proc isDating*(status: FriendshipStatus): bool =
  ## Friendship.IsDating covers Dating, Engaged and Married
  ## (Friendship.cs:237-244).
  status in {friendDated, friendEngaged, friendMarried}

proc isMarried*(status: FriendshipStatus): bool =
  status == friendMarried

proc maxHeartsForCharacter*(datable: bool,
                            status: FriendshipStatus): int =
  ## Utility.GetMaximumHeartsForCharacter (Utility.cs:2399-2422). The married
  ## branch wins over dating, and dating resets the datable 8 back to 10.
  result = BaseMaxHearts
  if datable:
    result = DatableMaxHearts
  if isMarried(status):
    result = MarriedMaxHearts
  elif isDating(status):
    result = BaseMaxHearts

proc maxFriendshipPoints*(datable: bool,
                          status: FriendshipStatus): int =
  ## (maxHearts + 1) * 250 - 1 from Farmer.cs:5583.
  (maxHeartsForCharacter(datable, status) + 1) * PointsPerHeart - 1

proc changeFriendshipAmount*(amount: int, spouse = false,
                             bookFriendship = false): int =
  ## The two positive-only multipliers of Farmer.changeFriendship
  ## (Farmer.cs:5565-5582), applied in vanilla order: Book_Friendship x1.1
  ## first, then the spouse x0.66. C# casts the float result to int, which
  ## truncates toward zero; Nim's int(float) does the same.
  result = amount
  if result > 0 and bookFriendship:
    result = int(float(result) * 1.1)
  if result > 0 and spouse:
    result = int(float(result) * 0.66)

proc totalDays*(date: GameDate): int =
  ## WorldDate.TotalDays via GetDaysPlayed: 112 days per year, 28 per season,
  ## day 1 of year 1 == 0.
  (date.year - 1) * 112 + ord(date.season) * 28 + (date.day - 1)

proc daysMarried*(weddingDate: Option[GameDate], today: GameDate): int =
  ## Friendship.DaysMarried (Friendship.cs:166-176): 0 when there is no date
  ## or it is in the future, otherwise the elapsed days.
  if weddingDate.isNone or totalDays(weddingDate.get) > totalDays(today):
    return 0
  totalDays(today) - totalDays(weddingDate.get)

proc countdownToWedding*(weddingDate: Option[GameDate], today: GameDate): int =
  ## Friendship.CountdownToWedding (Friendship.cs:178-190).
  if weddingDate.isNone or totalDays(weddingDate.get) < totalDays(today):
    return 0
  totalDays(weddingDate.get) - totalDays(today)

proc daysUntilBirthing*(nextBirthingDate: Option[GameDate],
                        today: GameDate): int =
  ## Friendship.DaysUntilBirthing (Friendship.cs:192-200): -1 when no date,
  ## otherwise clamped at 0.
  if nextBirthingDate.isNone:
    return -1
  max(0, totalDays(nextBirthingDate.get) - totalDays(today))

proc applyFriendshipChange*(friendship: var FriendshipState, amount: int,
                            datable = false, spouse = false,
                            bookFriendship = false): int =
  ## Farmer.changeFriendship's clamp (Farmer.cs:5583-5595): scale the amount,
  ## add it, clamp to [0, cap], and return the points actually stored. The
  ## Bouquet/SeaAmulet mail and the dwarfish/divorce early-outs are deferred
  ## (mail side effects belong to the progression lane).
  let scaled = changeFriendshipAmount(amount, spouse, bookFriendship)
  let cap = maxFriendshipPoints(datable, friendship.status)
  friendship.points = max(0, min(friendship.points + scaled, cap))
  friendship.points

# --- courtship: bouquet, pendant, wedding -----------------------------------
#
# NPC.checkAction's item branches (the item ids are the 1.6 qualified ids):
#   (O)458 bouquet (NPC.cs:2080-2160)
#   (O)460 Mermaid's Pendant (NPC.cs:2200-2300)
# State lives in Friendship (Status, ProposalRejected, WeddingDate,
# RoommateMarriage; Friendship.cs:9-30) and in Farmer.spouse, so nothing here
# needs a new save field. The dialogue strings themselves stay in
# Characters/Dialogue; these procs decide the OUTCOME and the state change.

const
  BouquetItemId* = "458"
  MermaidPendantItemId* = "460"
  ## WorldDate.TotalDays += 3 before the wedding-day search (NPC.cs:1650).
  WeddingDaysAhead* = 3
  ## Datable NPCs need 2000 points (8 hearts) for a bouquet and 2500
  ## (10 hearts) for a pendant (NPC.cs:2146, :2268).
  BouquetMinPoints* = 2000
  PendantMinPoints* = 2500
  ## ProposalRejected after a refused pendant (NPC.cs:2268-2280): the second
  ## attempt costs 50 points instead of 20.
  ProposalRejectPenalty* = 20
  ProposalRejectAgainPenalty* = 50

type
  BouquetOutcome* = enum
    ## Branches of NPC.cs:2097-2160, in vanilla's test order.
    boAccepted
    boNotDatable
    boNpcAlreadyMarried
    boAlreadyDating
    boDivorced
    boVeryLowHearts      # < 1000 points (NPC.cs:2137)
    boLowHearts          # < 2000 points (NPC.cs:2146)

  PendantOutcome* = enum
    ## Branches of NPC.cs:2217-2300.
    poEngaged
    poAlreadyAccepted    # this NPC is already the player's engaged/married partner
    poPlayerWithSomeoneElse
    poNotDatable
    poDivorced
    poNpcWithSomeoneElse
    poUnder8Hearts       # < 1500 points (NPC.cs:2256)
    poUnder10Hearts      # < 2500 points, first ask (NPC.cs:2268)
    poUnder10HeartsAgain # < 2500 points, ProposalRejected already set (:2275)
    poNeedHouseUpgrade   # houseUpgradeLevel < 1 (NPC.cs:2292)

proc bouquetOutcome*(friendship: FriendshipState, datable: bool,
                     npcMarried = false): BouquetOutcome =
  ## Why a bouquet is accepted or refused. Order follows NPC.cs:2097-2155:
  ## not datable / NPC already married win before the dating status, then the
  ## divorce flag, then the two heart thresholds.
  if not datable:
    return boNotDatable
  if npcMarried:
    return boNpcAlreadyMarried
  if isDating(friendship.status):
    return boAlreadyDating
  if friendship.status == friendDivorced:
    return boDivorced
  if friendship.points < 1000:
    return boVeryLowHearts
  if friendship.points < BouquetMinPoints:
    return boLowHearts
  boAccepted

proc giveBouquet*(friendship: var FriendshipState, datable: bool,
                  npcMarried = false): BouquetOutcome =
  ## Apply the bouquet outcome. Acceptance sets Status = Dating and grants
  ## +25 friendship (NPC.cs:2155-2160, through changeFriendship so the
  ## datable ceiling of 10 hearts applies). The caller consumes the item and
  ## shows AcceptBouquet/RejectBouquet dialogue.
  result = bouquetOutcome(friendship, datable, npcMarried)
  if result == boAccepted:
    friendship.status = friendDated
    discard applyFriendshipChange(friendship, 25, datable)

proc pendantOutcome*(friendship: FriendshipState, datable: bool,
                     playerEngagedOrMarried = false,
                     npcMarriedOrEngaged = false,
                     houseUpgradeLevel = 0,
                     isCurrentPartner = false): PendantOutcome =
  ## Branch decision of the Mermaid's Pendant branch (NPC.cs:2217-2300).
  ## Order is vanilla's: already accepted for THIS npc, player already attached,
  ## then datable/divorced/npc attached/8-heart gate, then the 10-heart gate,
  ## then the house upgrade.
  if isCurrentPartner:
    return poAlreadyAccepted
  if playerEngagedOrMarried:
    return poPlayerWithSomeoneElse
  if not datable:
    return poNotDatable
  if friendship.status == friendDivorced:
    return poDivorced
  if npcMarriedOrEngaged:
    return poNpcWithSomeoneElse
  if friendship.points < 1500:
    return poUnder8Hearts
  if friendship.points < PendantMinPoints:
    if friendship.proposalRejected:
      return poUnder10HeartsAgain
    return poUnder10Hearts
  if houseUpgradeLevel < 1:
    return poNeedHouseUpgrade
  poEngaged

proc nextWeddingDate*(today: GameDate,
                      canHaveWedding: proc(day: int, season: Season): bool =
                        nil): GameDate =
  ## engagementResponse (NPC.cs:1646-1657): WorldDate(now); TotalDays += 3;
  ## then advance while Game1.canHaveWeddingOnDay is false. The predicate is
  ## injected because the festival/green-rain tables live in the content
  ## layer; nil means every day is a wedding day (the port's default when no
  ## calendar data is available).
  result = today
  for _ in 0 ..< WeddingDaysAhead:
    result.advanceDay()
  var guard = 0
  while canHaveWedding != nil and not canHaveWedding(result.day, result.season) and
        guard < 112:
    result.advanceDay()
    inc guard

proc proposeMarriage*(friendship: var FriendshipState, datable: bool,
                      today: GameDate,
                      playerEngagedOrMarried = false,
                      npcMarriedOrEngaged = false,
                      houseUpgradeLevel = 0,
                      isCurrentPartner = false,
                      canHaveWedding: proc(day: int, season: Season): bool = nil
                     ): PendantOutcome =
  ## Apply the pendant outcome. Engagement sets Status = Engaged and
  ## WeddingDate = nextWeddingDate (NPC.cs:1648-1657). A refusal under 10
  ## hearts sets ProposalRejected and costs 20 (or 50 if already rejected)
  ## friendship points (NPC.cs:2268-2280).
  result = pendantOutcome(friendship, datable, playerEngagedOrMarried,
                          npcMarriedOrEngaged, houseUpgradeLevel,
                          isCurrentPartner)
  case result
  of poEngaged:
    friendship.status = friendEngaged
    friendship.weddingDate = some(nextWeddingDate(today, canHaveWedding))
    friendship.proposalRejected = false
  of poUnder10Hearts:
    friendship.proposalRejected = true
    discard applyFriendshipChange(friendship, -ProposalRejectPenalty, datable)
  of poUnder10HeartsAgain:
    discard applyFriendshipChange(friendship, -ProposalRejectAgainPenalty,
                                  datable)
  else:
    discard

proc weddingToday*(friendship: FriendshipState, today: GameDate): bool =
  ## Game1.queueWeddingsForToday (Game1.cs:9008-9038): an Engaged friendship
  ## whose CountdownToWedding is < 1 marries when queueWeddingsForToday runs.
  friendship.status == friendEngaged and
    countdownToWedding(friendship.weddingDate, today) < 1

proc completeWedding*(friendship: var FriendshipState) =
  ## The ceremony's state change: Status = Married. WeddingDate stays as the
  ## historical record (Friendship.cs:18-20), which is what DaysMarried reads.
  if friendship.status == friendEngaged:
    friendship.status = friendMarried

proc spouseName*(friendships: Table[string, FriendshipState]): string =
  ## Internal name of the married (or roommate) partner, or "". Only the
  ## partner entry carries Status = Married in friendshipData
  ## (Friendship.cs:9-30, Farmer.cs:771-772); the caller resolves it to a
  ## display name before substituting %spouse.
  for name, friendship in friendships:
    if friendship.status == friendMarried:
      return name
  ""

proc heartLevel*(points: int): int =
  ## Farmer.getFriendshipHeartLevelForNPC (Farmer.cs:2785-2788): points / 250.
  max(0, points) div PointsPerHeart

proc heartLevelsCrossed*(oldPoints, newPoints: int,
                         maxHearts = 10): seq[int] =
  ## Even heart levels (2,4,6,8,10) newly reached when friendship moves from
  ## oldPoints to newPoints. Vanilla heart events are gated by `h <npc> <n>`
  ## preconditions in Data/Events; the event engine is a separate lane, so
  ## this only reports the social state transition for it to consume.
  let before = heartLevel(oldPoints)
  let after = min(heartLevel(newPoints), maxHearts)
  result = @[]
  var level = 2
  while level <= maxHearts:
    if before < level and after >= level:
      result.add level
    level += 2

proc canHaveChild*(daysMarried, heartsWithSpouse, houseUpgradeLevel,
                   cribStyle: int, childrenAges: openArray[int],
                   birthingPending: bool): bool =
  ## NPC.checkToSeeIfCanGetPregnant (NPC.cs:6335-6355): the crib must exist
  ## (cribStyle > 0), the house must be upgraded twice, no birth may already be
  ## pending, and the couple needs 10 hearts and 7 days of marriage. With one
  ## child the first must be older than 2; two children is the cap.
  if cribStyle <= 0 or houseUpgradeLevel < 2 or birthingPending:
    return false
  if heartsWithSpouse < 10 or daysMarried < 7:
    return false
  if childrenAges.len == 0:
    return true
  if childrenAges.len == 1:
    return childrenAges[0] > 2
  false

# --- the wedding day and married life ---------------------------------------
#
# Game1._newDayAfterFade (Game1.cs:7951-7979) marks the day, sets
# Friendship.Status = Married and WeddingDate = today, prepares the spouse and
# queues the "married_*" active dialogue events. The ceremony event itself
# (Event.cs:4607 "wedding", Farm porch warp) belongs to the event lane; these
# procs own the persistent state so a headless day pass is already correct.

proc processWeddingDay*(state: var GameSave): Option[string] =
  ## Complete every engaged wedding due today. Returns the newly married
  ## spouse's internal name (the host plays the ceremony/notice).
  for name, friendship in state.friendships.mpairs:
    if not weddingToday(friendship, state.date):
      continue
    var updated = friendship
    completeWedding(updated)
    updated.weddingDate = some(state.date)
    state.friendships[name] = updated
    state.farmer.spouse = name
    return some(name)
  none(string)

proc isMarriedTo*(state: GameSave, npcName: string): bool =
  state.farmer.spouse == npcName and npcName.len > 0

proc spouseFriendship*(state: GameSave): FriendshipState =
  ## GetSpouseFriendship: the spouse's own friendship entry.
  if state.farmer.spouse.len == 0:
    return FriendshipState()
  state.friendships.getOrDefault(state.farmer.spouse)

proc spouseRoomMapKey*(spouseName: string): string =
  ## Data/SpouseRooms is keyed by the spouse name and carries the room's map
  ## name (SpouseRoom.cs). The map overlay assets are not staged in this port,
  ## so the key is exposed for the host/content lane rather than pretending to
  ## paint a room that has no map.
  "spouseRoom_" & spouseName

proc marriedDialogueKeys*(spouseName: string, twice = false): seq[string] =
  ## The active dialogue events autoGenerateActiveDialogueEvent queues:
  ## "married_<spouse>", then "married" or "married_twice"
  ## (Game1.cs:7961-7979).
  result = @[]
  if spouseName.len > 0:
    result.add "married_" & spouseName
  result.add (if twice: "married_twice" else: "married")
