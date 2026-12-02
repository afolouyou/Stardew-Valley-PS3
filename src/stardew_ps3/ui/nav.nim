## Focus navigation over vanilla menu geometry, kept pure so the host suite can
## pin the cursor rules without a gamepad. Vanilla's controller cursor moves
## item-by-item with wrap-around and clamps at the list ends (the port
## reproduces the observed behavior of IClickableMenu's SnappyMenus handling;
## see Game1.cs:4235-4274 for the hover/snappy dispatch and GameMenu.cs:302-307
## for tab changes on click).

proc clampLinear*(index, count: int): int =
  ## Clamps a cursor into [0, count-1]; an empty list pins to 0.
  if count <= 0: 0 else: max(0, min(index, count - 1))

proc wrapLinear*(index, count: int): int =
  ## Wraps a cursor modulo count so up/down at the ends loops around.
  if count <= 0: 0 else: ((index mod count) + count) mod count

proc moveColumn*(index, columns, rows, delta: int): int =
  ## Moves the cursor horizontally across a row-major grid of `columns` columns
  ## and `rows` rows. `delta` is +1 (right) or -1 (left); movement wraps within
  ## the row only when the caller passes a wrap flag through `delta`'s caller.
  ## Returns the raw index before wrapping so the caller decides.
  index + delta

proc moveRow*(index, columns, rows, delta: int): int =
  ## Moves vertically by `delta` rows (positive = down) within a row-major grid.
  index + delta * columns

proc moveGrid*(index, columns, rows, dCol, dRow: int, wrap: bool): int =
  ## Combined grid move with optional wrap. `dCol`/`dRow` are -1, 0 or 1.
  ## With wrap, columns wrap per-row and rows wrap per-column (so moving right
  ## off the last column lands on the first column of the same row, matching
  ## the controller's column wrap in a fixed 12x3 inventory).
  if columns <= 0 or rows <= 0:
    return 0
  var col = index mod columns
  var row = index div columns
  col += dCol
  row += dRow
  if wrap:
    col = ((col mod columns) + columns) mod columns
    row = ((row mod rows) + rows) mod rows
  else:
    col = max(0, min(col, columns - 1))
    row = max(0, min(row, rows - 1))
  row * columns + col

proc cycleTab*(index, tabCount, delta: int): int =
  ## L1/R1 page between GameMenu tabs with wraparound (GameMenu.changeTab is
  ## called with an explicit index; the port wraps for controller use).
  if tabCount <= 0: 0 else: ((index + delta) mod tabCount + tabCount) mod tabCount
