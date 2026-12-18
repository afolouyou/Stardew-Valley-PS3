## Pure state for the mailbox letter viewer.
##
## Vanilla opens LetterViewerMenu with the Data/Mail body, paginates it to the
## menu height and pages with the forward/back buttons
## (LetterViewerMenu.cs:171-255). This module keeps that state machine free of
## RSX and of the save: the host hands in the raw letter body and paints the
## pages through render/letter_view.nim.
##
## Mail bodies carry display tokens: '^' is a line break, '[#]' starts the
## collection title suffix (the body is the part before it,
## LetterViewerMenu.cs:213), '@' is the player name and '%item ...%%' /
## '%action ...%%' are commands that LetterViewerMenu strips after running
## them (LetterViewerMenu.cs:267-315). The port has no item/action grant yet,
## so the commands are stripped and the letter stays readable.

import std/[strutils]

const
  LetterColumns* = 52
  LetterLinesPerPage* = 8

type
  LetterViewInput* = object
    up*, down*, left*, right*: bool
    confirm*, back*: bool

  LetterViewAction* = enum
    lvaNone
    lvaChanged
    lvaClose

  LetterViewState* = object
    ## Runtime only; never serialized.
    open*: bool
    id*: string
    title*: string
    pages*: seq[seq[string]]
    page*: int

proc stripMailCommands*(text: string): string =
  ## Removes the '%item ...%%' / '%action ...%%' commands and resolves the
  ## tokens the viewer can resolve without game state.
  var index = 0
  while index < text.len:
    if text[index] == '%':
      let rest = text[index .. ^1]
      let markerLen =
        if rest.startsWith("%item"): 5
        elif rest.startsWith("%action"): 7
        else: 0
      if markerLen > 0:
        let close = text.find("%%", index + markerLen)
        if close >= 0:
          index = close + 2
          continue
    result.add text[index]
    inc index

proc stripFormattingTags*(text: string): string =
  ## Drops the [letterbg ...] / [textcolor ...] tags the viewer interprets
  ## itself (LetterViewerMenu.cs:547-600). Other bracketed text stays.
  var index = 0
  while index < text.len:
    if text[index] == '[':
      let close = text.find(']', index + 1)
      if close > index:
        let tag = text[index + 1 ..< close].strip.toLowerAscii
        if tag.startsWith("letterbg") or tag.startsWith("textcolor"):
          index = close + 1
          continue
    result.add text[index]
    inc index

proc normalizeLetter*(body, playerName: string): string =
  ## Body -> plain display text: title suffix removed, tokens resolved and
  ## '^' turned into real line breaks.
  var text = body
  let titleSplit = text.find("[#]")
  if titleSplit >= 0:
    text = text[0 ..< titleSplit]
  text = text.stripMailCommands()
  text = text.stripFormattingTags()
  if playerName.len > 0:
    text = text.replace("@", playerName)
  text = text.replace("%secretsanta", "???")
  text = text.replace("^", "\n")
  text = text.replace("¦", "\n")
  text = text.replace("\r\n", "\n").replace("\r", "\n")
  result = text.strip()

proc wrapLine*(line: string, columns: int): seq[string] =
  ## Greedy word wrap; an over-long word is hard-split so it can never
  ## overflow the panel.
  let width = max(1, columns)
  if line.len == 0:
    return @[""]
  var remaining = line
  while remaining.len > width:
    var cut = remaining.rfind(' ', 0, width)
    if cut <= 0:
      cut = width
    result.add remaining[0 ..< cut].strip(leading = false, trailing = true)
    remaining = remaining[cut .. ^1].strip(leading = true, trailing = false)
  result.add remaining

proc paginateLetter*(text: string, columns = LetterColumns,
                     linesPerPage = LetterLinesPerPage): seq[seq[string]] =
  ## Splits wrapped lines into fixed-height pages. Always at least one page so
  ## the viewer has something to paint for an empty body.
  var lines: seq[string]
  for raw in text.splitLines():
    for wrapped in wrapLine(raw, columns):
      lines.add wrapped
  if lines.len == 0:
    return @[@[""]]
  var index = 0
  while index < lines.len:
    let last = min(index + max(1, linesPerPage), lines.len)
    result.add lines[index ..< last]
    index = last

proc openLetter*(state: var LetterViewState, id, body, playerName: string,
                 title = "") =
  ## LetterViewerMenu(mail, mailTitle) constructor state. The title defaults
  ## to the mail id, which is what the mailbox knows.
  state.open = true
  state.id = id
  state.title = if title.len > 0: title else: id
  state.pages = paginateLetter(normalizeLetter(body, playerName))
  state.page = 0

proc closeLetter*(state: var LetterViewState) =
  state.open = false
  state.pages = @[]
  state.page = 0

proc pageCount*(state: LetterViewState): int =
  max(1, state.pages.len)

proc currentPage*(state: LetterViewState): seq[string] =
  if state.page >= 0 and state.page < state.pages.len:
    state.pages[state.page]
  else:
    @[]

proc handleLetter*(state: var LetterViewState,
                   input: LetterViewInput): LetterViewAction =
  ## One tick of viewer input: Cross/right/down goes forward, left/up goes
  ## back, Circle closes (LetterViewerMenu's forward/back buttons :144-156).
  if not state.open:
    return lvaNone
  if input.back:
    state.closeLetter()
    return lvaClose
  let forward = input.confirm or input.right or input.down
  let backward = input.left or input.up
  if forward and state.page < state.pageCount() - 1:
    inc state.page
    return lvaChanged
  if backward and state.page > 0:
    dec state.page
    return lvaChanged
  lvaNone
