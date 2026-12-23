## Options page (StardewValley.Menus/OptionsPage.cs + the Options* widgets).
##
## Vanilla builds the page from OptionsElement widgets: sliders, checkboxes,
## +/- selectors and dropdowns (OptionsElement.cs:43-133, OptionsSlider.cs,
## OptionsCheckbox.cs, OptionsPlusMinus.cs). The port keeps the same shape but
## only exposes settings that really exist in the engine:
##
## - master/music/sound volume -> bones_audio's volume setters,
## - UI scale -> ui/ui_scale (auto follows the host's 720p/1080p policy),
## - auto-run -> the Session flag vanilla defaults to on (Options.cs:679).
##
## Nothing here touches the platform: the page mutates pure state and the host
## applies it, so the host suite can pin every rule without audio or RSX.

import ./pages_common

type
  OptionId* = enum
    optMasterVolume
    optMusicVolume
    optSfxVolume
    optUiScale
    optAutoRun
    optPinToolbar

  OptionKind* = enum
    okSlider
    okChoice
    okToggle

  OptionRow* = object
    id*: OptionId
    label*: string
    kind*: OptionKind
    valueText*: string
    detail*: string

  MenuOptions* = object
    cursor*: int
    masterVolume*: int   ## 0..100
    musicVolume*: int
    sfxVolume*: int
    uiScaleMode*: int    ## 0 auto, 1 force 100%, 2 force 150%
    autoRun*: bool
    pinToolbar*: bool    ## Options.cs:205 pinToolbarToggle, default false

const
  UiScaleChoices* = ["Auto", "100%", "150%"]
  VolumeStep* = 5

proc initMenuOptions*(): MenuOptions =
  ## Mirrors audioBoot's defaults (platform/audio.nim:53-55) and the vanilla
  ## auto-run default, so the page starts in sync with the engine.
  MenuOptions(cursor: 0, masterVolume: 100, musicVolume: 55, sfxVolume: 90,
              uiScaleMode: 0, autoRun: true, pinToolbar: false)

proc uiScaleLabel*(mode: int): string =
  UiScaleChoices[max(0, min(mode, UiScaleChoices.high))]

proc optionRows*(o: MenuOptions): seq[OptionRow] =
  result = @[
    OptionRow(id: optMasterVolume, label: "Master Volume", kind: okSlider,
              valueText: $o.masterVolume & "%",
              detail: "Overall loudness of music and sound effects."),
    OptionRow(id: optMusicVolume, label: "Music Volume", kind: okSlider,
              valueText: $o.musicVolume & "%",
              detail: "Volume of the background music."),
    OptionRow(id: optSfxVolume, label: "Sound Volume", kind: okSlider,
              valueText: $o.sfxVolume & "%",
              detail: "Volume of tools, footsteps and menu cues."),
    OptionRow(id: optUiScale, label: "UI Scale", kind: okChoice,
              valueText: uiScaleLabel(o.uiScaleMode),
              detail: "Auto is vanilla's default 100%; 150% enlarges the UI."),
    OptionRow(id: optAutoRun, label: "Auto Run", kind: okToggle,
              valueText: (if o.autoRun: "On" else: "Off"),
              detail: "Hold nothing to run; walks at run speed while moving."),
    OptionRow(id: optPinToolbar, label: "Pin Toolbar", kind: okToggle,
              valueText: (if o.pinToolbar: "On" else: "Off"),
              detail: "Keep the toolbar at the bottom; off lets it follow " &
                      "the farmer to the top of the screen.")]

proc focusedOption*(o: MenuOptions): OptionId =
  let rows = o.optionRows
  if rows.len == 0: optMasterVolume
  else: rows[max(0, min(o.cursor, rows.high))].id

proc adjustOption*(o: var MenuOptions, id: OptionId, delta: int): bool =
  ## Applies one +/- step to a widget. Returns true when the value changed.
  case id
  of optMasterVolume:
    let v = max(0, min(100, o.masterVolume + delta * VolumeStep))
    result = v != o.masterVolume
    o.masterVolume = v
  of optMusicVolume:
    let v = max(0, min(100, o.musicVolume + delta * VolumeStep))
    result = v != o.musicVolume
    o.musicVolume = v
  of optSfxVolume:
    let v = max(0, min(100, o.sfxVolume + delta * VolumeStep))
    result = v != o.sfxVolume
    o.sfxVolume = v
  of optUiScale:
    let v = ((o.uiScaleMode + delta) mod UiScaleChoices.len +
             UiScaleChoices.len) mod UiScaleChoices.len
    result = v != o.uiScaleMode
    o.uiScaleMode = v
  of optAutoRun:
    if delta != 0:
      o.autoRun = not o.autoRun
      result = true
  of optPinToolbar:
    if delta != 0:
      o.pinToolbar = not o.pinToolbar
      result = true

proc handleOptions*(o: var MenuOptions, input: GameMenuInput): bool =
  ## Up/down move between widgets; left/right adjust; Cross also adjusts
  ## (the console has no mouse, so Cross is the click on the focused widget).
  if input.up or input.down:
    let before = o.cursor
    o.cursor = max(0, min(o.cursor + (if input.down: 1 else: -1),
                         o.optionRows.len - 1))
    return o.cursor != before
  if input.left or input.right:
    return o.adjustOption(o.focusedOption,
                          (if input.right: 1 else: 0) - (if input.left: 1 else: 0))
  if input.confirm:
    let id = o.focusedOption
    return o.adjustOption(id, if id == optAutoRun: 1 else: 1)
  false
