# Memory budget: loaded save and map cache

This note records where the PS3 heap of a running session goes and the two
reductions landed in wave 15. Device heap figures stay in `docs/ACCEPTANCE.md`;
this page is the host-measured composition behind them.

## Where a loaded save spends memory

Measured on the Linux host with the packaged seed (`assets/save_seed.xml`,
3,705,496 bytes) through `loadSaveXml`, reading Nim's allocator
(`getOccupiedMem`) before and after each drop:

| Owner | Size | Notes |
| --- | --- | --- |
| Parsed XML tree (`XmlNode` objects) | ~37 MiB | 295,455 nodes: 164,257 elements + 131,198 text nodes. Largest single owner. |
| `originalXml` bytes | 3.53 MiB | Kept for the byte-for-byte untouched round-trip and as the New Game template fallback. |
| Typed `GameSave` + `initialState` baseline | ~0.7 MiB | Baseline clones only the containers the runtime mutates in place. |
| Total after load | ~41 MiB | Includes the input string while parsing. |

For comparison, at the same point in a session: `loadContent(lazyShops)` is
~1.1 MiB, `strings_all.json` ~1.5 MiB (8,266 entries), eager shops ~0.4 MiB, a
parsed Town map ~1.8 MiB and a Farm map ~1.2 MiB.

The tree is needed only while serializing. `syncState` is the only consumer of
the retained node references, and it runs from `toXml` at save time. Between
saves the typed state already holds every runtime change.

## Reduction 1: release the tree between saves

`save_xml.releaseDom` drops the parsed tree while keeping the typed state, its
round-trip baseline, the original bytes and the node/serial counters.
`ensureDom` re-parses the original bytes on the next save and transplants the
runtime state back, so `syncState` sees the same nodes with the same identities.
`summary()` keeps resolving the resume location from a `disconnectLocation`
value captured at load.

- Documents below `DomReleaseMinBytes` (1 MB) stay resident, which keeps
  small fixtures and their node-level tests unchanged.
- The host calls it at the end of `initSession` and after every successful
  `saveNow`, so a session sits ~37 MiB lower between saves. The save-time peak
  is unchanged (the tree exists while serializing).
- Cost: one re-parse per save. On the host the seed parses and serializes in
  well under a second; saves are already dominated by serialization and I/O.
- Byte-for-byte round-trip is preserved: an unmodified document still returns
  `originalXml`, and `tests/wave15_performance.nim` pins that repeated
  release/rebuild cycles produce identical bytes.

## Reduction 2: bounded map cache

`host/locations.gMaps` used to keep every visited location forever. Each map
is 1-2 MiB, so a long session accumulated tens of MiB. `releaseInactiveMaps`
now keeps the six most recently used maps (`MapCacheLimit`), always pinning the
current location and the Farm (the live map and `world.farmMap` read them
directly). Evicted locations reload lazily through `ensureLocationMap`, so the
trade is a re-parse on revisit.

Maps injected directly into `gMaps` without an LRU stamp (`lastUsed == 0`, as
host tests do) are never evicted. The selection policy is the pure
`selectMapEvictions`, unit-tested without touching global state.

## Scene budget harness

`tests/wave15_performance.nim` drives `useLocation` for real staged maps,
builds the world command stream with the headless `bones_rhi` backend and
checks the 8192-command FIFO (project target <= 6000) and the 15 texture slots.
Measured at 1280x720:

| Scene | Commands | Textures | Texture bytes |
| --- | --- | --- | --- |
| Town | 548 | 10 | ~16.8 MiB |
| Volcano5 | 653 | 5 | ~8.4 MiB |
| MovieTheater | 446 | 8 | ~10.2 MiB |
| AnimalShop | 637 | 7 | ~11.3 MiB |
| MasteryCave | 463 | 6 | ~8.2 MiB |

These are floors of the device scenes: `buildFarmScene` does not draw NPCs,
particles, overlays or the HUD widgets that `ps3_main` adds on top (device Town
is ~1032 commands). The harness is a regression ceiling, not a replacement for
the device run.
