## Skills page (StardewValley.Menus/SkillsPage.cs).
##
## Vanilla draws one bar per skill, the profession icons earned at levels 5 and
## 10, the total level and luck at the bottom (SkillsPage.cs:152-197, :505-521).
## The port only owns the parts the save model actually carries: farming,
## fishing and combat levels are real, and foraging/mining are marked as not
## tracked instead of being invented.

import ./pages_common

type
  SkillsPageState* = object
    nav*: PageNav

proc skillRowCount*(data: MenuData): int =
  data.skills.len

proc handleSkills*(state: var SkillsPageState, input: GameMenuInput,
                   data: MenuData): bool =
  ## Skills is a read-only list: up/down move the highlight, nothing else
  ## changes state. Returns true when the cursor moved.
  if input.up or input.down:
    let before = state.nav.cursor
    state.nav.moveCursor(data.skillRowCount, (if input.down: 1 else: -1), 8)
    return state.nav.cursor != before
  false

proc totalLevel*(data: MenuData): int =
  for skill in data.skills:
    if skill.tracked:
      result += skill.level

proc trackedSkills*(data: MenuData): int =
  for skill in data.skills:
    if skill.tracked:
      inc result

proc focusedSkill*(state: SkillsPageState, data: MenuData): int =
  ## Index of the highlighted skill, or -1 when there is none.
  if data.skills.len == 0: -1
  else: max(0, min(state.nav.cursor, data.skills.len - 1))
