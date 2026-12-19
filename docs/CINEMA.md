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

## How to reach it (wave 12)

The real interiors are registered rows now: `MovieTheater`
(`Maps/MovieTheater.json`, two tile sheets at slots 1-2) and
`MovieTheaterScreen` (`Maps/MovieTheaterScreen.json`, one sheet at slot 1),
with their staged `Movies`/`Concessions` overlays at slots 4/3.

- `debug_start.txt` containing `cinema` starts on the staged
  `Town-Theater.json` temporary map at the theater door (95,52, facing up).
  Pressing use on the entrance now warps into `MovieTheater` instead of
  opening the text panel directly.
- `debug_start.txt` containing `movietheater` or `movietheaterscreen` starts
  inside those maps directly (generic debug rows).
- Inside the lobby, `Theater_Doors` opens the panel, `Concessions` opens it on
  the concession page, `CraneGame` starts the crane round and the posters
  preview the movie. `Theater_Exit` (TouchAction) returns to the Town theater
  door (or reloads the Town-Theater venue when the debug venue is active).
- "Watch the movie" closes the panel, warps to `MovieTheaterScreen` and plays
  the movie's scenes there: each scene draws the real frame from
  `LooseSprites/Movies` at the vanilla screen rect (`(268,92)` at 4x,
  `Event.cs:7937-7948`, source rect `MovieTheater.cs:675-681`). Use advances a
  scene; at the end `lastSeenMovieWeek` is recorded (`FarmerTeam.cs:936`) and
  the farmer returns to the lobby.

Without the debug start the regular `Town.json` has no theater actions,
because the port does not swap Town for its theater variant when the building
is unlocked.

## Deliberate gaps

- The crane (`sim/minigames/cranegame.nim`) keeps the exact prize pool,
  68-cell map, grab radius and 500g gate (`CraneGame.cs:100-110,281-406`,
  `MovieTheater.cs:1897-1925`), but models the claw as a discrete state
  machine instead of the vanilla plushie physics/conveyor. The panel shows the
  claw column, held prize and winnings.
- Invitations are a single local guest chosen from the friendship table; the
  vanilla invite dialogue, hangout groups and NPC-only audience are not
  modelled. Reactions treat the guest as the whole audience.
- The screening is not the full event VM: frames and scene order are real,
  but a scene advances on the action button and the reaction special text is
  not spoken. Friendship is granted when the screening starts instead of
  scene by scene.
- The lobby panel is still text chrome over the real map: the marquee and
  props are map tiles, and the movie frame is drawn in the auditorium, but the
  concessions counter and poster art are not sprites in the panel.
- `lastSeenMovieWeek` and `theaterBuildDate` are now typed on `FarmerState`
  and update in place in the save DOM (no node is invented, so old saves keep
  their byte-for-byte round trip). `theaterBuildDate` is used only for the
  relative-year movie rotation.
- `ShouldApplyToMovie` lives in the GameData assembly, which is not part of the
  decompilation. The tag matcher documents its inference from the shipped data
  (`sim/cinema.reactionApplies`).

## PS3 cost

The panel adds only text commands (a panel blend, two fills, a few text
batches) to the frame, well under the 8192-command budget. The four data tables
are small (8 movies, 24 concessions, 34 tastes, 34 reaction rows). The
`cinema` debug venue loads Town-Theater through the existing festival map path
with four tile sheets in slots 1-4 and the NPC atlas in the festival slot, so
it stays inside the 15-slot contract. The interiors add no slot pressure:
MovieTheater uses slots 1-2 for sheets (plus Movies at 4 and Concessions at 3),
MovieTheaterScreen uses slot 1 (plus Movies at 4). One full-size movie frame
is a single sprite command (90x61 source at 4x), so the screening adds one
command to the world pass.
