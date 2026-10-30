# Test fixtures

Hand-authored 1.6.15-shaped save XMLs for the host regression suite and the
round-trip harness in tools/qa/. Provenance rules:

- Derived from the decompilation's SaveGame.cs field order and the inline
  farmFixture in tests/all.nim. Never copied unsanitized from a real
  playthrough; personal data (names, money) is synthetic by construction.
- Each fixture carries <uniqueIDForThisGame> and <latestID> at ROOT level
  (SaveGame.cs:110/:167) so lane B's RNG seeding is exercised end to end.
- Unknown nodes/attributes are included on purpose wherever a test asserts
  byte-for-byte preservation (the golden invariant).
- compressed_zlib.bin starts with byte 0x78 (RFC 1950 header). loadSaveXml
  must REJECT it with the zlib error until decompression lands; it exists to
  pin that behavior, not to be loaded successfully.

| File | Exercises |
| --- | --- |
| day1_spring.xml | minimal day-1 spring farm, root IDs present, empty terrainFeatures + shippingBin |
| winter_late.xml | late-season winter (day 26) with one growing watered crop (state 2) |
| year2_full.xml | year 2 fall: mature fullGrown crop, shipping bin item, furniture, Coop building, Position/lastSleepPoint |
| town_positioned.xml | S1 derivation chain: lastSleepLocation=Town wins over disconnectLocation=BusStop; also proves fallback ordering when lastSleepLocation is absent |
| compressed_zlib.bin | S4 gate: first byte 0x78 must raise ValueError mentioning zlib-compressed |
