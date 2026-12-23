## Animals page (AnimalPage in StardewValley.Menus).
##
## Vanilla lists every owned animal in a five-slot scrolling page with a
## portrait, its display name and heart icons (AnimalPage.cs:108-145,
## :522-567). The port's <animals> dictionary is a real typed view
## (save_xml.readAnimals), so every row here is save data. The page is a
## read-only listing: buying and selling stay in Marnie's AnimalShop menus.
##
## The list is grouped by building (the save stores animals inside each
## building's <indoors>), which is why rows carry `buildingIndex`, not just the
## type string: two Coops share "Coop".

import ./pages_common

const
  ## AnimalPage.slotsOnPage (AnimalPage.cs:108) is 5, but the port's content
  ## area is taller at 720p UI space and 9 rows fit at the shared row pitch.
  ## Keeping 9 also preserves the established scroll window (wave5 test).
  AnimalsVisibleRows* = 9

type
  AnimalsPageState* = object
    nav*: PageNav
    ## Cross toggles the full detail card for the focused animal.
    detail*: bool

proc buildingStart*(data: MenuData, index: int): int =
  ## First animal of the focused animal's building.
  if index < 0 or index >= data.animals.len:
    return 0
  let building = data.animals[index].buildingIndex
  result = index
  while result > 0 and data.animals[result - 1].buildingIndex == building:
    dec result

proc jumpBuilding*(data: MenuData, index, delta: int): int =
  ## Left/Right walks one building at a time. Clamps at the ends like every
  ## other list on this menu (GameMenu.cs:250-264).
  if data.animals.len == 0:
    return 0
  let start = buildingStart(data, index)
  if delta > 0:
    let building = data.animals[start].buildingIndex
    var next = start
    while next < data.animals.len and
          data.animals[next].buildingIndex == building:
      inc next
    if next < data.animals.len: next else: start
  else:
    if start == 0: 0 else: buildingStart(data, start - 1)

proc handleAnimals*(state: var AnimalsPageState, input: GameMenuInput,
                    data: MenuData): bool =
  if data.animals.len == 0:
    state.detail = false
    return false
  if input.confirm:
    state.detail = not state.detail
    return true
  if input.up or input.down:
    let before = state.nav.cursor
    state.nav.moveCursor(data.animals.len, (if input.down: 1 else: -1),
                         AnimalsVisibleRows)
    return state.nav.cursor != before
  if input.left or input.right:
    let before = state.nav.cursor
    state.nav.cursor = jumpBuilding(data, state.nav.cursor,
                                    (if input.right: 1 else: -1))
    state.nav.ensureVisible(AnimalsVisibleRows)
    return state.nav.cursor != before
  false

proc focusedAnimal*(state: AnimalsPageState, data: MenuData): int =
  if data.animals.len == 0: -1
  else: max(0, min(state.nav.cursor, data.animals.len - 1))

proc friendshipHearts*(animal: AnimalEntry): int =
  ## FarmAnimal.friendshipTowardFarmer is 0..1000 and a heart is 100 points.
  max(0, min(10, animal.friendship div 100))

proc heartIcons*(friendship: int): tuple[full, half: int] =
  ## AnimalPage draws five hearts, one per 195 points, plus a half-heart
  ## overlay at every 100-point boundary (AnimalPage.cs:542-552). Expressed as
  ## whole/half icons this is exactly the same rule.
  let points = max(0, min(1000, friendship))
  result.full = min(5, points div 200)
  result.half = if result.full < 5 and points mod 200 >= 100: 1 else: 0

proc moodText*(mood: int): string =
  ## FarmAnimal.getMoodMessage labels (FarmAnimal.cs:1148-1185).
  case mood
  of 1: "Happy"
  of 2: "Fine"
  of 3: "Sad"
  of 4: "Hungry"
  of 5: "Disturbed"
  of 6: "Left outside"
  else: ""

proc petStatus*(animal: AnimalEntry): string =
  ## AnimalPage.cs:103 / :554-558: hand-petted, auto-petted or not today.
  if animal.wasPet: "Petted"
  elif animal.wasAutoPet: "Auto-petted"
  else: "Not petted"
