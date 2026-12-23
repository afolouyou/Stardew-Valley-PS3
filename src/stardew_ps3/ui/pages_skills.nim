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
import ./[layout, pages_common]

type
  SkillsPageState* = object
    nav*: PageNav

  SkillsLayout* = object
    ## 720p UI-space boxes for the Skills page. The renderer draws each box at
    ## its origin and the host suite asserts they never overlap, so a font or
    ## spacing change cannot silently reintroduce the device-1080p overlaps
    ## (header over the first row, XP text over its bar, footer under the
    ## panel border).
    header*: layout.Rect
    rows*: seq[layout.Rect]
    bars*: seq[layout.Rect]
    xpLabels*: seq[layout.Rect]
    luck*: layout.Rect
    total*: layout.Rect
    footer*: layout.Rect

const
  ## Vanilla draws the grid in this column order inside the j loop
  ## (SkillsPage.cs:161-190): Farming, Mining, Foraging, Fishing, Combat.
  SkillColumns* = [skFarming, skMining, skForaging, skFishing, skCombat]
  SkillRowCount* = SkillColumns.len

  ## Skills page vertical rhythm, in 720p UI space. SkillsPage.cs:152-230 draws
  ## the five skill rows at a 68 px pitch (num4 = 68) and the bottom readouts
  ## with smallFont; the port keeps the same order but reserves explicit line
  ## boxes so the header, rows, Luck/Total and footer each own their band.
  SkillsHeaderTop* = 8
  SkillsHeaderHeight* = 28       # one SmallFont line
  SkillsHeaderGap* = 8
  SkillsRowPitch* = 58
  SkillsRowHeight* = 54
  SkillsBigLine* = 42           # one SpriteFont1 line at scale 1
  SkillsTextLine* = 28          # one SmallFont line
  SkillsLuckGap* = 8
  SkillsTotalGap* = 4
  SkillsFooterBottom* = 8
  SkillsFooterHeight* = 28
  ## Row internals: icon, label, ten pips then the XP band.
  SkillsIconX* = 6
  SkillsNameX* = 36
  SkillsPipWidth* = 10
  SkillsPipGap* = 3
  SkillsBarWidth* = 210
  SkillsBarHeight* = 8
  SkillsBarX* = SkillsNameX + 10 * (SkillsPipWidth + SkillsPipGap) + 12
  SkillsBarY* = 44
  SkillsXpTextGap* = 12
  SkillsXpTextWidth* = 160
  SkillsXpTextY* = 24

proc skillsLayout*(content: layout.Rect, rowCount: int): SkillsLayout =
  ## Lays the page out inside the GameMenu content rect. Every band is stacked
  ## from the top (header, rows, Luck, Total) except the footer, which is
  ## pinned inside the content bottom so the panel border never clips it.
  result.header = layout.Rect(x: content.x, y: content.y + SkillsHeaderTop,
                              w: content.w, h: SkillsHeaderHeight)
  let firstRowY = content.y + SkillsHeaderTop + SkillsHeaderHeight +
                  SkillsHeaderGap
  for i in 0 ..< rowCount:
    let rowY = firstRowY + i * SkillsRowPitch
    result.rows.add layout.Rect(x: content.x, y: rowY, w: content.w,
                                h: SkillsRowHeight)
    let barX = content.x + SkillsBarX
    result.bars.add layout.Rect(x: barX, y: rowY + SkillsBarY,
                                w: SkillsBarWidth, h: SkillsBarHeight)
    result.xpLabels.add layout.Rect(
      x: barX + SkillsBarWidth + SkillsXpTextGap, y: rowY + SkillsXpTextY,
      w: SkillsXpTextWidth, h: SkillsTextLine)
  let afterRows = firstRowY + rowCount * SkillsRowPitch
  result.luck = layout.Rect(x: content.x, y: afterRows + SkillsLuckGap,
                            w: content.w, h: SkillsBigLine)
  result.total = layout.Rect(x: content.x,
                             y: result.luck.y + SkillsBigLine + SkillsTotalGap,
                             w: content.w, h: SkillsBigLine)
  result.footer = layout.Rect(
    x: content.x,
    y: content.y + content.h - SkillsFooterBottom - SkillsFooterHeight,
    w: content.w, h: SkillsFooterHeight)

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
