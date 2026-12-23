## Pure state for the MasteryTrackerMenu (MasteryTrackerMenu.cs).
##
## Vanilla opens one menu per Mastery Cave pedestal: whichSkill == -1 is the
## overview ("Final Path", :529-538) and 0..4 is a reward track (:539-569),
## with the claim button at :179-186 and claimReward at :251-309. The port
## keeps that shape but adds pad navigation:
##   * overview: Left/Right (or Up/Down) selects one of the five tracks and
##     Cross opens it;
##   * track: Up/Down walks the reward rows, Cross claims when a level is
##     available and the track is unclaimed, Circle closes.
## The host owns the actual reward grant; this module only decides what the
## press means.

import std/tables
import ../sim/mastery

type
  MasteryPage* = enum
    mpOverview
    mpTrack

  MasteryMenuInput* = object
    up*, down*, left*, right*: bool
    confirm*, back*: bool

  MasteryMenuAction* = enum
    mmaNone
    mmaChanged
    mmaClose
    mmaOpenTrack
    mmaClaim

  MasteryMenuData* = object
    ## Snapshot the host builds from the live stats table.
    state*: MasteryState
    available*: int   ## getCurrentMasteryLevel() - masteryLevelsSpent

  MasteryMenuState* = object
    open*: bool
    page*: MasteryPage
    track*: MasterySkill
    cursor*: int
    notice*: string
    noticeTicks*: int
    ## Milliseconds into the plaque/candle claim animation, -1 when idle
    ## (MasteryTrackerMenu.cs:280-309).
    claimElapsedMs*: int

const MasteryTrackCount* = ord(high(MasterySkill)) + 1

# --- claim presentation ----------------------------------------------------
# MasteryTrackerMenu.cs:280-309 increments masteryLevelsSpent, stamps the
# skill plaque (:282 addSkillFlairPlaque) and, when the fifth plaque is
# complete, schedules the spirit candles and the completion toast:
#   :296 addSpiritCandles() after 500 ms
#   :299 freezePause 2000
#   :301 grandpas_theme after 2000 ms
#   :305 the toast + newArtifact sound after 4000 ms
# addSpiritCandles (:311-336) places five candles at (58,67), (88,51),
# (120,51), (152,51), (183,67) with 500..1300 ms delays and the Grandpa hat
# at (61,82) after 250 ms. addSkillFlairPlaque (:356-406) places one plaque
# per track. The port draws simple shapes for these sprites (no extra sheet),
# but keeps the exact timings and positions so the sequence matches.

const
  MasteryClaimAnimMs* = 4000
  MasteryCandleDelays* = [500, 700, 900, 1100, 1300]
  MasteryCandlePoints* = [(58, 67), (88, 51), (120, 51), (152, 51), (183, 67)]
  MasteryHatPoint* = (61, 82)
  MasteryHatDelayMs* = 250
  MasteryThemeDelayMs* = 2000
  MasteryToastDelayMs* = 4000

  ## Verified source rectangles (game pixels) for the claim art.
  ## addCandle (MasteryTrackerMenu.cs:338-356) draws an 8x8 cell of
  ## LooseSprites/Cursors; the hat and the plaques come from
  ## LooseSprites/Cursors_1_6 (:318, :356-406), and the reward-row mastery
  ## icon plus the claim button are also Cursors_1_6 (:52-181).
  MasteryCandleSrc* = (x: 536, y: 1945, w: 8, h: 8)
  MasteryHatSrc* = (x: 483, y: 0, w: 29, h: 27)
  MasteryRewardIconSrc* = (x: 103, y: 90, w: 17, h: 16)
  MasteryClaimButtonSrc* = (x: 0, y: 123, w: 42, h: 21)

type
  MasteryCandle* = object
    x*, y*: int
    delayMs*: int
  MasteryPlaque* = object
    skill*: MasterySkill
    x*, y*, w*, h*: int
    srcX*, srcY*: int
    delayMs*: int
  MasterySpriteKind* = enum
    mskCandle   ## LooseSprites/Cursors cell (CursorsSlot)
    mskHat      ## LooseSprites/Cursors_1_6
    mskPlaque   ## LooseSprites/Cursors_1_6
  MasterySprite* = object
    ## One sprite of the claim shrine in vanilla 4x game-pixel coordinates.
    ## The renderer scales them into the panel; keeping the raw coordinates
    ## here lets the host suite pin them against the decompilation.
    kind*: MasterySpriteKind
    skill*: MasterySkill
    srcX*, srcY*, srcW*, srcH*: int
    x*, y*: int
  MasteryPresentation* = object
    ## What the claim animation shows at one moment.
    visibleCandles*: int
    showHat*: bool
    playTheme*: bool
    showToast*: bool
    completed*: bool

proc masteryCandles*(): seq[MasteryCandle] =
  for i in 0 ..< MasteryCandlePoints.len:
    result.add MasteryCandle(x: MasteryCandlePoints[i][0],
                             y: MasteryCandlePoints[i][1],
                             delayMs: MasteryCandleDelays[i])

proc masteryPlaque*(skill: MasterySkill): MasteryPlaque =
  ## addSkillFlairPlaque's switch (MasteryTrackerMenu.cs:356-406). Sizes and
  ## origins are the decompiled 4x game-pixel values.
  result = MasteryPlaque(skill: skill, delayMs: 0)
  # MasteryTrackerMenu.cs:356-406: the source rectangle's origin and size are
  # the decompiled values; x/y are the destination in 4x game pixels.
  case skill
  of msCombat:
    result.x = 53; result.y = 75; result.w = 9; result.h = 21
    result.srcX = 0; result.srcY = 59
  of msForaging:
    result.x = 82; result.y = 61; result.w = 10; result.h = 21
    result.srcX = 10; result.srcY = 59
  of msFarming:
    result.x = 113; result.y = 61; result.w = 15; result.h = 21
    result.srcX = 21; result.srcY = 59
  of msFishing:
    result.x = 143; result.y = 63; result.w = 16; result.h = 21
    result.srcX = 37; result.srcY = 59
  of msMining:
    result.x = 175; result.y = 75; result.w = 16; result.h = 21
    result.srcX = 54; result.srcY = 59

proc allMasteryPlaquesClaimed*(claimed: set[MasterySkill]): bool =
  ## hasCompletedAllMasteryPlaques (MasteryTrackerMenu.cs:408-416).
  for skill in MasterySkill:
    if skill notin claimed:
      return false
  true

proc masteryPresentation*(claimed: set[MasterySkill],
                          elapsedMs: int): MasteryPresentation =
  ## `elapsedMs` < 0 means "not animating": a save that already has every
  ## plaque shows the finished shrine instantly (addSpiritCandles(instant)).
  result.completed = allMasteryPlaquesClaimed(claimed)
  if not result.completed:
    return
  if elapsedMs < 0:
    result.visibleCandles = MasteryCandleDelays.len
    result.showHat = true
    result.playTheme = false
    result.showToast = false
    return
  for delay in MasteryCandleDelays:
    if elapsedMs >= delay:
      inc result.visibleCandles
  result.showHat = elapsedMs >= MasteryHatDelayMs
  result.playTheme = elapsedMs >= MasteryThemeDelayMs
  result.showToast = elapsedMs >= MasteryToastDelayMs

proc masteryShrineSprites*(claimed: set[MasterySkill],
                           elapsedMs: int): seq[MasterySprite] =
  ## Every sprite the claim shrine shows at `elapsedMs` (-1 = finished
  ## shrine). Plaques are permanent once a track is claimed
  ## (addSkillFlairPlaque); candles and the hat follow masteryPresentation's
  ## delays. Coordinates stay in vanilla 4x game pixels.
  for skill in MasterySkill:
    if skill in claimed:
      let plaque = masteryPlaque(skill)
      result.add MasterySprite(kind: mskPlaque, skill: skill,
        srcX: plaque.srcX, srcY: plaque.srcY, srcW: plaque.w, srcH: plaque.h,
        x: plaque.x, y: plaque.y)
  let presentation = masteryPresentation(claimed, elapsedMs)
  if not presentation.completed:
    return
  for i in 0 ..< presentation.visibleCandles:
    result.add MasterySprite(kind: mskCandle,
      srcX: MasteryCandleSrc.x, srcY: MasteryCandleSrc.y,
      srcW: MasteryCandleSrc.w, srcH: MasteryCandleSrc.h,
      x: MasteryCandlePoints[i][0], y: MasteryCandlePoints[i][1])
  if presentation.showHat:
    result.add MasterySprite(kind: mskHat,
      srcX: MasteryHatSrc.x, srcY: MasteryHatSrc.y,
      srcW: MasteryHatSrc.w, srcH: MasteryHatSrc.h,
      x: MasteryHatPoint[0], y: MasteryHatPoint[1])

proc masterySkillName*(skill: MasterySkill): string =
  ## The names SkillsPage and the reward strings use.
  case skill
  of msFarming: "Farming"
  of msFishing: "Fishing"
  of msForaging: "Foraging"
  of msMining: "Mining"
  of msCombat: "Combat"

proc masterySkillFromName*(name: string): MasterySkill =
  ## MasteryCave_Farming etc. (GameLocation.cs:8774-8798). Unknown names fall
  ## back to farming; callers only pass the six pedestal action suffixes.
  case name
  of "Fishing": msFishing
  of "Foraging": msForaging
  of "Mining": msMining
  of "Combat": msCombat
  else: msFarming

proc masteryMenuData*(stats: Table[string, int]): MasteryMenuData =
  result.state = masteryState(stats)
  result.available = masteryLevelsAvailable(result.state.exp,
                                            result.state.levelsSpent)

proc canClaimTrack*(data: MasteryMenuData, skill: MasterySkill): bool =
  ## MasteryTrackerMenu.cs:177-186: an unspent level AND a claim button (the
  ## button is only built when the track's stat is 0, :179).
  data.available > 0 and skill notin data.state.claimed

proc openMasteryMenu*(state: var MasteryMenuState, which = -1) =
  ## which == -1 is the overview pedestal, 0..4 a skill pedestal
  ## (MasteryTrackerMenu.cs:30, :8769-8798).
  state.open = true
  state.cursor = 0
  state.notice = ""
  state.noticeTicks = 0
  state.claimElapsedMs = -1
  if which < 0 or which >= MasteryTrackCount:
    state.page = mpOverview
    state.track = msFarming
  else:
    state.page = mpTrack
    state.track = MasterySkill(which)

proc closeMasteryMenu*(state: var MasteryMenuState) =
  state.open = false

proc shiftTrack*(skill: MasterySkill, delta: int): MasterySkill =
  MasterySkill(max(0, min(ord(skill) + delta, MasteryTrackCount - 1)))

proc rewardRows*(skill: MasterySkill): int =
  masteryRewards(skill).len

proc clampCursor*(state: var MasteryMenuState) =
  let rows = rewardRows(state.track)
  state.cursor =
    if rows <= 0: 0
    else: max(0, min(state.cursor, rows - 1))

proc handle*(state: var MasteryMenuState, input: MasteryMenuInput,
             data: MasteryMenuData): MasteryMenuAction =
  ## One edge of pad input. The host applies mmaClaim/mmaOpenTrack.
  if not state.open:
    return mmaNone
  if input.back:
    state.closeMasteryMenu()
    return mmaClose
  case state.page
  of mpOverview:
    let delta = (if input.right or input.down: 1 else: 0) -
                (if input.left or input.up: 1 else: 0)
    if delta != 0:
      let next = shiftTrack(state.track, delta)
      if next != state.track:
        state.track = next
        return mmaChanged
      return mmaNone
    if input.confirm:
      state.page = mpTrack
      state.cursor = 0
      return mmaOpenTrack
    mmaNone
  of mpTrack:
    if input.up or input.down:
      let rows = rewardRows(state.track)
      let next = max(0, min(state.cursor + (if input.down: 1 else: -1),
                            max(0, rows - 1)))
      if next != state.cursor:
        state.cursor = next
        return mmaChanged
      return mmaNone
    if input.confirm:
      if canClaimTrack(data, state.track):
        return mmaClaim
      return mmaNone
    mmaNone

proc tickNotice*(state: var MasteryMenuState) =
  if state.noticeTicks > 0:
    dec state.noticeTicks
    if state.noticeTicks == 0:
      state.notice = ""

proc tickClaimAnimation*(state: var MasteryMenuState, deltaMs = 16) =
  ## Advances the claim timeline; stops right after the toast delay. The host
  ## calls it once per fixed step while the panel is open.
  if state.claimElapsedMs < 0:
    return
  state.claimElapsedMs += deltaMs
  if state.claimElapsedMs > MasteryClaimAnimMs:
    state.claimElapsedMs = -1
