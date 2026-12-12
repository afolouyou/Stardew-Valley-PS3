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
using StardewValley.GameData.Characters;
using StardewValley.GameData.BigCraftables;
using StardewValley.GameData.Crops;
using StardewValley.GameData.Objects;
using StardewValley.GameData.Buildings;
using StardewValley.GameData.Shops;
using StardewValley.GameData.LocationContexts;
using StardewValley.GameData.Machines;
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
                default:
                    Console.Error.WriteLine("usage: assetdump [--game-dir DIR] [--out DIR]");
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

        var buildings = content.Load<Dictionary<string, BuildingData>>("Data/Buildings");
        File.WriteAllText(Path.Combine(output, "data", "buildings.json"),
            JsonSerializer.Serialize(buildings, Indented));

        // Data/Shops drives the buy/sell menus. Serializing the typed graph keeps
        // every vanilla field (conditions, price modifiers, stock limits) so the
        // runtime can replicate ShopBuilder.GetShopStock without guessing.
        var shops = content.Load<Dictionary<string, ShopData>>("Data/Shops");
        File.WriteAllText(Path.Combine(output, "data", "shops.json"),
            JsonSerializer.Serialize(shops, Indented));
        foreach (var building in buildings.Values)
        {
            if (!string.IsNullOrEmpty(building.Texture))
                textureNames.Add(building.Texture);
            if (building.Skins != null)
                foreach (var skin in building.Skins)
                    if (skin != null && !string.IsNullOrEmpty(skin.Texture))
                        textureNames.Add(skin.Texture);
        }

        // Wave 2: Data/Characters drives NPC spawn/filtering and the sprite
        // atlas. Filter to HomeRegion == "Town" so only characters whose art is
        // staged get extracted; schedules live in a separate Dictionary<string,
        // string> per character (Utility.cs:5796 loads Characters/schedules/<Name>).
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
            if (data == null || !string.Equals(data.HomeRegion, "Town", StringComparison.OrdinalIgnoreCase))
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
            // Every Town character occupies Size.Y rows of cells stacked
            // vertically in the sheet; we record the row count so the facade
            // can compute cumulative pixel offsets without knowing real sheet
            // heights ahead of time. Size.X must be 16 for the 4-direction
            // idle layout scene.nim emits (baseX in {0,16,32,48}); anything
            // else is skipped with a warning rather than producing garbage UVs.
            // Size is a non-nullable Point struct defaulting to (16, 32) in
            // CharacterData.cs:203, so the ?. operator does not apply; read it
            // directly and let the guard below catch genuine overrides.
            int cellWidth = data.Size.X;
            int cellHeight = data.Size.Y;
            if (cellWidth != 16 || cellHeight != 32)
            {
                Console.WriteLine($"skipping {pair.Key}: non-standard cell size {cellWidth}x{cellHeight}");
                continue;
            }
            // Birthday season enum -> lowercase string expected by npc.nim.
            string birthdaySeason = data.BirthSeason.HasValue
                ? data.BirthSeason.Value.ToString().ToLowerInvariant()
                : "spring";
            int atlasRows = 1; // refined below once the sheet is loaded
            townCharacters.Add(new
            {
                name = pair.Key,
                displayName = data.DisplayName ?? pair.Key,
                birthdaySeason,
                birthdayDay = data.BirthDay > 0 ? data.BirthDay : 1,
                age = data.Age.ToString().ToLowerInvariant(),
                homeLocation = "Town",
                defaultTileX = 0,
                defaultTileY = 0,
                datable = data.CanBeRomanced,
                socialAnxieties = (int)data.SocialAnxiety,
                spritePath = "Characters/" + textureName,
                portraitPath = "Portraits/" + textureName,
                schedules = schedule ?? new Dictionary<string, string>(),
                atlasRows
            });
            textureNames.Add("Characters/" + textureName);
            textureNames.Add("Portraits/" + textureName);
        }
        File.WriteAllText(Path.Combine(output, "data", "characters.json"),
            JsonSerializer.Serialize(townCharacters, Indented));
        Console.WriteLine($"characters: {townCharacters.Count} Town NPCs -> data/characters.json");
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

        foreach (string name in new[] { "Farm", "FarmHouse", "BusStop", "Town", "SeedShop" })
        {
            var map = content.Load<Map>("Maps/" + name);
            string path = Path.Combine(output, "maps", name + ".json");
            File.WriteAllText(path, JsonSerializer.Serialize(DumpMap(map), Indented));
            Console.WriteLine($"{name}: {map.DisplayWidth}x{map.DisplayHeight}, {map.Layers.Count} layers -> {path}");
            foreach (var sheet in map.TileSheets)
                AddSeasonalTextureNames(textureNames, sheet.ImageSource);
        }

        textureNames.Add("Maps/springobjects");
        textureNames.Add("TileSheets/crops");
        textureNames.Add("Characters/Farmer/farmer_base");
        textureNames.Add("Characters/Farmer/pants");
        textureNames.Add("Characters/Farmer/shirts");
        textureNames.Add("Characters/Farmer/hairstyles");
        textureNames.Add("TerrainFeatures/hoeDirt");
        textureNames.Add("TileSheets/furniture");
        textureNames.Add("TileSheets/craftables");
        textureNames.Add("LooseSprites/Cursors");
        // XMB artwork: the wooden wordmark and the day background used by the
        // character/title screens (LooseSprites/logo, LooseSprites/daybg).
        textureNames.Add("LooseSprites/logo");
        textureNames.Add("LooseSprites/daybg");
        // TitleMenu loads this for the ConcernedApe splash and the title
        // buttons (TitleMenu.cs:256). The runtime only binds the cropped intro
        // atlas; the full sheet is dumped for later title-menu work.
        textureNames.Add("Minigames/TitleButtons");
        // Cloud layer of the painted title backdrop (TitleMenu draws it behind
        // the sign). Dumped as Minigames_Clouds.rgba for render/title_view.
        textureNames.Add("Minigames/Clouds");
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
            var texture = LoadTexture(source);
            loadedTextures[textureName] = texture;
            string baseName = textureName.Replace('\\', '_').Replace('/', '_');
            WriteTexture(texture, Path.Combine(output, "textures", baseName));
            Console.WriteLine($"texture {textureName}: {texture.Width}x{texture.Height}");
        }

        WriteFarmBuildingAtlas(loadedTextures, output);
        WriteNpcAtlas(loadedTextures, output);
        WriteTitleButtonsIntro(loadedTextures, output);

        Console.WriteLine($"crops: {crops.Count}, objects: {objects.Count}, output: {output}");
        return 0;
    }

    /// <summary>
    /// Pack every Town NPC's full sprite sheet into 128px-wide atlases
    /// (Characters_NPCs_atlas_0/_1), each at most 4096px tall because that is
    /// the RSX texture dimension limit. Sheets are balanced across two 64px
    /// columns and a new atlas starts only at a character boundary. Each
    /// character's atlasSheet/atlasX/atlasY origin (atlasY relative to its
    /// sheet) and atlasRows for the legacy fallback are written back into
    /// data/characters.json.
    ///
    /// Sheets are assigned in roster order to the currently shorter column.
    /// Missing textures are skipped with a warning and get atlasX/Y = -1;
    /// the runtime emits no quads for absent art via the width-0 guard.
    /// </summary>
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
        const int AtlasWidth = SheetWidth * 2;
        // RSX only accepts 4096 px per texture dimension; RPCS3 tolerates more,
        // so 8192 looked fine in the emulator while a real PS3 could corrupt or
        // hang when the atlas was bound. Split into multiple 128-wide sheets at
        // character boundaries, each inside the hardware limit.
        const int MaxAtlasHeight = 4096;
        var blocks = new List<(string Name, DecodedTexture Sheet)>();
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
            if (!textures.TryGetValue(key, out var sheet))
            {
                Console.WriteLine($"npc atlas: missing texture {key}; skipping character");
                continue;
            }
            if (sheet.Width != SheetWidth)
            {
                Console.WriteLine($"npc atlas: {key} is {sheet.Width}px wide, expected {SheetWidth}; skipping");
                continue;
            }
            blocks.Add((key, sheet));
        }

        if (blocks.Count == 0)
        {
            Console.WriteLine("npc atlas skipped: no usable NPC sheets");
            return;
        }

        // Balance character sheets across two 64px columns per atlas and start
        // a new atlas at a character boundary when the shorter column cannot
        // take the next sheet without crossing 4096. Vanilla has ~9536 px of
        // Town sheets, so this produces two 128-wide sheets, both inside the
        // RSX dimension limit. JSON stores atlasSheet plus a sheet-relative
        // atlasY, keeping every sprite block intact.
        var placements = new List<(string Name, DecodedTexture Texture, int Sheet, int X, int Y, int Rows)>();
        int sheetIndex = 0;
        int column0Height = 0;
        int column1Height = 0;
        foreach (var (name, sheet) in blocks)
        {
            if (sheet.Height > MaxAtlasHeight)
            {
                Console.WriteLine(
                    $"npc atlas: {name} is {sheet.Height}px tall, over the {MaxAtlasHeight}px limit; skipping");
                continue;
            }
            int column = column1Height <= column0Height ? 1 : 0;
            int columnHeight = column == 1 ? column1Height : column0Height;
            if (columnHeight + sheet.Height > MaxAtlasHeight)
            {
                int other = 1 - column;
                int otherHeight = other == 1 ? column1Height : column0Height;
                if (otherHeight + sheet.Height <= MaxAtlasHeight)
                {
                    column = other;
                }
                else
                {
                    sheetIndex++;
                    column0Height = 0;
                    column1Height = 0;
                    column = 0;
                }
            }
            int y = column == 1 ? column1Height : column0Height;
            if (column == 1)
                column1Height += sheet.Height;
            else
                column0Height += sheet.Height;
            placements.Add((name, sheet, sheetIndex, column * SheetWidth, y, sheet.Height / 32));
        }

        int sheetCount = placements.Count == 0 ? 0 : placements.Max(p => p.Sheet) + 1;
        for (int sheet = 0; sheet < sheetCount; sheet++)
        {
            int atlasHeight = placements.Where(p => p.Sheet == sheet)
                .Max(p => p.Y + p.Texture.Height);
            var atlas = new DecodedTexture
            {
                Width = AtlasWidth,
                Height = atlasHeight,
                Rgba = new byte[AtlasWidth * atlasHeight * 4]
            };
            foreach (var placement in placements.Where(p => p.Sheet == sheet))
            {
                Blit(atlas, placement.X, placement.Y, SheetWidth, placement.Texture.Height,
                     placement.Texture, 0, 0);
                Console.WriteLine(
                    $"npc atlas block: {placement.Name} rows={placement.Rows} " +
                    $"sheet={placement.Sheet} x={placement.X} " +
                    $"y={placement.Y}..{placement.Y + placement.Texture.Height}");
            }
            WriteTexture(atlas, Path.Combine(output, "textures", $"Characters_NPCs_atlas_{sheet}"));
            Console.WriteLine($"npc atlas: sheet {sheet} {AtlasWidth}x{atlasHeight}");
        }
        RewriteCharacterAtlasOffsets(jsonPath, placements);
        Console.WriteLine(
            $"npc atlas: {blocks.Count} characters over {sheetCount} sheet(s) in {jsonPath}");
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
    /// are the authoritative two-column origins (-1 when the sheet was
    /// skipped). System.Text.Json does not mutate parsed elements in place, so
    /// rebuild each object preserving the existing field set.
    /// </summary>
    private static void RewriteCharacterAtlasOffsets(
        string jsonPath,
        List<(string Name, DecodedTexture Texture, int Sheet, int X, int Y, int Rows)> placements)
    {
        var offsetByName = placements.ToDictionary(
            p => p.Name.Replace('\\', '/'),
            p => (Sheet: p.Sheet, X: p.X, Y: p.Y, Rows: p.Rows),
            StringComparer.Ordinal);
        using var doc = JsonDocument.Parse(File.ReadAllText(jsonPath));
        var patched = new List<object>();
        foreach (var entry in doc.RootElement.EnumerateArray())
        {
            string name = entry.TryGetProperty("spritePath", out var spProp)
                ? spProp.GetString() ?? ""
                : "";
            bool packed = offsetByName.TryGetValue(name.Replace('\\', '/'), out var offset);
            // Rebuild the object preserving field order; System.Text.Json does
            // not mutate parsed elements in place, so construct fresh anon objs.
            patched.Add(new
            {
                name = entry.TryGetProperty("name", out var nP) ? nP.GetString() ?? "" : "",
                displayName = entry.TryGetProperty("displayName", out var dP) ? dP.GetString() ?? "" : "",
                birthdaySeason = entry.TryGetProperty("birthdaySeason", out var bsP) ? bsP.GetString() ?? "spring" : "spring",
                birthdayDay = entry.TryGetProperty("birthdayDay", out var bdP) && bdP.ValueKind == JsonValueKind.Number ? bdP.GetInt32() : 1,
                age = entry.TryGetProperty("age", out var aP) ? aP.GetString() ?? "adult" : "adult",
                homeLocation = entry.TryGetProperty("homeLocation", out var hlP) ? hlP.GetString() ?? "Town" : "Town",
                defaultTileX = entry.TryGetProperty("defaultTileX", out var dxP) && dxP.ValueKind == JsonValueKind.Number ? dxP.GetInt32() : 0,
                defaultTileY = entry.TryGetProperty("defaultTileY", out var dyP) && dyP.ValueKind == JsonValueKind.Number ? dyP.GetInt32() : 0,
                datable = entry.TryGetProperty("datable", out var dtP) && dtP.ValueKind == JsonValueKind.True,
                socialAnxieties = entry.TryGetProperty("socialAnxieties", out var saP) && saP.ValueKind == JsonValueKind.Number ? saP.GetInt32() : 0,
                spritePath = name,
                portraitPath = entry.TryGetProperty("portraitPath", out var ppP) ? ppP.GetString() ?? "" : "",
                schedules = entry.TryGetProperty("schedules", out var scP) && scP.ValueKind == JsonValueKind.Object
                    ? scP.EnumerateObject().ToDictionary(p => p.Name, p => p.Value.GetString() ?? "")
                    : new Dictionary<string, string>(),
                atlasSheet = packed ? offset.Sheet : 0,
                atlasX = packed ? offset.X : -1,
                atlasY = packed ? offset.Y : -1,
                atlasRows = packed ? offset.Rows : 1
            });
        }
        File.WriteAllText(jsonPath, JsonSerializer.Serialize(patched, Indented));
        Console.WriteLine($"npc atlas: rewrote atlasSheet/atlasX/atlasY for {offsetByName.Count} characters in {jsonPath}");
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
            !textures.TryGetValue("Buildings\\Pet Bowl", out var petBowl))
        {
            Console.WriteLine("farm building atlas skipped: missing source texture");
            return;
        }

        var atlas = new DecodedTexture
        {
            Width = 224,
            Height = 304,
            Rgba = new byte[224 * 304 * 4]
        };
        Blit(atlas, 0, 0, 160, 144, houses, 0, 0);
        Blit(atlas, 0, 144, 112, 160, greenhouse, 0, 160);
        Blit(atlas, 160, 0, 32, 32, shippingBin, 0, 0);
        Blit(atlas, 192, 0, 32, 32, petBowl, 32, 0);
        WriteTexture(atlas, Path.Combine(output, "textures", "Buildings_farm_atlas"));
        Console.WriteLine("farm building atlas: 224x304");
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

    private static DecodedTexture LoadTexture(string path)
    {
        byte[] file = File.ReadAllBytes(path);
        if (file.Length < 14 || file[0] != 'X' || file[1] != 'N' || file[2] != 'B')
            throw new InvalidDataException($"not an XNB file: {path}");
        int flags = file[5];
        int totalLength = BitConverter.ToInt32(file, 6);
        byte[] payload;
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
            payload = output.ToArray();
        }
        else if ((flags & 0x40) != 0)
        {
            throw new NotSupportedException($"LZ4-compressed XNB is not supported: {path}");
        }
        else
        {
            payload = new byte[totalLength - 10];
            Array.Copy(file, 10, payload, 0, payload.Length);
        }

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

    private static Dictionary<string, string> DumpProperties(IPropertyCollection properties)
    {
        var result = new Dictionary<string, string>();
        foreach (var pair in properties)
            result[pair.Key] = pair.Value?.ToString() ?? "";
        return result;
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
