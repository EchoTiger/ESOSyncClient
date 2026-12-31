using System.Collections.Generic;
using System.IO;
using RedfurSync;
using Xunit;

namespace RedfurSync.Tests;

public sealed class KioskReconScannerTests
{
    [Fact]
    public void ReadKiosks_ParsesKioskObservations()
    {
        using var tempDir = new TemporaryDirectory();
        var sampleLua = @"
FissalRelay_SavedVariables = {
    [""kiosks""] = {
        [""Shuzug""] = {
            [""trader""] = ""Shuzug"",
            [""guildId""] = 2,
            [""guildName""] = ""Redfur Trading Post"",
            [""zone""] = ""Reaper's March"",
            [""city""] = ""Rawl'kha"",
            [""x""] = ""0.4567"",
            [""y""] = ""0.8912"",
            [""timestamp""] = 1725330000,
            [""observedBy""] = ""@EchoTiger"",
            [""source""] = ""Guild Finder Sweep""
        },
        [""Gals North-Wind""] = {
            [""trader""] = ""Gals North-Wind"",
            [""guildId""] = 3,
            [""guildName""] = ""Rawl'kha Traders"",
            [""zone""] = ""Deshaan"",
            [""city""] = ""Mournhold"",
            [""timestamp""] = 1725331000,
            [""observedBy""] = ""@Fissal""
        }
    },
    [""staff""] = {}
}
";
        var filePath = tempDir.WriteFile("FissalRelay.lua", sampleLua);
        var kiosks = KioskReconScanner.ReadKiosks(filePath, TestContext.Current.CancellationToken);

        Assert.Equal(2, kiosks.Count);
        var k1 = kiosks.Find(k => k.Trader == "Shuzug");
        Assert.NotNull(k1);
        Assert.Equal("Redfur Trading Post", k1.GuildName);
        Assert.Equal("Rawl'kha", k1.City);
        Assert.Equal("@EchoTiger", k1.ObservedBy);
        Assert.Equal("Guild Finder Sweep", k1.Source);

        var k2 = kiosks.Find(k => k.Trader == "Gals North-Wind");
        Assert.NotNull(k2);
        Assert.Equal("Rawl'kha Traders", k2.GuildName);
        Assert.Equal("Mournhold", k2.City);
    }

    [Fact]
    public void ReadKiosks_ParsesEsoAllmanMultilineSavedVariablesAndKnownGuilds()
    {
        using var tempDir = new TemporaryDirectory();
        var sampleLua = @"
FissalRelay_SavedVariables =
{
    [""Default""] =
    {
        [""@EchoTiger""] =
        {
            [""$AccountWide""] =
            {
                [""kiosks""] = 
                {
                    [""Shakh""] = 
                    {
                        [""observedBy""] = ""@EchoTiger"",
                        [""guildId""] = 818373,
                        [""city""] = ""Shornhelm"",
                        [""zone""] = ""RIVENSPIRE"",
                        [""guildName""] = ""TeaMugs and Axes"",
                        [""x""] = ""0.0000"",
                        [""timestamp""] = 1792010338,
                        [""trader""] = ""Shakh"",
                        [""y""] = ""0.0000"",
                        [""source""] = ""Guild Finder Sweep"",
                    },
                    [""Lhotahir""] = 
                    {
                        [""observedBy""] = ""@EchoTiger"",
                        [""guildId""] = 723087,
                        [""city""] = ""Rimmen"",
                        [""zone""] = ""NORTHERN ELSWEYR"",
                        [""guildName""] = ""Redfur Caravan"",
                        [""timestamp""] = 1792010345,
                        [""trader""] = ""Lhotahir"",
                        [""source""] = ""Owned Guild Stall"",
                    },
                },
                [""knownTradingGuilds""] = 
                {
                    [21505] = ""Skooma Dealers"",
                    [732163] = ""Fort Knocks Trading"",
                },
            },
        },
    },
}
";
        var filePath = tempDir.WriteFile("FissalRelay.lua", sampleLua);
        var kiosks = KioskReconScanner.ReadKiosks(filePath, TestContext.Current.CancellationToken);
        var knownGuilds = KioskReconScanner.ReadKnownTradingGuilds(filePath, TestContext.Current.CancellationToken);

        Assert.Equal(2, kiosks.Count);
        var k1 = kiosks.Find(k => k.Trader == "Shakh");
        Assert.NotNull(k1);
        Assert.Equal(818373, k1.GuildId);
        Assert.Equal("TeaMugs and Axes", k1.GuildName);
        Assert.Equal("Shornhelm", k1.City);
        Assert.Equal("Guild Finder Sweep", k1.Source);

        var k2 = kiosks.Find(k => k.Trader == "Lhotahir");
        Assert.NotNull(k2);
        Assert.Equal(723087, k2.GuildId);
        Assert.Equal("Redfur Caravan", k2.GuildName);
        Assert.Equal("Owned Guild Stall", k2.Source);

        Assert.Equal(2, knownGuilds.Count);
        Assert.Equal("Skooma Dealers", knownGuilds[21505]);
        Assert.Equal("Fort Knocks Trading", knownGuilds[732163]);
    }

    [Fact]
    public void ReadKiosks_HandlesEscapedStringsAndComments()
    {
        using var tempDir = new TemporaryDirectory();
        var sampleLua = @"
-- Initial comment with braces { }
FissalRelay_SavedVariables = {
    [""kiosks""] = {
        [""Trader Special""] = {
            [""trader""] = ""Trader Special"",
            [""guildId""] = 10,
            [""guildName""] = ""Redfur Dealers"",
            [""zone""] = ""Craglorn"",
            [""city""] = ""Belkarth {Upper}"",
            [""timestamp""] = 1725332000,
            [""observedBy""] = ""@Tester""
        }
    },
    [""sales""] = {
        -- thousands of sales lines that should be ignored
    }
}
";
        var filePath = tempDir.WriteFile("FissalRelay.lua", sampleLua);
        var kiosks = KioskReconScanner.ReadKiosks(filePath, TestContext.Current.CancellationToken);

        Assert.Single(kiosks);
        var k = kiosks[0];
        Assert.Equal("Trader Special", k.Trader);
        Assert.Equal("Redfur Dealers", k.GuildName);
        Assert.Equal("Belkarth {Upper}", k.City);
    }

    [Fact]
    public void ExportKiosksMarkdown_ProducesMarkdownTable()
    {
        var kiosks = new List<KioskObservation>
        {
            new KioskObservation
            {
                Trader = "Shuzug",
                City = "Rawl'kha",
                Zone = "Reaper's March",
                GuildName = "Redfur Trading Post",
                ObservedBy = "@EchoTiger",
                Timestamp = 1725330000
            }
        };

        var md = KioskReconScanner.ExportKiosksMarkdown(kiosks);
        Assert.Contains("| Kiosk Trader | Location / Zone | Holding Guild | Observed By | Time (UTC) |", md);
        Assert.Contains("**Shuzug**", md);
        Assert.Contains("Rawl'kha, Reaper's March", md);
        Assert.Contains("**Redfur Trading Post**", md);
        Assert.Contains("`@EchoTiger`", md);
    }

    [Fact]
    public void ExportInactivesCsv_ProducesValidCsv()
    {
        var audit = new InactivityAudit
        {
            GuildName = "Redfur Trading Post",
            GuildId = 2,
            MinDays = 14,
            Members = new List<InactiveMember>
            {
                new InactiveMember { Name = "@OldPlayer", Days = 35, Rank = "Merchant", Note = "Vacation" },
                new InactiveMember { Name = "@Sleepy", Days = 18, Rank = "Member", Note = "" }
            }
        };

        var csv = KioskReconScanner.ExportInactivesCsv(audit);
        Assert.Contains("DisplayName,DaysInactive,Rank,Note", csv);
        Assert.Contains("\"@OldPlayer\",35,\"Merchant\",\"Vacation\"", csv);
        Assert.Contains("\"@Sleepy\",18,\"Member\",\"\"", csv);
    }

    [Fact]
    public void ReadKiosksAndKnownGuilds_SinglePass_ParsesBothInStandardAndReverseKeyOrder()
    {
        using var tempDir = new TemporaryDirectory();
        var forwardLua = @"
FissalRelay_SavedVariables = {
    [""Default""] = {
        [""@EchoTiger""] = {
            [""$AccountWide""] = {
                [""kiosks""] = {
                    [""Shuzug""] = {
                        [""trader""] = ""Shuzug"",
                        [""guildId""] = 2,
                        [""guildName""] = ""Redfur Trading Post"",
                        [""zone""] = ""Reaper's March"",
                        [""city""] = ""Rawl'kha"",
                        [""timestamp""] = 1725330000,
                        [""observedBy""] = ""@EchoTiger"",
                        [""source""] = ""Guild Finder Sweep""
                    }
                },
                -- Nested noise table between kiosks and knownTradingGuilds
                [""sales""] = {
                    [1] = { [""item""] = ""Chromium Plating {Rare}"", [""price""] = 85000 }
                },
                [""knownTradingGuilds""] = {
                    [2] = ""Redfur Trading Post"",
                    [732163] = ""Fort Knocks Trading""
                }
            }
        }
    }
}";
        var forwardPath = tempDir.WriteFile("forward.lua", forwardLua);
        var (kiosks1, guilds1) = KioskReconScanner.ReadKiosksAndKnownGuilds(forwardPath, TestContext.Current.CancellationToken);

        Assert.Single(kiosks1);
        Assert.Equal("Shuzug", kiosks1[0].Trader);
        Assert.Equal("Redfur Trading Post", kiosks1[0].GuildName);
        Assert.Equal(2, guilds1.Count);
        Assert.Equal("Redfur Trading Post", guilds1[2]);
        Assert.Equal("Fort Knocks Trading", guilds1[732163]);

        var reverseLua = @"
FissalRelay_SavedVariables = {
    [""knownTradingGuilds""] = {
        [21505] = ""Skooma Dealers""
    },
    [""audit""] = { [""nested""] = { [""ok""] = true } },
    [""kiosks""] = {
        [""Lhotahir""] = {
            [""trader""] = ""Lhotahir"",
            [""guildId""] = 723087,
            [""guildName""] = ""Redfur Caravan"",
            [""city""] = ""Rimmen"",
            [""zone""] = ""Northern Elsweyr"",
            [""timestamp""] = 1792010345
        }
    }
}";
        var reversePath = tempDir.WriteFile("reverse.lua", reverseLua);
        var (kiosks2, guilds2) = KioskReconScanner.ReadKiosksAndKnownGuilds(reversePath, TestContext.Current.CancellationToken);

        Assert.Single(kiosks2);
        Assert.Equal("Lhotahir", kiosks2[0].Trader);
        Assert.Equal("Redfur Caravan", kiosks2[0].GuildName);
        Assert.Single(guilds2);
        Assert.Equal("Skooma Dealers", guilds2[21505]);
    }

    [Fact]
    public void ReadKiosksKnownGuildsAndVacancies_ParsesPostFlipVacanciesAndClaimTransitions()
    {
        using var tempDir = new TemporaryDirectory();
        var sampleLua = @"
FissalRelay_SavedVariables = {
    [""Default""] = {
        [""@EchoTiger""] = {
            [""$AccountWide""] = {
                [""kiosks""] = {
                    [""Qanliz""] = {
                        [""trader""] = ""Qanliz"",
                        [""guildId""] = 41505,
                        [""guildName""] = ""The Silk Road"",
                        [""city""] = ""Abah's Landing"",
                        [""zone""] = ""HEWS BANE"",
                        [""timestamp""] = 1797364000,
                        [""firstVacantAt""] = 1797361878,
                        [""source""] = ""Guild Finder Sweep [PostFlipVacant@1797361878]""
                    }
                },
                [""postFlipVacancies""] = {
                    [""1797361200|Qanliz""] = {
                        [""weekStart""] = 1797361200,
                        [""trader""] = ""Qanliz"",
                        [""city""] = ""Abah's Landing"",
                        [""zone""] = ""HEWS BANE"",
                        [""status""] = ""claimed"",
                        [""firstVacantAt""] = 1797361878,
                        [""lastVacantAt""] = 1797361898,
                        [""vacantObservedBy""] = ""@EchoTiger"",
                        [""vacantSource""] = ""Reticle Recon"",
                        [""priorGuildName""] = ""Akekios"",
                        [""priorGuildId""] = 926927,
                        [""claimedAt""] = 1797364000,
                        [""claimedByGuildId""] = 41505,
                        [""claimedByGuildName""] = ""The Silk Road"",
                        [""claimSource""] = ""Guild Finder Sweep"",
                        [""displacedFromTrader""] = ""Alareth"",
                        [""displacedFromCity""] = ""Voljar Meadery""
                    }
                },
                [""knownTradingGuilds""] = {
                    [41505] = ""The Silk Road""
                }
            }
        }
    }
}";
        var filePath = tempDir.WriteFile("vacancies.lua", sampleLua);
        var (kiosks, guilds, vacancies) = KioskReconScanner.ReadKiosksKnownGuildsAndVacancies(filePath, TestContext.Current.CancellationToken);

        Assert.Single(kiosks);
        Assert.Equal("Qanliz", kiosks[0].Trader);
        Assert.Equal(1797361878L, kiosks[0].FirstVacantAt);

        Assert.Single(guilds);
        Assert.Equal("The Silk Road", guilds[41505]);

        Assert.Single(vacancies);
        var v = vacancies[0];
        Assert.Equal(1797361200L, v.WeekStart);
        Assert.Equal("Qanliz", v.Trader);
        Assert.Equal("claimed", v.Status);
        Assert.Equal(1797361878L, v.FirstVacantAt);
        Assert.Equal(1797364000L, v.ClaimedAt);
        Assert.Equal(41505, v.ClaimedByGuildId);
        Assert.Equal("The Silk Road", v.ClaimedByGuildName);
        Assert.Equal("Akekios", v.PriorGuildName);
        Assert.Equal("Alareth", v.DisplacedFromTrader);
    }
}
