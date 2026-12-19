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

const MasteryTrackCount* = ord(high(MasterySkill)) + 1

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
