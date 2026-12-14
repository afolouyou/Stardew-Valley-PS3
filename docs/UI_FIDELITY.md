# UI fidelity against the retail game

Reference screenshots of Stardew Valley 1.6 running on PC, cropped to the game
content and scaled to 1280x720 so they compare directly with the port's
captures (`nimble uicap` -> `build/ui-capture/*.ppm`).

Files in `docs/ui-ref/`: `ref-title`, `ref-inventory`, `ref-map`,
`ref-crafting-tab`, `ref-options`, `ref-dialogue`, `ref-shop`.

The decompiled source stays the authority for numbers (`GameMenu.cs`,
`DayTimeMoneyBox.cs`, `InventoryMenu.cs`, `Toolbar.cs`, `ShopMenu.cs`). These
images are the authority for what the assembled screen looks like.

> **Do not measure panel geometry from these PNGs.** They are desktop captures
> of the game window (rule 3 below: a 1920x1010 window, resampled to 1280x720),
> and the bottom ~70 rows are window/desktop residue - a black band plus a
> uniform dark strip - not game content. Measuring from them once produced the
> wrong hypothesis that the GameMenu is "almost fullscreen": the real menu is
> 800 + 2*40 = 880 px wide, i.e. 68.75% of 1280 (`GameMenu.cs:87-88`,
> `IClickableMenu.cs:45`). For any number, read the decompiled source.

## What the reference shows, screen by screen

### GameMenu (ref-inventory)

- Ten **icon** tabs in a strip, plus a red X close button at the top right.
  8 icons come from `LooseSprites/Cursors` at `(num*16, 368)`; `powers` and
  `animals` come from `Cursors_1_6` and are packed into the Cursors strip.
- Inventory grid 12x3 with the MenuTiles cell art (tile 10), and the slot keys
  `1..0,-,=` above the first row.
- **Bottom panel** with the farmer portrait, equipment slots, farm name,
  "Current Funds", "Total Earnings" and the date.
- Trash can drawn outside the panel, on the right.

The port draws the tabs as text (`Inv`, `Skil`, `Soc`...), has no close
button, no bottom panel and flat grid cells.

### Crafting (ref-crafting-tab)

An **icon grid** of recipes; uncraftable ones are drawn washed out. The port
draws a text list with `Ready`/`Missing` per row, which is a different screen,
not a different offset.

### Shop (ref-shop)

Merchant portrait top left, a welcome message box under it, item rows with the
gold coin icon on the right, a scrollbar, and the player's inventory below.
The port draws text rows with prices and no portrait or welcome box.

### Dialogue (ref-dialogue)

Text box on the left, NPC portrait panel on the right with a name plate under
it. The port draws the text box and speaker name but no portrait panel.

### HUD (visible in every in-game reference)

- Stamina is a **vertical** bar at the right edge, with a small icon on top.
- Hotbar has 12 wooden cells, no gaps, at the bottom of the field or the top
  of the screen depending on the player's position.
- Gold sits in a wooden frame with the coin icon on the left and the sprite
  digits on the right.

The port draws a horizontal stamina bar above the hotbar, flat hotbar cells
with gaps, and its own gold frame.

### Title (ref-title)

Logo with the four buttons, plus the chat and help buttons on the right and a
music note at the top left. The port has the four buttons and a text hint.

## Rules

1. A screen is "faithful" when a side-by-side at 1280x720 has no structural
   difference: same panels, same elements, same anchors. Pixel-level offsets
   are the second pass.
2. Each fix cites the decompiled `file:line` and updates `docs/UI_PORT_MAP.md`
   if a number changed.
3. `uicap --diff` measures before/after. The reference images are for the eye
   and for the crop-based comparison, not a byte-exact oracle: they were
   captured from a 1920x1010 window and resampled.
