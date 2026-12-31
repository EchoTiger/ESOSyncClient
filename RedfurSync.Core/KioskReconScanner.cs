using System;
using System.Collections.Generic;
using System.Text;
using System.Text.Json.Serialization;
using System.Threading;

namespace RedfurSync;

public sealed record KioskObservation
{
    [JsonPropertyName("trader")]
    public string Trader { get; init; } = "";

    [JsonPropertyName("guildId")]
    public int GuildId { get; init; }

    [JsonPropertyName("guildName")]
    public string GuildName { get; init; } = "";

    [JsonPropertyName("zone")]
    public string Zone { get; init; } = "";

    [JsonPropertyName("city")]
    public string City { get; init; } = "";

    [JsonPropertyName("x")]
    public string X { get; init; } = "0";

    [JsonPropertyName("y")]
    public string Y { get; init; } = "0";

    [JsonPropertyName("timestamp")]
    public long Timestamp { get; init; }

    [JsonPropertyName("observedBy")]
    public string ObservedBy { get; init; } = "";

    [JsonPropertyName("source")]
    public string Source { get; init; } = "";

    [JsonPropertyName("firstVacantAt")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public long? FirstVacantAt { get; init; }
}

public sealed record PostFlipVacancyRecord
{
    [JsonPropertyName("weekStart")]
    public long WeekStart { get; init; }

    [JsonPropertyName("trader")]
    public string Trader { get; init; } = "";

    [JsonPropertyName("city")]
    public string City { get; init; } = "";

    [JsonPropertyName("zone")]
    public string Zone { get; init; } = "";

    [JsonPropertyName("status")]
    public string Status { get; init; } = "vacant";

    [JsonPropertyName("firstVacantAt")]
    public long FirstVacantAt { get; init; }

    [JsonPropertyName("lastVacantAt")]
    public long LastVacantAt { get; init; }

    [JsonPropertyName("vacantObservedBy")]
    public string VacantObservedBy { get; init; } = "";

    [JsonPropertyName("vacantSource")]
    public string VacantSource { get; init; } = "";

    [JsonPropertyName("priorGuildName")]
    public string PriorGuildName { get; init; } = "";

    [JsonPropertyName("priorGuildId")]
    public int PriorGuildId { get; init; }

    [JsonPropertyName("claimedAt")]
    public long ClaimedAt { get; init; }

    [JsonPropertyName("claimedByGuildId")]
    public int ClaimedByGuildId { get; init; }

    [JsonPropertyName("claimedByGuildName")]
    public string ClaimedByGuildName { get; init; } = "";

    [JsonPropertyName("claimedObservedBy")]
    public string ClaimedObservedBy { get; init; } = "";

    [JsonPropertyName("claimSource")]
    public string ClaimSource { get; init; } = "";

    [JsonPropertyName("displacedFromTrader")]
    public string DisplacedFromTrader { get; init; } = "";

    [JsonPropertyName("displacedFromCity")]
    public string DisplacedFromCity { get; init; } = "";
}

public sealed record InactiveMember
{
    public string Name { get; init; } = "";
    public int Days { get; init; }
    public string Rank { get; init; } = "";
    public string Note { get; init; } = "";
}

public sealed record InactivityAudit
{
    public int GuildId { get; init; }
    public string GuildName { get; init; } = "";
    public int MinDays { get; init; }
    public long AuditedAt { get; init; }
    public int TotalMembers { get; init; }
    public int InactiveCount { get; init; }
    public List<InactiveMember> Members { get; init; } = new();
}

public static class KioskReconScanner
{
    public static List<KioskObservation> ReadKiosks(string filePath, CancellationToken cancellationToken = default)
    {
        return LuaStreamingReader.ReadKioskObservations(filePath, cancellationToken);
    }

    public static Dictionary<int, string> ReadKnownTradingGuilds(string filePath, CancellationToken cancellationToken = default)
    {
        return LuaStreamingReader.ReadKnownTradingGuilds(filePath, cancellationToken);
    }

    public static (List<KioskObservation> Kiosks, Dictionary<int, string> KnownGuilds) ReadKiosksAndKnownGuilds(string filePath, CancellationToken cancellationToken = default)
    {
        return LuaStreamingReader.ReadKiosksAndKnownGuilds(filePath, cancellationToken);
    }

    public static (List<KioskObservation> Kiosks, Dictionary<int, string> KnownGuilds, List<PostFlipVacancyRecord> PostFlipVacancies) ReadKiosksKnownGuildsAndVacancies(string filePath, CancellationToken cancellationToken = default)
    {
        return LuaStreamingReader.ReadKiosksKnownGuildsAndVacancies(filePath, cancellationToken);
    }

    public static string ExportInactivesCsv(InactivityAudit audit)
    {
        var sb = new StringBuilder();
        sb.AppendLine("DisplayName,DaysInactive,Rank,Note");

        foreach (var m in audit.Members)
        {
            var safeName = (m.Name ?? "").Replace("\"", "\"\"");
            var safeRank = (m.Rank ?? "").Replace("\"", "\"\"");
            var safeNote = (m.Note ?? "").Replace("\"", "\"\"");
            sb.AppendLine($"\"{safeName}\",{m.Days},\"{safeRank}\",\"{safeNote}\"");
        }

        return sb.ToString();
    }

    public static string ExportKiosksMarkdown(IEnumerable<KioskObservation> kiosks)
    {
        var sb = new StringBuilder();
        sb.AppendLine("| Kiosk Trader | Location / Zone | Holding Guild | Observed By | Time (UTC) |");
        sb.AppendLine("| :--- | :--- | :--- | :--- | :--- |");

        foreach (var k in kiosks)
        {
            var dateStr = k.Timestamp > 0
                ? DateTimeOffset.FromUnixTimeSeconds(k.Timestamp).ToString("yyyy-MM-dd HH:mm")
                : "Recent";
            var loc = string.IsNullOrEmpty(k.City) ? k.Zone : $"{k.City}, {k.Zone}";
            sb.AppendLine($"| **{k.Trader}** | {loc} | **{k.GuildName}** | `{k.ObservedBy}` | {dateStr} |");
        }

        return sb.ToString();
    }
}
