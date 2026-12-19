# Minigames

Pure, host-testable minigames behind one `IMinigame`-shaped contract.

| Layer | File |
|---|---|
| Contract, input, events | `src/stardew_ps3/sim/minigames/core.nim` |
| Registry + per-frame dispatcher | `src/stardew_ps3/sim/minigames.nim` |
| Slots | `src/stardew_ps3/sim/minigames/slots.nim` |
| Calico Jack | `src/stardew_ps3/sim/minigames/calicojack.nim` |
| Darts | `src/stardew_ps3/sim/minigames/darts.nim` |
| Slingshot range | `src/stardew_ps3/sim/minigames/target.nim` |
| Layout / labels | `src/stardew_ps3/ui/minigame_ui.nim` |
| Drawing | `src/stardew_ps3/render/minigame_view.nim` |

The rules mirror `StardewValley.Minigames/*.cs` (1.6.15); every module cites the
C# anchors it ports. Randomness is injected (`sim/rng.nim`), the games are
stepped by an integer millisecond delta, and the host suite
(`tests/wave7_minigames.nim`) asserts the payout table, deal beats, board
scoring, target schedule and results milestones.

## Opening a game

`debug_start.txt` accepts `slots`, `calicojack`, `darts`, `target` (or
`targetgame`). The boot skips the splash/title and opens the game with a
debug wallet of 500 casino coins. In code, `Session.openMinigame(kind)` is the
entry point; a future casino/fair map action should call it.

Pad mapping:

- Slots / Calico Jack: D-pad picks a row, Cross confirms, Circle backs out.
- Darts: D-pad aims, hold Cross to charge, release to throw.
- Range: D-pad aims, Cross shoots.

## Save state

`clubCoins` and star tokens live in `MinigameSession` only. The Farmer model
has no `clubCoins` field yet, so nothing is persisted; adding it belongs to the
save lane and stays outside this wave.

## Asset needs (ARQG)

The view draws everything with solid fills and the UI font. To replace the
placeholders, the asset pipeline needs:

- `Minigames/Darts` (320x320 board, 64x64 aim reticle at (0,320), dart cells
  (0/16/32,384,16,32)) - `Darts.cs:88,557-640`.
- `springobjects` item icons for the eight slot symbols - `Slots.cs:339-353`
  (already staged for the Objects slot).
- `mouseCursors` UI chrome: slot reel frame (306,320,16,16), payout box
  (375,357,3,3), coin icon (211,373,9,10), card frames (384/399,396,15,15) -
  `Slots.cs:413-476`, `CalicoJack.cs:391-508`.
- `Maps/TargetGame` (the fair tent) and the target cells
  `mouseCursors (289,1184 + type*16,14,14)` - `TargetGame.cs:469-568`.
- Minigame music cues (`tickTock`, `Darts`, `CalicoJack`) are not extracted;
  the Sfx mapping in `host/session.nim` drops cues it does not have.

## Simplified on purpose

- The range replaces the slingshot projectile with a cursor shot; scoring,
  target movement, timers, accuracy, the score modifier and star tokens are
  the vanilla rules (`TargetGame.cs:127-420`).
- Darts aims with the D-pad instead of the mouse (the C# uses the cursor).
- The board, cards and slot symbols are shapes/text until the atlases land.
