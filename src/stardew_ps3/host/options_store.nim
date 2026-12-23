## Persisted player preferences (UI scale, volumes, auto-run).
##
## Vanilla keeps these in `startup_preferences`, an XML-serialized
## StartupPreferences whose `clientOptions` field is the Options object
## (StartupPreferences.cs:12-37; Options.cs:1110,1230). The port reuses the
## same file name and install-root location but writes a tiny line-based
## format instead of the full XML document: the save lane owns save_xml and a
## second XML schema next to save.xml would only add round-trip risk.
##
## Everything here is pure text handling except loadOptions/saveOptions,
## which go through the platform fileio boundary (no std/os, so it builds for
## the PS3). A missing, unreadable or corrupt file never fails the boot: the
## decoder keeps the caller's defaults per field and clamps every number.

import std/strutils

import ../ui/pages_options
import ../fileio

const
  OptionsFileName* = "startup_preferences"
  OptionsHeader* = "# Stardew Valley PS3 preferences v1"

proc optionsPath*(installRoot: string): string =
  ## The settings file lives next to save.xml in the install root.
  if installRoot.len == 0: OptionsFileName
  else: installRoot & "/" & OptionsFileName

proc encodeOptions*(o: MenuOptions): string =
  ## Deterministic key=value text. The cursor is transient and not written.
  result = OptionsHeader & "\n"
  result.add "ui_scale=" & $o.uiScaleMode & "\n"
  result.add "master_volume=" & $o.masterVolume & "\n"
  result.add "music_volume=" & $o.musicVolume & "\n"
  result.add "sfx_volume=" & $o.sfxVolume & "\n"
  result.add "auto_run=" & (if o.autoRun: "1" else: "0") & "\n"
  result.add "pin_toolbar=" & (if o.pinToolbar: "1" else: "0") & "\n"

proc parseIntOr(s: string, fallback: int): int =
  try:
    parseInt(s)
  except ValueError:
    fallback

proc clampInt(value, lo, hi: int): int =
  max(lo, min(hi, value))

proc decodeOptions*(text: string, fallback: MenuOptions): MenuOptions =
  ## Parses the format above. Unknown keys, comment lines and malformed
  ## entries are ignored; each field falls back independently, so a file with
  ## one bad line still restores the rest. Out-of-range numbers are clamped
  ## and the cursor always starts at the top of the page.
  result = fallback
  result.cursor = 0
  for rawLine in text.splitLines:
    let line = rawLine.strip
    if line.len == 0 or line[0] == '#':
      continue
    let eq = line.find('=')
    if eq <= 0:
      continue
    let key = line[0 ..< eq].strip.toLowerAscii
    let value = line[eq + 1 .. ^1].strip
    case key
    of "ui_scale":
      result.uiScaleMode = clampInt(parseIntOr(value, fallback.uiScaleMode), 0,
                                    UiScaleChoices.high)
    of "master_volume":
      result.masterVolume = clampInt(parseIntOr(value, fallback.masterVolume),
                                     0, 100)
    of "music_volume":
      result.musicVolume = clampInt(parseIntOr(value, fallback.musicVolume),
                                    0, 100)
    of "sfx_volume":
      result.sfxVolume = clampInt(parseIntOr(value, fallback.sfxVolume), 0, 100)
    of "auto_run":
      case value.toLowerAscii
      of "1", "true", "on", "yes": result.autoRun = true
      of "0", "false", "off", "no": result.autoRun = false
      else: discard
    of "pin_toolbar":
      case value.toLowerAscii
      of "1", "true", "on", "yes": result.pinToolbar = true
      of "0", "false", "off", "no": result.pinToolbar = false
      else: discard
    else:
      discard

proc loadOptions*(installRoot: string, fallback: MenuOptions): MenuOptions =
  ## Reads the preferences file. Absent or unreadable -> fallback unchanged
  ## (readTextFile already maps both to "").
  let text = readTextFile(optionsPath(installRoot))
  if text.len == 0: fallback
  else: decodeOptions(text, fallback)

proc saveOptions*(installRoot: string, o: MenuOptions): bool =
  ## Crash-safe write through fileio.writeAtomic. A read-only install root
  ## returns false; callers treat that as "keep playing with the live value".
  writeTextFile(optionsPath(installRoot), encodeOptions(o))
