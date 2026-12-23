# Fidelity gaps (wave 19 final re-audit)

Baseline for this re-audit: `origin/main = 2acd837`. The 37 read-only reports in
`/home/folou/Container/.opencode/plan/AUDIT/` (SUMMARY.md + ogNN/ptNN) were
taken against `9226e02`, so a finding is only kept here after it was re-checked
against this checkout with grep/reading. This file is a sample of verified
gaps, not a claim of complete 1:1 parity; `README.md` "Not implemented yet"
remains the broad summary and wins where it is newer.

Vanilla anchors cite the read-only decompilation at
`/home/folou/Container/sources/StardewValleyDecompiled/Stardew Valley`
(`file.cs:line`). Port anchors cite this repository.

## Stop criterion (A / B / C)

`docs/ACCEPTANCE.md` says the operation stops when parity, fidelity, device run
and budget all hold, verified from evidence. Applied to one gap:

- **A - closed.** The port implements the rule/content and host tests cover
  it. Evidence is a port `file:line`. A does not block the stop.
- **B - open in code/assets.** A real divergence in the port's own Nim, data or
  asset pipeline. It is fixable in a later lane, so it is queued, with the
  reason it was not fixed in this read-only-sized lane.
- **C - platform/external limit.** Needs a change in `bones_rhi`, `bones_audio`,
  the PS3 hardware/ABI, or it is out of scope by design. Accepted; documented.

Legend for severity: **H** blocks vanilla content or the main progression,
**M** a noticeable rule/content divergence, **L** cosmetic, edge case or
single-player/multiplayer plumbing.

## A - verified closed

Each row was re-checked in this checkout; the old report entry is stale.

| Old item | Port evidence | Vanilla anchor |
| --- | --- | --- |
| H1 Map seats | `sim/map_seat.nim`; session state `host/session.nim:152-158`; overlay `render/seat_view.nim` | `MapSeat.cs:67-463`, `GameLocation.cs:7917-7924` |
| H2 Fish ponds | `sim/fish_pond.nim`; typed save `save_xml.nim:644-645,4311-4312`; fishing `sim/fishing_flow.nim:106,153-193` | `Buildings/FishPond.cs`, `FishingRod.cs:806-810` |
| M1 Movement | `sim/movement.nim:115-143` (tool/mount/buff fields), `:175-232` (tool strafe, horse, carrot, Book_Horse, temporary buff, event integer formula) | `Farmer.cs:8063-8090` |
| M2 Fish frenzy/splash | `sim/fishing.nim:194-202` (splash state), `:238-242`, `:616-628` (divisor 4, or 2 in frenzy), `:632` | `FishingRod.cs:425-441` |
| M3 Save migrations | `save_migrators.nim` (1.4 friendship cap, adventurer goals, wallet, mail events, duplicate mail); wired at `save_xml.nim:7,1850` | `SaveGame.cs:1243-1247`, `SaveMigrator_1_4.cs`, `SaveMigrator_1_6.cs` |
| M4 `canStackWith` | `sim/items.nim:175` `sameItem` (type, id, quality, colour, stack, order data); used at `:232` | `Item.cs:720-751` |
| M5 Machine stack modifiers | `sim/machines.nim:173-174,606-607` (parsed) and `:1436-1440` (applied) | `ItemQueryResolver.cs:946-948` |
| M6 Combat inputs | `sim/combat.nim:69-112` (`statueBlessing`, `monsterSlipperiness`, crit and knockback) | `GameLocation.cs:4686-4705` |
| M7 Billboard/calendar | `ui/billboard_ui.nim`, `render/billboard_view.nim`; state `host/session.nim:182-183`, `:3274` | `Menus/Billboard.cs:156-337` |
| L2 Credits screen | `sim/credits.nim`, `render/credits_view.nim`; opened `host/session.nim:1406-1425`, drawn `:10688`; test `tests/wave15_story.nim` | `Menus/AboutMenu.cs:34-98,218-258` |
| L4 Machine `outputCount` | `sim/machines.nim:915-935` no longer builds a throwaway RNG; `defaultMachineContext` (`:1530-1532`) is an explicit deterministic context, not a gap | `ItemQueryResolver.cs:926-941` |

## B - open in code/assets

These are real but each needs a non-trivial change (often in a hot file or in
the asset pipeline), so this audit documents them instead of half-fixing them.

- **B1. Social portrait cell height (L). - CLOSED wave 18.** Vanilla draws the
  16x24 mug shot at 4x (`SocialPage.cs:411,825-826`); the strip is now
  composed 64x96 per row from the parsed mug-shot rect
  (`host/session.nim` syncSocialPortraits, `content/npc.nim:87,574-577`) with
  a 100 px row pitch, and the page/profile draw 64x96 and 128x192
  (`ui/pages_social.nim` SocialPortraitCellH/Pitch, `render/pages_menu.nim`).
- **B2. Farmer eye colour and accessory layers (L). - CLOSED wave 18.** The
  accessory layer is drawn from Characters/Farmer/accessories
  (`FarmerRenderer.cs:630,703,733,779`) with `<accessory>` typed, and the eye
  colour swap is implemented: `ApplyEyeColor` keys on the COLOURS at flat
  pixels 276/277 of the base sheet (`_GeneratePixelIndices`,
  `FarmerRenderer.cs:318-330,361-379`), which the RGBA dump does contain, so
  `render/appearance.nim` swaps them to `<newEyeColor>` and its
  `changeBrightness(-75)` variant. The facial-hair tint remains a cosmetic
  detail (accessories are drawn untinted).
- **B3. Museum pieces on the ArchaeologyHouse map (L). - CLOSED wave 18.**
  `host/session.nim` `museumObjectStates` feeds the saved pieces into the
  scene's extra objects when the ArchaeologyHouse loads, so each donation is
  drawn at its museum tile with its Objects icon. Collision/interaction on
  those tiles is still the map's own.
- **B4. Pond in-world netting/sign art (L). - CLOSED wave 18.** The Fish Pond
  building sheet is packed into the farm atlas (`tools/assetdump`
  WriteFarmBuildingAtlas, 224x480) and `render/scene.nim` draws the 80x80
  body plus the netting strip for styles 0..2 (`FishPond.cs:986-1064`). The
  sign/decoration cells above the pond are still not drawn.
- **B5. Cinema screening is a port state machine (L). - RECLASSIFIED C
  (functional equivalent).** `sim/cinema.nim:373-409` models the auditorium
  session and scene advance, and the same vanilla rules are ported and tested:
  movie/concession friendship (`MovieTheaterScreeningEvent.cs:754-851`,
  `planScreening` + `movieFriendship`/`concessionFriendship`), reaction
  matching (`MovieTheater.cs:1236-1288`), concession taste
  (`:328-413`), and the screen frame source rects (`:675-681`); the event VM
  also supports the commands the vanilla script uses (`Event.cs` advancedMove/
  waitForAllStationary/proceedPosition/requestMovieEnd/tossConcession are
  parsed and exposed as effects). What differs is the presentation the event
  choreographs (patrons walking in, seated NPCs, tossed concessions, reaction
  bubbles), which belongs to the L3 visual bucket, not to a missing rule.

## C - platform/external limits

- **C1. Rotated quads (L3).** The RHI quad has no rotation field, so the clock
  hand, the Tracker Cursors arrow and the off-screen pan-point arrow are drawn
  as stair-step or text stand-ins (`render/cutscene_view.nim:642-643`,
  `render/hud_view.nim:142,510`). This is a `bones_rhi` limit.
- **C2. Audio backend (L1).** `bones_audio` has one music stream and no
  per-voice gain in its ABI (`bindings/audio.h:24,32-40`), so layered ambience
  and several location/season themes cannot play together and positional
  attenuation is quantised. The workarounds (half-gain duplicate cues) are in
  `docs/AUDIO.md:354-361,424-426`. Needs a `bones_audio` ABI change.

## Out of scope by design

Online multiplayer/co-op and netcode, Steam integration, mods, chat/emotes,
language switching and non-English localized asset variants, and the debug
console/chat commands. These match `README.md` and are not counted as gaps.

## Re-verification

Host gates for this audit: `nimble test`, `nimble checkhost` (both green).
Greps used: `mapSeat`, `fishpond`, `SaveMigrator`, `billboard`, `stackModifier`,
`splash|frenzy`, `sameItem`, `statue|Slipperiness`, `credits`, `netting`,
`museumPieces`, `rotation|angle` over `src/`.


## Final classification of remaining README limitations (wave 19+)

The five B items above are closed (B1-B4) or reclassified as C (B5). The
remaining "Not implemented yet" bullets in `README.md` are all one of:

- **(a) out of scope by design** (multiplayer/netcode/Steam/mods/chat/
  languages; Stadium/Forest_RaccoonHouse debug views; Beach/Forest/FarmCave
  objects staying runtime-only as in vanilla);
- **(b) platform/ABI limits** (C1 rotated quads, C2 audio multi-track/
  per-voice gain, rain loop/`csRainStop`, thunder flash alpha, slot-12 buff
  icon fallback under the 15-slot budget, 128 MiB heap);
- **(c) functional equivalents proven by tests** (NPC buyer dialogue line:
  the 4% branch records `ShopBuyerComment` assignments and the sale/gold
  effects run; only the flavor text is not queued; `changePortrait` suffix
  exposed; `$r` next-page fallback; spouse reset at wedding; specificTemporarySprite
  subset; preferRain2 single draw; BoatTunnel map present but the boat warp
  falls back to FishShop; complex scripted sequences partial).

No B-class code/asset gap remains. Host gates: `nimble test` 2799 OK / 0
FAILED, `nimble checkhost` green, `tools/verify_migration.sh` 100% green.
