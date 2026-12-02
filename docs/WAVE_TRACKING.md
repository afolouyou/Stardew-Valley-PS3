# Wave Tracking (histórico)

> Este documento registra a fase inicial de implementação e não é o plano
> ativo. O planejamento semanal e os gates atuais estão em
> [`ROADMAP.md`](ROADMAP.md). O código avançou pelas Waves 1–4 após este
> registro; consulte o histórico Git para os commits correspondentes.

## Status Overview

| Wave | Goal | Lanes | Branches | Status |
|------|------|-------|----------|--------|
| **Foundation** | Git init, baseline, AGENTS.md | — | `main` @ `13e8e0a` | ✅ Done |
| **Wave 0** | Save compat, RNG, debug gates, QA harness | S, B, Q | merged → `main` @ `e4beea6`, tag `wave0-done` | ✅ Done |
| **Wave 0.5** | Module splits to unlock parallelism | C ✅, S6 ✅ (3 cuts), U ✅ | merged → `main` @ `24e290a` | ✅ Done |
| **Wave 1** | Feel do loop (movement, tools, render, UI foundations) | historical lanes | commits `dea5551`–`1f3588c` | ✅ Implemented |
| **Wave 2** | NPCs, dialogue, friendship, Town runtime | historical lanes | commits `3865684`–`94afce9` | ✅ Implemented |
| **Wave 3** | Weather and festival calendar subset | historical lanes | commits `bfe83b5`–`3273965` | ✅ Implemented |
| **Wave 4** | Crafting, litter/resources, harvest quality | historical lanes | commits `cc60575`–`210bd43` | ✅ Implemented |
| **UI Phase 0** | HUD, menu layout/navigation, menu pause | UI | commits `ec6a4b7`–`5049144` | ✅ Implemented; PS3 validation pending |

## Wave 0.5 Results (historical detail)

### Lane C — world.nim split ✅
- Commit: `ffba3ef`
- Files created: `sim/types.nim` (69), `sim/movement.nim` (64), `sim/tools.nim` (144), `sim/interaction.nim` (51)
- `world.nim`: 303 → 143 lines (facade with thin wrappers + WorldEvents skeleton)
- Gates: nimble test green, characterization 14/14, soak hash `7b972d89691be436` preserved twice, roundtrip 5/5
- Key lesson: Nim requires explicit `export types` in the facade for callers importing only `stardew_ps3/sim/world` to see shared enum values (`actionHoed`, etc.) and slot helpers; relative-module `export ./[a,b,c]` is NOT valid syntax.

### Lane S6 — save_xml.nim split ✅ (partial, 3 of ~4 planned cuts)
- Commits: `72569c9` (save_dom), `a2dc5b7` (save_player), `24e290a` (save_farm)
- Files created: `save_dom.nim` (123, pure XML helpers), `save_player.nim` (68, createItemNode/syncItemNode), `save_farm.nim` (115, findFarm/parseCrop/createCropNode/createDirtNode)
- `save_xml.nim`: 782 → 530 lines
- Remaining procs that need SaveDocument private state stay in the facade: parseInventory, syncInventory, ensureItemUids, loadFarm, syncCrop, ensureTerrainNodes, loadBuildings, loadFurniture, parseShippingBin, syncShippingBin, syncState orchestration
- Deferred cut 4 (save_world): shipping-bin and root-scalar sync are tightly coupled to SaveDocument fields; revisit when NPCs/weather/machines add real demand
- Gates per cut: nimble test green, roundtrip 5/5, soak hash preserved, characterization 14/14
| **Wave 1** | Feel do loop (movimento, ferramentas, HUD) | M, T, R, U, A, Q | historical | ✅ Implemented; see status overview |

## Wave 0 Details

### Lane S — Persistência
- **Owner**: save layer specialist
- **Branch**: `wave0-lane-save`
- **Files**: `save_xml.nim`, `fileio.nim`, `farm_cli.nim`
- **Tasks**:
  - S1: ~~read/write `<currentLocation>`~~ → **corrected by findings**: `Farmer.currentLocation` is `[XmlIgnore]` and never appears in 1.6.15 saves. Summary now derives location from `lastSleepLocation` → `disconnectLocation` → `homeLocation`; an existing `<currentLocation>` node is read if present but never fabricated into a vanilla save.
  - S2: `uniqueIDForThisGame` / `latestID` are **root-level** `<SaveGame>` fields (`ulong`/`long`, `SaveGame.cs:110,167`), not on player. Read/persist accordingly.
  - S3: Atomic save (tmp + rename)
  - S4: `gameVersion` gate + zlib detection
  - S5: `parseInventory` respects `maxItems`; `createItemNode` fixed to vanilla field set/order (`Object.cs:346-423`): corrected inverted defaults `canBeSetDown` (was `true`, vanilla `false`) and `isOn` (was `false`, vanilla `true`); removed `destroyOvernight` (`[XmlIgnore]`, `Object.cs:435-436`).
- **Acceptance**: `nimble test` green; byte-for-byte round-trip preserved; farm_cli shows derived location correctly
- **Cross-lane needs**: Provides S1-derived location + S2 root IDs for lane B

### Lane B — Sessão/Boot
- **Owner**: boot/session specialist
- **Branch**: `wave0-lane-boot`
- **Files**: `ps3_main.nim`, `platform/ps3/main.c`, `tools/build_ps3.sh`
- **Tasks**:
  - B1: RNG seeded from `uniqueIDForThisGame` (fallback until S merges)
  - B2: Seasonal rebind on day advance (not just warp)
  - B3: Debug profile via `--debug` flag in build script
- **Acceptance**: Both build profiles compile; no regressions in warps/shop/HUD
- **Cross-lane needs**: Consumes S1 (`currentLocation`) and S2 (`uniqueIDForThisGame`)

### Lane Q — QA Harness
- **Owner**: testing/validation specialist
- **Branch**: `wave0-lane-qa`
- **Files**: `tests/**`, `tools/qa/**`
- **Tasks**:
  - Q1: Fixture corpus under `tests/fixtures/`
  - Q2: Round-trip harness + structural diff
  - Q3: 30-day soak driver
  - Q4: Budget baselines → `docs/QA_BASELINE.md`
  - Q5: Characterization tests for Wave 0.5 splits
- **Acceptance**: All run host-only; soak deterministic twice; no out-of-scope edits
- **Cross-lane needs**: Provides characterization tests consumed by Wave 0.5

## Merge Order

```
Lane S ──
         ├──► Integration commit ──► Tag wave0-done
Lane B ──┤                              │
         │                              ▼
Lane Q ──┘                         Wave 0.5 starts
```

Rationale: S first because B consumes its fields. Q last because it validates the combined result.

## Post-Wave-0 Gate Checklist

Before starting Wave 0.5:

- [ ] `nimble test` green on merged main
- [ ] Real save (`build/ps3/run/save.xml`) round-trips through farm_cli with correct currentLocation
- [ ] Two fresh saves get different RNG seeds (verified via host tooling)
- [ ] Season change without warp shows correct texture sheets
- [ ] Release build excludes debug bindings; debug build includes them
- [ ] Soak completes 30 days deterministically
- [ ] Characterization tests capture current behavior accurately
