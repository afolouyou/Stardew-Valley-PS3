# Terrain-feature art (wave 18)

Trees, grass, bushes and forage on the Farm used to be solid procedural
rectangles. They now draw the real vanilla cells from
`TerrainFeatures/tree{1,2,3}_{spring,summer,fall,winter}`,
`TerrainFeatures/grass` and `TileSheets/bushes`.

## Slot audit (RHI_CONTRACT §8)

`render/scene.loadFarmView` binds, on the Farm outdoors:

| Slot | Owner |
| --- | --- |
| 0 | farmer appearance atlas |
| 1 | `TileSheets/crops` |
| 2..5 | the Farm's four map sheets (`Maps/spring_outdoorTileSheet_extra`, `paths`, `spring_outdoorsTileSheet`, `spring_outdoorsTileSheet2`) |
| 6 | `TerrainFeatures/hoeDirt` |
| 7 | `Buildings/farm_atlas` |
| 8 | `Maps/itemIcons` (objects, tools, weapons) |
| 9 | `LooseSprites/Cursors` |
| 10 | `TileSheets/craftables` |
| 11 | `Fonts/UiFont` |

There is no free world slot: 0..11 are all bound, and 12..14 are the overlay
pool. RHI_CONTRACT §8.3 R2 allows exactly one owner per overlay slot at a
time, and menus (`Maps/MenuTiles`), rain (`TileSheets/rain`) and buff icons
(`TileSheets/BuffsIcons`) rebind them while the world is still on screen, so
persistent terrain art cannot live there.

The terrain sheets therefore join the already-resident object atlas on
**slot 8**. Nothing new is bound, and the slot is present in every location
that draws terrain (Farm, Town, Mountain, Bus Stop). Festival maps that claim
slot 8 for a map sheet simply draw no terrain art, which is correct: their
terrain comes from the festival map.

## Atlas layout

`tools/pack_item_icons.py --terrain` writes `Maps_itemIcons.rgba` at
**384x3664**:

| y range | Contents |
| --- | --- |
| 0..624 | `Maps/springobjects` (unchanged coordinates) |
| 624..1008 | `TileSheets/tools` (336 wide, padded) |
| 1008..1152 | `TileSheets/weapons` (128 wide, padded) |
| 1152..3072 | 12 tree sheets: type 1..3, season spring, summer, fall, winter; 160 px each |
| 3072..3312 | `TerrainFeatures/grass` (66x240) |
| 3312..3664 | `TileSheets/bushes` (128x352) |

Winter tree sheets are 48 px wide in vanilla and are copied at x=0. Vanilla
ships no `tree3_summer.xnb`; the packer fills that band with `tree3_spring`
(the tree's fallback texture).

Extraction (per game install):

```sh
dotnet run --project tools/assetdump -- \
  --game-dir "/path/to/Stardew Valley" --out OUT \
  --texture TerrainFeatures/tree1_spring \
  --texture TerrainFeatures/tree1_summer \
  --texture TerrainFeatures/tree1_fall \
  --texture TerrainFeatures/tree1_winter \
  --texture TerrainFeatures/tree2_spring \
  --texture TerrainFeatures/tree2_summer \
  --texture TerrainFeatures/tree2_fall \
  --texture TerrainFeatures/tree2_winter \
  --texture TerrainFeatures/tree3_spring \
  --texture TerrainFeatures/tree3_fall \
  --texture TerrainFeatures/tree3_winter \
  --texture TerrainFeatures/grass \
  --texture TileSheets/bushes

python3 tools/pack_item_icons.py --textures OUT/textures --out OUT --terrain
```

Measured sheets: tree sheets 144x160 (winter 48x160), grass 66x240, bushes
128x352. Packed atlas: 384x3664, 5,627,919 bytes on disk (5.6 MiB of RGBA).

## Draw mapping

`render/terrain_art.nim` owns every source rectangle and cites the vanilla
method:

- `Tree.draw` (Tree.cs:1642-1712): growth-stage cells, 48x96 canopy at 4x
  with origin (24,96), 16x32 stump, depth `bottom/10000` for the trunk and
  `(bottom+2)/10000 - tileX/1e6` for the canopy.
- `Grass.draw` (Grass.cs:520-529) with `Grass.setUpRandom`
  (Grass.cs:337-347): the per-clump weed index and offsets come from
  `Utility.CreateRandom(uniqueIDForThisGame, DaysPlayed/28.0, tileX*7,
  tileY*11)`, reproduced with `sim/rng.createRandom`.
- `Bush.setUpSourceRect` / `Bush.draw` (Bush.cs:127-191, :698-715) for sizes
  0..4.

The entries go through the same depth sort as crops and characters, so a tree
canopy correctly hides the farmer standing behind the trunk and yields to one
standing in front.

## Known approximations

- The tree shadow (Cursors cell) is not drawn; it needs a separate atlas
  region and only affects the ground under a grown tree.
- `Data/WildTrees` alternate-sprite flags are not typed in the port;
  `hasSeed` stands in for `UseAlternateSpriteWhenSeedReady` and
  `shakenToday` for `UseAlternateSpriteWhenNotShaken`.
- Tree types without a staged sheet (8, palm, mystic) fall back to tree1.
- Shake rotation and falling-tree animation are not modelled.
