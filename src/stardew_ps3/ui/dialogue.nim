## Pure dialogue text wrapping for the NPC speech box. The box wraps a page's
## text into lines that fit its inner width, breaking on spaces and treating a
## newline as a hard line break. paginatePages groups the wrapped lines into
## screen-sized pages, so a single long '#' page can never overflow the box.
## The width measurement is injected so the host tests can supply a
## deterministic function while the PS3 renderer passes the font measure.

import std/strutils

type
  MeasureFn* = proc(s: string): int

proc wrapText*(text: string, maxWidth: int, measure: MeasureFn): seq[string] =
  ## Word-wrap `text` into lines of at most `maxWidth` measured pixels. Spaces
  ## are soft break points; '\n' is a hard break that ends the current line
  ## regardless of remaining width. A single word wider than `maxWidth` is
  ## emitted on its own line rather than dropped (vanilla clips, but dropping
  ## would hide content from the typewriter). Consecutive hard breaks are
  ## collapsed: no empty lines are emitted.
  result = @[]
  var line = ""
  for paragraph in text.split('\n'):
    if paragraph.len == 0:
      if line.len > 0:
        result.add line
        line = ""
      continue
    for word in paragraph.splitWhitespace:
      let candidate = if line.len == 0: word else: line & " " & word
      if measure(candidate) <= maxWidth:
        line = candidate
      else:
        if line.len > 0:
          result.add line
        line = word
  if line.len > 0:
    result.add line

proc paginatePages*(pages: seq[string], maxWidth, maxLines: int,
                    measure: MeasureFn): seq[seq[string]] =
  ## Wrap each '#' page and split it into chunks of at most `maxLines`, so the
  ## speech box never has to draw more lines than fit. Pages are returned as
  ## pre-wrapped line lists: the renderer draws them directly instead of
  ## re-wrapping the paragraph every frame, and the typewriter only has to
  ## slice the one line it is currently revealing. Empty pages are dropped. A
  ## non-positive width or line cap yields no pages (the caller shows its
  ## fallback notice).
  result = @[]
  if maxWidth <= 0 or maxLines <= 0:
    return
  for page in pages:
    let lines = wrapText(page, maxWidth, measure)
    var i = 0
    while i < lines.len:
      let last = min(i + maxLines, lines.len)
      result.add lines[i ..< last]
      i = last

proc moveSelection*(current, count, delta: int): int =
  ## Move a dialogue answer cursor by `delta`, wrapping inside [0, count).
  ## Vanilla's DialogueBox walks the response list with the same wrap
  ## (Menus/DialogueBox.cs), and count 0 keeps the cursor at 0 so the caller can
  ## test "no answers" with one branch.
  if count <= 0:
    return 0
  result = (current + delta) mod count
  if result < 0:
    result += count

proc pageLength*(lines: seq[string]): int =
  ## Number of display characters in a pre-wrapped page, counting the newline
  ## between lines. The typewriter advances over that separator as one tick,
  ## matching the flat string it would have revealed before wrapping.
  result = 0
  for i, line in lines:
    result += line.len
    if i + 1 < lines.len:
      inc result
