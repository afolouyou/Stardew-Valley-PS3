# Wave Tracking

## Status Overview

| Wave | Goal | Lanes | Branches | Status |
|------|------|-------|----------|--------|
| **Foundation** | Git init, baseline, AGENTS.md | — | `main` @ `13e8e0a` | ✅ Done |
| **Wave 0** | Save compat, RNG, debug gates, QA harness | S, B, Q | merged → `main` @ `e4beea6`, tag `wave0-done` | ✅ Done |
| **Wave 0.5** | Module splits to unlock parallelism | C, U, S6 | `wave05-lane-*` | ⏳ Pending W0 |
| **Wave 1** | Feel do loop (movimento, ferramentas, HUD) | M, T, R, U, A, Q | `wave1-lane-*` | ⏳ Pending W0.5 |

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
