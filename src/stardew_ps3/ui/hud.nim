## Vanilla DayTimeMoneyBox geometry and text formatting (DayTimeMoneyBox.cs).
## Pure presentation math: source rectangles, draw offsets and string builders
## only, so the host suite can assert clock/dollars formatting and the icon
## rectangles without any texture or RSX. The actual quad emission lives in
## ps3_main, which owns slot indices and the command buffer.

import ./ui_scale

type
  SrcRect* = tuple[x, y, w, h: int]

const
  ## Clock face cell and scale (DayTimeMoneyBox.cs:83, drawn 4x at :360).
  ClockFaceSrc*: SrcRect = (333, 431, 71, 43)
  ClockScale* = 4

  ## Icons pulled off the same Cursors atlas (DayTimeMoneyBox.cs:389-397).
  SeasonIconSrc*: SrcRect = (406, 441, 12, 8)   ## + seasonIndex * 8 in y
  WeatherIconSrc*: SrcRect = (317, 421, 12, 8)  ## + 12 * weatherIcon in x

  ## Money chrome (DayTimeMoneyBox.cs:276) and its dial digits
  ## (MoneyDial.cs:128-140, numDigits 8, digit pitch 24px, Color.Maroon).
  MoneyBoxSrc*: SrcRect = (340, 472, 65, 17)
  MoneyDigitSrc*: SrcRect = (286, 502, 5, 8)
  MoneyDigitHeight* = 8
  MoneyDigitPitch* = 24
  MoneyNumDigits* = 8

  ## Anchors inside the face, in unscaled source pixels, used to centre the
  ## date and time text (DayTimeMoneyBox.cs:389-390 and :494-497). They are
  ## 720p UI-space values; consumers map them through ui_scale.
  DateAnchorX* = 333 * 0.5625
  DateAnchorY* = 431 * 0.1
  TimeAnchorX* = 333 * 0.55
  TimeAnchorY* = 431 * 0.31

  ## Text colours (Game1.cs:2256-2257). XNA's `new Color(r, g, b)` sets the
  ## alpha to 255, so these carry an opaque 0xFF alpha byte; the rsx2d BLEND
  ## pass skips any command whose alpha byte is zero (ps3_rsx2d.c draw loop),
  ## which made an alpha-less value render the text invisible.
  TextColor* = 0xFF221122'u32       ## Color(34, 17, 34), A=255
  TextShadowColor* = 0xFFCE9C5F'u32 ## Color(206, 156, 95), A=255
  ## Utility.drawTextWithShadow uses this darker shadow (Game1.cs:2258,
  ## `new Color(221, 148, 84)`) while textShadowColor above is the plain
  ## dialogue-box shadow.
  TextShadowDarkerColor* = 0xFFDD9454'u32
  ## Clock time once it is past midnight (DayTimeMoneyBox.cs:496: Color.Red).
  TimeLateColor* = 0xFFFF0000'u32

  ## Top-right pin of the clock box (DayTimeMoneyBox.cs:543-545:
  ## `new Vector2(Game1.uiViewport.Width - 300, 8f)`), in 720p UI space.
  ClockRightInset* = 300
  ClockTopInset* = 8

  ## Day-name table `_shortDayDisplayName` indexed by `dayOfMonth % 7`
  ## (Game1.cs:740, :10416-10423; filled from StringsFromCSFiles keys
  ## Game1.cs.3042..3048). Spring 1 = Monday => index 1, so index 0 is Sunday.
  ShortDayNames* = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

proc clockOrigin*(screenWidth: int): tuple[x, y: int] =
  ## updatePosition pins the box to the top-right (DayTimeMoneyBox.cs:543-545:
  ## `new Vector2(Game1.uiViewport.Width - 300, 8f)`). The 300 and 8 are UI-space
  ## offsets, so they go through the scale point while the screen edge stays an
  ## exact anchor.
  (screenWidth - uiPx(ClockRightInset), uiPx(ClockTopInset))

proc clockOriginUi*(screenWidth: int): tuple[x, y: int] =
  ## The same pin in 720p UI space. Text goes through textCmds/rhiTextFont,
  ## which map their origin through ui_scale themselves; handing them an
  ## already-mapped (device) origin snapped it twice, so at 1080p the clock
  ## date/time landed past the right edge and were never drawn.
  (uiScreenWidth(screenWidth) - ClockRightInset, ClockTopInset)

proc shortDayName*(day: int): string =
  ## shortDayDisplayNameFromDayOfSeason (Game1.cs:10416-10423).
  if day < 0: "" else: ShortDayNames[day mod 7]

proc formatDate*(day: int): string =
  ## Default (Latin) branch of the date text (DayTimeMoneyBox.cs:376-383):
  ## `_lastDayOfMonthString + ". " + dayOfMonth`.
  shortDayName(day) & ". " & $day

proc formatClock*(timeOfDay: int): string =
  ## English 12-hour clock text (DayTimeMoneyBox.cs:407-485 default branch).
  ## `timeOfDay` is HHMM advancing in 10-minute steps, so minutes are always a
  ## multiple of 10 and the vanilla `_padZeros` quirk (append "0" when
  ## `timeOfDay % 100 == 0`) yields a two-digit minute field.
  let hundreds = timeOfDay div 100
  let minutes = timeOfDay mod 100
  let hours =
    if hundreds mod 12 == 0: "12"
    else: $ (hundreds mod 12)
  let minuteText = $minutes
  let pad = if minutes == 0: "0" else: ""
  let suffix = if timeOfDay < 1200 or timeOfDay >= 2400: "am" else: "pm"
  hours & ":" & minuteText & pad & " " & suffix

proc seasonIconSrc*(season: int): SrcRect =
  ## (406, 441 + seasonIndex * 8, 12, 8) (DayTimeMoneyBox.cs:389).
  (SeasonIconSrc.x, SeasonIconSrc.y + season * 8,
   SeasonIconSrc.w, SeasonIconSrc.h)

proc weatherIconSrc*(icon: int): SrcRect =
  ## (317 + 12 * weatherIcon, 421, 12, 8) (DayTimeMoneyBox.cs:397).
  (WeatherIconSrc.x + 12 * icon, WeatherIconSrc.y,
   WeatherIconSrc.w, WeatherIconSrc.h)

const GreenRainIcon* = 999
    ## updateWeatherIcon's sentinel for green rain (Game1.cs:9098). Vanilla
    ## draws it from Cursors_1_6; the port does not bind that sheet, so
    ## render/hud_view paints the ordinary rain cell tinted green instead.

type
  WeatherIconState* = object
    ## Every Game1 flag updateWeatherIcon reads (Game1.cs:9068-9099). Kept as
    ## one value object so the HUD cache and the host have a single key.
    snowing*, raining*, lightning*, debris*: bool
    greenRain*, wedding*, festival*: bool
    season*: int          ## 0 Spring, 1 Summer, 2 Fall, 3 Winter.

proc weatherIcon*(w: WeatherIconState): int =
  ## Game1.updateWeatherIcon (Game1.cs:9068-9099), branch for branch: snow
  ## wins over rain, spring/fall/winter debris have their own cells, a wedding
  ## day shows the heart, then lightning, festival and green rain override.
  if w.snowing:
    result = 7
  elif w.raining:
    result = 4
  elif w.debris and w.season == 0:
    result = 3
  elif w.debris and w.season == 2:
    result = 6
  elif w.debris and w.season == 3:
    result = 7
  elif w.wedding:
    result = 0
  else:
    result = 2
  if w.lightning:
    result = 5
  if w.festival:
    result = 1
  if w.greenRain:
    result = GreenRainIcon

proc weatherIcon*(isRaining, isStorm: bool): int =
  ## Compatibility overload for the pre-WeatherIconState call sites: rain ->
  ## 4, a storm -> 5, otherwise sun -> 2, which is exactly the old reduction.
  weatherIcon(WeatherIconState(raining: isRaining, lightning: isStorm))

proc moneyDigitSrc*(digit: int): SrcRect =
  ## Digit glyph for value d (MoneyDial.cs:128-130): `(286, 502 - d * 8, 5, 8)`.
  (MoneyDigitSrc.x, MoneyDigitSrc.y - digit * MoneyDigitHeight,
   MoneyDigitSrc.w, MoneyDigitSrc.h)

proc moneyDigits*(value: int): seq[tuple[digit, xOffset: int]] =
  ## The decimal digits MoneyDial lays out left-to-right from the dial origin,
  ## skipping leading zeros but always emitting the final digit
  ## (MoneyDial.cs:118-134). xOffset is the 24px-per-digit advance.
  let clamped = max(0, value)
  var digits: seq[int] = @[]
  var remaining = clamped
  while remaining > 0:
    digits.insert(remaining mod 10, 0)
    remaining = remaining div 10
  if digits.len == 0:
    digits.add 0
  result = @[]
  for i in 0 ..< digits.len:
    result.add (digit: digits[i], xOffset: i * MoneyDigitPitch)

proc moneyFieldOffset*(paintedDigits: int): int =
  ## X offset of the first painted digit inside MoneyDial's fixed numDigits
  ## field. draw() advances 24 px for every position, painted or not
  ## (MoneyDial.cs:118-140), so a 3-digit amount starts at column 5 of 8.
  (MoneyNumDigits - paintedDigits) * MoneyDigitPitch

# ---------------------------------------------------------------------------
# Toolbar placement (Toolbar.cs)
# ---------------------------------------------------------------------------

const
  ## Toolbar.cs:176-189. With no overscan Utility.makeSafeMarginY(8) returns
  ## 8, so yPositionOnScreen is `H + 8 - 8` at the bottom and
  ## `112 - 8 + 8` at the top. The backdrop sits at y-96-8 and the cells at
  ## y-96+8 (:197-200), which is where the 104/88 bottom insets and the 8/24
  ## top insets come from.
  ToolbarTopY* = 112
  ToolbarSafeMargin* = 8
  ToolbarTopBackdropY* = 8    ## 112 - 96 - 8
  ToolbarTopCellY* = 24      ## 112 - 96 + 8
  ToolbarBottomBackdropInset* = 104
  ToolbarBottomCellInset* = 88
  ToolbarBackdropW* = 800
  ToolbarBackdropH* = 96
  ToolbarCellPitch* = 64
  ToolbarCellCount* = 12
  ToolbarFirstCellX* = -384  ## from the viewport centre (Toolbar.cs:35)
  ToolbarBackdropX* = -400  ## 16 left of the first cell (Toolbar.cs:197)
  ## Toolbar.cs:166-168: a pinned toolbar fades to 33% near the bottom edge.
  ToolbarBottomFadeThreshold* = 192
  ToolbarPinnedMinTransparency* = 33

proc toolbarAtTop*(playerScreenY, viewportHeight: int, pinned: bool): bool =
  ## Toolbar.cs:162-189. Pinned keeps it at the bottom. Otherwise it jumps to
  ## the top while the player's screen Y is strictly past the viewport middle
  ## plus 64 px, so the bar never covers the farmer.
  if pinned:
    false
  else:
    playerScreenY > viewportHeight div 2 + 64

proc toolbarTransparency*(playerScreenY, viewportHeight: int,
                          pinned: bool): int =
  ## Percent, the steady state of Toolbar.cs:165-169: an unpinned toolbar is
  ## fully opaque; a pinned one fades to 33% while the player is within
  ## 192 device px of the bottom edge. Vanilla eases this over frames; the HUD
  ## is stateless per frame here, so the target value is used directly.
  if pinned and playerScreenY > viewportHeight - ToolbarBottomFadeThreshold:
    ToolbarPinnedMinTransparency
  else:
    100

proc scaleAlpha*(color: uint32, percent: int): uint32 =
  ## `Color.White * transparency` for the toolbar: keep the RGB channels and
  ## scale only the alpha byte (the rsx2d blend pass skips alpha 0).
  let alpha = int((color shr 24) and 0xFF'u32) * max(0, min(100, percent)) div 100
  (uint32(alpha) shl 24) or (color and 0x00FFFFFF'u32)

proc dimmedTextColor*(color: uint32): uint32 =
  ## Half each RGB channel but keep the alpha opaque, mirroring vanilla's
  ## `textColor * 0.5f` for the paused clock time (DayTimeMoneyBox.cs:497).
  ## The per-channel mask (0x00FEFEFE) prevents a raw `shr 1` from bleeding the
  ## low bit of one channel into the next, and the alpha must be re-asserted
  ## because the mask clears it (an alpha-0 blend rect is skipped entirely).
  ((color and 0x00FEFEFE'u32) shr 1) or 0xFF000000'u32
