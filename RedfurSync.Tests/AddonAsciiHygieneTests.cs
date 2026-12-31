using System.Text;
using System.Text.RegularExpressions;
using System.Xml.Linq;
using RedfurSync;
using Xunit;

namespace RedfurSync.Tests;

/// <summary>
/// Repo-wide gates for the ESO addon sources (relay/AddOn/FissalRelay):
/// (a) no non-ASCII byte inside any Lua string literal (ZoFontGame-family fonts render those as hollow tofu), and
/// (b) every SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS) is paired with SetMaxLineCount(...) on the same control.
/// </summary>
public sealed class AddonAsciiHygieneTests
{
    private static readonly string[] GeneratedDataFiles =
    {
        "FissalRelay_RaffleData.lua",
        "FissalRelay_KioskCoords3D.lua",
    };

    private static byte[] StripBakedNavCorridorsSection(byte[] data)
    {
        const string beginMarker = "-- BEGIN_STATIC_NAV_CORRIDORS";
        const string endMarker = "-- END_STATIC_NAV_CORRIDORS";
        string text = Encoding.UTF8.GetString(data);
        int start = text.IndexOf(beginMarker, StringComparison.Ordinal);
        if (start < 0) return data;
        int end = text.IndexOf(endMarker, start, StringComparison.Ordinal);
        if (end < 0) return data;
        // Preserve newline count so reported line numbers match the real source file.
        string skipped = text.Substring(start, end - start);
        string blanks = new string('\n', skipped.Count(c => c == '\n'));
        string stripped = text.Substring(0, start) + blanks + text.Substring(end + endMarker.Length);
        return Encoding.UTF8.GetBytes(stripped);
    }

    private static byte[] ReadHygieneBytes(string path)
    {
        var raw = File.ReadAllBytes(path);
        return string.Equals(Path.GetFileName(path), "FissalRelay_NavCorridors.lua", StringComparison.OrdinalIgnoreCase)
            ? StripBakedNavCorridorsSection(raw)
            : raw;
    }

    private static readonly Regex EllipsisCall = new(
        @"(?:(?<recv>[A-Za-z_][\w\.\[\]""']*)\s*:\s*)?SetWrapMode\(\s*TEXT_WRAP_MODE_ELLIPSIS\s*\)",
        RegexOptions.Compiled);

    private static string? FindAddonDirectory()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir != null)
        {
            var candidate = Path.Combine(dir.FullName, "AddOn", "FissalRelay");
            if (File.Exists(Path.Combine(candidate, "FissalRelay.txt")))
                return candidate;
            dir = dir.Parent;
        }
        return null;
    }

    private static IEnumerable<string> AddonLuaFiles(string addonDir) =>
        Directory.EnumerateFiles(addonDir, "*.lua", SearchOption.TopDirectoryOnly)
            .Where(f => !GeneratedDataFiles.Contains(Path.GetFileName(f), StringComparer.OrdinalIgnoreCase))
            .OrderBy(f => f, StringComparer.OrdinalIgnoreCase);

    [Fact]
    public void LuaStringLiterals_AreAsciiOnly()
    {
        var addonDir = FindAddonDirectory();
        Assert.True(addonDir != null, "Could not locate AddOn/FissalRelay/FissalRelay.txt above " + AppContext.BaseDirectory);

        var failures = new List<string>();
        foreach (var file in AddonLuaFiles(addonDir!))
        {
            foreach (var (line, text) in FindNonAsciiInStrings(ReadHygieneBytes(file)))
                failures.Add($"{Path.GetFileName(file)}:{line}: {text}");
        }

        Assert.True(failures.Count == 0,
            "Non-ASCII bytes inside Lua string literals (render as tofu in ZoFontGame*):\n" + string.Join("\n", failures));
    }

    [Fact]
    public void LuaStringLiterals_HaveNoBarePipeLetterMarkup()
    {
        var addonDir = FindAddonDirectory();
        Assert.True(addonDir != null, "Could not locate AddOn/FissalRelay/FissalRelay.txt above " + AppContext.BaseDirectory);

        var failures = new List<string>();
        foreach (var file in AddonLuaFiles(addonDir!))
        {
            foreach (var (line, text) in FindBarePipeLetterInStrings(ReadHygieneBytes(file)))
                failures.Add($"{Path.GetFileName(file)}:{line}: {text}");
        }

        Assert.True(failures.Count == 0,
            "Bare word|<letter> inside Lua string literals (ESO parses |<letter> as markup and swallows text):\n" + string.Join("\n", failures));
    }

    [Fact]
    public void NavCorridors_HasValidBakedSectionMarkers()
    {
        var addonDir = FindAddonDirectory();
        Assert.True(addonDir != null, "Could not locate AddOn/FissalRelay/FissalRelay.txt above " + AppContext.BaseDirectory);

        string text = File.ReadAllText(Path.Combine(addonDir!, "FissalRelay_NavCorridors.lua"), Encoding.UTF8);
        const string beginMarker = "-- BEGIN_STATIC_NAV_CORRIDORS";
        const string endMarker = "-- END_STATIC_NAV_CORRIDORS";
        var beginMatches = Regex.Matches(text, Regex.Escape(beginMarker));
        var endMatches = Regex.Matches(text, Regex.Escape(endMarker));
        Assert.Single(beginMatches);
        Assert.Single(endMatches);
        Assert.True(beginMatches[0].Index < endMatches[0].Index,
            "END_STATIC_NAV_CORRIDORS must appear after BEGIN_STATIC_NAV_CORRIDORS.");
    }

    private static readonly HashSet<string> VerifiedEsoTextures = new(StringComparer.OrdinalIgnoreCase)
    {
        // Every entry verified in TextureIt_TexturePaths_101031.lua (normalized leading '/' and lowercase).
        "/esoui/art/buttons/large_downarrow_up.dds",
        "/esoui/art/buttons/large_uparrow_up.dds",
        "/esoui/art/compass/compass_waypoint.dds",
        "/esoui/art/compass/groupleader.dds",
        "/esoui/art/currency/currency_eventticket.dds",
        "/esoui/art/currency/currency_gold.dds",
        "/esoui/art/icons/servicemappins/servicepin_fence.dds",
        "/esoui/art/icons/servicemappins/servicepin_guildkiosk.dds",
        "/esoui/art/icons/servicemappins/servicepin_thievesguild.dds",
        "/esoui/art/icons/servicetooltipicons/servicetooltipicon_guildkiosk.dds",
        "/esoui/art/mainmenu/menubar_guilds_up.dds",
        "/esoui/art/mappins/maprallypoint.dds",
        "/esoui/art/mappins/ui-worldmapplayerpip.dds",
        "/esoui/art/miscellaneous/eso_icon_warning.dds",
        "/esoui/art/miscellaneous/locked_up.dds",
        "/esoui/art/performance/statusmetermunge.dds",
    };

    private static readonly Regex DdsPathRegex = new(
        @"(?i)(?:[/\\]?esoui[/\\][^\s""'|)\],<>]+\.dds|[^\s""'|:()\[\],<>]+\.dds)",
        RegexOptions.Compiled);

    private static string NormalizeEsoTexturePath(string rawPath)
    {
        string normalized = rawPath.Replace('\\', '/').TrimStart('/');
        return "/" + normalized.ToLowerInvariant();
    }

    [Fact]
    public void EsoTexturePaths_AreVerified()
    {
        var addonDir = FindAddonDirectory();
        Assert.True(addonDir != null, "Could not locate AddOn/FissalRelay/FissalRelay.txt above " + AppContext.BaseDirectory);

        var sourceFiles = Directory.EnumerateFiles(addonDir!, "*.*", SearchOption.TopDirectoryOnly)
            .Where(f => f.EndsWith(".lua", StringComparison.OrdinalIgnoreCase)
                || f.EndsWith(".xml", StringComparison.OrdinalIgnoreCase))
            .OrderBy(f => f, StringComparer.OrdinalIgnoreCase)
            .ToList();

        Assert.NotEmpty(sourceFiles);

        var foundPaths = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var failures = new List<string>();
        foreach (var file in sourceFiles)
        {
            var lines = File.ReadAllLines(file, Encoding.UTF8);
            for (int i = 0; i < lines.Length; i++)
            {
                foreach (Match m in DdsPathRegex.Matches(lines[i]))
                {
                    string norm = NormalizeEsoTexturePath(m.Value);
                    foundPaths.Add(norm);
                    if (!VerifiedEsoTextures.Contains(norm))
                        failures.Add($"{Path.GetFileName(file)}:{i + 1}: {m.Value} -> {norm}");
                }
            }
        }

        Assert.NotEmpty(foundPaths);
        Assert.True(failures.Count == 0,
            "Unverified .dds texture path(s) (missing from TextureIt_TexturePaths_101031.lua allow-list):\n" + string.Join("\n", failures));
    }

    [Fact]
    public void AddonFileManifest_Has22FileParityAcrossDiskCsprojCoreAndManifests()
    {
        var addonDir = FindAddonDirectory();
        Assert.True(addonDir != null, "Could not locate AddOn/FissalRelay/FissalRelay.txt above " + AppContext.BaseDirectory);

        var relayRoot = Directory.GetParent(Directory.GetParent(addonDir!)!.FullName)!.FullName;
        var coreCsprojPath = Path.Combine(relayRoot, "RedfurSync.Core", "RedfurSync.Core.csproj");
        Assert.True(File.Exists(coreCsprojPath), "Missing RedfurSync.Core.csproj at " + coreCsprojPath);

        var validExts = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { ".lua", ".txt", ".addon", ".xml" };
        var diskFiles = Directory.EnumerateFiles(addonDir!, "*.*", SearchOption.TopDirectoryOnly)
            .Where(f => validExts.Contains(Path.GetExtension(f)))
            .Select(Path.GetFileName)
            .Where(n => !string.IsNullOrEmpty(n))
            .Cast<string>()
            .OrderBy(n => n, StringComparer.OrdinalIgnoreCase)
            .ToArray();

        Assert.Equal(22, diskFiles.Length);

        var coreFiles = AddonInstallerService.AddonFiles
            .OrderBy(n => n, StringComparer.OrdinalIgnoreCase)
            .ToArray();
        Assert.Equal(diskFiles, coreFiles);

        var csprojDoc = XDocument.Load(coreCsprojPath);
        var embeddedFiles = csprojDoc.Descendants()
            .Where(e => e.Name.LocalName == "EmbeddedResource")
            .Select(e => e.Attribute("Include")?.Value ?? string.Empty)
            .Select(v => v.Replace('\\', '/'))
            .Where(v => v.Contains("AddOn/FissalRelay/", StringComparison.OrdinalIgnoreCase))
            .Select(v => Path.GetFileName(v))
            .OrderBy(n => n, StringComparer.OrdinalIgnoreCase)
            .ToArray();
        Assert.Equal(diskFiles, embeddedFiles);

        static string[] ReadManifestEntries(string path) =>
            File.ReadAllLines(path, Encoding.UTF8)
                .Select(l => l.Trim())
                .Where(l => l.Length > 0 && !l.StartsWith("#", StringComparison.Ordinal))
                .ToArray();

        var txtEntries = ReadManifestEntries(Path.Combine(addonDir!, "FissalRelay.txt"));
        var addonEntries = ReadManifestEntries(Path.Combine(addonDir!, "FissalRelay.addon"));
        Assert.Equal(txtEntries, addonEntries);

        var expectedLoaded = diskFiles
            .Where(f => !string.Equals(f, "FissalRelay.txt", StringComparison.OrdinalIgnoreCase)
                     && !string.Equals(f, "FissalRelay.addon", StringComparison.OrdinalIgnoreCase))
            .OrderBy(n => n, StringComparer.OrdinalIgnoreCase)
            .ToArray();
        Assert.Equal(expectedLoaded, txtEntries.OrderBy(n => n, StringComparer.OrdinalIgnoreCase).ToArray());
    }

    [Fact]
    public void PipeScanner_FlagsBarePipeTokensButAllowsValidMarkupAndSeparators()
    {
        string lua = string.Join("\n", new[]
        {
            "local ok1 = \"|cFFD700Gold|r |t20:20:EsoUI/Art/icon.dds|t |H1:item:1|hLink|h\"",
            "local ok2 = \"post | dealers | caravan | all\"",
            "local t = { [\"auridon|vulkhel guard\"] = true }",
            "local ok4 = \"|c%s%s|r\"",
            "local bad1 = \"Usage: |cFF9900/fr void <@handle|depositId>|r\"",
            "local bad2 = \"Usage: [post|dealers|caravan|all]\"",
            "local bad3 = \"Mode: [on|off]\"",
            "local ok5 = \"pat = '^|c%x%x%x%x%x%x'\"",
            "local ok6 = \"esc = '[^|]+'\"",
            "local bad4 = \"pat = '^|c%x%x%x%x%x%x' [on|off]\"",
            "local bad5 = \"esc = '[^|]+' void|unvoid\"",
            "local bad6 = \"void|unvoid\"",
            "local bad7 = [[line1",
            "line2 foo|bar]]",
            "local bad8 = \"\\\"a|b\\\"\"",
            "local ok7 = \"|T20:20:EsoUI/Art/icon.dds|T\"",
            "local ok8 = \"|cFFD700Hi|rThere\"",
            "local ok9 = \"%s|rSuffix\"",
            "local ok10 = \"|H1:item:1|hLink|hText\"",
            "local bad9 = \"Usage: [new|reset]\"",
            "local bad10 = \"Mode: [raw|hex]\"",
            "local bad11 = \"Show [on|next]\"",
            "local bad12 = \"esc = '%%|bar'\"",
            "local bad13 = \"|t20:20:broken [on|off] |t20:20:ok.dds|t\"",
            "local bad14 = \"foo_|bar\"",
            "local bad15 = \"foo|t123\"",
            "local bad16 = \"Usage: %s|reset\"",
            "local bad17 = \"Count: %d|raw\"",
            "local bad18 = \"|H1:bad [raw|hex]\"",
            "local bad19 = \"|H1:bad |h [foo|hex]\"",
            "local bad20 = \" |off\"",
            "local bad21 = \"[|off]\"",
            "local bad22 = \"|void\"",
            "local bad23 = \"|reset\"",
            "local bad24 = \" |reset\"",
            "local ok11 = \"|[tT][%d%.%%]+:[%d%.%%]+:[^|]-|[tT]\"",
            "local ok12 = \"|t[%d%.%%]+:[%d%.%%]+:[^|]-|t\"",
            "local ok13 = \"|H%d+:[^|]-|h(.-)|h\"",
            "local ok14 = \"|H%d+:[^|]-|h[^|]-|h\"",
            "local ok15 = \"|H%d+:[^|]-|h\"",
            "local ok16 = \"|h%d+:[^|]-|h([^|]*)|h\"",
            "local ok17 = \"|[cC]%x%x%x%x%x%x\"",
            "local ok18 = \"|[rR]\"",
            "local ok19 = \"|t\"",
            "local bad25 = \"|[tT][%d%.%%]+:[%d%.%%]+:[^|]-|[tT] |off\"",
            "local bad26 = \"|H%d+:[^|]-|h |off\"",
            "local bad27 = \"|h%d+:[^|]-|h([^|]*)|h |off\"",
            "local bad28 = \"|t[%d%.%%]+:[%d%.%%]+:[^|]-|t [|off]\"",
            "local bad29 = \"|cFFD700Ok|r |off\"",
            "local bad30 = \"|H1:item:1|hLink|h |off\"",
            "local ok20 = \"|[hH]%d+:[^|]-|[hH]\"",
            "local bad31 = \"|[hH]%d+:[^|]-|[hH] |off\"",
            "local bad32 = \"{|off}\"",
            "local bad33 = \"Done.|off\"",
            "local bad34 = \"x=|off\"",
            "local bad35 = \"|c%xbad\"",
            "local bad36 = [[|off]]",
            "local bad37 = \"\\\"|off\\\"\"",
        });

        var hits = FindBarePipeLetterInStrings(Encoding.UTF8.GetBytes(lua)).Select(h => h.Line).ToArray();
        Assert.Equal(new[] { 5, 6, 7, 10, 11, 12, 13, 15, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 45, 46, 47, 48, 49, 50, 52, 53, 54, 55, 56, 57, 58 }, hits);
    }

    [Fact]
    public void EllipsisWrapMode_IsPairedWithSetMaxLineCount()
    {
        var addonDir = FindAddonDirectory();
        Assert.True(addonDir != null, "Could not locate AddOn/FissalRelay/FissalRelay.txt above " + AppContext.BaseDirectory);

        var failures = new List<string>();
        foreach (var file in AddonLuaFiles(addonDir!))
        {
            var lines = File.ReadAllLines(file, Encoding.Latin1);
            for (int i = 0; i < lines.Length; i++)
            {
                if (lines[i].TrimStart().StartsWith("--", StringComparison.Ordinal)) continue;
                var m = EllipsisCall.Match(lines[i]);
                if (!m.Success) continue;

                string receiver = m.Groups["recv"].Success ? m.Groups["recv"].Value : string.Empty;
                if (string.Equals(Path.GetFileName(file), "FissalRelay_Nav3D.lua", StringComparison.OrdinalIgnoreCase) &&
                    receiver.EndsWith("hintLbl", StringComparison.Ordinal))
                {
                    continue; // intentional two-line hint
                }

                if (!HasPairedMaxLineCount(lines, i, receiver))
                    failures.Add($"{Path.GetFileName(file)}:{i + 1}: {lines[i].Trim()}");
            }
        }

        Assert.True(failures.Count == 0,
            "TEXT_WRAP_MODE_ELLIPSIS without <same control>:SetMaxLineCount( within +-6 lines:\n" + string.Join("\n", failures));
    }

    [Fact]
    public void Scanner_FlagsGlyphsInStringsButNotCommentsOrSeedTable()
    {
        string lua = string.Join("\n", new[]
        {
            "-- comment with \u25CF glyph",
            "--[[ block \u2014 comment",
            "still comment \u00D7 ]]",
            "local a = \"ok\" -- trailing \u2713",
            "local b = \"bad \u25CF dot\"",
            "local c = 'bad \u2014 dash'",
            "local d = [[long \u00D7 string]]",
            "local e = \"esc \\\"\u2713\\\" quoted\"",
            "local f = \"decimal \\195\\160 escape is ascii\"",
            "local SEED_TRADING_GUILDS = {",
            "  { name = \"Caf\u00E9 Guild\" },",
            "  { name = \"Other\" },",
            "}",
            "local g = \"after seed \u2022 bad\"",
        });

        var hits = FindNonAsciiInStrings(Encoding.UTF8.GetBytes(lua)).Select(h => h.Line).ToArray();

        Assert.Equal(new[] { 5, 6, 7, 8, 14 }, hits);
    }

    [Fact]
    public void EllipsisPairing_DetectsMissingAndAcceptsAdjacentSetMaxLineCount()
    {
        var bad = new[] { "lbl:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)", "other:SetMaxLineCount(1)" };
        Assert.False(HasPairedMaxLineCount(bad, 0, "lbl"));

        var good = new[] { "self.col1:SetWrapMode(TEXT_WRAP_MODE_ELLIPSIS)", "self.col1:SetMaxLineCount(1)" };
        Assert.True(HasPairedMaxLineCount(good, 0, "self.col1"));
    }

    private static bool HasPairedMaxLineCount(string[] lines, int index, string receiver)
    {
        int from = Math.Max(0, index - 6);
        int to = Math.Min(lines.Length - 1, index + 6);
        Regex pattern = receiver.Length > 0
            ? new Regex(Regex.Escape(receiver) + @"\s*:\s*SetMaxLineCount\(", RegexOptions.CultureInvariant)
            : new Regex(@"SetMaxLineCount\(", RegexOptions.CultureInvariant);
        for (int j = from; j <= to; j++)
        {
            if (pattern.IsMatch(lines[j])) return true;
        }
        return false;
    }

    /// <summary>
    /// Byte-level Lua 5.1 scanner. Skips comments (<c>--</c>, <c>--[[ ]]</c>, <c>--[==[ ]==]</c>), reads
    /// quoted strings with escapes and long bracket strings, and reports every byte &gt;= 0x80 found inside a string.
    /// The <c>SEED_TRADING_GUILDS = { ... }</c> table (KioskRecon data) is allow-listed by brace matching.
    /// </summary>
    internal static List<(int Line, string Text)> FindNonAsciiInStrings(byte[] data)
    {
        var hits = new List<(int, string)>();
        int line = 1;
        int seedDepth = 0;
        int i = 0;
        int n = data.Length;

        bool IsIdentByte(byte b) => (b >= (byte)'0' && b <= (byte)'9') || (b >= (byte)'A' && b <= (byte)'Z') ||
                                    (b >= (byte)'a' && b <= (byte)'z') || b == (byte)'_';

        // Returns the number of '=' in a long bracket opener at pos (e.g. "[==[" -> 2), or -1 if not an opener.
        int LongBracketLevel(int pos)
        {
            if (pos >= n || data[pos] != (byte)'[') return -1;
            int p = pos + 1;
            int level = 0;
            while (p < n && data[p] == (byte)'=') { level++; p++; }
            return p < n && data[p] == (byte)'[' ? level : -1;
        }

        // Advances past a long bracket body; collects glyph hits when scanning a string (not a comment).
        void SkipLongBracket(int level, bool isString)
        {
            while (i < n)
            {
                if (data[i] == (byte)']')
                {
                    int p = i + 1;
                    int eq = 0;
                    while (p < n && data[p] == (byte)'=') { eq++; p++; }
                    if (eq == level && p < n && data[p] == (byte)']')
                    {
                        i = p + 1;
                        return;
                    }
                }
                if (data[i] == (byte)'\n') line++;
                else if (isString && data[i] >= 0x80 && seedDepth == 0) RecordHit(i);
                i++;
            }
        }

        void RecordHit(int pos)
        {
            int start = pos;
            while (start > 0 && data[start - 1] != (byte)'\n') start--;
            int end = pos;
            while (end < n && data[end] != (byte)'\n') end++;
            var text = Encoding.UTF8.GetString(data, start, end - start).Trim();
            // One report per line (a glyph is several bytes; a line may hold several glyphs).
            if (hits.Count > 0 && hits[^1].Item1 == line && hits[^1].Item2 == text) return;
            hits.Add((line, text));
        }

        while (i < n)
        {
            byte b = data[i];

            if (b == (byte)'\n') { line++; i++; continue; }

            if (b == (byte)'-' && i + 1 < n && data[i + 1] == (byte)'-')
            {
                i += 2;
                int level = LongBracketLevel(i);
                if (level >= 0)
                {
                    i += level + 2;
                    SkipLongBracket(level, isString: false);
                }
                else
                {
                    while (i < n && data[i] != (byte)'\n') i++;
                }
                continue;
            }

            if (b == (byte)'"' || b == (byte)'\'')
            {
                byte quote = b;
                i++;
                while (i < n && data[i] != quote && data[i] != (byte)'\n')
                {
                    if (data[i] == (byte)'\\' && i + 1 < n)
                    {
                        i++;
                        if (data[i] == (byte)'\n') line++;
                        else if (data[i] >= 0x80 && seedDepth == 0) RecordHit(i);
                        i++;
                        continue;
                    }
                    if (data[i] >= 0x80 && seedDepth == 0) RecordHit(i);
                    i++;
                }
                if (i < n && data[i] == quote) i++;
                continue;
            }

            if (b == (byte)'[')
            {
                int level = LongBracketLevel(i);
                if (level >= 0)
                {
                    i += level + 2;
                    SkipLongBracket(level, isString: true);
                    continue;
                }
            }

            if (b == (byte)'{' && seedDepth > 0) seedDepth++;
            else if (b == (byte)'}' && seedDepth > 0) seedDepth--;

            if (b == (byte)'S' && (i == 0 || !IsIdentByte(data[i - 1])))
            {
                const string seed = "SEED_TRADING_GUILDS";
                if (i + seed.Length <= n && Encoding.ASCII.GetString(data, i, seed.Length) == seed &&
                    (i + seed.Length == n || !IsIdentByte(data[i + seed.Length])))
                {
                    int p = i + seed.Length;
                    while (p < n && (data[p] == (byte)' ' || data[p] == (byte)'\t')) p++;
                    if (p < n && data[p] == (byte)'=')
                    {
                        p++;
                        while (p < n && (data[p] == (byte)' ' || data[p] == (byte)'\t' || data[p] == (byte)'\r' || data[p] == (byte)'\n'))
                        {
                            if (data[p] == (byte)'\n') line++;
                            p++;
                        }
                        if (p < n && data[p] == (byte)'{')
                        {
                            seedDepth = 1;
                            i = p + 1;
                            continue;
                        }
                    }
                }
            }

            i++;
        }

        return hits;
    }

    private static readonly Regex PureHubKeyRegex = new(@"^[a-z' -]+\|[a-z' -]+$", RegexOptions.Compiled);

    /// <summary>
    /// Scans Lua string literals (skipping comments) for bare <c>word|&lt;letter&gt;</c> patterns
    /// such as <c>[on|off]</c>, <c>&lt;@handle|depositId&gt;</c>, or <c>[post|dealers|caravan|all]</c>,
    /// while ignoring valid ESO markup (<c>|cRRGGBB</c>, <c>|r</c>, <c>|t...|t</c>, <c>|H...|h...|h</c>,
    /// <c>||</c>), spaced <c> | </c> separators, Lua patterns, and pure <c>zone|city</c> lookup keys.
    /// </summary>
    internal static List<(int Line, string Text)> FindBarePipeLetterInStrings(byte[] data)
    {
        var hits = new List<(int, string)>();
        string text = Encoding.UTF8.GetString(data);
        int line = 1;
        int i = 0;
        int n = text.Length;

        int LongBracketLevel(int pos)
        {
            if (pos >= n || text[pos] != '[') return -1;
            int p = pos + 1;
            int level = 0;
            while (p < n && text[p] == '=') { level++; p++; }
            return p < n && text[p] == '[' ? level : -1;
        }

        void InspectString(string s, int strLine, bool isBracketKey)
        {
            if (!s.Contains('|')) return;
            if (isBracketKey && PureHubKeyRegex.IsMatch(s)) return;
            bool inColor = false;
            int hyperlinkClosesLeft = 0;
            int p = 0;
            while (p < s.Length)
            {
                int idx = s.IndexOf('|', p);
                if (idx < 0) break;
                // Skip Lua-pattern escaped '%|' only for odd runs of '%' (so '%%|bar' is still inspected)
                int pctCount = 0;
                for (int k = idx - 1; k >= 0 && s[k] == '%'; k--) pctCount++;
                if (pctCount % 2 == 1)
                {
                    p = idx + 1;
                    continue;
                }
                char next = idx + 1 < s.Length ? s[idx + 1] : '\0';
                if (next == '|')
                {
                    p = idx + 2;
                    continue;
                }
                if (next == 'r' || next == 'R')
                {
                    bool hasFollowingLetter = idx + 2 < s.Length && char.IsAsciiLetter(s[idx + 2]);
                    bool isFormatSuffix = idx >= 2 && s[idx - 2] == '%' && (s[idx - 1] == 's' || s[idx - 1] == 'd')
                        && !(idx + 2 < s.Length && char.IsAsciiLetterLower(s[idx + 2]));
                    if (inColor || !hasFollowingLetter || isFormatSuffix)
                    {
                        inColor = false;
                        p = idx + 2;
                        continue;
                    }
                }
                if (next == 'h')
                {
                    string hTail = idx + 2 < s.Length ? s.Substring(idx + 2) : string.Empty;
                    var hPat = Regex.Match(hTail, @"^%d\+:(?:[^|\r\n]|\[\^\|\]-)*\|h(?:\(\[\^\|\]\*\)|\(\.\-\)|\[\^\|\]-)?\|h");
                    if (hPat.Success)
                    {
                        p = idx + 2 + hPat.Length;
                        continue;
                    }
                    bool hasFollowingLetter = idx + 2 < s.Length && char.IsAsciiLetter(s[idx + 2]);
                    if (hyperlinkClosesLeft > 0 || !hasFollowingLetter)
                    {
                        if (hyperlinkClosesLeft > 0) hyperlinkClosesLeft--;
                        p = idx + 2;
                        continue;
                    }
                }
                if (next == '[' && idx + 2 < s.Length)
                {
                    string bTail = s.Substring(idx + 1);
                    if (Regex.IsMatch(bTail, @"^\[cC\]%x%x%x%x%x%x"))
                    {
                        inColor = true;
                        p = idx + 5;
                        continue;
                    }
                    if (Regex.IsMatch(bTail, @"^\[rR\]"))
                    {
                        inColor = false;
                        p = idx + 4;
                        continue;
                    }
                    if (Regex.IsMatch(bTail, @"^\[hH\]%d+:"))
                    {
                        p = idx + 5;
                        continue;
                    }
                    var tClassFull = Regex.Match(bTail, @"^\[tT\](?:\[%d%.%%\]\+:\[%d%.%%\]\+:|\d+:\d+:)(?:[^|\r\n]|\[\^\|\]-)*\|\[tT\]");
                    if (tClassFull.Success)
                    {
                        p = idx + 1 + tClassFull.Length;
                        continue;
                    }
                    if (Regex.IsMatch(bTail, @"^\[tT\](?:\[%d%.%%\]\+:\[%d%.%%\]\+:|\d+:\d+:)"))
                    {
                        p = idx + 5;
                        continue;
                    }
                }
                if ((next == 'c' || next == 'C') && idx + 2 < s.Length)
                {
                    string tail = s.Substring(idx + 2);
                    if (Regex.IsMatch(tail, @"^(?:[0-9a-fA-F]{6}|%s|%x%x%x%x%x%x)"))
                    {
                        inColor = true;
                        p = idx + 2;
                        continue;
                    }
                }
                if (next == 't' || next == 'T')
                {
                    if (s.Length == 2 && idx == 0)
                    {
                        p = idx + 2;
                        continue;
                    }
                    if (idx + 2 < s.Length)
                    {
                        string tail = s.Substring(idx + 2);
                        var texMatch = Regex.Match(tail, @"^(?:[\d%.]+:[\d%.]+:[^|\r\n]*|%d\+:%d\+:(?:[^|\r\n]|\[\^\|\]-)*|\[%d%.%%\]\+:\[%d%.%%\]\+:(?:[^|\r\n]|\[\^\|\]-)*|\.-)\|[tT]", RegexOptions.IgnoreCase);
                        if (texMatch.Success)
                        {
                            p = idx + 2 + texMatch.Length;
                            continue;
                        }
                        // Allow standalone Lua pattern fragments like "|t%d+:%d+:" or "|t[%d%.%%]+:[%d%.%%]+:" without skipping past unclosed '|'
                        if (Regex.IsMatch(tail, @"^(?:%d\+:%d\+:|\[%d%.%%\]\+:\[%d%.%%\]\+:)"))
                        {
                            p = idx + 2;
                            continue;
                        }
                    }
                }
                if (next == 'H' && idx + 2 < s.Length)
                {
                    string tail = s.Substring(idx + 2);
                    if (Regex.IsMatch(tail, @"^(?:\d|%d|\.-)(?:[^|\r\n]|\[\^\|\]-)*\|h.*\|h(?![a-z])"))
                    {
                        hyperlinkClosesLeft = 2;
                        p = idx + 2;
                        continue;
                    }
                    if (Regex.IsMatch(tail, @"^%d\+:(?:[^|\r\n]|\[\^\|\]-)*\|h"))
                    {
                        hyperlinkClosesLeft = 1;
                        p = idx + 2;
                        continue;
                    }
                }
                if (char.IsAsciiLetter(next))
                {
                    bool isLeading = idx == 0;
                    char prev = isLeading ? '\0' : s[idx - 1];
                    if (isLeading
                        || char.IsAsciiLetterOrDigit(prev)
                        || char.IsWhiteSpace(prev)
                        || prev == '_' || prev == '@' || prev == '>' || prev == '<'
                        || prev == ']' || prev == '[' || prev == ')' || prev == '('
                        || prev == '"' || prev == '\'' || prev == '/' || prev == '-'
                        || prev == ':' || prev == ',' || prev == ';' || prev == '.'
                        || prev == '=' || prev == '!' || prev == '?' || prev == '+'
                        || prev == '*' || prev == '&' || prev == '{' || prev == '}'
                        || prev == '~' || prev == '#' || prev == '$'
                        || (prev == '%' && pctCount >= 2))
                    {
                        hits.Add((strLine, s.Replace("\n", "\\n").Trim()));
                        return;
                    }
                }
                p = idx + 2;
            }
        }

        bool IsBracketedTableKey(int openPos, int afterClosePos)
        {
            int l = openPos - 1;
            while (l >= 0 && (text[l] == ' ' || text[l] == '\t')) l--;
            int r = afterClosePos;
            while (r < n && (text[r] == ' ' || text[r] == '\t')) r++;
            return l >= 0 && text[l] == '[' && r < n && text[r] == ']';
        }

        while (i < n)
        {
            char ch = text[i];
            if (ch == '\n') { line++; i++; continue; }
            if (ch == '-' && i + 1 < n && text[i + 1] == '-')
            {
                i += 2;
                int level = LongBracketLevel(i);
                if (level >= 0)
                {
                    i += level + 2;
                    while (i < n)
                    {
                        if (text[i] == '\n') line++;
                        if (text[i] == ']')
                        {
                            int p = i + 1;
                            int eq = 0;
                            while (p < n && text[p] == '=') { eq++; p++; }
                            if (eq == level && p < n && text[p] == ']') { i = p + 1; break; }
                        }
                        i++;
                    }
                }
                else
                {
                    while (i < n && text[i] != '\n') i++;
                }
                continue;
            }
            if (ch == '"' || ch == '\'')
            {
                int openPos = i;
                char quote = ch;
                int startLine = line;
                var sb = new StringBuilder();
                i++;
                while (i < n && text[i] != quote && text[i] != '\n')
                {
                    if (text[i] == '\\' && i + 1 < n)
                    {
                        sb.Append(text[i]).Append(text[i + 1]);
                        if (text[i + 1] == '\n') line++;
                        i += 2;
                        continue;
                    }
                    sb.Append(text[i]);
                    i++;
                }
                if (i < n && text[i] == quote) i++;
                InspectString(sb.ToString(), startLine, IsBracketedTableKey(openPos, i));
                continue;
            }
            if (ch == '[')
            {
                int level = LongBracketLevel(i);
                if (level >= 0)
                {
                    int openPos = i;
                    int startLine = line;
                    var sb = new StringBuilder();
                    i += level + 2;
                    while (i < n)
                    {
                        if (text[i] == ']')
                        {
                            int p = i + 1;
                            int eq = 0;
                            while (p < n && text[p] == '=') { eq++; p++; }
                            if (eq == level && p < n && text[p] == ']') { i = p + 1; break; }
                        }
                        if (text[i] == '\n') line++;
                        sb.Append(text[i]);
                        i++;
                    }
                    InspectString(sb.ToString(), startLine, IsBracketedTableKey(openPos, i));
                    continue;
                }
            }
            i++;
        }

        return hits;
    }
}
