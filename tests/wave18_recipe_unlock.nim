## Wave 18: recipe unlock conditions.
##
## Data/CraftingRecipes rows end with a condition string ("s Fishing 3" for the
## Crab Pot, "p <professionId>" for profession recipes; CraftingRecipe.cs
## parses it and Farmer learns the recipe once the condition holds).

import std/[sets, unittest]

import stardew_ps3/sim/[model, skills]

proc farmer(): FarmerState =
  result = initGameSave().farmer
  result.fishingLevel = 0
  result.professions = initHashSet[int]()

suite "wave18 recipe unlock conditions":
  test "an empty condition is always unlocked":
    check unlockConditionMet("", farmer())
    check unlockConditionMet("null", farmer())

  test "s <skill> <level> needs the level":
    var f = farmer()
    check not unlockConditionMet("s Fishing 3", f)
    f.fishingLevel = 3
    check unlockConditionMet("s Fishing 3", f)
    f.fishingLevel = 2
    check not unlockConditionMet("s Fishing 3", f)

  test "p <profession> needs the chosen profession":
    var f = farmer()
    check not unlockConditionMet("p 17", f)
    f.professions.incl 17
    check unlockConditionMet("p 17", f)

  test "unknown conditions fail closed":
    check not unlockConditionMet("f someMail", farmer())
    check not unlockConditionMet("s Luck 10", farmer())
    check not unlockConditionMet("s Fishing", farmer())
