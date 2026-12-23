# Definition of done — "equal to the original and runs on a PS3"

The operation stops only when all four conditions below hold at once, each
verified from evidence rather than estimates. Until then the expansion keeps
moving.

## 1. Parity with the original (Stardew Valley 1.6.15)

- `.opencode/plan/GAP_ANALYSIS.md` has no in-scope system left as partial or
  missing; the only entries not implemented are the declared out-of-scope
  ones (multiplayer, mods, SDK integrations).
- Every closed system cites the decompilation (`file:line`) and is covered by
  host tests.
- An independent review pass (catadora, read-only) finds no open high or
  medium finding on the merged code.

## 2. Fidelity

- At Auto (100%, vanilla's default) every UI element keeps its 720p pixel
  size at 1080p and edge-anchored widgets pin to the real 1920x1080 edges.
  With the explicit 150% choice, `uicap --measure` holds every screen within
  2% between 720p and 1080p (the old baseline, still green when 150% is
  forced).
- UI geometry and colours match the decompiled constants and the retail
  references; deviations that remain are documented with their reason.
- Behaviour matches the decompiled rules wherever the port implements one.

## 3. Runs on the device

- RPCS3 run of the merged `origin/main` build, video mode 1920x1080.
- Sustain 60 fps (59.9+) in the heaviest scene (Town in daytime with NPCs)
  and in the title, menus, shop, dialogue, fishing and the mine floors.
- No stall line, no rewind timeout, no dropped command, no save round-trip
  change.

## 4. Device budget keeps headroom

Measured in the boot log, not estimated:

| Budget | Limit | Target with headroom |
| --- | --- | --- |
| Commands / frame | 8192 (silent truncation above) | <= ~6000 |
| Texture slots | 15 (0..14), policy in `RHI_CONTRACT.md` §8 | within the policy, no atlas > 4096 per axis |
| Heap | 128 MiB on the legacy staged toolchain | stay well under, no growth across frames |
| Frame pacing | 16.7 ms at 60 Hz | 60 fps sustained; present cadence steady |

Every lane that adds rendering reports its cost (commands, textures, memory)
with the change; the coordinator measures the merged build on the device at
each milestone and records the numbers here.

## Ledger

| Date | Commit | 1080p fps | Commands/frame | Notes |
| --- | --- | --- | --- | --- |
| 2026-12-16 | `b8a5ad0` | 59.9 | 37 title / 1235 shop | before the session shim |
| 2026-12-17 | `4d33358` | 59.9-60.1 | 44 boot / 1763 farm / 338 menu | session shim on device |
| 2026-12-18 | `802f1be` | 59.9 | 731 mine lobby / 44 title; tex 9 | mines floors, festival, machines, animals, audio merged; 530 tests |
| 2026-12-18 | `e253172` | 59.9-60.0 | 1028 Town (day) / 731 Mine / 3 interior idle | 1080p; Town 14 tex, heap peak 0x4cf88000 (~207 MB of the ~208 MB VM ceiling — runs, but memory headroom still needs work); merged hitbox, shops phase A, mail/quest log, 11 Town interiors, combat MVP; streaming texture load + per-slot release fixed PS3 OOM |
| 2026-12-18 | `8d10c12` | 60.0 | 1028 Town (day) / 31 title | 1080p; heap peak dropped to 0x44b27000 (~78.8 MB of the ~208 MB VM, inside the 128 MiB target) after the memory lane; 14 textures; wave-4 merged: memory/lazy maps, event VM, quests/CC/Joja, cooking, NPC marriage/dialogue, farming depth, combat2 sprites/loot, GameMenu pages, wave-4 assets; 726 host tests green |
| 2026-12-18 | `6c1f42c` | 60.0 | 1028 Town (day) / 860 Carpenter / 586 Cooking | 1080p; heap `0x44b2a000` (~78.8 MB) in Town, `0x4461d000` (~70.1 MB) in FarmHouse overlays; 14/13/14 textures; all 10 wave-4 lanes merged incl. carpenter/animals, cooking (81 recipes) and GameMenu pages; 750 host tests green |
| 2026-12-18 | `952ea82` | 60.0 | 1028 Town / 1009 Beach | 1080p; heap `0x44be5000` (~79.5 MB) Town, `0x447b4000` (~71.7 MB) Beach; 14/11 textures; wave-5 merged (climate, interiors3, quests2, buffs, combat3, npc2, eventos2, farming2, uipolish, arqe) + device fixes: IsValidLocationEvent gate, explicit light-component compares (the PS3 build compared LightRgb objects unequal to white and drew an opaque black shade); 933 host tests green |
| 2026-12-18 | `0aaaf74` | 60.0 | 1028 Town (day) | 1080p; heap `0x44b8b000` (~79.0 MB), 14 textures; wave-6 merged (real Mines maps/elevator, FarmHouse1/2+Greenhouse+Cellar, PESCA2, EQUIP2, OBJETOS, PROGRESSAO3 special orders/TV/achievements, EVENTOS3 full VM, 8 festival days, HUD2 clock-text fix, ARQF assets). HUD date/time now renders at 1080p (Mon. 8 - 6:00 am); 1080 host tests green |
| 2026-12-18 | `734c58e` | 60.0 | 1032 Town / 162 Slots | 1080p; heap `0x44ba0000` (~79.1 MB) Town, `0x4475b000` (~71.6 MB) Slots; 14/12 textures; wave-7 merged (EQUIP3, PESCA3, OBJETOS2, MINIGAMES Slots/CalicoJack/Darts/Target, FESTIVAIS3, FAMILIA, CC/JOJA, CLIMA2, AUDIO2, ARQG assets); HUD clock text still correct; 1211 host tests green |
| 2026-12-18 | `1455e50` | 60.0 | 1032 Town / 152-344 MineCart | 1080p; heap `0x44bf0000` (~79.0 MB) Town, `0x447aa000` (~71.6 MB) MineCart; 14/12-13 textures; wave-8 merged (Ginger Island, Junimo Kart, Forge/Enchant/Geode/Dye/Tailor, Museum, animal husbandry, data-driven world/wild trees/tappers, world-map UI+collections, trinkets/slingshot/projectiles, machines depth, audio wave8 staged); 1427 host tests green |
| 2026-12-19 | `587f856` | 60.0 | 1032 Town / 293 Prairie King / 49 BoatJourney | 1080p; heap `0x44bf5000` (~79.0 MB) Town, `0x447af000` (~71.6 MB) Prairie King/BoatJourney; 14/12/11 textures; wave-9 merged (ISLAND2, Prairie King, CUTSCENES, CC2, FAMILIA2, FERRAMENTAS, HABILIDADES, AUDIO3, ARQI assets, EVENTOS4); 1568 host tests green |
| 2026-12-19 | `fc91847` | 60.0 | 1045 Town / 387-404 Customize / 214 Load Game / 127 WheelSpin / 703-716 Cinema / 924-937 Caldera | 1080p; heap `0x45159000` (~85.3 MB) Town, `0x44ff4000`-`0x450fd000` (~83.8-84.9 MB) Cinema, `0x44ad1000` (~78.5 MB) Caldera, `0x447d5000` (~75.3 MB) Customize/WheelSpin; 14/14/12/14/12 textures; wave-10 merged (NOVOJOGO, SKULL, VOLCANO, CINEMA, FEIRINHA, PROFISSOES, INTERACOES, POLISH, ARQJ assets, NPCWORLD) + Linux `--ui-scale` override; 1713 host tests green; cinema title strings still show `[LocalizedText Strings\Movies.*]` placeholders |
| 2026-12-19 | `8956484` | 60.0 | 1032 Town / 637-650 Cinema / 127 WheelSpin / 404 Customize | 1080p; wave-11 stabilization merged (UI-FID, UI-SCALE vanilla 100% Auto + startup_preferences, SAVES zlib/clean New Game, EVENTS-AUDIO, WORLD mine loot/charged tools/island, NPC-FIX 48 NPCs + atlas, MINIGAMES, MENUS, SIM-FID, BUGBASH); 1808 host tests + verify_migration green; heap `0x457d8000` (~92.1 MB) Town, `0x4577f000` (~91.7 MB) Cinema, `0x44cd6000` (~80.6 MB) WheelSpin/Customize; 14/14/12/14 textures |
| 2026-12-19 | `a1ecfd2` | 60.0 | 1032 Town / 1218-1291 Volcano0-5 / 707-727 MovieTheater / 344-361 BathHouse_Pool | 1080p; wave-12 content/fidelity merged (VOLCANO Dungeon0..9 + real VolcanoLayouts, CINEMA real MovieTheater/Screen + screening + CraneGame, LOCATIONS 21 new maps, EVENTS VM depth + AbigailFlute E2E, DIALOGUE commands/tokens/emotion, ITEMS shop 1.6 held item/wallets/buyback + ItemGrabMenu fill/trash, MACHINES outputs/effects/books, BUFFS/MASTERY, FARM SlimeHutch/AnimalHouse/DayUpdate, NPC schedules/home/gifts/kiss + live dayContext, CORE weather order/special charm/debug_start skip); 2000 host tests + verify_migration green; heap `0x451f2000` (~85.9 MB) Town, `0x44ce4000`-`0x44c68000` (~80.1-80.6 MB) Volcano/BathHouse, `0x44c2b000` (~79.9 MB) MovieTheater; 12/7/10/12 textures |
| 2026-12-19 | `ce9bbd0` | 59.9-60.0 | 1032 Town / 1268 Volcano5 / 1480 AnimalShop / 555 MasteryCave | 1080p; wave-13 merged (VOLCANO monsters/loot, DIALOGUE portraits/EngagementDialogue/Social, EVENTS-FX overlay/end behaviors, GRANDPA score/perfection, MASTERY-UI claim/pedestals, CASINO-BATH, ANIMAL-HUTCH AnimalShop/SlimeHutch, SAVES-FIDELITY zlib stored writer/qiGems, WEATHER-FX lightning/thunder/debris, ITEMS-FRIDGE/TriggerActions); 2145 host tests + verify_migration green; heap `0x45203000` (~86.0 MB) Town, `0x44c79000` (~80.2 MB) Volcano5, `0x44c80000` (~80.2 MB) AnimalShop, `0x44c11000` (~79.8 MB) MasteryCave; 12/7/10/8 textures |
| 2026-12-19 | `8967916` | 59.9-60.0 | 1032 Town / 1268 Volcano5 / 344 MaruComet & GreenTea | 1080p; wave-14 merged (WORLD-PERSISTENCE slime balls, PROGRESSION-UI tracker/mastery/buff icons, SAVES-INFRA deflateFixed/chestConsumedMineLevels, SHOPS-STOCK player stock/ClubSeller, LOCATIONS Submarine/Mermaid/NightMarket/quarry rules, VOLCANO runtime AI/projectiles/sentry, NPC-DATA 44-NPC atlas/Characters metadata, STORY MaruComet/GreenTea, WEATHER-LIGHT lightLevel/lightning farm, EVENT-FX TAS/shake/end behaviors + TileSheets_animations staged, DIALOGUE-EDGES festival portraits slot14/gift log); 2302 host tests + verify_migration green; heap `0x4521f000` (~86.1 MB) Town, `0x44c94000` (~80.3 MB) Volcano5, `0x44d11000` (~80.8 MB) MaruComet/GreenTea; 13/8/13 textures |
| 2026-12-23 | `e79638f` | 60.0 | 1032 Town / 1268 Volcano5 / 707 MovieTheater | 1080p; wave-15 merged (WORLD Quarry runtime/minecart/raccoon stump, SHOPS confirmations/stock ledger/NPC buyer, STORY MaruComet/GreenTea art + credits viewer + portrait handoff, DIALOGUE rain guards/home conditions/blessing, VOLCANO real monster sprites/Spiker direction/friendly fire/player projectiles, WEATHER bolt draw/fruit-tree helper/audio docs, OBJECTS AnimalHouse floor items persisted, PERFORMANCE releaseDom between saves + 6-map LRU cache + scene budget harness, UI mastery shrine sprites/perfection navigation/buff slot edges, AUDIT final FIDELITY_GAPS.md); 2404 host tests + verify_migration green; heap `0x455c8000` (~89.9 MB) Town, `0x4503f000` (~84.1 MB) Volcano5, `0x45003000` (~83.9 MB) MovieTheater; 13/9/11 textures |
| 2026-12-23 | `080f17b` | 59.9-60.0 | 1032 Town / 1268 Volcano5 / 707 MovieTheater / 344 FarmHouse | 1080p; wave-16 merged (MAPSEAT sitting/occupancy/collision, FISHPOND state/requests/produce/fishing/typed save, MOVEMENT full getMovementSpeed, FISH-FRENZY splash points, SAVE-MIGRATOR 1.4/1.6 subset, ITEM-STACK full canStackWith, MACHINE stack modifiers, COMBAT statue blessing/slipperiness wired, BILLBOARD calendar/help-wanted, GRANDPA-ATLAS verified 44/4 unchanged); 2528 host tests + verify_migration green; heap `0x455ca000` (~90.0 MB) Town, `0x45042000` (~84.2 MB) Volcano5, `0x45006000` (~83.9 MB) MovieTheater; 13/9/11 textures. Note: no debug key exists for a FishPond scene, so the fourth run is the ordinary FarmHouse fallback |
| 2026-12-23 | `83cae93` | 60.0 | 1032 Town / inventory, skills, social, map, crafting, animals, powers, collections, options pages | 1080p; wave-17 visual/audio parity merged (graphic inventory page with equipment/portrait/trash/close, single item-icon resolver for tools/weapons/objects + Maps/itemIcons/TileSheets_tools staged, toolbar follows farmer with pin option, skills page with XP bars/profession badges, social portrait strip/hearts/gift pips, animals page portraits, crafting icon grid, dialogue box vanilla margins/line step, powers/map/collections vanilla geometry, milking/shears cues); 2613 host tests + verify_migration green; heap `0x455ca000` (~89.9 MB) Town; 13 textures. Polish noted: skills row/footer text overlap, inventory equipment labels overflow |
| 2026-12-23 | `d384ccd` | 59.9-60.0 | 1819 Town / inventory / skills pages | 1080p; wave-18 fidelity work on base17 (real tree/grass atlas, map seats, shared tooltip, vanilla pond menu, dialogue portrait side + page arrow/jewel, cinema poster/concessions, museum donation grid + reward icons, health frame cells, coal carts, level-100 Stardrop, terrain speed buff, event speed, trash-can levels, shipping icons, letter buttons, bathing clothes). The PS3 binary was built from the tree at the start of the device run, so the last two host-only commits (museum reward icons, level-100 Stardrop) are not in it. 13 textures, heap `0x455ca000` (~90.0 MB); Town commands grew from 1032 to 1819 with the real terrain sprite atlas. Save seed preserved |
| 2026-12-23 | `4d71131` | 60.0 | 1819 Town / inventory / skills / social / crafting pages | 1080p; wave-18 second device run (binary built from base17 at the Tracker commit; the later host-only commits AnimalShop counter, Dye swatches and event sprites are host-tested only). Social page now draws real portraits, Cursors hearts, gift pips and birthday; Skills page is overlap-free; Inventory shows the shared tooltip. 13 textures, heap `0x455ca000` (~90.0 MB). Save seed preserved |
