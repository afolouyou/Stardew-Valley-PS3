## Pure state for the port's New Game flow: CharacterCustomization plus the
## on-screen keyboard used to type the farmer name, farm name, favorite thing
## and the optional world seed.
##
## Vanilla reference (1.6.15):
## - the menu is CharacterCustomization.cs, opened from TitleMenu.cs:1204-1230;
## - farm types are CharacterCustomization.cs:1589-1644 (Standard 0, Riverland
##   1, Forest 2, Hills 3, Wilderness 4, Four Corners 5, Beach 6);
## - difficulty steps by 0.25 from 0.25 to 1.0 (:1946-1959), with the labels
##   from :2786-2801 (smaller modifier = harder);
## - the pet cycles petTypesAndBreeds (:1819-1840) and only
##   CanBeChosenAtStart breeds are offered;
## - you cannot leave until Name, farmName and favoriteThing are filled
##   (:2773-2784).
##
## The port keeps the same shape but a pad-only form instead of the mouse
## layout: a vertical row list, left/right to change a value, Cross to type or
## start. Text entry is an in-house keyboard because the port has no TextBox.
## This module never touches the filesystem, the renderer or the save: it only
## decides state from input, like every other ui/ module.

import std/strutils

type
  FarmType* = enum
    ### whichFarm ids in vanilla order (CharacterCustomization.cs:1589-1644).
    farmStandard = "Standard"
    farmRiverland = "Riverland"
    farmForest = "Forest"
    farmHills = "Hills"
    farmWilderness = "Wilderness"
    farmFourCorners = "Four Corners"
    farmBeach = "Beach"

  PetKind* = enum
    petCat = "Cat"
    petDog = "Dog"

  NewGameRow* = enum
    ngrName, ngrFarmName, ngrFavorite, ngrGender, ngrSkin, ngrHair,
    ngrFarmType, ngrPet, ngrDifficulty, ngrSeed, ngrStart

  NewGameMode* = enum
    ngmForm
    ngmKeyboard

  NewGameAction* = enum
    ngActNone
    ngActBack
    ngActStart

  KeyKind* = enum
    keyChar
    keyShift
    keyBackspace
    keyOk
    keyCancel

  Key* = object
    label*: string
    kind*: KeyKind

  NewGameState* = object
    open*: bool
    ## Highlighted form row.
    row*: int
    mode*: NewGameMode
    ## Text fields (empty means "not typed yet"; canLeave rejects them).
    name*: string
    farmName*: string
    favorite*: string
    seedText*: string
    ## Gender is Farmer.Gender: 0 male, 1 female.
    gender*: int
    ## Base appearance. Skin is a palette index, hair a style index; the
    ## renderer maps them exactly like the saved farmer fields.
    skin*: int
    hair*: int
    farmType*: FarmType
    pet*: PetKind
    ## Index into DifficultyLabels/DifficultyModifiers.
    difficulty*: int
    ## On-screen keyboard cursor and case.
    keyRow*: int
    keyCol*: int
    shift*: bool
    ## Field the keyboard edits.
    target*: NewGameRow
    ## Non-fatal feedback ("Name is required").
    notice*: string

const
  FarmTypes* = [farmStandard, farmRiverland, farmForest, farmHills,
                farmWilderness, farmFourCorners, farmBeach]
  PetKinds* = [petCat, petDog]
  ## CharacterCustomization.cs:2786-2801, easiest first. The multiplier is
  ## the shop price modifier stored as <difficultyModifier>.
  DifficultyLabels* = ["Normal", "Tough", "Hard", "Super"]
  DifficultyModifiers* = [1.0, 0.75, 0.5, 0.25]
  NewGameRowCount* = ord(high(NewGameRow)) + 1
  ## CharacterCustomization.cs seeds hair from Next(16) / Next(16, 41); the
  ## port offers a bounded cycle instead of the random seed.
  HairStyles* = 16
  SkinTones* = 6

  ## Keyboard rows. Special keys carry their own kind; everything else is one
  ## character appended to the target field. The last row holds the controls.
  LowerKeys*: seq[seq[string]] = @[
    @["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"],
    @["k", "l", "m", "n", "o", "p", "q", "r", "s", "t"],
    @["u", "v", "w", "x", "y", "z", "0", "1", "2", "3"],
    @["4", "5", "6", "7", "8", "9", "-", "'", " ", "!"],
    @["Shift", "Del", "OK"]]

func keyAt*(state: NewGameState, row, col: int): Key =
  ## One keyboard cell. Out-of-range coordinates return an empty char key so
  ## the caller can draw or ignore it safely.
  if row < 0 or row >= LowerKeys.len:
    return Key(kind: keyChar, label: "")
  let keys = LowerKeys[row]
  if col < 0 or col >= keys.len:
    return Key(kind: keyChar, label: "")
  let label = keys[col]
  case label
  of "Shift": Key(kind: keyShift, label: "Shift")
  of "Del": Key(kind: keyBackspace, label: "Del")
  of "OK": Key(kind: keyOk, label: "OK")
  else:
    let shown = if state.shift: label.toUpperAscii else: label
    Key(kind: keyChar, label: shown)

func keyRowLen*(row: int): int =
  if row < 0 or row >= LowerKeys.len: 0 else: LowerKeys[row].len

func initNewGame*(): NewGameState =
  ## Closed form with vanilla-ish defaults: no name yet, standard farm, cat,
  ## Normal difficulty, first hair/skin.
  NewGameState(open: false, row: 0, mode: ngmForm, gender: 0, skin: 0, hair: 0,
               farmType: farmStandard, pet: petCat, difficulty: 0,
               target: ngrName, keyRow: 0, keyCol: 0)

proc openNewGame*(state: var NewGameState) =
  ## Opens the form fresh. Kept as one proc so the title can reopen the menu
  ## after a cancel without leaking a half-typed name into the next attempt.
  state = initNewGame()
  state.open = true

proc closeNewGame*(state: var NewGameState) =
  state.open = false
  state.mode = ngmForm
  state.notice = ""

func canLeave*(state: NewGameState): bool =
  ## CharacterCustomization.cs:2773-2784: name, farm name and favorite thing
  ## are all required.
  state.name.len > 0 and state.farmName.len > 0 and state.favorite.len > 0

func difficultyModifier*(state: NewGameState): float64 =
  DifficultyModifiers[max(0, min(DifficultyModifiers.high, state.difficulty))]

func difficultyLabel*(state: NewGameState): string =
  DifficultyLabels[max(0, min(DifficultyLabels.high, state.difficulty))]

func currentRow*(state: NewGameState): NewGameRow =
  NewGameRow(max(0, min(ord(high(NewGameRow)), state.row)))

func textField*(state: NewGameState, row: NewGameRow): string =
  case row
  of ngrName: state.name
  of ngrFarmName: state.farmName
  of ngrFavorite: state.favorite
  of ngrSeed: state.seedText
  else: ""

proc setTextField*(state: var NewGameState, row: NewGameRow, value: string) =
  case row
  of ngrName: state.name = value
  of ngrFarmName: state.farmName = value
  of ngrFavorite: state.favorite = value
  of ngrSeed: state.seedText = value
  else: discard

func isTextField*(row: NewGameRow): bool =
  row in {ngrName, ngrFarmName, ngrFavorite, ngrSeed}

proc openKeyboard*(state: var NewGameState, row: NewGameRow) =
  ## Cross on a text row: edit that field. Seed only accepts digits, so the
  ## keyboard still opens but the filter lives in pressKey.
  state.mode = ngmKeyboard
  state.target = row
  state.keyRow = 0
  state.keyCol = 0
  state.notice = ""

proc adjustValue*(state: var NewGameState, delta: int) =
  ## Left/right on a value row. Wraps like the vanilla selector lists.
  if delta == 0:
    return
  case state.currentRow()
  of ngrGender:
    state.gender = (state.gender + delta + 2) mod 2
  of ngrSkin:
    state.skin = (state.skin + delta + SkinTones) mod SkinTones
  of ngrHair:
    state.hair = (state.hair + delta + HairStyles) mod HairStyles
  of ngrFarmType:
    let n = FarmTypes.len
    state.farmType = FarmTypes[((ord(state.farmType) + delta) mod n + n) mod n]
  of ngrPet:
    state.pet = if state.pet == petCat: petDog else: petCat
  of ngrDifficulty:
    state.difficulty =
      (state.difficulty + delta + DifficultyLabels.len) mod DifficultyLabels.len
  else:
    discard

proc moveRow*(state: var NewGameState, delta: int) =
  ## Up/down in the form wraps across every row including Start.
  if state.mode != ngmForm or delta == 0:
    return
  state.row = (state.row + delta + NewGameRowCount) mod NewGameRowCount
  state.notice = ""

proc moveKey*(state: var NewGameState, dRow, dCol: int) =
  ## D-pad inside the keyboard. Rows have different lengths, so the column
  ## clamps instead of wrapping into a hole.
  if state.mode != ngmKeyboard:
    return
  state.keyRow = max(0, min(LowerKeys.len - 1, state.keyRow + dRow))
  state.keyCol = max(0, min(keyRowLen(state.keyRow) - 1,
                           state.keyCol + dCol))

proc pressKey*(state: var NewGameState) =
  ## Cross on the highlighted key.
  if state.mode != ngmKeyboard:
    return
  let key = state.keyAt(state.keyRow, state.keyCol)
  case key.kind
  of keyShift:
    state.shift = not state.shift
  of keyBackspace:
    var text = state.textField(state.target)
    if text.len > 0:
      text.setLen(text.len - 1)
    state.setTextField(state.target, text)
  of keyOk:
    # Closing the keyboard is always allowed; canLeave is enforced when
    # Start is chosen, like CharacterCustomization.canLeaveMenu (:2773-2784).
    state.mode = ngmForm
    state.notice = ""
  of keyCancel:
    state.mode = ngmForm
  of keyChar:
    if key.label.len == 0:
      return
    var text = state.textField(state.target)
    if state.target == ngrSeed:
      # AdvancedGameOptions.cs:201-224 parses the seed as a ulong; keep the
      # field numeric so the parse can never fail on typed input.
      if key.label[0] notin {'0'..'9'}:
        return
      if text.len >= 9:
        return
    if text.len >= 32:
      return
    text.add key.label
    state.setTextField(state.target, text)

proc cancelKey*(state: var NewGameState) =
  ## Circle inside the keyboard closes it without discarding the text.
  if state.mode == ngmKeyboard:
    state.mode = ngmForm

proc confirm*(state: var NewGameState): NewGameAction =
  ## Cross on the highlighted form row. Value rows change on left/right, so
  ## Cross on them only opens the keyboard for text; Start is the only row
  ## that begins the game.
  if state.mode != ngmForm:
    return ngActNone
  let row = state.currentRow()
  if isTextField(row):
    state.openKeyboard(row)
    return ngActNone
  if row == ngrStart:
    if not state.canLeave():
      state.notice = "Name, farm name and favorite are required"
      return ngActNone
    state.notice = ""
    return ngActStart
  # Value rows: Cross cycles forward, a small convenience for pad-only play.
  state.adjustValue(1)
  ngActNone

proc cancel*(state: var NewGameState): NewGameAction =
  ## Circle on the form returns to the title; inside the keyboard it only
  ## closes the keyboard.
  if state.mode == ngmKeyboard:
    state.cancelKey()
    return ngActNone
  state.closeNewGame()
  ngActBack

func seedValue*(state: NewGameState): uint64 =
  ## Parsed seed, 0 when the field is empty. AdvancedGameOptions.cs:201-224
  ## treats an empty seed as "pick one at random"; the caller derives a stable
  ## value from the names in that case so a host test can reproduce it.
  if state.seedText.len == 0:
    return 0
  var value = 0'u64
  for ch in state.seedText:
    if ch in {'0'..'9'}:
      value = value * 10'u64 + uint64(ord(ch) - ord('0'))
  value
