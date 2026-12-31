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

    public sealed class FissalSyncMetadata
    {
        public IReadOnlyList<KioskObservation> Kiosks { get; init; } = Array.Empty<KioskObservation>();
        public IReadOnlyDictionary<int, string> KnownGuilds { get; init; } = new Dictionary<int, string>();
        public IReadOnlyList<PostFlipVacancyRecord> PostFlipVacancies { get; init; } = Array.Empty<PostFlipVacancyRecord>();
        public IReadOnlyList<string> SaleIds { get; init; } = Array.Empty<string>();
        public bool HasStaffContent { get; init; }
        public string StaffDigest { get; init; } = string.Empty;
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
            "rosterEvents",
            "memberJoinDates",
            "bidTemplates",
            "bidTemplateDeleted",
            "autoRanks",
            "autoWelcome",
            "categorySync",
            "navCorridors",
            "kioskWorldCoords",
        };

        private static readonly HashSet<string> SkippedSalesScanSections = new(StringComparer.Ordinal)
        {
            "sales",
            "kiosks",
            "kioskWorldCoords",
            "navCorridors",
            "postFlipVacancies",
            "knownTradingGuilds",
            "bidTrail",
            "speedrun",
            "audit",
        };

        private static readonly HashSet<string> SkippedDigestSections = new(StringComparer.Ordinal)
        {
            "sales",
            "kiosks",
            "postFlipVacancies",
            "knownTradingGuilds",
            "bidTrail",
            "speedrun",
            "audit",
        };

        private static readonly HashSet<string> MetadataParentKeys = new(StringComparer.Ordinal)
        {
            "audit",
            "domains",
            "categorySync",
        };

        public static bool IsFissalRelayFile(string fileName)
        {
            return string.Equals(fileName, "FissalRelay.lua", StringComparison.OrdinalIgnoreCase);
        }

        private static bool IsValidSaleId(string? id)
        {
            if (string.IsNullOrEmpty(id) || id.Length > 20) return false;
            for (int i = 0; i < id.Length; i++)
            {
                if (!char.IsAsciiDigit(id[i])) return false;
            }
            return true;
        }

        public static IReadOnlyList<string> ReadSaleIds(string filePath, int maxIds = 500_000, CancellationToken cancellationToken = default)
        {
            var saleIds = new HashSet<string>(StringComparer.Ordinal);
            if (!File.Exists(filePath)) return new List<string>();

            using var tok = new LuaSavedVarsTokenizer(filePath, cancellationToken);
            var pathStack = new Stack<string>();
            tok.NextToken();

            while (tok.CurrentKind != LuaTokenKind.Eof)
            {
                if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                {
                    pathStack.Push(string.Empty);
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.RightBrace)
                {
                    if (pathStack.Count > 0) pathStack.Pop();
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier)
                {
                    if (tok.TryReadEntryKeyAndEquals(out var key, out var isNumKey))
                    {
                        if (!isNumKey && tok.CurrentKind == LuaTokenKind.LeftBrace)
                        {
                            if (string.Equals(key, "sales", StringComparison.Ordinal) && !IsInsideMetadataParent(pathStack))
                            {
                                ReadSaleIdsFromSalesTable(tok, saleIds, maxIds, cancellationToken);
                                tok.NextToken();
                                continue;
                            }
                            if (SkippedSalesScanSections.Contains(key) && !string.Equals(key, "sales", StringComparison.Ordinal))
                            {
                                tok.SkipTableBody();
                                tok.NextToken();
                                continue;
                            }
                            pathStack.Push(key);
                            tok.NextToken();
                            continue;
                        }
                        tok.SkipValue();
                    }
                }
                tok.NextToken();
            }

            return new List<string>(saleIds);
        }

        private static bool IsInsideMetadataParent(Stack<string> pathStack)
        {
            foreach (var p in pathStack)
            {
                if (MetadataParentKeys.Contains(p)) return true;
            }
            return false;
        }

        private static void ReadSaleIdsFromSalesTable(
            LuaSavedVarsTokenizer tok,
            HashSet<string> saleIds,
            int maxIds,
            CancellationToken ct)
        {
            // tok is positioned at '{' of ["sales"]
            tok.NextToken();
            while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
            {
                ct.ThrowIfCancellationRequested();
                if (tok.CurrentKind == LuaTokenKind.Comma)
                {
                    tok.NextToken();
                    continue;
                }
                if ((tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier) &&
                    tok.TryReadEntryKeyAndEquals(out var outerKey, out _))
                {
                    if (IsValidSaleId(outerKey))
                    {
                        saleIds.Add(outerKey);
                    }
                    if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                    {
                        // Also check legacy inner ["id"] field in case outer key differs or isn't numeric
                        ReadInnerSaleIdIfPresent(tok, saleIds);
                    }
                    else
                    {
                        tok.SkipValue();
                    }
                    if (saleIds.Count > maxIds)
                        throw new InvalidDataException($"FissalRelay file contains more than {maxIds:N0} sale IDs.");
                }
                tok.NextToken();
            }
        }

        private static void ReadInnerSaleIdIfPresent(LuaSavedVarsTokenizer tok, HashSet<string> saleIds)
        {
            tok.NextToken();
            while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
            {
                if (tok.CurrentKind == LuaTokenKind.Comma)
                {
                    tok.NextToken();
                    continue;
                }
                if ((tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier) &&
                    tok.TryReadEntryKeyAndEquals(out var fKey, out _))
                {
                    if (string.Equals(fKey, "id", StringComparison.Ordinal) &&
                        (tok.CurrentKind == LuaTokenKind.String || tok.CurrentKind == LuaTokenKind.Number) &&
                        IsValidSaleId(tok.CurrentText))
                    {
                        saleIds.Add(tok.CurrentText);
                    }
                    else
                    {
                        tok.SkipValue();
                    }
                }
                tok.NextToken();
            }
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

            using var tok = new LuaSavedVarsTokenizer(filePath, cancellationToken);
            var pathStack = new Stack<string>();
            tok.NextToken();

            while (tok.CurrentKind != LuaTokenKind.Eof)
            {
                if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                {
                    pathStack.Push(string.Empty);
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.RightBrace)
                {
                    if (pathStack.Count > 0) pathStack.Pop();
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier)
                {
                    if (tok.TryReadEntryKeyAndEquals(out var key, out var isNumKey))
                    {
                        if (!isNumKey && tok.CurrentKind == LuaTokenKind.LeftBrace)
                        {
                            if (string.Equals(key, "sales", StringComparison.Ordinal) && !IsInsideMetadataParent(pathStack))
                            {
                                ReadSalesTableByIds(tok, targetSaleIds, seenIds, guildNamesById, records, cancellationToken);
                                tok.NextToken();
                                continue;
                            }
                            if (string.Equals(key, "knownTradingGuilds", StringComparison.Ordinal) && !IsInsideMetadataParent(pathStack))
                            {
                                HarvestKnownTradingGuilds(tok, guildNamesById);
                                tok.NextToken();
                                continue;
                            }
                            if ((string.Equals(key, "categorySync", StringComparison.Ordinal) ||
                                string.Equals(key, "rosterSnapshots", StringComparison.Ordinal)) && !IsInsideMetadataParent(pathStack))
                            {
                                HarvestGuildNamesFromGuildMap(tok, guildNamesById);
                                tok.NextToken();
                                continue;
                            }
                            if (SkippedSalesScanSections.Contains(key))
                            {
                                tok.SkipTableBody();
                                tok.NextToken();
                                continue;
                            }
                            pathStack.Push(key);
                            tok.NextToken();
                            continue;
                        }
                        tok.SkipValue();
                    }
                }
                tok.NextToken();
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

        private static void HarvestKnownTradingGuilds(LuaSavedVarsTokenizer tok, Dictionary<int, string> guildNamesById)
        {
            tok.NextToken();
            while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
            {
                if (tok.CurrentKind == LuaTokenKind.Comma)
                {
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.LeftBracket &&
                    tok.TryReadEntryKeyAndEquals(out var key, out var isNumKey))
                {
                    if (isNumKey && int.TryParse(key, NumberStyles.Integer, CultureInfo.InvariantCulture, out int gid) && gid > 0)
                    {
                        if (tok.CurrentKind == LuaTokenKind.String && !string.IsNullOrWhiteSpace(tok.CurrentText) &&
                            !guildNamesById.ContainsKey(gid))
                        {
                            guildNamesById[gid] = tok.CurrentText;
                        }
                        else
                        {
                            tok.SkipValue();
                        }
                    }
                    else
                    {
                        tok.SkipValue();
                    }
                }
                tok.NextToken();
            }
        }

        private static void HarvestGuildNamesFromGuildMap(LuaSavedVarsTokenizer tok, Dictionary<int, string> guildNamesById)
        {
            tok.NextToken();
            while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
            {
                if (tok.CurrentKind == LuaTokenKind.Comma)
                {
                    tok.NextToken();
                    continue;
                }
                if ((tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier) &&
                    tok.TryReadEntryKeyAndEquals(out var key, out var isNumKey))
                {
                    if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                    {
                        int ctxGid = (isNumKey && int.TryParse(key, NumberStyles.Integer, CultureInfo.InvariantCulture, out int parsed) && parsed > 0)
                            ? parsed
                            : 0;
                        string? ctxName = null;
                        tok.NextToken();
                        while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
                        {
                            if (tok.CurrentKind == LuaTokenKind.Comma)
                            {
                                tok.NextToken();
                                continue;
                            }
                            if ((tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier) &&
                                tok.TryReadEntryKeyAndEquals(out var fKey, out _))
                            {
                                if (string.Equals(fKey, "guildId", StringComparison.Ordinal) &&
                                    tok.CurrentKind == LuaTokenKind.Number &&
                                    int.TryParse(tok.CurrentText, NumberStyles.Integer, CultureInfo.InvariantCulture, out int fgid) && fgid > 0)
                                {
                                    ctxGid = fgid;
                                }
                                else if (string.Equals(fKey, "guildName", StringComparison.Ordinal) &&
                                         tok.CurrentKind == LuaTokenKind.String &&
                                         !string.IsNullOrWhiteSpace(tok.CurrentText))
                                {
                                    ctxName = tok.CurrentText;
                                }
                                else
                                {
                                    tok.SkipValue();
                                }
                            }
                            tok.NextToken();
                        }
                        if (ctxGid > 0 && !string.IsNullOrWhiteSpace(ctxName) && !guildNamesById.ContainsKey(ctxGid))
                        {
                            guildNamesById[ctxGid] = ctxName;
                        }
                    }
                    else
                    {
                        tok.SkipValue();
                    }
                }
                tok.NextToken();
            }
        }

        private static void ReadSalesTableByIds(
            LuaSavedVarsTokenizer tok,
            ISet<string> targetSaleIds,
            HashSet<string> seenIds,
            Dictionary<int, string> guildNamesById,
            List<FissalSaleRecord> records,
            CancellationToken ct)
        {
            tok.NextToken();
            while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
            {
                ct.ThrowIfCancellationRequested();
                if (tok.CurrentKind == LuaTokenKind.Comma)
                {
                    tok.NextToken();
                    continue;
                }
                if ((tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier) &&
                    tok.TryReadEntryKeyAndEquals(out var outerKey, out _))
                {
                    if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                    {
                        if (IsValidSaleId(outerKey) && targetSaleIds.Contains(outerKey) && !seenIds.Contains(outerKey))
                        {
                            var sale = ReadSingleSaleRecord(tok, outerKey);
                            if (sale.GuildId > 0 && !string.IsNullOrWhiteSpace(sale.GuildName) &&
                                !guildNamesById.ContainsKey(sale.GuildId))
                            {
                                guildNamesById[sale.GuildId] = sale.GuildName;
                            }
                            if (IsValidSaleId(sale.Id) && sale.Price > 0 && sale.Timestamp > 0 && seenIds.Add(sale.Id))
                            {
                                records.Add(sale);
                            }
                        }
                        else
                        {
                            tok.SkipTableBody();
                        }
                    }
                    else
                    {
                        tok.SkipValue();
                    }
                }
                tok.NextToken();
            }
        }

        private static FissalSaleRecord ReadSingleSaleRecord(LuaSavedVarsTokenizer tok, string outerId)
        {
            var sale = new FissalSaleRecord { Id = outerId };
            tok.NextToken();
            while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
            {
                if (tok.CurrentKind == LuaTokenKind.Comma)
                {
                    tok.NextToken();
                    continue;
                }
                if ((tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier) &&
                    tok.TryReadEntryKeyAndEquals(out var fKey, out _))
                {
                    switch (fKey)
                    {
                        case "id":
                            if ((tok.CurrentKind == LuaTokenKind.String || tok.CurrentKind == LuaTokenKind.Number) && IsValidSaleId(tok.CurrentText))
                                sale.Id = tok.CurrentText;
                            break;
                        case "timestamp":
                            if (tok.CurrentKind == LuaTokenKind.Number && TryParseInt64(tok.CurrentText, out long ts))
                                sale.Timestamp = ts;
                            break;
                        case "guildId":
                            if (tok.CurrentKind == LuaTokenKind.Number && TryParseInt64(tok.CurrentText, out long gid) && gid >= 0 && gid <= int.MaxValue)
                                sale.GuildId = (int)gid;
                            break;
                        case "guildName":
                            if (tok.CurrentKind == LuaTokenKind.String) sale.GuildName = tok.CurrentText;
                            break;
                        case "seller":
                            if (tok.CurrentKind == LuaTokenKind.String) sale.Seller = tok.CurrentText;
                            break;
                        case "buyer":
                            if (tok.CurrentKind == LuaTokenKind.String) sale.Buyer = tok.CurrentText;
                            break;
                        case "itemLink":
                            if (tok.CurrentKind == LuaTokenKind.String) sale.ItemLink = tok.CurrentText;
                            break;
                        case "price":
                            if (tok.CurrentKind == LuaTokenKind.Number && TryParseInt64(tok.CurrentText, out long price))
                                sale.Price = price;
                            break;
                        case "quant":
                            if (tok.CurrentKind == LuaTokenKind.Number && TryParseInt64(tok.CurrentText, out long qty) && qty >= 1 && qty <= int.MaxValue)
                                sale.Quant = (int)qty;
                            break;
                        case "wasKiosk":
                            if (tok.CurrentKind == LuaTokenKind.Identifier)
                                sale.WasKiosk = string.Equals(tok.CurrentText, "true", StringComparison.OrdinalIgnoreCase);
                            break;
                        default:
                            tok.SkipValue();
                            break;
                    }
                }
                tok.NextToken();
            }
            return sale;
        }

        /// <summary>
        /// Reads kiosks, known trading guilds, post-flip vacancies, sale IDs, and the deterministic
        /// non-sales sync digest in a single streaming pass over <paramref name="filePath"/>.
        /// </summary>
        public static FissalSyncMetadata ScanSyncMetadata(
            string filePath,
            int maxSaleIds = 500_000,
            CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            if (!File.Exists(filePath))
                return new FissalSyncMetadata();

            var byTrader = new Dictionary<string, KioskObservation>(StringComparer.OrdinalIgnoreCase);
            var byVacancyKey = new Dictionary<string, PostFlipVacancyRecord>(StringComparer.OrdinalIgnoreCase);
            var guilds = new Dictionary<int, string>();
            var saleIds = new HashSet<string>(StringComparer.Ordinal);
            var fields = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var pathStack = new Stack<string>();
            var hasherBuf = new StringBuilder(256);
            bool hasStaffContent = false;

            using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            using var tok = new LuaSavedVarsTokenizer(filePath, cancellationToken);
            tok.NextToken();

            while (tok.CurrentKind != LuaTokenKind.Eof)
            {
                if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                {
                    pathStack.Push(string.Empty);
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.RightBrace)
                {
                    if (pathStack.Count > 0) pathStack.Pop();
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier)
                {
                    if (tok.TryReadEntryKeyAndEquals(out var key, out var isNumKey))
                    {
                        if (!isNumKey && tok.CurrentKind == LuaTokenKind.LeftBrace)
                        {
                            if (string.Equals(key, "kiosks", StringComparison.OrdinalIgnoreCase) && !IsInsideMetadataParent(pathStack))
                            {
                                LuaStreamingReader.ParseKiosksTable(tok, fields, byTrader);
                                tok.NextToken();
                                continue;
                            }
                            if (string.Equals(key, "postFlipVacancies", StringComparison.OrdinalIgnoreCase) && !IsInsideMetadataParent(pathStack))
                            {
                                LuaStreamingReader.ParseVacanciesTable(tok, fields, byVacancyKey);
                                tok.NextToken();
                                continue;
                            }
                            if (string.Equals(key, "knownTradingGuilds", StringComparison.OrdinalIgnoreCase) && !IsInsideMetadataParent(pathStack))
                            {
                                LuaStreamingReader.ParseKnownGuildsTable(tok, guilds);
                                tok.NextToken();
                                continue;
                            }
                            if (string.Equals(key, "sales", StringComparison.Ordinal) && !IsInsideMetadataParent(pathStack))
                            {
                                ReadSaleIdsFromSalesTable(tok, saleIds, maxSaleIds, cancellationToken);
                                tok.NextToken();
                                continue;
                            }
                            if (NonSalesSyncSections.Contains(key) && !IsInsideMetadataParent(pathStack))
                            {
                                bool isCategorySync = string.Equals(key, "categorySync", StringComparison.Ordinal);
                                AppendUtf8(hasher, $"\n##{key}\n");
                                if (HashTableCanonical(tok, hasher, hasherBuf, isCategorySync, cancellationToken))
                                {
                                    hasStaffContent = true;
                                }
                                tok.NextToken();
                                continue;
                            }
                            if (SkippedDigestSections.Contains(key))
                            {
                                tok.SkipTableBody();
                                tok.NextToken();
                                continue;
                            }
                            pathStack.Push(key);
                            tok.NextToken();
                            continue;
                        }
                        tok.SkipValue();
                    }
                }
                tok.NextToken();
            }

            string digest = hasStaffContent
                ? Convert.ToHexString(hasher.GetHashAndReset()).ToLowerInvariant()
                : string.Empty;

            return new FissalSyncMetadata
            {
                Kiosks = new List<KioskObservation>(byTrader.Values),
                KnownGuilds = guilds,
                PostFlipVacancies = new List<PostFlipVacancyRecord>(byVacancyKey.Values),
                SaleIds = new List<string>(saleIds),
                HasStaffContent = hasStaffContent,
                StaffDigest = digest,
            };
        }

        /// <summary>
        /// Computes a deterministic SHA-256 digest of server-ingested non-sales/non-kiosk sections
        /// (bankDeposits, bids, bidRefunds, rosterSnapshots, rosterEvents, memberJoinDates,
        /// bidTemplates, bidTemplateDeleted, autoRanks, autoWelcome, categorySync, navCorridors,
        /// kioskWorldCoords) across ESO Live single-line minified, Allman multi-line, K&amp;R, and
        /// inline table formats.
        /// </summary>
        public static (bool HasStaffContent, string Digest) ComputeNonSalesSyncDigest(
            string filePath,
            CancellationToken cancellationToken = default)
        {
            if (!File.Exists(filePath)) return (false, string.Empty);

            using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            using var tok = new LuaSavedVarsTokenizer(filePath, cancellationToken);
            var hasherBuf = new StringBuilder(256);
            var pathStack = new Stack<string>();
            bool hasContent = false;
            tok.NextToken();

            while (tok.CurrentKind != LuaTokenKind.Eof)
            {
                if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                {
                    pathStack.Push(string.Empty);
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.RightBrace)
                {
                    if (pathStack.Count > 0) pathStack.Pop();
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier)
                {
                    if (tok.TryReadEntryKeyAndEquals(out var key, out var isNumKey))
                    {
                        if (!isNumKey && tok.CurrentKind == LuaTokenKind.LeftBrace)
                        {
                            if (NonSalesSyncSections.Contains(key) && !IsInsideMetadataParent(pathStack))
                            {
                                bool isCategorySync = string.Equals(key, "categorySync", StringComparison.Ordinal);
                                AppendUtf8(hasher, $"\n##{key}\n");
                                if (HashTableCanonical(tok, hasher, hasherBuf, isCategorySync, cancellationToken))
                                {
                                    hasContent = true;
                                }
                                tok.NextToken();
                                continue;
                            }
                            if (SkippedDigestSections.Contains(key))
                            {
                                tok.SkipTableBody();
                                tok.NextToken();
                                continue;
                            }
                            pathStack.Push(key);
                            tok.NextToken();
                            continue;
                        }
                        tok.SkipValue();
                    }
                }
                tok.NextToken();
            }

            if (!hasContent) return (false, string.Empty);
            return (true, Convert.ToHexString(hasher.GetHashAndReset()).ToLowerInvariant());
        }

        private static bool HashTableCanonical(
            LuaSavedVarsTokenizer tok,
            IncrementalHash hasher,
            StringBuilder scratch,
            bool skipCategoryUpdatedAt,
            CancellationToken ct)
        {
            bool anyEntry = false;
            int depth = 1;
            tok.NextToken();

            while (tok.CurrentKind != LuaTokenKind.Eof && depth > 0)
            {
                ct.ThrowIfCancellationRequested();
                if (tok.CurrentKind == LuaTokenKind.RightBrace)
                {
                    depth--;
                    if (depth == 0) break; // Leave CurrentKind on matching RightBrace for caller
                    AppendUtf8(hasher, "}");
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.Comma)
                {
                    tok.NextToken();
                    continue;
                }
                if (skipCategoryUpdatedAt && (tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier))
                {
                    if (tok.TryReadEntryKeyAndEquals(out var k, out var isNum))
                    {
                        if (!isNum && string.Equals(k, "updatedAt", StringComparison.Ordinal) &&
                            tok.CurrentKind != LuaTokenKind.LeftBrace)
                        {
                            if (tok.CurrentKind == LuaTokenKind.RightBrace)
                            {
                                depth--;
                                if (depth == 0) break;
                                AppendUtf8(hasher, "}");
                                tok.NextToken();
                                continue;
                            }
                            tok.SkipValue();
                            tok.NextToken();
                            continue;
                        }
                        anyEntry = true;
                        scratch.Clear();
                        scratch.Append(isNum ? $"[{k}]=" : $"[\"{k}\"]=");
                        AppendUtf8(hasher, scratch.ToString());
                        if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                        {
                            AppendUtf8(hasher, "{");
                            depth++;
                        }
                        else if (tok.CurrentKind == LuaTokenKind.RightBrace)
                        {
                            depth--;
                            if (depth == 0) break;
                            AppendUtf8(hasher, "}");
                        }
                        else
                        {
                            AppendUtf8(hasher, tok.CurrentKind == LuaTokenKind.String ? $"\"{tok.CurrentText}\";" : $"{tok.CurrentText};");
                        }
                        tok.NextToken();
                        continue;
                    }
                }

                if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                {
                    anyEntry = true;
                    depth++;
                    AppendUtf8(hasher, "{");
                }
                else if (tok.CurrentKind == LuaTokenKind.RightBrace)
                {
                    depth--;
                    if (depth == 0) break;
                    AppendUtf8(hasher, "}");
                }
                else
                {
                    anyEntry = true;
                    scratch.Clear();
                    scratch.Append((int)tok.CurrentKind).Append(':').Append(tok.CurrentText).Append(';');
                    AppendUtf8(hasher, scratch.ToString());
                }
                tok.NextToken();
            }

            return anyEntry;
        }

        private static void AppendUtf8(IncrementalHash hasher, string text)
        {
            var bytes = Encoding.UTF8.GetBytes(text);
            hasher.AppendData(bytes);
        }

        private static bool TryParseInt64(string text, out long value)
        {
            if (long.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out value))
                return true;
            if (double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out double d) &&
                d >= long.MinValue && d <= long.MaxValue && Math.Abs(d - Math.Truncate(d)) < 0.0001)
            {
                value = (long)Math.Truncate(d);
                return true;
            }
            value = 0;
            return false;
        }
    }
}
