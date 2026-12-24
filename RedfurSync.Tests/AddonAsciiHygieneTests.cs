using System.Text;
using System.Text.RegularExpressions;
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
        "FissalRelay_NavCorridors.lua",
    };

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
            foreach (var (line, text) in FindNonAsciiInStrings(File.ReadAllBytes(file)))
                failures.Add($"{Path.GetFileName(file)}:{line}: {text}");
        }

        Assert.True(failures.Count == 0,
            "Non-ASCII bytes inside Lua string literals (render as tofu in ZoFontGame*):\n" + string.Join("\n", failures));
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
}
