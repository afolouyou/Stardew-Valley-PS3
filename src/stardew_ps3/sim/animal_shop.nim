## Marnie's animal-shop counter and its response menu, pure simulation.
##
## Vanilla anchors (1.6.15 decompilation):
##   GameLocation.cs:9890-9893  the AnimalShop counter tile dispatches to
##                              GameLocation.animalShop(tileLocation)
##   GameLocation.cs:11040-11105 animalShop: Marnie at the counter (or the
##                              Animal Catalogue book), island money box,
##                              Tuesday absence
##   GameLocation.cs:11059-11065 the Supplies / Purchase / [Adopt] / Leave
##                              response list
##   GameLocation.cs:12344      the Marnie_Adopt action opens PetAdoption
##   PurchaseAnimalsMenu.cs:81-802 species list, building choice and naming
##
## The port keeps the response list in its own small state instead of the
## general dialogue parser: the options are fixed, they open overlays rather
## than parse a dialogue script, and the AnimalPage already owns the purchase
## steps. No renderer, map or save access lives here.

import std/[options, sequtils]

type
  AnimalShopChoice* = enum
    ## GameLocation.cs:11059-11065, in list order.
    ascSupplies
    ascPurchase
    ascAdopt
    ascLeave

  AnimalShopCounter* = enum
    ## What the counter tile does in the current world state.
    accShopMenu      ## Marnie is at the counter, or the catalogue is owned
    accMoneyBox      ## Marnie is away on Ginger Island: money box, then shop
    accAbsent        ## Tuesday and Marnie is away
    accNothing       ## no counter conversation at all

  AnimalShopMenuEvent* = enum
    asmeNone
    asmeChanged
    asmeClose
    asmeSupplies
    asmePurchase
    asmeAdopt

  AnimalShopMenuState* = object
    open*: bool
    choices*: seq[AnimalShopChoice]
    cursor*: int
    message*: string

proc choiceLabel*(choice: AnimalShopChoice): string =
  ## The response labels are localized in vanilla; the port does not stage
  ## the Strings/Locations asset for every language, so it uses the English
  ## response keys the decompilation shows.
  case choice
  of ascSupplies: "Supplies"
  of ascPurchase: "Purchase"
  of ascAdopt: "Adopt"
  of ascLeave: "Leave"

proc shopChoices*(canAdopt: bool): seq[AnimalShopChoice] =
  ## GameLocation.cs:11059-11065: Supplies, Purchase, Leave, with Adopt
  ## inserted at index 2 when the adoption gate is open.
  result = @[ascSupplies, ascPurchase]
  if canAdopt:
    result.add ascAdopt
  result.add ascLeave

proc counterBehavior*(marniePresent, atCounterTile, islandToday,
                      hasAnimalCatalogue, isTuesday: bool): AnimalShopCounter =
  ## GameLocation.cs:11040-11105, in source order. When Marnie is in the
  ## location but not at the counter (and the farmer has no catalogue) the
  ## method returns false before any island/Tuesday fallback.
  if marniePresent:
    if atCounterTile or hasAnimalCatalogue:
      return accShopMenu
    return accNothing
  if islandToday:
    return accMoneyBox
  if hasAnimalCatalogue:
    return accShopMenu
  if isTuesday:
    return accAbsent
  accNothing

proc openAnimalShopMenu*(state: var AnimalShopMenuState, canAdopt: bool) =
  state = AnimalShopMenuState(open: true, choices: shopChoices(canAdopt))

proc handleAnimalShopMenuInput*(state: var AnimalShopMenuState,
                                up, down, confirm, cancel: bool):
    AnimalShopMenuEvent =
  ## Press edges only, mirroring the other menu state machines.
  if not state.open:
    return asmeNone
  if up:
    state.cursor = max(0, state.cursor - 1)
    return asmeChanged
  if down:
    state.cursor = min(max(0, state.choices.len - 1), state.cursor + 1)
    return asmeChanged
  if cancel:
    state.open = false
    return asmeClose
  if confirm:
    if state.cursor < 0 or state.cursor >= state.choices.len:
      return asmeNone
    case state.choices[state.cursor]
    of ascSupplies:
      state.open = false
      return asmeSupplies
    of ascPurchase:
      state.open = false
      return asmePurchase
    of ascAdopt:
      state.open = false
      return asmeAdopt
    of ascLeave:
      state.open = false
      return asmeClose
  asmeNone
