# Movie theater (wave 10 cinema lane)

## What is implemented

- `content/cinema_data.nim` loads the four staged tables:
  `Data/Movies`, `Data/Concessions`, `Data/ConcessionTastes` and
  `Data/MoviesReactions`. Missing files leave empty tables.
- `sim/cinema.nim` ports the deterministic rules:
  - movie rotation by season and relative year, 28-movie cap and
    `ceil(day / (28 / count)) - 1` day index
    (`MovieTheater.cs:983-1032`);
  - upcoming movie (`MovieTheater.cs:1041-1069`);
  - reaction matching and love/like/dislike response, default "like"
    (`MovieTheater.cs:1236-1288`);
  - concession taste ladder: NPC name, `*` row, then tags
    (`MovieTheater.cs:328-413`);
  - guest concession list: 1 love, 2 like, 1 dislike, fill to five, shuffle
    (`MovieTheater.cs:1721-1803`);
  - friendship constants 200/100/0 for the movie and 50/25/0 for the
    concession (`MovieTheater.cs:69-83`,
    `MovieTheaterScreeningEvent.cs:754-851`);
  - opening hours 9:00-21:00 and the once-a-week ticket rule
    (`GameLocation.cs:10100-10113`).
- `ui/cinema_ui.nim` is the panel state machine (lobby, guest, concessions,
  screening, reactions) and `render/cinema_view.nim` paints it with the UI font.
- `host/session.nim` loads the tables at boot, opens the panel from the
  `Theater_Entrance`, `Theater_BoxOffice`, `Theater_Poster` and
  `Theater_PosterComingSoon` tiles of `Town-Theater.json`, and owns the wallet
  and friendship updates.

## How to reach it

`debug_start.txt` containing `cinema` starts in Town on the staged
`Town-Theater.json` temporary map (the same `changeToTemporaryMap` path the
festival code uses) with the panel already open. The theater entrance tiles
reopen it after closing. Without the debug start the regular `Town.json` has
no theater actions, because the port does not swap Town for its theater
variant when the building is unlocked.

## Deliberate gaps (no staged asset or no scope)

- `Maps/MovieTheater.json` (the interior), `MovieTheaterScreen` (the screening
  map) and the `LooseSprites/MovieTheater*` / `Concessions` textures are not
  staged in this checkout. The panel is text-only and the theater visit is an
  overlay on the Town-Theater exterior.
- The crane minigame (`CraneGame.cs`) is not ported. `sim/cinema` exposes the
  movie's `CranePrizes` catalogue and the panel reports the game unavailable;
  the 500g price is `MovieTheater.cs:1907-1918`.
- Invitations are a single local guest chosen from the friendship table; the
  vanilla invite dialogue, hangout groups and NPC-only audience are not
  modelled. Reactions treat the guest as the whole audience.
- The screening is not a cutscene: scenes advance text-only, and friendship is
  granted when the screening starts instead of scene by scene.
- `Farmer.lastSeenMovieWeek` and `FarmerTeam.theaterBuildDate` are not typed in
  the save model. The DOM round-trip keeps them untouched, but the session does
  not read or write them, so the once-a-week rule is only available as a pure
  function (`hasSeenMovieThisWeek`) and the movie rotation uses year 1 as the
  theater build date.
- `ShouldApplyToMovie` lives in the GameData assembly, which is not part of the
  decompilation. The tag matcher documents its inference from the shipped data
  (`sim/cinema.reactionApplies`).

## PS3 cost

The panel adds only text commands (a panel blend, two fills, a few text
batches) to the frame, well under the 8192-command budget. The four data tables
are small (8 movies, 24 concessions, 34 tastes, 34 reaction rows). The
`cinema` debug venue loads Town-Theater through the existing festival map path
with four tile sheets in slots 1-4 and the NPC atlas in the festival slot, so
it stays inside the 15-slot contract. No new texture is staged.
