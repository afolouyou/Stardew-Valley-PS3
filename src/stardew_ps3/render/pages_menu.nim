## Drawing for the GameMenu content pages: Skills, Social, Map, Collections,
## Animals, Powers, Options, Crafting and Exit.
##
## Emission only, like render/menu_view: the host hands in a pure snapshot
## (`MenuData`), the per-page cursor state (`MenuPages`) and the option values,
## and this module pushes rsx2d commands inside the already-drawn menu rect.
## Every coordinate is 720p UI space; ui_scale maps it at emission time.
##
## Two-space rule: quad rects are mapped to the screen with uiPx/uiSpan, while
## text origins are passed raw to textCmds, which applies the UI scale itself.
## textWidth returns screen pixels, so any offset derived from it is converted
## back with uiScreenWidth (helper `textUi` below).
##
## Vanilla anchors: SocialPage five slots per page (SocialPage.cs:145),
## PowersTab 9-column grid (PowersTab.cs:65-76), SkillsPage five skill bars plus
## luck (SkillsPage.cs:152-197, :521), OptionsPage widgets
## (OptionsElement.cs:43-133).

import std/[options, tables]
import bones_rhi
import ../content/[professions_data, world_map_data]
import ../content/[animal_atlas, world_map_data]
import ../ui/[game_menu, layout, pages_animals, pages_collections,
            pages_common, pages_map, pages_options, pages_powers,
            pages_skills, pages_social, ui_scale]
import ./[font, menu_box, perfection_view, scene, uv]

type
  MapAtlas* = object
    ## World-map sheet bound for this frame (slot 13 overlay pool,
    ## RHI_CONTRACT §8.3 R2). width == 0 means "not bound": the map page then
    ## keeps its textual list and draws no fake geography.
    slot*, width*, height*: int

  SkillIconAtlas* = object
    ## LooseSprites/Cursors bound for this frame: the skill icons at
    ## (10,428)..(120,428) and the profession badges at y 624+
    ## (SkillsPage.cs:190-215, :272-290). width == 0 means "not bound": the
    ## page then draws labelled boxes instead of sprites.
    slot*, width*, height*: int
  AnimalAtlas* = object
    ## Animals atlas bound while the Animals tab is open (same overlay slot as
    ## the map: the two tabs never draw together). `sprites` is the parsed
    ## animal_atlas.json lookup; width == 0 means "not bound" and the page
    ## keeps its text rows.
    slot*, width*, height*: int
    sprites*: Table[string, AnimalSprite]

const
  TextColor = 0xFF3A2410'u32
  DimText = 0xFF6A4A28'u32
  GoodText = 0xFF2A6A2A'u32
  BadText = 0xFF8A2A1A'u32
  RowBlend = 0x28A07040'u32
  FocusBlend = 0x70D8B060'u32
  BarBack = 0x503A2410'u32
  BarFill = 0xFFC08A3A'u32
  ## One row is a scale-2 SpriteFont1 line (42 px at 720p), so the row box is
  ## 44 and the pitch 48: the line no longer bleeds into the next row.
  PageRowPitch = 48
  PageRowHeight = 44
  PageLeft = 32
  PageTop = 150
  HeartsWidth = 10

proc textUi(kind: FontKind, text: string, scale: int): int =
  ## A text measurement converted from screen pixels back to UI units, so it
  ## can be subtracted from a UI-space origin.
  uiScreenWidth(textWidth(kind, text, scale))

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

proc emitAtlasQuad(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                   slot, atlasWidth, atlasHeight: int,
                   dstX, dstY, dstW, dstH: int,
                   srcX, srcY, srcW, srcH: int, alpha: uint8 = 255) =
  ## One textured quad from any bound sheet. Same encoding as
  ## menu_view.emitMenuSprite; the index only advances on a written command.
  if index >= maxCommands or dstW <= 0 or dstH <= 0:
    return
  if slot < 0 or atlasWidth <= 0 or atlasHeight <= 0:
    return
  let mapped = spriteUv(srcX, srcY, srcW, srcH,
                        atlasWidth, atlasHeight, RhiUvScale)
  if mapped.u1 <= mapped.u0 or mapped.v1 <= mapped.v0:
    return
  let table = cast[ptr UncheckedArray[RhiCmd]](commands)
  var command = table[int(index)]
  command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, slot)
  command.x = int32(dstX)
  command.y = int32(dstY)
  command.w = int32(dstW)
  command.h = int32(dstH)
  command.u0 = mapped.u0
  command.v0 = mapped.v0
  command.u1 = mapped.u1
  command.v1 = mapped.v1
  command.color = (uint32(alpha) shl 24) or 0xFFFFFF'u32
  table[int(index)] = command
  inc index

proc emitSprite(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                atlas: MapAtlas, dstX, dstY, dstW, dstH: int,
                srcX, srcY, srcW, srcH: int, alpha: uint8 = 255) =
  ## World-map sheet quad (MapAtlas on the overlay slot).
  emitAtlasQuad(commands, index, maxCommands, atlas.slot,
                atlas.width, atlas.height, dstX, dstY, dstW, dstH,
                srcX, srcY, srcW, srcH, alpha)

proc emitSprite[T](commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                   atlas: T, dstX, dstY, dstW, dstH: int,
                   srcX, srcY, srcW, srcH: int, alpha: uint8 = 255) =
  ## One textured quad from any atlas type that carries slot/width/height
  ## (SkillIconAtlas today). Same encoding as emitAtlasQuad.
  emitAtlasQuad(commands, index, maxCommands, atlas.slot, atlas.width,
                atlas.height, dstX, dstY, dstW, dstH, srcX, srcY, srcW,
                srcH, alpha)

proc emitAnimalSprite(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                      atlas: AnimalAtlas, dstX, dstY, dstW, dstH: int,
                      srcX, srcY, srcW, srcH: int, alpha: uint8 = 255) =
  ## Animals atlas quad for one portrait (AnimalPage.cs:79-93).
  emitAtlasQuad(commands, index, maxCommands, atlas.slot,
                atlas.width, atlas.height, dstX, dstY, dstW, dstH,
                srcX, srcY, srcW, srcH, alpha)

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

proc gauge(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
           x, y, w, h, filled, total: int) =
  ## Continuous slider (volume, UI scale): one track, one fill and a knob.
  ## Unlike `bar` it has no per-unit segments, so a 0..100 volume reads as a
  ## solid slider instead of a dashed line.
  if total <= 0 or w <= 0 or h <= 0:
    return
  index = cint(uiFill(commands, int(index), int(maxCommands), cint(uiPx(x)),
                      cint(uiPx(y)), cint(uiSpan(x, x + w)),
                      cint(uiSpan(y, y + h)), BarBack))
  let clamped = max(0, min(filled, total))
  let fillW = w * clamped div total
  if fillW > 0:
    index = cint(uiFill(commands, int(index), int(maxCommands),
                        cint(uiPx(x)), cint(uiPx(y)), cint(uiSpan(x, x + fillW)),
                        cint(uiSpan(y, y + h)), BarFill))
  if clamped > 0 and clamped < total:
    let knobX = x + fillW
    index = cint(uiFill(commands, int(index), int(maxCommands),
                        cint(uiPx(knobX - 1)), cint(uiPx(y - 2)),
                        cint(uiSpan(knobX - 1, knobX + 1)),
                        cint(uiSpan(y - 2, y + h + 2)), 0xFFF0D090'u32))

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

proc contentRect*(menu: layout.Rect): layout.Rect =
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

proc rangeText(first, shown, total: int): string =
  ## " (3-10 of 23)" while a list scrolls, empty when everything is visible.
  if total <= shown:
    return ""
  "   (" & $(first + 1) & "-" & $(first + shown) & " of " & $total & ")"

proc drawSkills(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                menu: layout.Rect, pages: MenuPages, data: MenuData,
                icons: SkillIconAtlas) =
  ## Vanilla SkillsPage layout, in 720p UI space:
  ## - one row per XP skill with its Cursors icon, the ten level pips and the
  ##   XP band toward the next level (SkillsPage.cs:152-197)
  ## - profession badges for the chosen level-5/10 professions
  ##   (SkillsPage.cs:161-230, :272-290)
  ## - Luck kept separate: it has no XP, only a level from buffs and the daily
  ##   roll as a percentage (Farmer.cs:1615, Game1.dailyLuck).
  const IconSrc = [(x: 10, y: 428), (x: 30, y: 428), (x: 60, y: 428),
                   (x: 20, y: 428), (x: 120, y: 428)]
  let r = contentRect(menu)
  let focus = pages.skills.focusedSkill(data)
  let entries = skillEntries(data)
  let sl = skillsLayout(r, entries.len)
  label(commands, index, maxCommands, sl.header.x, sl.header.y,
        data.playerName & "   Farm: " & data.farmName, 1, DimText)
  if entries.len == 0:
    label(commands, index, maxCommands, r.x,
          sl.header.y + sl.header.h + SkillsHeaderGap,
          "No skill data in this save yet.", 2, DimText)
  for rowIndex, entry in entries:
    let skill = data.skills[entry]
    let focused = entry == focus
    let rowRect = sl.rows[rowIndex]
    let barRect = sl.bars[rowIndex]
    let xpRect = sl.xpLabels[rowIndex]
    let y = rowRect.y
    index = cint(row(commands, index, maxCommands, rowRect.x, y, rowRect.w,
                     rowRect.h, focused))
    let column = max(0, min(skill.kind, 4))
    if icons.width > 0:
      emitSprite(commands, index, maxCommands, icons,
                 uiPx(r.x + SkillsIconX), uiPx(y + 2), uiPx(24), uiPx(24),
                 IconSrc[column].x, IconSrc[column].y, 10, 10)
    else:
      index = cint(uiFill(commands, int(index), int(maxCommands),
                          cint(uiPx(r.x + SkillsIconX)), cint(uiPx(y + 2)),
                          cint(uiSpan(r.x + SkillsIconX,
                                      r.x + SkillsIconX + 24)),
                          cint(uiSpan(y + 2, y + 26)), 0xFF8A6A40'u32))
    label(commands, index, maxCommands, r.x + SkillsNameX, y, skill.name, 2,
          TextColor)
    let levelText = "Lv " & $skill.level
    label(commands, index, maxCommands,
          r.x + SkillsNameX +
          textUi(fontSprite, skill.name, vanillaScale(fontSprite, 2)) + 10,
          y + 6, levelText, 1, TextColor)
    # Ten pips, filled up to the level. i == 4 and i == 9 are the profession
    # milestones (SkillsPage.cs:192-228 draws a wider badge there). They sit
    # below the scale-1 SpriteFont line so the label never crosses them.
    for pip in 0 ..< 10:
      let px = r.x + SkillsNameX + pip * (SkillsPipWidth + SkillsPipGap)
      let filled = skill.level > pip
      let milestone = pip == 4 or pip == 9
      index = cint(uiFill(commands, int(index), int(maxCommands),
                          cint(uiPx(px)), cint(uiPx(y + SkillsBarY)),
                          cint(uiSpan(px, px + SkillsPipWidth)),
                          cint(uiSpan(y + SkillsBarY,
                                      y + SkillsBarY + SkillsBarHeight)),
                          if filled: BarFill
                          elif milestone: 0x90503010'u32
                          else: BarBack))
    index = cint(uiFill(commands, int(index), int(maxCommands),
                        cint(uiPx(barRect.x)), cint(uiPx(barRect.y)),
                        cint(uiSpan(barRect.x, barRect.x + barRect.w)),
                        cint(uiSpan(barRect.y, barRect.y + barRect.h)),
                        BarBack))
    let fraction = xpFraction(skill)
    let fillW = int(float64(barRect.w) * fraction)
    if fillW > 0:
      index = cint(uiFill(commands, int(index), int(maxCommands),
                          cint(uiPx(barRect.x)), cint(uiPx(barRect.y)),
                          cint(uiSpan(barRect.x, barRect.x + fillW)),
                          cint(uiSpan(barRect.y, barRect.y + barRect.h)),
                          BarFill))
    # XP text owns the band to the right of the bar, with a fixed margin, so
    # it can never be painted over the bar.
    label(commands, index, maxCommands, xpRect.x, xpRect.y, xpText(skill), 1,
          if skill.tracked: DimText else: BadText)
    # Chosen profession badges. Vanilla stacks them in two columns at the
    # right of the grid (SkillsPage.cs:161-230); two fit per row here. The
    # caption stays inside the row box, above the next row.
    var badgeX = r.x + r.w - 84
    for id in activeProfessions(data, column):
      if badgeX < barRect.x + barRect.w + SkillsXpTextGap:
        break
      index = cint(uiFill(commands, int(index), int(maxCommands),
                          cint(uiPx(badgeX - 2)), cint(uiPx(y)),
                          cint(uiSpan(badgeX - 2, badgeX + 30)),
                          cint(uiSpan(y, y + 32)), FocusBlend))
      if icons.width > 0:
        emitSprite(commands, index, maxCommands, icons, uiPx(badgeX),
                   uiPx(y + 2), uiPx(24), uiPx(24),
                   (id mod 6) * 16, 624 + (id div 6) * 16, 16, 16)
      label(commands, index, maxCommands, badgeX, y + 26,
            professionName(id), 1, TextColor)
      badgeX -= 46
  # Luck is not a sixth skill: level from buffs, daily luck as a percentage.
  label(commands, index, maxCommands, sl.luck.x, sl.luck.y,
        "Luck: " & luckText(data) & "    Luck level: " & $data.luckLevel, 2,
        TextColor)
  label(commands, index, maxCommands, sl.total.x, sl.total.y,
        "Total Level: " & $totalLevel(data), 2, TextColor)
  label(commands, index, maxCommands, sl.footer.x, sl.footer.y,
        "Up/Down selects a skill. " & $trackedSkillRows(data) &
        " of " & $entries.len & " skills have level data.", 1, DimText)

proc drawSocial(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                menu: layout.Rect, pages: MenuPages, data: MenuData,
                portraitAtlas: MapAtlas, cursors: MapAtlas) =
  const SocialPitch = SocialPortraitPitch
  const SocialRowH = SocialPortraitCellH
  let r = contentRect(menu)
  let visible = visibleEntries(pages.social, data)
  if data.social.len == 0:
    label(commands, index, maxCommands, r.x, r.y,
          "No friendships recorded in this save yet.", 2, DimText)
  var y = r.y
  let small = vanillaScale(fontSmall, 1)
  let rightX = r.x + r.w div 2
  let portraitReady = portraitAtlas.slot >= 0 and
                      portraitAtlas.width >= SocialPortraitCell and
                      portraitAtlas.height >= SocialPortraitCellH *
                                               max(1, visible.count)
  let cursorsReady = cursors.slot >= 0 and cursors.width > 0 and
                     cursors.height > 0
  for i in 0 ..< visible.count:
    let entryIndex = visible.first + i
    let entry = data.social[entryIndex]
    let focused = pages.social.nav.cursor == entryIndex
    index = cint(row(commands, index, maxCommands, r.x, y, r.w, SocialRowH,
                     focused))
    if portraitReady:
      # 64x64 neutral portrait frame 1:1: same on-screen width as vanilla's
      # 16x24 mug shot at 4x (SocialPage.cs:411).
      emitSprite(commands, index, maxCommands, portraitAtlas,
                 uiPx(r.x + 4), uiPx(y + 2),
                 uiSpan(0, SocialPortraitCell), uiSpan(0, SocialPortraitCellH),
                 0, portraitSourceY(i),
                 SocialPortraitCell, SocialPortraitCellH)
    let textX = r.x + (if portraitReady: SocialPortraitCell + 12 else: 12)
    label(commands, index, maxCommands, textX, y + 2, entry.name, 2,
          TextColor)
    let dating = entry.status in ["Dating", "Engaged"]
    let married = entry.status == "Married"
    if cursorsReady:
      # Real Cursors heart cells at 4x, exactly the vanilla source rects
      # (SocialPage.cs:826). The port does not know romanceability from the
      # save, so the locked pair is only darkened when the status says so.
      for h in 0 ..< heartCellCount(entry.hearts, dating = dating,
                                   married = married):
        let cell = heartCell(entry.hearts, h, dating = dating,
                             married = married)
        emitSprite(commands, index, maxCommands, cursors,
                   uiPx(textX + h * SocialHeartStep), uiPx(y + 38),
                   uiSpan(0, SocialHeartW * SocialHeartScale),
                   uiSpan(0, SocialHeartH * SocialHeartScale),
                   cell.srcX, SocialHeartY, SocialHeartW, SocialHeartH,
                   alpha = (if cell.dim: 90'u8 else: 255'u8))
      # Gift / talked-today pips, right-aligned in the row (2x so three fit).
      let pipY = y + 40
      let pipX = r.x + r.w - 66
      emitSprite(commands, index, maxCommands, cursors,
                 uiPx(pipX), uiPx(pipY), uiSpan(0, SocialGiftW * 2),
                 uiSpan(0, SocialGiftH * 2),
                 SocialGiftX + (if entry.talkedToToday: 9 else: 0),
                 SocialGiftY, SocialGiftW, SocialGiftH)
      emitSprite(commands, index, maxCommands, cursors,
                 uiPx(pipX + 22), uiPx(pipY), uiSpan(0, SocialGiftW * 2),
                 uiSpan(0, SocialGiftH * 2),
                 SocialGiftX + (if entry.giftsThisWeek >= 1: 9 else: 0),
                 SocialGiftY, SocialGiftW, SocialGiftH)
      emitSprite(commands, index, maxCommands, cursors,
                 uiPx(pipX + 44), uiPx(pipY), uiSpan(0, SocialGiftW * 2),
                 uiSpan(0, SocialGiftH * 2),
                 SocialGiftX + (if entry.giftsThisWeek >= 2: 9 else: 0),
                 SocialGiftY, SocialGiftW, SocialGiftH)
    else:
      label(commands, index, maxCommands, textX, y + 36,
            heartsText(entry.hearts) & "  " & $entry.hearts & "/10 hearts", 1,
            if entry.hearts >= 8: GoodText else: DimText)
    label(commands, index, maxCommands, rightX, y + 6,
          fit(fontSmall, entry.status & "   gifts " & $entry.giftsThisWeek &
              "/2" & (if entry.giftsToday > 0: " (today " & $entry.giftsToday &
                      ")" else: ""), r.x + r.w - rightX - 12, small), 1, DimText)
    label(commands, index, maxCommands, rightX, y + 36,
          fit(fontSmall, $entry.points & " points" &
              (if entry.birthday.len > 0: "   bday " & entry.birthday else: "") &
              (if entry.lastGift.len > 0: "   last gift " & entry.lastGift else: "") &
              (if entry.talkedToToday: "   talked today" else: ""),
              r.x + r.w - rightX - 80, small), 1, DimText)
    y += SocialPitch
  pageFooter(commands, index, maxCommands, menu,
             "Page " & $(pages.social.pageOf() + 1) & "/" & $pageCount(data) &
             (if pages.social.profileOpen: "   Up/Down switches gift category, Circle closes."
              else: "   Up/Down scrolls, Cross opens the profile."))
  # ProfileMenu overlay (ProfileMenu.cs:133-145, :299-355): one category tab at
  # a time, each item tagged with its revealed taste. The header portrait comes
  # from the same strip cell as the selected list row when it is on screen.
  if pages.social.profileOpen and pages.social.nav.cursor >= 0 and
  pages.social.nav.cursor < data.social.len:
    let entry = data.social[pages.social.nav.cursor]
    index = row(commands, index, maxCommands, r.x, r.y, r.w, r.h, true)
    let portraitRow = pages.social.nav.cursor - visible.first
    let profilePortrait = portraitReady and portraitRow >= 0 and
                          portraitRow < visible.count
    if profilePortrait:
      emitSprite(commands, index, maxCommands, portraitAtlas,
                 uiPx(r.x + 12), uiPx(r.y + 40),
                 uiSpan(0, SocialPortraitCell * 2),
                 uiSpan(0, SocialPortraitCellH * 2),
                 0, portraitSourceY(portraitRow),
                 SocialPortraitCell, SocialPortraitCellH)
    let textX = r.x + (if profilePortrait: SocialPortraitCell * 2 + 20 else: 12)
    var y = r.y + 4
    label(commands, index, maxCommands, textX, y,
          "Profile: " & entry.name & "   " & entry.status, 2, TextColor)
    y += 40
    label(commands, index, maxCommands, textX, y,
          heartsText(entry.hearts) & "  " & $entry.points & " points" &
          (if entry.birthday.len > 0: "   birthday " & entry.birthday else: ""),
          1, DimText)
    y += 30
    if entry.giftLog.len == 0:
      label(commands, index, maxCommands, textX, y,
            "No gifts revealed yet.", 1, DimText)
    else:
      let categoryIndex = max(0, min(pages.social.profileCategory,
                                    entry.giftLog.len - 1))
      let category = entry.giftLog[categoryIndex]
      label(commands, index, maxCommands, textX, y,
            category.name & "  (" & $(categoryIndex + 1) & "/" &
            $entry.giftLog.len & ")", 2, TextColor)
      y += 34
      if category.items.len == 0:
        label(commands, index, maxCommands, textX + 12, y,
              "Nothing revealed in this category.", 1, DimText)
      else:
        var shown = 0
        for item in category.items:
          if shown >= 9:
            break
          label(commands, index, maxCommands, textX + 12, y,
                item.taste & "  " & item.name, 1,
                if item.taste == "Loved": GoodText
                elif item.taste == "Hated" or item.taste == "Disliked": BadText
                else: DimText)
          y += 26
          inc shown

proc drawMap(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
             menu: layout.Rect, pages: MenuPages, data: MenuData,
             mapAtlas: MapAtlas) =
  ## World map (MapPage.drawMap, MapPage.cs:299-345): the base sheet scaled
  ## into the left half, one marker per tooltip, the player marker from
  ## Data/WorldMap positions, and the location/warp list on the right. With
  ## no atlas bound it degrades to exactly the old list.
  let r = contentRect(menu)
  let page = pages.map
  let region = page.currentRegion
  let base = region.baseTexture
  var src = base.source
  if src.isEmpty:
    src = MapRect(x: 0, y: 0, w: max(1, mapAtlas.width),
                  h: max(1, mapAtlas.height))
  let mapMaxW = max(160, r.w - 330)
  let mapMaxH = max(120, r.h - 80)
  var scaleNum = min(mapMaxW * 1000 div max(1, src.w),
                     mapMaxH * 1000 div max(1, src.h))
  if scaleNum <= 0:
    scaleNum = 1000
  let destW = max(1, src.w * scaleNum div 1000)
  let destH = max(1, src.h * scaleNum div 1000)
  let ox = r.x + 8
  let oy = r.y + 40

  # Drop shadow/backing so the map reads as a framed picture like vanilla's
  # dialogue-box border.
  index = cint(uiBlend(commands, int(index), int(maxCommands),
                      cint(uiPx(ox - 6)), cint(uiPx(oy - 6)),
                      cint(uiSpan(ox - 6, ox + destW + 6)),
                      cint(uiSpan(oy - 6, oy + destH + 6)), 0x50301808'u32))
  emitSprite(commands, index, maxCommands, mapAtlas, uiPx(ox), uiPx(oy),
             uiSpan(ox, ox + destW), uiSpan(oy, oy + destH),
             src.x, src.y, src.w, src.h)
  if mapAtlas.width <= 0:
    label(commands, index, maxCommands, ox + 8, oy + 8,
          "World map art not bound in this build.", 1, DimText)

  let refs = page.tooltips
  for i, refItem in refs:
    let mx = ox + (refItem.rect.x - src.x) * destW div max(1, src.w)
    let my = oy + (refItem.rect.y - src.y) * destH div max(1, src.h)
    let mw = max(4, refItem.rect.w * destW div max(1, src.w))
    let mh = max(4, refItem.rect.h * destH div max(1, src.h))
    let focused = i == page.nav.cursor
    index = cint(uiBlend(commands, int(index), int(maxCommands),
                        cint(uiPx(mx)), cint(uiPx(my)),
                        cint(uiSpan(mx, mx + mw)), cint(uiSpan(my, my + mh)),
                        if focused: 0xC0F0D060'u32 else: 0x40FFFFFF'u32))

  let playerPoint = page.playerPoint()
  if playerPoint.region == page.region:
    let px = ox + (playerPoint.x - src.x) * destW div max(1, src.w)
    let py = oy + (playerPoint.y - src.y) * destH div max(1, src.h)
    # Vanilla centres a 64x64 mini-portrait on the player's map pixel
    # (MapPage.cs:271, :278). We have no portrait atlas here, so draw the same
    # footprint as an outlined rectangle plus a solid centre dot.
    index = cint(uiBlend(commands, int(index), int(maxCommands),
                        cint(uiPx(px - PlayerMarkerHalf)),
                        cint(uiPx(py - PlayerMarkerHalf)),
                        cint(uiSpan(px - PlayerMarkerHalf,
                                    px + PlayerMarkerHalf)),
                        cint(uiSpan(py - PlayerMarkerHalf,
                                    py + PlayerMarkerHalf)), 0x30E03030'u32))
    index = cint(uiBlend(commands, int(index), int(maxCommands),
                        cint(uiPx(px - 5)), cint(uiPx(py - 5)),
                        cint(uiSpan(px - 5, px + 6)),
                        cint(uiSpan(py - 5, py + 6)), 0xFFE03030'u32))
    label(commands, index, maxCommands, px + 6, py - 6, "You", 1, TextColor)

  # Extra markers (NPCs in the loaded location): same location->map
  # resolution as the player, shifted when several land on one pixel exactly
  # like drawMiniPortraits (MapPage.cs:272-276).
  let showNpcNames = page.npcs.len <= 8
  var placed: seq[tuple[x, y: int]]
  for npc in page.npcs:
    let found = page.worldMap.playerPoint(page.playerLocation,
                                          npc.tileX, npc.tileY)
    if found.isNone or found.get.region != page.region:
      continue
    let bx = ox + (found.get.x - src.x) * destW div max(1, src.w)
    let by = oy + (found.get.y - src.y) * destH div max(1, src.h)
    var duplicate = 0
    for prior in placed:
      if prior.x == bx and prior.y == by:
        inc duplicate
    placed.add (x: bx, y: by)
    let shifted = markerOffset(duplicate)
    let nx = bx + shifted.dx
    let ny = by + shifted.dy
    index = cint(uiBlend(commands, int(index), int(maxCommands),
                        cint(uiPx(nx - 4)), cint(uiPx(ny - 4)),
                        cint(uiSpan(nx - 4, nx + 5)),
                        cint(uiSpan(ny - 4, ny + 5)), 0xC040A0FF'u32))
    if showNpcNames:
      label(commands, index, maxCommands, nx + 6, ny - 4, npc.name, 1,
            DimText)

  # Right column: region, current location, selected tooltip, warps.
  let rx = ox + destW + 18
  let rw = max(80, r.x + r.w - rx)
  let small = vanillaScale(fontSmall, 1)
  label(commands, index, maxCommands, rx, r.y,
        fit(fontSprite, "Region: " & (if region.id.len > 0: region.id
                                     else: "Unknown"), rw,
            vanillaScale(fontSprite, 2)), 2, TextColor)
  label(commands, index, maxCommands, rx, r.y + 40,
        fit(fontSmall, "You are in: " & (if data.locationName.len > 0:
               data.locationName else: "Unknown location"), rw, small),
        1, DimText)
  let focused = page.focusedTooltip
  if focused.text.len > 0:
    label(commands, index, maxCommands, rx, r.y + 64,
          fit(fontSprite, focused.text, rw, vanillaScale(fontSprite, 2)),
          2, TextColor)
  var y = r.y + 104
  let exitsTop = r.y + r.h - 118
  let visible = max(1, (exitsTop - y - 8) div 24)
  let first = max(0, min(page.nav.scroll, max(0, refs.len - 1)))
  for i in 0 ..< min(visible, refs.len - first):
    let refIndex = first + i
    let refItem = refs[refIndex]
    index = cint(uiBlend(commands, int(index), int(maxCommands),
                        cint(uiPx(rx)), cint(uiPx(y)),
                        cint(uiSpan(rx, rx + rw)),
                        cint(uiSpan(y, y + 22)),
                        if refIndex == page.nav.cursor: FocusBlend
                        else: RowBlend))
    label(commands, index, maxCommands, rx + 4, y + 2,
          fit(fontSmall, refItem.text, rw - 8, small), 1,
          if refIndex == page.nav.cursor: TextColor else: DimText)
    y += 24
  if page.showExits:
    let exits = page.visibleExits(data)
    label(commands, index, maxCommands, rx, exitsTop,
          fit(fontSmall, "Warps from this map:", rw, small), 1, TextColor)
    y = exitsTop + 22
    if exits.len == 0:
      label(commands, index, maxCommands, rx + 8, y,
            "No warp exits on this map.", 1, DimText)
    for i in 0 ..< min(4, exits.len):
      label(commands, index, maxCommands, rx + 8, y,
            fit(fontSmall, exits[i], rw - 16, small), 1, DimText)
      y += 22
  # drawScroll (MapPage.cs:285-296) centres the map's scroll text under the
  # artwork; the warp list replaces it while it is open.
  if not page.showExits and data.locationName.len > 0:
    let scrollW = textUi(fontSmall, data.locationName, small)
    label(commands, index, maxCommands,
          r.x + max(0, (r.w - scrollW) div 2), r.y + r.h - 22,
          data.locationName, 1, DimText)
  pageFooter(commands, index, maxCommands, menu,
             "Left/Right region   Up/Down location   Cross " &
             (if page.showExits: "hide" else: "show") & " warps" &
             rangeText(first, visible, refs.len))


proc drawCollections(commands: ptr RhiCmd, index: var cint,
                     maxCommands: cint, menu: layout.Rect, pages: MenuPages,
                     data: MenuData, items: MapAtlas = MapAtlas()) =
  let r = contentRect(menu)
  let small = vanillaScale(fontSmall, 1)
  if pages.collections.showPerfection:
    index = drawPerfectionPanel(commands, index, maxCommands, r.x, r.y, r.w,
                                r.h, data, pages.collections.perfectionCursor)
    pageFooter(commands, index, maxCommands, menu,
               "Up/Down row, Left/Right column.  Square: back to the tabs.")
    return
  # Tab strip: the active collection is highlighted; Left/Right cycles it and
  # each tab carries its own got/total counter (CollectionsPage.cs tabs).
  let tabW = r.w div collectionTabCount()
  for i in 0 ..< collectionTabCount():
    let tab = CollectionTab(i)
    let active = tab == pages.collections.tab
    let tx = r.x + i * tabW
    index = cint(uiBlend(commands, int(index), int(maxCommands), cint(uiPx(tx)),
                        cint(uiPx(r.y)), cint(uiSpan(tx, tx + tabW - 2)),
                        cint(uiSpan(r.y, r.y + 28)),
                        if active: FocusBlend else: RowBlend))
    let progress = data.tabProgress(tab)
    let text = collectionTabName(tab) &
      (if progress.total > 0: " " & $progress.got & "/" & $progress.total else: "")
    let name = fit(fontSmall, text, tabW - 8, small)
    let tw = textUi(fontSmall, name, small)
    label(commands, index, maxCommands, tx + max(2, (tabW - tw) div 2),
          r.y + 2, name, 1, if active: TextColor else: DimText)

  let entries = pages.collections.currentEntries(data)
  let got = gotCount(entries)
  let total = data.totalProgress
  label(commands, index, maxCommands, r.x, r.y + 36,
        "This page: " & $got & "/" & $entries.len &
        "   All collections: " & $total.got & "/" & $total.total &
        (if pages.collections.missingOnly: "   [missing only]" else: ""),
        2, TextColor)
  # Segmented completion bar for the active tab, the same cell meter the
  # skills page uses. Vanilla draws one grid per collection
  # (CollectionsPage.cs:290-305); the port keeps the list but still shows how
  # full it is at a glance.
  let tabProgress = data.tabProgress(pages.collections.tab)
  if tabProgress.total > 0:
    bar(commands, index, maxCommands, r.x, r.y + 64, r.w, 6,
        tabProgress.got, tabProgress.total)
  var y = r.y + 84
  if entries.len == 0:
    label(commands, index, maxCommands, r.x, y,
          "No " & collectionTabName(pages.collections.tab) &
          " data is tracked in this save yet.", 2, DimText)
  let visible = CollectionsVisibleRows
  let first = max(0, min(pages.collections.nav.scroll,
                        max(0, entries.len - 1)))
  for i in 0 ..< min(visible, entries.len - first):
    let entryIndex = first + i
    let entry = entries[entryIndex]
    let focused = entryIndex == pages.collections.nav.cursor
    index = cint(row(commands, index, maxCommands, r.x, y, r.w,
                     PageRowHeight, focused))
    var nameX = r.x + 12
    if entry.itemId.len > 0 and items.width > 0:
      let src = objectSourceRect(entry.itemId)
      if src.isSome:
        let cell = src.get
        let mapped = spriteUv(cell.x, cell.y, cell.w, cell.h, items.width,
                              items.height, RhiUvScale)
        if mapped.u1 > mapped.u0 and mapped.v1 > mapped.v0:
          let table = cast[ptr UncheckedArray[RhiCmd]](commands)
          var command = table[int(index)]
          command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, items.slot)
          command.x = int32(uiPx(nameX))
          command.y = int32(uiPx(y + 4))
          command.w = int32(uiSpan(0, 28))
          command.h = int32(uiSpan(0, 28))
          command.u0 = mapped.u0
          command.v0 = mapped.v0
          command.u1 = mapped.u1
          command.v1 = mapped.v1
          command.color = 0xFFFFFFFF'u32
          table[int(index)] = command
          inc index
          nameX += 34
    label(commands, index, maxCommands, nameX, y + 2,
          (if entry.got: "[x] " else: "[ ] ") &
          fit(fontSmall, entry.name, r.w div 2 - (nameX - r.x) + 12, small),
          1, if entry.got: TextColor else: DimText)
    label(commands, index, maxCommands, r.x + r.w div 2 + 12, y + 2,
          fit(fontSmall, entry.detail, r.w div 2 - 24, small), 1, DimText)
    y += PageRowPitch
  let focused = pages.collections.focusedEntry(data)
  if focused.name.len > 0:
    label(commands, index, maxCommands, r.x, r.y + r.h - 44,
          fit(fontSmall, focused.name &
              (if focused.detail.len > 0: "  -  " & focused.detail else: ""),
              r.w, small), 1, TextColor)
  pageFooter(commands, index, maxCommands, menu,
             "Left/Right collection   Up/Down entries   Cross " &
             (if pages.collections.missingOnly: "show all"
              else: "missing only") &
             "   Square perfection" &
             rangeText(first, visible, entries.len))


proc animalLine(animal: AnimalEntry): string =
  ## Compact second line of a list row: the values AnimalPage.cs:540-558
  ## draws as hearts and pet icons, spelled out.
  let hearts = heartIcons(animal.friendship)
  "hearts " & $animal.friendshipHearts & "/10 (" & $hearts.full & "+" &
    $hearts.half & ")   happy " & $animal.happiness &
    "   age " & $animal.age & "   " & petStatus(animal)

proc drawAnimalRow(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                   r: layout.Rect, y: int, animal: AnimalEntry,
                   focused: bool, newBuilding: bool,
                   atlas: AnimalAtlas) =
  if newBuilding and y > r.y:
    # Thin separator between buildings; the list is grouped, not sorted by
    # name, so a header line is the only cue that fits in the 48 px pitch.
    index = cint(uiFill(commands, int(index), int(maxCommands),
                        cint(uiPx(r.x)), cint(uiPx(y - 2)),
                        cint(uiSpan(r.x, r.x + r.w)), cint(uiPx(1)),
                        0x503A2410'u32))
  index = cint(row(commands, index, maxCommands, r.x, y, r.w,
                   PageRowHeight, focused))
  let portrait = portraitSource(AnimalAtlasData(sprites: atlas.sprites), animal.species)
  if portrait.w > 0 and portrait.h > 0:
    const PortraitH = 40
    let portraitW = max(1, portrait.w * PortraitH div portrait.h)
    emitAnimalSprite(commands, index, maxCommands, atlas,
                     uiPx(r.x + 6), uiPx(y + 2),
                     uiSpan(r.x + 6, r.x + 6 + portraitW),
                     uiSpan(y + 2, y + 2 + PortraitH),
                     portrait.x, portrait.y, portrait.w, portrait.h)
  let textX = r.x + 76
  label(commands, index, maxCommands, textX, y + 1,
        fit(fontSmall, animal.name & "  (" & animal.species & ")",
            r.w - 300, vanillaScale(fontSmall, 1)), 1, TextColor)
  let buildingW = textUi(fontSmall, animal.building, 1)
  label(commands, index, maxCommands, r.x + r.w - buildingW - 8, y + 1,
        animal.building, 1,
        if focused: TextColor else: DimText)
  label(commands, index, maxCommands, textX, y + 23,
        fit(fontSmall, animalLine(animal), r.w - 16, vanillaScale(fontSmall, 1)),
        1, DimText)

proc drawAnimalDetail(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                      menu: layout.Rect, pages: MenuPages,
                      data: MenuData, atlas: AnimalAtlas) =
  let r = contentRect(menu)
  let focus = pages.animals.focusedAnimal(data)
  if focus < 0:
    return
  let animal = data.animals[focus]
  let portrait = portraitSource(AnimalAtlasData(sprites: atlas.sprites), animal.species)
  if portrait.w > 0 and portrait.h > 0:
    const PortraitH = 140
    let portraitW = max(1, portrait.w * PortraitH div portrait.h)
    emitAnimalSprite(commands, index, maxCommands, atlas,
                     uiPx(r.x + 8), uiPx(r.y + 8),
                     uiSpan(r.x + 8, r.x + 8 + portraitW),
                     uiSpan(r.y + 8, r.y + 8 + PortraitH),
                     portrait.x, portrait.y, portrait.w, portrait.h)
  let textX = r.x + 220
  var y = r.y + 8
  label(commands, index, maxCommands, textX, y, animal.name, 2, TextColor)
  y += 46
  label(commands, index, maxCommands, textX, y,
        animal.species & "   in " & animal.building, 1, DimText)
  y += 34
  let hearts = heartIcons(animal.friendship)
  label(commands, index, maxCommands, textX, y,
        "Friendship " & $animal.friendship & "/1000   " &
        $animal.friendshipHearts & "/10 hearts", 1, TextColor)
  bar(commands, index, maxCommands, textX, y + 30, 320, 8,
      hearts.full * 2 + hearts.half, 10)
  y += 50
  label(commands, index, maxCommands, textX, y,
        "Happiness " & $animal.happiness & "/255   Age " & $animal.age &
        " days   Owned " & $animal.daysOwned & " days", 1, DimText)
  y += 30
  label(commands, index, maxCommands, textX, y,
        "Mood: " & moodText(animal.mood) & "   " & petStatus(animal), 1,
        DimText)
  y += 30
  if animal.produceReady:
    label(commands, index, maxCommands, textX, y,
          "Produce ready to collect.", 1, GoodText)
  else:
    label(commands, index, maxCommands, textX, y, "No produce waiting.", 1,
          DimText)
  pageFooter(commands, index, maxCommands, menu,
             "Up/Down changes animal   Cross returns to the list. " &
             "Buying and selling stay in Marnie's shop.")

proc drawAnimals(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                 menu: layout.Rect, pages: MenuPages, data: MenuData,
                 atlas: AnimalAtlas) =
  let r = contentRect(menu)
  if data.animals.len == 0:
    label(commands, index, maxCommands, r.x, r.y,
          "No animals are saved in this game.", 2, DimText)
    pageFooter(commands, index, maxCommands, menu,
               "Animals come from the <animals> entries of saved buildings.")
    return
  if pages.animals.detail:
    drawAnimalDetail(commands, index, maxCommands, menu, pages, data, atlas)
    return
  let focus = pages.animals.focusedAnimal(data)
  var y = r.y
  let visible = visibleRows(r)
  let first = max(0, min(pages.animals.nav.scroll, max(0, data.animals.len - 1)))
  for i in 0 ..< min(visible, data.animals.len - first):
    let animalIndex = first + i
    let animal = data.animals[animalIndex]
    let newBuilding = animalIndex == 0 or
      data.animals[animalIndex - 1].buildingIndex != animal.buildingIndex
    drawAnimalRow(commands, index, maxCommands, r, y, animal,
                  animalIndex == focus, newBuilding, atlas)
    y += PageRowPitch
  pageFooter(commands, index, maxCommands, menu,
             "Up/Down animal   Left/Right building   Cross details" &
             rangeText(first, visible, data.animals.len))

proc shortPower(name: string): string =
  ## Grid cells are ~90 px wide; keep the first word plus initials.
  let space = name.find(' ')
  if space < 0: name
  elif space <= 6: name[0 .. space] & "..."
  else: name[0 ..< 6] & ".."

proc drawPowers(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                menu: layout.Rect, pages: MenuPages, data: MenuData) =
  let r = contentRect(menu)
  let focus = pages.powers.focusedPower(data)
  for i, power in data.powers:
    let cell = powerCell(i)
    let x = r.x + cell.x
    let y = r.y + cell.y
    # Vanilla draws a 64x64 icon and shadows it until its UnlockedCondition
    # passes (PowersTab.cs:71-77): owned powers read bright, locked ones dim.
    index = cint(uiBlend(commands, int(index), int(maxCommands), cint(uiPx(x)),
                        cint(uiPx(y)), cint(uiSpan(x, x + cell.w)),
                        cint(uiSpan(y, y + cell.h)),
                        if i == focus: FocusBlend
                        elif power.owned: RowBlend else: 0x28FFFFFF'u32))
    label(commands, index, maxCommands, x + 6, y + 4,
          (if power.owned: "[x]" else: "?"), 1,
          if power.owned: GoodText else: DimText)
    label(commands, index, maxCommands, x + 4, y + 40,
          shortPower(power.name), 1, if power.owned: TextColor else: DimText)
  if data.powers.len == 0:
    label(commands, index, maxCommands, r.x, r.y,
          "No power data in this save.", 2, DimText)
  elif focus >= 0:
    let power = data.powers[focus]
    let detailY = r.y + powerGridRows(data.powers.len) * PowersCellPitch + 8
    # performHoverAction shows the label only for unlocked powers and "???"
    # otherwise (PowersTab.cs:96-101); we have no icon atlas, so the name is
    # the identity and the lock state is spelled out.
    label(commands, index, maxCommands, r.x, detailY,
          fit(fontSprite, (if power.owned: power.name else: "???") &
              (if power.owned: "  (owned)" else: "  (not owned)"), r.w,
              vanillaScale(fontSprite, 2)),
          2, TextColor)
  pageFooter(commands, index, maxCommands, menu,
             "Special items derived from vanilla mail flags " &
             "(Farmer.cs:1324-1450).")

proc drawOptions(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                 menu: layout.Rect, options: MenuOptions) =
  const OptionPitch = 52
  const OptionRowH = 48
  let r = contentRect(menu)
  let rows = options.optionRows
  let small = vanillaScale(fontSmall, 1)
  var y = r.y
  for i, optionRow in rows:
    let focused = i == options.cursor
    index = cint(row(commands, index, maxCommands, r.x, y, r.w,
                     OptionRowH, focused))
    label(commands, index, maxCommands, r.x + 12, y + 2, optionRow.label, 2,
          TextColor)
    let valueW = textUi(fontSmall, optionRow.valueText, small)
    label(commands, index, maxCommands, r.x + r.w - valueW - 12, y + 10,
          optionRow.valueText, 1, TextColor)
    if optionRow.kind == okSlider:
      let value = case optionRow.id
        of optMasterVolume: options.masterVolume
        of optMusicVolume: options.musicVolume
        of optSfxVolume: options.sfxVolume
        else: 0
      gauge(commands, index, maxCommands, r.x + 12, y + 40, r.w - 24, 5,
            value, 100)
    y += OptionPitch
  if options.cursor >= 0 and options.cursor < rows.len:
    pageFooter(commands, index, maxCommands, menu,
               rows[options.cursor].detail)

proc drawCrafting(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
                  menu: layout.Rect, selected: int, data: MenuData,
                  items: MapAtlas = MapAtlas()) =
  let r = contentRect(menu)
  let entries = data.learnedCrafting
  let small = vanillaScale(fontSmall, 1)
  label(commands, index, maxCommands, r.x, r.y,
        "Known recipes: " & $entries.len, 2, TextColor)
  let listTop = r.y + PageRowPitch
  let visible = max(1, (r.y + r.h - listTop) div PageRowPitch)
  let first = max(0, selected - visible + 1)
  var y = listTop
  for i in 0 ..< min(visible, entries.len - first):
    let entryIndex = first + i
    let entry = entries[entryIndex]
    index = cint(row(commands, index, maxCommands, r.x, y, r.w,
                     PageRowHeight, entryIndex == selected))
    var labelX = r.x + 12
    if entry.itemId.len > 0 and items.width > 0:
      # Product icon in front of the recipe name (CraftingPage draws the
      # crafted item next to it).
      let src = objectSourceRect(entry.itemId)
      if src.isSome:
        let cell = src.get
        let mapped = spriteUv(cell.x, cell.y, cell.w, cell.h, items.width,
                              items.height, RhiUvScale)
        if mapped.u1 > mapped.u0 and mapped.v1 > mapped.v0:
          let table = cast[ptr UncheckedArray[RhiCmd]](commands)
          var command = table[int(index)]
          command.kind = rhiWithSlot(RhiKindTexturedQuadAlpha, items.slot)
          command.x = int32(uiPx(labelX))
          command.y = int32(uiPx(y + 4))
          command.w = int32(uiSpan(0, 28))
          command.h = int32(uiSpan(0, 28))
          command.u0 = mapped.u0
          command.v0 = mapped.v0
          command.u1 = mapped.u1
          command.v1 = mapped.v1
          command.color = 0xFFFFFFFF'u32
          table[int(index)] = command
          inc index
          labelX += 34
    label(commands, index, maxCommands, labelX, y + 2,
          (if entry.got: "[x] " else: "[ ] ") &
          fit(fontSmall, entry.name, r.w - (labelX - r.x) - 12, small), 1,
          if entry.got: TextColor else: DimText)
    y += PageRowPitch
  if entries.len == 0:
    label(commands, index, maxCommands, r.x, y,
          "No crafting recipes are learned yet.", 2, DimText)
  pageFooter(commands, index, maxCommands, menu,
             "Triangle in the world opens the crafting overlay; this tab " &
             "lists what you know.")

proc drawExit(commands: ptr RhiCmd, index: var cint, maxCommands: cint,
              menu: layout.Rect, cursor: int) =
  ## ExitPage keeps no confirmation in 1.6.15; the two buttons are title and
  ## desktop, centred horizontally, and Cross acts on the highlighted one.
  ## Vanilla places them at y+256-32 and y+384+8-32 with 96 px tall boxes
  ## (ExitPage.cs:20-32), i.e. 74 and 210 below the page body origin here.
  const ExitPitch = 136
  const ExitRowH = 96
  const ExitRowW = 360
  let r = contentRect(menu)
  let rowX = r.x + (r.w - ExitRowW) div 2
  var y = r.y + 74
  for i, name in ExitRowLabels:
    let focused = i == cursor
    index = cint(row(commands, index, maxCommands, rowX, y, ExitRowW,
                     ExitRowH, focused))
    let textW = textUi(fontSprite, name, vanillaScale(fontSprite, 2))
    label(commands, index, maxCommands,
          rowX + (ExitRowW - textW) div 2,
          y + (ExitRowH - 42) div 2, name, 2,
          if focused: TextColor else: DimText)
    y += ExitPitch
  pageFooter(commands, index, maxCommands, menu,
             "Cross selects the highlighted row; Circle closes the menu.")

proc drawMenuPages*(commands: ptr RhiCmd, count, maxCommands: cint,
                    tab: GameMenuTab, pages: MenuPages, data: MenuData,
                    options: MenuOptions, menu: layout.Rect,
                    selected: int, mapAtlas: MapAtlas = MapAtlas(),
                    socialPortrait: MapAtlas = MapAtlas(),
                    cursors: MapAtlas = MapAtlas(),
                    skillIcons: SkillIconAtlas = SkillIconAtlas(),
                    animalAtlas: AnimalAtlas = AnimalAtlas(),
                    items: MapAtlas = MapAtlas()): cint =
  ## Draws the content page under the tab strip. The shell (panel, tab icons,
  ## page title, backdrop) is render/menu_view's job.
  result = count
  var index = result
  case tab
  of gmInventory:
    discard  # menu_view owns the live inventory grid
  of gmSkills:
    drawSkills(commands, index, maxCommands, menu, pages, data, skillIcons)
  of gmSocial:
    drawSocial(commands, index, maxCommands, menu, pages, data,
               socialPortrait, cursors)
  of gmMap:
    drawMap(commands, index, maxCommands, menu, pages, data, mapAtlas)
  of gmCrafting:
    drawCrafting(commands, index, maxCommands, menu, selected, data, items)
  of gmAnimals:
    drawAnimals(commands, index, maxCommands, menu, pages, data, animalAtlas)
  of gmPowers:
    drawPowers(commands, index, maxCommands, menu, pages, data)
  of gmCollections:
    drawCollections(commands, index, maxCommands, menu, pages, data, items)
  of gmOptions:
    drawOptions(commands, index, maxCommands, menu, options)
  of gmExit:
    drawExit(commands, index, maxCommands, menu, selected)
  result = index
