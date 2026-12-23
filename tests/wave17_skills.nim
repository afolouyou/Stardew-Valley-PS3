## Wave 17 SKILLS lane: the graphical Skills page.
##
## Numeric evidence for the vanilla layout rules (SkillsPage.cs:152-290) and a
## command-level smoke test through the null backend at 720p and 1080p. No
## pixel goldens: the checks are the XP band math, the profession-to-skill
## mapping, Luck being separate from the five XP skills, and every emitted
## command staying inside the GameMenu panel.

import std/[options, unittest]

import bones_rhi
import text

import stardew_ps3/render/[font, pages_menu, slots, texture]
import stardew_ps3/sim/[model, skills]
import stardew_ps3/ui/[game_menu, layout, pages_common, pages_options,
                      pages_skills, ui_scale]

type
  Rect = object
    x, y, w, h: int

proc fixtureFont(atlasY: int): RhiFont =
  result = RhiFont(atlasSlot: FontSlot, atlasWidth: 128, atlasHeight: 400,
                   atlasY: atlasY, lineHeight: 12, ascent: 10)
  for cp in 32 .. 126:
    result.glyphs.add RhiGlyph(
      codepoint: int32(cp),
      x: int32(((cp - 32) mod 16) * 8), y: int32(((cp - 32) div 16) * 10),
      w: 8, h: 10, xOffset: 0, yOffset: 2, xAdvance: 8)

proc installFixtureFonts() =
  let atlas = texture.Texture(width: 128, height: 400,
                              rgba: newSeq[uint8](128 * 400 * 4))
  installFont(fontSmall, fixtureFont(atlasY = 272), atlas)
  installFont(fontSprite, fixtureFont(atlasY = 0), atlas)

proc within(c: RhiCmd, r: Rect): bool =
  int(c.x) >= r.x and int(c.y) >= r.y and
    int(c.x) + int(c.w) <= r.x + r.w and
    int(c.y) + int(c.h) <= r.y + r.h

proc sampleData(): MenuData =
  result.playerName = "Alex"
  result.farmName = "Test Farm"
  result.luck = 0.05
  result.luckLevel = 2
  result.professionIds = @[1, 19]   # Tiller (farming), Geologist (mining)
  result.skills = @[
    SkillInfo(name: "Farming", level: 5, xp: 2150, tracked: true, kind: 0),
    SkillInfo(name: "Fishing", level: 3, xp: 800, tracked: true, kind: 3),
    SkillInfo(name: "Foraging", tracked: false, kind: 2),
    SkillInfo(name: "Mining", level: 1, xp: 100, tracked: true, kind: 1),
    SkillInfo(name: "Combat", level: 10, xp: 15000, tracked: true, kind: 4),
    SkillInfo(name: "Luck", level: 2, xp: -1, tracked: true, kind: 5)]

suite "wave17 skills page":
  setup:
    installFixtureFonts()
    setUiScale(1, 1)

  test "vanilla column order is Farming, Mining, Foraging, Fishing, Combat":
    check skillColumn(skFarming) == 0
    check skillColumn(skMining) == 1
    check skillColumn(skForaging) == 2
    check skillColumn(skFishing) == 3
    check skillColumn(skCombat) == 4
    check skillColumn(skLuck) == 5
    for i, kind in SkillColumns:
      check skillColumn(kind) == i

  test "profession ids map back to their skill (id div 6)":
    check professionSkill(0) == 0 and professionSkill(5) == 0
    check professionSkill(6) == 1 and professionSkill(11) == 1
    check professionSkill(12) == 2
    check professionSkill(18) == 3
    check professionSkill(24) == 4
    let data = sampleData()
    check activeProfessions(data, 0) == @[1]
    check activeProfessions(data, 3) == @[19]
    check activeProfessions(data, 1).len == 0

  test "XP band matches Farmer.getBaseExperienceForLevel":
    # Level 1 at 100, level 2 at 380, level 3 at 770, level 4 at 1300.
    check xpForLevel(1) == 100
    check xpForLevel(4) == 1300
    check levelForXp(1299) == 3
    check levelForXp(1300) == 4
    check levelProgress(1300) == (0, 850)
    check levelProgress(1500) == (200, 850)
    check levelProgress(50) == (50, 100)
    check levelProgress(15000) == (0, 0)

  test "the page keeps five skill rows and Luck separate":
    let data = sampleData()
    check skillEntries(data).len == 5
    check skillRowCount(data) == 5
    for i in skillEntries(data):
      check data.skills[i].kind != ord(skLuck)
    check luckText(data) == "+5%"
    check totalLevel(data) == 5 + 3 + 0 + 1 + 10
    check trackedSkillRows(data) == 4

  test "XP text shows the band, MAX at ten and an honest missing state":
    let data = sampleData()
    check xpText(data.skills[0]) == "0/1150 XP"      # exactly level 5
    check xpText(data.skills[1]) == "30/530 XP"      # 800 = level 3 band
    check xpText(data.skills[4]) == "MAX"
    check xpText(data.skills[2]) == "no XP in save"
    check xpFraction(data.skills[4]) == 1.0

  test "cursor walks the five skill rows only":
    var state: SkillsPageState
    let data = sampleData()
    for _ in 0 ..< 10:
      discard handleSkills(state, GameMenuInput(down: true), data)
    check state.nav.cursor == 4
    check focusedSkill(state, data) == 4   # Combat's index in MenuData

  test "the page emits a bounded command list inside the menu at 720p/1080p":
    for (w, h, num, den) in [(1280, 720, 1, 1), (1920, 1080, 3, 2)]:
      setUiScale(num, den)
      var buffer = newSeq[RhiCmd](RhiMaxCommands)
      let menu = layout.gameMenuRectFor(w, h, 0)
      let count = int(drawMenuPages(
        addr buffer[0], 0, cint(buffer.len), gmSkills, MenuPages(),
        sampleData(), initMenuOptions(), menu, 0, MapAtlas(), MapAtlas(),
        MapAtlas(),
        SkillIconAtlas(slot: 9, width: 704, height: 2256)))
      check count > 20
      check count < 600
      let panel = Rect(x: menu.x, y: menu.y, w: menu.w, h: menu.h)
      for i in 0 ..< count:
        check buffer[i].within(panel)
      # The skill icons come from the Cursors atlas when it is bound.
      var sprites = 0
      for i in 0 ..< count:
        if rhiKind(buffer[i].kind) == RhiKindTexturedQuadAlpha and
           rhiCmdSlot(buffer[i].kind) == 9:
          inc sprites
      check sprites >= 5
