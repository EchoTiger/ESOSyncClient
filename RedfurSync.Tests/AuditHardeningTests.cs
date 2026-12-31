using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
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
public sealed class AuditHardeningTests
{
    private static byte[] Sign(Key key, byte[] data) =>
        SignatureAlgorithm.Ed25519.Sign(key, data);

    // ── AppConfig Hardening ─────────────────────────────────────────────────

    [Fact]
    public void AppConfig_FidelityModeLow_PersistsAcrossSaveAndReload()
    {
        using var tmp = new TemporaryDirectory();
        var cfgPath = Path.Combine(tmp.Path, "config.json");
        var cfg = new AppConfig
        {
            StoragePath = cfgPath,
            VisualFidelity = FidelityMode.Low,
            DebounceMs = 50,      // below clamp
            MaxLogsKept = 999,    // above clamp
            AppScale = 5.0f,      // above clamp
            PairingCode = "123456"
        };

        cfg.NormalizeValues();
        Assert.Equal(500, cfg.DebounceMs);
        Assert.Equal(100, cfg.MaxLogsKept);
        Assert.Equal(1.75f, cfg.AppScale);
        Assert.True(cfg.Save());

        string rawJson = File.ReadAllText(cfgPath);
        Assert.DoesNotContain("\"PairingCode\"", rawJson, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("\"ApiKey\"", rawJson, StringComparison.OrdinalIgnoreCase);

        var reloaded = JsonSerializer.Deserialize<AppConfig>(rawJson);
        Assert.NotNull(reloaded);
        Assert.Equal(FidelityMode.Low, reloaded!.VisualFidelity);
    }

    [Fact]
    public void AppConfig_SaveFaultReporter_InvokedOutsideFileLock_DoesNotDeadlock()
    {
        using var tmp = new TemporaryDirectory();
        // Point StoragePath at an existing directory so File.WriteAllText fails deterministically
        var dirAsFile = tmp.CreateDirectory("not-a-file");
        var cfg = new AppConfig { StoragePath = dirAsFile };

        var prevReporter = AppConfig.FaultReporter;
        bool reporterCalled = false;
        bool accessedInstanceWithoutDeadlock = false;
        try
        {
            AppConfig.FaultReporter = (_, _) =>
            {
                reporterCalled = true;
                // Re-entering AppConfig.Instance from inside FaultReporter must NOT deadlock on _fileLock
                var inst = AppConfig.Instance;
                accessedInstanceWithoutDeadlock = inst != null;
            };

            bool saved = cfg.Save();
            Assert.False(saved);
            Assert.True(reporterCalled);
            Assert.True(accessedInstanceWithoutDeadlock);
        }
        finally
        {
            AppConfig.FaultReporter = prevReporter;
        }
    }

    [Fact]
    public void AppConfig_SaveOrThrow_ThrowsWhenWriteFails()
    {
        using var tmp = new TemporaryDirectory();
        var dirAsFile = tmp.CreateDirectory("blocked-config");
        var cfg = new AppConfig { StoragePath = dirAsFile };

        Assert.ThrowsAny<Exception>(() => cfg.SaveOrThrow());
    }

    // ── UpdateTrustVerifier Strict Metadata Enforcement ─────────────────────

    [Fact]
    public void UpdateTrustVerifier_RejectsWrongProductChannelAndMissingExpiry()
    {
        using var key = Key.Create(SignatureAlgorithm.Ed25519);
        var pub = key.PublicKey.Export(KeyBlobFormat.RawPublicKey);

        string MakeManifest(string product, string channel, DateTimeOffset? expiresAt)
        {
            var dict = new Dictionary<string, object?>
            {
                ["schema"] = 1,
                ["product"] = product,
                ["channel"] = channel,
                ["sequence"] = 99,
                ["version"] = "2.0.0",
                ["min_updater_version"] = "1.0.0",
                ["published_at"] = DateTimeOffset.UtcNow.AddMinutes(-5),
                ["artifact"] = new Dictionary<string, object?>
                {
                    ["url"] = "https://redfur.ech-o.net/api/relay/v1/update-download",
                    ["sha256"] = new string('a', 64),
                    ["size"] = 1024
                }
            };
            if (expiresAt.HasValue) dict["expires_at"] = expiresAt.Value;
            return JsonSerializer.Serialize(dict);
        }

        // Wrong product
        var badProdBytes = Encoding.UTF8.GetBytes(MakeManifest("other-app", "stable", DateTimeOffset.UtcNow.AddDays(30)));
        var (okProd, _, errProd) = UpdateTrustVerifier.VerifyAndParse(badProdBytes, Sign(key, badProdBytes), new[] { pub });
        Assert.False(okProd);
        Assert.Contains("product", errProd, StringComparison.OrdinalIgnoreCase);

        // Wrong channel
        var badChanBytes = Encoding.UTF8.GetBytes(MakeManifest("fissal-relay", "nightly", DateTimeOffset.UtcNow.AddDays(30)));
        var (okChan, _, errChan) = UpdateTrustVerifier.VerifyAndParse(badChanBytes, Sign(key, badChanBytes), new[] { pub });
        Assert.False(okChan);
        Assert.Contains("channel", errChan, StringComparison.OrdinalIgnoreCase);

        // Missing expires_at
        var noExpBytes = Encoding.UTF8.GetBytes(MakeManifest("fissal-relay", "stable", null));
        var (okExp, _, errExp) = UpdateTrustVerifier.VerifyAndParse(noExpBytes, Sign(key, noExpBytes), new[] { pub });
        Assert.False(okExp);
        Assert.Contains("expires_at", errExp, StringComparison.OrdinalIgnoreCase);
    }

    // ── UploadService Security & Concurrency Hardening ──────────────────────

    [Fact]
    public async Task UploadService_CheckForUpdate_BlocksCrossOriginRedirect()
    {
        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            var resp = new HttpResponseMessage(HttpStatusCode.Found);
            resp.Headers.Location = new Uri("https://evil.example.com/update-manifest.json");
            return Task.FromResult(resp);
        });

        var config = new AppConfig
        {
            UpdateUrl = "https://redfur.ech-o.net/api/relay/v1/update-manifest"
        };
        using var uploader = new UploadService(config, FakeHttpMessageHandler.Returning(HttpStatusCode.OK), handler);

        var result = await uploader.CheckForUpdateAsync("1.9.10", TestContext.Current.CancellationToken);

        Assert.Null(result);
        Assert.Contains("redirect", uploader.LastError ?? string.Empty, StringComparison.OrdinalIgnoreCase);
        Assert.Single(handler.Requests);
    }

    [Fact]
    public async Task UploadService_ConcurrentUploads_ErrorOnJobBDoesNotPoisonJobATelemetry()
    {
        using var tmp = new TemporaryDirectory();
        var fileA = tmp.WriteFile("PriceTableNA.lua", "tableA");
        var fileB = tmp.WriteFile("RaffleGold.lua", "tableB");

        var events = new List<string>();
        var jobBStarted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var allowJobAComplete = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

        var handler = new FakeHttpMessageHandler(async (req, ct) =>
        {
            if (req.RequestUri?.AbsolutePath.EndsWith("/events", StringComparison.OrdinalIgnoreCase) == true)
            {
                var body = await req.Content!.ReadAsStringAsync(ct);
                lock (events) events.Add(body);
                return new HttpResponseMessage(HttpStatusCode.Created);
            }

            var reqBody = await req.Content!.ReadAsStringAsync(ct);
            if (reqBody.Contains("PriceTableNA.lua", StringComparison.Ordinal))
            {
                await allowJobAComplete.Task.WaitAsync(ct);
                return new HttpResponseMessage(HttpStatusCode.OK);
            }

            jobBStarted.TrySetResult();
            return new HttpResponseMessage(HttpStatusCode.BadGateway)
            {
                Content = new StringContent("<html><body><h1>502 Bad Gateway</h1></body></html>", Encoding.UTF8, "text/html")
            };
        });

        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_verified_token_123",
            DisplayName = "Tester"
        };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        var jobA = new UploadJob { FileName = "PriceTableNA.lua", FilePath = fileA };
        var jobB = new UploadJob { FileName = "RaffleGold.lua", FilePath = fileB };

        var taskA = uploader.UploadAsync(jobA);
        var taskB = uploader.UploadAsync(jobB);

        await jobBStarted.Task.WaitAsync(TimeSpan.FromSeconds(5), TestContext.Current.CancellationToken);
        bool okB = await taskB;
        allowJobAComplete.TrySetResult();
        bool okA = await taskA;

        Assert.True(okA);
        Assert.False(okB);
        Assert.Equal(1f, jobA.Progress);
        Assert.Empty(jobA.ErrorMessage);
        Assert.NotEmpty(jobB.ErrorMessage);
        // HTML response must be sanitized rather than dumping raw HTML tags
        Assert.DoesNotContain("<html>", jobB.ErrorMessage, StringComparison.OrdinalIgnoreCase);

        // Wait briefly for telemetry events
        await Task.Delay(100, TestContext.Current.CancellationToken);
        lock (events)
        {
            Assert.Contains(events, e => e.Contains("PriceTableNA.lua") && e.Contains("\"sync_completed\""));
            Assert.DoesNotContain(events, e => e.Contains("PriceTableNA.lua") && e.Contains("\"sync_failed\""));
            Assert.Contains(events, e => e.Contains("RaffleGold.lua") && e.Contains("\"sync_failed\""));
        }
    }

    [Fact]
    public async Task UploadService_UploadKioskObservations_DeduplicatesAndBatchesBy400()
    {
        var batchSizes = new List<int>();
        var handler = new FakeHttpMessageHandler(async (req, ct) =>
        {
            var json = await req.Content!.ReadAsStringAsync(ct);
            using var doc = JsonDocument.Parse(json);
            batchSizes.Add(doc.RootElement.GetProperty("kiosks").GetArrayLength());
            return new HttpResponseMessage(HttpStatusCode.OK);
        });

        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_verified_token_123"
        };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        // 850 unique traders + 10 duplicate traders with older timestamps -> 850 unique -> batches of 400, 400, 50
        var obs = new List<KioskObservation>();
        for (int i = 0; i < 850; i++)
        {
            obs.Add(new KioskObservation
            {
                Trader = $"Trader_{i:D4}",
                GuildName = $"Guild_{i}",
                Zone = "Grahtwood",
                Timestamp = 1700001000 + i
            });
        }
        for (int i = 0; i < 10; i++)
        {
            obs.Add(new KioskObservation
            {
                Trader = $"Trader_{i:D4}",
                GuildName = "StaleGuild",
                Zone = "Grahtwood",
                Timestamp = 1700000000
            });
        }

        bool ok = await uploader.UploadKioskObservationsAsync(obs, TestContext.Current.CancellationToken);
        Assert.True(ok);
        Assert.Equal(new[] { 400, 400, 50 }, batchSizes);
    }

    // ── UpdateInstaller Rollback & Timestamped .prev Recovery ───────────────

    [Fact]
    public void UpdateInstaller_RecoverPendingUpdate_RestoresTimestampedPrevToOriginalExe()
    {
        var fs = new InMemoryRollbackFs();
        fs.WriteAllText("/app/RedfurSync.exe", "BROKEN_NEW");
        fs.WriteAllText("/app/RedfurSync.exe.1763570000000.prev", "GOOD_OLD");
        fs.WriteAllText("/app/pending.json", JsonSerializer.Serialize(new PendingUpdateRecord
        {
            Sequence = 12,
            FromVersion = "1.9.9",
            ToVersion = "1.9.10",
            State = "launching",
            Started = 1763570000
        }));

        UpdateInstaller.RecoverPendingUpdate("/app", fs);

        Assert.Equal("GOOD_OLD", fs.ReadAllText("/app/RedfurSync.exe"));
        Assert.False(fs.FileExists("/app/RedfurSync.exe.1763570000000.prev"));
        Assert.Contains("recovered_rollback", fs.ReadAllText("/app/pending.json"), StringComparison.Ordinal);
    }

    [Fact]
    public void UpdateInstaller_ApplyWithHandshake_QuarantinesLockedExeOnTimeoutRollback()
    {
        var fs = new InMemoryRollbackFs { ThrowOnDeleteExe = true };
        fs.WriteAllText("/app/RedfurSync.exe", "ORIGINAL_EXE");
        fs.WriteAllText("/stage/Update.tmp", "HUNG_NEW_EXE");

        var installer = new UpdateInstaller(fs, _ => { /* never writes HEALTHY */ });
        var result = installer.ApplyWithHandshake(
            "/app/RedfurSync.exe",
            "/stage/Update.tmp",
            sequence: 77,
            fromVersion: "1.9.10",
            toVersion: "1.9.11",
            handshakeTimeout: TimeSpan.FromMilliseconds(150));

        Assert.False(result.Ok);
        // Original binary must be restored despite DeleteFile throwing on locked exePath
        Assert.Equal("ORIGINAL_EXE", fs.ReadAllText("/app/RedfurSync.exe"));
        Assert.Contains(fs.EnumerateFiles("/app", "*.failed.*"), f => fs.ReadAllText(f) == "HUNG_NEW_EXE");
    }

    // ── LuaStreamingReader & KioskReconScanner Hardening ────────────────────

    [Fact]
    public void LuaStreamingReader_UnescapesStringsIgnoresNestedSubtablesAndDeduplicates()
    {
        using var tmp = new TemporaryDirectory();
        var lua = """
            FissalRelaySavedVars =
            {
                ["Default"] =
                {
                    ["@Acc1"] =
                    {
                        ["$AccountWide"] =
                        {
                            ["kiosks"] =
                            {
                                ["Kiosk \"Alpha\" \\ East"] =
                                {
                                    ["guildName"] = "Redfur \"Prime\" Guild",
                                    ["zone"] = "Mournhold",
                                    ["timestamp"] = 1700000200,
                                    ["meta"] =
                                    {
                                        ["guildName"] = "WRONG_NESTED_GUILD",
                                        ["timestamp"] = 9999999999,
                                    },
                                },
                                ["InlineTrader"] = { ["guildName"] = "Inline Guild", ["zone"] = "Elden Root", ["timestamp"] = 1700000300 },
                            },
                        },
                    },
                    ["@Acc2"] =
                    {
                        ["$AccountWide"] =
                        {
                            ["kiosks"] =
                            {
                                ["Kiosk \"Alpha\" \\ East"] =
                                {
                                    ["guildName"] = "Stale Guild",
                                    ["zone"] = "Mournhold",
                                    ["timestamp"] = 1700000100,
                                },
                            },
                        },
                    },
                },
            }
            """;
        var path = tmp.WriteFile("FissalRelay.lua", lua);

        var kiosks = LuaStreamingReader.ReadKioskObservations(path, TestContext.Current.CancellationToken);

        Assert.Equal(2, kiosks.Count);
        var alpha = kiosks.Single(k => k.Trader == "Kiosk \"Alpha\" \\ East");
        Assert.Equal("Redfur \"Prime\" Guild", alpha.GuildName);
        Assert.Equal(1700000200, alpha.Timestamp);

        var inline = kiosks.Single(k => k.Trader == "InlineTrader");
        Assert.Equal("Inline Guild", inline.GuildName);
        Assert.Equal("Elden Root", inline.Zone);
    }

    [Fact]
    public void KioskReconScanner_ExportInactivesCsv_EscapesQuotesCommasAndNewlines()
    {
        var audit = new InactivityAudit
        {
            GuildId = 1,
            GuildName = "Redfur Trading Post",
            MinDays = 14,
            Members = new List<InactiveMember>
            {
                new()
                {
                    Name = "@Test, \"User\"",
                    Days = 30,
                    Rank = "Rank, 1",
                    Note = "Line1\nLine2 \"quoted\""
                }
            }
        };

        string csv = KioskReconScanner.ExportInactivesCsv(audit);
        Assert.Contains("\"@Test, \"\"User\"\"\"", csv, StringComparison.Ordinal);
        Assert.Contains("\"Rank, 1\"", csv, StringComparison.Ordinal);
        Assert.Contains("\"Line1\nLine2 \"\"quoted\"\"\"", csv, StringComparison.Ordinal);
    }

    // ── AddonInstallerService Validation Hardening ──────────────────────────

    [Fact]
    public async Task AddonInstallerService_SyncRaffleManifest_RejectsBadHashAndUnsignedLuaAndEscapesInjection()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("ESO/live");
        var cfg = new AppConfig { ServerUrl = "https://relay.invalid/upload", DeviceToken = "rfr_token" };

        // 1. Unsigned raw Lua (even with valid SHA-256 hash and FR.OfficialRaffleLedger marker) MUST fail closed
        const string unsignedLua = "-- FR.OfficialRaffleLedger\nos.execute('calc.exe')";
        var unsignedHash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(unsignedLua))).ToLowerInvariant();
        var unsignedJson = JsonSerializer.Serialize(new
        {
            ok = true,
            weekLabel = "Week 42",
            hash = unsignedHash,
            lua = unsignedLua
        });
        using var unsignedUploader = new UploadService(cfg,
            new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(unsignedJson, Encoding.UTF8, "application/json")
            })),
            FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        Assert.False(await AddonInstallerService.SyncRaffleManifestAsync(unsignedUploader, liveDir, cancellationToken: TestContext.Current.CancellationToken));
        Assert.False(File.Exists(Path.Combine(liveDir, "AddOns", "FissalRelay", "FissalRelay_RaffleData.lua")));

        // 2. Typed JSON data with bad dataHash MUST fail closed
        const string sampleData = "{\"officialRaffleLedger\":{\"sealed\":true,\"weekStart\":1797206400,\"weekLabel\":\"Week 42\",\"sealedAt\":1797292800}}";
        var badDataHashJson = $"{{\"ok\":true,\"weekLabel\":\"Week 42\",\"dataHash\":\"{new string('0', 64)}\",\"data\":{sampleData}}}";
        using var badHashUploader = new UploadService(cfg,
            new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(badDataHashJson, Encoding.UTF8, "application/json")
            })),
            FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        Assert.False(await AddonInstallerService.SyncRaffleManifestAsync(badHashUploader, liveDir, cancellationToken: TestContext.Current.CancellationToken));

        // 3. Typed JSON data missing dataHash MUST fail closed
        var missingHashJson = $"{{\"ok\":true,\"weekLabel\":\"Week 42\",\"data\":{sampleData}}}";
        using var missingHashUploader = new UploadService(cfg,
            new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(missingHashJson, Encoding.UTF8, "application/json")
            })),
            FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        Assert.False(await AddonInstallerService.SyncRaffleManifestAsync(missingHashUploader, liveDir, cancellationToken: TestContext.Current.CancellationToken));

        // 4. Valid dataHash + invalid Ed25519 signature MUST fail closed (never fall back to unsigned data)
        var validDataHash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(sampleData))).ToLowerInvariant();
        var badSigJson = $"{{\"ok\":true,\"weekLabel\":\"Week 42\",\"dataHash\":\"{validDataHash}\",\"signature\":\"{Convert.ToBase64String(new byte[64])}\",\"data\":{sampleData}}}";
        using var badSigUploader = new UploadService(cfg,
            new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(badSigJson, Encoding.UTF8, "application/json")
            })),
            FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        Assert.False(await AddonInstallerService.SyncRaffleManifestAsync(badSigUploader, liveDir, cancellationToken: TestContext.Current.CancellationToken));

        // 5. Typed JSON data attempting Lua breakout in string fields MUST be safely escaped inside string literals
        var injectedData = JsonSerializer.Serialize(new
        {
            officialRaffleLedger = new
            {
                @sealed = true,
                weekStart = 1797206400L,
                weekLabel = "Week 42\" }; os.execute(\"calc.exe\"); --\n]] os.execute('x') [[",
                sealedAt = 1797292800L
            }
        });
        var injectedHash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(injectedData))).ToLowerInvariant();
        var injectedJson = $"{{\"ok\":true,\"weekLabel\":\"Week 42\",\"dataHash\":\"{injectedHash}\",\"data\":{injectedData}}}";
        using var injectedUploader = new UploadService(cfg,
            new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(injectedJson, Encoding.UTF8, "application/json")
            })),
            FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        Assert.True(await AddonInstallerService.SyncRaffleManifestAsync(injectedUploader, liveDir, cancellationToken: TestContext.Current.CancellationToken));
        var writtenLua = File.ReadAllText(Path.Combine(liveDir, "AddOns", "FissalRelay", "FissalRelay_RaffleData.lua"));
        Assert.DoesNotContain("\nos.execute", writtenLua, StringComparison.Ordinal);
        Assert.Contains("weekLabel = \"Week 42\\\" }; os.execute(\\\"calc.exe\\\"); --\\n]] os.execute('x') [[\"", writtenLua, StringComparison.Ordinal);
    }

    [Fact]
    public async Task AddonInstallerService_SyncBidPlanManifest_FailsClosedOnMissingHashOrUnsignedLuaOrBadSignature()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("ESO/live");
        var cfg = new AppConfig { ServerUrl = "https://relay.invalid/upload", DeviceToken = "rfr_token" };

        // 1. Unsigned raw Lua (even with matching hash) -> fail closed
        const string unsignedPlanLua = "FR.ActiveBidPlan = { stops = {} }\nos.execute('calc.exe')";
        var unsignedPlanHash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(unsignedPlanLua))).ToLowerInvariant();
        var unsignedPlanJson = JsonSerializer.Serialize(new
        {
            ok = true,
            label = "Plan A",
            hash = unsignedPlanHash,
            lua = unsignedPlanLua
        });
        using var unsignedUploader = new UploadService(cfg,
            new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(unsignedPlanJson, Encoding.UTF8, "application/json")
            })),
            FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        Assert.False(await AddonInstallerService.SyncBidPlanManifestAsync(unsignedUploader, liveDir, cancellationToken: TestContext.Current.CancellationToken));

        // 2. Typed JSON missing dataHash -> fail closed
        const string samplePlanData = "{\"activeBidPlan\":{\"version\":1,\"weekStart\":1797206400,\"targetFlipTs\":1797811200,\"label\":\"Plan A\",\"entries\":[]}}";
        var noHashJson = $"{{\"ok\":true,\"label\":\"Plan A\",\"data\":{samplePlanData}}}";
        using var noHashUploader = new UploadService(cfg,
            new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(noHashJson, Encoding.UTF8, "application/json")
            })),
            FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        Assert.False(await AddonInstallerService.SyncBidPlanManifestAsync(noHashUploader, liveDir, cancellationToken: TestContext.Current.CancellationToken));

        // 3. Valid dataHash + invalid signature -> fail closed
        var planDataHash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(samplePlanData))).ToLowerInvariant();
        var badSigJson = $"{{\"ok\":true,\"label\":\"Plan A\",\"dataHash\":\"{planDataHash}\",\"signature\":\"{Convert.ToBase64String(new byte[64])}\",\"data\":{samplePlanData}}}";
        using var badSigUploader = new UploadService(cfg,
            new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(badSigJson, Encoding.UTF8, "application/json")
            })),
            FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        Assert.False(await AddonInstallerService.SyncBidPlanManifestAsync(badSigUploader, liveDir, cancellationToken: TestContext.Current.CancellationToken));
    }

    [Fact]
    public async Task AddonInstallerService_DownloadTtcPriceTable_BlocksUntrustedRedirectAndZipSlip()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("ESO/live");

        // 1. Untrusted redirect off tamrieltradecentre.com must be rejected
        var redirectHandler = new FakeHttpMessageHandler((_, _) =>
        {
            var resp = new HttpResponseMessage(HttpStatusCode.Found);
            resp.Headers.Location = new Uri("https://evil.example.com/PriceTable.zip");
            return Task.FromResult(resp);
        });
        using var redirectClient = new HttpClient(redirectHandler);
        bool redirectOk = await AddonInstallerService.DownloadAndInstallTtcPriceTableAsync(liveDir, redirectClient, TestContext.Current.CancellationToken);
        Assert.False(redirectOk);

        // 2. Zip-slip entry must be rejected
        byte[] evilZip;
        using (var ms = new MemoryStream())
        {
            using (var zip = new System.IO.Compression.ZipArchive(ms, System.IO.Compression.ZipArchiveMode.Create, leaveOpen: true))
            {
                var entry = zip.CreateEntry("../escaped.lua");
                using var w = new StreamWriter(entry.Open());
                w.Write("-- malicious");
            }
            evilZip = ms.ToArray();
        }
        var slipHandler = new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
        {
            Content = new ByteArrayContent(evilZip)
        }));
        using var slipClient = new HttpClient(slipHandler);
        bool slipOk = await AddonInstallerService.DownloadAndInstallTtcPriceTableAsync(liveDir, slipClient, TestContext.Current.CancellationToken);
        Assert.False(slipOk);
        Assert.False(File.Exists(Path.Combine(liveDir, "AddOns", "escaped.lua")));
    }

    [Fact]
    public void UpdateTrustVerifier_VerifyRawSignature_ValidatesEd25519Payload()
    {
        using var key = Key.Create(SignatureAlgorithm.Ed25519);
        var pub = key.PublicKey.Export(KeyBlobFormat.RawPublicKey);
        var payload = Encoding.UTF8.GetBytes("FR.ActiveBidPlan = { stops = {} }");
        var sigB64 = Convert.ToBase64String(Sign(key, payload));

        var (okGood, _) = UpdateTrustVerifier.VerifyRawSignature(payload, sigB64, new[] { pub });
        Assert.True(okGood);

        var tampered = Encoding.UTF8.GetBytes("FR.ActiveBidPlan = { stops = { hacked = true } }");
        var (okBad, _) = UpdateTrustVerifier.VerifyRawSignature(tampered, sigB64, new[] { pub });
        Assert.False(okBad);
    }

    [Fact]
    public async Task AddonInstallerService_DownloadDependency_RejectsPathTraversalAndHttpUrl()
    {
        using var tmp = new TemporaryDirectory();
        var liveDir = tmp.CreateDirectory("ESO/live");

        bool traversalOk = await AddonInstallerService.DownloadAndInstallDependencyAsync(
            liveDir, "../EvilDep", "https://redfur.ech-o.net/api/relay/v1/download-dep/lam2", cancellationToken: TestContext.Current.CancellationToken);
        Assert.False(traversalOk);

        bool httpOk = await AddonInstallerService.DownloadAndInstallDependencyAsync(
            liveDir, "LibAddonMenu-2.0", "http://redfur.ech-o.net/api/relay/v1/download-dep/lam2", cancellationToken: TestContext.Current.CancellationToken);
        Assert.False(httpOk);
    }

    [Fact]
    public void AddonInstallerService_ShouldOverwriteInstalledExe_PreventsDowngrade()
    {
        Assert.False(AddonInstallerService.ShouldOverwriteInstalledExe("1.9.6.0", "1.9.10.0"));
        Assert.False(AddonInstallerService.ShouldOverwriteInstalledExe("1.9.6", "1.9.10+abc123"));
        Assert.True(AddonInstallerService.ShouldOverwriteInstalledExe("1.9.10", "1.9.6"));
        Assert.True(AddonInstallerService.ShouldOverwriteInstalledExe("1.9.10", "1.9.10"));
        Assert.True(AddonInstallerService.ShouldOverwriteInstalledExe("1.9.10", null));
    }

    // ── FileWatcherService TTC Removal, Privacy & Async Disposal ────────────

    [Fact]
    public void FileWatcherService_DoesNotWatchTtc_AndAssistantContextOmitsMachineName()
    {
        Assert.DoesNotContain("TamrielTradeCentre.lua", FileWatcherService.WatchedFiles);

        using var tmp = new TemporaryDirectory();
        var spoolPath = tmp.CreateDirectory("spool");
        var cfg = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_token",
            DisplayName = "EchoTiger"
        };
        using var uploader = new UploadService(cfg, FakeHttpMessageHandler.Returning(HttpStatusCode.OK), FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, cfg, uploader, spoolPath, _ => { });

        string ctx = watcher.GetAssistantContext();
        Assert.DoesNotContain("Machine:", ctx, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain(Environment.MachineName, ctx, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public async Task FileWatcherService_DisposeAsync_CancelsBlockedUploadCleanly()
    {
        using var tmp = new TemporaryDirectory();
        var sourcePath = tmp.WriteFile("source/PriceTableNA.lua", "payload-block");
        var spoolPath = tmp.CreateDirectory("spool");
        var uploadEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

        var blockingHandler = new FakeHttpMessageHandler(async (req, ct) =>
        {
            if (req.RequestUri?.AbsolutePath.EndsWith("/events", StringComparison.OrdinalIgnoreCase) == true)
                return new HttpResponseMessage(HttpStatusCode.Created);
            uploadEntered.TrySetResult();
            await Task.Delay(TimeSpan.FromSeconds(30), ct);
            return new HttpResponseMessage(HttpStatusCode.OK);
        });

        var cfg = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_token",
            DisplayName = "Fixture"
        };
        using var uploader = new UploadService(cfg, blockingHandler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        var watcher = new FileWatcherService(_ => { }, cfg, uploader, spoolPath, _ => { });

        await watcher.EnqueueFileForTestAsync(sourcePath);
        await uploadEntered.Task.WaitAsync(TimeSpan.FromSeconds(5), TestContext.Current.CancellationToken);

        await watcher.DisposeAsync();
    }

    private sealed class InMemoryRollbackFs : IUpdateFileSystem
    {
        private readonly Dictionary<string, string> _files = new(StringComparer.OrdinalIgnoreCase);
        public bool ThrowOnDeleteExe { get; set; }

        public bool FileExists(string path) => _files.ContainsKey(Normalize(path));
        public void WriteAllText(string path, string content) => _files[Normalize(path)] = content;
        public string ReadAllText(string path) => _files[Normalize(path)];

        public void DeleteFile(string path)
        {
            string norm = Normalize(path);
            if (ThrowOnDeleteExe && norm.EndsWith("RedfurSync.exe", StringComparison.OrdinalIgnoreCase))
                throw new UnauthorizedAccessException("Access to the path is denied (running process lock).");
            _files.Remove(norm);
        }

        public void MoveFile(string sourcePath, string destPath)
        {
            string src = Normalize(sourcePath);
            string dst = Normalize(destPath);
            if (!_files.TryGetValue(src, out var data))
                throw new FileNotFoundException("Missing source", src);
            _files[dst] = data;
            _files.Remove(src);
        }

        public void CopyFile(string sourcePath, string destPath, bool overwrite)
        {
            string src = Normalize(sourcePath);
            string dst = Normalize(destPath);
            if (!_files.TryGetValue(src, out var data))
                throw new FileNotFoundException("Missing source", src);
            if (!overwrite && _files.ContainsKey(dst))
                throw new IOException("Already exists");
            _files[dst] = data;
        }

        public string GetPathRoot(string path) => "/";

        public IEnumerable<string> EnumerateFiles(string directory, string searchPattern)
        {
            string prefix = Normalize(directory).TrimEnd('/') + "/";
            var keys = _files.Keys.Where(k => k.StartsWith(prefix, StringComparison.OrdinalIgnoreCase));
            if (searchPattern == "*.prev")
                return keys.Where(k => k.EndsWith(".prev", StringComparison.OrdinalIgnoreCase)).ToList();
            if (searchPattern == "*.failed.*")
                return keys.Where(k => k.Contains(".failed.", StringComparison.OrdinalIgnoreCase)).ToList();
            return keys.ToList();
        }

        private static string Normalize(string p) => p.Replace('\\', '/');
    }
}
