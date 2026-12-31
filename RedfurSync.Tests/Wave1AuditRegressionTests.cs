using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using NSec.Cryptography;
using RedfurSync;
using Xunit;

namespace RedfurSync.Tests;

[Collection("Serial")]
public sealed class Wave1AuditRegressionTests
{
    private static byte[] SignEd25519(Key key, byte[] payload) =>
        SignatureAlgorithm.Ed25519.Sign(key, payload);

    // ── CamelCase JSON Serialization Contracts ──────────────────────────────

    [Fact]
    public void KioskObservationAndPostFlipVacancyRecord_SerializeWithCamelCasePropertyNames()
    {
        var kiosk = new KioskObservation
        {
            Trader = "Nelvon Galen",
            GuildId = 788815,
            GuildName = "Redfur Trading Post",
            Zone = "CRAGLORN",
            City = "Belkarth",
            X = "0.51",
            Y = "0.62",
            Timestamp = 1797966100,
            FirstVacantAt = 1797965000,
            ObservedBy = "@EchoTiger",
            Source = "Reticle Recon"
        };
        var vacancy = new PostFlipVacancyRecord
        {
            WeekStart = 1797966000,
            Trader = "Rubyn Denile",
            City = "Alinor",
            Zone = "SUMMERSET",
            Status = "claimed",
            FirstVacantAt = 1797966100,
            LastVacantAt = 1797966200,
            VacantObservedBy = "@EchoTiger",
            VacantSource = "Reticle Recon",
            PriorGuildName = "Old Guild",
            PriorGuildId = 12345,
            ClaimedAt = 1797966300,
            ClaimedByGuildId = 788815,
            ClaimedByGuildName = "Redfur Trading Post",
            ClaimSource = "Guild Finder Sweep",
            DisplacedFromTrader = "Atazha",
            DisplacedFromCity = "Rawl'kha"
        };

        using var kioskDoc = JsonDocument.Parse(JsonSerializer.Serialize(kiosk));
        var kRoot = kioskDoc.RootElement;
        foreach (var prop in new[] { "trader", "guildId", "guildName", "zone", "city", "x", "y", "timestamp", "firstVacantAt", "observedBy", "source" })
            Assert.True(kRoot.TryGetProperty(prop, out _), $"Expected camelCase property '{prop}' on KioskObservation.");
        Assert.False(kRoot.TryGetProperty("Trader", out _));
        Assert.False(kRoot.TryGetProperty("GuildName", out _));

        using var vacDoc = JsonDocument.Parse(JsonSerializer.Serialize(vacancy));
        var vRoot = vacDoc.RootElement;
        foreach (var prop in new[]
        {
            "weekStart", "trader", "city", "zone", "status", "firstVacantAt", "lastVacantAt",
            "vacantObservedBy", "vacantSource", "priorGuildName", "priorGuildId",
            "claimedAt", "claimedByGuildId", "claimedByGuildName", "claimSource",
            "displacedFromTrader", "displacedFromCity"
        })
        {
            Assert.True(vRoot.TryGetProperty(prop, out _), $"Expected camelCase property '{prop}' on PostFlipVacancyRecord.");
        }
        Assert.False(vRoot.TryGetProperty("WeekStart", out _));
        Assert.False(vRoot.TryGetProperty("DisplacedFromTrader", out _));
    }

    // ── LuaStreamingLexer & Single-Pass Scanner Hardening ───────────────────

    [Fact]
    public void LuaStreamingLexer_BareIdentifierArrayValuesAndMultiLevelLongStrings_PreserveTableDepth()
    {
        using var tmp = new TemporaryDirectory();
        var lua = @"
FissalRelay_SavedVariables = {
    [""flags""] = { true, false, nil, true },
    [""notes""] = [==[contains ]=] and } and [""kiosks""] inside long string]==],
    [""hexAndDec""] = { [1] = 0x1A, [2] = 0x1p4, [3] = 42 },
    [""kiosks""] = {
        [""Atazha""] = {
            [""trader""] = ""Atazha"",
            [""guildId""] = 822467,
            [""guildName""] = ""Redfur Caravan"",
            [""city""] = ""Rawl'kha"",
            [""zone""] = ""Reaper's March"",
            [""timestamp""] = 1797966500,
        },
    },
    [""sales""] = {
        [""4739095250142756901""] = {
            [""timestamp""] = 1797966500,
            [""guildId""] = 822467,
            [""price""] = 15000,
        },
    },
}
";
        var path = tmp.WriteFile("FissalRelay.lua", lua);
        var ct = TestContext.Current.CancellationToken;

        var meta = FissalRelayScanner.ScanSyncMetadata(path, cancellationToken: ct);
        Assert.Single(meta.Kiosks);
        Assert.Equal("Atazha", meta.Kiosks[0].Trader);
        Assert.Equal("Redfur Caravan", meta.Kiosks[0].GuildName);
        Assert.Single(meta.SaleIds);
        Assert.Contains("4739095250142756901", meta.SaleIds);

        // Verify decimal number does NOT consume trailing hex-letter identifier
        var tokFile = tmp.WriteFile("tok.lua", "123abc");
        using var tok = new LuaSavedVarsTokenizer(tokFile, ct);
        Assert.Equal(LuaTokenKind.Number, tok.NextToken());
        Assert.Equal("123", tok.CurrentText);
        Assert.Equal(LuaTokenKind.Identifier, tok.NextToken());
        Assert.Equal("abc", tok.CurrentText);
    }

    [Fact]
    public void FissalRelayScanner_ScanSyncMetadata_MatchesIndividualScanners()
    {
        using var tmp = new TemporaryDirectory();
        var lua = @"
FissalRelay_SavedVariables = {
    [""Default""] = {
        [""@EchoTiger""] = {
            [""$AccountWide""] = {
                [""kiosks""] = {
                    [""Nelvon Galen""] = {
                        [""trader""] = ""Nelvon Galen"",
                        [""guildId""] = 788815,
                        [""guildName""] = ""Redfur Trading Post"",
                        [""timestamp""] = 1797966100,
                    },
                },
                [""knownTradingGuilds""] = {
                    [788815] = ""Redfur Trading Post"",
                },
                [""postFlipVacancies""] = {
                    [""1797966000|Rubyn Denile""] = {
                        [""weekStart""] = 1797966000,
                        [""trader""] = ""Rubyn Denile"",
                        [""status""] = ""vacant"",
                        [""firstVacantAt""] = 1797966100,
                    },
                },
                [""sales""] = {
                    [""10001""] = { [""timestamp""] = 1797966100, [""guildId""] = 788815, [""price""] = 5000 },
                    [""10002""] = { [""timestamp""] = 1797966200, [""guildId""] = 788815, [""price""] = 9000 },
                },
                [""staff""] = {
                    [""bankDeposits""] = {
                        [""d1""] = { [""amount""] = 25000, [""flags""] = { true, false, nil } },
                    },
                },
            },
        },
    },
}";
        var path = tmp.WriteFile("FissalRelay.lua", lua);
        var ct = TestContext.Current.CancellationToken;

        var meta = FissalRelayScanner.ScanSyncMetadata(path, cancellationToken: ct);
        var (kiosks, guilds, vacancies) = KioskReconScanner.ReadKiosksKnownGuildsAndVacancies(path, ct);
        var saleIds = FissalRelayScanner.ReadSaleIds(path, cancellationToken: ct);
        var (hasStaff, digest) = FissalRelayScanner.ComputeNonSalesSyncDigest(path, ct);

        Assert.Equal(kiosks.Count, meta.Kiosks.Count);
        Assert.Equal(kiosks[0].Trader, meta.Kiosks[0].Trader);
        Assert.Equal(guilds.Count, meta.KnownGuilds.Count);
        Assert.Equal(vacancies.Count, meta.PostFlipVacancies.Count);
        Assert.Equal(saleIds.OrderBy(x => x), meta.SaleIds.OrderBy(x => x));
        Assert.Equal(hasStaff, meta.HasStaffContent);
        Assert.Equal(digest, meta.StaffDigest);
    }

    [Fact]
    public void KioskReconScanner_CancelledToken_ThrowsOperationCanceledException()
    {
        using var tmp = new TemporaryDirectory();
        var path = tmp.WriteFile("FissalRelay.lua", "FissalRelay_SavedVariables = { [\"kiosks\"] = { [\"A\"] = { [\"trader\"] = \"A\" } } }");
        using var cts = new CancellationTokenSource();
        cts.Cancel();

        Assert.Throws<OperationCanceledException>(() => KioskReconScanner.ReadKiosks(path, cts.Token));
        Assert.Throws<OperationCanceledException>(() => KioskReconScanner.ReadKiosksKnownGuildsAndVacancies(path, cts.Token));
    }

    // ── AppConfig Transient Lock Non-Wipe & VisualFxConfig ──────────────────

    [Fact]
    public void AppConfig_LoadFromPathLocked_TransientIOExceptionDoesNotOverwriteOrCorruptExistingConfig()
    {
        using var tmp = new TemporaryDirectory();
        var cfgPath = Path.Combine(tmp.Path, "config.json");
        const string originalContent = "{\"DisplayName\":\"PreserveMe\",\"DebounceMs\":4000,\"AppScale\":1.25}";
        File.WriteAllText(cfgPath, originalContent);

        if (OperatingSystem.IsWindows())
        {
            using (new FileStream(cfgPath, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            {
                var (loaded, fault) = AppConfig.LoadFromPathLocked(cfgPath);
                Assert.NotNull(loaded);
                Assert.True(fault.HasValue);
                Assert.Contains("preserved", fault.Value.Message, StringComparison.OrdinalIgnoreCase);
            }

            Assert.Equal(originalContent, File.ReadAllText(cfgPath));
            Assert.False(File.Exists(cfgPath + ".corrupted.bak"));
        }

        // True JsonException MUST create .corrupted.bak and reset cleanly
        File.WriteAllText(cfgPath, "{ invalid json !!!");
        var (recovered, jsonFault) = AppConfig.LoadFromPathLocked(cfgPath);
        Assert.NotNull(recovered);
        Assert.True(jsonFault.HasValue);
        Assert.True(File.Exists(cfgPath + ".corrupted.bak"));
    }

    [Fact]
    public void AppConfig_AppScaleClamp_UnifiedTo075And175()
    {
        var cfg = new AppConfig();
        cfg.AppScale = 0.25f;
        Assert.Equal(0.75f, cfg.AppScale);
        cfg.AppScale = 3.0f;
        Assert.Equal(1.75f, cfg.AppScale);
        cfg.AppScale = float.NaN;
        Assert.Equal(1.0f, cfg.AppScale);
    }

    [Fact]
    public void VisualFxConfig_ReducedMotionProvider_ForcesEffectiveModeLow()
    {
        var prevProvider = VisualFxConfig.ReducedMotionProvider;
        var prevMode = VisualFxConfig.CurrentMode;
        try
        {
            VisualFxConfig.SetMode(FidelityMode.High);
            VisualFxConfig.ReducedMotionProvider = () => false;
            Assert.Equal(FidelityMode.High, VisualFxConfig.CurrentMode);
            Assert.Equal(FidelityMode.High, VisualFxConfig.EffectiveMode);
            Assert.False(VisualFxConfig.ReducedMotionEnabled);

            VisualFxConfig.ReducedMotionProvider = () => true;
            Assert.True(VisualFxConfig.ReducedMotionEnabled);
            Assert.Equal(FidelityMode.High, VisualFxConfig.CurrentMode);
            Assert.Equal(FidelityMode.Low, VisualFxConfig.EffectiveMode);
        }
        finally
        {
            VisualFxConfig.ReducedMotionProvider = prevProvider;
            VisualFxConfig.SetMode(prevMode);
        }
    }

    // ── FileWatcherService & UploadService Hardening ────────────────────────

    [Fact]
    public async Task FileWatcherService_RemoveCompletedJobs_NotifiesOutsideLockAndDisposesCts()
    {
        using var tmp = new TemporaryDirectory();
        var file = tmp.WriteFile("source/PriceTableNA.lua", "payload-done");
        var spoolPath = tmp.CreateDirectory("spool");
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/api/relay/v1/files",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "Fixture"
        };
        using var uploader = new UploadService(config, FakeHttpMessageHandler.Returning(HttpStatusCode.OK), FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { });

        await watcher.EnqueueFileForTestAsync(file);
        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (DateTime.UtcNow < deadline && !watcher.GetJobsSnapshot().Any(j => j.Status == UploadStatus.Done))
            await Task.Delay(25, TestContext.Current.CancellationToken);

        var doneJob = Assert.Single(watcher.GetJobsSnapshot());
        Assert.Equal(UploadStatus.Done, doneJob.Status);

        bool reenteredFromOtherThreadWithoutDeadlock = false;
        watcher.JobsChanged += () =>
        {
            // Run on a thread-pool thread synchronously inside JobsChanged:
            // would deadlock immediately if RemoveCompletedJobs held _jobLock while raising JobsChanged!
            var crossThreadTask = Task.Run(() => watcher.GetJobsSnapshot().Length);
            Assert.True(crossThreadTask.Wait(TimeSpan.FromSeconds(2)));
            reenteredFromOtherThreadWithoutDeadlock = crossThreadTask.Result == 0;
        };

        int removed = watcher.RemoveCompletedJobs();
        Assert.Equal(1, removed);
        Assert.True(reenteredFromOtherThreadWithoutDeadlock);
        Assert.Throws<ObjectDisposedException>(() => _ = doneJob.Cts.Token);
    }

    [Fact]
    public async Task FileWatcherService_OverflowRecovery_IsolatesSavedVarsFromLogWatcher()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("live");
        var savedVars = tmp.CreateDirectory("live/SavedVariables");
        tmp.CreateDirectory("live/Logs");
        File.WriteAllText(Path.Combine(savedVars, "RaffleGold.lua"), "recovered-payload");
        var spoolPath = tmp.CreateDirectory("spool");

        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/api/relay/v1/files",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "Fixture"
        };
        using var uploader = new UploadService(config, FakeHttpMessageHandler.Returning(HttpStatusCode.OK), FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { })
        {
            WatchRootProvider = () => liveDir
        };

        // Hold log-watcher recovery pending with a long delay while triggering SavedVariables overflow recovery concurrently.
        // Prior shared flag caused SavedVariables recovery to be silently dropped!
        var slowLogRecovery = watcher.RecoverLogWatcherAsync(TimeSpan.FromSeconds(10));
        await watcher.RecoverSavedVarsWatcherAsync(TimeSpan.FromMilliseconds(20));

        Assert.Equal(1, watcher.ActiveWatcherCount);
        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (DateTime.UtcNow < deadline && !watcher.GetJobsSnapshot().Any(j => j.FileName == "RaffleGold.lua" && j.Status == UploadStatus.Done))
            await Task.Delay(25, TestContext.Current.CancellationToken);

        Assert.Contains(watcher.GetJobsSnapshot(), j => j.FileName == "RaffleGold.lua" && j.Status == UploadStatus.Done);
        await watcher.DisposeAsync();
        await slowLogRecovery;
    }

    [Fact]
    public void FileWatcherService_MarkUpdateApplyFailed_BumpsVersionAndSetsFailedState()
    {
        using var tmp = new TemporaryDirectory();
        var config = new AppConfig { ServerUrl = "https://relay.invalid/api/relay/v1/files", DeviceToken = "rfr_token" };
        using var uploader = new UploadService(config, FakeHttpMessageHandler.Returning(HttpStatusCode.OK), FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, tmp.CreateDirectory("spool"), _ => { });

        var job = new UploadJob { IsUpdate = true, Status = UploadStatus.UpdateReady };
        long before = watcher.CurrentJobVersion;
        watcher.MarkUpdateApplyFailed(job, "Executable locked");

        Assert.Equal(UploadStatus.Failed, job.Status);
        Assert.Equal("Executable locked", job.ErrorMessage);
        Assert.True(watcher.CurrentJobVersion > before);
    }

    [Fact]
    public async Task UploadService_NonTransientHttp4xx_DoesNotRetry_AndScrubsLocalPathsInTelemetry()
    {
        using var tmp = new TemporaryDirectory();
        var file = tmp.WriteFile("source/PriceTableNA.lua", "payload");
        var spoolPath = tmp.CreateDirectory("spool");

        int uploadAttempts = 0;
        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            var path = req.RequestUri?.AbsolutePath ?? "";
            if (path.EndsWith("/files", StringComparison.OrdinalIgnoreCase))
            {
                Interlocked.Increment(ref uploadAttempts);
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Forbidden)
                {
                    Content = new StringContent("{\"error\":\"Device token revoked\"}", Encoding.UTF8, "application/json")
                });
            }
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Created));
        });

        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload", // also verifies legacy /upload is rewritten to /api/relay/v1/files
            DeviceToken = "rfr_revoked_token",
            DisplayName = "Fixture"
        };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { });

        await watcher.EnqueueFileForTestAsync(file);
        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (DateTime.UtcNow < deadline && !watcher.GetJobsSnapshot().Any(j => j.Status == UploadStatus.Failed))
            await Task.Delay(25, TestContext.Current.CancellationToken);

        // Must NOT burn 3 retries on HTTP 403 PermanentError
        Assert.Equal(1, Volatile.Read(ref uploadAttempts));
        Assert.All(handler.Requests, r => Assert.DoesNotContain("/upload", r.Uri!.AbsolutePath, StringComparison.OrdinalIgnoreCase));

        // Verify ScrubLocalPaths redacts Windows drive paths, UNC paths, and Unix home paths
        string rawWin = @"Could not read C:\Users\EchoSecret\Documents\Elder Scrolls Online\live\SavedVariables\FissalRelay.lua";
        string scrubbedWin = UploadService.ScrubLocalPaths(rawWin);
        Assert.DoesNotContain("EchoSecret", scrubbedWin, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain(@"C:\Users", scrubbedWin, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("[redacted-path]", scrubbedWin, StringComparison.Ordinal);

        string rawUnc = @"Share failed at \\nas01\private\share.lua";
        string scrubbedUnc = UploadService.ScrubLocalPaths(rawUnc);
        Assert.DoesNotContain("nas01", scrubbedUnc, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("[redacted-path]", scrubbedUnc, StringComparison.Ordinal);

        string rawUnix = "Could not open /home/secretuser/eso/FissalRelay.lua";
        string scrubbedUnix = UploadService.ScrubLocalPaths(rawUnix);
        Assert.DoesNotContain("secretuser", scrubbedUnix, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("[redacted-path]", scrubbedUnix, StringComparison.Ordinal);
    }

    [Fact]
    public async Task UploadService_PingAsync_RejectsHtmlFallbackAndAcceptsValidJson()
    {
        var htmlHandler = new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new StringContent("<!DOCTYPE html><html><body>SPA</body></html>", Encoding.UTF8, "text/html")
        }));
        var pairedCfg = new AppConfig { ServerUrl = "https://relay.invalid/upload", DeviceToken = "rfr_paired_token" };
        using var htmlUploader = new UploadService(pairedCfg, htmlHandler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        var (okHtml, _) = await htmlUploader.PingAsync(TestContext.Current.CancellationToken);
        Assert.False(okHtml);

        var okHandler = new FakeHttpMessageHandler((req, _) =>
        {
            Assert.EndsWith("/api/relay/v1/health", req.RequestUri!.AbsolutePath, StringComparison.OrdinalIgnoreCase);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent("{\"ok\":true,\"version\":\"2.5.0\"}", Encoding.UTF8, "application/json")
            });
        });
        using var okUploader = new UploadService(pairedCfg, okHandler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        var (okPaired, _) = await okUploader.PingAsync(TestContext.Current.CancellationToken);
        Assert.True(okPaired);

        // Unpaired pings /api/relay/v1/download and accepts JSON with clientVersion
        var unpairedCfg = new AppConfig { ServerUrl = "https://relay.invalid/upload", DeviceToken = "" };
        var unpairedHandler = new FakeHttpMessageHandler((req, _) =>
        {
            Assert.EndsWith("/api/relay/v1/download", req.RequestUri!.AbsolutePath, StringComparison.OrdinalIgnoreCase);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent("{\"clientVersion\":\"2.5.0\"}", Encoding.UTF8, "application/json")
            });
        });
        using var unpairedUploader = new UploadService(unpairedCfg, unpairedHandler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        var (okUnpaired, _) = await unpairedUploader.PingAsync(TestContext.Current.CancellationToken);
        Assert.True(okUnpaired);
    }

    [Fact]
    public async Task UploadService_UploadKioskObservations_ChunksVacanciesOver1000WithoutTruncation()
    {
        var vacancyBatchCounts = new List<int>();
        var handler = new FakeHttpMessageHandler(async (req, ct) =>
        {
            var json = await req.Content!.ReadAsStringAsync(ct);
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.TryGetProperty("postFlipVacancies", out var arr))
                vacancyBatchCounts.Add(arr.GetArrayLength());
            return new HttpResponseMessage(HttpStatusCode.OK);
        });

        var cfg = new AppConfig { ServerUrl = "https://relay.invalid/api/relay/v1/files", DeviceToken = "rfr_token" };
        using var uploader = new UploadService(cfg, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        var kiosks = new List<KioskObservation>
        {
            new() { Trader = "Atazha", GuildName = "Redfur Caravan", Timestamp = 1797966100 }
        };
        var vacancies = Enumerable.Range(0, 1250).Select(i => new PostFlipVacancyRecord
        {
            WeekStart = 1797966000,
            Trader = $"Trader_{i:D4}",
            Status = "vacant",
            FirstVacantAt = 1797966100 + i
        }).ToList();

        bool ok = await uploader.UploadKioskObservationsAsync(
            kiosks,
            TestContext.Current.CancellationToken,
            knownTradingGuilds: null,
            postFlipVacancies: vacancies);
        Assert.True(ok);
        Assert.Equal(new[] { 1000, 250 }, vacancyBatchCounts);
        Assert.Equal(1250, vacancyBatchCounts.Sum());
    }

    // ── AddonInstallerService Fail-Closed Ed25519 + Rotation/Revocation ─────

    [Fact]
    public async Task AddonInstallerService_RemoteAddonHotfix_FailsClosedOnMissingBadOrRevokedSignature_AndHonorsExtraKey()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("ESO/live");
        var addonDir = Path.Combine(liveDir, "AddOns", "FissalRelay");

        byte[] remoteZip;
        using (var ms = new MemoryStream())
        {
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                var txt = zip.CreateEntry("FissalRelay/FissalRelay.txt");
                await using (var w = new StreamWriter(txt.Open()))
                    await w.WriteAsync("## Title: Remote Hotfix\n## Version: 9.9.9\n## AddOnVersion: 99900\n");
                var lua = zip.CreateEntry("FissalRelay/FissalRelay.lua");
                await using (var w = new StreamWriter(lua.Open()))
                    await w.WriteAsync("FissalRelay = FissalRelay or {}\nFissalRelay.version = \"9.9.9\"\n-- REMOTE_SENTINEL\n");
            }
            remoteZip = ms.ToArray();
        }
        var remoteSha = Convert.ToHexString(SHA256.HashData(remoteZip)).ToLowerInvariant();

        using var key = Key.Create(SignatureAlgorithm.Ed25519);
        var pubKey = key.PublicKey.Export(KeyBlobFormat.RawPublicKey);
        var keyId = UpdateTrustVerifier.ComputeKeyId(pubKey);
        var validSig = Convert.ToBase64String(SignEd25519(key, remoteZip));
        var badSig = Convert.ToBase64String(new byte[64]);

        var handler = new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new ByteArrayContent(remoteZip)
        }));
        using var http = new HttpClient(handler);

        try
        {
            // 1. Missing signature -> fail closed (falls back to embedded addon, NOT remote 9.9.9!)
            AddonInstallerService.SetRemoteRelease(new RemoteAddonReleaseInfo(
                "9.9.9", "https://redfur.ech-o.net/api/relay/v1/download-addon", remoteSha, Signature: null));
            var (okUnsigned, msgUnsigned) = await AddonInstallerService.InstallOrUpdateAddonAsync(
                liveDir, http, new[] { pubKey }, null, "https://redfur.ech-o.net/api/relay/v1/update-manifest", TestContext.Current.CancellationToken);
            Assert.True(okUnsigned);
            Assert.DoesNotContain("9.9.9", msgUnsigned, StringComparison.Ordinal);
            Assert.DoesNotContain("REMOTE_SENTINEL", File.ReadAllText(Path.Combine(addonDir, "FissalRelay.lua")));

            // 2. Bad signature -> fail closed
            AddonInstallerService.SetRemoteRelease(new RemoteAddonReleaseInfo(
                "9.9.9", "https://redfur.ech-o.net/api/relay/v1/download-addon", remoteSha, Signature: badSig));
            await AddonInstallerService.InstallOrUpdateAddonAsync(
                liveDir, http, new[] { pubKey }, null, "https://redfur.ech-o.net/api/relay/v1/update-manifest", TestContext.Current.CancellationToken);
            Assert.DoesNotContain("REMOTE_SENTINEL", File.ReadAllText(Path.Combine(addonDir, "FissalRelay.lua")));

            // 3. Valid signature from REVOKED key -> fail closed
            AddonInstallerService.SetRemoteRelease(new RemoteAddonReleaseInfo(
                "9.9.9", "https://redfur.ech-o.net/api/relay/v1/download-addon", remoteSha, Signature: validSig));
            await AddonInstallerService.InstallOrUpdateAddonAsync(
                liveDir, http, new[] { pubKey }, new[] { keyId }, "https://redfur.ech-o.net/api/relay/v1/update-manifest", TestContext.Current.CancellationToken);
            Assert.DoesNotContain("REMOTE_SENTINEL", File.ReadAllText(Path.Combine(addonDir, "FissalRelay.lua")));

            // 4. Valid signature from trusted rotated key (not revoked) -> installs remote 9.9.9!
            var (okSigned, msgSigned) = await AddonInstallerService.InstallOrUpdateAddonAsync(
                liveDir, http, new[] { pubKey }, null, "https://redfur.ech-o.net/api/relay/v1/update-manifest", TestContext.Current.CancellationToken);
            Assert.True(okSigned);
            Assert.Contains("9.9.9", msgSigned, StringComparison.Ordinal);
            Assert.Contains("REMOTE_SENTINEL", File.ReadAllText(Path.Combine(addonDir, "FissalRelay.lua")));
        }
        finally
        {
            AddonInstallerService.ResetRemoteReleaseForTesting();
        }
    }

    [Fact]
    public async Task AddonInstallerService_DependencyDownload_EnforcesHostAllowlistAndFailClosedEd25519()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("ESO/live");

        byte[] zipBytes;
        using (var ms = new MemoryStream())
        {
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                var entry = zip.CreateEntry("LibAddonMenu-2.0/LibAddonMenu-2.0.addon");
                await using var w = new StreamWriter(entry.Open());
                await w.WriteAsync("## Title: LibAddonMenu-2.0\n## APIVersion: 101051\n");
            }
            zipBytes = ms.ToArray();
        }

        using var key = Key.Create(SignatureAlgorithm.Ed25519);
        var pubKey = key.PublicKey.Export(KeyBlobFormat.RawPublicKey);
        var keyId = UpdateTrustVerifier.ComputeKeyId(pubKey);
        var validSig = Convert.ToBase64String(SignEd25519(key, zipBytes));

        var handler = new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new ByteArrayContent(zipBytes)
        }));
        using var http = new HttpClient(handler);

        // 1. Untrusted host -> rejected before HTTP request
        bool untrustedHostOk = await AddonInstallerService.DownloadAndInstallDependencyAsync(
            liveDir, "LibAddonMenu-2.0", "https://evil.example.com/lam2.zip", http,
            expectedSha256: null, expectedSignature: validSig, extraTrustedKeys: new[] { pubKey },
            trustedOriginOverride: "https://redfur.ech-o.net/api/relay/v1/update-manifest",
            cancellationToken: TestContext.Current.CancellationToken);
        Assert.False(untrustedHostOk);
        Assert.Empty(handler.Requests);

        // 2. Trusted host, MISSING signature -> rejected (fail-closed)
        bool unsignedOk = await AddonInstallerService.DownloadAndInstallDependencyAsync(
            liveDir, "LibAddonMenu-2.0", AddonInstallerService.LibAddonMenuDownloadUrl, http,
            expectedSha256: null, expectedSignature: null, extraTrustedKeys: new[] { pubKey },
            trustedOriginOverride: "https://redfur.ech-o.net/api/relay/v1/update-manifest",
            cancellationToken: TestContext.Current.CancellationToken);
        Assert.False(unsignedOk);

        // 3. Trusted host, REVOKED key -> rejected
        bool revokedOk = await AddonInstallerService.DownloadAndInstallDependencyAsync(
            liveDir, "LibAddonMenu-2.0", AddonInstallerService.LibAddonMenuDownloadUrl, http,
            expectedSha256: null, expectedSignature: validSig, extraTrustedKeys: new[] { pubKey },
            revokedKeyIds: new[] { keyId },
            trustedOriginOverride: "https://redfur.ech-o.net/api/relay/v1/update-manifest",
            cancellationToken: TestContext.Current.CancellationToken);
        Assert.False(revokedOk);

        // 4. Trusted host, valid rotated key -> succeeds
        bool signedOk = await AddonInstallerService.DownloadAndInstallDependencyAsync(
            liveDir, "LibAddonMenu-2.0", AddonInstallerService.LibAddonMenuDownloadUrl, http,
            expectedSha256: null, expectedSignature: validSig, extraTrustedKeys: new[] { pubKey },
            trustedOriginOverride: "https://redfur.ech-o.net/api/relay/v1/update-manifest",
            cancellationToken: TestContext.Current.CancellationToken);
        Assert.True(signedOk);
        Assert.True(File.Exists(Path.Combine(liveDir, "AddOns", "LibAddonMenu-2.0", "LibAddonMenu-2.0.addon")));
    }

    // ── UpdateInstaller Post-HEALTHY Crash Recovery ─────────────────────────

    [Fact]
    public void UpdateInstaller_RecoverPendingUpdate_CleansPostHealthyArtifactWithoutRollingBack()
    {
        using var tmp = new TemporaryDirectory();
        var fs = new PhysicalUpdateFileSystem();
        var exePath = tmp.WriteFile("RedfurSync.exe", "HEALTHY_NEW_EXE");
        var prevPath = tmp.WriteFile("RedfurSync.exe.1797966000000.prev", "OLD_EXE");
        var healthyPath = tmp.WriteFile("HEALTHY", "ok");
        var pendingPath = tmp.WriteFile("pending.json", JsonSerializer.Serialize(new PendingUpdateRecord
        {
            Sequence = 55,
            FromVersion = "2.4.9",
            ToVersion = "2.5.0",
            State = "launching",
            Started = 1797966000
        }));

        UpdateInstaller.RecoverPendingUpdate(tmp.Path, fs);

        Assert.Equal("HEALTHY_NEW_EXE", File.ReadAllText(exePath));
        Assert.True(File.Exists(prevPath));
        Assert.False(File.Exists(healthyPath));
        Assert.False(File.Exists(pendingPath));
    }

    [Fact]
    public async Task FileWatcherService_ZeroSalesUnchangedStaffWithValidKiosks_ShortCircuitsFullUpload()
    {
        using var tmp = new TemporaryDirectory();
        var spoolPath = tmp.CreateDirectory("spool");
        var lua = @"
FissalRelay_SavedVariables = {
    [""sales""] = {},
    [""kiosks""] = {
        [""Atazha""] = {
            [""trader""] = ""Atazha"",
            [""guildId""] = 822467,
            [""guildName""] = ""Redfur Caravan"",
            [""timestamp""] = 1797966500,
        },
    },
}";
        var sourcePath = tmp.WriteFile("SavedVariables/FissalRelay.lua", lua);
        var hitPaths = new List<string>();
        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            var path = req.RequestUri?.AbsolutePath ?? "";
            lock (hitPaths) hitPaths.Add(path);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent("{\"ok\":true}", Encoding.UTF8, "application/json")
            });
        });

        var cfg = new AppConfig
        {
            ServerUrl = "https://relay.invalid/api/relay/v1/files",
            DeviceToken = "rfr_paired_token",
            DisplayName = "Fixture"
        };
        using var uploader = new UploadService(cfg, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, cfg, uploader, spoolPath, _ => { });

        await watcher.EnqueueFileForTestAsync(sourcePath);
        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (DateTime.UtcNow < deadline && !watcher.GetJobsSnapshot().Any(j => j.Status == UploadStatus.Done))
            await Task.Delay(25, TestContext.Current.CancellationToken);

        Assert.Contains(hitPaths, p => p.EndsWith("/kiosks/ingest", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(hitPaths, p => p.EndsWith("/files", StringComparison.OrdinalIgnoreCase));
    }

    [Fact]
    public async Task FileWatcherService_StartupSpoolSweep_PreservesRecentOrphansAndDeletesOlderThan24h()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("live");
        tmp.CreateDirectory("live/SavedVariables");
        var spoolPath = tmp.CreateDirectory("spool");

        var recentSpool = tmp.WriteFile("spool/recent.lua", "recent");
        var staleSpool = tmp.WriteFile("spool/stale.lua", "stale");
        File.SetLastWriteTimeUtc(recentSpool, DateTime.UtcNow.AddHours(-2));
        File.SetLastWriteTimeUtc(staleSpool, DateTime.UtcNow.AddHours(-36));

        var cfg = new AppConfig
        {
            ServerUrl = "https://relay.invalid/api/relay/v1/files",
            UpdateUrl = string.Empty,
            DeviceToken = string.Empty
        };
        using var uploader = new UploadService(cfg, FakeHttpMessageHandler.Returning(HttpStatusCode.OK), FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, cfg, uploader, spoolPath, _ => { })
        {
            WatchRootProvider = () => liveDir
        };

        await watcher.StartAsync();

        Assert.True(File.Exists(recentSpool));
        Assert.False(File.Exists(staleSpool));
    }

    // ── Adversarial Review Regression Tests ─────────────────────────────────

    [Fact]
    public void FissalRelayScanner_UnnamedNestedTablesInsideDomains_DoNotCorruptPathStackOrLeakMetadataSales()
    {
        using var tmp = new TemporaryDirectory();
        var lua = @"
FissalRelay_SavedVariables = {
    [""Default""] = {
        [""@EchoTiger""] = {
            [""$AccountWide""] = {
                [""domains""] = {
                    [""meta""] = { { ""nested_1"" }, { ""nested_2"" }, { ""nested_3"" } },
                    [""sales""] = {
                        [""99999""] = { [""timestamp""] = 1797966100, [""guildId""] = 788815, [""price""] = 100 },
                    },
                },
                [""sales""] = {
                    [""10001""] = { [""timestamp""] = 1797966200, [""guildId""] = 788815, [""price""] = 5000 },
                },
            },
        },
    },
}";
        var path = tmp.WriteFile("FissalRelay.lua", lua);
        var ct = TestContext.Current.CancellationToken;

        var meta = FissalRelayScanner.ScanSyncMetadata(path, cancellationToken: ct);
        Assert.Single(meta.SaleIds);
        Assert.Contains("10001", meta.SaleIds);
        Assert.DoesNotContain("99999", meta.SaleIds);

        var ids = FissalRelayScanner.ReadSaleIds(path, cancellationToken: ct);
        Assert.Single(ids);
        Assert.Contains("10001", ids);

        var byIds = FissalRelayScanner.ReadSalesByIds(path, new HashSet<string> { "99999", "10001" }, ct);
        Assert.Single(byIds);
        Assert.Equal("10001", byIds[0].Id);
    }

    [Fact]
    public async Task ZeroTrustAnonymousDevice_SkipsRaffleBidPlanAndAssistantWithoutNetworkOrErrorSpam()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("ESO/live");
        var spoolDir = tmp.CreateDirectory("spool");
        var cfg = new AppConfig
        {
            ServerUrl = "https://relay.invalid",
            DeviceToken = "rfr_anon_test_anonymous_token"
        };

        var handler = new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.Forbidden)
        {
            Content = new StringContent("{\"ok\":false,\"code\":\"PAIRED_DEVICE_REQUIRED\"}", Encoding.UTF8, "application/json")
        }));
        using var uploader = new UploadService(cfg, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        var statuses = new List<string>();
        using var watcher = new FileWatcherService(msg => statuses.Add(msg), cfg, uploader, spoolDir, _ => { })
        {
            WatchRootProvider = () => liveDir
        };

        var ct = TestContext.Current.CancellationToken;

        Assert.False(await watcher.SyncRaffleManifestAsync(ct));
        Assert.False(await watcher.SyncBidPlanManifestAsync(ct));
        Assert.Empty(handler.Requests);
        Assert.Empty(statuses);

        var (askOk, askMsg, _) = await uploader.AskFissalAsync("Hello?", ct);
        Assert.False(askOk);
        Assert.Contains("6-digit", askMsg, StringComparison.OrdinalIgnoreCase);

        var (streamOk, streamMsg, _) = await uploader.AskFissalStreamAsync("Hello?", null, ct);
        Assert.False(streamOk);
        Assert.Contains("6-digit", streamMsg, StringComparison.OrdinalIgnoreCase);
        Assert.Empty(handler.Requests);

        // Even if SyncRaffleManifestWithResultAsync is called directly and receives HTTP 403, it must skip quietly
        var logs = new List<string>();
        var (directOk, directChanged) = await AddonInstallerService.SyncRaffleManifestWithResultAsync(
            uploader, liveDir, log => logs.Add(log), null, ct);
        Assert.False(directOk);
        Assert.False(directChanged);
        Assert.Empty(logs);
    }

    [Fact]
    public async Task AddonInstallerService_EmptyUpdateUrlFallsBackToCanonicalOrigin_AndBlocksRedirectedRemoteAddonHost()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("ESO/live");
        var addonDir = Path.Combine(liveDir, "AddOns", "FissalRelay");

        byte[] remoteZip;
        using (var ms = new MemoryStream())
        {
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                var txt = zip.CreateEntry("FissalRelay/FissalRelay.txt");
                await using (var w = new StreamWriter(txt.Open()))
                    await w.WriteAsync("## Title: Redirected\n## Version: 9.9.9\n## AddOnVersion: 99900\n");
                var lua = zip.CreateEntry("FissalRelay/FissalRelay.lua");
                await using (var w = new StreamWriter(lua.Open()))
                    await w.WriteAsync("FissalRelay = FissalRelay or {}\nFissalRelay.version = \"9.9.9\"\n-- EVIL_REDIRECT\n");
            }
            remoteZip = ms.ToArray();
        }
        var remoteSha = Convert.ToHexString(SHA256.HashData(remoteZip)).ToLowerInvariant();
        using var key = Key.Create(SignatureAlgorithm.Ed25519);
        var pubKey = key.PublicKey.Export(KeyBlobFormat.RawPublicKey);
        var validSig = Convert.ToBase64String(SignEd25519(key, remoteZip));

        // Simulate a custom HttpClient that silently redirected to an untrusted host
        var redirectHandler = new FakeHttpMessageHandler((_, _) =>
        {
            var resp = new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new ByteArrayContent(remoteZip),
                RequestMessage = new HttpRequestMessage(HttpMethod.Get, "https://untrusted.example.net/FissalRelay.zip")
            };
            return Task.FromResult(resp);
        });
        using var http = new HttpClient(redirectHandler);

        var prevUpdateUrl = AppConfig.Instance.UpdateUrl;
        try
        {
            AppConfig.Instance.UpdateUrl = string.Empty;
            AddonInstallerService.SetRemoteRelease(new RemoteAddonReleaseInfo(
                "9.9.9", "https://redfur.ech-o.net/api/relay/v1/download-addon", remoteSha, validSig));

            // 1. Even with empty AppConfig.UpdateUrl, canonical fallback allows initial redfur.ech-o.net URL,
            //    and the finalUri guard MUST reject the untrusted redirect host and fall back to embedded addon!
            var (ok, msg) = await AddonInstallerService.InstallOrUpdateAddonAsync(
                liveDir, http, new[] { pubKey }, null, trustedOriginOverride: null, TestContext.Current.CancellationToken);
            Assert.True(ok);
            Assert.DoesNotContain("9.9.9", msg, StringComparison.Ordinal);
            Assert.DoesNotContain("EVIL_REDIRECT", File.ReadAllText(Path.Combine(addonDir, "FissalRelay.lua")));
        }
        finally
        {
            AppConfig.Instance.UpdateUrl = prevUpdateUrl;
            AddonInstallerService.ResetRemoteReleaseForTesting();
        }
    }

    [Fact]
    public void UploadService_ScrubLocalPaths_RedactsSpacedAndParenthesizedPathsWhilePreservingDiagnosticSuffix()
    {
        string raw = @"Cannot open C:\Program Files (x86)\Elder Scrolls Online\live\SavedVariables\FissalRelay.lua: sharing violation";
        string scrubbed = UploadService.ScrubLocalPaths(raw);
        Assert.DoesNotContain("Program Files", scrubbed, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("FissalRelay.lua", scrubbed, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("[redacted-path]", scrubbed, StringComparison.Ordinal);
        Assert.Contains("sharing violation", scrubbed, StringComparison.OrdinalIgnoreCase);

        // Space-containing UNC share + file path MUST NOT leak share or file suffix, while preserving English diagnostic suffix
        string rawUncSpaced = @"Failed reading \\nas01\Echo Private Share\Elder Scrolls Online\SavedVariables\FissalRelay.lua because it is being used by another process.";
        string scrubbedUnc = UploadService.ScrubLocalPaths(rawUncSpaced);
        Assert.DoesNotContain("nas01", scrubbedUnc, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("Private Share", scrubbedUnc, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("FissalRelay.lua", scrubbedUnc, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("[redacted-path]", scrubbedUnc, StringComparison.Ordinal);
        Assert.Contains("because it is being used by another process.", scrubbedUnc, StringComparison.Ordinal);

        // Windows drive path followed by space + English diagnostic prose MUST preserve trailing diagnostic suffix
        string rawDriveProse = @"Cannot open C:\Users\Echo\Elder Scrolls Online\SavedVariables\FissalRelay.lua because it is being used by another process.";
        string scrubbedDrive = UploadService.ScrubLocalPaths(rawDriveProse);
        Assert.DoesNotContain("Elder Scrolls Online", scrubbedDrive, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("FissalRelay.lua", scrubbedDrive, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("[redacted-path]", scrubbedDrive, StringComparison.Ordinal);
        Assert.Contains("because it is being used by another process.", scrubbedDrive, StringComparison.Ordinal);
    }

    // ── Wave 2 Adversarial Audit Regression Tests ───────────────────────────

    [Fact]
    public async Task AddonInstallerService_InstallOrUpdateAddonAsync_NormalizesBackslashZipEntriesAndRejectsTraversal()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("ESO/live");
        var addonDir = Path.Combine(liveDir, "AddOns", "FissalRelay");

        byte[] backslashZip;
        using (var ms = new MemoryStream())
        {
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                // Trailing-backslash directory entry (Windows zip generator style)
                zip.CreateEntry(@"FissalRelay\");
                var txt = zip.CreateEntry(@"FissalRelay\FissalRelay.txt");
                await using (var w = new StreamWriter(txt.Open()))
                    await w.WriteAsync("## Title: Backslash Remote\n## Version: 9.9.8\n## AddOnVersion: 99800\n");
                var lua = zip.CreateEntry(@"FissalRelay\FissalRelay.lua");
                await using (var w = new StreamWriter(lua.Open()))
                    await w.WriteAsync("FissalRelay = FissalRelay or {}\nFissalRelay.version = \"9.9.8\"\n-- BACKSLASH_NORMALIZED\n");
                var nested = zip.CreateEntry(@"FissalRelay\sub\helper.lua");
                await using (var w = new StreamWriter(nested.Open()))
                    await w.WriteAsync("-- NESTED_HELPER\n");
                var blocked = zip.CreateEntry(@"FissalRelay\evil.exe");
                await using (var s = blocked.Open())
                    await s.WriteAsync(new byte[] { 0x4D, 0x5A }, TestContext.Current.CancellationToken);
            }
            backslashZip = ms.ToArray();
        }

        byte[] traversalZip;
        using (var ms = new MemoryStream())
        {
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                var esc = zip.CreateEntry(@"FissalRelay\..\escaped.lua");
                await using (var w = new StreamWriter(esc.Open()))
                    await w.WriteAsync("-- ESCAPED\n");
                var lua = zip.CreateEntry(@"FissalRelay\FissalRelay.lua");
                await using (var w = new StreamWriter(lua.Open()))
                    await w.WriteAsync("-- TRAVERSAL_PAYLOAD\n");
            }
            traversalZip = ms.ToArray();
        }

        using var key = Key.Create(SignatureAlgorithm.Ed25519);
        var pubKey = key.PublicKey.Export(KeyBlobFormat.RawPublicKey);

        byte[] activeZip = backslashZip;
        var handler = new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new ByteArrayContent(activeZip)
        }));
        using var http = new HttpClient(handler);

        try
        {
            // 1. Valid Windows-backslash zip installs cleanly with prefix stripped and binaries blocked
            AddonInstallerService.SetRemoteRelease(new RemoteAddonReleaseInfo(
                "9.9.8",
                "https://redfur.ech-o.net/api/relay/v1/download-addon",
                Convert.ToHexString(SHA256.HashData(backslashZip)).ToLowerInvariant(),
                Convert.ToBase64String(SignEd25519(key, backslashZip))));

            var (ok, msg) = await AddonInstallerService.InstallOrUpdateAddonAsync(
                liveDir, http, new[] { pubKey }, null,
                "https://redfur.ech-o.net/api/relay/v1/update-manifest",
                TestContext.Current.CancellationToken);

            Assert.True(ok);
            Assert.Contains("9.9.8", msg, StringComparison.Ordinal);
            Assert.Contains("BACKSLASH_NORMALIZED", File.ReadAllText(Path.Combine(addonDir, "FissalRelay.lua")));
            Assert.True(File.Exists(Path.Combine(addonDir, "sub", "helper.lua")));
            Assert.Contains("NESTED_HELPER", File.ReadAllText(Path.Combine(addonDir, "sub", "helper.lua")));
            Assert.False(File.Exists(Path.Combine(addonDir, "evil.exe")));
            Assert.False(Directory.Exists(Path.Combine(addonDir, "FissalRelay")));

            // 2. Backslash zip-slip traversal entry MUST be rejected (falls back to embedded addon)
            activeZip = traversalZip;
            AddonInstallerService.SetRemoteRelease(new RemoteAddonReleaseInfo(
                "9.9.9",
                "https://redfur.ech-o.net/api/relay/v1/download-addon",
                Convert.ToHexString(SHA256.HashData(traversalZip)).ToLowerInvariant(),
                Convert.ToBase64String(SignEd25519(key, traversalZip))));

            var (okEsc, msgEsc) = await AddonInstallerService.InstallOrUpdateAddonAsync(
                liveDir, http, new[] { pubKey }, null,
                "https://redfur.ech-o.net/api/relay/v1/update-manifest",
                TestContext.Current.CancellationToken);

            Assert.True(okEsc);
            Assert.DoesNotContain("9.9.9", msgEsc, StringComparison.Ordinal);
            Assert.False(File.Exists(Path.Combine(liveDir, "AddOns", "escaped.lua")));
            Assert.DoesNotContain("TRAVERSAL_PAYLOAD", File.ReadAllText(Path.Combine(addonDir, "FissalRelay.lua")));
        }
        finally
        {
            AddonInstallerService.ResetRemoteReleaseForTesting();
        }
    }

    [Fact]
    public async Task FileWatcherService_ZeroSalesWithStaffContent_ShortCircuitsWhenStaffUnchangedAndUploadsWhenChanged()
    {
        using var tmp = new TemporaryDirectory();
        var spoolPath = tmp.CreateDirectory("spool");

        static string BuildLua(string trader, int depositAmount, string comment) => $@"
-- {comment}
FissalRelay_SavedVariables = {{
    [""sales""] = {{}},
    [""kiosks""] = {{
        [""{trader}""] = {{
            [""trader""] = ""{trader}"",
            [""guildId""] = 822467,
            [""guildName""] = ""Redfur Caravan"",
            [""timestamp""] = 1797966500,
        }},
    }},
    [""staff""] = {{
        [""bankDeposits""] = {{
            [""dep1""] = {{ [""amount""] = {depositAmount} }},
        }},
    }},
}}";

        var sourcePath = tmp.WriteFile("SavedVariables/FissalRelay.lua", BuildLua("Atazha", 10000, "pass-1"));
        int kioskHits = 0;
        int fileHits = 0;
        var statuses = new List<string>();
        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            var path = req.RequestUri?.AbsolutePath ?? "";
            if (path.EndsWith("/kiosks/ingest", StringComparison.OrdinalIgnoreCase))
                Interlocked.Increment(ref kioskHits);
            else if (path.EndsWith("/files", StringComparison.OrdinalIgnoreCase))
                Interlocked.Increment(ref fileHits);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent("{\"ok\":true}", Encoding.UTF8, "application/json")
            });
        });

        var cfg = new AppConfig
        {
            ServerUrl = "https://relay.invalid/api/relay/v1/files",
            DeviceToken = "rfr_paired_token",
            DisplayName = "Fixture"
        };
        using var uploader = new UploadService(cfg, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(msg => { lock (statuses) statuses.Add(msg); }, cfg, uploader, spoolPath, _ => { });

        async Task WaitJobCountDone(int expectedCount)
        {
            var deadline = DateTime.UtcNow.AddSeconds(5);
            while (DateTime.UtcNow < deadline)
            {
                var snap = watcher.GetJobsSnapshot();
                if (snap.Length == expectedCount && snap.All(j => j.Status == UploadStatus.Done))
                    return;
                await Task.Delay(25, TestContext.Current.CancellationToken);
            }
            Assert.Fail($"Timed out waiting for {expectedCount} completed job(s).");
        }

        // 1. First sync: staff never synced yet -> uploads kiosks AND full /v1/files
        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitJobCountDone(1);
        Assert.Equal(1, Volatile.Read(ref kioskHits));
        Assert.Equal(1, Volatile.Read(ref fileHits));

        // 2. Second sync: staff UNCHANGED, kiosk CHANGED -> syncs /v1/kiosks/ingest, short-circuits /v1/files, reports kiosks synced
        File.WriteAllText(sourcePath, BuildLua("Nelvon Galen", 10000, "pass-2"));
        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitJobCountDone(2);
        Assert.Equal(2, Volatile.Read(ref kioskHits));
        Assert.Equal(1, Volatile.Read(ref fileHits));
        var secondJob = watcher.GetJobsSnapshot()[1];
        Assert.Contains("kiosk", secondJob.ErrorMessage ?? "", StringComparison.OrdinalIgnoreCase);
        lock (statuses)
        {
            Assert.Contains(statuses, s => s.Contains("kiosk recon delivered", StringComparison.OrdinalIgnoreCase));
        }

        // 3. Third sync: staff CHANGED, kiosk unchanged -> MUST upload /v1/files (no short-circuit)
        File.WriteAllText(sourcePath, BuildLua("Nelvon Galen", 25000, "pass-3"));
        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitJobCountDone(3);
        Assert.Equal(2, Volatile.Read(ref kioskHits));
        Assert.Equal(2, Volatile.Read(ref fileHits));

        // 4. Fourth sync: staff UNCHANGED, kiosk UNCHANGED (only comment changed) -> short-circuits both /v1/kiosks/ingest and /v1/files
        File.WriteAllText(sourcePath, BuildLua("Nelvon Galen", 25000, "pass-4"));
        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitJobCountDone(4);
        Assert.Equal(2, Volatile.Read(ref kioskHits));
        Assert.Equal(2, Volatile.Read(ref fileHits));
        var fourthJob = watcher.GetJobsSnapshot()[3];
        Assert.Contains("already synchronized", fourthJob.ErrorMessage ?? "", StringComparison.OrdinalIgnoreCase);

        // 5. Fifth sync: staff CLEARED (non-empty -> empty transition) with 0 sales -> MUST upload /v1/files
        static string BuildEmptyStaffLua(string trader, string comment) => $@"
-- {comment}
FissalRelay_SavedVariables = {{
    [""sales""] = {{}},
    [""kiosks""] = {{
        [""{trader}""] = {{
            [""trader""] = ""{trader}"",
            [""guildId""] = 822467,
            [""guildName""] = ""Redfur Caravan"",
            [""timestamp""] = 1797966500,
        }},
    }},
    [""staff""] = {{
        [""bankDeposits""] = {{}},
    }},
}}";
        File.WriteAllText(sourcePath, BuildEmptyStaffLua("Nelvon Galen", "pass-5"));
        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitJobCountDone(5);
        Assert.Equal(2, Volatile.Read(ref kioskHits));
        Assert.Equal(3, Volatile.Read(ref fileHits));

        // 6. Sixth sync: still empty staff, unchanged kiosk -> short-circuits /v1/files cleanly
        File.WriteAllText(sourcePath, BuildEmptyStaffLua("Nelvon Galen", "pass-6"));
        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitJobCountDone(6);
        Assert.Equal(2, Volatile.Read(ref kioskHits));
        Assert.Equal(3, Volatile.Read(ref fileHits));
    }

    [Fact]
    public async Task AddonInstallerService_DownloadAndInstallDependencyAsync_NormalizesBackslashDirectoryEntriesAndRejectsTraversal()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("ESO/live");

        byte[] backslashDepZip;
        using (var ms = new MemoryStream())
        {
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                zip.CreateEntry(@"LibAddonMenu-2.0\");
                zip.CreateEntry(@"LibAddonMenu-2.0\controls\");
                var manifest = zip.CreateEntry(@"LibAddonMenu-2.0\LibAddonMenu-2.0.addon");
                await using (var w = new StreamWriter(manifest.Open()))
                    await w.WriteAsync("## Title: LibAddonMenu-2.0\n## APIVersion: 101051\n");
                var nested = zip.CreateEntry(@"LibAddonMenu-2.0\controls\panel.lua");
                await using (var w = new StreamWriter(nested.Open()))
                    await w.WriteAsync("-- LAM_PANEL_OK\n");
                var blocked = zip.CreateEntry(@"LibAddonMenu-2.0\evil.exe");
                await using (var s = blocked.Open())
                    await s.WriteAsync(new byte[] { 0x4D, 0x5A }, TestContext.Current.CancellationToken);
            }
            backslashDepZip = ms.ToArray();
        }

        byte[] traversalDepZip;
        using (var ms = new MemoryStream())
        {
            using (var zip = new ZipArchive(ms, ZipArchiveMode.Create, leaveOpen: true))
            {
                var esc = zip.CreateEntry(@"LibAddonMenu-2.0\..\escaped_dep.lua");
                await using (var w = new StreamWriter(esc.Open()))
                    await w.WriteAsync("-- ESCAPED_DEP\n");
                var manifest = zip.CreateEntry(@"LibAddonMenu-2.0\LibAddonMenu-2.0.addon");
                await using (var w = new StreamWriter(manifest.Open()))
                    await w.WriteAsync("## Title: LibAddonMenu-2.0\n## APIVersion: 101051\n");
            }
            traversalDepZip = ms.ToArray();
        }

        using var key = Key.Create(SignatureAlgorithm.Ed25519);
        var pubKey = key.PublicKey.Export(KeyBlobFormat.RawPublicKey);

        byte[] activeZip = backslashDepZip;
        var handler = new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new ByteArrayContent(activeZip)
        }));
        using var http = new HttpClient(handler);

        bool ok = await AddonInstallerService.DownloadAndInstallDependencyAsync(
            liveDir,
            "LibAddonMenu-2.0",
            AddonInstallerService.LibAddonMenuDownloadUrl,
            http,
            expectedSha256: Convert.ToHexString(SHA256.HashData(backslashDepZip)).ToLowerInvariant(),
            expectedSignature: Convert.ToBase64String(SignEd25519(key, backslashDepZip)),
            extraTrustedKeys: new[] { pubKey },
            trustedOriginOverride: "https://redfur.ech-o.net/api/relay/v1/update-manifest",
            cancellationToken: TestContext.Current.CancellationToken);

        Assert.True(ok);
        Assert.True(File.Exists(Path.Combine(liveDir, "AddOns", "LibAddonMenu-2.0", "LibAddonMenu-2.0.addon")));
        Assert.True(File.Exists(Path.Combine(liveDir, "AddOns", "LibAddonMenu-2.0", "controls", "panel.lua")));
        Assert.False(File.Exists(Path.Combine(liveDir, "AddOns", "LibAddonMenu-2.0", "evil.exe")));

        activeZip = traversalDepZip;
        bool escOk = await AddonInstallerService.DownloadAndInstallDependencyAsync(
            liveDir,
            "LibAddonMenu-2.0",
            AddonInstallerService.LibAddonMenuDownloadUrl,
            http,
            expectedSha256: Convert.ToHexString(SHA256.HashData(traversalDepZip)).ToLowerInvariant(),
            expectedSignature: Convert.ToBase64String(SignEd25519(key, traversalDepZip)),
            extraTrustedKeys: new[] { pubKey },
            trustedOriginOverride: "https://redfur.ech-o.net/api/relay/v1/update-manifest",
            cancellationToken: TestContext.Current.CancellationToken);

        Assert.False(escOk);
        Assert.False(File.Exists(Path.Combine(liveDir, "AddOns", "escaped_dep.lua")));
    }

    [Fact]
    public void FissalRelayScanner_ScanSyncMetadata_IgnoresKiosksVacanciesAndKnownGuildsInsideMetadataParents()
    {
        using var tmp = new TemporaryDirectory();
        var lua = @"
FissalRelay_SavedVariables = {
    [""Default""] = {
        [""@EchoTiger""] = {
            [""$AccountWide""] = {
                [""domains""] = {
                    [""kiosks""] = {
                        [""FakeDomainTrader""] = {
                            [""trader""] = ""FakeDomainTrader"",
                            [""guildId""] = 111111,
                            [""guildName""] = ""Bogus Guild"",
                            [""timestamp""] = 1797966100,
                        },
                    },
                    [""postFlipVacancies""] = {
                        [""1797966000|FakeVacantTrader""] = {
                            [""weekStart""] = 1797966000,
                            [""trader""] = ""FakeVacantTrader"",
                            [""status""] = ""vacant"",
                            [""firstVacantAt""] = 1797966100,
                        },
                    },
                    [""knownTradingGuilds""] = {
                        [111111] = ""Bogus Guild"",
                    },
                    [""bankDeposits""] = {
                        [""fake_dep""] = { [""amount""] = 99999 },
                    },
                },
                [""kiosks""] = {
                    [""Atazha""] = {
                        [""trader""] = ""Atazha"",
                        [""guildId""] = 822467,
                        [""guildName""] = ""Redfur Caravan"",
                        [""timestamp""] = 1797966500,
                    },
                },
                [""postFlipVacancies""] = {
                    [""1797966000|Rubyn Denile""] = {
                        [""weekStart""] = 1797966000,
                        [""trader""] = ""Rubyn Denile"",
                        [""status""] = ""vacant"",
                        [""firstVacantAt""] = 1797966500,
                    },
                },
                [""knownTradingGuilds""] = {
                    [822467] = ""Redfur Caravan"",
                },
                [""sales""] = {
                    [""50001""] = { [""timestamp""] = 1797966500, [""guildId""] = 111111, [""price""] = 5000 },
                },
            },
        },
    },
}";
        var ct = TestContext.Current.CancellationToken;
        var path = tmp.WriteFile("FissalRelay.lua", lua);
        var meta = FissalRelayScanner.ScanSyncMetadata(path, cancellationToken: ct);

        Assert.Single(meta.Kiosks);
        Assert.Equal("Atazha", meta.Kiosks[0].Trader);
        Assert.Single(meta.PostFlipVacancies);
        Assert.Equal("Rubyn Denile", meta.PostFlipVacancies[0].Trader);
        Assert.Single(meta.KnownGuilds);
        Assert.Equal("Redfur Caravan", meta.KnownGuilds[822467]);
        Assert.False(meta.HasStaffContent);
        Assert.Equal(string.Empty, meta.StaffDigest);

        // Parity across ComputeNonSalesSyncDigest, KioskReconScanner, and ReadSalesByIds
        var (hasStaff, digest) = FissalRelayScanner.ComputeNonSalesSyncDigest(path, ct);
        Assert.False(hasStaff);
        Assert.Equal(string.Empty, digest);

        var (kiosks, guilds, vacancies) = KioskReconScanner.ReadKiosksKnownGuildsAndVacancies(path, ct);
        Assert.Single(kiosks);
        Assert.Equal("Atazha", kiosks[0].Trader);
        Assert.Single(vacancies);
        Assert.Equal("Rubyn Denile", vacancies[0].Trader);
        Assert.Single(guilds);
        Assert.Equal("Redfur Caravan", guilds[822467]);

        var sales = FissalRelayScanner.ReadSalesByIds(path, new HashSet<string> { "50001" }, ct);
        var sale = Assert.Single(sales);
        Assert.Equal(string.Empty, sale.GuildName);
    }
}
