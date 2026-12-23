## Social page (StardewValley.Menus/SocialPage.cs).
##
## Vanilla lists villagers five at a time (`slotsOnPage = 5`,
## SocialPage.cs:145) with portrait, name, hearts and status. The port has the
## friendship records from <friendshipData>; wave 17 adds portraits (a strip
## composed by the host from the staged Portraits_* sheets) and the real
## Cursors heart cells. The page scrolls through all entries.

import ./pages_common

type
  SocialPageState* = object
    nav*: PageNav
    ## ProfileMenu stand-in: Cross on a villager opens the gift log, Circle or
    ## Cross again closes it, Up/Down walks the category tabs
    ## (ProfileMenu.cs:133-145).
    profileOpen*: bool
    profileCategory*: int

proc handleSocial*(state: var SocialPageState, input: GameMenuInput,
                   data: MenuData): bool =
  if state.profileOpen:
    if input.back or input.confirm:
      state.profileOpen = false
      state.profileCategory = 0
      return true
    if input.up or input.down:
      let categories =
        if state.nav.cursor >= 0 and state.nav.cursor < data.social.len:
          data.social[state.nav.cursor].giftLog.len
        else:
          0
      if categories > 0:
        state.profileCategory = (state.profileCategory +
          (if input.down: 1 else: -1) + categories) mod categories
        return true
    return false
  if input.confirm and data.social.len > 0:
    state.profileOpen = true
    state.profileCategory = 0
    return true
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

# --- Portrait and heart sprites (wave 17) -------------------------------------
#
# Vanilla lays the Social page out with a 112 px row pitch and draws each
# entry's mug shot 4x (SocialPage.cs:825 rowPosition, :411 CreateSpriteComponent).
# The mug-shot source rect comes from Data/Characters
# (NPC.cs:5251-5254 getMugShotSourceRect), which assetdump does not emit, so the
# port draws the neutral 64x64 portrait cell 1:1 instead: the visible width is
# the same 64 px as vanilla's 16x24 mug shot at 4x, and no face data is invented.
# The heart cells are the real Cursors sprites, so their geometry is exact.

const
  SocialPortraitCell* = 64    ## Width of one portrait frame.
  ## Mug-shot height: NPC.getMugShotSourceRect returns a 16x24 cell
  ## (NPC.cs:5251-5254) drawn at 4x by SocialPage.cs:411, so 64x96. The old
  ## 64x64 cell showed the whole neutral portrait frame instead.
  SocialPortraitCellH* = 96
  ## Row pitch: the 96 px portrait plus a 4 px gap (vanilla uses 112).
  SocialPortraitPitch* = 100
  SocialHeartStep* = 32       ## Vanilla heart pitch: 7 px cell at 4x + gap
                              ## (SocialPage.cs:826).
  SocialHeartW* = 7           ## Cursors source cell (SocialPage.cs:826).
  SocialHeartH* = 6
  SocialHeartScale* = 4       ## Vanilla draws hearts at 4x.
  SocialHeartFilledX* = 211   ## Cursors column of a full heart.
  SocialHeartEmptyX* = 218    ## Cursors column of an empty heart.
  SocialHeartY* = 428         ## Cursors row of every heart cell.
  ## Gift / talked-today pips: Cursors (227,425,9,9), the right cell once the
  ## day's or week's gift is spent (SocialPage.cs:716-724).
  SocialGiftW* = 9
  SocialGiftH* = 9
  SocialGiftX* = 227
  SocialGiftY* = 425

type
  HeartCell* = object
    ## One 7x6 Cursors heart cell: which column to sample and whether vanilla
    ## darkens it (the datable-but-not-dating gate).
    srcX*: int
    dim*: bool

proc heartCell*(hearts, index: int, romanceable = false, dating = false,
                married = false): HeartCell =
  ## SocialPage.drawNPCSlotHeart (SocialPage.cs:814-831): a heart is full when
  ## its index is below the heart level, or when the NPC is romanceable but
  ## neither dating nor married and the heart is past 8 (the "locked" pair).
  ## The locked cells are drawn darkened while they sit in the first row.
  let locked = romanceable and not dating and not married and index >= 8
  let filled = index < hearts or locked
  result.srcX = if filled: SocialHeartFilledX else: SocialHeartEmptyX
  result.dim = locked and index < 10

proc heartCellCount*(hearts: int, romanceable = false, dating = false,
                     married = false): int =
  ## How many cells the row draws: vanilla draws at least ten, and a spouse
  ## can reach fourteen (`max(Utility.GetMaximumHeartsForCharacter(..), 10)`,
  ## SocialPage.cs:809). The port only knows the ten-heart friendship scale,
  ## so it never invents the extra spouse row.
  discard hearts
  discard romanceable
  discard dating
  discard married
  10

proc portraitSourceY*(rowIndex: int): int =
  ## Top of one portrait cell inside the composed strip. The strip stacks the
  ## visible rows in draw order, so row i is exactly cell i.
  max(0, rowIndex) * SocialPortraitCellH

proc relationshipAfterEight*(romanceable, dating, married: bool): bool =
  ## The vanilla "locked heart" condition, kept as its own predicate so the
  ## host and the renderer agree on it.
  romanceable and not dating and not married
