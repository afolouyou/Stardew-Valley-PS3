## Layout helpers shared by the cutscene view and its tests.
##
## The cutscene scenes are authored at the C# logical resolution
## (Intro: viewport / pixelScale = 480x270 at 1080p; GrandpaStory: a 1294x730
## scene sheet). Keeping the arithmetic here, free of the renderer, lets the
## host suite pin the scaling and wrapping rules.

import std/strutils

const
  CutsceneBaseHeight* = 270  ## logical height at Intro.pixelScale = 4

proc cutscenePixelScale*(screenHeight: int): int =
  ## Intro.changeScreenSize (Intro.cs:700-720) picks 3/4/5 from the viewport;
  ## the port only needs the integer ratio, so a 1080p frame gives 4.
  max(1, (screenHeight + CutsceneBaseHeight div 2) div CutsceneBaseHeight)

proc cutsceneLogicalWidth*(screenWidth, screenHeight: int): int =
  let scale = cutscenePixelScale(screenHeight)
  max(1, screenWidth div scale)

proc cutsceneLogicalHeight*(screenWidth, screenHeight: int): int =
  let scale = cutscenePixelScale(screenHeight)
  max(1, screenHeight div scale)

proc centeredX*(containerWidth, contentWidth: int): int =
  max(0, (containerWidth - contentWidth) div 2)

proc wrapText*(text: string; maxChars: int): seq[string] =
  ## Greedy word wrap. Explicit newlines start a new line; a word longer than
  ## maxChars is kept whole on its own line rather than split.
  if maxChars <= 0:
    return @[text]
  var line = ""
  for rawLine in text.splitLines():
    if rawLine.len == 0:
      result.add ""
      continue
    for word in rawLine.splitWhitespace():
      if line.len == 0:
        line = word
      elif line.len + 1 + word.len <= maxChars:
        line.add " " & word
      else:
        result.add line
        line = word
    if line.len > 0:
      result.add line
      line = ""
  if result.len == 0:
    result.add ""
