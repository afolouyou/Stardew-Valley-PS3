## LevelUpMenu state (StardewValley.Menus/LevelUpMenu.cs).
##
## One queued Farmer.newLevels entry is shown at a time after sleeping
## (Game1.cs:9126-9132). Levels 5 and 10 for the five XP skills offer the two
## profession choices; every other level is an information panel that only
## needs a confirm. This module is pure UI state: the session applies the
## chosen id to the farmer and the render module paints it.

import std/[options]
import ../content/professions_data
import ../sim/[model, professions, skills]
import ./pages_common

type
  LevelUpAction* = enum
    luaNone, luaChoose, luaClose

  LevelUpState* = object
    open*: bool
    skill*: int       ## 0..5, the experiencePoints index
    level*: int
    left*, right*: int
    cursor*: int      ## 0 = left card, 1 = right card
    hasChoice*: bool

proc beginLevelUp*(farmer: FarmerState, skill, level: int): LevelUpState =
  ## Builds the panel for one newLevels entry. `hasChoice` is false for
  ## levels other than 5/10 or for luck (LevelUpMenu.cs:88).
  result.open = true
  result.skill = skill
  result.level = level
  result.hasChoice = (level == 5 or level == 10) and skill != ord(skLuck)
  if result.hasChoice:
    (result.left, result.right) = farmer.choicesFor(skill, level)

proc hasLevelUp*(farmer: FarmerState): bool =
  farmer.pendingLevelUps.len > 0

proc peekLevelUp*(farmer: FarmerState): tuple[skill, level: int] =
  if farmer.pendingLevelUps.len == 0:
    return (skill: -1, level: 0)
  farmer.pendingLevelUps[0]

proc handleLevelUp*(state: var LevelUpState,
                    input: GameMenuInput): LevelUpAction =
  ## Pad rules: left/right or up/down move between the two cards, Cross
  ## confirms, Circle backs out of an information panel only. A profession
  ## choice cannot be dismissed without picking (vanilla keeps the menu).
  if not state.open:
    return luaNone
  if state.hasChoice:
    if input.left or input.up:
      state.cursor = 0
      return luaNone
    if input.right or input.down:
      state.cursor = 1
      return luaNone
    if input.confirm:
      return luaChoose
    return luaNone
  if input.confirm or input.back or input.secondary:
    return luaClose
  luaNone

proc selectedProfession*(state: LevelUpState): int =
  if not state.hasChoice: -1
  elif state.cursor == 0: state.left
  else: state.right

proc choiceInfo*(state: LevelUpState, right: bool): Option[ProfessionInfo] =
  professionInfo(if right: state.right else: state.left)

proc skillLabel*(state: LevelUpState): string =
  ## "Farming level 5", the title line.
  let kind = skillFromIndex(state.skill)
  kind.skillName & " level " & $state.level
