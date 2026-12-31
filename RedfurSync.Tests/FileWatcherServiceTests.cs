using System.Net;
using System.Threading.Channels;
using RedfurSync;
using Xunit;

namespace RedfurSync.Tests;

public sealed class FileWatcherServiceTests
{
    [Fact]
    public async Task SourceChangesWhileSnapshotUploads_QueuesLatestContents()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var sourcePath = temporaryDirectory.WriteFile("source/PriceTableNA.lua", "snapshot-a");
        var spoolPath = temporaryDirectory.CreateDirectory("spool");
        var requests = new SequencedHttpHandler();
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "Fixture"
        };
        using var uploader = new UploadService(config, requests, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { });

        await watcher.EnqueueFileForTestAsync(sourcePath);
        var first = await requests.NextAsync();
        File.WriteAllText(sourcePath, "snapshot-b");
        await watcher.EnqueueFileForTestAsync(sourcePath);

        Assert.Equal(1, requests.Count);
        first.Complete(new HttpResponseMessage(HttpStatusCode.OK));

        var second = await requests.NextAsync();
        Assert.Contains("snapshot-a", first.BodyText, StringComparison.Ordinal);
        Assert.DoesNotContain("snapshot-b", first.BodyText, StringComparison.Ordinal);
        Assert.Contains("snapshot-b", second.BodyText, StringComparison.Ordinal);
        Assert.DoesNotContain("snapshot-a", second.BodyText, StringComparison.Ordinal);
        second.Complete(new HttpResponseMessage(HttpStatusCode.OK));

        await WaitForJobsAsync(watcher, jobs => jobs.Count == 2 && jobs.All(job => job.Status == UploadStatus.Done));
        Assert.Empty(Directory.EnumerateFiles(spoolPath));
    }

    [Fact]
    public void IsGsFile_CorrectlyIdentifiesGuildStoreFiles()
    {
        Assert.True(FileWatcherService.IsGsFile("GS00Data.lua"));
        Assert.True(FileWatcherService.IsGsFile("GS01Data.lua"));
        Assert.True(FileWatcherService.IsGsFile("GS17Data.lua"));
        Assert.False(FileWatcherService.IsGsFile("FissalRelay.lua"));
        Assert.False(FileWatcherService.IsGsFile("PriceTableNA.lua"));
        Assert.False(FileWatcherService.IsGsFile("ItemLookUpTable_EN.lua"));
        Assert.False(FileWatcherService.IsGsFile("RaffleGold.lua"));
        Assert.False(FileWatcherService.IsGsFile("GSNotLua.txt"));
        Assert.False(FileWatcherService.IsGsFile(null));
        Assert.False(FileWatcherService.IsGsFile(string.Empty));
    }

    [Fact]
    public void JobOrdering_PrioritizesErrorsThenUploadingThenQueuedThenDone_AndNonGsBeforeGs()
    {
        int GetPriority(UploadStatus s) => s switch
        {
            UploadStatus.Failed => 0,
            UploadStatus.Uploading => 1,
            UploadStatus.Queued or UploadStatus.Cancelled => 2,
            UploadStatus.Done => 3,
            _ => 4
        };
        bool IsGs(string f) => FileWatcherService.IsGsFile(f);

        var jobs = new List<UploadJob>
        {
            new() { FileName = "GS02Data.lua", Status = UploadStatus.Done },
            new() { FileName = "FissalRelay.lua", Status = UploadStatus.Done },
            new() { FileName = "PriceTableNA.lua", Status = UploadStatus.Uploading },
            new() { FileName = "GS01Data.lua", Status = UploadStatus.Uploading },
            new() { FileName = "GS05Data.lua", Status = UploadStatus.Failed },
            new() { FileName = "FissalRelay.lua", Status = UploadStatus.Failed },
            new() { FileName = "RaffleGold.lua", Status = UploadStatus.Queued },
            new() { FileName = "GS03Data.lua", Status = UploadStatus.Queued },
        };

        var sorted = jobs
            .OrderBy(j => GetPriority(j.Status))
            .ThenBy(j => IsGs(j.FileName) ? 1 : 0)
            .ThenBy(j => j.FileName, StringComparer.OrdinalIgnoreCase)
            .ToList();

        // 1. Errors first (non-GS then GS)
        Assert.Equal("FissalRelay.lua", sorted[0].FileName);
        Assert.Equal(UploadStatus.Failed, sorted[0].Status);

        Assert.Equal("GS05Data.lua", sorted[1].FileName);
        Assert.Equal(UploadStatus.Failed, sorted[1].Status);

        // 2. Uploading next (non-GS then GS)
        Assert.Equal("PriceTableNA.lua", sorted[2].FileName);
        Assert.Equal(UploadStatus.Uploading, sorted[2].Status);

        Assert.Equal("GS01Data.lua", sorted[3].FileName);
        Assert.Equal(UploadStatus.Uploading, sorted[3].Status);

        // 3. Queued next (non-GS then GS)
        Assert.Equal("RaffleGold.lua", sorted[4].FileName);
        Assert.Equal(UploadStatus.Queued, sorted[4].Status);

        Assert.Equal("GS03Data.lua", sorted[5].FileName);
        Assert.Equal(UploadStatus.Queued, sorted[5].Status);

        // 4. Done last (non-GS then GS)
        Assert.Equal("FissalRelay.lua", sorted[6].FileName);
        Assert.Equal(UploadStatus.Done, sorted[6].Status);

        Assert.Equal("GS02Data.lua", sorted[7].FileName);
        Assert.Equal(UploadStatus.Done, sorted[7].Status);
    }

    [Fact]
    public async Task TriggerInitialSweep_WhenFissalRelayPresent_IgnoresGsFiles()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var savedVars = temporaryDirectory.CreateDirectory("SavedVariables");
        File.WriteAllText(Path.Combine(savedVars, "FissalRelay.lua"), "-- Fissal data");
        File.WriteAllText(Path.Combine(savedVars, "GS00Data.lua"), "-- MM data");

        var spoolPath = temporaryDirectory.CreateDirectory("spool");
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "Fixture",
            SyncMasterMerchantFiles = false,
        };
        using var uploader = new UploadService(config, FakeHttpMessageHandler.Returning(HttpStatusCode.OK), FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { })
        {
            WatchRootProvider = () => temporaryDirectory.Path,
        };

        await watcher.ReconcileExistingFilesAsync();

        var initialJobs = watcher.GetJobsSnapshot();
        Assert.Contains(initialJobs, j => j.FileName == "FissalRelay.lua");
        Assert.DoesNotContain(initialJobs, j => j.FileName == "GS00Data.lua");
        await WaitForJobsAsync(watcher, jobs => jobs.Count == 1 && jobs.All(j => j.Status == UploadStatus.Done));
    }

    [Fact]
    public async Task TriggerInitialSweep_WhenFissalRelayAbsent_EnqueuesGsFiles()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var savedVars = temporaryDirectory.CreateDirectory("SavedVariables");
        File.WriteAllText(Path.Combine(savedVars, "GS00Data.lua"), "-- MM data");

        var spoolPath = temporaryDirectory.CreateDirectory("spool");
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "Fixture",
            SyncMasterMerchantFiles = false,
        };
        using var uploader = new UploadService(config, FakeHttpMessageHandler.Returning(HttpStatusCode.OK), FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { })
        {
            WatchRootProvider = () => temporaryDirectory.Path,
        };

        await watcher.ReconcileExistingFilesAsync();

        Assert.Contains(watcher.GetJobsSnapshot(), j => j.FileName == "GS00Data.lua");
        await WaitForJobsAsync(watcher, jobs => jobs.Count == 1 && jobs.All(j => j.Status == UploadStatus.Done));
    }

    [Fact]
    public async Task TriggerInitialSweep_WhenSyncMasterMerchantFilesTrue_EnqueuesBoth()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var savedVars = temporaryDirectory.CreateDirectory("SavedVariables");
        File.WriteAllText(Path.Combine(savedVars, "FissalRelay.lua"), "-- Fissal data");
        File.WriteAllText(Path.Combine(savedVars, "GS00Data.lua"), "-- MM data");

        var spoolPath = temporaryDirectory.CreateDirectory("spool");
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "Fixture",
            SyncMasterMerchantFiles = true,
        };
        using var uploader = new UploadService(config, FakeHttpMessageHandler.Returning(HttpStatusCode.OK), FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { })
        {
            WatchRootProvider = () => temporaryDirectory.Path,
        };

        await watcher.ReconcileExistingFilesAsync();

        var bothJobs = watcher.GetJobsSnapshot();
        Assert.Contains(bothJobs, j => j.FileName == "FissalRelay.lua");
        Assert.Contains(bothJobs, j => j.FileName == "GS00Data.lua");
        await WaitForJobsAsync(watcher, jobs => jobs.Count == 2 && jobs.All(j => j.Status == UploadStatus.Done));
    }

    [Fact]
    public void IsFileLocked_DetectsWriterHoldingFileWithReadShareOnly()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var filePath = temporaryDirectory.WriteFile("SavedVariables/FissalRelay.lua", "-- initial");

        Assert.False(FileWatcherService.IsFileLocked(filePath));

        if (OperatingSystem.IsWindows())
        {
            using (var writer = new FileStream(filePath, FileMode.Open, FileAccess.Write, FileShare.Read))
            {
                Assert.True(FileWatcherService.IsFileLocked(filePath));
            }
            Assert.False(FileWatcherService.IsFileLocked(filePath));
        }
    }

    [Fact]
    public void IsFileLocked_ReturnsFalse_WhenOnlyAnotherReaderHoldsFile()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var filePath = temporaryDirectory.WriteFile("SavedVariables/FissalRelay.lua", "-- initial");

        if (OperatingSystem.IsWindows())
        {
            // OneDrive / Defender / the indexer hold read-only handles; that must not look like an ESO save in progress.
            using var reader = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            Assert.False(FileWatcherService.IsFileLocked(filePath));
        }
    }

    [Fact]
    public async Task StartAsync_CreatesSavedVariablesOnFreshEsoInstall_AndDoesNotSilentlyEnrollAnon()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var freshLive = temporaryDirectory.CreateDirectory("live"); // No SavedVariables folder yet
        var spoolPath = temporaryDirectory.CreateDirectory("spool");

        var handler = new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)));
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            UpdateUrl = string.Empty,
            DeviceToken = string.Empty,
            PairingCode = string.Empty
        };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { })
        {
            WatchRootProvider = () => freshLive
        };

        await watcher.StartAsync();

        Assert.True(Directory.Exists(Path.Combine(freshLive, "SavedVariables")));
        Assert.Equal(1, watcher.ActiveWatcherCount);
        Assert.Empty(config.DeviceToken);
        Assert.Empty(handler.Requests);
    }

    [Fact]
    public async Task RemoveJobAndRemoveJobs_ThreadSafelyPrunesCompletedAndFailedEntries()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var fileA = temporaryDirectory.WriteFile("source/FissalRelay.lua", "payload-a");
        var fileB = temporaryDirectory.WriteFile("source/PriceTableNA.lua", "payload-b");
        var fileC = temporaryDirectory.WriteFile("source/RaffleGold.lua", "payload-c");
        var spoolPath = temporaryDirectory.CreateDirectory("spool");
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "Fixture"
        };
        using var uploader = new UploadService(config, FakeHttpMessageHandler.Returning(HttpStatusCode.OK), FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { });

        await watcher.EnqueueFileForTestAsync(fileA);
        await watcher.EnqueueFileForTestAsync(fileB);
        await watcher.EnqueueFileForTestAsync(fileC);

        await WaitForJobsAsync(watcher, jobs => jobs.Count == 3 && jobs.All(j => j.Status == UploadStatus.Done));
        Assert.NotNull(watcher.LastCompletedSyncUtc);

        var jobA = watcher.GetJobsSnapshot().First(j => j.FileName == "FissalRelay.lua");
        Assert.True(watcher.RemoveJob(jobA));
        Assert.False(watcher.RemoveJob(jobA));
        Assert.Equal(2, watcher.GetJobsSnapshot().Length);

        int removedRest = watcher.RemoveJobs(watcher.GetJobsSnapshot().Where(j => j.Status == UploadStatus.Done && j.FileName == "PriceTableNA.lua").ToList());
        Assert.Equal(1, removedRest);
        var remaining = watcher.GetJobsSnapshot();
        Assert.Single(remaining);
        Assert.Equal("RaffleGold.lua", remaining[0].FileName);
    }

    [Fact]
    public void GetBidPlanPollInterval_Polls60SecondsDuringTuesdayWindow_And10MinutesOtherwise()
    {
        // 2026-12-22 is a Tuesday
        Assert.Equal(TimeSpan.FromSeconds(60), FileWatcherService.GetBidPlanPollInterval(new DateTime(2026, 12, 22, 11, 0, 0, DateTimeKind.Utc)));
        Assert.Equal(TimeSpan.FromSeconds(60), FileWatcherService.GetBidPlanPollInterval(new DateTime(2026, 12, 22, 18, 59, 0, DateTimeKind.Utc)));
        Assert.Equal(TimeSpan.FromMinutes(10), FileWatcherService.GetBidPlanPollInterval(new DateTime(2026, 12, 22, 10, 59, 0, DateTimeKind.Utc)));
        Assert.Equal(TimeSpan.FromMinutes(10), FileWatcherService.GetBidPlanPollInterval(new DateTime(2026, 12, 22, 20, 0, 0, DateTimeKind.Utc)));
        Assert.Equal(TimeSpan.FromMinutes(10), FileWatcherService.GetBidPlanPollInterval(new DateTime(2026, 12, 23, 15, 0, 0, DateTimeKind.Utc)));
    }

    [Fact]
    public async Task EsoClientLogTouch_TriggersBidPlanPreSync_AndNotifiesReloadWhenEsoRunning()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var liveDir = temporaryDirectory.CreateDirectory("live");
        var logsDir = Directory.CreateDirectory(Path.Combine(liveDir, "Logs")).FullName;
        Directory.CreateDirectory(Path.Combine(liveDir, "AddOns", "FissalRelay"));
        var spoolPath = temporaryDirectory.CreateDirectory("spool");

        var bidPlanDataObj = new
        {
            activeBidPlan = new
            {
                version = 1,
                weekStart = 1797361200L,
                targetFlipTs = 1797966000L,
                updatedAt = 1797960000L,
                updatedBy = "Fissal",
                label = "Tuesday Pre-Flip Plan",
                dryRunDefault = false,
                entries = new[]
                {
                    new
                    {
                        guildKey = "post",
                        guildId = 788815L,
                        guildName = "Redfur Trading Post",
                        trader = "Atazha",
                        city = "Rawl'kha",
                        zone = "REAPER'S MARCH",
                        isOutlaw = false,
                        amount = 5000000L,
                        priority = 1,
                        notes = "",
                        alreadyPlaced = false,
                        placedBy = ""
                    }
                }
            },
            syncedBidTemplates = Array.Empty<object>()
        };
        string bidPlanDataJson = System.Text.Json.JsonSerializer.Serialize(bidPlanDataObj);
        string bidPlanDataHash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(bidPlanDataJson))).ToLowerInvariant();
        string bidPlanJson = $"{{\"ok\":true,\"label\":\"Tuesday Pre-Flip Plan\",\"updatedAt\":1797960000000,\"dataHash\":\"{bidPlanDataHash}\",\"data\":{bidPlanDataJson}}}";

        var bidPlanSynced = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var statuses = new List<string>();
        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            var path = req.RequestUri?.AbsolutePath ?? "";
            if (path.EndsWith("/bid-plan/manifest", StringComparison.OrdinalIgnoreCase))
            {
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent(bidPlanJson, System.Text.Encoding.UTF8, "application/json")
                });
            }
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent("{\"ok\":false}", System.Text.Encoding.UTF8, "application/json")
            });
        });

        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_owner_token",
            DisplayName = "Echo"
        };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(msg =>
        {
            lock (statuses) statuses.Add(msg);
            if (msg.Contains("/reloadui", StringComparison.OrdinalIgnoreCase))
                bidPlanSynced.TrySetResult();
        }, config, uploader, spoolPath, _ => { })
        {
            WatchRootProvider = () => liveDir,
            IsEsoRunningProvider = () => true,
            EsoLaunchSyncCooldown = TimeSpan.FromSeconds(30),
        };

        watcher.OnEsoClientLogTouched(null, new FileSystemEventArgs(WatcherChangeTypes.Changed, logsDir, "client.log"));
        await bidPlanSynced.Task.WaitAsync(TimeSpan.FromSeconds(5), TestContext.Current.CancellationToken);

        var writtenPath = Path.Combine(liveDir, "AddOns", "FissalRelay", "FissalRelay_BidPlan.lua");
        Assert.True(File.Exists(writtenPath));
        Assert.Contains("targetFlipTs = 1797966000", File.ReadAllText(writtenPath));
        string[] statusSnapshot;
        lock (statuses) statusSnapshot = statuses.ToArray();
        Assert.Contains(statusSnapshot, s => s.Contains("New Fissal Bid Plan synced", StringComparison.Ordinal));
    }

    [Fact]
    public async Task IncrementalSalesSync_UploadsOnlyMissingSales_AndSkipsFullFileWhenStaffUnchanged()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var spoolPath = temporaryDirectory.CreateDirectory("spool");
        var sourcePath = temporaryDirectory.WriteFile("SavedVariables/FissalRelay.lua", @"
FissalRelay_SavedVariables = {
    [""sales""] = {
        [""4739095250142756001""] = {
            [""timestamp""] = 1797966100,
            [""guildId""] = 788815,
            [""seller""] = ""@EchoTiger"",
            [""buyer""] = ""@BuyerA"",
            [""itemLink""] = ""|H0:item:54173:30:1:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0|h[Dreugh Wax]|h"",
            [""price""] = 22000,
            [""quant""] = 1,
            [""wasKiosk""] = true,
        },
        [""4739095250142756002""] = {
            [""timestamp""] = 1797966200,
            [""guildId""] = 788815,
            [""seller""] = ""@EchoTiger"",
            [""buyer""] = ""@BuyerB"",
            [""itemLink""] = ""|H0:item:54173:30:1:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0:0|h[Dreugh Wax]|h"",
            [""price""] = 24000,
            [""quant""] = 1,
            [""wasKiosk""] = true,
        },
    },
}
");

        var hitPaths = new List<string>();
        string? ingestBody = null;
        var handler = new FakeHttpMessageHandler(async (req, ct) =>
        {
            var path = req.RequestUri?.AbsolutePath ?? "";
            lock (hitPaths) hitPaths.Add(path);

            if (path.EndsWith("/sales/known", StringComparison.OrdinalIgnoreCase))
            {
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent("{\"missingSaleIds\":[\"4739095250142756002\"]}", System.Text.Encoding.UTF8, "application/json")
                };
            }
            if (path.EndsWith("/sales/ingest", StringComparison.OrdinalIgnoreCase))
            {
                ingestBody = await req.Content!.ReadAsStringAsync(ct);
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent("{\"ok\":true,\"salesInserted\":1}", System.Text.Encoding.UTF8, "application/json")
                };
            }
            return new HttpResponseMessage(HttpStatusCode.OK);
        });

        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "Fixture"
        };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { });

        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitForJobsAsync(watcher, jobs => jobs.Count == 1 && jobs[0].Status == UploadStatus.Done);

        Assert.Contains(hitPaths, p => p.EndsWith("/sales/known", StringComparison.OrdinalIgnoreCase));
        Assert.Contains(hitPaths, p => p.EndsWith("/sales/ingest", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(hitPaths, p => p.EndsWith("/files", StringComparison.OrdinalIgnoreCase));
        Assert.NotNull(ingestBody);
        Assert.Contains("4739095250142756002", ingestBody);
        Assert.DoesNotContain("4739095250142756001", ingestBody);
        Assert.Contains("Redfur Trading Post", ingestBody);
    }

    [Fact]
    public async Task IncrementalSalesSync_WhenReadSalesByIdsExtractsFewerThanMissing_FallsBackToFullUpload()
    {
        using var tempDir = new TemporaryDirectory();
        var lua = @"
FissalRelay_SavedVariables = {
    [""sales""] = {
        [""4739095250142756001""] = { [""timestamp""] = 1797966100, [""guildId""] = 788815, [""price""] = 5000, [""seller""] = ""@A"" },
        [""4739095250142756002""] = { [""timestamp""] = 1797966200, [""guildId""] = 788815, [""price""] = 0, [""seller""] = ""@B"" },
    },
}";
        var sourcePath = tempDir.WriteFile("SavedVariables/FissalRelay.lua", lua);
        var spoolPath = tempDir.CreateDirectory("spool");
        var hitPaths = new List<string>();
        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            var path = req.RequestUri?.AbsolutePath ?? "";
            lock (hitPaths) hitPaths.Add(path);
            if (path.EndsWith("/sales/known", StringComparison.OrdinalIgnoreCase))
            {
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent("{\"missingSaleIds\":[\"4739095250142756001\",\"4739095250142756002\"]}")
                });
            }
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"ok\":true}") });
        });
        var config = new AppConfig { ServerUrl = "https://relay.invalid/upload", DeviceToken = "rfr_fixture_token", DisplayName = "Fixture" };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { });

        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitForJobsAsync(watcher, jobs => jobs.Count == 1 && jobs[0].Status == UploadStatus.Done);

        Assert.Contains(hitPaths, p => p.EndsWith("/files", StringComparison.OrdinalIgnoreCase));
    }

    [Fact]
    public async Task PairDeviceAsync_WhileAnonymousUploadInFlight_DoesNotPoisonVerifiedFileHash()
    {
        using var tempDir = new TemporaryDirectory();
        var savedVars = tempDir.CreateDirectory("SavedVariables");
        var sourcePath = tempDir.WriteFile("SavedVariables/FissalRelay.lua", "FissalRelay_SavedVariables={[\"sales\"]={[\"1\"]={[\"timestamp\"]=1797966100,[\"guildId\"]=788815,[\"price\"]=500}}}");
        var spoolPath = tempDir.CreateDirectory("spool");
        var firstUploadStarted = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
        var releaseFirstUpload = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);
        int uploadCount = 0;

        var handler = new FakeHttpMessageHandler(async (req, ct) =>
        {
            var path = req.RequestUri?.AbsolutePath ?? "";
            if (path.EndsWith("/pair", StringComparison.OrdinalIgnoreCase))
            {
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent("{\"token\":\"rfr_verified_token\",\"displayName\":\"Verified\",\"isAnonymous\":false}")
                };
            }
            if (path.EndsWith("/sales/known", StringComparison.OrdinalIgnoreCase))
            {
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent("{\"missingSaleIds\":[]}")
                };
            }
            if (path.EndsWith("/files", StringComparison.OrdinalIgnoreCase))
            {
                int n = Interlocked.Increment(ref uploadCount);
                var auth = req.Headers.Authorization?.Parameter ?? "";
                if (n == 1)
                {
                    firstUploadStarted.TrySetResult(auth);
                    return await releaseFirstUpload.Task.WaitAsync(ct);
                }
                return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"ok\":true}") };
            }
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"ok\":true}") };
        });

        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_anon_token",
            PairingCode = "123456",
            DisplayName = "Anon",
        };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { })
        {
            WatchRootProvider = () => tempDir.Path
        };

        await watcher.EnqueueFileForTestAsync(sourcePath);
        await firstUploadStarted.Task.WaitAsync(TimeSpan.FromSeconds(5), TestContext.Current.CancellationToken);

        var pairRes = await watcher.PairDeviceAsync();
        Assert.True(pairRes.ok);

        releaseFirstUpload.TrySetResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"ok\":true}") });
        await WaitForJobsAsync(watcher, jobs => jobs.Count == 1 && jobs[0].Status == UploadStatus.Done);

        Assert.DoesNotContain(sourcePath, config.SyncedFileHashes.Keys);

        await watcher.ReconcileExistingFilesAsync();
        await WaitForJobsAsync(watcher, jobs => jobs.Count == 2 && jobs.All(j => j.Status == UploadStatus.Done));
    }

    [Fact]
    public async Task IncrementalSalesSync_WhenVacanciesOrKnownGuildsPresentWithZeroKiosks_FallsBackToFullUpload()
    {
        using var tempDir = new TemporaryDirectory();
        var lua = "FissalRelay_SavedVariables={[\"sales\"]={[\"4739095250142756001\"]={[\"timestamp\"]=1797966100,[\"guildId\"]=788815,[\"price\"]=5000}},[\"postFlipVacancies\"]={[\"1797966000|Rubyn Denile\"]={[\"weekStart\"]=1797966000,[\"trader\"]=\"Rubyn Denile\",[\"status\"]=\"vacant\",[\"firstVacantAt\"]=1797966100}}}";
        var sourcePath = tempDir.WriteFile("SavedVariables/FissalRelay.lua", lua);
        var spoolPath = tempDir.CreateDirectory("spool");
        var hitPaths = new List<string>();
        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            var path = req.RequestUri?.AbsolutePath ?? "";
            lock (hitPaths) hitPaths.Add(path);
            if (path.EndsWith("/sales/known", StringComparison.OrdinalIgnoreCase))
            {
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent("{\"missingSaleIds\":[]}")
                });
            }
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"ok\":true}") });
        });
        var config = new AppConfig { ServerUrl = "https://relay.invalid/upload", DeviceToken = "rfr_fixture_token", DisplayName = "Fixture" };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { });

        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitForJobsAsync(watcher, jobs => jobs.Count == 1 && jobs[0].Status == UploadStatus.Done);

        Assert.Contains(hitPaths, p => p.EndsWith("/files", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(hitPaths, p => p.EndsWith("/kiosks/ingest", StringComparison.OrdinalIgnoreCase));
    }

    [Fact]
    public async Task IncrementalSalesSync_WhenVacancyDisplacedFromOrKioskSourceChanges_ReuploadsKiosks()
    {
        using var tempDir = new TemporaryDirectory();
        string Build(string source, string displaced) =>
            $"FissalRelay_SavedVariables={{[\"sales\"]={{[\"4739095250142756001\"]={{[\"timestamp\"]=1797966100,[\"guildId\"]=788815,[\"price\"]=5000}}}},[\"kiosks\"]={{[\"Nelvon Galen\"]={{[\"trader\"]=\"Nelvon Galen\",[\"guildId\"]=788815,[\"guildName\"]=\"Redfur Trading Post\",[\"timestamp\"]=1797966100,[\"source\"]=\"{source}\"}}}},[\"postFlipVacancies\"]={{[\"1797966000|Rubyn Denile\"]={{[\"weekStart\"]=1797966000,[\"trader\"]=\"Rubyn Denile\",[\"status\"]=\"vacant\",[\"firstVacantAt\"]=1797966100,[\"displacedFromTrader\"]=\"{displaced}\"}}}}}}";

        var sourcePath = tempDir.WriteFile("SavedVariables/FissalRelay.lua", Build("Reticle", "OldA"));
        var spoolPath = tempDir.CreateDirectory("spool");
        int kioskIngestCount = 0;
        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            var path = req.RequestUri?.AbsolutePath ?? "";
            if (path.EndsWith("/kiosks/ingest", StringComparison.OrdinalIgnoreCase))
                Interlocked.Increment(ref kioskIngestCount);
            if (path.EndsWith("/sales/known", StringComparison.OrdinalIgnoreCase))
            {
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent("{\"missingSaleIds\":[]}")
                });
            }
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"ok\":true}") });
        });
        var config = new AppConfig { ServerUrl = "https://relay.invalid/upload", DeviceToken = "rfr_fixture_token", DisplayName = "Fixture" };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { });

        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitForJobsAsync(watcher, jobs => jobs.Count == 1 && jobs[0].Status == UploadStatus.Done);
        Assert.Equal(1, kioskIngestCount);

        File.WriteAllText(sourcePath, Build("PostFlipVacant", "NewB"));
        await watcher.EnqueueFileForTestAsync(sourcePath);
        await WaitForJobsAsync(watcher, jobs => jobs.Count == 2 && jobs.All(j => j.Status == UploadStatus.Done));
        Assert.Equal(2, kioskIngestCount);
    }

    [Fact]
    public async Task SetupWatchers_WhenLogsDirCreatedAfterStart_AttachesLogWatcherAndTriggersPreSync()
    {
        using var tempDir = new TemporaryDirectory();
        var liveDir = tempDir.CreateDirectory("live");
        var spoolPath = tempDir.CreateDirectory("spool");
        int bidPlanHits = 0;
        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            if (req.RequestUri?.AbsolutePath.Contains("bid-plan", StringComparison.OrdinalIgnoreCase) == true)
                Interlocked.Increment(ref bidPlanHits);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
        });
        var config = new AppConfig { ServerUrl = "https://relay.invalid/upload", UpdateUrl = string.Empty, DeviceToken = "rfr_fixture_token", DisplayName = "Fixture" };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { })
        {
            WatchRootProvider = () => liveDir
        };

        await watcher.StartAsync();
        var logsDir = Path.Combine(liveDir, "Logs");
        Directory.CreateDirectory(logsDir);
        await watcher.ReconcileExistingFilesAsync();

        File.WriteAllText(Path.Combine(logsDir, "client.log"), "eso launch");
        var deadline = DateTime.UtcNow.AddSeconds(5);
        while (Volatile.Read(ref bidPlanHits) == 0 && DateTime.UtcNow < deadline)
            await Task.Delay(50, TestContext.Current.CancellationToken);

        Assert.True(Volatile.Read(ref bidPlanHits) >= 1);
    }

    [Fact]
    public async Task OnEsoClientLogTouched_ClockMovesBackward_StillTriggersSync()
    {
        using var tempDir = new TemporaryDirectory();
        var spoolPath = tempDir.CreateDirectory("spool");
        int raffleHits = 0;
        var currentNow = new DateTime(2026, 12, 22, 18, 0, 0, DateTimeKind.Utc);
        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            if (req.RequestUri?.AbsolutePath.Contains("raffle", StringComparison.OrdinalIgnoreCase) == true)
                Interlocked.Increment(ref raffleHits);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
        });
        var config = new AppConfig { ServerUrl = "https://relay.invalid/upload", DeviceToken = "rfr_fixture_token", DisplayName = "Fixture" };
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        using var watcher = new FileWatcherService(_ => { }, config, uploader, spoolPath, _ => { })
        {
            WatchRootProvider = () => tempDir.Path,
            UtcNowProvider = () => currentNow
        };

        watcher.OnEsoClientLogTouched(null, new FileSystemEventArgs(WatcherChangeTypes.Changed, tempDir.Path, "client.log"));
        var deadline = DateTime.UtcNow.AddSeconds(3);
        while (Volatile.Read(ref raffleHits) < 1 && DateTime.UtcNow < deadline) await Task.Delay(25, TestContext.Current.CancellationToken);
        Assert.Equal(1, Volatile.Read(ref raffleHits));

        // Simulate NTP backward jump; elapsed < 0 must NOT wedge cooldown forever
        currentNow = currentNow.AddMinutes(-5);
        watcher.OnEsoClientLogTouched(null, new FileSystemEventArgs(WatcherChangeTypes.Changed, tempDir.Path, "client.log"));
        deadline = DateTime.UtcNow.AddSeconds(3);
        while (Volatile.Read(ref raffleHits) < 2 && DateTime.UtcNow < deadline) await Task.Delay(25, TestContext.Current.CancellationToken);
        Assert.Equal(2, Volatile.Read(ref raffleHits));
    }

    private static async Task WaitForJobsAsync(FileWatcherService watcher, Func<IReadOnlyList<UploadJob>, bool> predicate)
    {
        if (predicate(watcher.GetJobsSnapshot())) return;
        var completion = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        void OnChanged()
        {
            if (!predicate(watcher.GetJobsSnapshot())) return;
            completion.TrySetResult();
        }
        watcher.JobsChanged += OnChanged;
        try
        {
            OnChanged();
            await completion.Task.WaitAsync(TimeSpan.FromSeconds(10));
        }
        finally
        {
            watcher.JobsChanged -= OnChanged;
        }
    }

    private sealed class SequencedHttpHandler : HttpMessageHandler
    {
        private readonly Channel<SequencedRequest> _requests = Channel.CreateUnbounded<SequencedRequest>();
        private int _count;

        public int Count => Volatile.Read(ref _count);

        public ValueTask<SequencedRequest> NextAsync() => _requests.Reader.ReadAsync();

        protected override async Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request,
            CancellationToken cancellationToken)
        {
            if (request.RequestUri?.AbsolutePath.EndsWith("/events", StringComparison.OrdinalIgnoreCase) == true)
                return new HttpResponseMessage(HttpStatusCode.Created);

            var pending = new SequencedRequest(
                System.Text.Encoding.UTF8.GetString(await request.Content!.ReadAsByteArrayAsync(cancellationToken)));
            Interlocked.Increment(ref _count);
            await _requests.Writer.WriteAsync(pending, cancellationToken);
            return await pending.Response.WaitAsync(cancellationToken);
        }
    }

    private sealed class SequencedRequest(string bodyText)
    {
        private readonly TaskCompletionSource<HttpResponseMessage> _response =
            new(TaskCreationOptions.RunContinuationsAsynchronously);

        public string BodyText { get; } = bodyText;
        public Task<HttpResponseMessage> Response => _response.Task;
        public void Complete(HttpResponseMessage response) => _response.TrySetResult(response);
    }
}