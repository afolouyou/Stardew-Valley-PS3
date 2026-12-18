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

import std/options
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
