using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace RedfurSync;

/// <summary>
/// High-performance, streaming Lua table reader for ESO SavedVariables files.
/// Scans table hierarchies line-by-line with a 32 KB char buffer (64 KB, below LOH threshold)
/// without loading 50–100 MB files into memory. Supports both K&amp;R (["kiosks"] = {),
/// ESO native Allman multi-line (["kiosks"] =\n{), and inline single-line table entries.
/// </summary>
public static class LuaStreamingReader
{
    private const int BufferSize = 32 * 1024;

    /// <summary>
    /// Stream-reads kiosk observations from a SavedVariables file across all account profiles.
    /// </summary>
    public static List<KioskObservation> ReadKioskObservations(string filePath)
    {
        var (kiosks, _, _) = ReadFileCore(filePath, wantKiosks: true, wantKnownGuilds: false, wantVacancies: false);
        return kiosks;
    }

    /// <summary>
    /// Stream-reads knownTradingGuilds ([guildId] = "Guild Name") from a SavedVariables file.
    /// </summary>
    public static Dictionary<int, string> ReadKnownTradingGuilds(string filePath)
    {
        var (_, guilds, _) = ReadFileCore(filePath, wantKiosks: false, wantKnownGuilds: true, wantVacancies: false);
        return guilds;
    }

    /// <summary>
    /// Single-pass stream reader that extracts both kiosk observations and knownTradingGuilds in one sequential file scan.
    /// </summary>
    public static (List<KioskObservation> Kiosks, Dictionary<int, string> KnownGuilds) ReadKiosksAndKnownGuilds(string filePath)
    {
        var (kiosks, guilds, _) = ReadFileCore(filePath, wantKiosks: true, wantKnownGuilds: true, wantVacancies: false);
        return (kiosks, guilds);
    }

    /// <summary>
    /// Single-pass stream reader that extracts kiosk observations, knownTradingGuilds, and postFlipVacancies.
    /// </summary>
    public static (List<KioskObservation> Kiosks, Dictionary<int, string> KnownGuilds, List<PostFlipVacancyRecord> PostFlipVacancies) ReadKiosksKnownGuildsAndVacancies(string filePath)
    {
        return ReadFileCore(filePath, wantKiosks: true, wantKnownGuilds: true, wantVacancies: true);
    }

    private static (List<KioskObservation> Kiosks, Dictionary<int, string> KnownGuilds, List<PostFlipVacancyRecord> PostFlipVacancies) ReadFileCore(
        string filePath, bool wantKiosks, bool wantKnownGuilds, bool wantVacancies)
    {
        var byTrader = new Dictionary<string, KioskObservation>(StringComparer.OrdinalIgnoreCase);
        var byVacancyKey = new Dictionary<string, PostFlipVacancyRecord>(StringComparer.OrdinalIgnoreCase);
        var guilds = new Dictionary<int, string>();
        if (!File.Exists(filePath)) return (new List<KioskObservation>(), guilds, new List<PostFlipVacancyRecord>());

        try
        {
            using var fileStream = new FileStream(
                filePath,
                FileMode.Open,
                FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete,
                BufferSize,
                FileOptions.SequentialScan);

            using var reader = new StreamReader(fileStream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true, BufferSize);

            string? line;
            bool inKiosks = false;
            bool awaitingKiosksBrace = false;
            bool inVacancies = false;
            bool awaitingVacanciesBrace = false;
            bool inKnownGuilds = false;
            bool awaitingKnownBrace = false;
            int depth = 0;
            string pendingTraderKey = "";
            string currentTraderKey = "";
            Dictionary<string, string> currentFields = new(StringComparer.OrdinalIgnoreCase);

            while ((line = reader.ReadLine()) != null)
            {
                var span = StripTrailingLineComment(line.AsSpan()).Trim();
                if (span.IsEmpty) continue;

                if (!inKiosks && !inKnownGuilds && !inVacancies)
                {
                    if (awaitingKiosksBrace)
                    {
                        awaitingKiosksBrace = false;
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            inKiosks = true;
                            depth = 0;
                            pendingTraderKey = "";
                            currentTraderKey = "";
                            ProcessKioskLine(span.Slice(openIdx), ref inKiosks, ref depth, ref pendingTraderKey, ref currentTraderKey, currentFields, byTrader);
                        }
                        continue;
                    }

                    if (awaitingVacanciesBrace)
                    {
                        awaitingVacanciesBrace = false;
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            inVacancies = true;
                            depth = 0;
                            pendingTraderKey = "";
                            currentTraderKey = "";
                            ProcessVacancyLine(span.Slice(openIdx), ref inVacancies, ref depth, ref pendingTraderKey, ref currentTraderKey, currentFields, byVacancyKey);
                        }
                        continue;
                    }

                    if (awaitingKnownBrace)
                    {
                        awaitingKnownBrace = false;
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            inKnownGuilds = true;
                            depth = 0;
                            CountBracesOnLine(span.Slice(openIdx), ref depth);
                            if (depth <= 0) { inKnownGuilds = false; depth = 0; }
                        }
                        continue;
                    }

                    if (wantKiosks && span.Contains("[\"kiosks\"]", StringComparison.OrdinalIgnoreCase))
                    {
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            inKiosks = true;
                            depth = 0;
                            pendingTraderKey = "";
                            currentTraderKey = "";
                            ProcessKioskLine(span.Slice(openIdx), ref inKiosks, ref depth, ref pendingTraderKey, ref currentTraderKey, currentFields, byTrader);
                        }
                        else
                        {
                            awaitingKiosksBrace = true;
                        }
                    }
                    else if (wantVacancies && span.Contains("[\"postFlipVacancies\"]", StringComparison.OrdinalIgnoreCase))
                    {
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            inVacancies = true;
                            depth = 0;
                            pendingTraderKey = "";
                            currentTraderKey = "";
                            ProcessVacancyLine(span.Slice(openIdx), ref inVacancies, ref depth, ref pendingTraderKey, ref currentTraderKey, currentFields, byVacancyKey);
                        }
                        else
                        {
                            awaitingVacanciesBrace = true;
                        }
                    }
                    else if (wantKnownGuilds && span.Contains("[\"knownTradingGuilds\"]", StringComparison.OrdinalIgnoreCase))
                    {
                        int openIdx = span.IndexOf('{');
                        if (openIdx >= 0)
                        {
                            inKnownGuilds = true;
                            depth = 0;
                            CountBracesOnLine(span.Slice(openIdx), ref depth);
                            if (depth <= 0) { inKnownGuilds = false; depth = 0; }
                        }
                        else
                        {
                            awaitingKnownBrace = true;
                        }
                    }
                    continue;
                }

                if (inKiosks)
                {
                    ProcessKioskLine(span, ref inKiosks, ref depth, ref pendingTraderKey, ref currentTraderKey, currentFields, byTrader);
                }
                else if (inVacancies)
                {
                    ProcessVacancyLine(span, ref inVacancies, ref depth, ref pendingTraderKey, ref currentTraderKey, currentFields, byVacancyKey);
                }
                else if (inKnownGuilds)
                {
                    if (depth == 1 && span.StartsWith("[") && !span.StartsWith("[\""))
                    {
                        int closeBracket = span.IndexOf(']');
                        if (closeBracket > 1 && int.TryParse(span.Slice(1, closeBracket - 1), out int guildId) && guildId > 0)
                        {
                            var afterBracket = span.Slice(closeBracket + 1);
                            int eqIdx = afterBracket.IndexOf('=');
                            if (eqIdx >= 0)
                            {
                                var valSpan = afterBracket.Slice(eqIdx + 1).Trim();
                                if (valSpan.EndsWith(",")) valSpan = valSpan.Slice(0, valSpan.Length - 1).Trim();
                                if (TryReadLuaQuotedString(valSpan, out var gName) && !string.IsNullOrWhiteSpace(gName))
                                {
                                    guilds[guildId] = gName;
                                }
                            }
                        }
                    }

                    CountBracesOnLine(span, ref depth);
                    if (depth <= 0)
                    {
                        inKnownGuilds = false;
                        depth = 0;
                    }
                }
            }
        }
        catch (Exception ex)
        {
            System.Diagnostics.Debug.WriteLine($"[LuaStreamingReader] Error reading {filePath}: {ex.Message}");
        }

        return (new List<KioskObservation>(byTrader.Values), guilds, new List<PostFlipVacancyRecord>(byVacancyKey.Values));
    }

    private static void ProcessKioskLine(
        ReadOnlySpan<char> span,
        ref bool inKiosks,
        ref int depth,
        ref string pendingTraderKey,
        ref string currentTraderKey,
        Dictionary<string, string> currentFields,
        Dictionary<string, KioskObservation> byTrader)
    {
        if (depth == 1)
        {
            var keyOnLine = ExtractBracketKey(span);
            if (!string.IsNullOrEmpty(keyOnLine))
            {
                pendingTraderKey = keyOnLine;
            }
        }

        int depthBeforeLine = depth;
        int entryBodyStart = -1;

        for (int i = 0; i < span.Length; i++)
        {
            char c = span[i];
            if (c == '"')
            {
                i = SkipLuaQuotedString(span, i);
                continue;
            }

            if (c == '{')
            {
                depth++;
                if (depth == 2)
                {
                    var inlineKey = ExtractBracketKey(span.Slice(0, i));
                    currentTraderKey = !string.IsNullOrEmpty(inlineKey) ? inlineKey : pendingTraderKey;
                    pendingTraderKey = "";
                    currentFields.Clear();
                    entryBodyStart = i + 1;
                }
            }
            else if (c == '}')
            {
                if (depth == 2 && !string.IsNullOrWhiteSpace(currentTraderKey))
                {
                    // Support single-line inline kiosk entries: ["Shuzug"] = { ["guildName"] = "Foo", ["zone"] = "Deshaan" },
                    if (entryBodyStart >= 0 && i > entryBodyStart)
                    {
                        ExtractInlineKeyValuePairs(span.Slice(entryBodyStart, i - entryBodyStart), currentFields);
                        entryBodyStart = -1;
                    }

                    var obs = MaterializeKiosk(currentTraderKey, currentFields);
                    if (obs != null)
                    {
                        UpsertLatestKiosk(byTrader, obs);
                    }
                    currentTraderKey = "";
                    pendingTraderKey = "";
                    currentFields.Clear();
                }

                depth--;
                if (depth <= 0)
                {
                    inKiosks = false;
                    depth = 0;
                    pendingTraderKey = "";
                    currentTraderKey = "";
                    return;
                }
            }
        }

        // Only extract direct fields of the kiosk table (depth == 2), ignoring nested subtables (depth >= 3)
        if (inKiosks && depthBeforeLine == 2 && depth == 2)
        {
            ExtractKeyValuePair(span, currentFields);
        }
    }

    private static void UpsertLatestKiosk(Dictionary<string, KioskObservation> byTrader, KioskObservation obs)
    {
        if (!byTrader.TryGetValue(obs.Trader, out var existing) || obs.Timestamp >= existing.Timestamp)
        {
            byTrader[obs.Trader] = obs;
        }
    }

    private static int SkipLuaQuotedString(ReadOnlySpan<char> span, int openQuoteIdx)
    {
        int i = openQuoteIdx + 1;
        while (i < span.Length)
        {
            if (span[i] == '\\')
            {
                i += 2;
                continue;
            }
            if (span[i] == '"') return i;
            i++;
        }
        return span.Length - 1;
    }

    private static ReadOnlySpan<char> StripTrailingLineComment(ReadOnlySpan<char> span)
    {
        for (int i = 0; i < span.Length; i++)
        {
            char c = span[i];
            if (c == '"')
            {
                i = SkipLuaQuotedString(span, i);
                continue;
            }
            if (c == '-' && i + 1 < span.Length && span[i + 1] == '-')
            {
                return span.Slice(0, i);
            }
        }
        return span;
    }

    private static void CountBracesOnLine(ReadOnlySpan<char> span, ref int depth)
    {
        for (int i = 0; i < span.Length; i++)
        {
            char c = span[i];
            if (c == '-' && i + 1 < span.Length && span[i + 1] == '-')
            {
                break;
            }
            if (c == '"')
            {
                i = SkipLuaQuotedString(span, i);
                continue;
            }
            if (c == '{') depth++;
            else if (c == '}') depth--;
        }
    }

    private static string ExtractBracketKey(ReadOnlySpan<char> span)
    {
        int startBracket = span.IndexOf("[\"", StringComparison.Ordinal);
        if (startBracket < 0) return "";
        int openQuote = startBracket + 1;
        int closeQuote = SkipLuaQuotedString(span, openQuote);
        if (closeQuote > openQuote && closeQuote < span.Length && span[closeQuote] == '"')
        {
            return UnescapeLuaString(span.Slice(openQuote + 1, closeQuote - openQuote - 1));
        }
        return "";
    }

    private static void ExtractInlineKeyValuePairs(ReadOnlySpan<char> body, Dictionary<string, string> fields)
    {
        int pos = 0;
        while (pos < body.Length)
        {
            int relBracket = body.Slice(pos).IndexOf("[\"", StringComparison.Ordinal);
            if (relBracket < 0) break;
            int openQuote = pos + relBracket + 1;
            int closeQuote = SkipLuaQuotedString(body, openQuote);
            if (closeQuote <= openQuote || closeQuote >= body.Length || body[closeQuote] != '"') break;

            var key = UnescapeLuaString(body.Slice(openQuote + 1, closeQuote - openQuote - 1));
            int afterKey = closeQuote + 1;
            int eqRel = body.Slice(afterKey).IndexOf('=');
            if (eqRel < 0) break;

            int valStart = afterKey + eqRel + 1;
            while (valStart < body.Length && char.IsWhiteSpace(body[valStart])) valStart++;
            if (valStart >= body.Length) break;

            if (body[valStart] == '"')
            {
                int valEnd = SkipLuaQuotedString(body, valStart);
                if (valEnd < body.Length && body[valEnd] == '"')
                {
                    fields[key] = UnescapeLuaString(body.Slice(valStart + 1, valEnd - valStart - 1));
                    pos = valEnd + 1;
                    continue;
                }
                break;
            }

            int commaRel = body.Slice(valStart).IndexOf(',');
            var rawVal = (commaRel >= 0 ? body.Slice(valStart, commaRel) : body.Slice(valStart)).Trim();
            if (!rawVal.StartsWith("{"))
            {
                fields[key] = rawVal.ToString();
            }
            pos = commaRel >= 0 ? valStart + commaRel + 1 : body.Length;
        }
    }

    private static void ExtractKeyValuePair(ReadOnlySpan<char> span, Dictionary<string, string> fields)
    {
        int startBracket = span.IndexOf("[\"", StringComparison.Ordinal);
        if (startBracket < 0) return;

        int openQuote = startBracket + 1;
        int closeQuote = SkipLuaQuotedString(span, openQuote);
        if (closeQuote <= openQuote || closeQuote >= span.Length || span[closeQuote] != '"') return;

        var key = UnescapeLuaString(span.Slice(openQuote + 1, closeQuote - openQuote - 1));
        var afterKey = span.Slice(closeQuote + 1);

        int eqIdx = afterKey.IndexOf('=');
        if (eqIdx < 0) return;

        var valSpan = afterKey.Slice(eqIdx + 1).Trim();
        if (valSpan.EndsWith(",")) valSpan = valSpan.Slice(0, valSpan.Length - 1).Trim();

        if (TryReadLuaQuotedString(valSpan, out var strVal))
        {
            fields[key] = strVal;
        }
        else if (!valSpan.StartsWith("{"))
        {
            fields[key] = valSpan.ToString();
        }
    }

    private static bool TryReadLuaQuotedString(ReadOnlySpan<char> span, out string value)
    {
        value = "";
        if (span.Length < 2 || span[0] != '"') return false;
        int closeQuote = SkipLuaQuotedString(span, 0);
        if (closeQuote != span.Length - 1 || span[closeQuote] != '"') return false;
        value = UnescapeLuaString(span.Slice(1, closeQuote - 1));
        return true;
    }

    private static string UnescapeLuaString(ReadOnlySpan<char> raw)
    {
        if (raw.IndexOf('\\') < 0) return raw.ToString();
        var sb = new StringBuilder(raw.Length);
        for (int i = 0; i < raw.Length; i++)
        {
            if (raw[i] == '\\' && i + 1 < raw.Length)
            {
                i++;
                sb.Append(raw[i] switch
                {
                    '\\' => '\\',
                    '"' => '"',
                    '\'' => '\'',
                    'n' => '\n',
                    'r' => '\r',
                    't' => '\t',
                    _ => raw[i]
                });
            }
            else
            {
                sb.Append(raw[i]);
            }
        }
        return sb.ToString();
    }

    private static KioskObservation? MaterializeKiosk(string key, Dictionary<string, string> fields)
    {
        fields.TryGetValue("guildName", out var guildName);
        if (string.IsNullOrWhiteSpace(guildName)) return null;

        fields.TryGetValue("trader", out var trader);
        if (string.IsNullOrWhiteSpace(trader)) trader = key;

        fields.TryGetValue("zone", out var zone);
        fields.TryGetValue("city", out var city);
        fields.TryGetValue("x", out var x);
        fields.TryGetValue("y", out var y);
        fields.TryGetValue("observedBy", out var observedBy);
        fields.TryGetValue("source", out var source);

        int guildId = 0;
        if (fields.TryGetValue("guildId", out var gIdStr)) int.TryParse(gIdStr, out guildId);

        long timestamp = 0;
        if (fields.TryGetValue("timestamp", out var tsStr)) long.TryParse(tsStr, out timestamp);

        long? firstVacantAt = null;
        if (fields.TryGetValue("firstVacantAt", out var fvStr) && long.TryParse(fvStr, out var fvVal) && fvVal > 0)
        {
            firstVacantAt = fvVal;
        }

        return new KioskObservation
        {
            Trader = trader,
            GuildId = guildId,
            GuildName = guildName,
            Zone = zone ?? "",
            City = city ?? "",
            X = x ?? "0",
            Y = y ?? "0",
            Timestamp = timestamp,
            ObservedBy = observedBy ?? "",
            Source = source ?? "",
            FirstVacantAt = firstVacantAt,
        };
    }

    private static void ProcessVacancyLine(
        ReadOnlySpan<char> span,
        ref bool inVacancies,
        ref int depth,
        ref string pendingVacancyKey,
        ref string currentVacancyKey,
        Dictionary<string, string> currentFields,
        Dictionary<string, PostFlipVacancyRecord> byVacancyKey)
    {
        if (depth == 1)
        {
            var keyOnLine = ExtractBracketKey(span);
            if (!string.IsNullOrEmpty(keyOnLine))
            {
                pendingVacancyKey = keyOnLine;
            }
        }

        int depthBeforeLine = depth;
        int entryBodyStart = -1;

        for (int i = 0; i < span.Length; i++)
        {
            char c = span[i];
            if (c == '"')
            {
                i = SkipLuaQuotedString(span, i);
                continue;
            }

            if (c == '{')
            {
                depth++;
                if (depth == 2)
                {
                    var inlineKey = ExtractBracketKey(span.Slice(0, i));
                    currentVacancyKey = !string.IsNullOrEmpty(inlineKey) ? inlineKey : pendingVacancyKey;
                    pendingVacancyKey = "";
                    currentFields.Clear();
                    entryBodyStart = i + 1;
                }
            }
            else if (c == '}')
            {
                if (depth == 2 && !string.IsNullOrWhiteSpace(currentVacancyKey))
                {
                    if (entryBodyStart >= 0 && i > entryBodyStart)
                    {
                        ExtractInlineKeyValuePairs(span.Slice(entryBodyStart, i - entryBodyStart), currentFields);
                        entryBodyStart = -1;
                    }

                    var rec = MaterializePostFlipVacancy(currentVacancyKey, currentFields);
                    if (rec != null)
                    {
                        var mapKey = $"{rec.WeekStart}|{rec.Trader}";
                        if (!byVacancyKey.TryGetValue(mapKey, out var prev) ||
                            Math.Max(rec.ClaimedAt, rec.LastVacantAt) >= Math.Max(prev.ClaimedAt, prev.LastVacantAt))
                        {
                            byVacancyKey[mapKey] = rec;
                        }
                    }
                    currentVacancyKey = "";
                    pendingVacancyKey = "";
                    currentFields.Clear();
                }

                depth--;
                if (depth <= 0)
                {
                    inVacancies = false;
                    depth = 0;
                    pendingVacancyKey = "";
                    currentVacancyKey = "";
                    return;
                }
            }
        }

        if (inVacancies && depthBeforeLine == 2 && depth == 2)
        {
            ExtractKeyValuePair(span, currentFields);
        }
    }

    private static PostFlipVacancyRecord? MaterializePostFlipVacancy(string key, Dictionary<string, string> fields)
    {
        fields.TryGetValue("trader", out var trader);
        if (string.IsNullOrWhiteSpace(trader))
        {
            int pipeIdx = key.IndexOf('|');
            trader = pipeIdx >= 0 ? key.Substring(pipeIdx + 1) : key;
        }
        if (string.IsNullOrWhiteSpace(trader)) return null;

        long firstVacantAt = 0;
        if (fields.TryGetValue("firstVacantAt", out var fvStr)) long.TryParse(fvStr, out firstVacantAt);
        if (firstVacantAt <= 0) return null;

        long weekStart = 0;
        if (fields.TryGetValue("weekStart", out var wsStr)) long.TryParse(wsStr, out weekStart);

        long lastVacantAt = firstVacantAt;
        if (fields.TryGetValue("lastVacantAt", out var lvStr) && long.TryParse(lvStr, out var lvParsed) && lvParsed > firstVacantAt)
            lastVacantAt = lvParsed;

        int priorGuildId = 0;
        if (fields.TryGetValue("priorGuildId", out var pgIdStr)) int.TryParse(pgIdStr, out priorGuildId);

        long claimedAt = 0;
        if (fields.TryGetValue("claimedAt", out var caStr)) long.TryParse(caStr, out claimedAt);

        int claimedByGuildId = 0;
        if (fields.TryGetValue("claimedByGuildId", out var cgIdStr)) int.TryParse(cgIdStr, out claimedByGuildId);

        fields.TryGetValue("city", out var city);
        fields.TryGetValue("zone", out var zone);
        fields.TryGetValue("status", out var status);
        fields.TryGetValue("vacantObservedBy", out var vacantObservedBy);
        fields.TryGetValue("vacantSource", out var vacantSource);
        fields.TryGetValue("priorGuildName", out var priorGuildName);
        fields.TryGetValue("claimedByGuildName", out var claimedByGuildName);
        fields.TryGetValue("claimedObservedBy", out var claimedObservedBy);
        fields.TryGetValue("claimSource", out var claimSource);
        fields.TryGetValue("displacedFromTrader", out var displacedFromTrader);
        fields.TryGetValue("displacedFromCity", out var displacedFromCity);

        return new PostFlipVacancyRecord
        {
            WeekStart = weekStart,
            Trader = trader,
            City = city ?? "",
            Zone = zone ?? "",
            Status = string.IsNullOrWhiteSpace(status) ? "vacant" : status,
            FirstVacantAt = firstVacantAt,
            LastVacantAt = lastVacantAt,
            VacantObservedBy = vacantObservedBy ?? "",
            VacantSource = vacantSource ?? "",
            PriorGuildName = priorGuildName ?? "",
            PriorGuildId = priorGuildId,
            ClaimedAt = claimedAt,
            ClaimedByGuildId = claimedByGuildId,
            ClaimedByGuildName = claimedByGuildName ?? "",
            ClaimedObservedBy = claimedObservedBy ?? "",
            ClaimSource = claimSource ?? "",
            DisplacedFromTrader = displacedFromTrader ?? "",
            DisplacedFromCity = displacedFromCity ?? "",
        };
    }
}
