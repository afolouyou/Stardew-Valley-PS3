using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Text.Json;
using Microsoft.Xna.Framework.Content;
using Microsoft.Xna.Framework.Graphics;
using StardewValley.GameData.Crops;
using StardewValley.GameData.Objects;
using StardewValley.GameData.Buildings;
using StardewValley.GameData.Shops;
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
        textureNames.Add("LooseSprites/Cursors");
        var loadedTextures = new Dictionary<string, DecodedTexture>(StringComparer.OrdinalIgnoreCase);
        foreach (string textureName in textureNames.OrderBy(value => value, StringComparer.OrdinalIgnoreCase))
        {
            string source = Path.Combine(contentRoot, textureName.Replace('\\', '/') + ".xnb");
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

        Console.WriteLine($"crops: {crops.Count}, objects: {objects.Count}, output: {output}");
        return 0;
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
