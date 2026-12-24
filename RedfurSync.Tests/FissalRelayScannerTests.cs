using System.IO;
using RedfurSync;
using Xunit;

namespace RedfurSync.Tests;

public sealed class FissalRelayScannerTests
{
    [Fact]
    public void IsFissalRelayFile_IdentifiesFissalFile()
    {
        Assert.True(FissalRelayScanner.IsFissalRelayFile("FissalRelay.lua"));
        Assert.True(FissalRelayScanner.IsFissalRelayFile("fissalrelay.lua"));
        Assert.False(FissalRelayScanner.IsFissalRelayFile("GS01Data.lua"));
        Assert.False(FissalRelayScanner.IsFissalRelayFile("PriceTableNA.lua"));
    }

    [Fact]
    public void ReadSaleIds_ParsesFormattedIds()
    {
        using var tempDir = new TemporaryDirectory();
        var sampleLua = @"
FissalRelay_SavedVariables = {
    [""sales""] = {
        [""10001""] = {
            [""id""] = ""10001"",
            [""price""] = 500,
            [""seller""] = ""@EchoTiger""
        },
        [""10002""] = {
            [""id""] = ""10002"",
            [""price""] = 1200,
            [""seller""] = ""@Fissal""
        }
    }
}
";
        var filePath = tempDir.WriteFile("FissalRelay.lua", sampleLua);
        var saleIds = FissalRelayScanner.ReadSaleIds(filePath, cancellationToken: TestContext.Current.CancellationToken);

        Assert.Equal(2, saleIds.Count);
        Assert.Contains("10001", saleIds);
        Assert.Contains("10002", saleIds);
    }

    [Fact]
    public void ReadSaleIds_ParsesEsoAllmanMultilineSavedVariables()
    {
        using var tempDir = new TemporaryDirectory();
        var sampleLua = @"
FissalRelay_SavedVariables =
{
    [""sales""] = 
    {
        [""4739095250142756864""] = 
        {
            [""guildId""] = 759181,
            [""price""] = 20000,
            [""id""] = ""4739095250142756864"",
        },
    },
    [""categorySync""] = 
    {
        [""sales""] = 
        {
            [""valid""] = true,
            [""generation""] = 255,
        },
    },
}
";
        var filePath = tempDir.WriteFile("FissalRelay.lua", sampleLua);
        var saleIds = FissalRelayScanner.ReadSaleIds(filePath, cancellationToken: TestContext.Current.CancellationToken);

        Assert.Single(saleIds);
        Assert.Contains("4739095250142756864", saleIds);
    }

    [Fact]
    public void ReadSaleIds_IgnoresDepositsBidsAndAuditsOutsideSalesBlock()
    {
        using var tempDir = new TemporaryDirectory();
        var sampleLua = @"
FissalRelay_SavedVariables = {
    [""deposits""] = {
        [""99001""] = {
            [""id""] = ""99001"",
            [""amount""] = 10000
        }
    },
    [""sales""] = {
        [""10001""] = {
            [""id""] = ""10001"",
            [""price""] = 500
        }
    },
    [""audits""] = {
        [""88001""] = {
            [""id""] = ""88001""
        }
    }
}
";
        var filePath = tempDir.WriteFile("FissalRelay.lua", sampleLua);
        var saleIds = FissalRelayScanner.ReadSaleIds(filePath, cancellationToken: TestContext.Current.CancellationToken);

        Assert.Single(saleIds);
        Assert.Contains("10001", saleIds);
        Assert.DoesNotContain("99001", saleIds);
        Assert.DoesNotContain("88001", saleIds);
    }

    [Fact]
    public void ReadSalesByIds_ExtractsDietEntriesWithoutIdOrGuildName_AndResolvesGuildName()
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
                [""knownTradingGuilds""] =
                {
                    [555111] = ""Tamriel Merchants Guild"",
                },
                [""sales""] =
                {
                    [""4739095250142756864""] =
                    {
                        [""timestamp""] = 1797966100,
                        [""guildId""] = 788815,
                        [""seller""] = ""@EchoTiger"",
                        [""buyer""] = ""@BuyerOne"",
                        [""itemLink""] = ""|H0:item:54173:30:1:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0|h[Dreugh Wax]|h"",
                        [""price""] = 25000,
                        [""quant""] = 2,
                        [""wasKiosk""] = true,
                    },
                    [""4739095250142756999""] =
                    {
                        [""timestamp""] = 1797966200,
                        [""guildId""] = 555111,
                        [""seller""] = ""@Fissal"",
                        [""buyer""] = ""@BuyerTwo"",
                        [""itemLink""] = ""|H0:item:54173:30:1:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0|h[Dreugh Wax]|h"",
                        [""price""] = 12000,
                        [""quant""] = 1,
                        [""wasKiosk""] = false,
                    },
                },
            },
        },
    },
}
";
        var filePath = tempDir.WriteFile("FissalRelay.lua", sampleLua);
        var ids = FissalRelayScanner.ReadSaleIds(filePath, cancellationToken: TestContext.Current.CancellationToken);
        Assert.Equal(2, ids.Count);

        var targetSet = new HashSet<string> { "4739095250142756864", "4739095250142756999" };
        var records = FissalRelayScanner.ReadSalesByIds(filePath, targetSet, TestContext.Current.CancellationToken);

        Assert.Equal(2, records.Count);
        var r1 = Assert.Single(records, r => r.Id == "4739095250142756864");
        Assert.Equal(788815, r1.GuildId);
        Assert.Equal("Redfur Trading Post", r1.GuildName);
        Assert.Equal("@EchoTiger", r1.Seller);
        Assert.Equal("@BuyerOne", r1.Buyer);
        Assert.Equal(25000, r1.Price);
        Assert.Equal(2, r1.Quant);
        Assert.True(r1.WasKiosk);

        var r2 = Assert.Single(records, r => r.Id == "4739095250142756999");
        Assert.Equal(555111, r2.GuildId);
        Assert.Equal("Tamriel Merchants Guild", r2.GuildName);
        Assert.False(r2.WasKiosk);
    }

    [Fact]
    public void ComputeNonSalesSyncDigest_IgnoresSalesAndCategorySyncUpdatedAt_DetectsDepositChanges()
    {
        using var tempDir = new TemporaryDirectory();
        string BuildLua(string extraSale, long updatedAt, long depositAmt) => $@"
FissalRelay_SavedVariables = {{
    [""sales""] = {{
        [""10001""] = {{ [""timestamp""] = 1797966100, [""price""] = 500, [""guildId""] = 788815 }},
        {extraSale}
    }},
    [""staff""] = {{
        [""bankDeposits""] = {{
            [""dep_1""] = {{ [""amount""] = {depositAmt}, [""depositor""] = ""@EchoTiger"" }},
        }},
        [""categorySync""] = {{
            [788815] = {{
                [""updatedAt""] = {updatedAt},
                [""isGreenBar""] = true,
            }},
        }},
    }},
}}";

        var f1 = tempDir.WriteFile("s1.lua", BuildLua("", 1797966100, 10000));
        var f2 = tempDir.WriteFile("s2.lua", BuildLua(@"[""10002""] = { [""timestamp""] = 1797966200, [""price""] = 900, [""guildId""] = 788815 },", 1797966999, 10000));
        var f3 = tempDir.WriteFile("s3.lua", BuildLua("", 1797966100, 25000));

        var (has1, d1) = FissalRelayScanner.ComputeNonSalesSyncDigest(f1, TestContext.Current.CancellationToken);
        var (has2, d2) = FissalRelayScanner.ComputeNonSalesSyncDigest(f2, TestContext.Current.CancellationToken);
        var (has3, d3) = FissalRelayScanner.ComputeNonSalesSyncDigest(f3, TestContext.Current.CancellationToken);

        Assert.True(has1);
        Assert.True(has2);
        Assert.True(has3);
        Assert.Equal(d1, d2);
        Assert.NotEqual(d1, d3);
    }

    [Fact]
    public void ReadSaleIds_And_ReadSalesByIds_SingleLineMinifiedSavedVariables_ExtractsAllRecords()
    {
        using var tempDir = new TemporaryDirectory();
        var minified = "FissalRelay_SavedVariables={[\"Default\"]={[\"@EchoTiger\"]={[\"$AccountWide\"]={[\"sales\"]={[\"4739095250142756864\"]={[\"timestamp\"]=1797966100,[\"guildId\"]=788815,[\"seller\"]=\"@EchoTiger\",[\"buyer\"]=\"@Buyer\",[\"itemLink\"]=\"|H0:item:54173:30:1:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0|h[Dreugh Wax]|h\",[\"price\"]=25000,[\"quant\"]=2,[\"wasKiosk\"]=true,},[\"4739095250142756999\"]={[\"timestamp\"]=1797966200,[\"guildId\"]=555111,[\"seller\"]=\"@Fissal\",[\"buyer\"]=\"@Two\",[\"itemLink\"]=\"|H0:item:54173:30:1:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0|h[Dreugh Wax]|h\",[\"price\"]=12000,[\"quant\"]=1,[\"wasKiosk\"]=false,},},[\"knownTradingGuilds\"]={[555111]=\"Tamriel Merchants Guild\",},},},},}";
        var filePath = tempDir.WriteFile("FissalRelay.lua", minified);

        var ids = FissalRelayScanner.ReadSaleIds(filePath, cancellationToken: TestContext.Current.CancellationToken);
        Assert.Equal(2, ids.Count);

        var recs = FissalRelayScanner.ReadSalesByIds(filePath, new HashSet<string>(ids), TestContext.Current.CancellationToken);
        Assert.Equal(2, recs.Count);
        var r1 = Assert.Single(recs, r => r.Id == "4739095250142756864");
        Assert.Equal("Redfur Trading Post", r1.GuildName);
        Assert.Equal(25000, r1.Price);
        Assert.True(r1.WasKiosk);
        var r2 = Assert.Single(recs, r => r.Id == "4739095250142756999");
        Assert.Equal("Tamriel Merchants Guild", r2.GuildName);
        Assert.Equal(12000, r2.Price);
    }

    [Fact]
    public void ComputeNonSalesSyncDigest_SingleLineMinifiedAndInlineBidsDeposits_ChangesDigestAndSetsHasContent()
    {
        using var tempDir = new TemporaryDirectory();
        var f1 = tempDir.WriteFile("m1.lua", "FissalRelay_SavedVariables={[\"Default\"]={[\"@E\"]={[\"$AccountWide\"]={[\"staff\"]={[\"bids\"]={[\"101\"]={[\"amount\"]=500000,},},},},},},}");
        var f2 = tempDir.WriteFile("m2.lua", "FissalRelay_SavedVariables={[\"Default\"]={[\"@E\"]={[\"$AccountWide\"]={[\"staff\"]={[\"bids\"]={[\"101\"]={[\"amount\"]=750000,},},},},},},}");
        var f3 = tempDir.WriteFile("m3.lua", "FissalRelay_SavedVariables={[\"staff\"]={[\"bankDeposits\"]={[\"d1\"]={[\"amount\"]=10000,},},},}");

        var (h1, d1) = FissalRelayScanner.ComputeNonSalesSyncDigest(f1, TestContext.Current.CancellationToken);
        var (h2, d2) = FissalRelayScanner.ComputeNonSalesSyncDigest(f2, TestContext.Current.CancellationToken);
        var (h3, d3) = FissalRelayScanner.ComputeNonSalesSyncDigest(f3, TestContext.Current.CancellationToken);

        Assert.True(h1);
        Assert.True(h2);
        Assert.True(h3);
        Assert.NotEqual(d1, d2);
        Assert.NotEqual(d1, d3);
    }

    [Fact]
    public void ReadSalesByIds_SingleLineInlineCompactSale_ExtractsAllFields()
    {
        using var tempDir = new TemporaryDirectory();
        var lua = @"
FissalRelay_SavedVariables = {
    [""sales""] = {
        [""4739095250142756864""] = { [""timestamp""] = 1797966100, [""guildId""] = 788815, [""seller""] = ""@EchoTiger"", [""buyer""] = ""@B"", [""itemLink""] = ""|H0:item:1:1|h[X]|h"", [""price""] = 25000, [""quant""] = 3, [""wasKiosk""] = true },
    },
}";
        var filePath = tempDir.WriteFile("FissalRelay.lua", lua);
        var records = FissalRelayScanner.ReadSalesByIds(filePath, new HashSet<string> { "4739095250142756864" }, TestContext.Current.CancellationToken);
        var r = Assert.Single(records);
        Assert.Equal("4739095250142756864", r.Id);
        Assert.Equal(788815, r.GuildId);
        Assert.Equal("Redfur Trading Post", r.GuildName);
        Assert.Equal(25000, r.Price);
        Assert.Equal(3, r.Quant);
        Assert.Equal(1797966100, r.Timestamp);
        Assert.True(r.WasKiosk);
    }

    [Fact]
    public void ReadSalesByIds_IgnoresNonGuildIntKeysAndResolvesGuildNameWhenSalesPrecedeKnownGuilds()
    {
        using var tempDir = new TemporaryDirectory();
        var lua = @"
FissalRelay_SavedVariables = {
    [""speedrun""] = {
        [555111] = ""NotAGuild"",
    },
    [""sales""] = {
        [""10001""] = { [""timestamp""] = 1797966100, [""guildId""] = 555111, [""price""] = 5000, [""seller""] = ""@A"" },
    },
    [""knownTradingGuilds""] = {
        [555111] = ""Real Guild"",
    },
}";
        var filePath = tempDir.WriteFile("FissalRelay.lua", lua);
        var recs = FissalRelayScanner.ReadSalesByIds(filePath, new HashSet<string> { "10001" }, TestContext.Current.CancellationToken);
        var r = Assert.Single(recs);
        Assert.Equal("Real Guild", r.GuildName);
    }

    [Fact]
    public void ReadSaleIds_IgnoresNumericKeysLongerThan20Digits_AndIgnoresAuditDomainsSales()
    {
        using var tempDir = new TemporaryDirectory();
        var lua = @"
FissalRelay_SavedVariables = {
    [""audit""] = {
        [""domains""] = {
            [""sales""] = {
                [""99999""] = { [""valid""] = true },
            },
        },
    },
    [""sales""] = {
        [""123456789012345678901""] = { [""timestamp""] = 1797966100, [""price""] = 100 },
        [""12345""] = { [""timestamp""] = 1797966100, [""price""] = 200 },
    },
}";
        var filePath = tempDir.WriteFile("FissalRelay.lua", lua);
        var ids = FissalRelayScanner.ReadSaleIds(filePath, cancellationToken: TestContext.Current.CancellationToken);
        var id = Assert.Single(ids);
        Assert.Equal("12345", id);
    }

    [Fact]
    public void ReadKiosksKnownGuildsAndVacancies_SingleLineMinifiedSavedVariables_ExtractsAllThreeTables()
    {
        using var tempDir = new TemporaryDirectory();
        var minified = "FissalRelay_SavedVariables={[\"Default\"]={[\"@EchoTiger\"]={[\"$AccountWide\"]={[\"kiosks\"]={[\"Nelvon Galen\"]={[\"trader\"]=\"Nelvon Galen\",[\"guildId\"]=788815,[\"guildName\"]=\"Redfur Trading Post\",[\"zone\"]=\"CRAGLORN\",[\"city\"]=\"Belkarth\",[\"timestamp\"]=1797966100,[\"source\"]=\"Chatter Recon\",},},[\"knownTradingGuilds\"]={[788815]=\"Redfur Trading Post\",[555111]=\"Tamriel Merchants Guild\",},[\"postFlipVacancies\"]={[\"1797966000|Rubyn Denile\"]={[\"weekStart\"]=1797966000,[\"trader\"]=\"Rubyn Denile\",[\"city\"]=\"Alinor\",[\"zone\"]=\"SUMMERSET\",[\"status\"]=\"vacant\",[\"firstVacantAt\"]=1797966100,[\"lastVacantAt\"]=1797966200,[\"displacedFromTrader\"]=\"OldTrader\",},},},},},}";
        var filePath = tempDir.WriteFile("FissalRelay.lua", minified);

        var (kiosks, known, vacancies) = KioskReconScanner.ReadKiosksKnownGuildsAndVacancies(filePath);
        var k = Assert.Single(kiosks);
        Assert.Equal("Nelvon Galen", k.Trader);
        Assert.Equal("Redfur Trading Post", k.GuildName);
        Assert.Equal(2, known.Count);
        Assert.Equal("Tamriel Merchants Guild", known[555111]);
        var v = Assert.Single(vacancies);
        Assert.Equal("Rubyn Denile", v.Trader);
        Assert.Equal("OldTrader", v.DisplacedFromTrader);
    }

    [Fact]
    public void ComputeNonSalesSyncDigest_DetectsRosterEventsAndMemberJoinDatesChanges()
    {
        using var tempDir = new TemporaryDirectory();
        var f1 = tempDir.WriteFile("r1.lua", "FissalRelay_SavedVariables={[\"Default\"]={[\"@E\"]={[\"$AccountWide\"]={[\"staff\"]={[\"rosterEvents\"]={[\"101\"]={[\"ts\"]=1797966100,[\"guildId\"]=788815,[\"kind\"]=\"join\",[\"actor\"]=\"@NewCat\",},},[\"memberJoinDates\"]={[788815]={[\"newcat\"]=1797966100,},},},},},},}");
        var f2 = tempDir.WriteFile("r2.lua", "FissalRelay_SavedVariables={[\"Default\"]={[\"@E\"]={[\"$AccountWide\"]={[\"staff\"]={[\"rosterEvents\"]={[\"101\"]={[\"ts\"]=1797966100,[\"guildId\"]=788815,[\"kind\"]=\"join\",[\"actor\"]=\"@NewCat\",},[\"102\"]={[\"ts\"]=1797966200,[\"guildId\"]=788815,[\"kind\"]=\"leave\",[\"actor\"]=\"@OldCat\",},},[\"memberJoinDates\"]={[788815]={[\"newcat\"]=1797966100,},},},},},},}");

        var (h1, d1) = FissalRelayScanner.ComputeNonSalesSyncDigest(f1, TestContext.Current.CancellationToken);
        var (h2, d2) = FissalRelayScanner.ComputeNonSalesSyncDigest(f2, TestContext.Current.CancellationToken);

        Assert.True(h1);
        Assert.True(h2);
        Assert.NotEqual(d1, d2);
    }

    [Fact]
    public void ComputeNonSalesSyncDigest_DetectsBidTemplatesAndDeleteTombstonesChanges()
    {
        using var tempDir = new TemporaryDirectory();
        var f1 = tempDir.WriteFile("t1.lua", "FissalRelay_SavedVariables={[\"Default\"]={[\"@chuchui\"]={[\"$AccountWide\"]={[\"bidTemplates\"]={[\"caravan_favs\"]={[\"name\"]=\"Caravan Favs\",[\"updatedAt\"]=1798070000,[\"entries\"]={[1]={[\"guildId\"]=822467,[\"trader\"]=\"Atazha\",[\"amount\"]=450000,},},},},[\"bidTemplateDeleted\"]={},},},},}");
        var f2 = tempDir.WriteFile("t2.lua", "FissalRelay_SavedVariables={[\"Default\"]={[\"@chuchui\"]={[\"$AccountWide\"]={[\"bidTemplates\"]={},[\"bidTemplateDeleted\"]={[\"caravan_favs\"]=1798070100,},},},},}");

        var (h1, d1) = FissalRelayScanner.ComputeNonSalesSyncDigest(f1, TestContext.Current.CancellationToken);
        var (h2, d2) = FissalRelayScanner.ComputeNonSalesSyncDigest(f2, TestContext.Current.CancellationToken);

        Assert.True(h1);
        Assert.True(h2);
        Assert.NotEqual(d1, d2);
    }
}
