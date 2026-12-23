## Skills page (StardewValley.Menus/SkillsPage.cs).
##
## Vanilla draws a 10-level grid for the five XP skills, profession badges at
## levels 5 and 10, luck as a sixth column with no XP, and the player's total
## level at the bottom (SkillsPage.cs:152-197, :505-521). Luck is NOT one of
## the five XP skills: its level only comes from professions, rings and buffs
## (Farmer.cs:1615), and Game1.dailyLuck is a separate daily roll shown as a
## percentage. The port keeps the save snapshot's six SkillInfo rows (Luck is
## still index 5 for save-facing compatibility) but the page treats Luck as a
## separate readout instead of a skill row.

import ../sim/skills
import ./pages_common

type
  SkillsPageState* = object
    nav*: PageNav

const
  ## Vanilla draws the grid in this column order inside the j loop
  ## (SkillsPage.cs:161-190): Farming, Mining, Foraging, Fishing, Combat.
  SkillColumns* = [skFarming, skMining, skForaging, skFishing, skCombat]
  SkillRowCount* = SkillColumns.len

proc skillColumn*(kind: SkillKind): int =
  ## Vanilla grid column for a skill (j in SkillsPage.cs:161-190), or 5 for
  ## luck, which has no XP bar.
  for i, column in SkillColumns:
    if column == kind:
      return i
  ord(skLuck)

proc professionSkill*(id: int): int =
  ## Profession ids are `skill * 6 + n` (LevelUpMenu.cs:425-436).
  id div 6

proc professionNameFor*(id: int): string =
  ## Display name without pulling content data into this pure page helper.
  case professionSkill(id)
  of 0: "Farming profession"
  of 1: "Fishing profession"
  of 2: "Foraging profession"
  of 3: "Mining profession"
  of 4: "Combat profession"
  else: "Luck profession"

proc skillEntries*(data: MenuData): seq[int] =
  ## Indices of the five XP skills in MenuData.skills, in save order. The Luck
  ## row (kind 5) is excluded and drawn by the separate luck readout.
  for i, skill in data.skills:
    if skill.kind != ord(skLuck):
      result.add i

proc skillRowCount*(data: MenuData): int =
  skillEntries(data).len

proc xpProgress*(skill: SkillInfo): tuple[intoLevel, span: int] =
  ## XP inside the current level and the width of that band
  ## (Farmer.getBaseExperienceForLevel, Farmer.cs:3121-3137). (0, 0) means
  ## "no bar": max level or no XP data in this save.
  if not skill.tracked or skill.xp < 0:
    return (0, 0)
  levelProgress(skill.xp)

proc isMaxLevel*(skill: SkillInfo): bool =
  skill.level >= MaxSkillLevel

proc xpText*(skill: SkillInfo): string =
  ## The number pair under a skill's bar, e.g. "120/280 XP".
  if not skill.tracked or skill.xp < 0:
    return "no XP in save"
  if skill.level >= MaxSkillLevel:
    return "MAX"
  let (intoLevel, span) = xpProgress(skill)
  $intoLevel & "/" & $span & " XP"

proc xpFraction*(skill: SkillInfo): float64 =
  ## 0..1 fill of the XP bar; 1 at max level.
  if skill.level >= MaxSkillLevel:
    return 1.0
  let (intoLevel, span) = xpProgress(skill)
  if span <= 0:
    return 0.0
  float64(intoLevel) / float64(span)

proc activeProfessions*(data: MenuData, column: int): seq[int] =
  ## Chosen profession ids belonging to one skill column, sorted.
  for id in data.professionIds:
    if professionSkill(id) == column:
      result.add id

proc luckPercent*(data: MenuData): int =
  int(data.luck * 100)

proc luckText*(data: MenuData): string =
  ## Game1.dailyLuck as a signed percentage, like vanilla's "Luck: +5%".
  (if data.luck >= 0: "+" else: "") & $luckPercent(data) & "%"

proc handleSkills*(state: var SkillsPageState, input: GameMenuInput,
                   data: MenuData): bool =
  ## Skills is a read-only page: up/down move the highlight over the five
  ## skill rows, nothing else changes state.
  if input.up or input.down:
    let before = state.nav.cursor
    state.nav.moveCursor(skillRowCount(data), (if input.down: 1 else: -1), 8)
    return state.nav.cursor != before
  false

proc totalLevel*(data: MenuData): int =
  for skill in data.skills:
    if skill.tracked and skill.kind != ord(skLuck):
      result += skill.level

proc trackedSkills*(data: MenuData): int =
  ## Every tracked row, Luck included. Kept for callers that still count the
  ## six save rows; the page itself uses trackedSkillRows for the five.
  for skill in data.skills:
    if skill.tracked:
      inc result

proc trackedSkillRows*(data: MenuData): int =
  ## Tracked rows among the five XP skills (Luck excluded).
  for i in skillEntries(data):
    if data.skills[i].tracked:
      inc result

proc focusedSkill*(state: SkillsPageState, data: MenuData): int =
  ## Index into MenuData.skills of the highlighted skill row, or -1.
  let entries = skillEntries(data)
  if entries.len == 0: -1
  else: entries[max(0, min(state.nav.cursor, entries.len - 1))]
