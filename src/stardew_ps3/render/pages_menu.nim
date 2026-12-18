## Drawing for the GameMenu content pages: Skills, Social, Map, Collections,
## Animals, Powers, Options, Crafting and Exit.
##
## Emission only, like render/menu_view: the host hands in a pure snapshot
## (`MenuData`), the per-page cursor state (`MenuPages`) and the option values,
## and this module pushes rsx2d commands inside the already-drawn menu rect.
## Every coordinate is 720p UI space; ui_scale maps it at emission time.
##
## Vanilla anchors: SocialPage five slots per page (SocialPage.cs:145),
## PowersTab 9-column grid (PowersTab.cs:65-76), SkillsPage five skill bars plus
## luck (SkillsPage.cs:152-197, :521), OptionsPage widgets
## (OptionsElement.cs:43-133).

import std/options
import bones_rhi
import ../ui/[game_menu, layout, pages_animals, pages_collections,
            pages_common, pages_map, pages_options, pages_powers,
            pages_skills, pages_social, ui_scale]
import ./[font, menu_box, uv]

const
  TextColor = 0xFF3A2410'u32
  DimText = 0xFF6A4A28'u32
  GoodText = 0xFF2A6A2A'u32
  BadText = 0xFF8A2A1A'u32
  RowBlend = 0x28A07040'u32
  FocusBlend = 0x70D8B060'u32
  BarBack = 0x503A2410'u32
  BarFill = 0xFFC08A3A'u32
  PageRowPitch = 42        ## one SpriteFont1 line at 720p
  PageRowHeight = 38
  PageLeft = 32
  PageTop = 150
  HeartsWidth = 10

proc label(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
           x, y: int, text: string, scale: int, argb: uint32) =
  if index >= maxCommands or text.len == 0:
    return
  let kind = if scale <= 1: fontSmall else: fontSprite
  let size = vanillaScale(kind, scale)
  index = textCmds(commands, index, maxCommands, kind, cint(x), cint(y), text,
                   cint(size), argb)

proc row(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
         x, y, w, h: int, focused: bool): cint =
  ## x/y/w/h are 720p UI space; the rect's edges are mapped once so rows line
  ## up with the shell at any UI scale.
  result = cint(uiBlend(commands, int(index), int(maxCommands), cint(uiPx(x)),
                        cint(uiPx(y)), cint(uiSpan(x, x + w)),
                        cint(uiSpan(y, y + h)),
                        if focused: FocusBlend else: RowBlend))
  index = result

proc bar(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
         x, y, w, h, filled, total: int) =
  ## Segmented progress bar; segments are separated by one pixel so the
  ## 10-heart / 10-level meters read as discrete cells like vanilla.
  ## Coordinates are 720p UI space.
  if total <= 0 or w <= 0 or h <= 0:
    return
  index = cint(uiFill(commands, int(index), int(maxCommands), cint(uiPx(x)),
                      cint(uiPx(y)), cint(uiSpan(x, x + w)),
                      cint(uiSpan(y, y + h)), BarBack))
  let clamped = max(0, min(filled, total))
  for i in 0 ..< clamped:
    let x0 = x + (i * w) div total
    let x1 = x + ((i + 1) * w) div total
    if x1 - x0 > 1:
      index = cint(uiFill(commands, int(index), int(maxCommands),
                          cint(uiPx(x0 + 1)), cint(uiPx(y)),
                          cint(uiSpan(x0 + 1, x1)), cint(uiSpan(y, y + h)),
                          BarFill))

proc fit(kind: FontKind, text: string, maxWidth, scale: int): string =
  ## Trims a line to the row width with an ASCII ellipsis.
  if maxWidth <= 0 or text.len == 0:
    return ""
  if textWidth(kind, text, scale) <= maxWidth:
    return text
  var shortened = text
  while shortened.len > 1 and
      textWidth(kind, shortened & "..", scale) > maxWidth:
    shortened.setLen(shortened.len - 1)
  shortened & ".."

proc contentRect(menu: layout.Rect): layout.Rect =
  ## The page body in 720p UI space. `menu` is a screen-space rect (layout
  ## already applied uiPx), so undo the scale once for the origin and size;
  ## every page draws in UI space and row/bar map their edges back.
  let mx = uiScreenWidth(menu.x)
  let my = uiScreenHeight(menu.y)
  let mw = uiScreenWidth(menu.w)
  let mh = uiScreenHeight(menu.h)
  layout.Rect(x: mx + PageLeft, y: my + PageTop,
              w: mw - PageLeft * 2, h: mh - PageTop - 60)

proc visibleRows(r: layout.Rect): int =
  max(1, r.h div PageRowPitch)

proc pageFooter(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                menu: layout.Rect, text: string, argb = DimText) =
  label(commands, index, maxCommands, uiScreenWidth(menu.x) + PageLeft,
        uiScreenHeight(menu.y) + uiScreenHeight(menu.h) - 34, text, 1, argb)

proc drawSkills(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                menu: layout.Rect, pages: MenuPages, data: MenuData) =
  let r = contentRect(menu)
  let focus = pages.skills.focusedSkill(data)
  var y = r.y
  for i, skill in data.skills:
    index = cint(row(commands, index, maxCommands, r.x, y, r.w, PageRowHeight,
                     i == focus))
    label(commands, index, maxCommands, r.x + 12, y + 6, skill.name, 2,
          TextColor)
    if skill.tracked:
      let levelText = "Lv " & $skill.level
      let w = textWidth(fontSmall, levelText, vanillaScale(fontSmall, 1))
      label(commands, index, maxCommands, r.x + r.w - w - 12, y + 6,
            levelText, 1, TextColor)
      bar(commands, index, maxCommands, r.x + 12, y + 30, r.w - 24, 5,
          skill.level, 10)
    else:
      let missing = "not tracked in this save yet"
      let w = textWidth(fontSmall, missing, vanillaScale(fontSmall, 1))
      label(commands, index, maxCommands, r.x + r.w - w - 12, y + 6,
            missing, 1, DimText)
    y += PageRowPitch
  y += 8
  label(commands, index, maxCommands, r.x, y,
        "Total Level: " & $data.totalLevel &
        "   Luck: " & (if data.luck >= 0: "+" else: "") & $int(data.luck * 100) & "%",
        2, TextColor)
  pageFooter(commands, index, maxCommands, menu,
             "Up/Down selects a skill. " & $trackedSkills(data) &
             " of " & $data.skills.len & " skills have level data.")

proc drawSocial(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                menu: layout.Rect, pages: MenuPages, data: MenuData) =
  let r = contentRect(menu)
  let visible = visibleEntries(pages.social, data)
  if data.social.len == 0:
    label(commands, index, maxCommands, r.x, r.y,
          "No friendships recorded in this save yet.", 2, DimText)
  var y = r.y
  for i in 0 ..< visible.count:
    let entry = data.social[visible.first + i]
    let focused = pages.social.nav.cursor == visible.first + i
    index = cint(row(commands, index, maxCommands, r.x, y, r.w, 56, focused))
    label(commands, index, maxCommands, r.x + 12, y + 4, entry.name, 2,
          TextColor)
    label(commands, index, maxCommands, r.x + 12, y + 30,
          heartsText(entry.hearts) & "  " & $entry.hearts & "/10 hearts", 1,
          if entry.hearts >= 8: GoodText else: DimText)
    label(commands, index, maxCommands, r.x + 260, y + 8,
          entry.status & "   gifts " & $entry.giftsThisWeek & "/2", 1, DimText)
    label(commands, index, maxCommands, r.x + 260, y + 30,
          $entry.points & " points" &
          (if entry.talkedToToday: "   talked today" else: ""), 1, DimText)
    y += 64
  pageFooter(commands, index, maxCommands, menu,
             "Page " & $(pages.social.pageOf() + 1) & "/" & $pageCount(data) &
             "   Up/Down scrolls the villager list.")

proc drawMap(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
             menu: layout.Rect, pages: MenuPages, data: MenuData) =
  let r = contentRect(menu)
  label(commands, index, maxCommands, r.x, r.y,
        "You are in: " & (if data.locationName.len > 0: data.locationName
                          else: "Unknown location"), 3, TextColor)
  label(commands, index, maxCommands, r.x, r.y + 52,
        "Exits from this location:", 2, TextColor)
  var y = r.y + 96
  if data.mapExits.len == 0:
    label(commands, index, maxCommands, r.x + 12, y,
          "No warp exits on this map.", 1, DimText)
  for i, exit in data.mapExits:
    if i >= 10:
      break
    index = cint(row(commands, index, maxCommands, r.x, y, r.w,
                     PageRowHeight, pages.map.nav.cursor == i))
    label(commands, index, maxCommands, r.x + 12, y + 6,
          fit(fontSprite, exit, r.w - 24, vanillaScale(fontSprite, 2)), 2,
          TextColor)
    y += PageRowPitch
  pageFooter(commands, index, maxCommands, menu,
             "The world-map artwork is not staged; this lists the real " &
             "location and warps.")

proc drawCollections(commands: ptr RhiCmd, index: var cint,
                     maxCommands: cint, menu: layout.Rect, pages: MenuPages,
                     data: MenuData) =
  let r = contentRect(menu)
  # Tab strip: the active collection is highlighted; Left/Right cycles it.
  let tabW = r.w div collectionTabCount()
  for i in 0 ..< collectionTabCount():
    let tab = CollectionTab(i)
    let active = tab == pages.collections.tab
    let tx = r.x + i * tabW
    index = cint(uiBlend(commands, int(index), int(maxCommands), cint(uiPx(tx)),
                        cint(uiPx(r.y)), cint(uiSpan(tx, tx + tabW - 2)),
                        cint(uiSpan(r.y, r.y + 30)),
                        if active: FocusBlend else: RowBlend))
    let name = collectionTabName(tab)
    let tw = textWidth(fontSmall, name, vanillaScale(fontSmall, 1))
    label(commands, index, maxCommands, tx + (tabW - tw) div 2, r.y + 4,
          name, 1, if active: TextColor else: DimText)

  let entries = pages.collections.currentEntries(data)
  let got = gotCount(entries)
  label(commands, index, maxCommands, r.x, r.y + 44,
        $got & " collected of " & $entries.len & " listed", 2, TextColor)
  var y = r.y + 86
  if entries.len == 0:
    label(commands, index, maxCommands, r.x, y,
          "No " & collectionTabName(pages.collections.tab) &
          " data is tracked in this save yet.", 2, DimText)
  let visible = max(1, (r.y + r.h - y) div PageRowPitch)
  let first = pages.collections.nav.scroll
  for i in 0 ..< min(visible, entries.len - first):
    let entryIndex = first + i
    let entry = entries[entryIndex]
    let focused = entryIndex == pages.collections.nav.cursor
    index = cint(row(commands, index, maxCommands, r.x, y, r.w,
                     PageRowHeight, focused))
    label(commands, index, maxCommands, r.x + 12, y + 6,
          (if entry.got: "[x] " else: "[ ] ") &
          fit(fontSmall, entry.name, r.w div 2, vanillaScale(fontSmall, 1)),
          1, if entry.got: TextColor else: DimText)
    label(commands, index, maxCommands, r.x + r.w div 2 + 12, y + 6,
          fit(fontSmall, entry.detail, r.w div 2 - 24,
              vanillaScale(fontSmall, 1)), 1, DimText)
    y += PageRowPitch
  pageFooter(commands, index, maxCommands, menu,
             "Left/Right changes collection, Up/Down scrolls entries.")

proc drawAnimals(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                 menu: layout.Rect, pages: MenuPages, data: MenuData) =
  let r = contentRect(menu)
  if data.animals.len == 0:
    label(commands, index, maxCommands, r.x, r.y,
          "No animals are saved in this game.", 2, DimText)
  let focus = pages.animals.focusedAnimal(data)
  var y = r.y
  for i, animal in data.animals:
    if i >= 10:
      break
    index = cint(row(commands, index, maxCommands, r.x, y, r.w,
                     PageRowHeight, i == focus))
    label(commands, index, maxCommands, r.x + 12, y + 6,
          fit(fontSprite, animal.name & "  (" & animal.species & ")",
              r.w div 2, vanillaScale(fontSprite, 2)), 2, TextColor)
    label(commands, index, maxCommands, r.x + r.w div 2, y + 6,
          "friendship " & $animal.friendshipHearts & "/10   happiness " &
          $animal.happiness & "   age " & $animal.age, 1, DimText)
    bar(commands, index, maxCommands, r.x + 12, y + 30, r.w - 24, 4,
        animal.friendship div 100, 10)
    y += PageRowPitch
  pageFooter(commands, index, maxCommands, menu,
             "Animals come from the <animals> entries of saved buildings.")

proc shortPower(name: string): string =
  ## Grid cells are 76 px wide; keep the first word plus initials.
  let space = name.find(' ')
  if space < 0: name
  elif space <= 6: name[0 .. space] & "..."
  else: name[0 ..< 6] & ".."

proc drawPowers(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                menu: layout.Rect, pages: MenuPages, data: MenuData) =
  let r = contentRect(menu)
  let focus = pages.powers.focusedPower(data)
  let columns = PowersGridColumns
  let cell = max(1, r.w div columns)
  for i, power in data.powers:
    let col = i mod columns
    let rowIndex = i div columns
    let x = r.x + col * cell
    let y = r.y + rowIndex * cell
    index = cint(uiBlend(commands, int(index), int(maxCommands), cint(x),
                        cint(y), cint(cell - 6), cint(cell - 6),
                        if i == focus: FocusBlend else: RowBlend))
    label(commands, index, maxCommands, x + 8, y + 8,
          (if power.owned: "[x]" else: "[ ]"), 1,
          if power.owned: GoodText else: DimText)
    label(commands, index, maxCommands, x + 6, y + 30,
          shortPower(power.name), 1, if power.owned: TextColor else: DimText)
  if data.powers.len == 0:
    label(commands, index, maxCommands, r.x, r.y,
          "No power data in this save.", 2, DimText)
  elif focus >= 0:
    let power = data.powers[focus]
    label(commands, index, maxCommands, r.x, r.y + 3 * cell + 8,
          power.name & (if power.owned: "  (owned)" else: "  (not owned)"),
          2, TextColor)
  pageFooter(commands, index, maxCommands, menu,
             "Special items derived from vanilla mail flags " &
             "(Farmer.cs:1324-1450).")

proc drawOptions(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                 menu: layout.Rect, options: MenuOptions) =
  let r = contentRect(menu)
  let rows = options.optionRows
  var y = r.y
  for i, optionRow in rows:
    let focused = i == options.cursor
    index = cint(row(commands, index, maxCommands, r.x, y, r.w,
                     PageRowHeight, focused))
    label(commands, index, maxCommands, r.x + 12, y + 6, optionRow.label, 2,
          TextColor)
    let valueW = textWidth(fontSmall, optionRow.valueText,
                           vanillaScale(fontSmall, 1))
    label(commands, index, maxCommands, r.x + r.w - valueW - 12, y + 6,
          optionRow.valueText, 1, TextColor)
    if optionRow.kind == okSlider:
      let value = case optionRow.id
        of optMasterVolume: options.masterVolume
        of optMusicVolume: options.musicVolume
        of optSfxVolume: options.sfxVolume
        else: 0
      bar(commands, index, maxCommands, r.x + 12, y + 30, r.w - 24, 5,
          value, 100)
    y += PageRowPitch
  if options.cursor >= 0 and options.cursor < rows.len:
    pageFooter(commands, index, maxCommands, menu,
               rows[options.cursor].detail)

proc drawCrafting(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                  menu: layout.Rect, selected: int, data: MenuData) =
  let r = contentRect(menu)
  let entries = data.collections.crafting
  label(commands, index, maxCommands, r.x, r.y,
        "Known recipes: " & $gotCount(entries) & "/" & $entries.len, 2,
        TextColor)
  var y = r.y + PageRowPitch
  let first = max(0, selected - CraftingVisibleRows + 1)
  for i in 0 ..< min(CraftingVisibleRows, entries.len - first):
    let entry = entries[first + i]
    if not entry.got:
      continue
    index = cint(row(commands, index, maxCommands, r.x, y, r.w,
                     PageRowHeight, first + i == selected))
    label(commands, index, maxCommands, r.x + 12, y + 6, entry.name, 2,
          TextColor)
    y += PageRowPitch
  if entries.len == 0:
    label(commands, index, maxCommands, r.x, y,
          "No crafting recipes are learned yet.", 2, DimText)
  pageFooter(commands, index, maxCommands, menu,
             "Triangle in the world opens the crafting overlay; this tab " &
             "lists what you know.")

proc drawExit(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
              menu: layout.Rect, cursor: int) =
  ## ExitPage keeps no confirmation in 1.6.15; the two rows are title and
  ## desktop, and Cross acts on the highlighted one.
  let r = contentRect(menu)
  let rows = ["Exit to Title", "Quit Game"]
  var y = r.y + 40
  for i, name in rows:
    let focused = i == cursor
    index = cint(row(commands, index, maxCommands, r.x, y, r.w, 52, focused))
    label(commands, index, maxCommands, r.x + 16, y + 8, name, 3,
          if focused: TextColor else: DimText)
    y += 64
  pageFooter(commands, index, maxCommands, menu,
             "Cross selects the highlighted row; Circle closes the menu.")

proc drawMenuPages*(commands: ptr RhiCmd, count, maxCommands: cint,
                    tab: GameMenuTab, pages: MenuPages, data: MenuData,
                    options: MenuOptions, menu: layout.Rect,
                    selected: int): cint =
  ## Draws the content page under the tab strip. The shell (panel, tab icons,
  ## page title, backdrop) is render/menu_view's job.
  result = count
  var index = result
  case tab
  of gmInventory:
    discard  # menu_view owns the live inventory grid
  of gmSkills:
    drawSkills(commands, index, maxCommands, menu, pages, data)
  of gmSocial:
    drawSocial(commands, index, maxCommands, menu, pages, data)
  of gmMap:
    drawMap(commands, index, maxCommands, menu, pages, data)
  of gmCrafting:
    drawCrafting(commands, index, maxCommands, menu, selected, data)
  of gmAnimals:
    drawAnimals(commands, index, maxCommands, menu, pages, data)
  of gmPowers:
    drawPowers(commands, index, maxCommands, menu, pages, data)
  of gmCollections:
    drawCollections(commands, index, maxCommands, menu, pages, data)
  of gmOptions:
    drawOptions(commands, index, maxCommands, menu, options)
  of gmExit:
    drawExit(commands, index, maxCommands, menu, selected)
  result = index
