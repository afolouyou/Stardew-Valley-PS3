## Wave 11 - bug bash lane.
##
## Regressions for bugs found by driving the real session and by reading the
## condition parsers against the 1.6.15 decompilation.

import std/[unittest]

import stardew_ps3/sim/[calendar, shop]

suite "wave11 bugbash: shop condition parsing":
  test "DAY_OF_MONTH accepts even/odd like AnyArgMatches":
    # GameStateQuery.cs:298-316: each argument may be an int, "even" or "odd"
    # and every argument is OR-ed. Data/Shops really ships both spellings.
    var env = defaultConditionEnv(GameDate(day: 4, season: Spring, year: 1))
    check checkConditions(env, "DAY_OF_MONTH even")
    check not checkConditions(env, "DAY_OF_MONTH odd")
    check checkConditions(env, "DAY_OF_MONTH odd even")
    check checkConditions(env, "DAY_OF_MONTH 4")
    check not checkConditions(env, "DAY_OF_MONTH 5")
    # An invalid token ends the clause instead of being read as day -1.
    check not checkConditions(env, "DAY_OF_MONTH nope")
    # The token is not consumed, so it is then parsed as an (unknown) key.
    check not checkConditions(env, "DAY_OF_MONTH nope DAY_OF_WEEK Thursday")

  test "a negated clause does not swallow the rest of its group":
    # A leading '!' negates exactly one condition; vanilla keeps evaluating
    # the remaining tokens of the same comma group. Day 3 is a Wednesday.
    var env = defaultConditionEnv(GameDate(day: 3, season: Spring, year: 1))
    check checkConditions(env, "!DAY_OF_MONTH 2 DAY_OF_WEEK Wednesday")
    check not checkConditions(env, "!DAY_OF_MONTH 2 DAY_OF_WEEK Tuesday")
    check checkConditions(env, "!DAY_OF_MONTH even DAY_OF_WEEK Wednesday")
    check not checkConditions(env, "!DAY_OF_MONTH even DAY_OF_WEEK Tuesday")
