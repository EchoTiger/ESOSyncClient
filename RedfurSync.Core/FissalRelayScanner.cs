using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json.Serialization;
using System.Threading;

namespace RedfurSync
{
    public sealed class FissalSaleRecord
    {
        [JsonPropertyName("id")]
        public string Id { get; set; } = string.Empty;

        [JsonPropertyName("timestamp")]
        public long Timestamp { get; set; }

        [JsonPropertyName("guildId")]
        public int GuildId { get; set; }

        [JsonPropertyName("guildName")]
        public string GuildName { get; set; } = string.Empty;

        [JsonPropertyName("seller")]
        public string Seller { get; set; } = string.Empty;

        [JsonPropertyName("buyer")]
        public string Buyer { get; set; } = string.Empty;

        [JsonPropertyName("itemLink")]
        public string ItemLink { get; set; } = string.Empty;

        [JsonPropertyName("price")]
        public long Price { get; set; }

        [JsonPropertyName("quant")]
        public int Quant { get; set; } = 1;

        [JsonPropertyName("wasKiosk")]
        public bool WasKiosk { get; set; }
    }

    public static class FissalRelayScanner
    {
        private static readonly Dictionary<int, string> CanonicalGuildNames = new()
        {
            [788815] = "Redfur Trading Post",
            [822467] = "Redfur Trading Caravan",
            [865409] = "Redfur Dealers",
        };

        private static readonly HashSet<string> NonSalesSyncSections = new(StringComparer.Ordinal)
        {
            "bankDeposits",
            "bids",
            "bidRefunds",
            "rosterSnapshots",
            "autoRanks",
            "autoWelcome",
            "categorySync",
        };

        private static readonly HashSet<string> SkippedLargeSections = new(StringComparer.Ordinal)
        {
            "sales",
            "kiosks",
            "kioskWorldCoords",
            "postFlipVacancies",
            "knownTradingGuilds",
            "bidTrail",
            "speedrun",
            "audit",
        };

        public static bool IsFissalRelayFile(string fileName)
        {
            return string.Equals(fileName, "FissalRelay.lua", StringComparison.OrdinalIgnoreCase);
        }

        public static IReadOnlyList<string> ReadSaleIds(string filePath, int maxIds = 500_000, CancellationToken cancellationToken = default)
        {
            var saleIds = new HashSet<string>(StringComparer.Ordinal);
            if (!File.Exists(filePath)) return new List<string>();

            using var stream = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(stream);

            bool inSales = false;
            bool awaitingSalesBrace = false;
            int depth = 0;
            string? line;

            while ((line = reader.ReadLine()) != null)
            {
                cancellationToken.ThrowIfCancellationRequested();
                var span = line.AsSpan().Trim();
                if (span.IsEmpty || span.StartsWith("--")) continue;

                if (!inSales)
                {
                    if (awaitingSalesBrace)
                    {
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            awaitingSalesBrace = false;
                            inSales = true;
                            depth = 0;
                            CountBraces(span.Slice(openIdx), ref depth);
                            if (depth <= 0)
                            {
                                inSales = false;
                                depth = 0;
                            }
                        }
                        else if (!span.StartsWith("--"))
                        {
                            awaitingSalesBrace = false;
                        }
                        continue;
                    }

                    if (span.Contains("[\"sales\"]", StringComparison.OrdinalIgnoreCase))
                    {
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            inSales = true;
                            depth = 0;
                            CountBraces(span.Slice(openIdx), ref depth);
                            if (depth <= 0)
                            {
                                inSales = false;
                                depth = 0;
                            }
                        }
                        else
                        {
                            awaitingSalesBrace = true;
                        }
                    }
                    continue;
                }

                if (span.StartsWith("[\"id\"]"))
                {
                    var parsedId = TryReadQuotedValue(span.Slice(6));
                    if (!string.IsNullOrEmpty(parsedId) && IsAllAsciiDigits(parsedId.AsSpan()))
                    {
                        saleIds.Add(parsedId);
                    }
                }
                else if (depth == 1 && span.StartsWith("[\""))
                {
                    int endQuote = span.Slice(2).IndexOf('"');
                    if (endQuote != -1)
                    {
                        endQuote += 2;
                        var idPart = span.Slice(2, endQuote - 2);
                        if (IsAllAsciiDigits(idPart))
                        {
                            saleIds.Add(idPart.ToString());
                        }
                    }
                }

                CountBraces(span, ref depth);
                if (depth <= 0)
                {
                    inSales = false;
                    depth = 0;
                }

                if (saleIds.Count > maxIds)
                    throw new InvalidDataException($"FissalRelay file contains more than {maxIds:N0} sale IDs.");
            }

            return new List<string>(saleIds);
        }

        public static IReadOnlyList<FissalSaleRecord> ReadSalesByIds(
            string filePath,
            ISet<string> targetSaleIds,
            CancellationToken cancellationToken = default)
        {
            var records = new List<FissalSaleRecord>();
            if (targetSaleIds == null || targetSaleIds.Count == 0 || !File.Exists(filePath))
                return records;

            var guildNamesById = new Dictionary<int, string>(CanonicalGuildNames);
            var seenIds = new HashSet<string>(StringComparer.Ordinal);

            using var stream = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(stream);

            bool inSales = false;
            bool awaitingSalesBrace = false;
            int depth = 0;

            FissalSaleRecord? currentSale = null;
            string? pendingSaleKey = null;

            int lastContextGuildId = 0;
            string? line;

            while ((line = reader.ReadLine()) != null)
            {
                cancellationToken.ThrowIfCancellationRequested();
                var span = line.AsSpan().Trim();
                if (span.IsEmpty || span.StartsWith("--")) continue;

                if (!inSales)
                {
                    // Opportunistically learn guildId -> guildName mappings from categorySync/rosterSnapshots/knownTradingGuilds
                    if (span.StartsWith("[") && span.Length > 3 && char.IsAsciiDigit(span[1]))
                    {
                        int closeBracket = span.IndexOf(']');
                        if (closeBracket > 1 && int.TryParse(span.Slice(1, closeBracket - 1), NumberStyles.Integer, CultureInfo.InvariantCulture, out int numKey) && numKey > 0)
                        {
                            var rest = span.Slice(closeBracket + 1);
                            var directName = TryReadQuotedValue(rest);
                            if (!string.IsNullOrWhiteSpace(directName) && !guildNamesById.ContainsKey(numKey))
                            {
                                guildNamesById[numKey] = directName;
                            }
                            else
                            {
                                lastContextGuildId = numKey;
                            }
                        }
                    }
                    else if (span.StartsWith("[\"guildId\"]", StringComparison.Ordinal))
                    {
                        if (TryReadInt64Value(span.Slice(11), out long gid) && gid > 0 && gid <= int.MaxValue)
                            lastContextGuildId = (int)gid;
                    }
                    else if (span.StartsWith("[\"guildName\"]", StringComparison.Ordinal) && lastContextGuildId > 0)
                    {
                        var gName = TryReadQuotedValue(span.Slice(13));
                        if (!string.IsNullOrWhiteSpace(gName) && !guildNamesById.ContainsKey(lastContextGuildId))
                            guildNamesById[lastContextGuildId] = gName;
                    }

                    if (awaitingSalesBrace)
                    {
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            awaitingSalesBrace = false;
                            inSales = true;
                            depth = 0;
                            CountBraces(span.Slice(openIdx), ref depth);
                            if (depth <= 0)
                            {
                                inSales = false;
                                depth = 0;
                            }
                        }
                        else
                        {
                            awaitingSalesBrace = false;
                        }
                        continue;
                    }

                    if (span.Contains("[\"sales\"]", StringComparison.OrdinalIgnoreCase))
                    {
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            inSales = true;
                            depth = 0;
                            CountBraces(span.Slice(openIdx), ref depth);
                            if (depth <= 0)
                            {
                                inSales = false;
                                depth = 0;
                            }
                        }
                        else
                        {
                            awaitingSalesBrace = true;
                        }
                    }
                    continue;
                }

                // Inside ["sales"]
                if (depth == 1)
                {
                    if (pendingSaleKey != null && span.IndexOf('{') >= 0)
                    {
                        if (targetSaleIds.Contains(pendingSaleKey) && !seenIds.Contains(pendingSaleKey))
                        {
                            currentSale = new FissalSaleRecord { Id = pendingSaleKey };
                        }
                        pendingSaleKey = null;
                    }
                    else if (span.StartsWith("[\""))
                    {
                        int endQuote = span.Slice(2).IndexOf('"');
                        if (endQuote > 0)
                        {
                            var idSpan = span.Slice(2, endQuote);
                            if (IsAllAsciiDigits(idSpan))
                            {
                                var idStr = idSpan.ToString();
                                if (span.IndexOf('{') >= 0)
                                {
                                    if (targetSaleIds.Contains(idStr) && !seenIds.Contains(idStr))
                                    {
                                        currentSale = new FissalSaleRecord { Id = idStr };
                                    }
                                    pendingSaleKey = null;
                                }
                                else
                                {
                                    pendingSaleKey = idStr;
                                }
                            }
                        }
                    }
                }
                else if (currentSale != null && depth >= 2)
                {
                    ParseSaleField(span, currentSale);
                }

                int prevDepth = depth;
                CountBraces(span, ref depth);

                if (currentSale != null && prevDepth >= 2 && depth <= 1)
                {
                    if (currentSale.GuildId > 0 && !string.IsNullOrWhiteSpace(currentSale.GuildName) &&
                        !guildNamesById.ContainsKey(currentSale.GuildId))
                    {
                        guildNamesById[currentSale.GuildId] = currentSale.GuildName;
                    }
                    if (currentSale.Price > 0 && currentSale.Timestamp > 0 && seenIds.Add(currentSale.Id))
                    {
                        records.Add(currentSale);
                    }
                    currentSale = null;
                }

                if (depth <= 0)
                {
                    inSales = false;
                    depth = 0;
                    pendingSaleKey = null;
                    currentSale = null;
                }
            }

            foreach (var rec in records)
            {
                if (string.IsNullOrWhiteSpace(rec.GuildName) && rec.GuildId > 0 &&
                    guildNamesById.TryGetValue(rec.GuildId, out var resolvedName))
                {
                    rec.GuildName = resolvedName;
                }
            }

            return records;
        }

        /// <summary>
        /// Computes a deterministic SHA-256 digest of server-ingested non-sales/non-kiosk sections
        /// (bankDeposits, bids, bidRefunds, rosterSnapshots, autoRanks, autoWelcome, categorySync)
        /// so FileWatcherService can safely skip redundant multi-megabyte full-file uploads when
        /// only sales or ground kiosk observations changed.
        /// </summary>
        public static (bool HasStaffContent, string Digest) ComputeNonSalesSyncDigest(
            string filePath,
            CancellationToken cancellationToken = default)
        {
            if (!File.Exists(filePath)) return (false, string.Empty);

            using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            using var stream = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(stream);

            bool hasContent = false;
            string? activeSection = null;
            bool awaitingSectionBrace = false;
            int activeDepth = 0;

            bool skippingLarge = false;
            bool awaitingSkipBrace = false;
            int skipDepth = 0;

            string? line;
            while ((line = reader.ReadLine()) != null)
            {
                cancellationToken.ThrowIfCancellationRequested();
                var span = line.AsSpan().Trim();
                if (span.IsEmpty || span.StartsWith("--")) continue;

                if (skippingLarge)
                {
                    CountBraces(span, ref skipDepth);
                    if (skipDepth <= 0)
                    {
                        skippingLarge = false;
                        skipDepth = 0;
                    }
                    continue;
                }

                if (awaitingSkipBrace)
                {
                    int openIdx = span.IndexOf('{');
                    awaitingSkipBrace = false;
                    if (openIdx >= 0)
                    {
                        skipDepth = 0;
                        CountBraces(span.Slice(openIdx), ref skipDepth);
                        skippingLarge = skipDepth > 0;
                        continue;
                    }
                }

                if (activeSection != null)
                {
                    if (awaitingSectionBrace)
                    {
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            awaitingSectionBrace = false;
                            activeDepth = 0;
                            CountBraces(span.Slice(openIdx), ref activeDepth);
                            if (activeDepth <= 0)
                            {
                                activeSection = null;
                                activeDepth = 0;
                            }
                        }
                        else
                        {
                            awaitingSectionBrace = false;
                            activeSection = null;
                        }
                        continue;
                    }

                    // Ignore volatile zero-change updatedAt timestamp stamps inside categorySync
                    bool skipLine = activeSection == "categorySync" && span.StartsWith("[\"updatedAt\"]", StringComparison.Ordinal);
                    if (!skipLine)
                    {
                        hasContent = true;
                        var bytes = Encoding.UTF8.GetBytes(span.ToString());
                        hasher.AppendData(bytes);
                        hasher.AppendData(new byte[] { (byte)'\n' });
                    }

                    CountBraces(span, ref activeDepth);
                    if (activeDepth <= 0)
                    {
                        activeSection = null;
                        activeDepth = 0;
                    }
                    continue;
                }

                if (span.StartsWith("[\""))
                {
                    int endQuote = span.Slice(2).IndexOf('"');
                    if (endQuote > 0)
                    {
                        var key = span.Slice(2, endQuote).ToString();
                        if (SkippedLargeSections.Contains(key))
                        {
                            int openIdx = span.IndexOf('{');
                            if (openIdx >= 0)
                            {
                                skipDepth = 0;
                                CountBraces(span.Slice(openIdx), ref skipDepth);
                                skippingLarge = skipDepth > 0;
                            }
                            else if (span.IndexOf('=') >= 0)
                            {
                                awaitingSkipBrace = true;
                            }
                            continue;
                        }

                        if (NonSalesSyncSections.Contains(key))
                        {
                            var headerBytes = Encoding.UTF8.GetBytes($"\n##{key}\n");
                            hasher.AppendData(headerBytes);
                            int openIdx = span.IndexOf('{');
                            if (openIdx >= 0)
                            {
                                activeSection = key;
                                awaitingSectionBrace = false;
                                activeDepth = 0;
                                CountBraces(span.Slice(openIdx), ref activeDepth);
                                if (activeDepth <= 0)
                                {
                                    activeSection = null;
                                    activeDepth = 0;
                                }
                            }
                            else if (span.IndexOf('=') >= 0)
                            {
                                activeSection = key;
                                awaitingSectionBrace = true;
                            }
                        }
                    }
                }
            }

            if (!hasContent) return (false, string.Empty);
            return (true, Convert.ToHexString(hasher.GetHashAndReset()).ToLowerInvariant());
        }

        private static void ParseSaleField(ReadOnlySpan<char> span, FissalSaleRecord sale)
        {
            if (span.StartsWith("[\"timestamp\"]", StringComparison.Ordinal))
            {
                if (TryReadInt64Value(span.Slice(13), out long ts)) sale.Timestamp = ts;
            }
            else if (span.StartsWith("[\"guildId\"]", StringComparison.Ordinal))
            {
                if (TryReadInt64Value(span.Slice(11), out long gid) && gid >= 0 && gid <= int.MaxValue) sale.GuildId = (int)gid;
            }
            else if (span.StartsWith("[\"guildName\"]", StringComparison.Ordinal))
            {
                var val = TryReadQuotedValue(span.Slice(13));
                if (val != null) sale.GuildName = val;
            }
            else if (span.StartsWith("[\"seller\"]", StringComparison.Ordinal))
            {
                var val = TryReadQuotedValue(span.Slice(10));
                if (val != null) sale.Seller = val;
            }
            else if (span.StartsWith("[\"buyer\"]", StringComparison.Ordinal))
            {
                var val = TryReadQuotedValue(span.Slice(9));
                if (val != null) sale.Buyer = val;
            }
            else if (span.StartsWith("[\"itemLink\"]", StringComparison.Ordinal))
            {
                var val = TryReadQuotedValue(span.Slice(12));
                if (val != null) sale.ItemLink = val;
            }
            else if (span.StartsWith("[\"price\"]", StringComparison.Ordinal))
            {
                if (TryReadInt64Value(span.Slice(9), out long price)) sale.Price = price;
            }
            else if (span.StartsWith("[\"quant\"]", StringComparison.Ordinal))
            {
                if (TryReadInt64Value(span.Slice(9), out long quant) && quant >= 1 && quant <= int.MaxValue) sale.Quant = (int)quant;
            }
            else if (span.StartsWith("[\"wasKiosk\"]", StringComparison.Ordinal))
            {
                var rest = span.Slice(12);
                int eq = rest.IndexOf('=');
                if (eq >= 0)
                {
                    var valSpan = rest.Slice(eq + 1).Trim().TrimEnd(',');
                    sale.WasKiosk = valSpan.Equals("true", StringComparison.OrdinalIgnoreCase);
                }
            }
            else if (span.StartsWith("[\"id\"]", StringComparison.Ordinal))
            {
                var val = TryReadQuotedValue(span.Slice(6));
                if (!string.IsNullOrEmpty(val) && IsAllAsciiDigits(val.AsSpan())) sale.Id = val;
            }
        }

        private static bool IsAllAsciiDigits(ReadOnlySpan<char> span)
        {
            if (span.IsEmpty) return false;
            for (int i = 0; i < span.Length; i++)
            {
                if (!char.IsAsciiDigit(span[i])) return false;
            }
            return true;
        }

        private static string? TryReadQuotedValue(ReadOnlySpan<char> span)
        {
            int startQuote = span.IndexOf('"');
            if (startQuote < 0) return null;

            var sb = new StringBuilder();
            for (int i = startQuote + 1; i < span.Length; i++)
            {
                char c = span[i];
                if (c == '\\' && i + 1 < span.Length)
                {
                    i++;
                    char next = span[i];
                    sb.Append(next switch
                    {
                        'n' => '\n',
                        'r' => '\r',
                        't' => '\t',
                        '"' => '"',
                        '\\' => '\\',
                        _ => next
                    });
                    continue;
                }
                if (c == '"')
                {
                    return sb.ToString();
                }
                sb.Append(c);
            }
            return null;
        }

        private static bool TryReadInt64Value(ReadOnlySpan<char> span, out long result)
        {
            result = 0;
            int eq = span.IndexOf('=');
            if (eq < 0) return false;
            var valSpan = span.Slice(eq + 1).Trim();
            int end = 0;
            while (end < valSpan.Length && (char.IsAsciiDigit(valSpan[end]) || (end == 0 && valSpan[end] == '-')))
            {
                end++;
            }
            if (end == 0) return false;
            return long.TryParse(valSpan.Slice(0, end), NumberStyles.Integer, CultureInfo.InvariantCulture, out result);
        }

        private static void CountBraces(ReadOnlySpan<char> span, ref int depth)
        {
            for (int i = 0; i < span.Length; i++)
            {
                char c = span[i];
                if (c == '"')
                {
                    i++;
                    while (i < span.Length)
                    {
                        if (span[i] == '\\') { i += 2; continue; }
                        if (span[i] == '"') break;
                        i++;
                    }
                    continue;
                }
                if (c == '{') depth++;
                else if (c == '}')
                {
                    depth--;
                    if (depth <= 0) return;
                }
            }
        }
    }
}
