using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace RedfurSync
{
    public sealed class RaffleManifestData
    {
        [JsonPropertyName("officialRaffleLedger")]
        public OfficialRaffleLedgerDto? OfficialRaffleLedger { get; set; }

        [JsonPropertyName("officialStaffConfig")]
        public OfficialStaffConfigDto? OfficialStaffConfig { get; set; }

        [JsonPropertyName("spreadsheetKiosks")]
        public Dictionary<string, SpreadsheetKioskDto>? SpreadsheetKiosks { get; set; }

        [JsonPropertyName("serverKnownGuilds")]
        public Dictionary<string, ServerKnownGuildDto>? ServerKnownGuilds { get; set; }

        [JsonPropertyName("kioskResetIntel")]
        public Dictionary<string, KioskResetIntelDto>? KioskResetIntel { get; set; }

        [JsonPropertyName("kioskCoords")]
        public Dictionary<string, KioskCoordDto>? KioskCoords { get; set; }
    }

    public sealed class OfficialRaffleLedgerDto
    {
        [JsonPropertyName("sealed")]
        public bool Sealed { get; set; } = true;

        [JsonPropertyName("weekStart")]
        public long WeekStart { get; set; }

        [JsonPropertyName("weekLabel")]
        public string WeekLabel { get; set; } = string.Empty;

        [JsonPropertyName("sealedAt")]
        public long SealedAt { get; set; }

        [JsonPropertyName("allowedOfficers")]
        public RaffleAllowedOfficersDto? AllowedOfficers { get; set; }

        [JsonPropertyName("voided")]
        public RaffleVoidedDto? Voided { get; set; }

        [JsonPropertyName("recentDraws")]
        public List<RaffleDrawWeekDto>? RecentDraws { get; set; }

        [JsonPropertyName("post")]
        public RaffleGuildBlockDto? Post { get; set; }

        [JsonPropertyName("dealers")]
        public RaffleGuildBlockDto? Dealers { get; set; }
    }

    public sealed class RaffleAllowedOfficersDto
    {
        [JsonPropertyName("all")]
        public Dictionary<string, bool>? All { get; set; }

        [JsonPropertyName("post")]
        public Dictionary<string, bool>? Post { get; set; }

        [JsonPropertyName("dealers")]
        public Dictionary<string, bool>? Dealers { get; set; }
    }

    public sealed class RaffleVoidedDto
    {
        [JsonPropertyName("users")]
        public Dictionary<string, bool>? Users { get; set; }

        [JsonPropertyName("entries")]
        public Dictionary<string, bool>? Entries { get; set; }
    }

    public sealed class RaffleDrawWeekDto
    {
        [JsonPropertyName("weekStart")]
        public long WeekStart { get; set; }

        [JsonPropertyName("weekLabel")]
        public string WeekLabel { get; set; } = string.Empty;

        [JsonPropertyName("sealedAt")]
        public long SealedAt { get; set; }

        [JsonPropertyName("post")]
        public RaffleGuildBlockDto? Post { get; set; }

        [JsonPropertyName("dealers")]
        public RaffleGuildBlockDto? Dealers { get; set; }
    }

    public sealed class RaffleGuildBlockDto
    {
        [JsonPropertyName("guildKey")]
        public string GuildKey { get; set; } = string.Empty;

        [JsonPropertyName("guildLabel")]
        public string GuildLabel { get; set; } = string.Empty;

        [JsonPropertyName("weekLabel")]
        public string WeekLabel { get; set; } = string.Empty;

        [JsonPropertyName("weekStart")]
        public long WeekStart { get; set; }

        [JsonPropertyName("pot")]
        public long Pot { get; set; }

        [JsonPropertyName("tickets")]
        public long Tickets { get; set; }

        [JsonPropertyName("entrantCount")]
        public long EntrantCount { get; set; }

        [JsonPropertyName("announceMessageId")]
        public string? AnnounceMessageId { get; set; }

        [JsonPropertyName("prizes")]
        public RafflePrizesDto? Prizes { get; set; }

        [JsonPropertyName("entrants")]
        public Dictionary<string, RaffleEntrantDto>? Entrants { get; set; }

        [JsonPropertyName("winners")]
        public List<RaffleWinnerDto>? Winners { get; set; }
    }

    public sealed class RafflePrizesDto
    {
        [JsonPropertyName("first")]
        public long First { get; set; }

        [JsonPropertyName("second")]
        public long Second { get; set; }

        [JsonPropertyName("third")]
        public long Third { get; set; }

        [JsonPropertyName("guild")]
        public long Guild { get; set; }
    }

    public sealed class RaffleEntrantDto
    {
        [JsonPropertyName("tickets")]
        public long Tickets { get; set; }

        [JsonPropertyName("gold")]
        public long Gold { get; set; }

        [JsonPropertyName("entries")]
        public long Entries { get; set; }
    }

    public sealed class RaffleWinnerDto
    {
        [JsonPropertyName("place")]
        public int Place { get; set; }

        [JsonPropertyName("name")]
        public string Name { get; set; } = string.Empty;

        [JsonPropertyName("ticket")]
        public long Ticket { get; set; }

        [JsonPropertyName("prize")]
        public long Prize { get; set; }

        [JsonPropertyName("entries")]
        public long Entries { get; set; }

        [JsonPropertyName("tickets")]
        public long Tickets { get; set; }

        [JsonPropertyName("gold")]
        public long Gold { get; set; }
    }

    public sealed class OfficialStaffConfigDto
    {
        [JsonPropertyName("updatedAt")]
        public long UpdatedAt { get; set; }

        [JsonPropertyName("autoRanks")]
        public AutoRanksConfigDto? AutoRanks { get; set; }

        [JsonPropertyName("autoWelcome")]
        public AutoWelcomeConfigDto? AutoWelcome { get; set; }
    }

    public sealed class AutoRanksConfigDto
    {
        [JsonPropertyName("global")]
        public AutoRanksGlobalDto? Global { get; set; }

        [JsonPropertyName("guildConfigs")]
        public Dictionary<string, AutoRanksGuildDto>? GuildConfigs { get; set; }
    }

    public sealed class AutoRanksGlobalDto
    {
        [JsonPropertyName("lookbackDays")]
        public int LookbackDays { get; set; } = 10;

        [JsonPropertyName("probationDays")]
        public int ProbationDays { get; set; } = 7;

        [JsonPropertyName("demoteCap")]
        public int DemoteCap { get; set; } = 1;

        [JsonPropertyName("officerImmunity")]
        public bool OfficerImmunity { get; set; } = true;

        [JsonPropertyName("protectDNR")]
        public bool ProtectDNR { get; set; } = true;

        [JsonPropertyName("restrictDemotions")]
        public bool RestrictDemotions { get; set; }

        [JsonPropertyName("updatedAt")]
        public long UpdatedAt { get; set; }

        [JsonPropertyName("updatedBy")]
        public string UpdatedBy { get; set; } = "@Staff";
    }

    public sealed class AutoRanksGuildDto
    {
        [JsonPropertyName("guildId")]
        public long GuildId { get; set; }

        [JsonPropertyName("guildKey")]
        public string GuildKey { get; set; } = string.Empty;

        [JsonPropertyName("guildName")]
        public string GuildName { get; set; } = string.Empty;

        [JsonPropertyName("updatedAt")]
        public long UpdatedAt { get; set; }

        [JsonPropertyName("updatedBy")]
        public string UpdatedBy { get; set; } = "@Staff";

        [JsonPropertyName("probationDays")]
        public int ProbationDays { get; set; } = 7;

        [JsonPropertyName("demoteCap")]
        public int DemoteCap { get; set; } = 1;

        [JsonPropertyName("welcomeHoldDays")]
        public int WelcomeHoldDays { get; set; } = 7;

        [JsonPropertyName("welcomeHoldUnit")]
        public string WelcomeHoldUnit { get; set; } = "days";

        [JsonPropertyName("welcomeEarlyPromote")]
        public bool WelcomeEarlyPromote { get; set; }

        [JsonPropertyName("ignoredUsers")]
        public Dictionary<string, string>? IgnoredUsers { get; set; }

        [JsonPropertyName("unignoredUsers")]
        public Dictionary<string, long>? UnignoredUsers { get; set; }

        [JsonPropertyName("ranks")]
        public Dictionary<string, AutoRankTierDto>? Ranks { get; set; }
    }

    public sealed class AutoRankTierDto
    {
        [JsonPropertyName("name")]
        public string Name { get; set; } = string.Empty;

        [JsonPropertyName("isOfficer")]
        public bool IsOfficer { get; set; }

        [JsonPropertyName("isIgnored")]
        public bool IsIgnored { get; set; }

        [JsonPropertyName("isWelcome")]
        public bool IsWelcome { get; set; }

        [JsonPropertyName("minSales")]
        public long MinSales { get; set; }

        [JsonPropertyName("minSalesCount")]
        public long MinSalesCount { get; set; }

        [JsonPropertyName("minDues")]
        public long MinDues { get; set; }

        [JsonPropertyName("mode")]
        public string Mode { get; set; } = "OR";
    }

    public sealed class AutoWelcomeConfigDto
    {
        [JsonPropertyName("guildSettings")]
        public Dictionary<string, AutoWelcomeGuildSettingsDto>? GuildSettings { get; set; }

        [JsonPropertyName("welcomed")]
        public Dictionary<string, Dictionary<string, long>>? Welcomed { get; set; }
    }

    public sealed class AutoWelcomeGuildSettingsDto
    {
        [JsonPropertyName("guildId")]
        public long GuildId { get; set; }

        [JsonPropertyName("guildKey")]
        public string GuildKey { get; set; } = string.Empty;

        [JsonPropertyName("enabled")]
        public bool Enabled { get; set; }

        [JsonPropertyName("subject")]
        public string Subject { get; set; } = string.Empty;

        [JsonPropertyName("message")]
        public string Message { get; set; } = string.Empty;

        [JsonPropertyName("updatedAt")]
        public long UpdatedAt { get; set; }

        [JsonPropertyName("updatedBy")]
        public string UpdatedBy { get; set; } = "@Staff";
    }

    public sealed class SpreadsheetKioskDto
    {
        [JsonPropertyName("trader")]
        public string Trader { get; set; } = string.Empty;

        [JsonPropertyName("city")]
        public string City { get; set; } = string.Empty;

        [JsonPropertyName("zone")]
        public string Zone { get; set; } = string.Empty;

        [JsonPropertyName("guildId")]
        public long GuildId { get; set; }

        [JsonPropertyName("guildName")]
        public string GuildName { get; set; } = string.Empty;

        [JsonPropertyName("timestamp")]
        public long Timestamp { get; set; }

        [JsonPropertyName("isVacant")]
        public bool IsVacant { get; set; }

        [JsonPropertyName("firstVacantAt")]
        public long FirstVacantAt { get; set; }

        [JsonPropertyName("source")]
        public string Source { get; set; } = string.Empty;

        [JsonPropertyName("observedBy")]
        public string ObservedBy { get; set; } = string.Empty;
    }

    public sealed class ServerKnownGuildDto
    {
        [JsonPropertyName("name")]
        public string Name { get; set; } = string.Empty;

        [JsonPropertyName("lastSeen")]
        public long LastSeen { get; set; }

        [JsonPropertyName("hasTrader")]
        public bool HasTrader { get; set; }
    }

    public sealed class KioskResetIntelDto
    {
        [JsonPropertyName("pg")]
        public string Pg { get; set; } = string.Empty;

        [JsonPropertyName("pgId")]
        public long PgId { get; set; }

        [JsonPropertyName("pt")]
        public long Pt { get; set; }

        [JsonPropertyName("churn")]
        public double Churn { get; set; }

        [JsonPropertyName("vac")]
        public long Vac { get; set; }

        [JsonPropertyName("pres")]
        public long Pres { get; set; }

        [JsonPropertyName("tier")]
        public string Tier { get; set; } = "minor_town";
    }

    public sealed class KioskCoordDto
    {
        [JsonPropertyName("x")]
        public double X { get; set; }

        [JsonPropertyName("y")]
        public double Y { get; set; }
    }

    public sealed class BidPlanManifestData
    {
        [JsonPropertyName("activeBidPlan")]
        public ActiveBidPlanDto? ActiveBidPlan { get; set; }

        [JsonPropertyName("syncedBidTemplates")]
        public List<SyncedBidTemplateDto>? SyncedBidTemplates { get; set; }
    }

    public sealed class ActiveBidPlanDto
    {
        [JsonPropertyName("version")]
        public int Version { get; set; } = 1;

        [JsonPropertyName("weekStart")]
        public long WeekStart { get; set; }

        [JsonPropertyName("targetFlipTs")]
        public long TargetFlipTs { get; set; }

        [JsonPropertyName("updatedAt")]
        public long UpdatedAt { get; set; }

        [JsonPropertyName("updatedBy")]
        public string UpdatedBy { get; set; } = "Fissal";

        [JsonPropertyName("label")]
        public string Label { get; set; } = "Fissal Weekly Bid Set";

        [JsonPropertyName("dryRunDefault")]
        public bool DryRunDefault { get; set; }

        [JsonPropertyName("entries")]
        public List<BidPlanEntryDto>? Entries { get; set; }
    }

    public sealed class BidPlanEntryDto
    {
        [JsonPropertyName("guildKey")]
        public string GuildKey { get; set; } = string.Empty;

        [JsonPropertyName("guildId")]
        public long GuildId { get; set; }

        [JsonPropertyName("guildName")]
        public string GuildName { get; set; } = string.Empty;

        [JsonPropertyName("trader")]
        public string Trader { get; set; } = string.Empty;

        [JsonPropertyName("city")]
        public string City { get; set; } = string.Empty;

        [JsonPropertyName("zone")]
        public string Zone { get; set; } = string.Empty;

        [JsonPropertyName("isOutlaw")]
        public bool IsOutlaw { get; set; }

        [JsonPropertyName("amount")]
        public long Amount { get; set; }

        [JsonPropertyName("priority")]
        public int Priority { get; set; }

        [JsonPropertyName("notes")]
        public string? Notes { get; set; }

        [JsonPropertyName("alreadyPlaced")]
        public bool AlreadyPlaced { get; set; }

        [JsonPropertyName("placedBy")]
        public string? PlacedBy { get; set; }
    }

    public sealed class SyncedBidTemplateDto
    {
        [JsonPropertyName("id")]
        public string Id { get; set; } = string.Empty;

        [JsonPropertyName("name")]
        public string Name { get; set; } = string.Empty;

        [JsonPropertyName("routeOrder")]
        public string RouteOrder { get; set; } = "hub_priority";

        [JsonPropertyName("updatedAt")]
        public long UpdatedAt { get; set; }

        [JsonPropertyName("updatedBy")]
        public string UpdatedBy { get; set; } = "Owner";

        [JsonPropertyName("deletedAt")]
        public long DeletedAt { get; set; }

        [JsonPropertyName("entries")]
        public List<BidPlanEntryDto>? Entries { get; set; }
    }

    /// <summary>
    /// Deterministically renders strongly-typed JSON manifest DTOs into data-only Lua tables.
    /// Every string and quoted table key is escaped so arbitrary JSON payloads can never break out
    /// of quoted Lua string literals into executable code.
    /// </summary>
    public static class ManifestLuaBuilder
    {
        private static readonly JsonSerializerOptions StrictJsonOptions = new()
        {
            PropertyNameCaseInsensitive = true,
            MaxDepth = 32,
        };

        internal static string EscapeLuaString(string? value)
        {
            if (string.IsNullOrEmpty(value)) return string.Empty;
            var sb = new StringBuilder(value.Length + 8);
            for (int i = 0; i < value.Length; i++)
            {
                char ch = value[i];
                switch (ch)
                {
                    case '\\':
                        sb.Append(@"\\");
                        break;
                    case '"':
                        sb.Append("\\\"");
                        break;
                    case '\r':
                        if (i + 1 < value.Length && value[i + 1] == '\n') i++;
                        sb.Append(@"\n");
                        break;
                    case '\n':
                        sb.Append(@"\n");
                        break;
                    case '\t':
                        sb.Append(@"\t");
                        break;
                    default:
                        if (ch < 0x20 || ch == 0x7F)
                        {
                            sb.Append(' ');
                        }
                        else
                        {
                            sb.Append(ch);
                        }
                        break;
                }
            }
            return sb.ToString();
        }

        private static string LuaStr(string? value) => $"\"{EscapeLuaString(value)}\"";
        private static string LuaBool(bool value) => value ? "true" : "false";
        private static string LuaInt(long value) => value.ToString(CultureInfo.InvariantCulture);

        private static string LuaFloat(double value, int decimals)
        {
            if (double.IsNaN(value) || double.IsInfinity(value)) return "0";
            return value.ToString($"F{decimals}", CultureInfo.InvariantCulture);
        }

        private static string SanitizeSafeKey(string? rawKey, string fallback = "unknown")
        {
            var s = (rawKey ?? string.Empty).Trim().ToLowerInvariant();
            if (string.IsNullOrEmpty(s)) return fallback;
            var sb = new StringBuilder(s.Length);
            foreach (char c in s)
            {
                if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_')
                    sb.Append(c);
            }
            return sb.Length > 0 ? sb.ToString() : fallback;
        }

        public static (bool Ok, string? LuaContent, string? Error) TryBuildRaffleDataLua(string rawJson)
        {
            if (string.IsNullOrWhiteSpace(rawJson))
                return (false, null, "Raffle data payload is empty.");

            RaffleManifestData? data;
            try
            {
                data = JsonSerializer.Deserialize<RaffleManifestData>(rawJson, StrictJsonOptions);
            }
            catch (Exception ex)
            {
                return (false, null, $"Invalid raffle JSON structure: {ex.Message}");
            }

            if (data?.OfficialRaffleLedger == null)
                return (false, null, "Raffle data payload missing officialRaffleLedger.");

            var ledger = data.OfficialRaffleLedger;
            var sb = new StringBuilder(8192);
            sb.Append("--[[\n");
            sb.Append("    FissalRelay_RaffleData.lua\n");
            sb.Append("    Generated locally by RedfurSync from typed verified JSON data\n");
            sb.Append("]]--\n\n");
            sb.Append("FissalRelay = FissalRelay or {}\n");
            sb.Append("local FR = FissalRelay\n\n");

            sb.Append("FR.OfficialRaffleLedger = {\n");
            sb.Append($"    sealed = {LuaBool(ledger.Sealed)},\n");
            sb.Append($"    weekStart = {LuaInt(ledger.WeekStart)},\n");
            sb.Append($"    weekLabel = {LuaStr(ledger.WeekLabel)},\n");
            sb.Append($"    sealedAt = {LuaInt(ledger.SealedAt)},\n");

            // allowedOfficers
            sb.Append("    allowedOfficers = {\n");
            AppendBoolSet(sb, "all", ledger.AllowedOfficers?.All, "        ", ",");
            AppendBoolSet(sb, "post", ledger.AllowedOfficers?.Post, "        ", ",");
            AppendBoolSet(sb, "dealers", ledger.AllowedOfficers?.Dealers, "        ", "");
            sb.Append("    },\n");

            // voided
            sb.Append("    voided = {\n");
            AppendBoolSet(sb, "users", ledger.Voided?.Users, "        ", ",");
            AppendBoolSet(sb, "entries", ledger.Voided?.Entries, "        ", "");
            sb.Append("    },\n");

            // recentDraws
            sb.Append("    recentDraws = {\n");
            if (ledger.RecentDraws != null)
            {
                for (int i = 0; i < ledger.RecentDraws.Count; i++)
                {
                    var d = ledger.RecentDraws[i];
                    if (d == null) continue;
                    sb.Append($"        [{LuaInt(i + 1)}] = {{\n");
                    sb.Append($"            weekStart = {LuaInt(d.WeekStart)},\n");
                    sb.Append($"            weekLabel = {LuaStr(d.WeekLabel)},\n");
                    sb.Append($"            sealedAt = {LuaInt(d.SealedAt)},\n");
                    sb.Append("            post = ");
                    AppendGuildBlock(sb, d.Post, "post", "Redfur Trading Post", "                ", false);
                    sb.Append(",\n");
                    sb.Append("            dealers = ");
                    AppendGuildBlock(sb, d.Dealers, "dealers", "Redfur Dealers", "                ", false);
                    sb.Append(",\n");
                    sb.Append("        },\n");
                }
            }
            sb.Append("    },\n");

            sb.Append("    post = ");
            AppendGuildBlock(sb, ledger.Post, "post", "Redfur Trading Post", "        ", true);
            sb.Append(",\n");
            sb.Append("    dealers = ");
            AppendGuildBlock(sb, ledger.Dealers, "dealers", "Redfur Dealers", "        ", true);
            sb.Append("\n}\n");

            // OfficialStaffConfig
            if (data.OfficialStaffConfig != null)
            {
                var sc = data.OfficialStaffConfig;
                sb.Append("\nFR.OfficialStaffConfig = {\n");
                sb.Append($"    updatedAt = {LuaInt(sc.UpdatedAt)},\n");
                sb.Append("    autoRanks = {\n");
                sb.Append("        global = {\n");
                if (sc.AutoRanks?.Global != null)
                {
                    var g = sc.AutoRanks.Global;
                    sb.Append($"            lookbackDays = {LuaInt(g.LookbackDays)},\n");
                    sb.Append($"            probationDays = {LuaInt(g.ProbationDays)},\n");
                    sb.Append($"            demoteCap = {LuaInt(g.DemoteCap)},\n");
                    sb.Append($"            officerImmunity = {LuaBool(g.OfficerImmunity)},\n");
                    sb.Append($"            protectDNR = {LuaBool(g.ProtectDNR)},\n");
                    sb.Append($"            restrictDemotions = {LuaBool(g.RestrictDemotions)},\n");
                    sb.Append($"            updatedAt = {LuaInt(g.UpdatedAt)},\n");
                    sb.Append($"            updatedBy = {LuaStr(g.UpdatedBy)},\n");
                }
                sb.Append("        },\n");
                sb.Append("        guildConfigs = {\n");
                if (sc.AutoRanks?.GuildConfigs != null)
                {
                    foreach (var gk in new[] { "post", "dealers", "caravan" })
                    {
                        if (!sc.AutoRanks.GuildConfigs.TryGetValue(gk, out var gc) || gc == null) continue;
                        sb.Append($"            [{LuaStr(gk)}] = {{\n");
                        sb.Append($"                guildId = {LuaInt(gc.GuildId)},\n");
                        sb.Append($"                guildKey = {LuaStr(SanitizeSafeKey(gc.GuildKey, gk))},\n");
                        sb.Append($"                guildName = {LuaStr(gc.GuildName)},\n");
                        sb.Append($"                updatedAt = {LuaInt(gc.UpdatedAt)},\n");
                        sb.Append($"                updatedBy = {LuaStr(gc.UpdatedBy)},\n");
                        sb.Append($"                probationDays = {LuaInt(gc.ProbationDays)},\n");
                        sb.Append($"                demoteCap = {LuaInt(gc.DemoteCap)},\n");
                        sb.Append($"                welcomeHoldDays = {LuaInt(gc.WelcomeHoldDays)},\n");
                        sb.Append($"                welcomeHoldUnit = {LuaStr(gc.WelcomeHoldUnit == "weeks" ? "weeks" : "days")},\n");
                        sb.Append($"                welcomeEarlyPromote = {LuaBool(gc.WelcomeEarlyPromote)},\n");
                        sb.Append("                ignoredUsers = {\n");
                        if (gc.IgnoredUsers != null)
                        {
                            foreach (var kv in gc.IgnoredUsers.OrderBy(k => k.Key, StringComparer.Ordinal))
                            {
                                var mode = string.Equals(kv.Value, "nodemote", StringComparison.OrdinalIgnoreCase) ? "nodemote" : "ignore";
                                sb.Append($"                    [{LuaStr(kv.Key)}] = {LuaStr(mode)},\n");
                            }
                        }
                        sb.Append("                },\n");
                        sb.Append("                unignoredUsers = {\n");
                        if (gc.UnignoredUsers != null)
                        {
                            foreach (var kv in gc.UnignoredUsers.OrderBy(k => k.Key, StringComparer.Ordinal))
                            {
                                sb.Append($"                    [{LuaStr(kv.Key)}] = {LuaInt(kv.Value)},\n");
                            }
                        }
                        sb.Append("                },\n");
                        sb.Append("                ranks = {\n");
                        if (gc.Ranks != null)
                        {
                            var sortedRanks = gc.Ranks
                                .Select(kv => (ok: int.TryParse(kv.Key, NumberStyles.Integer, CultureInfo.InvariantCulture, out var idx), idx, val: kv.Value))
                                .Where(x => x.ok && x.idx >= 1 && x.val != null)
                                .OrderBy(x => x.idx);
                            foreach (var r in sortedRanks)
                            {
                                sb.Append($"                    [{LuaInt(r.idx)}] = {{ name = {LuaStr(r.val!.Name)}, isOfficer = {LuaBool(r.val.IsOfficer)}, isIgnored = {LuaBool(r.val.IsIgnored)}, isWelcome = {LuaBool(r.val.IsWelcome)}, minSales = {LuaInt(r.val.MinSales)}, minSalesCount = {LuaInt(r.val.MinSalesCount)}, minDues = {LuaInt(r.val.MinDues)}, mode = {LuaStr(r.val.Mode)} }},\n");
                            }
                        }
                        sb.Append("                }\n");
                        sb.Append("            },\n");
                    }
                }
                sb.Append("        }\n");
                sb.Append("    },\n");

                sb.Append("    autoWelcome = {\n");
                sb.Append("        guildSettings = {\n");
                if (sc.AutoWelcome?.GuildSettings != null)
                {
                    foreach (var gk in new[] { "post", "dealers", "caravan" })
                    {
                        if (!sc.AutoWelcome.GuildSettings.TryGetValue(gk, out var ws) || ws == null) continue;
                        sb.Append($"            [{LuaStr(gk)}] = {{\n");
                        sb.Append($"                guildId = {LuaInt(ws.GuildId)},\n");
                        sb.Append($"                guildKey = {LuaStr(SanitizeSafeKey(ws.GuildKey, gk))},\n");
                        sb.Append($"                enabled = {LuaBool(ws.Enabled)},\n");
                        sb.Append($"                subject = {LuaStr(ws.Subject)},\n");
                        sb.Append($"                message = {LuaStr(ws.Message)},\n");
                        sb.Append($"                updatedAt = {LuaInt(ws.UpdatedAt)},\n");
                        sb.Append($"                updatedBy = {LuaStr(ws.UpdatedBy)},\n");
                        sb.Append("            },\n");
                    }
                }
                sb.Append("        },\n");
                sb.Append("        welcomed = {\n");
                if (sc.AutoWelcome?.Welcomed != null)
                {
                    foreach (var gk in new[] { "post", "dealers", "caravan" })
                    {
                        sb.Append($"            [{LuaStr(gk)}] = {{\n");
                        if (sc.AutoWelcome.Welcomed.TryGetValue(gk, out var wMap) && wMap != null)
                        {
                            foreach (var kv in wMap.OrderBy(k => k.Key, StringComparer.Ordinal))
                            {
                                sb.Append($"                [{LuaStr(kv.Key)}] = {LuaInt(kv.Value)},\n");
                            }
                        }
                        sb.Append("            },\n");
                    }
                }
                sb.Append("        }\n");
                sb.Append("    }\n");
                sb.Append("}\n");
            }

            // Fleet kiosk tables (always emitted safely when present)
            if (data.SpreadsheetKiosks != null)
            {
                sb.Append("\nFR.SpreadsheetKiosks = {\n");
                foreach (var kv in data.SpreadsheetKiosks.OrderBy(k => k.Key, StringComparer.Ordinal))
                {
                    var k = kv.Value;
                    if (k == null) continue;
                    var vacPart = k.FirstVacantAt > 0 ? $", firstVacantAt = {LuaInt(k.FirstVacantAt)}" : string.Empty;
                    sb.Append($"    [{LuaStr(kv.Key)}] = {{ trader = {LuaStr(k.Trader)}, city = {LuaStr(k.City)}, zone = {LuaStr(k.Zone)}, guildId = {LuaInt(k.GuildId)}, guildName = {LuaStr(k.GuildName)}, timestamp = {LuaInt(k.Timestamp)}, isVacant = {LuaBool(k.IsVacant)}{vacPart}, source = {LuaStr(k.Source)}, observedBy = {LuaStr(k.ObservedBy)} }},\n");
                }
                sb.Append("}\n");
            }

            if (data.ServerKnownGuilds != null)
            {
                sb.Append("\nFR.ServerKnownGuilds = {\n");
                var guilds = data.ServerKnownGuilds
                    .Select(kv => (ok: long.TryParse(kv.Key, NumberStyles.Integer, CultureInfo.InvariantCulture, out var id), id, val: kv.Value))
                    .Where(x => x.ok && x.id > 0 && x.val != null)
                    .OrderBy(x => x.id);
                foreach (var g in guilds)
                {
                    sb.Append($"    [{LuaInt(g.id)}] = {{ name = {LuaStr(g.val!.Name)}, lastSeen = {LuaInt(g.val.LastSeen)}, hasTrader = {LuaBool(g.val.HasTrader)} }},\n");
                }
                sb.Append("}\n");
            }

            if (data.KioskResetIntel != null)
            {
                sb.Append("\nFR.KioskResetIntel = {\n");
                foreach (var kv in data.KioskResetIntel.OrderBy(k => k.Key, StringComparer.Ordinal))
                {
                    var it = kv.Value;
                    if (it == null) continue;
                    sb.Append($"    [{LuaStr(kv.Key)}] = {{ pg = {LuaStr(it.Pg)}, pgId = {LuaInt(it.PgId)}, pt = {LuaInt(it.Pt)}, churn = {LuaFloat(it.Churn, 3)}, vac = {LuaInt(it.Vac)}, pres = {LuaInt(it.Pres)}, tier = {LuaStr(it.Tier)} }},\n");
                }
                sb.Append("}\n");
            }

            if (data.KioskCoords != null)
            {
                sb.Append("\nFR.KioskCoords = {\n");
                foreach (var kv in data.KioskCoords.OrderBy(k => k.Key, StringComparer.Ordinal))
                {
                    var c = kv.Value;
                    if (c == null) continue;
                    sb.Append($"    [{LuaStr(kv.Key)}] = {{ x = {LuaFloat(c.X, 4)}, y = {LuaFloat(c.Y, 4)} }},\n");
                }
                sb.Append("}\n");
            }

            return (true, sb.ToString(), null);
        }

        private static void AppendBoolSet(StringBuilder sb, string key, Dictionary<string, bool>? map, string indent, string trailingComma)
        {
            sb.Append($"{indent}[{LuaStr(key)}] = {{\n");
            if (map != null)
            {
                foreach (var kv in map.OrderBy(k => k.Key, StringComparer.Ordinal))
                {
                    if (kv.Value)
                    {
                        sb.Append($"{indent}    [{LuaStr(kv.Key)}] = true,\n");
                    }
                }
            }
            sb.Append($"{indent}}}{trailingComma}\n");
        }

        private static void AppendGuildBlock(StringBuilder sb, RaffleGuildBlockDto? g, string defaultKey, string defaultLabel, string indent, bool includeEntrants)
        {
            var inner = indent + "    ";
            var prizes = g?.Prizes ?? new RafflePrizesDto();
            sb.Append("{\n");
            sb.Append($"{indent}guildKey = {LuaStr(SanitizeSafeKey(g?.GuildKey, defaultKey))},\n");
            sb.Append($"{indent}guildLabel = {LuaStr(string.IsNullOrEmpty(g?.GuildLabel) ? defaultLabel : g!.GuildLabel)},\n");
            sb.Append($"{indent}weekLabel = {LuaStr(g?.WeekLabel)},\n");
            sb.Append($"{indent}weekStart = {LuaInt(g?.WeekStart ?? 0)},\n");
            sb.Append($"{indent}pot = {LuaInt(g?.Pot ?? 0)},\n");
            sb.Append($"{indent}tickets = {LuaInt(g?.Tickets ?? 0)},\n");
            sb.Append($"{indent}entrantCount = {LuaInt(g?.EntrantCount ?? 0)},\n");
            sb.Append($"{indent}announceMessageId = {LuaStr(g?.AnnounceMessageId)},\n");
            sb.Append($"{indent}prizes = {{\n");
            sb.Append($"{inner}first = {LuaInt(prizes.First)},\n");
            sb.Append($"{inner}second = {LuaInt(prizes.Second)},\n");
            sb.Append($"{inner}third = {LuaInt(prizes.Third)},\n");
            sb.Append($"{inner}guild = {LuaInt(prizes.Guild)},\n");
            sb.Append($"{indent}}},\n");
            if (includeEntrants && g?.Entrants != null)
            {
                sb.Append($"{indent}entrants = {{\n");
                foreach (var kv in g.Entrants.OrderBy(k => k.Key, StringComparer.Ordinal))
                {
                    if (kv.Value == null) continue;
                    sb.Append($"{inner}[{LuaStr(kv.Key)}] = {{ tickets = {LuaInt(kv.Value.Tickets)}, gold = {LuaInt(kv.Value.Gold)}, entries = {LuaInt(kv.Value.Entries)} }},\n");
                }
                sb.Append($"{indent}}},\n");
            }
            sb.Append($"{indent}winners = {{\n");
            if (g?.Winners != null)
            {
                foreach (var w in g.Winners)
                {
                    if (w == null) continue;
                    sb.Append($"{inner}{{ place = {LuaInt(w.Place)}, name = {LuaStr(w.Name)}, ticket = {LuaInt(w.Ticket)}, prize = {LuaInt(w.Prize)}, entries = {LuaInt(w.Entries)}, tickets = {LuaInt(w.Tickets)}, gold = {LuaInt(w.Gold)} }},\n");
                }
            }
            sb.Append($"{indent}}}\n");
            sb.Append(indent.Length >= 4 ? indent[..^4] : "");
            sb.Append('}');
        }

        public static (bool Ok, string? LuaContent, string? Error) TryBuildBidPlanDataLua(string rawJson)
        {
            if (string.IsNullOrWhiteSpace(rawJson))
                return (false, null, "Bid plan data payload is empty.");

            BidPlanManifestData? data;
            try
            {
                using var doc = JsonDocument.Parse(rawJson);
                if (doc.RootElement.ValueKind != JsonValueKind.Object)
                    return (false, null, "Bid plan data payload must be a JSON object.");
                bool hasKnownField = doc.RootElement.TryGetProperty("activeBidPlan", out _)
                    || doc.RootElement.TryGetProperty("syncedBidTemplates", out _);
                if (!hasKnownField)
                    return (false, null, "Bid plan data payload missing activeBidPlan/syncedBidTemplates.");
                data = JsonSerializer.Deserialize<BidPlanManifestData>(rawJson, StrictJsonOptions);
            }
            catch (Exception ex)
            {
                return (false, null, $"Invalid bid plan JSON structure: {ex.Message}");
            }

            if (data == null)
                return (false, null, "Bid plan data payload deserialized to null.");

            var sb = new StringBuilder(4096);
            sb.Append("--[[\n");
            sb.Append("    FissalRelay_BidPlan.lua\n");
            sb.Append("    Generated locally by RedfurSync from typed verified JSON data\n");
            sb.Append("]]--\n\n");
            sb.Append("FissalRelay = FissalRelay or {}\n");
            sb.Append("local FR = FissalRelay\n\n");

            var plan = data.ActiveBidPlan;
            if (plan == null || plan.Entries == null || plan.Entries.Count == 0)
            {
                sb.Append("FR.ActiveBidPlan = nil\n");
            }
            else
            {
                long weekStartSec = plan.WeekStart > 100_000_000_000L ? plan.WeekStart / 1000L : plan.WeekStart;
                long rawFlip = plan.TargetFlipTs > 0 ? plan.TargetFlipTs : (weekStartSec > 0 ? weekStartSec + 7L * 86400L : 0L);
                long targetFlipSec = rawFlip > 100_000_000_000L ? rawFlip / 1000L : rawFlip;
                long updatedSec = plan.UpdatedAt > 100_000_000_000L ? plan.UpdatedAt / 1000L : plan.UpdatedAt;

                sb.Append("FR.ActiveBidPlan = {\n");
                sb.Append($"    version = {LuaInt(plan.Version > 0 ? plan.Version : 1)},\n");
                sb.Append($"    weekStart = {LuaInt(weekStartSec)},\n");
                sb.Append($"    targetFlipTs = {LuaInt(targetFlipSec)},\n");
                sb.Append($"    updatedAt = {LuaInt(updatedSec)},\n");
                sb.Append($"    updatedBy = {LuaStr(string.IsNullOrWhiteSpace(plan.UpdatedBy) ? "Fissal" : plan.UpdatedBy)},\n");
                sb.Append($"    label = {LuaStr(string.IsNullOrWhiteSpace(plan.Label) ? "Fissal Weekly Bid Set" : plan.Label)},\n");
                sb.Append($"    dryRunDefault = {LuaBool(plan.DryRunDefault)},\n");
                sb.Append("    entries = {\n");
                for (int i = 0; i < plan.Entries.Count; i++)
                {
                    var e = plan.Entries[i];
                    if (e == null) continue;
                    int prio = e.Priority > 0 ? e.Priority : (i + 1);
                    sb.Append($"        [{LuaInt(i + 1)}] = {{ guildKey = {LuaStr(SanitizeSafeKey(e.GuildKey, "post"))}, guildId = {LuaInt(e.GuildId)}, guildName = {LuaStr(e.GuildName)}, trader = {LuaStr(e.Trader)}, city = {LuaStr(e.City)}, zone = {LuaStr(e.Zone)}, isOutlaw = {LuaBool(e.IsOutlaw)}, amount = {LuaInt(e.Amount)}, priority = {LuaInt(prio)}, notes = {LuaStr(e.Notes)}, alreadyPlaced = {LuaBool(e.AlreadyPlaced)}, placedBy = {LuaStr(e.PlacedBy)} }},\n");
                }
                sb.Append("    },\n");
                sb.Append("}\n");
            }

            if (data.SyncedBidTemplates == null || data.SyncedBidTemplates.Count == 0)
            {
                sb.Append("\nFR.SyncedBidTemplates = {}\n");
            }
            else
            {
                sb.Append("\nFR.SyncedBidTemplates = {\n");
                foreach (var t in data.SyncedBidTemplates)
                {
                    if (t == null) continue;
                    var slug = SanitizeSafeKey(t.Id, string.Empty);
                    if (string.IsNullOrEmpty(slug)) continue;
                    if (t.DeletedAt > 0)
                    {
                        sb.Append($"    [{LuaStr(slug)}] = {{ id = {LuaStr(slug)}, updatedAt = {LuaInt(t.UpdatedAt > 0 ? t.UpdatedAt : t.DeletedAt)}, deletedAt = {LuaInt(t.DeletedAt)} }},\n");
                        continue;
                    }
                    var order = t.RouteOrder is "hub_priority" or "strict_priority" or "guild" ? t.RouteOrder : "hub_priority";
                    sb.Append($"    [{LuaStr(slug)}] = {{\n");
                    sb.Append($"        id = {LuaStr(slug)},\n");
                    sb.Append($"        name = {LuaStr(t.Name)},\n");
                    sb.Append($"        routeOrder = {LuaStr(order)},\n");
                    sb.Append($"        updatedAt = {LuaInt(t.UpdatedAt)},\n");
                    sb.Append($"        updatedBy = {LuaStr(string.IsNullOrWhiteSpace(t.UpdatedBy) ? "Owner" : t.UpdatedBy)},\n");
                    sb.Append("        entries = {\n");
                    if (t.Entries != null)
                    {
                        for (int i = 0; i < t.Entries.Count; i++)
                        {
                            var e = t.Entries[i];
                            if (e == null) continue;
                            int prio = e.Priority > 0 ? e.Priority : (i + 1);
                            sb.Append($"            [{LuaInt(i + 1)}] = {{ guildKey = {LuaStr(SanitizeSafeKey(e.GuildKey, "post"))}, guildId = {LuaInt(e.GuildId)}, guildName = {LuaStr(e.GuildName)}, trader = {LuaStr(e.Trader)}, city = {LuaStr(e.City)}, zone = {LuaStr(e.Zone)}, isOutlaw = {LuaBool(e.IsOutlaw)}, amount = {LuaInt(e.Amount)}, priority = {LuaInt(prio)}, notes = {LuaStr(e.Notes)} }},\n");
                        }
                    }
                    sb.Append("        },\n");
                    sb.Append("    },\n");
                }
                sb.Append("}\n");
            }

            return (true, sb.ToString(), null);
        }
    }
}
