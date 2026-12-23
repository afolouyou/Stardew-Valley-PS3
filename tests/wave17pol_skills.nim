## Wave 17 polish SKILLS lane: the Skills page must not overlap at 720p or
## 1080p. These are numeric checks on the pure 720p UI-space layout
## (ui/pages_skills.skillsLayout), not pixel goldens: the header owns its band
## above the first skill row, every XP label starts to the right of its bar,
## and Luck/Total/footer stay inside the GameMenu content rect.

import std/unittest

import stardew_ps3/render/pages_menu
import stardew_ps3/ui/[layout, pages_skills, ui_scale]

proc overlaps(a, b: layout.Rect): bool =
  a.x < b.x + b.w and b.x < a.x + a.w and
    a.y < b.y + b.h and b.y < a.y + a.h

proc within(a, outer: layout.Rect): bool =
  a.x >= outer.x and a.y >= outer.y and
    a.x + a.w <= outer.x + outer.w and a.y + a.h <= outer.y + outer.h

suite "wave17pol skills layout":
  test "header, rows, XP labels and footer never overlap at 720p/1080p":
    for (w, h, num, den) in [(1280, 720, 1, 1), (1920, 1080, 1, 1),
                            (1920, 1080, 3, 2)]:
      setUiScale(num, den)
      let menu = layout.gameMenuRectFor(w, h, 0)
      # gameMenuRect is screen-space; contentRect returns 720p UI space.
      let menuUi = layout.Rect(
        x: uiScreenWidth(menu.x), y: uiScreenHeight(menu.y),
        w: uiScreenWidth(menu.w), h: uiScreenHeight(menu.h))
      let content = pages_menu.contentRect(menu)
      check within(content, menuUi)
      check content.w == layout.GameMenuWidth - 2 * 32
      check content.h == layout.GameMenuHeight - 150 - 60

      let sl = skillsLayout(content, SkillRowCount)
      check sl.rows.len == SkillRowCount
      check sl.bars.len == SkillRowCount
      check sl.xpLabels.len == SkillRowCount
      check within(sl.header, content)
      check within(sl.luck, content)
      check within(sl.total, content)
      check within(sl.footer, content)

      # The reported device overlap: the "Farm: ..." header sat on row 1.
      check sl.header.y + sl.header.h <= sl.rows[0].y
      for i, rowRect in sl.rows:
        check within(rowRect, content)
        check within(sl.bars[i], rowRect)
        check within(sl.xpLabels[i], rowRect)
        # XP text is outside the bar, with the documented gap.
        check sl.xpLabels[i].x >= sl.bars[i].x + sl.bars[i].w +
              SkillsXpTextGap
        check sl.xpLabels[i].x + sl.xpLabels[i].w <= content.x + content.w
        if i > 0:
          check sl.rows[i - 1].y + sl.rows[i - 1].h <= rowRect.y

      # Luck and Total stack below the last row; the footer is pinned above
      # the panel border and never crosses Total.
      check sl.luck.y >= sl.rows[^1].y + sl.rows[^1].h
      check sl.total.y >= sl.luck.y + sl.luck.h
      check sl.footer.y >= sl.total.y + sl.total.h
      check sl.footer.y + sl.footer.h <= content.y + content.h

  test "an empty skill list still reserves a non-overlapping footer":
    setUiScale(1, 1)
    let menu = layout.gameMenuRectFor(1280, 720, 0)
    let content = pages_menu.contentRect(menu)
    let sl = skillsLayout(content, 0)
    check sl.rows.len == 0
    check sl.header.y + sl.header.h <= sl.luck.y
    check sl.luck.y + sl.luck.h <= sl.total.y
    check sl.total.y + sl.total.h <= sl.footer.y
    check sl.footer.y + sl.footer.h <= content.y + content.h
