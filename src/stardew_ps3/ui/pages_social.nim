## Social page (StardewValley.Menus/SocialPage.cs).
##
## Vanilla lists villagers five at a time (`slotsOnPage = 5`,
## SocialPage.cs:145) with portrait, name, hearts and status. The port has the
## friendship records from <friendshipData> and no portraits for the list, so
## each row is name + hearts + status, and the page scrolls through all entries.

import ./pages_common

type
  SocialPageState* = object
    nav*: PageNav

proc handleSocial*(state: var SocialPageState, input: GameMenuInput,
                   data: MenuData): bool =
  if input.up or input.down:
    let before = state.nav.cursor
    state.nav.moveCursor(data.social.len, (if input.down: 1 else: -1),
                         SocialSlotsPerPage)
    return state.nav.cursor != before
  false

proc pageOf*(state: SocialPageState): int =
  state.nav.cursor div SocialSlotsPerPage

proc pageCount*(data: MenuData): int =
  if data.social.len == 0: 1
  else: (data.social.len + SocialSlotsPerPage - 1) div SocialSlotsPerPage

proc visibleEntries*(state: SocialPageState, data: MenuData): tuple[first, count: int] =
  ## First entry and how many fit on the current page.
  let first = state.pageOf * SocialSlotsPerPage
  (first: first, count: max(0, min(SocialSlotsPerPage, data.social.len - first)))

proc heartsText*(hearts: int): string =
  ## ASCII heart meter: the baked font has no heart glyph yet.
  result = ""
  for i in 0 ..< 10:
    result.add((if i < hearts: '#' else: '.'))
