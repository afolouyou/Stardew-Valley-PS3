# Fidelity gaps (Wave 15 final audit, updated after Wave 16)

> **Update (wave 16, `base17`):** the High items H1 (MapSeat) and H2 (FishPond)
> and the Medium items M1-M7 were implemented in wave 16 by the lanes MAPSEAT,
> FISHPOND, MOVEMENT, FISH-FRENZY, SAVE-MIGRATOR, ITEM-STACK,
> MACHINE-STACK-MODS and COMBAT-BLESSING (L2 credits was drawn in wave 15's
> STORY-FINAL and L4 was cleaned in MACHINE-STACK-MODS). The sections below are
> kept as the historical evidence of that audit; what remains is L1 (audio
> backend limits), L3 (visual parity edges) and whatever a new comparison
> finds. `README.md` has the current summary.

Baseline: `origin/main = 6f0827f` (after waves 4-14). The 37-report audit in
`/home/folou/Container/.opencode/plan/AUDIT/SUMMARY.md` was taken against
`9226e02`, so most of its entries are stale: many were closed by later waves.
This file re-checks the old findings against the current checkout and records
only what is still true, with the vanilla anchor and the port file. It is a
sample of verified gaps, not a claim of complete 1:1 parity. `README.md`
"Not implemented yet" remains the broad summary; where the two disagree, this
file is the newer check.

Legend: **H** = blocks vanilla content or the main progression, **M** =
noticeable rule/content divergence, **L** = cosmetic, edge case or
single-player/multiplayer plumbing.

## Re-checked and closed since the old audit

Verified present in this checkout (old audit entry -> current port):

- Event VM and event commands (`sim/event_script.nim`, `sim/event_commands.nim`).
- ItemGrabMenu, JunimoNote/CC, Forge, Tailoring, Museum, Geode, QuestLog,
  SpecialOrders (`sim/containers.nim`, `sim/community_center.nim`,
  `sim/forge.nim`, `sim/tailoring.nim`, `sim/museum.nim`, `sim/geode.nim`,
  `ui/quest_log.nim`, `sim/special_orders.nim`).
- Mine monsters, player combat/projectiles, rings/trinkets/enchantments
  (`sim/monster.nim`, `sim/combat.nim`, `sim/equipment.nim`,
  `sim/trinkets_runtime.nim`).
- Buffs, mastery, professions, save zlib, day/night lighting
  (`sim/buffs.nim`, `sim/mastery.nim`, `sim/professions.nim`,
  `save_zlib.nim`, `sim/lighting.nim`).
- All the minigame families and cinema (`sim/minigames/*`, `sim/cinema.nim`).
- Volcano, Ginger Island, Desert, Sewer, BugLand, Summit and the remaining
  locations (`sim/volcano.nim`, `sim/island.nim`, `content/locations_data.nim`).

## Remaining, verified

### High

**H1. Map seats are not modelled.**
- OG: `StardewValley/MapSeat.cs:67-463`; `GameLocation.cs:259-261`,
  `:7917-7924` (`checkAction` starts sitting), `:1255` (`UpdateMapSeats`).
- Port: no `MapSeat`/`mapSeat` symbol anywhere in `src/` (grep). The
  `mapSeats` save node survives only through the generic DOM round-trip.
- Impact: benches, chairs and stools placed on maps cannot be sat on, and
  their per-seat collision/occupancy does not exist.

**H2. Fish ponds are not modelled.**
- OG: `StardewValley.Buildings/FishPond.cs`;
  `StardewValley.Tools/FishingRod.cs:806-810` (pond fish return
  `FISHING_MILLISECONDS`); `StardewValley.Menus/PondQueryMenu.cs`.
- Port: no `FishPond` symbol in `src/` (grep). Buildings are read from the
  save, but a pond has no occupants, requests or fishing path.
- Impact: fish cannot be raised, pond quests/rewards do not exist, and pond
  fishing falls back to the ordinary location table.

### Medium

**M1. Movement misses the tool-use and mount branches.**
- OG: `StardewValley/Farmer.cs:8063-8090` (`getMovementSpeed`: 2f while
  strafing with a tool, horse speed +4.6/+0.4 carrot/+0.5 Book_Horse,
  `temporarySpeedBuff`, the event branch and its diagonal integer formula).
- Port: `sim/movement.nim:161-201` covers walk/run, added `speedBonus`,
  diagonal 0.707 and buff-19 freeze only. No tool-use, horse or separate
  temporary buff.
- Impact: tool charging and riding move at the wrong speed.

**M2. Fish frenzy / splash point is absent.**
- OG: `StardewValley.Tools/FishingRod.cs:425-441` (splash point check, bite
  time divided by 4, or 2 in a frenzy, plus the splash sprite).
- Port: `sim/fishing.nim:249` documents the splash divisor, but no
  `fishSplashPoint`/`fishFrenzyFish` state exists (grep), so the divisor is
  always 1.
- Impact: faster bites and the frenzy fish during the event are missing.

**M3. Save migrations are not applied.**
- OG: `StardewValley/SaveGame.cs:1243-1247` (`SaveMigrator.ApplySaveFixes`,
  `SaveMigrator_1_4`, `SaveMigrator_1_6`).
- Port: `save_xml.nim` / `ui/load_game_ui.nim` parse the current schema and
  `save_zlib.nim` reads compressed saves, but no migrator exists (grep).
- Impact: saves written by older 1.6 patch versions may not load or may load
  with un-migrated fields.

**M4. `canStackWith` is reduced to id + quality.**
- OG: `StardewValley/Item.cs:720-751` (type, color, maximum stack, orderData,
  quality, qualified id and name).
- Port: `sim/items.nim:143-144` (`sameItem` compares qualifiedId + quality).
- Impact: items that vanilla keeps separate can merge (different colored
  objects, different `orderData`, non-stackable types), in containers,
  cooking, shipping, shops and the inventory.

**M5. Machine outputs ignore stack modifiers.**
- OG: `StardewValley.Internal/ItemQueryResolver.cs:946-948` applies
  `StackModifiers` after the min/max stack roll.
- Port: `sim/machines.nim` has no `stackModifiers` field (grep) and
  `resolveOutputEx` applies quality/price modifiers only.
- Impact: any machine output using stack modifiers gets the unmodified count.

**M6. Combat does not model two `damageMonster` inputs.**
- OG: `StardewValley/GameLocation.cs:4702-4705` (statue blessing adds 0.1
  crit chance) and `:4686-4690` (`monster.Slipperiness == -1` zeroes the
  knockback trajectory).
- Port: `sim/combat.nim` `resolveWeaponHit` has no statue-blessing input and
  no slipperiness field. Dagger crit and luck ordering were fixed in this
  lane (see below).
- Impact: small crit/knockback differences, no gameplay blocker.

**M7. The billboard/calendar menu is absent.**
- OG: `StardewValley.Menus/Billboard.cs:156-337` (birthdays, festivals,
  weddings, daily quest, calendar).
- Port: no `billboard` symbol in `src/` (grep); `sim/festival.nim` only knows
  festival dates and `sim/calendar.nim` does date math.
- Impact: the player has no in-game calendar/birthday view.

### Low

- **L1. Audio backend limits.** One music stream and no per-voice gain;
  layered ambience and several location/season tracks are unsupported. See
  `docs/AUDIO.md` and `README.md` (Audio / Positioned audio).
- **L2. Credits has no screen.** The event command is parsed
  (`sim/event_commands.nim`, `ecCredits`) but only a status flag is set; the
  Summit/credits presentation is not drawn.
- **L3. Visual parity edges.** Several sprite/particle/menu details are still
  simplified relative to vanilla (README "Visual parity/polish"; `render/*`).
  Closed in wave 18: the farmer hat layer (`render/appearance.nim` hat band +
  scene draw, `FarmerRenderer.cs:636-642,785-806`), dark mine lighting
  (`MineShaft.cs:718-727,2601-2609` with the four-band approximation),
  the physical TV opening the Television page, Quarry tree drawing,
  Tracker edge arrows (stair-step stand-in), and the shipping/letter/museum
  icons.

  Known open pieces after wave 18, verified in the code:
  the Social strip still draws the whole 64x64 portrait cell while the mug-shot
  rect is now parsed (`content/npc.MugShot*`; the strip cell would need to grow
  to 64x96), the farmer render still lacks the eyes/accessory layers
  (`render/appearance.nim` composes base/pants/shirt/hair/hat only), the museum
  pieces are only shown in the panel grid (not on the ArchaeologyHouse map),
  the pond query has no netting/sign art, and the cinema screening is not the
  full screening event VM. Items that need rotated quads (clock hand, Tracker
  Cursors arrow, off-screen pan-point arrow) are a `bones_rhi` limit
  (documented in `docs/AUDIO.md`/`slots.nim` siblings) and use stair-step or
  text stand-ins.
  Closed since this audit: the bespoke MaruComet/GreenTea artwork (wave 15
  STORY-FINAL); the generic cursor tooltip: wave 18 added the shared
  `render/tooltip.nim` (wrap + viewport clamp from `IClickableMenu.cs:996-1414`)
  and the Inventory page now shows item tooltips through it; the dialogue box
  side/inset: wave 18 moved the portrait to the right edge with the text at
  x + 8 on the left (`DialogueBox.cs:686-706,908,928`), where the port had the
  portrait on the left and a 28 px inset; the PondQueryMenu presentation
  (`PondQueryMenu.cs` geometry, fish grid, buttons and confirmation); and the
  dialogue page arrow plus friendship jewel from Cursors
  (`DialogueBox.cs:151,569-583,707-710`); and the cinema panel header now draws
  the current film's poster cell from LooseSprites/Movies
  (`MovieTheater.cs:685-688`) with the header text reserved out of its column;
  and the museum donation page now draws the real 22x13 donation grid
  (`LibraryMuseum.cs:552-555`) with the saved pieces at their tiles, the next
  free spot highlighted and the held item on it; the shipping summary draws
  item icons and the letter viewer its Cursors page buttons.
- **L4. Machine `outputCount` deterministic overload** still constructs a
  throwaway `initCompatRandom(0)` (`sim/machines.nim:925-929`). No behaviour
  bug, only a discarded RNG object.

## Out of scope by design

Online multiplayer/co-op and netcode, Steam integration, mods, chat/emotes,
language switching and non-English localized asset variants, and the debug
console/chat commands. These match `README.md` and are not counted as gaps.

## Fixed in this lane

`sim/combat.nim` `resolveWeaponHit` now matches `MeleeWeapon.DoDamage`
(`MeleeWeapon.cs:1367-1377`, dagger `(crit + 0.005) * 1.12`) and
`GameLocation.damageMonster` (`GameLocation.cs:4716-4720`, the LuckLevel bonus
is derived from the already-modified crit chance). Regression:
`tests/wave15_audit.nim`.

## Re-verification

Host gates: `nimble test`, `nimble checkhost`. Greps used above:
`grep -rli 'mapSeat' src`, `grep -rli 'fishpond' src`,
`grep -rli 'SaveMigrator' src`, `grep -rli 'billboard' src`.
