## Animals page (AnimalsTab in StardewValley.Menus).
##
## Vanilla groups animals by building with a portrait, name, age, happiness and
## friendship. The port's <animals> dictionary is a real typed view
## (save_xml.readAnimals), so every row here is save data; species portraits
## are not staged yet and are omitted rather than faked.

import ./pages_common

type
  AnimalsPageState* = object
    nav*: PageNav

proc handleAnimals*(state: var AnimalsPageState, input: GameMenuInput,
                    data: MenuData): bool =
  if input.up or input.down:
    let before = state.nav.cursor
    state.nav.moveCursor(data.animals.len, (if input.down: 1 else: -1), 8)
    return state.nav.cursor != before
  false

proc focusedAnimal*(state: AnimalsPageState, data: MenuData): int =
  if data.animals.len == 0: -1
  else: max(0, min(state.nav.cursor, data.animals.len - 1))

proc friendshipHearts*(animal: AnimalEntry): int =
  ## FarmAnimal.friendshipTowardFarmer is 0..1000 and a heart is 100 points.
  max(0, min(10, animal.friendship div 100))
