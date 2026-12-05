## Pre-weather consumers of the morning Game1.random stream.
##
## Game1._newDayAfterFade seeds and burns the daily stream (Game1.cs:7854-7868)
## and then, before UpdateWeatherForNewDay runs (Game1.cs:8359), consumes it in
## this exact order:
##
##   1. Friendship mail (Game1.cs:7919-7922):
##        Utility.TryGetRandom(player.friendshipData, out key, out value)
##        && random.NextBool(chance)
##        && player.spouse != key && DataLoader.Mail(...).ContainsKey(key)
##      TryGetRandom consumes one Next(count) when the dictionary is non-empty
##      (Utility.cs:1234-1246); an empty dictionary short-circuits before any
##      draw. When non-empty, NextBool consumes one NextDouble even if its
##      result is false, because it is the second operand of && and the lead
##      operand already succeeded.
##   2. Rarecrow society (Farmer.cs:3640-3643), reached from player.dayupdate
##      (Game1.cs:7932). The chain starts with
##        Game1.random.NextDouble() < 0.905 && ...
##      so exactly one NextDouble is consumed every morning regardless of the
##      later mail/item checks.
##   3. Daily luck (Game1.cs:7935):
##        Math.Min(0.1, random.Next(-100, 101) / 1000.0)
##      Next(-100, 101) already spans -0.1..0.1, so vanilla only clamps the
##      upper bound.
##
## Deferred seam — GameLocation.passTimeForObjects(overnightMinutesElapsed)
## (Game1.cs:7906-7913) runs BEFORE step 1 for every location and drives
## machine DayUpdate logic, which draws from this same stream. The port has no
## machines yet, so it contributes no draws. Other conditional consumers also
## sit on this stream and are absent from the port: Utility.overnightLightning
## (before step 1, only on lightning nights) and the cursed-mannequin swap roll
## inside player.dayupdate (Farmer.cs:3653, between steps 2 and 3).
## Farm.DayUpdate's crows (Farm.cs:625-680) and the passed-out branch are
## likewise deferred. When any of those land they must consume the stream at
## their vanilla position (between the dayOfMonth burn and the friendship draw,
## between rarecrow and luck, or after the weather roll for Farm litter/crows),
## not by appending draws here.
##
## Leaf module: depends only on ./rng so sim stays free of presentation and
## std/json, and the draw sequence is testable without a FarmWorld.

import ./[rng]

proc applyPreWeatherDraws*(rng: var CompatRandom,
                           friendshipCount: int): float64 =
  ## Consume the pre-weather draws in vanilla order and return the resulting
  ## Game1.dailyLuck. `friendshipCount` is the number of friendshipData
  ## entries; zero skips both friendship draws exactly like TryGetRandom's
  ## early return.
  if friendshipCount > 0:
    discard rng.nextInt(int32(friendshipCount))
    # random.NextBool(chance): one NextDouble regardless of the chance value.
    discard rng.nextDouble()
  # Farmer.resetForNewDay's rarecrow check draws first, unconditionally.
  discard rng.nextDouble()
  min(0.1, float64(rng.nextInt(-100, 101)) / 1000.0)
