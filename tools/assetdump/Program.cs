using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization.Metadata;
using Microsoft.Xna.Framework.Content;
using Microsoft.Xna.Framework.Graphics;
using StardewValley.GameData;
using StardewValley.GameData.Buffs;
using StardewValley.GameData.Characters;
using StardewValley.GameData.BigCraftables;
using StardewValley.GameData.Crops;
using StardewValley.GameData.FishPonds;
using StardewValley.GameData.Objects;
using StardewValley.GameData.Buildings;
using StardewValley.GameData.Shops;
using StardewValley.GameData.LocationContexts;
using StardewValley.GameData.Machines;
using StardewValley.GameData.Locations;
using StardewValley.GameData.WildTrees;
using StardewValley.GameData.FloorsAndPaths;
using StardewValley.GameData.Movies;
using StardewValley.GameData.Minecarts;
using StardewValley.GameData.Shirts;
using StardewValley.GameData.SpecialOrders;
using StardewValley.GameData.Weapons;
using StardewValley.GameData.FarmAnimals;
using StardewValley.GameData.Fences;
using StardewValley.GameData.FruitTrees;
using StardewValley.GameData.GarbageCans;
using StardewValley.GameData.GiantCrops;
using StardewValley.GameData.HomeRenovations;
using StardewValley.GameData.MakeoverOutfits;
using StardewValley.GameData.Museum;
using StardewValley.GameData.Pants;
using StardewValley.GameData.Pets;
using StardewValley.GameData.Powers;
using StardewValley.GameData.Tools;
using StardewValley.GameData.Weddings;
using StardewValley.GameData.WorldMaps;
using StardewValley.GameData.Crafting;
using StardewValley.GameData.Bundles;
using xTile;
using xTile.ObjectModel;

internal sealed class NullServiceProvider : IServiceProvider
{
    public object? GetService(Type serviceType) => null;
}

internal static class Program
{
    private static readonly JsonSerializerOptions Indented = new()
    {
        WriteIndented = true,
        IncludeFields = true
    };

    private static int Main(string[] args)
    {
        string? gameDir = Environment.GetEnvironmentVariable("STARDEW_GAME_DIR");
        string? output = null;
        var textureOnly = new List<string>();
        for (int i = 0; i < args.Length; i++)
        {
            switch (args[i])
            {
                case "--game-dir" when i + 1 < args.Length:
                    gameDir = args[++i];
                    break;
                case "--out" when i + 1 < args.Length:
                    output = args[++i];
                    break;
                case "--texture" when i + 1 < args.Length:
                    textureOnly.Add(args[++i]);
                    break;
                default:
                    Console.Error.WriteLine("usage: assetdump [--game-dir DIR] [--out DIR] [--texture NAME]...");
                    return 2;
            }
        }

        if (string.IsNullOrWhiteSpace(gameDir))
        {
            Console.Error.WriteLine("STARDEW_GAME_DIR is not set and --game-dir was not provided");
            return 2;
        }
        output ??= Path.Combine(Environment.CurrentDirectory, "assets");
        Directory.CreateDirectory(Path.Combine(output, "data"));
        Directory.CreateDirectory(Path.Combine(output, "maps"));
        Directory.CreateDirectory(Path.Combine(output, "textures"));

        string contentRoot = Path.Combine(gameDir, "Content");
        if (!Directory.Exists(contentRoot))
        {
            Console.Error.WriteLine($"Content directory not found: {contentRoot}");
            return 2;
        }

        var content = new ContentManager(new NullServiceProvider(), contentRoot);
        if (textureOnly.Count > 0)
        {
            // Targeted extraction: load just the named texture assets and stop.
            // Used to stage sheets that the regular passes do not reference,
            // such as VolcanoLayouts/Layouts.
            foreach (string textureName in textureOnly)
            {
                string source = Path.Combine(contentRoot,
                    textureName.Replace('\\', '/') + ".xnb");
                if (!File.Exists(source))
                {
                    string? directory = Path.GetDirectoryName(source);
                    string? fileName = Path.GetFileName(source);
                    if (directory != null && fileName != null && Directory.Exists(directory))
                    {
                        string? match = Directory.EnumerateFiles(directory)
                            .FirstOrDefault(candidate => string.Equals(
                                Path.GetFileName(candidate), fileName,
                                StringComparison.OrdinalIgnoreCase));
                        if (match != null) source = match;
                    }
                }
                if (!File.Exists(source))
                {
                    Console.Error.WriteLine($"texture missing: {textureName}");
                    return 1;
                }
                DecodedTexture texture = LoadTexture(source);
                string baseName = textureName.Replace('\\', '_').Replace('/', '_');
                WriteTexture(texture, Path.Combine(output, "textures", baseName));
                Console.WriteLine($"texture {textureName}: {texture.Width}x{texture.Height}");
            }
            return 0;
        }
        var textureNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        var crops = content.Load<Dictionary<string, CropData>>("Data/Crops");
        File.WriteAllText(Path.Combine(output, "data", "crops.json"),
            JsonSerializer.Serialize(crops, Indented));

        var objects = content.Load<Dictionary<string, ObjectData>>("Data/Objects");
        File.WriteAllText(Path.Combine(output, "data", "objects.json"),
            JsonSerializer.Serialize(objects, Indented));

        // Wave 4 crafting: 62 of 150 Data/CraftingRecipes rows produce a
        // BigCraftable. Without this table the runtime can only fall back to
        // the raw item id for name/price, so crafted chests and furnaces
        // would sell for 0g under a numeric label.
        var bigCraftables = content.Load<Dictionary<string, BigCraftableData>>("Data/BigCraftables");
        File.WriteAllText(Path.Combine(output, "data", "big_craftables.json"),
            JsonSerializer.Serialize(bigCraftables, Indented));

        var furniture = content.Load<Dictionary<string, string>>("Data/Furniture");
        File.WriteAllText(Path.Combine(output, "data", "furniture.json"),
            JsonSerializer.Serialize(furniture, Indented));

        // Combat: Data/Monsters and Data/Weapons are Dictionary<string,string>
        // tables (DataLoader.cs:364; Monster.parseMonsterInfo,
        // Monster.cs:424-464). Keep the raw slash strings so the runtime parser
        // (sim/monster_data, sim/weapon_data) is the single interpretation
        // point, exactly like Data/Furniture above.
        var monsters = content.Load<Dictionary<string, string>>("Data/Monsters");
        File.WriteAllText(Path.Combine(output, "data", "monsters.json"),
            JsonSerializer.Serialize(monsters, Indented));
        var weapons = content.Load<Dictionary<string, WeaponData>>("Data/Weapons");
        File.WriteAllText(Path.Combine(output, "data", "weapons.json"),
            JsonSerializer.Serialize(weapons, Indented));
        // Monster sprites live one file per sheet under Characters/Monsters;
        // the melee weapon sheet is TileSheets/weapons. Enumerate the real
        // directory instead of Data/Monsters keys: four keys (Frost Jelly,
        // Shadow Guy, Skeleton Warrior, Sludge) reuse another sheet and have no
        // file of their own (GreenSlime.cs:156,174,207; ShadowGuy.cs:55;
        // Skeleton.cs:40), while the directory also holds _dangerous variants
        // the data table never names directly.
        string monstersRoot = Path.Combine(contentRoot, "Characters", "Monsters");
        if (Directory.Exists(monstersRoot))
        {
            foreach (string file in Directory.EnumerateFiles(monstersRoot, "*.xnb"))
                textureNames.Add("Characters/Monsters/" + Path.GetFileNameWithoutExtension(file));
        }
        else
        {
            Console.WriteLine($"monster texture directory missing: {monstersRoot}");
        }
        textureNames.Add("TileSheets/weapons");

        var buildings = content.Load<Dictionary<string, BuildingData>>("Data/Buildings");
        File.WriteAllText(Path.Combine(output, "data", "buildings.json"),
            JsonSerializer.Serialize(buildings, Indented));

        // Data/Shops drives the buy/sell menus. Serializing the typed graph keeps
        // every vanilla field (conditions, price modifiers, stock limits) so the
        // runtime can replicate ShopBuilder.GetShopStock without guessing.
        var shops = content.Load<Dictionary<string, ShopData>>("Data/Shops");
        File.WriteAllText(Path.Combine(output, "data", "shops.json"),
            JsonSerializer.Serialize(shops, Indented));
        // Shop owners are not necessarily Town NPCs (Marlon, Krobus, Dwarf,
        // Sandy...), so the Town-only character pass above would miss their
        // portraits. Only real files are added: many 1.6 shops use the
        // AnyOrNone/Any pseudo-owner with an empty Portrait, and those keep the
        // runtime's placeholder instead of a bogus texture.
        var shopPortraitNames = new SortedSet<string>(StringComparer.Ordinal);
        foreach (var shop in shops.Values)
        {
            if (shop?.Owners == null)
                continue;
            foreach (var owner in shop.Owners)
            {
                if (owner == null)
                    continue;
                foreach (string candidate in new[] { owner.Id, owner.Name })
                {
                    if (!string.IsNullOrEmpty(candidate))
                        shopPortraitNames.Add(candidate);
                }
                if (!string.IsNullOrEmpty(owner.Portrait))
                {
                    string portrait = owner.Portrait.Replace('\\', '/');
                    if (!portrait.StartsWith("Portraits/", StringComparison.Ordinal))
                        portrait = "Portraits/" + portrait;
                    textureNames.Add(portrait);
                }
            }
        }
        foreach (string name in shopPortraitNames)
        {
            string portrait = "Portraits/" + name;
            if (File.Exists(Path.Combine(contentRoot, portrait.Replace('/', Path.DirectorySeparatorChar) + ".xnb")))
                textureNames.Add(portrait);
        }
        foreach (var building in buildings.Values)
        {
            if (!string.IsNullOrEmpty(building.Texture))
                textureNames.Add(building.Texture);
            if (building.Skins != null)
                foreach (var skin in building.Skins)
                    if (skin != null && !string.IsNullOrEmpty(skin.Texture))
                        textureNames.Add(skin.Texture);
        }

        // Wave 2: Data/Characters drives NPC spawning and the sprite atlas.
        // Wave 11: every 1.6 character is included, not just HomeRegion ==
        // "Town". Wizard, Sandy, Krobus, Gunther, Morris and the Dwarf live in
        // other regions but still appear in Town interiors and festivals, and
        // their sprites are now staged. Schedules live in a separate
        // Dictionary<string, string> per character (Utility.cs:5796 loads
        // Characters/schedules/<Name>).
        // The emitted JSON shape matches src/stardew_ps3/content/npc.nim's
        // loadCharacterData exactly (name/displayName/birthdaySeason/
        // birthdayDay/age/homeLocation/defaultTileX/Y/datable/socialAnxieties/
        // spritePath/portraitPath/schedules/atlasRows).
        var allCharacters = content.Load<Dictionary<string, CharacterData>>("Data/Characters");
        var townCharacters = new List<object>();
        // Wave 2 social core: Characters/Dialogue/<Name> carries the same
        // Dictionary<string,string> shape as schedules (NPC.cs:438-472), so we
        // clone the schedule extraction pattern verbatim. Keys are vanilla's
        // location_dayShort / location_x_y / $neutral forms; values keep their
        // || candidate lists and %token/@/$h markers untouched because the
        // runtime resolver (sim/dialogue.resolveLine) strips them at display
        // time. Collected in the same Ordinal order as townCharacters so spawn
        // index i addresses the i-th entry in both files.
        var townDialogues = new Dictionary<string, Dictionary<string, string>>(StringComparer.Ordinal);
        int atlasRowCursor = 0;
        foreach (var pair in allCharacters.OrderBy(p => p.Key, StringComparer.Ordinal))
        {
            var data = pair.Value;
            if (data == null)
                continue;
            string textureName = string.IsNullOrEmpty(data.TextureName) ? pair.Key : data.TextureName;
            // Schedule lookup is best-effort: a missing file means the NPC has
            // no scripted movement today, which the runtime tolerates by
            // skipping it at spawn (npc_runtime.spawnCharacters checks entries).
            Dictionary<string, string>? schedule = null;
            try
            {
                schedule = content.Load<Dictionary<string, string>>("Characters/schedules/" + pair.Key);
            }
            catch (ContentLoadException)
            {
                Console.WriteLine($"schedule missing for {pair.Key}; spawning without movement");
            }
            // Dialogue extraction mirrors the schedule block: same XNB type,
            // same best-effort contract. A missing Characters/Dialogue/<Name>
            // means the NPC simply has no authored lines yet, which
            // resolveLine handles by returning none so talkToNpc falls back to
            // its HUD notice instead of showing an empty box.
            Dictionary<string, string>? dialogue = null;
            try
            {
                dialogue = content.Load<Dictionary<string, string>>("Characters/Dialogue/" + pair.Key);
            }
            catch (ContentLoadException)
            {
                Console.WriteLine($"dialogue missing for {pair.Key}; runtime keeps placeholder");
            }
            if (dialogue is not null && dialogue.Count > 0)
                townDialogues[pair.Key] = dialogue;
            // Every character occupies Size.Y rows of cells stacked vertically
            // in the sheet; we record the cell size so the atlas packer can
            // normalize short cells (Krobus/Dwarf are 16x24) into the runtime's
            // fixed 16x32 source quad. Size.X must be 16 for the 4-direction
            // layout scene.nim emits (baseX in {0,16,32,48}); wider cells are
            // skipped with a warning rather than producing garbage UVs.
            // Size is a non-nullable Point struct defaulting to (16, 32) in
            // CharacterData.cs:203, so the ?. operator does not apply; read it
            // directly and let the guard below catch genuine overrides.
            int cellWidth = data.Size.X;
            int cellHeight = data.Size.Y;
            if (cellWidth != 16 || cellHeight < 1 || cellHeight > 32)
            {
                Console.WriteLine($"skipping {pair.Key}: non-standard cell size {cellWidth}x{cellHeight}");
                continue;
            }
            // Birthday season enum -> lowercase string expected by npc.nim.
            string birthdaySeason = data.BirthSeason.HasValue
                ? data.BirthSeason.Value.ToString().ToLowerInvariant()
                : "spring";
            int atlasRows = 1; // refined below once the sheet is loaded
            // NPC.getMugShotSourceRect (NPC.cs:5251-5254): MugShotSourceRect
            // is nullable; the default is a 16x24 cell at (0, age==2 ? 4 : 0).
            Microsoft.Xna.Framework.Rectangle mugShot = data.MugShotSourceRect ??
                new Microsoft.Xna.Framework.Rectangle(0, (int)data.Age == 2 ? 4 : 0, 16, 24);
            townCharacters.Add(new
            {
                name = pair.Key,
                // Festival placement index (CharacterData.FestivalVanillaActorIndex,
                // Data/Characters). The Set-Up layer of a festival map stores
                // tileIndex = actorIndex * 4 + facingDirection, so the event
                // loader needs this exact index to name the actor (Event.cs:3282-3306).
                festivalActorIndex = data.FestivalVanillaActorIndex,
                displayName = data.DisplayName ?? pair.Key,
                birthdaySeason,
                birthdayDay = data.BirthDay > 0 ? data.BirthDay : 1,
                age = data.Age.ToString().ToLowerInvariant(),
                homeLocation = string.IsNullOrEmpty(data.HomeRegion) ? "Town" : data.HomeRegion,
                // NPC.ReadNpcHomeData (NPC.cs:851-866): the Home list carries the
                // real default map/tile/direction per character. Krobus lives in
                // the Sewer and the Dwarf in the Mine, Wizard in WizardHouse, ...
                // Conditions are kept verbatim so the runtime can pick the first
                // unconditional row exactly like vanilla's CheckConditions.
                home = data.Home?.Select(h => new
                {
                    location = h.Location ?? "",
                    tileX = h.Tile.X,
                    tileY = h.Tile.Y,
                    direction = h.Direction ?? "",
                    condition = h.Condition ?? ""
                }).ToList(),
                defaultTileX = 0,
                defaultTileY = 0,
                cellWidth,
                cellHeight,
                datable = data.CanBeRomanced,
                // Wave 14: the real 1.6 perfection inputs instead of the
                // datable stand-in. Utility.getMaxedFriendshipPercent skips a
                // character when !PerfectionScore or when CanSocialize is
                // immutably false, and caps romanceable NPCs at 8 hearts
                // (Utility.cs:3004-3031). CanSocialize is a game-state query,
                // kept verbatim so content/npc.nim can evaluate it; null means
                // "use the default" and is emitted as an empty string.
                canBeRomanced = data.CanBeRomanced,
                canSocialize = data.CanSocialize ?? "",
                perfectionScore = data.PerfectionScore,
                socialAnxieties = (int)data.SocialAnxiety,
                spritePath = "Characters/" + textureName,
                portraitPath = "Portraits/" + textureName,
                schedules = schedule ?? new Dictionary<string, string>(),
                // NPC.getMugShotSourceRect (NPC.cs:5251-5254): the small
                // portrait cell the Social menu draws; defaults to a 16x24
                // cell at (0, age==2 ? 4 : 0).
                mugShotX = mugShot.X,
                mugShotY = mugShot.Y,
                mugShotW = mugShot.Width,
                mugShotH = mugShot.Height,
                atlasRows
            });
            // Wave 14: normalize backslashes so the atlas lookup and the
            // extracted texture key agree (loadedTextures is case-insensitive
            // but not separator-insensitive). "Monsters\Shadow_Brute" became
            // an unpacked NPC before this.
            textureNames.Add("Characters/" + textureName.Replace('\\', '/'));
            textureNames.Add("Portraits/" + textureName.Replace('\\', '/'));
        }
        File.WriteAllText(Path.Combine(output, "data", "characters.json"),
            JsonSerializer.Serialize(townCharacters, Indented));
        Console.WriteLine($"characters: {townCharacters.Count} NPCs -> data/characters.json");
        // Nested-per-NPC shape (Dictionary<string, Dictionary<string, string>>)
        // so the runtime loader can deserialize straight into gDialogues without
        // a second pass. Empty dict means no Town NPC had authored dialogue yet;
        // we still write the file so boot logic distinguishes "dump ran but had
        // nothing" from "dump never ran".
        File.WriteAllText(Path.Combine(output, "data", "dialogues.json"),
            JsonSerializer.Serialize(townDialogues, Indented));
        Console.WriteLine($"dialogues: {townDialogues.Count} Town NPCs with lines -> data/dialogues.json");
        // Wave 3 weather seam: Characters/Dialogue/rainy is one flat
        // Dictionary<string,string> keyed by NPC name (probed against the real
        // XNB: 30 entries, values keep their $h#$e# markers because the runtime
        // resolver strips them at display time). loadCurrentDialogue consults it
        // before the season/bare ladder when Game1.isRaining && random.NextBool()
        // (NPC.cs:3868-3880); missing rows fall through exactly like a per-NPC
        // sheet lacking the day key.
        try
        {
            var rainy = content.Load<Dictionary<string, string>>("Characters/Dialogue/rainy");
            File.WriteAllText(Path.Combine(output, "data", "rainy.json"),
                JsonSerializer.Serialize(rainy, Indented));
            Console.WriteLine($"rainy dialogue: {rainy.Count} NPCs -> data/rainy.json");
        }
        catch (ContentLoadException)
        {
            Console.WriteLine("rainy dialogue missing; runtime skips the rain override");
        }

        // Wave 3 stochastic weather: Data/LocationContexts carries the
        // declarative WeatherConditions table that replaces the anchor-only
        // roll in sim/model.nim. System.Text.Json serializes these records as
        // {} because their members are compiler-generated backing fields with
        // no public properties (probed against the real XNB), so we emit the
        // shape by hand via dynamic dispatch on the two known members and keep
        // only what the runtime evaluator consumes:
        //   { "<contextId>": { "copyFrom": <location|null>,
        //                      "maxPassOutCost": <int>,
        //                      "conditions": [ {"weather","condition"}, ... ] } }
        // Condition strings stay verbatim GameStateQuery payloads (comma-
        // delimited terms, ! prefixes) so sim/weather.nim parses them exactly
        // like CheckConditionsImpl does (GameStateQuery.cs:2166-2200).
        // MaxPassOutCost drives the pass-out fee (Farmer.cs:5869-5877); -1
        // means "inherit Default". PassOutMail/PassOutLocations/ReviveLocations
        // are nested record lists and are not needed by the port yet.
        {
            var locCtxs = content.Load<Dictionary<string, LocationContextData>>("Data/LocationContexts");
            var sb = new StringBuilder();
            sb.Append('{');
            bool firstCtx = true;
            int totalConds = 0;
            foreach (var pair in locCtxs.OrderBy(p => p.Key, StringComparer.Ordinal))
            {
                if (!firstCtx) sb.Append(',');
                firstCtx = false;
                sb.Append(JsonSerializer.Serialize(pair.Key)).Append(":{");
                dynamic d = pair.Value;
                string? copyFrom = d.CopyWeatherFromLocation;
                int maxPassOutCost = (int)d.MaxPassOutCost;
                sb.Append("\"copyFrom\":")
                  .Append(copyFrom is null ? "null" : JsonSerializer.Serialize(copyFrom));
                sb.Append(",\"maxPassOutCost\":").Append(maxPassOutCost);
                sb.Append(",\"conditions\":[");
                var conds = pair.Value.WeatherConditions;
                for (int i = 0; i < conds.Count; i++)
                {
                    if (i > 0) sb.Append(',');
                    dynamic c = conds[i];
                    string weather = c.Weather ?? "";
                    string condition = c.Condition ?? "";
                    sb.Append('{')
                      .Append("\"weather\":").Append(JsonSerializer.Serialize(weather))
                      .Append(",\"condition\":").Append(JsonSerializer.Serialize(condition))
                      .Append('}');
                }
                totalConds += conds.Count;
                sb.Append("]}");
            }
            sb.Append('}');
            File.WriteAllText(Path.Combine(output, "data", "location_contexts.json"), sb.ToString());
            Console.WriteLine($"location contexts: {locCtxs.Count} contexts, {totalConds} weather conditions -> data/location_contexts.json");
        }

        // Wave 3 festivals + birthdays: Data/Festivals/FestivalDates is the
        // authoritative <seasonKey><day> -> festival-name table that
        // Utility.isFestivalDay consults (Utility.cs:308-340, DataLoader.cs:
        // 218-220); per-id files under Data/Festivals/<id> carry the required
        // "conditions" row formatted locationName/start end plus ~80-105 NPC
        // dialogue lines and structural keys (name/set-up/secretSanta) that
        // belong to the event slice, not this one. We emit only what the
        // calendar/weather short-circuits need: id, displayName, locationName,
        // startTime, endTime. Rows whose map is not staged by this port (only
        // Farm/FarmHouse/BusStop/Town/SeedShop are extracted below) are still
        // written verbatim so a future interior dump lights them up without a
        // re-extract; sim/festival filters by known maps at load time.
        {
            var festDates = content.Load<Dictionary<string, string>>("Data/Festivals/FestivalDates");
            var sb = new StringBuilder();
            sb.Append('[');
            bool firstFest = true;
            int parsedCount = 0;
            int dialogueRowCount = 0;
            foreach (var pair in festDates.OrderBy(p => p.Key, StringComparer.Ordinal))
            {
                if (!firstFest) sb.Append(',');
                firstFest = false;
                string locationName = "";
                int start = 0;
                int end = 0;
                // Per-NPC speech rows for this festival. Vanilla's event engine
                // pulls them via TryGetFestivalDialogueForYear(actor,
                // actor.Name [+ "_roommate"|"_spouse"]) (Event.cs:12613-12666)
                // and walks year suffixes upward (while ContainsKey($"{key}_y{n+1}"),
                // Event.cs:4426). We keep the raw key->text pairs verbatim so
                // sim/festival can apply that exact ladder at runtime; mood
                // codes ($h/$e/#$b#) and %tokens stay untouched because
                // sim/dialogue's stripper already handles them once the line is
                // chosen.
                var dialogueRows = new Dictionary<string, string>(StringComparer.Ordinal);
                try
                {
                    var d = content.Load<Dictionary<string, string>>("Data/Festivals/" + pair.Key);
                    if (d.TryGetValue("conditions", out var rawCond))
                    {
                        // Event.tryToLoadFestivalData splits on '/' then spaces
                        // the second half into two ints (Event.cs:4337-4356).
                        string[] parts = rawCond.Split('/', StringSplitOptions.TrimEntries);
                        if (parts.Length >= 2)
                        {
                            locationName = parts[0];
                            string[] times = parts[1].Split(' ', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
                            if (times.Length >= 2 && int.TryParse(times[0], out start) && int.TryParse(times[1], out end))
                                parsedCount++;
                        }
                    }
                    foreach (var row in d)
                    {
                        if (IsFestivalStructuralKey(row.Key))
                            continue;
                        dialogueRows[row.Key] = row.Value;
                    }
                    dialogueRowCount += dialogueRows.Count;
                }
                catch (ContentLoadException)
                {
                    Console.WriteLine($"festival {pair.Key}: per-id file missing; emitting with empty conditions");
                }
                sb.Append('{')
                  .Append("\"id\":").Append(JsonSerializer.Serialize(pair.Key))
                  .Append(",\"displayName\":").Append(JsonSerializer.Serialize(pair.Value))
                  .Append(",\"locationName\":").Append(JsonSerializer.Serialize(locationName))
                  .Append(",\"startTime\":").Append(start)
                  .Append(",\"endTime\":").Append(end)
                  .Append(",\"dialogueRows\":{");
                bool firstRow = true;
                foreach (var row in dialogueRows)
                {
                    if (!firstRow) sb.Append(',');
                    firstRow = false;
                    sb.Append(JsonSerializer.Serialize(row.Key)).Append(':')
                      .Append(JsonSerializer.Serialize(row.Value));
                }
                sb.Append("}}");
            }
            sb.Append(']');
            File.WriteAllText(Path.Combine(output, "data", "festivals.json"), sb.ToString());
            Console.WriteLine($"festivals: {festDates.Count} dates ({parsedCount} with parsed windows, {dialogueRowCount} speech rows) -> data/festivals.json");
        }

        // Passive festivals (Night Market, Desert Festival, Trout Derby, Squid
        // Fest): Utility.TryGetPassiveFestivalDataForDay gates on
        // StartDay<=day<=EndDay + season + optional GameStateQuery condition,
        // then forces WeatherForTomorrow="Sun" when active
        // (LocationWeather.cs:166-170, Utility.cs:5491+). Members are again
        // compiler-generated backing fields invisible to System.Text.Json
        // (same trap as LocationContexts), so dynamic dispatch reads Season/
        // StartDay/EndDay/Condition/MapReplacements by hand. MapReplacements
        // is emitted as a flat {from,to} object or null.
        {
            var passive = content.Load<System.Collections.IDictionary>("Data/PassiveFestivals");
            var sb = new StringBuilder();
            sb.Append('{');
            bool firstPf = true;
            foreach (System.Collections.DictionaryEntry kv in passive)
            {
                if (!firstPf) sb.Append(',');
                firstPf = false;
                dynamic v = kv.Value!;
                // Season is the StardewValley.Season enum, not a string
                // (RuntimeBinderException on a direct cast); ToString gives
                // "Winter"/"Spring" etc., lowercased to match getSeasonKey's
                // form (Utility.cs:1676-1684) and npc.nim's birthdaySeason.
                string seasonName = ((object)v.Season).ToString().ToLowerInvariant();
                sb.Append(JsonSerializer.Serialize(kv.Key)).Append(":{");
                sb.Append("\"season\":").Append(JsonSerializer.Serialize(seasonName));
                sb.Append(",\"startDay\":").Append((int)v.StartDay);
                sb.Append(",\"endDay\":").Append((int)v.EndDay);
                string cond = v.Condition ?? "";
                sb.Append(",\"condition\":").Append(JsonSerializer.Serialize(cond));
                var mr = v.MapReplacements as System.Collections.IDictionary;
                if (mr == null || mr.Count == 0)
                {
                    sb.Append(",\"mapReplacements\":null");
                }
                else
                {
                    sb.Append(",\"mapReplacements\":{");
                    bool firstMr = true;
                    foreach (System.Collections.DictionaryEntry mk in mr)
                    {
                        if (!firstMr) sb.Append(',');
                        firstMr = false;
                        sb.Append(JsonSerializer.Serialize(mk.Key.ToString())).Append(':')
                          .Append(JsonSerializer.Serialize(mk.Value?.ToString() ?? ""));
                    }
                    sb.Append('}');
                }
                sb.Append('}');
            }
            sb.Append('}');
            File.WriteAllText(Path.Combine(output, "data", "passive_festivals.json"), sb.ToString());
            Console.WriteLine($"passive festivals: {passive.Count} entries -> data/passive_festivals.json");
        }

        // Wave 4 crafting: Data/CraftingRecipes is a flat Dictionary<string,string>
        // where each value is a slash-delimited string parsed by CraftingRecipe's
        // constructor (CraftingRecipe.cs:88-148). Format:
        //   {ingredients} / {unused} / {outputs} / {isBigCraftable} / {unlockConditions} / {displayName}
        // Ingredients and outputs are space-separated (itemId, count) pairs.
        // We emit the raw strings verbatim so the Nim runtime can parse them
        // with the same field indices vanilla uses.
        {
            var recipes = content.Load<Dictionary<string, string>>("Data/CraftingRecipes");
            File.WriteAllText(Path.Combine(output, "data", "crafting_recipes.json"),
                JsonSerializer.Serialize(recipes, Indented));
            Console.WriteLine($"crafting recipes: {recipes.Count} -> data/crafting_recipes.json");
        }

        // Wave 4 data tables. Each one is loaded through the exact asset name
        // DataLoader.cs uses ("Data/mail" and "Data/hats" are lowercase on
        // disk; everything else is PascalCase), so a Linux install resolves
        // the file without the Windows-only case-insensitive fallback.
        // Flat string tables are written verbatim: the runtime parsers
        // (mail/quests/fish/cooking/hats/boots) are the single interpretation
        // point, exactly like Data/CraftingRecipes above.
        WriteStringTable(content, output, "Data/mail", "mail.json");
        WriteStringTable(content, output, "Data/Quests", "quests.json");
        WriteStringTable(content, output, "Data/CookingRecipes", "cooking_recipes.json");
        WriteStringTable(content, output, "Data/Fish", "fish.json");
        WriteStringTable(content, output, "Data/hats", "hats.json");
        WriteStringTable(content, output, "Data/Boots", "boots.json");
        {
            // SecretNotes is Dictionary<int,string> (DataLoader.cs:466), so
            // JSON keys come out as decimal strings ("1", "2", ...).
            var notes = content.Load<Dictionary<int, string>>("Data/SecretNotes");
            File.WriteAllText(Path.Combine(output, "data", "secret_notes.json"),
                JsonSerializer.Serialize(notes, Indented));
            Console.WriteLine($"secret notes: {notes.Count} -> data/secret_notes.json");
        }
        // Community Center bundle definitions. Data/Bundles is
        // Dictionary<string,string> keyed by "Area/index" (DataLoader.cs:126),
        // exactly the shape content/cc_data.nim consumes.
        WriteStringTable(content, output, "Data/Bundles", "bundles.json");
        {
            // Achievements is Dictionary<int,string> (DataLoader.cs:45-49);
            // keys become decimal strings in JSON. The menu collections page
            // reads the indices back from the save's <achievements> node.
            var achievements = content.Load<Dictionary<int, string>>("Data/Achievements");
            File.WriteAllText(Path.Combine(output, "data", "achievements.json"),
                JsonSerializer.Serialize(achievements, Indented));
            Console.WriteLine($"achievements: {achievements.Count} -> data/achievements.json");
        }
        {
            // FishPondData is List<FishPondData> (DataLoader.cs:230-234), not a
            // dictionary. The typed record graph is emitted with IncludeFields
            // so the pond's population/reward rules survive without picking
            // fields by hand.
            var fishPonds = content.Load<List<FishPondData>>("Data/FishPondData");
            File.WriteAllText(Path.Combine(output, "data", "fish_ponds.json"),
                JsonSerializer.Serialize(fishPonds, Indented));
            Console.WriteLine($"fish pond data: {fishPonds.Count} -> data/fish_ponds.json");
        }
        {
            // The two TV data assets are separate Dictionary<string,string>
            // tables (DataLoader.cs:555-566). Keep both under one tv.json so the
            // future TV menu has one dump to load, with the asset names as keys.
            var tv = new Dictionary<string, Dictionary<string, string>>(StringComparer.Ordinal);
            foreach (string channel in new[] { "CookingChannel", "TipChannel" })
            {
                try
                {
                    tv[channel] = content.Load<Dictionary<string, string>>("Data/TV/" + channel);
                }
                catch (ContentLoadException ex)
                {
                    Console.WriteLine($"Data/TV/{channel} missing; tv.json omits it ({ex.Message})");
                }
            }
            File.WriteAllText(Path.Combine(output, "data", "tv.json"),
                JsonSerializer.Serialize(tv, Indented));
            Console.WriteLine(
                $"tv data: {string.Join(", ", tv.Select(p => $"{p.Key}={p.Value.Count}"))} -> data/tv.json");
        }
        {
            // Shirts/SpecialOrders/TriggerActions are typed GameData records
            // with public fields; the Indented options set IncludeFields=true,
            // so every vanilla field (including nested objective/reward and
            // trigger lists) is emitted without hand-written field picking.
            var shirts = content.Load<Dictionary<string, ShirtData>>("Data/Shirts");
            File.WriteAllText(Path.Combine(output, "data", "shirts.json"),
                JsonSerializer.Serialize(shirts, Indented));
            Console.WriteLine($"shirts: {shirts.Count} -> data/shirts.json");

            var specialOrders = content.Load<Dictionary<string, SpecialOrderData>>("Data/SpecialOrders");
            File.WriteAllText(Path.Combine(output, "data", "special_orders.json"),
                JsonSerializer.Serialize(specialOrders, Indented));
            Console.WriteLine($"special orders: {specialOrders.Count} -> data/special_orders.json");

            var triggerActions = content.Load<List<TriggerActionData>>("Data/TriggerActions");
            File.WriteAllText(Path.Combine(output, "data", "trigger_actions.json"),
                JsonSerializer.Serialize(triggerActions, Indented));
            Console.WriteLine($"trigger actions: {triggerActions.Count} -> data/trigger_actions.json");
        }

        // Machine processing data: Data/Machines is the missing input for the
        // port's machines (Furnace/Keg/Preserves Jar and friends). The records
        // serialize as {} through System.Text.Json because their members are
        // backing fields, so read them dynamically and emit only fields that
        // exist. Absent/null optional fields are omitted, never invented.
        // MachineOutputTrigger.DayUpdate is a trigger enum value, not an
        // output field; it appears under triggers[].trigger.
        {
            var machines = content.Load<Dictionary<string, MachineData>>("Data/Machines");
            var root = new JsonObject();
            foreach (var pair in machines.OrderBy(p => p.Key, StringComparer.Ordinal))
            {
                dynamic m = pair.Value;
                var machineObj = new JsonObject();
                // MachineData scalar fields. These are plain fields/booleans
                // in the XNB; nested lists/records (OutputRules, effects,
                // modifiers, custom fields) are handled separately below or
                // intentionally omitted. Empty optional strings are omitted.
                machineObj["hasInput"] = (bool)m.HasInput;
                machineObj["hasOutput"] = (bool)m.HasOutput;
                string? interactMethod = m.InteractMethod;
                if (!string.IsNullOrEmpty(interactMethod))
                    machineObj["interactMethod"] = interactMethod;
                machineObj["workingEffectChance"] = (double)m.WorkingEffectChance;
                machineObj["allowLoadWhenFull"] = (bool)m.AllowLoadWhenFull;
                machineObj["wobbleWhileWorking"] = (bool)m.WobbleWhileWorking;
                machineObj["showNextIndexWhileWorking"] =
                    (bool)m.ShowNextIndexWhileWorking;
                machineObj["showNextIndexWhenReady"] =
                    (bool)m.ShowNextIndexWhenReady;
                machineObj["allowFairyDust"] = (bool)m.AllowFairyDust;
                machineObj["isIncubator"] = (bool)m.IsIncubator;
                machineObj["onlyCompleteOvernight"] = (bool)m.OnlyCompleteOvernight;
                string? invalidItemMessage = m.InvalidItemMessage;
                if (!string.IsNullOrEmpty(invalidItemMessage))
                    machineObj["invalidItemMessage"] = invalidItemMessage;
                string? invalidItemMessageCondition = m.InvalidItemMessageCondition;
                if (!string.IsNullOrEmpty(invalidItemMessageCondition))
                    machineObj["invalidItemMessageCondition"] =
                        invalidItemMessageCondition;
                string? invalidCountMessage = m.InvalidCountMessage;
                if (!string.IsNullOrEmpty(invalidCountMessage))
                    machineObj["invalidCountMessage"] = invalidCountMessage;
                string? clearContentsOvernightCondition =
                    m.ClearContentsOvernightCondition;
                if (!string.IsNullOrEmpty(clearContentsOvernightCondition))
                    machineObj["clearContentsOvernightCondition"] =
                        clearContentsOvernightCondition;
                var rulesArr = new JsonArray();
                var rules = (System.Collections.IEnumerable?)m.OutputRules;
                if (rules != null)
                {
                    foreach (var ruleObj in rules)
                    {
                        dynamic rule = ruleObj!;
                        var ruleJson = new JsonObject();
                        string? ruleId = rule.Id;
                        if (!string.IsNullOrEmpty(ruleId)) ruleJson["id"] = ruleId;
                        ruleJson["minutesUntilReady"] = (int)rule.MinutesUntilReady;
                        ruleJson["daysUntilReady"] = (int)rule.DaysUntilReady;
                        ruleJson["useFirstValidOutput"] = (bool)rule.UseFirstValidOutput;

                        var triggersArr = new JsonArray();
                        var triggers = (System.Collections.IEnumerable?)rule.Triggers;
                        if (triggers != null)
                        {
                            foreach (var triggerObj in triggers)
                            {
                                dynamic trigger = triggerObj!;
                                var triggerJson = new JsonObject();
                                string? triggerId = trigger.Id;
                                if (!string.IsNullOrEmpty(triggerId)) triggerJson["id"] = triggerId;
                                object? triggerValue = trigger.Trigger;
                                triggerJson["trigger"] = triggerValue?.ToString() ?? "";
                                string? requiredItemId = trigger.RequiredItemId;
                                if (!string.IsNullOrEmpty(requiredItemId))
                                    triggerJson["requiredItemId"] = requiredItemId;
                                triggerJson["requiredCount"] = (int)trigger.RequiredCount;
                                var tags = (System.Collections.IEnumerable?)trigger.RequiredTags;
                                if (tags != null)
                                {
                                    var tagArr = new JsonArray();
                                    foreach (var tag in tags)
                                        if (tag != null) tagArr.Add(tag.ToString());
                                    if (tagArr.Count > 0) triggerJson["requiredTags"] = tagArr;
                                }
                                string? condition = trigger.Condition;
                                if (!string.IsNullOrEmpty(condition))
                                    triggerJson["condition"] = condition;
                                triggersArr.Add(triggerJson);
                            }
                        }
                        ruleJson["triggers"] = triggersArr;

                        var outputsArr = new JsonArray();
                        var outputs = (System.Collections.IEnumerable?)rule.OutputItem;
                        if (outputs != null)
                        {
                            foreach (var outputObj in outputs)
                            {
                                dynamic outputItem = outputObj!;
                                var outputJson = new JsonObject();
                                string? outputId = outputItem.Id;
                                if (!string.IsNullOrEmpty(outputId)) outputJson["id"] = outputId;
                                string? itemId = outputItem.ItemId;
                                if (!string.IsNullOrEmpty(itemId)) outputJson["itemId"] = itemId;
                                outputJson["minStack"] = (int)outputItem.MinStack;
                                outputJson["maxStack"] = (int)outputItem.MaxStack;
                                string? outputMethod = outputItem.OutputMethod;
                                if (!string.IsNullOrEmpty(outputMethod))
                                    outputJson["outputMethod"] = outputMethod;
                                object? preserveValue = outputItem.PreserveType;
                                string? preserveName = preserveValue?.ToString();
                                if (!string.IsNullOrEmpty(preserveName))
                                    outputJson["preserveType"] = preserveName;
                                string? preserveId = outputItem.PreserveId;
                                if (!string.IsNullOrEmpty(preserveId))
                                    outputJson["preserveId"] = preserveId;
                                outputsArr.Add(outputJson);
                            }
                        }
                        ruleJson["outputs"] = outputsArr;

                        rulesArr.Add(ruleJson);
                    }
                }
                machineObj["outputRules"] = rulesArr;
                root[pair.Key] = machineObj;
            }
            var machineJsonOptions = new JsonSerializerOptions
            {
                WriteIndented = true,
                TypeInfoResolver = new DefaultJsonTypeInfoResolver()
            };
            File.WriteAllText(Path.Combine(output, "data", "machines.json"),
                root.ToJsonString(machineJsonOptions));
            Console.WriteLine($"machines: {machines.Count} -> data/machines.json");
        }

        // Wave 6: trinkets and buffs. Both are typed GameData tables whose
        // records carry the icon texture name (TrinketData.Texture is read by
        // TrinketDataDefinition.GetData; BuffData.IconTexture by Buff.cs:177),
        // so collecting those names here keeps the icon sheets in the same
        // dump as the data that points at them. Serializing the typed graph
        // keeps every vanilla field without hand-picking.
        {
            var trinkets = content.Load<Dictionary<string, TrinketData>>("Data/Trinkets");
            File.WriteAllText(Path.Combine(output, "data", "trinkets.json"),
                JsonSerializer.Serialize(trinkets, Indented));
            int trinketTextures = 0;
            foreach (var pair in trinkets)
            {
                dynamic t = pair.Value;
                string? texture = t.Texture;
                if (!string.IsNullOrEmpty(texture))
                {
                    textureNames.Add(texture.Replace('\\', '/'));
                    trinketTextures++;
                }
            }
            Console.WriteLine($"trinkets: {trinkets.Count} ({trinketTextures} icon textures) -> data/trinkets.json");
        }
        {
            var buffs = content.Load<Dictionary<string, BuffData>>("Data/Buffs");
            File.WriteAllText(Path.Combine(output, "data", "buffs.json"),
                JsonSerializer.Serialize(buffs, Indented));
            int buffTextures = 0;
            foreach (var pair in buffs)
            {
                dynamic b = pair.Value;
                string? iconTexture = b.IconTexture;
                if (!string.IsNullOrEmpty(iconTexture))
                {
                    textureNames.Add(iconTexture.Replace('\\', '/'));
                    buffTextures++;
                }
            }
            Console.WriteLine($"buffs: {buffs.Count} ({buffTextures} icon textures) -> data/buffs.json");
        }

        // Wave 7: the remaining 1.6 data tables the next fronts need. Every
        // asset name matches DataLoader.cs exactly and the typed graph is
        // serialized with IncludeFields, so no vanilla field is hand-picked or
        // dropped:
        //   Data/Locations        per-location fish/forage/artifact tables
        //   Data/WildTrees        tree growth, tap and seed rules
        //   Data/FloorsAndPaths   floor/path item rules (FloorPathData)
        //   Data/AdditionalWallpaperFlooring  extra wallpaper/floor styles;
        //                         their Texture sheets are collected below
        //   Data/Movies + Data/MoviesReactions  movie theater
        //   Data/Minecarts        minecart network graph
        //   Data/NPCGiftTastes    flat gift table (gift_tastes.json)
        // There is no Data/Wallpapers or Data/Floors asset in 1.6: the base
        // wallpaper/floor sprites are the Maps/wallpapers_2 and
        // Maps/walls_and_floors sheets (also collected below), and the extra
        // styles come from AdditionalWallpaperFlooring.
        {
            var locations = content.Load<Dictionary<string, LocationData>>("Data/Locations");
            File.WriteAllText(Path.Combine(output, "data", "locations.json"),
                JsonSerializer.Serialize(locations, Indented));
            Console.WriteLine($"locations: {locations.Count} -> data/locations.json");

            var wildTrees = content.Load<Dictionary<string, WildTreeData>>("Data/WildTrees");
            File.WriteAllText(Path.Combine(output, "data", "wild_trees.json"),
                JsonSerializer.Serialize(wildTrees, Indented));
            Console.WriteLine($"wild trees: {wildTrees.Count} -> data/wild_trees.json");

            var floorsAndPaths = content.Load<Dictionary<string, FloorPathData>>("Data/FloorsAndPaths");
            File.WriteAllText(Path.Combine(output, "data", "floors_and_paths.json"),
                JsonSerializer.Serialize(floorsAndPaths, Indented));
            Console.WriteLine($"floors and paths: {floorsAndPaths.Count} -> data/floors_and_paths.json");

            var wallpaperFlooring = content.Load<List<ModWallpaperOrFlooring>>("Data/AdditionalWallpaperFlooring");
            File.WriteAllText(Path.Combine(output, "data", "wallpaper_flooring.json"),
                JsonSerializer.Serialize(wallpaperFlooring, Indented));
            foreach (var entry in wallpaperFlooring)
                if (entry != null && !string.IsNullOrEmpty(entry.Texture))
                    textureNames.Add(entry.Texture.Replace('\\', '/'));
            Console.WriteLine($"wallpaper/flooring: {wallpaperFlooring.Count} -> data/wallpaper_flooring.json");

            var movies = content.Load<List<MovieData>>("Data/Movies");
            File.WriteAllText(Path.Combine(output, "data", "movies.json"),
                JsonSerializer.Serialize(movies, Indented));
            Console.WriteLine($"movies: {movies.Count} -> data/movies.json");

            var movieReactions = content.Load<List<MovieCharacterReaction>>("Data/MoviesReactions");
            File.WriteAllText(Path.Combine(output, "data", "movie_reactions.json"),
                JsonSerializer.Serialize(movieReactions, Indented));
            Console.WriteLine($"movie reactions: {movieReactions.Count} -> data/movie_reactions.json");

            var minecarts = content.Load<Dictionary<string, MinecartNetworkData>>("Data/Minecarts");
            File.WriteAllText(Path.Combine(output, "data", "minecarts.json"),
                JsonSerializer.Serialize(minecarts, Indented));
            Console.WriteLine($"minecarts: {minecarts.Count} -> data/minecarts.json");
        }
        WriteStringTable(content, output, "Data/NPCGiftTastes", "gift_tastes.json");

        // Wave 9: the remaining 1.6 data tables. Data/Professions and
        // Data/Mastery do not exist as content assets (profession constants are
        // code in Farmer.cs:153-157 and mastery rewards are handled in
        // Utility.cs/Farmer.cs), so there is nothing to extract for them.
        // Each name/type is the exact pair DataLoader.cs loads.
        WriteData<Dictionary<string, PowersData>>(content, output, "Data/Powers", "powers.json");
        WriteData<List<TailorItemRecipe>>(content, output, "Data/TailoringRecipes", "tailoring_recipes.json");
        WriteData<Dictionary<string, WorldMapRegionData>>(content, output, "Data/WorldMap", "world_map_data.json");
        WriteData<Dictionary<string, HomeRenovation>>(content, output, "Data/HomeRenovations", "home_renovations.json");
        WriteData<Dictionary<string, WeaponData>>(content, output, "Data/Weapons", "weapons.json");
        WriteData<Dictionary<string, ToolData>>(content, output, "Data/Tools", "tools.json");
        WriteData<Dictionary<string, FenceData>>(content, output, "Data/Fences", "fences.json");
        WriteData<Dictionary<string, FarmAnimalData>>(content, output, "Data/FarmAnimals", "farm_animals.json");
        WriteData<Dictionary<string, FruitTreeData>>(content, output, "Data/FruitTrees", "fruit_trees.json");
        WriteData<Dictionary<string, PetData>>(content, output, "Data/Pets", "pets.json");
        WriteData<Dictionary<string, MonsterSlayerQuestData>>(content, output, "Data/MonsterSlayerQuests", "monster_slayer_quests.json");
        WriteData<Dictionary<string, MuseumRewards>>(content, output, "Data/MuseumRewards", "museum_rewards.json");
        WriteData<List<RandomBundleData>>(content, output, "Data/RandomBundles", "random_bundles.json");
        WriteData<Dictionary<string, JukeboxTrackData>>(content, output, "Data/JukeboxTracks", "jukebox_tracks.json");
        WriteData<Dictionary<string, string>>(content, output, "Data/PaintData", "paint_data.json");
        WriteData<Dictionary<string, PantsData>>(content, output, "Data/Pants", "pants.json");
        WriteData<Dictionary<int, string>>(content, output, "Data/HairData", "hair_data.json");
        WriteData<Dictionary<string, string>>(content, output, "Data/ChairTiles", "chair_tiles.json");
        WriteData<Dictionary<string, GiantCropData>>(content, output, "Data/GiantCrops", "giant_crops.json");
        WriteData<GarbageCanData>(content, output, "Data/GarbageCans", "garbage_cans.json");
        WriteData<Dictionary<string, IncomingPhoneCallData>>(content, output, "Data/IncomingPhoneCalls", "incoming_phone_calls.json");
        WriteData<List<LostItem>>(content, output, "Data/LostItemsShop", "lost_items_shop.json");
        WriteData<List<MakeoverOutfit>>(content, output, "Data/MakeoverOutfits", "makeover_outfits.json");
        WriteData<Dictionary<string, MannequinData>>(content, output, "Data/Mannequins", "mannequins.json");
        WriteData<Dictionary<string, string>>(content, output, "Data/EngagementDialogue", "engagement_dialogue.json");
        WriteData<List<ConcessionItemData>>(content, output, "Data/Concessions", "concessions.json");
        WriteData<List<ConcessionTaste>>(content, output, "Data/ConcessionTastes", "concession_tastes.json");
        WriteData<Dictionary<string, string>>(content, output, "Data/AquariumFish", "aquarium_fish.json");
        WriteData<List<ModFarmType>>(content, output, "Data/AdditionalFarms", "additional_farms.json");
        WriteData<WeddingData>(content, output, "Data/Weddings", "weddings.json");

        // Wave 10: the four remaining non-localized Data assets. Each name and
        // type is the exact pair DataLoader.cs loads:
        //   Data/AdditionalLanguages  List<ModLanguage>            (DataLoader.cs:61-65)
        //   Data/animationDescriptions Dictionary<string,string>   (DataLoader.cs:75-79)
        //   Data/AudioChanges         Dictionary<string, AudioCueData> (DataLoader.cs:89-93)
        //   Data/ExtraDialogue        Dictionary<string,string>   (dialogue tokens
        //                             such as Data\ExtraDialogue:Robin_Instant,
        //                             CarpenterMenu.cs:1224)
        WriteData<List<ModLanguage>>(content, output, "Data/AdditionalLanguages", "additional_languages.json");
        WriteData<Dictionary<string, string>>(content, output, "Data/animationDescriptions", "animation_descriptions.json");
        WriteData<Dictionary<string, AudioCueData>>(content, output, "Data/AudioChanges", "audio_changes.json");
        WriteData<Dictionary<string, string>>(content, output, "Data/ExtraDialogue", "extra_dialogue.json");

        // Strings/<name> are Dictionary<string,string> tables addressed by the
        // [LocalizedText Strings\<name>:Key] token (TokenParser.cs:126-156).
        // data/strings.json stays byte-for-byte as it was (the runtime reads
        // it); the complete non-localized set is written to the new
        // data/strings_all.json with the same nested Asset\Path -> Key shape
        // loadStrings already understands. Localized variants
        // (<name>.<culture>.xnb) are skipped.
        {
            var allStrings = new JsonObject();
            string stringsRoot = Path.Combine(contentRoot, "Strings");
            int stringTables = 0;
            if (Directory.Exists(stringsRoot))
            {
                foreach (string file in Directory.EnumerateFiles(stringsRoot, "*.xnb", SearchOption.AllDirectories)
                             .OrderBy(f => f, StringComparer.Ordinal))
                {
                    if (IsLocalizedAssetName(Path.GetFileNameWithoutExtension(file)))
                        continue;
                    string asset = Path.GetRelativePath(contentRoot, file);
                    asset = asset.Substring(0, asset.Length - ".xnb".Length).Replace('\\', '/');
                    try
                    {
                        var table = content.Load<Dictionary<string, string>>(asset);
                        allStrings[asset.Replace('/', '\\')] =
                            JsonSerializer.SerializeToNode(table, Indented);
                        stringTables++;
                    }
                    catch (InvalidCastException)
                    {
                        // Strings/credits is List<string> (AboutMenu.cs:40).
                        var lines = content.Load<List<string>>(asset);
                        allStrings[asset.Replace('/', '\\')] =
                            JsonSerializer.SerializeToNode(lines, Indented);
                        stringTables++;
                    }
                    catch (ContentLoadException ex)
                    {
                        Console.WriteLine($"strings {asset}: {ex.Message}");
                    }
                }
            }
            File.WriteAllText(Path.Combine(output, "data", "strings_all.json"),
                allStrings.ToJsonString(Indented));
            Console.WriteLine($"strings: {stringTables} tables -> data/strings_all.json");
        }

        // Keep this list in sync with content/locations_data.nim LocationDefs:
        // every registered location needs its converted map here, and each
        // map's sheets are added to the texture list below automatically.
        // Wave 4 adds the missing interiors/outdoors the next slices need
        // (Community Center variants, Wizard House, Sewer, Beach, Woods,
        // Railroad, Tent, Tunnel and the remaining Town houses).
        string[] mapNames =
        {
            "Farm", "FarmHouse", "BusStop", "Town", "SeedShop",
            "FarmCave", "Forest", "Backwoods", "Mine", "Mountain",
            "Saloon", "Blacksmith", "ArchaeologyHouse", "JojaMart",
            "Hospital", "HarveyRoom", "ManorHouse", "HaleyHouse",
            "JoshHouse", "SamHouse", "Trailer",
            "CommunityCenter_Refurbished", "CommunityCenter_Ruins",
            "CommunityCenter_Joja", "WizardHouse", "WizardHouseBasement",
            "Sewer", "Beach", "Woods", "Railroad", "Tent", "Tunnel",
            "FishShop", "LeahHouse", "ElliottHouse", "ScienceHouse",
            "SebastianRoom", "MarnieBarn",
            // Upgraded farmhouses (kitchen/bedroom/cellar), the greenhouse
            // interior and a few island destinations the next location slice
            // needs. Their tile sheets are collected by WriteMap below.
            "FarmHouse1", "FarmHouse2", "FarmHouse_Cellar", "Cellar",
            "Greenhouse", "IslandFarmHouse", "Island_Hut", "Island_S",
            // Wave 6 festival maps. Each festival has a base map and a "_2"
            // variant the event engine swaps in (the second is the same map
            // with the festival set-up applied); dumping both keeps the
            // runtime independent of which one vanilla loads that year.
            // Egg Festival (spring 13), Flower Dance (spring 24),
            // Luau (summer 11), Moonlight Jellies (summer 28),
            // Stardew Valley Fair (fall 16), Spirit's Eve (fall 27),
            // Festival of Ice (winter 8).
            "Town-EggFestival", "Town-EggFestival2",
            "Forest-FlowerFestival", "Forest-FlowerFestival2",
            "Beach-Luau", "Beach-Luau2",
            "Beach-Jellies", "Beach-Jellies2",
            "Town-Fair", "Town-Fair2",
            "Town-Halloween", "Town-Halloween2",
            "Forest-IceFestival", "Forest-IceFestival2",
            // Feast of the Winter Star (winter 25, Town): the base map and
            // the set-up variant, like the other seven festivals.
            "Town-Christmas", "Town-Christmas2",
            // Wave 7: every remaining Ginger Island map (the three in the
            // farmhouse group above are already staged) plus the volcano
            // caldera map.
            "Island_E", "Island_N", "Island_W", "Island_SE",
            "IslandNorthCave1", "IslandWestCave1", "IslandSouthEastCave",
            "IslandSouthEastCave_pirates", "Island_FieldOffice", "Island_Shrine",
            "Island_Secret", "Island_Resort", "Island_CaptainRoom",
            "Island_House_Bin", "Island_House_Cave", "Island_House_Restored",
            "Island_Bridge_Broken", "Island_Bridge_Repaired", "Island_N_Trader",
            "Island_W_Obelisk", "Island_FarmCave", "Caldera",
            // Wave 7: passive-festival maps (Desert Festival, Night Market,
            // Trout Derby, Squid Fest) and the _Revert/Sign variants the event
            // engine swaps back in after the festival.
            "Desert-Festival", "Beach-NightMarket",
            "Forest_FishingDerby", "Forest_FishingDerby_Revert",
            "Forest_FishingDerbySign", "Forest_FishingDerbySign_Revert",
            "Beach_SquidFest", "Beach_SquidFest_Revert",
            "Beach_SquidFestSign_Revert",
            // Wave 9: mine entrances and the Skull Cavern door. MineShaft
            // levels beyond 120 have no per-level map: they are generated in
            // code, and SkullCave is the only authored Skull Cavern map.
            "SkullCave", "SkullCaveAltar",
            // Volcano Dungeon pieces. VolcanoDungeon.cs:133 loads
            // Maps/Mines/VolcanoTemplate as the base and :1710 composes
            // Maps/Mines/Volcano_SetPieces_<3|4|8|16|32>; :376/:384/:588 apply
            // the well and dwarf-shop overrides.
            "Mines/VolcanoTemplate",
            "Mines/Volcano_SetPieces_3",
            "Mines/Volcano_SetPieces_4",
            "Mines/Volcano_SetPieces_8",
            "Mines/Volcano_SetPieces_16",
            "Mines/Volcano_SetPieces_32",
            "Mines/Volcano_Well",
            "Mines/Volcano_DwarfShop",
            // FarmHouse upgrades/renovations and the marriage variants. These
            // are MapOverrides applied to FarmHouse at runtime; FarmHouse2 was
            // already staged, but its marriage and renovation companions were
            // not.
            "FarmHouse1_marriage", "FarmHouse2_marriage",
            "FarmHouse_Bedroom_Normal", "FarmHouse_Bedroom_Open",
            "FarmHouse_ChildBed_0", "FarmHouse_ChildBed_1",
            "FarmHouse_Crib_0", "FarmHouse_Crib_1",
            "FarmHouse_CornerRoom_Add", "FarmHouse_CornerRoom_Remove",
            "FarmHouse_Cubby_Add", "FarmHouse_Cubby_Remove",
            "FarmHouse_DiningRoom_Add", "FarmHouse_DiningRoom_Remove",
            "FarmHouse_DiningRoomWall_Add", "FarmHouse_DiningRoomWall_Remove",
            "FarmHouse_ExtendedCornerRoom_Add", "FarmHouse_ExtendedCornerRoom_Remove",
            "FarmHouse_FarUpperRoom_Add", "FarmHouse_FarUpperRoom_Remove",
            "FarmHouse_SouthernRoom_Add", "FarmHouse_SouthernRoom_Remove",
            // Spouse room/patio override sheets (Farm.cs:1293).
            "spouseRooms", "spousePatios",
            // Remaining festival/event map variants.
            "Town-Theater", "Town-TheaterCC", "Town-TheaterCC-Halloween2",
            "Town-TrashGone", "Town-DogHouse"
        };
        var processedMaps = new HashSet<string>(mapNames, StringComparer.OrdinalIgnoreCase);
        foreach (string name in mapNames)
            WriteMap(content, output, name, textureNames);
        // Real mine floors are plain Maps/Mines/<level> assets (1-60 and the
        // 120 shaft floor in this install). Only numeric levels are floors;
        // mine.xnb and the volcano entries in the same directory are sheets.
        string minesRoot = Path.Combine(contentRoot, "Maps", "Mines");
        if (Directory.Exists(minesRoot))
        {
            var mineLevels = Directory.EnumerateFiles(minesRoot, "*.xnb")
                .Select(Path.GetFileNameWithoutExtension)
                .Where(name => int.TryParse(name, out _))
                .Select(int.Parse)
                .Where(level => level >= 1 && level <= 120)
                .OrderBy(level => level);
            foreach (int level in mineLevels)
            {
                processedMaps.Add("Mines/" + level);
                WriteMap(content, output, "Mines/" + level, textureNames);
            }
        }

        // Wave 10: everything else under Content/Maps. The curated list above
        // covers the runtime's registered locations; this pass catches the
        // remaining authored maps (farm buildings, bath house, club, desert,
        // witch hut, summit, movie theater, shed, slime hutch...) and the
        // tile-sheet-only files that share the directory. Each file is tried
        // as a Map first; if that fails it is queued as a texture so a sheet
        // is never silently skipped. Localized variants are ignored.
        {
            string mapsRoot = Path.Combine(contentRoot, "Maps");
            int extraMaps = 0;
            int extraTextures = 0;
            foreach (string file in Directory.EnumerateFiles(mapsRoot, "*.xnb", SearchOption.AllDirectories)
                         .OrderBy(f => f, StringComparer.Ordinal))
            {
                if (IsLocalizedAssetName(Path.GetFileNameWithoutExtension(file)))
                    continue;
                string name = Path.GetRelativePath(mapsRoot, file);
                name = name.Substring(0, name.Length - ".xnb".Length).Replace('\\', '/');
                if (!processedMaps.Add(name))
                    continue;
                try
                {
                    WriteMap(content, output, name, textureNames);
                    extraMaps++;
                    continue;
                }
                catch (Exception ex) when (ex is ContentLoadException ||
                                           ex is InvalidDataException ||
                                           ex is InvalidOperationException ||
                                           ex is ArgumentException ||
                                           ex is NullReferenceException)
                {
                    // Not an xTile map; fall through to the texture pass.
                }
                if (textureNames.Add("Maps/" + name))
                    extraTextures++;
            }
            Console.WriteLine($"extra maps: {extraMaps} maps, {extraTextures} sheets -> maps/");
        }

        // Heart/festival events live one asset per location under
        // Data/Events/<location> as Dictionary<string,string> (precondition
        // key -> slash-delimited event script; Event.cs parses them). Every
        // non-localized file is dumped so events for locations whose map is
        // not staged yet are still available without a re-extract.
        {
            var events = new SortedDictionary<string, Dictionary<string, string>>(StringComparer.Ordinal);
            string eventsRoot = Path.Combine(contentRoot, "Data", "Events");
            if (Directory.Exists(eventsRoot))
            {
                foreach (string file in Directory.EnumerateFiles(eventsRoot, "*.xnb")
                             .OrderBy(f => f, StringComparer.Ordinal))
                {
                    string location = Path.GetFileNameWithoutExtension(file);
                    // Localized variants are <location>.<culture>.xnb.
                    if (location.IndexOf('.') >= 0)
                        continue;
                    try
                    {
                        var table = content.Load<Dictionary<string, string>>("Data/Events/" + location);
                        if (table.Count > 0)
                            events[location] = table;
                    }
                    catch (ContentLoadException ex)
                    {
                        Console.WriteLine($"events {location}: {ex.Message}");
                    }
                }
            }
            File.WriteAllText(Path.Combine(output, "data", "events.json"),
                JsonSerializer.Serialize(events, Indented));
            Console.WriteLine(
                $"events: {events.Count} locations, " +
                $"{events.Values.Sum(t => t.Count)} rows -> data/events.json");
        }

        textureNames.Add("Maps/springobjects");
        textureNames.Add("TileSheets/crops");
        // Wave 6 icon sheets: buff/trinket icons, fishing bobbers and the rain
        // overlay are all drawn from fixed TileSheets (Game1.cs:2359,3005,3029;
        // Buff.cs:177). The trinket sheet is not a fixed file in 1.6: each
        // TrinketData row names its own Texture, collected with the data above.
        textureNames.Add("TileSheets/BuffsIcons");
        textureNames.Add("TileSheets/bobbers");
        textureNames.Add("TileSheets/rain");
        textureNames.Add("Characters/Farmer/farmer_base");
        textureNames.Add("Characters/Farmer/pants");
        textureNames.Add("Characters/Farmer/shirts");
        textureNames.Add("Characters/Farmer/hairstyles");
        textureNames.Add("TerrainFeatures/hoeDirt");
        textureNames.Add("TileSheets/furniture");
        textureNames.Add("TileSheets/craftables");
        // Event/festival TemporaryAnimatedSprite row sprites (the
        // `temporarySprite` command) index rows of this 64x64-cell sheet
        // (Event.cs:1264-1275). Not yet bound at runtime; dumped so the
        // event overlay can draw row sprites once a free slot is assigned.
        textureNames.Add("TileSheets/animations");
        textureNames.Add("LooseSprites/Cursors");
        // 1.6 UI sheets: Cursors_1_6 holds the powers/animals tab icons and
        // MenuTiles the inventory/hotbar cells. Only the rects the UI needs
        // are repacked into the Cursors atlas (see WriteUiAtlasRepack); the
        // full sheets are still dumped for reference.
        textureNames.Add("LooseSprites/Cursors_1_6");
        textureNames.Add("Maps/MenuTiles");
        // XMB artwork: the wooden wordmark and the day background used by the
        // character/title screens (LooseSprites/logo, LooseSprites/daybg).
        textureNames.Add("LooseSprites/logo");
        textureNames.Add("LooseSprites/daybg");
        // World map tab art: LooseSprites/map is the spring base and the
        // three seasonal overrides sit next to it (map_summer/fall/winter).
        // map_island is the Ginger Island inset.
        textureNames.Add("LooseSprites/map");
        textureNames.Add("LooseSprites/map_summer");
        textureNames.Add("LooseSprites/map_fall");
        textureNames.Add("LooseSprites/map_winter");
        textureNames.Add("LooseSprites/map_island");
        // TitleMenu loads this for the ConcernedApe splash and the title
        // buttons (TitleMenu.cs:256). The runtime only binds the cropped intro
        // atlas; the full sheet is dumped for later title-menu work.
        textureNames.Add("Minigames/TitleButtons");
        // Cloud layer of the painted title backdrop (TitleMenu draws it behind
        // the sign). Dumped as Minigames_Clouds.rgba for render/title_view.
        textureNames.Add("Minigames/Clouds");
        // Wave 7 minigame sheets: every texture the minigames load directly
        // (MineCart.cs:3838, Darts.cs:95, MaruComet.cs:50, Intro.cs:150-153,
        // GrandpaStory.cs:81, FantasyBoardGame.cs:35-36,
        // HaleyCowPictures.cs:33, TelescopeScene.cs:26-27), the seasonal boat
        // journey maps (BoatJourney.cs texture_path) and the arcade UI sheets.
        textureNames.Add("Minigames/MineCart");
        textureNames.Add("Minigames/Darts");
        textureNames.Add("Minigames/MaruComet");
        textureNames.Add("Minigames/Intro");
        textureNames.Add("Minigames/treestrip");
        textureNames.Add("Minigames/jojacorps");
        textureNames.Add("Minigames/Amuzio");
        textureNames.Add("Minigames/Xb1ProfileButton");
        textureNames.Add("Minigames/spring_boatJourneyMap");
        textureNames.Add("Minigames/summer_boatJourneyMap");
        textureNames.Add("Minigames/fall_boatJourneyMap");
        textureNames.Add("Minigames/winter_boatJourneyMap");
        textureNames.Add("LooseSprites/cowPhotos");
        textureNames.Add("LooseSprites/cowPhotosWinter");
        textureNames.Add("LooseSprites/boardGame");
        textureNames.Add("LooseSprites/boardGameBorder");
        // TelescopeScene loads these through temporaryContent; on disk they
        // live under Maps/ (Maps/nightSceneMaru*.xnb), not LooseSprites/.
        textureNames.Add("Maps/nightSceneMaru");
        textureNames.Add("Maps/nightSceneMaruTrees");
        // Maps/TargetGame and Maps/FishingGame are not plain RGBA textures
        // (the texture reader finds no Color header in FishingGame), so they
        // are deliberately not dumped here.
        // Wallpaper/flooring base sheets; Data/AdditionalWallpaperFlooring
        // contributes its own Texture names above.
        textureNames.Add("Maps/wallpapers_2");
        textureNames.Add("Maps/walls_and_floors");
        // Maps/Mines/volcano_dungeon is a Texture2D, not a Map (loading it
        // through Map threw "No Graphics Device Service"), and no decompiled
        // code references it by name; dump it as a sheet for completeness.
        textureNames.Add("Maps/Mines/volcano_dungeon");
        // Wave 6: stage every NPC portrait, not just the Town NPCs and shop
        // owners collected above. Portraits/<name>.xnb is the 64x64-per-cell
        // dialogue sheet for each character (NPC.cs portrait loading); modded
        // or non-Town NPCs (Sandy, Krobus, Dwarf, Leo, the Wizard...) would
        // otherwise have no face when their dialogue plays. Enumerating the
        // directory also picks up the seasonal variants (_Beach, _Winter,
        // _JojaMart) without hardcoding names.
        string portraitsRoot = Path.Combine(contentRoot, "Portraits");
        if (Directory.Exists(portraitsRoot))
        {
            foreach (string file in Directory.EnumerateFiles(portraitsRoot, "*.xnb"))
                textureNames.Add("Portraits/" + Path.GetFileNameWithoutExtension(file));
        }
        // Wave 10: every remaining non-localized texture in the directories
        // the runtime draws from. Characters holds NPC/kid/farmer/seasonal
        // sprite sheets next to its Dialogue and schedules data (skipped here);
        // LooseSprites and Effects are pure sheets. Names already collected by
        // the data/map passes stay untouched because textureNames is a set.
        foreach (string directory in new[] { "Characters", "LooseSprites", "Effects" })
        {
            string root = Path.Combine(contentRoot, directory);
            if (!Directory.Exists(root))
                continue;
            foreach (string file in Directory.EnumerateFiles(root, "*.xnb", SearchOption.AllDirectories))
            {
                if (IsLocalizedAssetName(Path.GetFileNameWithoutExtension(file)))
                    continue;
                string name = Path.GetRelativePath(contentRoot, file);
                name = name.Substring(0, name.Length - ".xnb".Length).Replace('\\', '/');
                if (name.StartsWith("Characters/Dialogue/", StringComparison.OrdinalIgnoreCase) ||
                    name.StartsWith("Characters/schedules/", StringComparison.OrdinalIgnoreCase))
                    continue;
                textureNames.Add(name);
            }
        }
        var loadedTextures = new Dictionary<string, DecodedTexture>(StringComparer.OrdinalIgnoreCase);
        foreach (string textureName in textureNames.OrderBy(value => value, StringComparer.OrdinalIgnoreCase))
        {
            string source = Path.Combine(contentRoot, textureName.Replace('\\', '/') + ".xnb");
            if (!File.Exists(source))
            {
                // ContentManager is case-insensitive on Windows, but a Linux
                // install may ship a differently-cased file (Craftables.xnb vs
                // the logical TileSheets/craftables path). Resolve the actual
                // file name while keeping textureName for the output/runtime.
                string? directory = Path.GetDirectoryName(source);
                string? fileName = Path.GetFileName(source);
                if (directory != null && fileName != null && Directory.Exists(directory))
                {
                    string? match = Directory.EnumerateFiles(directory)
                        .FirstOrDefault(candidate => string.Equals(
                            Path.GetFileName(candidate), fileName,
                            StringComparison.OrdinalIgnoreCase));
                    if (match != null) source = match;
                }
            }
            if (!File.Exists(source))
            {
                Console.WriteLine($"texture missing: {textureName}");
                continue;
            }
            DecodedTexture texture;
            try
            {
                texture = LoadTexture(source);
            }
            catch (Exception ex) when (ex is InvalidDataException ||
                                       ex is NotSupportedException ||
                                       ex is ArgumentException)
            {
                // A Maps file that is neither an xTile map nor a plain RGBA
                // texture (e.g. the TargetGame/FishingGame data blobs) lands
                // here; report it instead of aborting the whole extraction.
                Console.WriteLine($"texture failed: {textureName} ({ex.Message})");
                continue;
            }
            loadedTextures[textureName] = texture;
            string baseName = textureName.Replace('\\', '_').Replace('/', '_');
            WriteTexture(texture, Path.Combine(output, "textures", baseName));
            Console.WriteLine($"texture {textureName}: {texture.Width}x{texture.Height}");
        }

        WriteFarmBuildingAtlas(loadedTextures, output);
        WriteMonsterAtlas(loadedTextures, output, monsters.Keys);
        WriteNpcAtlas(loadedTextures, output);
        WriteTitleButtonsIntro(loadedTextures, output);
        WriteUiAtlasRepack(loadedTextures, output);
        // Fonts are extracted but not consumed yet (the text pipeline lands in
        // C4). SmallFont is the HUD/dialogue-default face, SpriteFont1 the
        // dialogue face; vanilla overrides both line spacings.
        var smallFont = WriteSpriteFont(contentRoot, output, "SmallFont", "Fonts/SmallFont", 28);
        var dialogueFont = WriteSpriteFont(contentRoot, output, "SpriteFont1", "Fonts/SpriteFont1", 42);
        // Wave 6: tinyFont is the last non-localized face (tiny labels,
        // tooltips). Pass 0 to keep the XNB's own line spacing instead of
        // overriding it like the two UI faces above.
        WriteSpriteFont(contentRoot, output, "tinyFont", "Fonts/tinyFont", 0);
        if (smallFont != null && dialogueFont != null)
            WriteUiFontAtlas(output, dialogueFont, smallFont);

        Console.WriteLine($"crops: {crops.Count}, objects: {objects.Count}, output: {output}");
        return 0;
    }

    /// <summary>
    /// Pack every NPC's full sprite sheet into ONE 256px-wide atlas
    /// (Characters_NPCs_atlas), at most 4096px tall because that is the RSX
    /// texture dimension limit. That is four 64px columns (two 128-wide column
    /// groups); the full 1.6 roster plus Krobus/Dwarf currently lands around
    /// 2944px, leaving headroom. Blocks stay whole per character and are
    /// balanced across the four columns. Each character's atlasX/atlasY origin
    /// and atlasRows for the legacy fallback are written back into
    /// data/characters.json. Keeping everything on one sheet frees texture
    /// slot 11 for the font atlas.
    ///
    /// Missing textures are skipped with a warning and get atlasX/Y = -1;
    /// the runtime emits no quads for absent art via the width-0 guard.
    /// </summary>
    /// <summary>
    /// Normalize a character sheet whose animation cells are shorter than the
    /// 32px the renderer always samples (Krobus and Dwarf are 16x24,
    /// Data/Characters Size). Each source row band of cellHeight pixels is
    /// copied into the BOTTOM of a 32px band, leaving transparent padding
    /// above it: the scene draws the 16x32 cell anchored at the character's
    /// feet, so bottom alignment keeps them on the standing tile while the
    /// extra rows stay invisible. Row/frame indexing is unchanged because
    /// every band is padded independently.
    /// </summary>
    private static DecodedTexture? PadCellHeight(
        DecodedTexture sheet, int cellHeight, string key)
    {
        if (cellHeight < 1 || cellHeight > 32 || sheet.Height % cellHeight != 0)
        {
            Console.WriteLine(
                $"npc atlas: {key} height {sheet.Height} is not a multiple of cell height {cellHeight}; skipping");
            return null;
        }
        int rows = sheet.Height / cellHeight;
        int padding = 32 - cellHeight;
        var padded = new DecodedTexture
        {
            Width = sheet.Width,
            Height = rows * 32,
            Format = sheet.Format,
            Rgba = new byte[sheet.Width * rows * 32 * 4]
        };
        int rowBytes = sheet.Width * cellHeight * 4;
        for (int row = 0; row < rows; row++)
        {
            int srcY = row * cellHeight;
            int dstY = row * 32 + padding;
            Array.Copy(sheet.Rgba, srcY * sheet.Width * 4,
                       padded.Rgba, dstY * sheet.Width * 4, rowBytes);
        }
        Console.WriteLine(
            $"npc atlas: {key} padded {sheet.Width}x{sheet.Height} ({cellHeight}px cells) -> {padded.Width}x{padded.Height}");
        return padded;
    }

    /// <summary>
    /// Normalize a character sheet to the 64px row width the NPC atlas stores.
    /// The runtime draws a 16x32 cell at srcX + baseX with baseX in
    /// {0,16,32,48}, so every packed sheet must expose four 16px columns per
    /// row:
    /// - 16px (Bouncer, Old Mariner): one static frame; repeat it in all four
    ///   direction slots so any facing shows the same art.
    /// - wider than 64px (Bear is 128px): keep the first 64px of every row.
    ///   Only four columns are ever sampled, so the remaining frames would be
    ///   unreachable pixels in the atlas.
    /// Anything else is skipped with a warning instead of packing unreadable
    /// UVs.
    /// </summary>
    private static DecodedTexture? NormalizeSheetWidth(
        DecodedTexture sheet, string key)
    {
        if (sheet.Width == 64)
            return sheet;
        if (sheet.Width == 16)
        {
            var widened = new DecodedTexture
            {
                Width = 64,
                Height = sheet.Height,
                Format = sheet.Format,
                Rgba = new byte[64 * sheet.Height * 4]
            };
            for (int y = 0; y < sheet.Height; y++)
            {
                for (int column = 0; column < 4; column++)
                {
                    Array.Copy(sheet.Rgba, y * 16 * 4,
                               widened.Rgba, (y * 64 + column * 16) * 4, 16 * 4);
                }
            }
            Console.WriteLine(
                $"npc atlas: {key} widened {sheet.Width}x{sheet.Height} -> 64x{sheet.Height} (static frame in all directions)");
            return widened;
        }
        if (sheet.Width > 64)
        {
            var cropped = new DecodedTexture
            {
                Width = 64,
                Height = sheet.Height,
                Format = sheet.Format,
                Rgba = new byte[64 * sheet.Height * 4]
            };
            for (int y = 0; y < sheet.Height; y++)
                Array.Copy(sheet.Rgba, y * sheet.Width * 4,
                           cropped.Rgba, y * 64 * 4, 64 * 4);
            Console.WriteLine(
                $"npc atlas: {key} cropped {sheet.Width}x{sheet.Height} -> 64x{sheet.Height} (first four frames per row)");
            return cropped;
        }
        Console.WriteLine(
            $"npc atlas: {key} is {sheet.Width}px wide, expected 16 or at least 64; skipping");
        return null;
    }

    private static void WriteNpcAtlas(
        Dictionary<string, DecodedTexture> textures, string output)
    {
        // Re-read the emitted JSON so ordering is guaranteed identical to the
        // runtime's view of the roster; parsing back avoids any drift between
        // the two enumerations if the writer above ever changes.
        var jsonPath = Path.Combine(output, "data", "characters.json");
        if (!File.Exists(jsonPath))
        {
            Console.WriteLine("npc atlas skipped: data/characters.json missing");
            return;
        }
        using var doc = JsonDocument.Parse(File.ReadAllText(jsonPath));
        if (doc.RootElement.ValueKind != JsonValueKind.Array ||
            doc.RootElement.GetArrayLength() == 0)
        {
            Console.WriteLine("npc atlas skipped: no Town characters listed");
            return;
        }

        const int SheetWidth = 64;   // 4 directions x 16px cells (CharacterData.Size.X=16).
        const int Columns = 4;       // 256 / 64: two 128-wide groups of two columns.
        const int AtlasWidth = SheetWidth * Columns;
        // RSX only accepts 4096 px per texture dimension; RPCS3 tolerates more,
        // so 8192 looked fine in the emulator while a real PS3 could corrupt or
        // hang when the atlas was bound.
        const int MaxAtlasHeight = 4096;
        var blocks = new List<(string Name, DecodedTexture Sheet)>();
        var packedPaths = new HashSet<string>(StringComparer.Ordinal);
        foreach (var entry in doc.RootElement.EnumerateArray())
        {
            if (!entry.TryGetProperty("spritePath", out var pathProp))
                continue;
            string spritePath = pathProp.GetString() ?? "";
            if (string.IsNullOrEmpty(spritePath))
                continue;
            // loadedTextures keys use forward slashes as added to textureNames
            // during extraction; normalize before lookup.
            string key = spritePath.Replace('\\', '/');
            // Several characters can share one sheet (e.g. aliases); packing the
            // same pixels twice would waste atlas space and make the offset map
            // ambiguous.
            if (!packedPaths.Add(key))
                continue;
            if (!textures.TryGetValue(key, out var sheet))
            {
                Console.WriteLine($"npc atlas: missing texture {key}; skipping character");
                continue;
            }
            // Static single-frame and over-wide sheets are normalized to the
            // 64px row the runtime samples (see NormalizeSheetWidth).
            var normalized = NormalizeSheetWidth(sheet, key);
            if (normalized == null)
                continue;
            sheet = normalized;
            // 16x24 characters (Krobus, Dwarf) are padded per row into the
            // runtime's fixed 16x32 source quad, bottom-aligned so the feet stay
            // on the standing tile. See PadCellHeight.
            int cellHeight = entry.TryGetProperty("cellHeight", out var chProp) &&
                             chProp.ValueKind == JsonValueKind.Number
                ? chProp.GetInt32()
                : 32;
            if (cellHeight != 32)
            {
                var padded = PadCellHeight(sheet, cellHeight, key);
                if (padded == null)
                    continue;
                sheet = padded;
            }
            blocks.Add((key, sheet));
        }

        if (blocks.Count == 0)
        {
            Console.WriteLine("npc atlas skipped: no usable NPC sheets");
            return;
        }

        // Balance whole character sheets across the four columns. The column
        // with the smallest height that still fits takes the next block; if
        // none fits the atlas would exceed the RSX limit and the build fails
        // loudly instead of shipping a texture the hardware cannot bind.
        var columnHeights = new int[Columns];
        var placements = new List<(string Name, DecodedTexture Texture, int X, int Y, int Rows)>();
        foreach (var (name, sheet) in blocks)
        {
            int column = -1;
            for (int i = 0; i < Columns; i++)
            {
                if (columnHeights[i] + sheet.Height > MaxAtlasHeight)
                    continue;
                if (column < 0 || columnHeights[i] < columnHeights[column])
                    column = i;
            }
            if (column < 0)
                throw new InvalidOperationException(
                    $"npc atlas: no column can take {name} ({sheet.Height}px) under {MaxAtlasHeight}px");
            int y = columnHeights[column];
            columnHeights[column] += sheet.Height;
            placements.Add((name, sheet, column * SheetWidth, y, sheet.Height / 32));
        }

        int atlasHeight = columnHeights.Max();
        var atlas = new DecodedTexture
        {
            Width = AtlasWidth,
            Height = atlasHeight,
            Rgba = new byte[AtlasWidth * atlasHeight * 4]
        };
        foreach (var placement in placements)
        {
            Blit(atlas, placement.X, placement.Y, SheetWidth, placement.Texture.Height,
                 placement.Texture, 0, 0);
            Console.WriteLine(
                $"npc atlas block: {placement.Name} rows={placement.Rows} " +
                $"x={placement.X} y={placement.Y}..{placement.Y + placement.Texture.Height}");
        }
        WriteTexture(atlas, Path.Combine(output, "textures", "Characters_NPCs_atlas"));
        RewriteCharacterAtlasOffsets(jsonPath, placements);
        Console.WriteLine(
            $"npc atlas: {AtlasWidth}x{atlasHeight} ({blocks.Count} characters, " +
            $"columns {string.Join("/", columnHeights)})");
    }

    /// <summary>
    /// Crop the ConcernedApe splash out of Minigames/TitleButtons into its own
    /// 394x139 atlas (origin 0,306). ui/intro_view binds only this file: the
    /// splash samples the two monkey cells and the two "Developed by
    /// ConcernedApe" plaque cells, so staging the full 400x655 sheet would cost
    /// four times the texture for pixels the intro never reads. The crop keeps
    /// the plaque row at y=5 (sheet row 311 - crop origin 306) and the second
    /// monkey row at y=69 (sheet row 375).
    /// </summary>
    private static void WriteTitleButtonsIntro(
        Dictionary<string, DecodedTexture> textures, string output)
    {
        const int CropX = 0;
        const int CropY = 306;
        const int CropWidth = 394;
        const int CropHeight = 139;   // rows 306..444: two 69px monkey rows
        if (!textures.TryGetValue("Minigames/TitleButtons", out var sheet))
        {
            Console.WriteLine("title buttons: sheet missing; intro atlas skipped");
            return;
        }
        if (sheet.Width < CropX + CropWidth || sheet.Height < CropY + CropHeight)
        {
            Console.WriteLine(
                $"title buttons: {sheet.Width}x{sheet.Height} too small for the intro crop");
            return;
        }
        var crop = new DecodedTexture
        {
            Width = CropWidth,
            Height = CropHeight,
            Format = sheet.Format,
            Rgba = new byte[CropWidth * CropHeight * 4]
        };
        Blit(crop, 0, 0, CropWidth, CropHeight, sheet, CropX, CropY);
        WriteTexture(crop,
            Path.Combine(output, "textures", "Minigames_TitleButtons_intro"));
        Console.WriteLine(
            $"title buttons intro: {CropWidth}x{CropHeight} (crop {CropX},{CropY})");
    }

    /// <summary>
    /// Patch data/characters.json with the exact atlas origin and row count of
    /// every packed character. atlasRows stays for the legacy single-column
    /// fallback and for fixtures that predate explicit offsets; atlasX/atlasY
    /// are the authoritative origins in the 256-wide sheet (-1 when the sheet
    /// was skipped). System.Text.Json does not mutate parsed elements in
    /// place, so rebuild each object preserving the existing field set.
    /// </summary>
    private static void RewriteCharacterAtlasOffsets(
        string jsonPath,
        List<(string Name, DecodedTexture Texture, int X, int Y, int Rows)> placements)
    {
        var offsetByName = placements.ToDictionary(
            p => p.Name.Replace('\\', '/'),
            p => (X: p.X, Y: p.Y, Rows: p.Rows),
            StringComparer.Ordinal);
        // Mutate the parsed JsonNode tree in place instead of rebuilding a fixed
        // anonymous shape: new character fields (home, cellHeight, ...) then flow
        // through automatically and can never be silently dropped here.
        if (JsonNode.Parse(File.ReadAllText(jsonPath)) is not JsonArray root)
        {
            Console.WriteLine($"npc atlas: {jsonPath} is not a JSON array; offsets not written");
            return;
        }
        foreach (var node in root)
        {
            if (node is not JsonObject entry)
                continue;
            string name = entry["spritePath"]?.GetValue<string>() ?? "";
            bool packed = offsetByName.TryGetValue(name.Replace('\\', '/'), out var offset);
            entry["atlasX"] = packed ? offset.X : -1;
            entry["atlasY"] = packed ? offset.Y : -1;
            entry["atlasRows"] = packed ? offset.Rows : 1;
        }
        File.WriteAllText(jsonPath, root.ToJsonString(Indented));
        Console.WriteLine($"npc atlas: rewrote atlasX/atlasY for {offsetByName.Count} characters in {jsonPath}");
    }

    /// <summary>
    /// Data/Monsters names that reuse another monster sheet. GreenSlime renames
    /// itself to Frost Jelly / Sludge at mine depths while keeping the slime
    /// sprite (GreenSlime.cs:156,174,207,624); ShadowGuy reloads
    /// "Shadow Girl" or "Shadow Guy" (ShadowGuy.cs:55) and only the Girl file
    /// ships; Skeleton Warrior uses the Skeleton sheet (Skeleton.cs:40).
    /// monster_atlas.json is keyed by the Data/Monsters name the runtime
    /// requests (render/mine_view.nim), so each alias gets the source rect too.
    /// </summary>
    private static readonly Dictionary<string, string> MonsterSheetAliases =
        new(StringComparer.OrdinalIgnoreCase)
        {
            ["Frost Jelly"] = "Green Slime",
            ["Sludge"] = "Green Slime",
            ["Shadow Guy"] = "Shadow Girl",
            ["Skeleton Warrior"] = "Skeleton"
        };

    /// <summary>
    /// Pack every real Characters/Monsters sheet into one atlas (the runtime's
    /// slot 7) and write the rect index. The old MVP packed only the sheets it
    /// happened to load, which left the four aliased Data/Monsters names with
    /// no rect at all. Packing the whole directory and then adding aliases
    /// keeps every monster drawable. RSX caps one texture dimension at 4096.
    /// </summary>
    private static void WriteMonsterAtlas(
        Dictionary<string, DecodedTexture> textures, string output,
        IEnumerable<string> monsterNames)
    {
        const int MaxAtlasHeight = 4096;
        var blocks = textures
            .Where(pair => pair.Key.StartsWith("Characters/Monsters/",
                StringComparison.OrdinalIgnoreCase))
            .OrderByDescending(pair => pair.Value.Height)
            .ThenBy(pair => pair.Key, StringComparer.Ordinal)
            .ToList();
        if (blocks.Count == 0)
        {
            Console.WriteLine("monster atlas skipped: no Monsters textures");
            return;
        }

        int atlasWidth = Math.Max(512, blocks.Max(b => b.Value.Width));
        var placements = new List<(string Name, DecodedTexture Texture, int X, int Y)>();
        int x = 0;
        int y = 0;
        int shelfHeight = 0;
        foreach (var block in blocks)
        {
            if (x + block.Value.Width > atlasWidth)
            {
                x = 0;
                y += shelfHeight;
                shelfHeight = 0;
            }
            if (y + block.Value.Height > MaxAtlasHeight)
                throw new InvalidOperationException(
                    $"monster atlas: {block.Key} would exceed {MaxAtlasHeight}px");
            placements.Add((block.Key, block.Value, x, y));
            x += block.Value.Width;
            shelfHeight = Math.Max(shelfHeight, block.Value.Height);
        }

        int atlasHeight = y + shelfHeight;
        var atlas = new DecodedTexture
        {
            Width = atlasWidth,
            Height = atlasHeight,
            Rgba = new byte[atlasWidth * atlasHeight * 4]
        };
        var rectByName = new Dictionary<string, (int X, int Y, int W, int H)>(
            StringComparer.OrdinalIgnoreCase);
        foreach (var placement in placements)
        {
            Blit(atlas, placement.X, placement.Y,
                 placement.Texture.Width, placement.Texture.Height,
                 placement.Texture, 0, 0);
            rectByName[placement.Name] =
                (placement.X, placement.Y, placement.Texture.Width, placement.Texture.Height);
        }

        var sprites = new SortedDictionary<string, object>(StringComparer.Ordinal);
        foreach (var pair in rectByName)
        {
            sprites[pair.Key] = new
            {
                x = pair.Value.X,
                y = pair.Value.Y,
                w = pair.Value.W,
                h = pair.Value.H
            };
        }
        int aliasCount = 0;
        foreach (string monster in monsterNames.OrderBy(n => n, StringComparer.Ordinal))
        {
            string key = "Characters/Monsters/" + monster;
            if (sprites.ContainsKey(key))
                continue;
            string source = MonsterSheetAliases.TryGetValue(monster, out var alias)
                ? alias : monster;
            if (!rectByName.TryGetValue("Characters/Monsters/" + source, out var rect))
            {
                Console.WriteLine($"monster atlas: no sheet for {monster} (looked for {source})");
                continue;
            }
            sprites[key] = new { x = rect.X, y = rect.Y, w = rect.W, h = rect.H };
            aliasCount++;
        }

        WriteTexture(atlas, Path.Combine(output, "textures", "Monsters_atlas"));
        File.WriteAllText(Path.Combine(output, "data", "monster_atlas.json"),
            JsonSerializer.Serialize(new
            {
                texture = "Monsters_atlas",
                width = atlasWidth,
                height = atlasHeight,
                sprites
            }, Indented));
        Console.WriteLine(
            $"monster atlas: {atlasWidth}x{atlasHeight} ({placements.Count} sheets, " +
            $"{aliasCount} aliases) -> textures/Monsters_atlas + data/monster_atlas.json");
    }

    /// <summary>
    /// Pack the four standard-farm building sprites into the single atlas the
    /// PS3 renderer uses for slot 7. The layout matches the runtime's
    /// Buildings_farm_atlas.rgba contract.
    /// </summary>
    private static void WriteFarmBuildingAtlas(
        Dictionary<string, DecodedTexture> textures, string output)
    {
        if (!textures.TryGetValue("Buildings\\houses", out var houses) ||
            !textures.TryGetValue("Buildings\\Greenhouse", out var greenhouse) ||
            !textures.TryGetValue("Buildings\\Shipping Bin", out var shippingBin) ||
            !textures.TryGetValue("Buildings\\Pet Bowl", out var petBowl) ||
            !textures.TryGetValue("Buildings\\Fish Pond", out var fishPond))
        {
            Console.WriteLine("farm building atlas skipped: missing source texture");
            return;
        }

        var atlas = new DecodedTexture
        {
            Width = 224,
            Height = 480,
            Rgba = new byte[224 * 480 * 4]
        };
        Blit(atlas, 0, 0, 160, 144, houses, 0, 0);
        Blit(atlas, 0, 144, 112, 160, greenhouse, 0, 160);
        Blit(atlas, 160, 0, 32, 32, shippingBin, 0, 0);
        Blit(atlas, 192, 0, 32, 32, petBowl, 32, 0);
        // Fish Pond keeps its whole 160x176 sheet: the 80x80 body, the
        // netting strip at (80, style*48) and the shadow/waterfall cells
        // (FishPond.draw, FishPond.cs:986-1062).
        Blit(atlas, 0, 304, 160, 176, fishPond, 0, 0);
        WriteTexture(atlas, Path.Combine(output, "textures", "Buildings_farm_atlas"));
        Console.WriteLine("farm building atlas: 224x480");
    }

    private static void Blit(DecodedTexture destination, int dx, int dy,
        int width, int height, DecodedTexture source, int sx, int sy)
    {
        if (sx < 0 || sy < 0 || sx + width > source.Width ||
            sy + height > source.Height ||
            dx < 0 || dy < 0 || dx + width > destination.Width ||
            dy + height > destination.Height)
            throw new InvalidDataException("atlas blit out of bounds");
        int sourceStride = source.Width * 4;
        int destinationStride = destination.Width * 4;
        for (int row = 0; row < height; row++)
        {
            Buffer.BlockCopy(
                source.Rgba,
                (sy + row) * sourceStride + sx * 4,
                destination.Rgba,
                (dy + row) * destinationStride + dx * 4,
                width * 4);
        }
    }

    private sealed class DecodedTexture
    {
        public int Width;
        public int Height;
        public int Format;
        public byte[] Rgba = Array.Empty<byte>();
    }

    /// <summary>
    /// Decompressed content payload of an XNB file. Handles the LZX compression
    /// the game ships (via MonoGame's own decoder) and rejects LZ4. Shared by
    /// the texture scan and the SpriteFont reader.
    /// </summary>
    private static byte[] LoadXnbPayload(string path)
    {
        byte[] file = File.ReadAllBytes(path);
        if (file.Length < 14 || file[0] != 'X' || file[1] != 'N' || file[2] != 'B')
            throw new InvalidDataException($"not an XNB file: {path}");
        int flags = file[5];
        int totalLength = BitConverter.ToInt32(file, 6);
        if ((flags & 0x80) != 0)
        {
            int decompressedLength = BitConverter.ToInt32(file, 10);
            using var compressed = new MemoryStream(file, 14, totalLength - 14);
            var decoderType = typeof(Texture2D).Assembly.GetType(
                "MonoGame.Framework.Utilities.LzxDecoderStream", throwOnError: true)!;
            using var decoder = (Stream)Activator.CreateInstance(
                decoderType,
                BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance,
                binder: null,
                args: new object[] { compressed, decompressedLength, totalLength - 14 },
                culture: null)!;
            using var output = new MemoryStream(decompressedLength);
            decoder.CopyTo(output);
            return output.ToArray();
        }
        if ((flags & 0x40) != 0)
        {
            throw new NotSupportedException($"LZ4-compressed XNB is not supported: {path}");
        }
        var payload = new byte[totalLength - 10];
        Array.Copy(file, 10, payload, 0, payload.Length);
        return payload;
    }

    private static DecodedTexture LoadTexture(string path)
    {
        byte[] payload = LoadXnbPayload(path);

        // The texture reader header is preceded by the shared-resource count and
        // primary-object marker. Their encoding differs between XNA and MonoGame
        // builds of the content pipeline, so locate the first texture header that
        // consumes the entire decompressed payload exactly.
        for (int offset = 100; offset + 20 <= payload.Length; offset++)
        {
            int format = BitConverter.ToInt32(payload, offset);
            int width = BitConverter.ToInt32(payload, offset + 4);
            int height = BitConverter.ToInt32(payload, offset + 8);
            int levels = BitConverter.ToInt32(payload, offset + 12);
            if (format < 0 || format > 32 || width <= 0 || width > 8192 ||
                height <= 0 || height > 8192 || levels <= 0 || levels > 16)
                continue;
            int cursor = offset + 16;
            var levelSizes = new List<int>();
            bool valid = true;
            for (int level = 0; level < levels; level++)
            {
                if (cursor + 4 > payload.Length)
                {
                    valid = false;
                    break;
                }
                int size = BitConverter.ToInt32(payload, cursor);
                cursor += 4;
                if (size < 0 || cursor + size > payload.Length)
                {
                    valid = false;
                    break;
                }
                levelSizes.Add(size);
                cursor += size;
            }
            if (!valid || cursor != payload.Length)
                continue;
            if (format != 0)
                throw new NotSupportedException(
                    $"texture {Path.GetFileName(path)} uses surface format {format}");
            int expected = width * height * 4;
            if (levelSizes[0] != expected)
                throw new InvalidDataException(
                    $"texture {Path.GetFileName(path)} level size {levelSizes[0]} != {expected}");
            var rgba = new byte[expected];
            Array.Copy(payload, offset + 20, rgba, 0, expected);
            return new DecodedTexture
            {
                Width = width,
                Height = height,
                Format = format,
                Rgba = rgba
            };
        }
        throw new InvalidDataException($"no texture header found in {path}");
    }

    private static int Read7Bit(BinaryReader reader)
    {
        int result = 0;
        int shift = 0;
        while (true)
        {
            byte value = reader.ReadByte();
            result |= (value & 0x7f) << shift;
            if ((value & 0x80) == 0)
                return result;
            shift += 7;
        }
    }

    private static (byte r, byte g, byte b) Decode565(ushort value)
    {
        int r = (value >> 11) & 0x1f;
        int g = (value >> 5) & 0x3f;
        int b = value & 0x1f;
        return ((byte)((r << 3) | (r >> 2)), (byte)((g << 2) | (g >> 4)),
                (byte)((b << 3) | (b >> 2)));
    }

    /// <summary>
    /// Decode one DXT3/BC2 surface (the format the game's font XNBs use).
    /// Each 4x4 block is 8 bytes of 4-bit alpha followed by a 4-colour RGB565
    /// palette and 16 two-bit indices.
    /// </summary>
    private static DecodedTexture DecodeDxt3(byte[] data, int width, int height)
    {
        var rgba = new byte[width * height * 4];
        int blocksX = (width + 3) / 4;
        int blocksY = (height + 3) / 4;
        int offset = 0;
        for (int by = 0; by < blocksY; by++)
        {
            for (int bx = 0; bx < blocksX; bx++)
            {
                if (offset + 16 > data.Length)
                    throw new InvalidDataException("truncated DXT3 data");
                ulong alphaBits = BitConverter.ToUInt64(data, offset);
                ushort c0 = BitConverter.ToUInt16(data, offset + 8);
                ushort c1 = BitConverter.ToUInt16(data, offset + 10);
                uint indices = BitConverter.ToUInt32(data, offset + 12);
                offset += 16;
                var p0 = Decode565(c0);
                var p1 = Decode565(c1);
                var palette = new (byte r, byte g, byte b)[4];
                palette[0] = p0;
                palette[1] = p1;
                palette[2] = ((byte)((2 * p0.r + p1.r) / 3),
                              (byte)((2 * p0.g + p1.g) / 3),
                              (byte)((2 * p0.b + p1.b) / 3));
                palette[3] = ((byte)((p0.r + 2 * p1.r) / 3),
                              (byte)((p0.g + 2 * p1.g) / 3),
                              (byte)((p0.b + 2 * p1.b) / 3));
                for (int y = 0; y < 4; y++)
                {
                    for (int x = 0; x < 4; x++)
                    {
                        int px = bx * 4 + x;
                        int py = by * 4 + y;
                        if (px >= width || py >= height)
                            continue;
                        int cell = y * 4 + x;
                        int index = (int)((indices >> (2 * cell)) & 0x3);
                        int alpha = (int)((alphaBits >> (4 * cell)) & 0xf) * 17;
                        var color = palette[index];
                        int o = (py * width + px) * 4;
                        rgba[o] = color.r;
                        rgba[o + 1] = color.g;
                        rgba[o + 2] = color.b;
                        rgba[o + 3] = (byte)alpha;
                    }
                }
            }
        }
        return new DecodedTexture
        {
            Width = width,
            Height = height,
            Format = 5,
            Rgba = rgba
        };
    }

    private static DecodedTexture ReadTextureObject(BinaryReader reader)
    {
        // The object starts with its type-reader index (7-bit).
        _ = Read7Bit(reader);
        int format = reader.ReadInt32();
        int width = reader.ReadInt32();
        int height = reader.ReadInt32();
        int levels = reader.ReadInt32();
        var levelData = new List<byte[]>(levels);
        for (int level = 0; level < levels; level++)
        {
            int size = reader.ReadInt32();
            levelData.Add(reader.ReadBytes(size));
        }
        switch (format)
        {
        case 0: // SurfaceFormat.Color
            if (levelData[0].Length != width * height * 4)
                throw new InvalidDataException(
                    $"color texture {width}x{height} has {levelData[0].Length} bytes");
            return new DecodedTexture
            {
                Width = width,
                Height = height,
                Format = format,
                Rgba = levelData[0]
            };
        case 5: // SurfaceFormat.Dxt3
            return DecodeDxt3(levelData[0], width, height);
        default:
            throw new NotSupportedException($"font texture surface format {format}");
        }
    }

    private sealed class SpriteFontData
    {
        public string Name = "";
        public DecodedTexture Texture = new();
        public int LineSpacing;
        public float Spacing;
        public char? DefaultCharacter;
        public List<(int Id, int X, int Y, int W, int H, int XOffset, int YOffset,
                     int XAdvance, int LeftBearing, int RightBearing)> Glyphs = new();
    }

    /// <summary>
    /// Read a SpriteFont XNB without a GraphicsDevice (ContentManager needs an
    /// IGraphicsDeviceService, which a headless host does not have). Layout:
    /// reader table (7-bit length + name + int32 version), shared-resource
    /// count, primary type index, then the SpriteFont itself: texture object,
    /// glyph bounds list, cropping list, character list, line spacing, spacing,
    /// kerning list and an optional default character.
    /// </summary>
    private static SpriteFontData LoadSpriteFont(string path)
    {
        using var stream = new MemoryStream(LoadXnbPayload(path));
        using var reader = new BinaryReader(stream);
        int readers = Read7Bit(reader);
        for (int i = 0; i < readers; i++)
        {
            int length = Read7Bit(reader);
            reader.ReadBytes(length);      // reader type name
            reader.ReadInt32();            // reader version (always 0 here)
        }
        _ = Read7Bit(reader);              // shared resource count
        _ = Read7Bit(reader);              // primary type index
        var font = new SpriteFontData();
        font.Texture = ReadTextureObject(reader);

        _ = Read7Bit(reader);              // glyph bounds list type index
        int glyphCount = reader.ReadInt32();
        var bounds = new (int X, int Y, int W, int H)[glyphCount];
        for (int i = 0; i < glyphCount; i++)
            bounds[i] = (reader.ReadInt32(), reader.ReadInt32(),
                         reader.ReadInt32(), reader.ReadInt32());

        _ = Read7Bit(reader);              // cropping list type index
        int cropCount = reader.ReadInt32();
        var cropping = new (int X, int Y, int W, int H)[cropCount];
        for (int i = 0; i < cropCount; i++)
            cropping[i] = (reader.ReadInt32(), reader.ReadInt32(),
                           reader.ReadInt32(), reader.ReadInt32());

        _ = Read7Bit(reader);              // character list type index
        int charCount = reader.ReadInt32();
        var characters = new char[charCount];
        for (int i = 0; i < charCount; i++)
            characters[i] = reader.ReadChar();   // UTF-8 via BinaryReader

        font.LineSpacing = reader.ReadInt32();
        font.Spacing = reader.ReadSingle();

        _ = Read7Bit(reader);              // kerning list type index
        int kerningCount = reader.ReadInt32();
        var kerning = new (float X, float Y, float Z)[kerningCount];
        for (int i = 0; i < kerningCount; i++)
            kerning[i] = (reader.ReadSingle(), reader.ReadSingle(),
                          reader.ReadSingle());

        if (reader.ReadBoolean())
            font.DefaultCharacter = reader.ReadChar();

        if (glyphCount != charCount || cropCount != charCount ||
            kerningCount != charCount)
            throw new InvalidDataException(
                $"font {path}: mismatched glyph/crop/char/kerning counts " +
                $"{glyphCount}/{cropCount}/{charCount}/{kerningCount}");
        for (int i = 0; i < charCount; i++)
        {
            // MonoGame's Glyph maps the serialized Vector3 to
            // (LeftSideBearing, Width, RightSideBearing), so the pen advance is
            // left + width + right + spacing (the WidthIncludingBearings field
            // the font itself exposes). Using only kerning.Z would advance by
            // the right bearing alone (1px for 'A').
            font.Glyphs.Add((
                Id: (int)characters[i],
                X: bounds[i].X, Y: bounds[i].Y, W: bounds[i].W, H: bounds[i].H,
                XOffset: cropping[i].X, YOffset: cropping[i].Y,
                XAdvance: (int)Math.Round(
                    kerning[i].X + kerning[i].Y + kerning[i].Z + font.Spacing),
                LeftBearing: (int)kerning[i].X,
                RightBearing: (int)kerning[i].Z));
        }
        return font;
    }

    /// <summary>
    /// Emit one font: the SDVTEX1 atlas (Fonts_&lt;Name&gt;.rgba) and
    /// fonts/&lt;Name&gt;.json with the effective line spacing and every glyph.
    /// Nothing consumes these yet; the text pipeline is a later slice.
    /// </summary>
    private static SpriteFontData? WriteSpriteFont(string contentRoot, string output,
                                                   string name, string asset, int lineSpacing)
    {
        string path = Path.Combine(contentRoot, asset.Replace('/', Path.DirectorySeparatorChar) + ".xnb");
        if (!File.Exists(path))
        {
            Console.WriteLine($"font missing: {asset}");
            return null;
        }
        var font = LoadSpriteFont(path);
        font.Name = name;
        // A non-positive override keeps the XNB's own line spacing (tinyFont),
        // while the UI faces keep passing vanilla's effective values.
        int effectiveLineSpacing = lineSpacing > 0 ? lineSpacing : font.LineSpacing;
        WriteTexture(font.Texture, Path.Combine(output, "textures", "Fonts_" + name));
        string directory = Path.Combine(output, "fonts");
        Directory.CreateDirectory(directory);
        var json = new
        {
            name,
            texture = "Fonts_" + name,
            width = font.Texture.Width,
            height = font.Texture.Height,
            lineSpacing = effectiveLineSpacing,
            spacing = font.Spacing,
            defaultCharacter = font.DefaultCharacter?.ToString(),
            glyphs = font.Glyphs.Select(g => new
            {
                id = g.Id,
                x = g.X,
                y = g.Y,
                w = g.W,
                h = g.H,
                xOffset = g.XOffset,
                yOffset = g.YOffset,
                xAdvance = g.XAdvance,
                leftBearing = g.LeftBearing,
                rightBearing = g.RightBearing
            })
        };
        File.WriteAllText(Path.Combine(directory, name + ".json"),
            JsonSerializer.Serialize(json, Indented));
        Console.WriteLine(
            $"font {asset}: {font.Texture.Width}x{font.Texture.Height}, " +
            $"{font.Glyphs.Count} glyphs, lineSpacing {effectiveLineSpacing} " +
            $"(xnb {font.LineSpacing})");
        font.LineSpacing = effectiveLineSpacing;   // effective value the UI uses
        return font;
    }

    /// <summary>Baseline metrics derived from the glyph extents. `ascent` is the
    /// distance from the line top to the baseline (lineSpacing minus the
    /// descender ink), so a renderer can place glyphs with yOffset from the line
    /// top and know where the baseline sits.</summary>
    private static (int Ascent, int Descent) FontMetrics(SpriteFontData font)
    {
        // 1x1 placeholder cells (space and the other blank characters) sit at
        // the bottom of the texture with a large cropping offset; they carry no
        // ink and would otherwise push the ascent negative.
        int maxInk = 0;
        foreach (var glyph in font.Glyphs)
        {
            if (glyph.W <= 1 && glyph.H <= 1)
                continue;
            maxInk = Math.Max(maxInk, glyph.YOffset + glyph.H);
        }
        int descent = Math.Max(0, maxInk - font.LineSpacing);
        return (font.LineSpacing - descent, descent);
    }

    /// <summary>
    /// One 512x532 UI font atlas for texture slot 11, so HUD and dialogue text
    /// never rebind between frames: SpriteFont1 (512x272) on top and SmallFont
    /// (256x260) under it at y = 272. UiFont.json carries a flat glyph array
    /// with SmallFont shifted by that offset plus per-font metadata
    /// (effective line spacing and ascent). The separate per-font atlases stay
    /// for the C4 runtime until the combined sheet is adopted.
    /// </summary>
    private static void WriteUiFontAtlas(string output,
                                         SpriteFontData top, SpriteFontData bottom)
    {
        int bottomY = top.Texture.Height;
        int width = Math.Max(top.Texture.Width, bottom.Texture.Width);
        int height = top.Texture.Height + bottom.Texture.Height;
        var atlas = new DecodedTexture
        {
            Width = width,
            Height = height,
            Rgba = new byte[width * height * 4]
        };
        Blit(atlas, 0, 0, top.Texture.Width, top.Texture.Height, top.Texture, 0, 0);
        Blit(atlas, 0, bottomY, bottom.Texture.Width, bottom.Texture.Height,
             bottom.Texture, 0, 0);
        WriteTexture(atlas, Path.Combine(output, "textures", "Fonts_UiFont"));

        var fonts = new List<object>();
        var glyphs = new List<object>();
        foreach (var (font, offsetY) in new[] { (top, 0), (bottom, bottomY) })
        {
            var (ascent, descent) = FontMetrics(font);
            fonts.Add(new
            {
                name = font.Name,
                atlasX = 0,
                atlasY = offsetY,
                atlasW = font.Texture.Width,
                atlasH = font.Texture.Height,
                effectiveLineSpacing = font.LineSpacing,
                ascent,
                descent,
                spacing = font.Spacing,
                defaultCharacter = font.DefaultCharacter?.ToString()
            });
            foreach (var g in font.Glyphs)
            {
                glyphs.Add(new
                {
                    font = font.Name,
                    id = g.Id,
                    x = g.X,
                    y = g.Y + offsetY,
                    w = g.W,
                    h = g.H,
                    xOffset = g.XOffset,
                    yOffset = g.YOffset,
                    xAdvance = g.XAdvance,
                    leftBearing = g.LeftBearing,
                    rightBearing = g.RightBearing
                });
            }
        }
        var json = new
        {
            texture = "Fonts_UiFont",
            width,
            height,
            fonts,
            glyphs
        };
        File.WriteAllText(Path.Combine(output, "fonts", "UiFont.json"),
            JsonSerializer.Serialize(json, Indented));
        Console.WriteLine(
            $"ui font atlas: {width}x{height} ({top.Name} 0..{bottomY}, " +
            $"{bottom.Name} {bottomY}..{height}, {glyphs.Count} glyphs)");
    }

    /// <summary>
    /// Append the 1.6 UI sprites the port needs to the bottom of the Cursors
    /// atlas, so no extra texture slot is spent. Cursors grows by one 64px
    /// strip (704x2256 -> 704x2320): every existing source rect stays valid
    /// because nothing old reaches the new rows, and consumers derive UVs from
    /// the loaded texture size. data/ui_atlas.json lists the packed rects with
    /// their origin, so later UI work reads one file instead of the decompiled
    /// draws.
    /// </summary>
    private static void WriteUiAtlasRepack(
        Dictionary<string, DecodedTexture> textures, string output)
    {
        if (!textures.TryGetValue("LooseSprites/Cursors", out var cursors) ||
            !textures.TryGetValue("LooseSprites/Cursors_1_6", out var cursors16) ||
            !textures.TryGetValue("Maps/MenuTiles", out var menuTiles))
        {
            Console.WriteLine("ui atlas repack skipped: missing source sheet");
            return;
        }
        const int StripHeight = 64;
        int stripY = cursors.Height;
        var packed = new DecodedTexture
        {
            Width = cursors.Width,
            Height = cursors.Height + StripHeight,
            Format = cursors.Format,
            Rgba = new byte[cursors.Width * (cursors.Height + StripHeight) * 4]
        };
        Blit(packed, 0, 0, cursors.Width, cursors.Height, cursors, 0, 0);

        // 16x16 tab icons drawn at 4x (GameMenu.cs:530 powers, :533 animals).
        Blit(packed, 0, stripY, 16, 16, cursors16, 216, 494);
        Blit(packed, 16, stripY, 16, 16, cursors16, 257, 246);

        // MenuTiles cells are 64x64 standard-tile cells
        // (Game1.getSourceRectForStandardTileSheet: x = tile*64 % W,
        // y = tile*64 / W * 64). Tile 10 is the normal inventory/hotbar cell,
        // 56 the selected one (Toolbar.cs:201, InventoryPage.cs:775).
        int CellX(int tile) => tile * 64 % menuTiles.Width;
        int CellY(int tile) => tile * 64 / menuTiles.Width * 64;
        Blit(packed, 32, stripY, 64, 64, menuTiles, CellX(10), CellY(10));
        Blit(packed, 96, stripY, 64, 64, menuTiles, CellX(56), CellY(56));

        WriteTexture(packed, Path.Combine(output, "textures", "LooseSprites_Cursors"));
        textures["LooseSprites/Cursors"] = packed;

        // Every tab icon the vanilla GameMenu draws: eight already live in
        // Cursors at (num*16, 368) (GameMenu.cs:536), the two 1.6 ones are the
        // repacked cells above.
        var tabIcons = new Dictionary<string, object>
        {
            ["inventory"] = new { x = 0, y = 368, w = 16, h = 16 },
            ["skills"] = new { x = 16, y = 368, w = 16, h = 16 },
            ["social"] = new { x = 32, y = 368, w = 16, h = 16 },
            ["map"] = new { x = 48, y = 368, w = 16, h = 16 },
            ["crafting"] = new { x = 64, y = 368, w = 16, h = 16 },
            ["collections"] = new { x = 80, y = 368, w = 16, h = 16 },
            ["options"] = new { x = 96, y = 368, w = 16, h = 16 },
            ["exit"] = new { x = 112, y = 368, w = 16, h = 16 },
            ["catalogue"] = new { x = 112, y = 368, w = 16, h = 16 },
            ["coop"] = new { x = 16, y = 368, w = 16, h = 16 },
            ["powers"] = new { x = 0, y = stripY, w = 16, h = 16 },
            ["animals"] = new { x = 16, y = stripY, w = 16, h = 16 }
        };
        var rects = new Dictionary<string, object>
        {
            ["inventory_cell"] = new { x = 32, y = stripY, w = 64, h = 64,
                source = "Maps/MenuTiles", srcX = CellX(10), srcY = CellY(10) },
            ["hotbar_cell"] = new { x = 32, y = stripY, w = 64, h = 64,
                source = "Maps/MenuTiles", srcX = CellX(10), srcY = CellY(10) },
            ["hotbar_cell_selected"] = new { x = 96, y = stripY, w = 64, h = 64,
                source = "Maps/MenuTiles", srcX = CellX(56), srcY = CellY(56) }
        };
        var json = new
        {
            texture = "LooseSprites_Cursors",
            width = packed.Width,
            height = packed.Height,
            stripY,
            sources = new
            {
                cursors_1_6 = "LooseSprites/Cursors_1_6",
                menu_tiles = "Maps/MenuTiles"
            },
            tabIcons,
            rects
        };
        File.WriteAllText(Path.Combine(output, "data", "ui_atlas.json"),
            JsonSerializer.Serialize(json, Indented));
        Console.WriteLine(
            $"ui atlas repack: Cursors {packed.Width}x{packed.Height}, strip at y={stripY} " +
            $"({rects.Count} rects, {tabIcons.Count} tab icons); " +
            $"MenuTiles {menuTiles.Width}x{menuTiles.Height}, " +
            $"Cursors_1_6 {cursors16.Width}x{cursors16.Height}");
    }

    private static void WriteTexture(DecodedTexture texture, string basePath)
    {
        File.WriteAllBytes(basePath + ".png", EncodePng(texture.Rgba, texture.Width, texture.Height));
        using var raw = File.Create(basePath + ".rgba");
        raw.Write(Encoding.ASCII.GetBytes("SDVTEX1"));
        Span<byte> header = stackalloc byte[8];
        BitConverter.TryWriteBytes(header[..4], texture.Width);
        BitConverter.TryWriteBytes(header[4..], texture.Height);
        raw.Write(header);
        raw.Write(texture.Rgba);
    }

    private static byte[] EncodePng(byte[] rgba, int width, int height)
    {
        using var png = new MemoryStream();
        png.Write(new byte[] { 137, 80, 78, 71, 13, 10, 26, 10 });

        var ihdr = new byte[13];
        WriteBigEndian(ihdr, 0, (uint)width);
        WriteBigEndian(ihdr, 4, (uint)height);
        ihdr[8] = 8;   // bit depth
        ihdr[9] = 6;   // RGBA
        ihdr[10] = 0;  // compression
        ihdr[11] = 0;  // filter
        ihdr[12] = 0;  // interlace
        WritePngChunk(png, "IHDR", ihdr);

        int stride = width * 4;
        var scanlines = new byte[(stride + 1) * height];
        for (int y = 0; y < height; y++)
        {
            scanlines[y * (stride + 1)] = 0;
            Buffer.BlockCopy(rgba, y * stride, scanlines, y * (stride + 1) + 1, stride);
        }
        using var compressed = new MemoryStream();
        using (var zlib = new ZLibStream(compressed, CompressionLevel.Optimal, leaveOpen: true))
            zlib.Write(scanlines);
        WritePngChunk(png, "IDAT", compressed.ToArray());
        WritePngChunk(png, "IEND", Array.Empty<byte>());
        return png.ToArray();
    }

    private static void WriteBigEndian(byte[] buffer, int offset, uint value)
    {
        buffer[offset] = (byte)(value >> 24);
        buffer[offset + 1] = (byte)(value >> 16);
        buffer[offset + 2] = (byte)(value >> 8);
        buffer[offset + 3] = (byte)value;
    }

    private static void WritePngChunk(Stream stream, string type, ReadOnlySpan<byte> data)
    {
        Span<byte> length = stackalloc byte[4];
        WriteBigEndian(length, 0, (uint)data.Length);
        stream.Write(length);
        uint crc = 0xFFFFFFFF;
        foreach (char c in type)
        {
            byte value = (byte)c;
            stream.WriteByte(value);
            crc = Crc32Update(crc, value);
        }
        stream.Write(data);
        foreach (byte value in data)
            crc = Crc32Update(crc, value);
        Span<byte> checksum = stackalloc byte[4];
        WriteBigEndian(checksum, 0, ~crc);
        stream.Write(checksum);
    }

    private static void WriteBigEndian(Span<byte> buffer, int offset, uint value)
    {
        buffer[offset] = (byte)(value >> 24);
        buffer[offset + 1] = (byte)(value >> 16);
        buffer[offset + 2] = (byte)(value >> 8);
        buffer[offset + 3] = (byte)value;
    }

    private static uint Crc32Update(uint crc, byte value)
    {
        crc ^= value;
        for (int bit = 0; bit < 8; bit++)
            crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320u : crc >> 1;
        return crc;
    }

    /// <summary>
    /// True for the non-speech rows every Data/Festivals/&lt;id&gt; file carries:
    /// conditions (the location/time window Event.tryToLoadFestivalData parses),
    /// name (display label), set-up*/secretSanta* (event command payloads that
    /// belong to the future event engine, not dialogue), and any key whose first
    /// character is not an ASCII letter (the ??? / numeric oddities seen in the
    /// spring13 census). Everything else is treated as a per-NPC speech row and
    /// emitted verbatim so sim/festival can apply vanilla's year-suffix walk.
    /// </summary>
    private static bool IsFestivalStructuralKey(string key)
    {
        if (key.Length == 0)
            return true;
        char c0 = key[0];
        if (!((c0 >= 'A' && c0 <= 'Z') || (c0 >= 'a' && c0 <= 'z')))
            return true;
        switch (key)
        {
            case "conditions":
            case "name":
                return true;
        }
        return key.StartsWith("set-up", StringComparison.Ordinal) ||
               key.StartsWith("secretSanta", StringComparison.Ordinal);
    }

    /// <summary>
    /// Load a flat Dictionary&lt;string,string&gt; data asset and write it as
    /// indented JSON. Missing assets are reported instead of aborting the dump,
    /// so one renamed vanilla file never costs the whole extraction run.
    /// </summary>
    private static void WriteStringTable(ContentManager content, string output,
                                         string asset, string fileName)
    {
        try
        {
            var table = content.Load<Dictionary<string, string>>(asset);
            File.WriteAllText(Path.Combine(output, "data", fileName),
                JsonSerializer.Serialize(table, Indented));
            Console.WriteLine($"{asset}: {table.Count} -> data/{fileName}");
        }
        catch (ContentLoadException ex)
        {
            Console.WriteLine($"{asset} missing; skipped {fileName} ({ex.Message})");
        }
    }

    /// <summary>
    /// Load one typed data asset and write it as indented JSON. The type comes
    /// from the matching DataLoader.cs accessor, so the dump never guesses the
    /// vanilla shape. Missing assets are reported instead of aborting.
    /// </summary>
    private static void WriteData<T>(ContentManager content, string output,
                                     string asset, string fileName)
    {
        try
        {
            var data = content.Load<T>(asset);
            File.WriteAllText(Path.Combine(output, "data", fileName),
                JsonSerializer.Serialize(data, Indented));
            Console.WriteLine($"{asset} -> data/{fileName}");
        }
        catch (ContentLoadException ex)
        {
            Console.WriteLine($"{asset} missing; skipped {fileName} ({ex.Message})");
        }
    }

    /// <summary>
    /// Localized content files are named &lt;name&gt;.&lt;culture&gt;.xnb with a
    /// two-letter language and region ("Abigail.de-DE", "town.ja-JP"). Only
    /// that suffix marks a translation; a dot inside a real asset name
    /// ("ShadowRemoveMG3.8.0") must not be mistaken for one.
    /// </summary>
    private static bool IsLocalizedAssetName(string nameWithoutExtension)
    {
        int dot = nameWithoutExtension.LastIndexOf('.');
        if (dot < 0 || nameWithoutExtension.Length - dot != 6)
            return false;
        string culture = nameWithoutExtension.Substring(dot + 1);
        return char.IsLower(culture[0]) && char.IsLower(culture[1]) &&
               culture[2] == '-' && char.IsUpper(culture[3]) && char.IsUpper(culture[4]);
    }

    private static Dictionary<string, string> DumpProperties(IPropertyCollection properties)
    {
        var result = new Dictionary<string, string>();
        foreach (var pair in properties)
            result[pair.Key] = pair.Value?.ToString() ?? "";
        return result;
    }

    /// <summary>
    /// Convert one xTile map and collect every tile sheet it references.
    /// Map names may contain a directory ("Mines/12"), so the JSON keeps the
    /// same hierarchy under maps/ instead of flattening the name.
    /// </summary>
    private static void WriteMap(ContentManager content, string output,
                                 string name, HashSet<string> textureNames)
    {
        var map = content.Load<Map>("Maps/" + name);
        string path = Path.Combine(output, "maps",
            name.Replace('/', Path.DirectorySeparatorChar) + ".json");
        string directory = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(directory))
            Directory.CreateDirectory(directory);
        File.WriteAllText(path, JsonSerializer.Serialize(DumpMap(map), Indented));
        Console.WriteLine($"{name}: {map.DisplayWidth}x{map.DisplayHeight}, {map.Layers.Count} layers -> {path}");
        foreach (var sheet in map.TileSheets)
            AddSeasonalTextureNames(textureNames, sheet.ImageSource);
    }

    private static void AddSeasonalTextureNames(HashSet<string> names,
                                                 string imageSource)
    {
        names.Add(imageSource);
        string normalized = imageSource.Replace('\\', '/');
        string file = Path.GetFileName(normalized);
        string folder = Path.GetDirectoryName(normalized) ?? "";
        foreach (string prefix in new[] { "spring_", "summer_", "fall_", "winter_" })
        {
            if (!file.StartsWith(prefix, StringComparison.OrdinalIgnoreCase))
                continue;
            string suffix = file.Substring(prefix.Length - 1);
            foreach (string season in new[] { "spring", "summer", "fall", "winter" })
                names.Add(Path.Combine(folder, season + suffix).Replace('\\', '/'));
            break;
        }
    }

    private static object DumpMap(Map map)
    {
        var tileSheets = new List<object>();
        for (int sheetIndex = 0; sheetIndex < map.TileSheets.Count; sheetIndex++)
        {
            var sheet = map.TileSheets[sheetIndex];
            var indexProperties = new Dictionary<string, Dictionary<string, string>>();
            for (int tileIndex = 0; tileIndex < sheet.TileCount; tileIndex++)
            {
                var properties = DumpProperties(sheet.TileIndexProperties[tileIndex]);
                if (properties.Count > 0)
                    indexProperties[tileIndex.ToString()] = properties;
            }
            tileSheets.Add(new
            {
                index = sheetIndex,
                id = sheet.Id,
                image = sheet.ImageSource,
                sheetWidth = sheet.SheetWidth,
                sheetHeight = sheet.SheetHeight,
                tileWidth = sheet.TileWidth,
                tileHeight = sheet.TileHeight,
                tileCount = sheet.TileCount,
                tileProperties = indexProperties
            });
        }

        var layers = new List<object>();
        foreach (var layer in map.Layers)
        {
            var tiles = new int[layer.LayerWidth * layer.LayerHeight];
            var tileProperties = new Dictionary<int, Dictionary<string, string>>();
            for (int y = 0; y < layer.LayerHeight; y++)
            for (int x = 0; x < layer.LayerWidth; x++)
            {
                int tileOffset = y * layer.LayerWidth + x;
                var tile = layer.Tiles[x, y];
                if (tile?.TileSheet is null)
                {
                    tiles[tileOffset] = 0;
                    continue;
                }
                int sheetIndex = map.TileSheets.IndexOf(tile.TileSheet);
                if (sheetIndex < 0)
                    throw new InvalidDataException($"layer {layer.Id} references an unknown tile sheet");
                tiles[tileOffset] = 1 + sheetIndex * 65536 + tile.TileIndex;
                // xTile allows per-tile property overrides in addition to the
                // shared tile-index properties. Stardew uses these for water
                // collision, doors, and map-specific actions.
                var overrides = DumpProperties(tile.Properties);
                if (overrides.Count > 0)
                    tileProperties[tileOffset] = overrides;
            }
            layers.Add(new
            {
                id = layer.Id,
                width = layer.LayerWidth,
                height = layer.LayerHeight,
                properties = DumpProperties(layer.Properties),
                tiles,
                tileProperties
            });
        }

        return new
        {
            format = "sdv-map-1",
            width = map.DisplayWidth / 64,
            height = map.DisplayHeight / 64,
            tileWidth = 64,
            tileHeight = 64,
            properties = DumpProperties(map.Properties),
            tileSheets,
            layers
        };
    }
}
