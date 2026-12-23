## Wave 18: Trapper profession changes the Crab Pot recipe.
##
## CraftingRecipe.cs:140-148: a farmer with the Trapper profession (id 7)
## crafts the Crab Pot from 25 wood + 2 iron bars instead of 40 wood + 3
## copper bars.

import std/[sets, unittest]

import stardew_ps3/content/data
import stardew_ps3/sim/[model, crafting, profession_effects]

proc trapperProfessions(): Professions =
  result = initHashSet[int]()
  result.incl PrTrapper

proc plainProfessions(): Professions =
  initHashSet[int]()

proc crabPotRecipe(): CraftingRecipeData =
  result.outputs = @[(itemId: "710", count: 1)]
  result.ingredients = @[(itemId: "388", count: 40), (itemId: "335", count: 3)]

suite "wave18 trapper crab pot":
  test "plain farmer uses the base recipe":
    let r = crabPotRecipe()
    let eff = effectiveIngredients(r, plainProfessions())
    check eff == @[(itemId: "388", count: 40), (itemId: "335", count: 3)]

  test "trapper uses 25 wood + 2 iron bars":
    let r = crabPotRecipe()
    let eff = effectiveIngredients(r, trapperProfessions())
    check eff == @[(itemId: "388", count: 25), (itemId: "334", count: 2)]

  test "a non-crab-pot recipe is untouched by trapper":
    var r = crabPotRecipe()
    r.outputs = @[(itemId: "12", count: 1)]
    let eff = effectiveIngredients(r, trapperProfessions())
    check eff == r.ingredients
