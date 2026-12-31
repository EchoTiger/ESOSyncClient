using System.IO;
using System.Threading.Tasks;
using RedfurSync;
using Xunit;

namespace RedfurSync.Tests;

[Collection("Serial")]
public sealed class AddonInstallerServiceTests
{
    [Fact]
    public void GetTargetExePath_BuildsLocalAppDataProgramsPath()
    {
        var fakeLocalAppData = Path.Combine(Path.GetTempPath(), "FakeLocalAppData");
        var target = AddonInstallerService.GetTargetExePath(@"C:\Games\Elder Scrolls Online\live", fakeLocalAppData);

        Assert.Equal(Path.Combine(fakeLocalAppData, "Programs", "FissalRelay", "RedfurSync.exe"), target);
    }

    [Fact]
    public void InstallAddonFiles_CreatesTemplatesIfMissing()
    {
        using var tempDir = new TemporaryDirectory();
        AddonInstallerService.InstallAddonFiles(tempDir.Path);

        var addonDir = Path.Combine(tempDir.Path, "AddOns", "FissalRelay");
        Assert.True(File.Exists(Path.Combine(addonDir, "FissalRelay.txt")));
        Assert.True(File.Exists(Path.Combine(addonDir, "FissalRelay.lua")));
        Assert.True(File.Exists(Path.Combine(addonDir, "FissalRelay_Util.lua")));
        Assert.True(File.Exists(Path.Combine(addonDir, "FissalRelay_UI.lua")));
        Assert.True(File.Exists(Path.Combine(addonDir, "FissalRelay_AutoWelcome.lua")));
        var coordsPath = Path.Combine(addonDir, "FissalRelay_KioskCoords3D.lua");
        Assert.True(File.Exists(coordsPath));
        Assert.Contains("FR.STATIC_KIOSK_WORLD_COORDS", File.ReadAllText(coordsPath));
        var corridorsPath = Path.Combine(addonDir, "FissalRelay_NavCorridors.lua");
        Assert.True(File.Exists(corridorsPath));
        Assert.Contains("FR.STATIC_NAV_CORRIDORS", File.ReadAllText(corridorsPath));
    }

    [Fact]
    public void ShouldRelocate_ReturnsTrueWhenOutsideTargetDir_EvenWithoutEsoInstalled()
    {
        using var tempDir = new TemporaryDirectory();
        var fakeLocalAppData = Path.Combine(tempDir.Path, "LocalAppData");

        var shouldRelocate = AddonInstallerService.ShouldRelocate(
            out var targetPath,
            out var foundLive,
            () => Path.Combine(tempDir.Path, "missing_live"),
            fakeLocalAppData);

        Assert.True(shouldRelocate);
        Assert.Equal(Path.Combine(fakeLocalAppData, "Programs", "FissalRelay", "RedfurSync.exe"), targetPath);
    }

    [Fact]
    public void ParseManifestVersion_ExtractsVersionAndCode()
    {
        var manifest = @"## Title: Fissal's Relay
## Version: 1.2.6
## AddOnVersion: 10206
## Author: Echo";

        var (version, versionCode) = AddonInstallerService.ParseManifestVersion(manifest);

        Assert.Equal("1.2.6", version);
        Assert.Equal(10206, versionCode);
    }

    [Fact]
    public void CheckAddonInstallStatus_DetectsNotFound_WhenNoLiveDir()
    {
        var status = AddonInstallerService.CheckAddonInstallStatus("/nonexistent/eso/path");

        Assert.Equal(AddonInstallState.EsoNotFound, status.State);
        Assert.False(status.EsoLiveFound);
        Assert.False(status.AddonInstalled);
    }

    [Fact]
    public void CheckAddonInstallStatus_DetectsNotInstalled_WhenAddonMissing()
    {
        using var temp = new TemporaryDirectory();
        var liveDir = Path.Combine(temp.Path, "live");
        Directory.CreateDirectory(Path.Combine(liveDir, "AddOns"));

        var status = AddonInstallerService.CheckAddonInstallStatus(liveDir);

        Assert.Equal(AddonInstallState.NotInstalled, status.State);
        Assert.True(status.EsoLiveFound);
        Assert.False(status.AddonInstalled);
        Assert.True(status.NeedsUpdate);
    }

    [Fact]
    public void CheckAddonInstallStatus_DetectsUpdateAvailable_WhenOlderVersion()
    {
        using var temp = new TemporaryDirectory();
        var liveDir = Path.Combine(temp.Path, "live");
        var addonDir = Path.Combine(liveDir, "AddOns", "FissalRelay");
        Directory.CreateDirectory(addonDir);

        File.WriteAllText(Path.Combine(addonDir, "FissalRelay.txt"), "## Title: Fissal\n## Version: 1.2.5\n## AddOnVersion: 10205\n");

        var status = AddonInstallerService.CheckAddonInstallStatus(liveDir);

        Assert.Equal(AddonInstallState.UpdateAvailable, status.State);
        Assert.True(status.AddonInstalled);
        Assert.True(status.NeedsUpdate);
        Assert.Equal("1.2.5", status.InstalledVersion);
        Assert.Equal(AddonInstallerService.LatestAddonVersion, status.LatestVersion);
    }

    [Fact]
    public void CheckAddonInstallStatus_DetectsUpToDate_WhenLatestVersion()
    {
        using var temp = new TemporaryDirectory();
        var liveDir = Path.Combine(temp.Path, "live");
        var addonDir = Path.Combine(liveDir, "AddOns", "FissalRelay");
        Directory.CreateDirectory(addonDir);

        foreach (var file in AddonInstallerService.AddonFiles)
        {
            if (file == "FissalRelay.txt") continue;
            File.WriteAllText(Path.Combine(addonDir, file), "-- non-empty module\n");
        }
        File.WriteAllText(Path.Combine(addonDir, "FissalRelay.txt"),
            $"## Title: Fissal\n## Version: {AddonInstallerService.LatestAddonVersion}\n## AddOnVersion: {AddonInstallerService.LatestAddonVersionCode}\n");

        var status = AddonInstallerService.CheckAddonInstallStatus(liveDir);

        Assert.Equal(AddonInstallState.UpToDate, status.State);
        Assert.True(status.AddonInstalled);
        Assert.False(status.NeedsUpdate);
        Assert.Equal(AddonInstallerService.LatestAddonVersion, status.InstalledVersion);
    }

    [Fact]
    public void CheckAddonInstallStatus_DetectsUpdateAvailable_WhenRequiredFileMissing()
    {
        using var temp = new TemporaryDirectory();
        var liveDir = Path.Combine(temp.Path, "live");
        var addonDir = Path.Combine(liveDir, "AddOns", "FissalRelay");
        Directory.CreateDirectory(addonDir);

        File.WriteAllText(Path.Combine(addonDir, "FissalRelay.txt"),
            $"## Title: Fissal\n## Version: {AddonInstallerService.LatestAddonVersion}\n## AddOnVersion: {AddonInstallerService.LatestAddonVersionCode}\n");

        var status = AddonInstallerService.CheckAddonInstallStatus(liveDir);

        Assert.Equal(AddonInstallState.UpdateAvailable, status.State);
        Assert.True(status.NeedsUpdate);
        Assert.Contains("missing or empty", status.StatusMessage);
    }

    [Fact]
    public void CheckAddonInstallStatus_DetectsDependencies_OnlyWithCompiledManifests()
    {
        using var temp = new TemporaryDirectory();
        var liveDir = Path.Combine(temp.Path, "live");
        var addonsRoot = Path.Combine(liveDir, "AddOns");

        foreach (var dep in new[] { "LibHistoire", "LibAsync", "LibDebugLogger", "LibCustomMenu", "LibAddonMenu-2.0" })
        {
            var dir = Path.Combine(addonsRoot, dep);
            Directory.CreateDirectory(dir);
            File.WriteAllText(Path.Combine(dir, dep + ".addon"), $"## Title: {dep}\n## APIVersion: 101051\n");
        }

        var status = AddonInstallerService.CheckAddonInstallStatus(liveDir);

        Assert.True(status.LibHistoireInstalled);
        Assert.True(status.LibAddonMenuInstalled);
    }

    [Fact]
    public void CheckAddonInstallStatus_RejectsUnbuiltDependencyWithPlaceholders()
    {
        using var temp = new TemporaryDirectory();
        var liveDir = Path.Combine(temp.Path, "live");
        var addonsRoot = Path.Combine(liveDir, "AddOns");

        var lamDir = Path.Combine(addonsRoot, "LibAddonMenu-2.0");
        Directory.CreateDirectory(lamDir);
        File.WriteAllText(Path.Combine(lamDir, "LibAddonMenu-2.0.txt"), "## Title: LibAddonMenu-2.0\n## APIVersion: @API_VERSION@\n## AddOnVersion: @BUILD_NUMBER@\n");

        var lhDir = Path.Combine(addonsRoot, "LibHistoire");
        Directory.CreateDirectory(lhDir); // empty folder without manifest

        var status = AddonInstallerService.CheckAddonInstallStatus(liveDir);

        Assert.False(status.LibAddonMenuInstalled);
        Assert.False(status.LibHistoireInstalled);
    }

    [Fact]
    public async Task DownloadAndInstallDependencyAsync_ExtractsMultiFolderBundleAndStripsBinaries()
    {
        using var temp = new TemporaryDirectory();
        var liveDir = Path.Combine(temp.Path, "live");
        Directory.CreateDirectory(liveDir);

        byte[] zipBytes;
        using (var ms = new MemoryStream())
        {
            using (var zip = new System.IO.Compression.ZipArchive(ms, System.IO.Compression.ZipArchiveMode.Create, leaveOpen: true))
            {
                foreach (var dep in new[] { "LibHistoire", "LibAsync", "LibDebugLogger", "LibCustomMenu", "LibAddonMenu-2.0" })
                {
                    var entry = zip.CreateEntry($"{dep}/{dep}.addon");
                    await using var writer = new StreamWriter(entry.Open());
                    await writer.WriteAsync($"## Title: {dep}\n## APIVersion: 101051\n");
                }
                var blockedExe = zip.CreateEntry("LibHistoire/bad.exe");
                using (var s = blockedExe.Open()) { s.Write(new byte[] { 1, 2, 3 }); }
            }
            zipBytes = ms.ToArray();
        }

        using var depKey = NSec.Cryptography.Key.Create(NSec.Cryptography.SignatureAlgorithm.Ed25519);
        var depPubKey = depKey.PublicKey.Export(NSec.Cryptography.KeyBlobFormat.RawPublicKey);
        var depSigB64 = Convert.ToBase64String(NSec.Cryptography.SignatureAlgorithm.Ed25519.Sign(depKey, zipBytes));
        var depSha = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(zipBytes)).ToLowerInvariant();

        var handler = new FakeHttpMessageHandler((_, _) =>
        {
            var resp = new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.OK)
            {
                Content = new System.Net.Http.ByteArrayContent(zipBytes)
            };
            resp.Headers.Add("X-Relay-Signature", depSigB64);
            resp.Headers.Add("X-Relay-Sha256", depSha);
            return Task.FromResult(resp);
        });
        using var http = new System.Net.Http.HttpClient(handler);

        bool ok = await AddonInstallerService.DownloadAndInstallDependencyAsync(
            liveDir,
            "LibHistoire",
            AddonInstallerService.LibHistoireDownloadUrl,
            http,
            expectedSha256: depSha,
            expectedSignature: depSigB64,
            extraTrustedKeys: new[] { depPubKey },
            revokedKeyIds: null,
            trustedOriginOverride: "https://redfur.ech-o.net/api/relay/v1/update-manifest",
            cancellationToken: TestContext.Current.CancellationToken);

        Assert.True(ok);
        Assert.False(File.Exists(Path.Combine(liveDir, "AddOns", "LibHistoire", "bad.exe")));
        var status = AddonInstallerService.CheckAddonInstallStatus(liveDir);
        Assert.True(status.LibHistoireInstalled);
        Assert.True(status.LibAddonMenuInstalled);
    }

    [Fact]
    public void InstallOrUpdateAddon_WritesLatestVersionFiles()
    {
        using var temp = new TemporaryDirectory();
        var liveDir = Path.Combine(temp.Path, "live");
        Directory.CreateDirectory(liveDir);

        var success = AddonInstallerService.InstallOrUpdateAddon(liveDir, out var msg);

        Assert.True(success);
        Assert.Contains("installed successfully", msg);

        var addonDir = Path.Combine(liveDir, "AddOns", "FissalRelay");
        var manifestPath = Path.Combine(addonDir, "FissalRelay.txt");
        var modernManifestPath = Path.Combine(addonDir, "FissalRelay.addon");
        var templatesXmlPath = Path.Combine(addonDir, "FissalRelay_Templates.xml");
        var bindingsXmlPath = Path.Combine(addonDir, "Bindings.xml");

        Assert.True(File.Exists(manifestPath));
        Assert.True(File.Exists(modernManifestPath));
        Assert.True(File.Exists(templatesXmlPath));
        Assert.True(File.Exists(bindingsXmlPath));
        Assert.Contains("FissalRelay_ScrollRowTemplate", File.ReadAllText(templatesXmlPath));
        Assert.Contains("FISSAL_TOGGLE_CONSOLE", File.ReadAllText(bindingsXmlPath));

        var (ver, code) = AddonInstallerService.ParseManifestVersion(File.ReadAllText(manifestPath));
        Assert.Equal(AddonInstallerService.LatestAddonVersion, ver);
        Assert.Equal(AddonInstallerService.LatestAddonVersionCode, code);

        var status = AddonInstallerService.CheckAddonInstallStatus(liveDir);
        Assert.Equal(AddonInstallState.UpToDate, status.State);
    }

    [Fact]
    public void GetAddonFileContent_ReturnsContentForAddonFiles()
    {
        var txt = AddonInstallerService.GetAddonFileContent("FissalRelay.txt");
        var lua = AddonInstallerService.GetAddonFileContent("FissalRelay.lua");
        var ui = AddonInstallerService.GetAddonFileContent("FissalRelay_UI.lua");

        Assert.NotNull(txt);
        Assert.NotNull(lua);
        Assert.NotNull(ui);
        Assert.Contains("FissalRelay", txt);
        Assert.Contains("FissalRelay", lua);
    }

    [Fact]
    public async Task CheckRemoteAddonVersionAsync_ExtractsAuthorityAndParsesVersion()
    {
        try
        {
            var jsonResponse = "{\"addonVersion\":\"9.9.9\",\"addonUrl\":\"https://redfur.ech-o.net/api/relay/v1/download-addon\"}";
            var handler = new FakeHttpMessageHandler((req, _) =>
            {
                Assert.Equal("https://redfur.ech-o.net/api/relay/v1/download", req.RequestUri?.ToString());
                return Task.FromResult(new HttpResponseMessage(System.Net.HttpStatusCode.OK)
                {
                    Content = new StringContent(jsonResponse, System.Text.Encoding.UTF8, "application/json")
                });
            });

            using var client = new HttpClient(handler);
            var ok = await AddonInstallerService.CheckRemoteAddonVersionAsync("https://redfur.ech-o.net/upload", client, TestContext.Current.CancellationToken);

            Assert.True(ok);
            Assert.Equal("9.9.9", AddonInstallerService.ActiveLatestAddonVersion);
            Assert.Equal("https://redfur.ech-o.net/api/relay/v1/download-addon", AddonInstallerService.RemoteAddonDownloadUrl);
        }
        finally
        {
            AddonInstallerService.ResetRemoteReleaseForTesting();
        }
    }

    [Fact]
    public async Task CheckRemoteAddonVersionAsync_DoesNotDowngradeBelowBuiltInVersion()
    {
        try
        {
            var jsonResponse = "{\"addonVersion\":\"1.7.0\",\"addonUrl\":\"https://redfur.ech-o.net/api/relay/v1/download-addon\"}";
            var handler = new FakeHttpMessageHandler((req, _) =>
            {
                return Task.FromResult(new HttpResponseMessage(System.Net.HttpStatusCode.OK)
                {
                    Content = new StringContent(jsonResponse, System.Text.Encoding.UTF8, "application/json")
                });
            });

            using var client = new HttpClient(handler);
            var ok = await AddonInstallerService.CheckRemoteAddonVersionAsync("https://redfur.ech-o.net/upload", client, TestContext.Current.CancellationToken);

            Assert.True(ok);
            Assert.Equal(AddonInstallerService.LatestAddonVersion, AddonInstallerService.ActiveLatestAddonVersion);
        }
        finally
        {
            AddonInstallerService.ResetRemoteReleaseForTesting();
        }
    }

    [Fact]
    public void ParseLuaVersion_ExtractsVersionString()
    {
        var lua = "local FR = FissalRelay\nFR.name = \"FissalRelay\"\nFR.version = \"1.6.1\"\nFR.author = \"Echo\"";
        var ver = AddonInstallerService.ParseLuaVersion(lua);
        Assert.Equal("1.6.1", ver);
    }

    [Fact]
    public void CheckAddonInstallStatus_DetectsUpdateAvailable_WhenLuaScriptVersionIsOlderThanManifest()
    {
        using var temp = new TemporaryDirectory();
        var liveDir = Path.Combine(temp.Path, "live");
        var addonDir = Path.Combine(liveDir, "AddOns", "FissalRelay");
        Directory.CreateDirectory(addonDir);

        File.WriteAllText(Path.Combine(addonDir, "FissalRelay.txt"),
            $"## Title: Fissal\n## Version: {AddonInstallerService.LatestAddonVersion}\n## AddOnVersion: {AddonInstallerService.LatestAddonVersionCode}\n");

        File.WriteAllText(Path.Combine(addonDir, "FissalRelay.lua"),
            "local FR = FissalRelay\nFR.version = \"1.6.0\"\n");

        var status = AddonInstallerService.CheckAddonInstallStatus(liveDir);

        Assert.Equal(AddonInstallState.UpdateAvailable, status.State);
        Assert.True(status.NeedsUpdate);
        Assert.Equal("1.6.0", status.InstalledVersion);
        Assert.Contains("Update required", status.StatusMessage);
    }

    [Fact]
    public void FindEsoLiveDirectory_RespectsAppConfigCustomEsoLiveDirectory()
    {
        using var temp = new TemporaryDirectory();
        var liveDir = Path.Combine(temp.Path, "custom_live");
        Directory.CreateDirectory(liveDir);

        var prev = AppConfig.Instance.CustomEsoLiveDirectory;
        try
        {
            AppConfig.Instance.CustomEsoLiveDirectory = liveDir;
            var found = AddonInstallerService.FindEsoLiveDirectory();
            Assert.Equal(liveDir, found);
        }
        finally
        {
            AppConfig.Instance.CustomEsoLiveDirectory = prev;
        }
    }

    [Fact]
    public async Task SyncRaffleManifestAsync_WritesRaffleDataLuaWhenReturnedByServer()
    {
        using var tempDir = new TemporaryDirectory();
        var liveDir = Path.Combine(tempDir.Path, "live");
        var addonDir = Path.Combine(liveDir, "AddOns", "FissalRelay");
        Directory.CreateDirectory(addonDir);

        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "Fixture"
        };
        const string dataJson = "{\"officialRaffleLedger\":{\"sealed\":true,\"weekStart\":1790550000,\"weekLabel\":\"Sep 27 - Oct 4\",\"sealedAt\":1790636400}}";
        var expectedDataHash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(dataJson))).ToLowerInvariant();
        var manifestJson = $"{{\"ok\":true,\"weekStart\":1790550000,\"weekLabel\":\"Sep 27 - Oct 4\",\"dataHash\":\"{expectedDataHash}\",\"data\":{dataJson}}}";
        var syncHandler = new FakeHttpMessageHandler((_, _) =>
            Task.FromResult(new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.OK)
            {
                Content = new System.Net.Http.StringContent(manifestJson, System.Text.Encoding.UTF8, "application/json")
            }));
        using var uploader = new UploadService(config, syncHandler, FakeHttpMessageHandler.Returning(System.Net.HttpStatusCode.OK));

        var success = await AddonInstallerService.SyncRaffleManifestAsync(uploader, liveDir, cancellationToken: TestContext.Current.CancellationToken);

        Assert.True(success);
        var targetFile = Path.Combine(addonDir, "FissalRelay_RaffleData.lua");
        Assert.True(File.Exists(targetFile));
        var written = File.ReadAllText(targetFile);
        Assert.Contains("FR.OfficialRaffleLedger = {", written, StringComparison.Ordinal);
        Assert.Contains("sealed = true,", written, StringComparison.Ordinal);
        Assert.Contains("weekStart = 1790550000,", written, StringComparison.Ordinal);
    }

    [Fact]
    public void InstallOrUpdateAddon_PreservesExistingNonEmptyBidPlanAndRaffleData()
    {
        using var tempDir = new TemporaryDirectory();
        var liveDir = Path.Combine(tempDir.Path, "live");
        var addonDir = Path.Combine(liveDir, "AddOns", "FissalRelay");
        Directory.CreateDirectory(addonDir);

        const string bidPlanSentinel = "-- ECHO LIVE BID PLAN SENTINEL\nFR.ActiveBidPlan = { preserved = true }\n";
        const string raffleSentinel = "-- ECHO LIVE RAFFLE SENTINEL\nFR.OfficialRaffleLedger = { preserved = true }\n";
        var bidPlanPath = Path.Combine(addonDir, "FissalRelay_BidPlan.lua");
        var rafflePath = Path.Combine(addonDir, "FissalRelay_RaffleData.lua");
        File.WriteAllText(bidPlanPath, bidPlanSentinel);
        File.WriteAllText(rafflePath, raffleSentinel);

        var ok = AddonInstallerService.InstallOrUpdateAddon(liveDir, out _);

        Assert.True(ok);
        Assert.Equal(bidPlanSentinel, File.ReadAllText(bidPlanPath));
        Assert.Equal(raffleSentinel, File.ReadAllText(rafflePath));
    }

    [Fact]
    public async Task SyncRaffleManifestWithResultAsync_ReportsChangedAndPromptsReloadWhenEsoRunning()
    {
        using var tempDir = new TemporaryDirectory();
        var liveDir = Path.Combine(tempDir.Path, "live");
        Directory.CreateDirectory(Path.Combine(liveDir, "AddOns", "FissalRelay"));

        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "Fixture"
        };
        const string dataJson = "{\"officialRaffleLedger\":{\"sealed\":true,\"weekStart\":1797206400,\"weekLabel\":\"Dec 13 - Dec 20\",\"sealedAt\":1797292800}}";
        var expectedDataHash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(dataJson))).ToLowerInvariant();
        var manifestJson = $"{{\"ok\":true,\"weekStart\":1797206400,\"weekLabel\":\"Dec 13 - Dec 20\",\"dataHash\":\"{expectedDataHash}\",\"data\":{dataJson}}}";
        var syncHandler = new FakeHttpMessageHandler((_, _) =>
            Task.FromResult(new System.Net.Http.HttpResponseMessage(System.Net.HttpStatusCode.OK)
            {
                Content = new System.Net.Http.StringContent(manifestJson, System.Text.Encoding.UTF8, "application/json")
            }));
        using var uploader = new UploadService(config, syncHandler, FakeHttpMessageHandler.Returning(System.Net.HttpStatusCode.OK));

        var logs = new List<string>();
        var first = await AddonInstallerService.SyncRaffleManifestWithResultAsync(
            uploader, liveDir, msg => logs.Add(msg), () => true, TestContext.Current.CancellationToken);
        Assert.True(first.ok);
        Assert.True(first.changed);
        Assert.Contains(logs, m => m.Contains("/reloadui", StringComparison.OrdinalIgnoreCase));

        logs.Clear();
        var second = await AddonInstallerService.SyncRaffleManifestWithResultAsync(
            uploader, liveDir, msg => logs.Add(msg), () => true, TestContext.Current.CancellationToken);
        Assert.True(second.ok);
        Assert.False(second.changed);
        Assert.DoesNotContain(logs, m => m.Contains("/reloadui", StringComparison.OrdinalIgnoreCase));
    }

    [Fact]
    public void IsProtectedDevOrSystemPath_ProtectsTargetBuildAndGitDirs_AllowsUserDropZones()
    {
        using var tempDir = new TemporaryDirectory();
        var targetExe = Path.Combine(tempDir.CreateDirectory("Programs", "FissalRelay"), "RedfurSync.exe");
        var devBin = Path.Combine(tempDir.CreateDirectory("repo", "bin", "Release"), "RedfurSync.exe");
        var gitDir = tempDir.CreateDirectory("gitrepo");
        Directory.CreateDirectory(Path.Combine(gitDir, ".git"));
        var gitExe = Path.Combine(gitDir, "RedfurSync.exe");
        var downloadsExe = Path.Combine(tempDir.CreateDirectory("Downloads"), "RedfurSync.exe");
        var legacyClientExe = Path.Combine(tempDir.CreateDirectory("ESO", "live", "AddOns", "FissalRelay", "Client"), "RedfurSync.exe");

        Assert.True(AddonInstallerService.IsProtectedDevOrSystemPath(targetExe, targetExe));
        Assert.True(AddonInstallerService.IsProtectedDevOrSystemPath(devBin, targetExe));
        Assert.True(AddonInstallerService.IsProtectedDevOrSystemPath(gitExe, targetExe));
        Assert.True(AddonInstallerService.IsProtectedDevOrSystemPath(@"\\fileserver\share\RedfurSync.exe", targetExe));
        Assert.False(AddonInstallerService.IsProtectedDevOrSystemPath(downloadsExe, targetExe));
        Assert.False(AddonInstallerService.IsProtectedDevOrSystemPath(legacyClientExe, targetExe));
    }

    [Fact]
    public void CopyExeAtomically_ReplacesTargetAndLeavesNoNewFile()
    {
        using var tempDir = new TemporaryDirectory();
        var src = tempDir.WriteFile("src/RedfurSync.exe", "NEW-BYTES-1234");
        var dst = tempDir.WriteFile("Programs/FissalRelay/RedfurSync.exe", "OLD");
        // A stale .new from an interrupted earlier attempt must be overwritten, not trusted.
        File.WriteAllText(dst + ".new", "STALE");

        AddonInstallerService.CopyExeAtomically(src, dst);

        Assert.Equal("NEW-BYTES-1234", File.ReadAllText(dst));
        Assert.False(File.Exists(dst + ".new"));
    }

    [Fact]
    public void CopyExeAtomically_WhenCopyFails_LeavesExistingTargetBytesUntouched()
    {
        using var tempDir = new TemporaryDirectory();
        var dst = tempDir.WriteFile("Programs/FissalRelay/RedfurSync.exe", "INSTALLED-GOOD-BYTES");
        var missingSrc = Path.Combine(tempDir.Path, "src", "RedfurSync.exe");
        Directory.CreateDirectory(Path.GetDirectoryName(missingSrc)!);

        Assert.ThrowsAny<IOException>(() => AddonInstallerService.CopyExeAtomically(missingSrc, dst));
        Assert.Equal("INSTALLED-GOOD-BYTES", File.ReadAllText(dst));
        Assert.False(File.Exists(dst + ".new"));

        // Destination staging path blocked by a directory: the copy throws, the installed exe is still intact.
        var src = tempDir.WriteFile("src2/RedfurSync.exe", "NEW");
        Directory.CreateDirectory(dst + ".new");
        Assert.ThrowsAny<Exception>(() => AddonInstallerService.CopyExeAtomically(src, dst));
        Assert.Equal("INSTALLED-GOOD-BYTES", File.ReadAllText(dst));
    }

    [Fact]
    public void VersionComparisons_NormalizeThreePartAndFourPartVersionsEqually()
    {
        Assert.False(RelayVersion.IsServerNewer("2.4.1.0", "2.4.1"));
        Assert.False(RelayVersion.IsServerNewer("2.4.1", "2.4.1.0"));
        Assert.True(RelayVersion.IsServerNewer("2.4.2", "2.4.1.0"));
        Assert.False(AddonInstallerService.IsStrictlyOlderVersion("2.4.1", "2.4.1.0"));
        Assert.False(AddonInstallerService.IsStrictlyOlderVersion("2.4.1.0", "2.4.1"));
        Assert.True(AddonInstallerService.IsStrictlyOlderVersion("1.9.10.0", "2.4.1"));
        Assert.True(AddonInstallerService.ShouldOverwriteInstalledExe("2.4.1", "2.4.1.0"));
        Assert.True(AddonInstallerService.ShouldOverwriteInstalledExe("2.4.1.0", "2.4.1"));
    }

    [Fact]
    public void CleanupRelocatedOriginAndLeaveShortcut_DeletesOriginAndDropsShortcutOutsideEsoAddOns()
    {
        using var tempDir = new TemporaryDirectory();
        var targetExe = Path.Combine(tempDir.CreateDirectory("Programs", "FissalRelay"), "RedfurSync.exe");
        File.WriteAllText(targetExe, "target");

        var dlDir = tempDir.CreateDirectory("Downloads");
        var originExe = Path.Combine(dlDir, "RedfurSync.exe");
        File.WriteAllText(originExe, "old-origin");

        var esoLive = tempDir.CreateDirectory("ESO", "live");
        var legacyClientDir = tempDir.CreateDirectory("ESO", "live", "AddOns", "FissalRelay", "Client");
        var legacyClientExe = Path.Combine(legacyClientDir, "RedfurSync.exe");
        File.WriteAllText(legacyClientExe, "legacy-client");

        var shortcuts = new List<(string link, string target)>();

        bool cleanedDl = AddonInstallerService.CleanupRelocatedOriginAndLeaveShortcut(
            originExe,
            targetExe,
            esoLive,
            maxRetries: 2,
            retryDelayMs: 0,
            inspectorOverride: _ => (true, "2.4.1"),
            shortcutCreatorOverride: (lnk, tgt) => shortcuts.Add((lnk, tgt)));

        Assert.True(cleanedDl);
        Assert.False(File.Exists(originExe));
        Assert.Single(shortcuts);
        Assert.Equal(Path.Combine(dlDir, "Fissal Relay.lnk"), shortcuts[0].link);
        Assert.Equal(targetExe, shortcuts[0].target);

        shortcuts.Clear();
        bool cleanedEso = AddonInstallerService.CleanupRelocatedOriginAndLeaveShortcut(
            legacyClientExe,
            targetExe,
            esoLive,
            maxRetries: 2,
            retryDelayMs: 0,
            inspectorOverride: _ => (true, "1.9.10"),
            shortcutCreatorOverride: (lnk, tgt) => shortcuts.Add((lnk, tgt)));

        Assert.True(cleanedEso);
        Assert.False(File.Exists(legacyClientExe));
        Assert.False(Directory.Exists(legacyClientDir));
        Assert.Empty(shortcuts);
    }

    [Fact]
    public void SweepLegacyStaleCopies_RemovesOnlyStrictlyOlderRelayExes_PreservesNewerAndUnrelatedFiles()
    {
        using var tempDir = new TemporaryDirectory();
        var targetExe = Path.Combine(tempDir.CreateDirectory("Programs", "FissalRelay"), "RedfurSync.exe");
        File.WriteAllText(targetExe, "v2.4.1");

        var dlDir = tempDir.CreateDirectory("Downloads");
        var staleExe = Path.Combine(dlDir, "RedfurSync.exe");
        var newerExe = Path.Combine(dlDir, "RedfurSync (2).exe");
        var unrelatedExe = Path.Combine(dlDir, "ChromeSetup.exe");
        File.WriteAllText(staleExe, "1.9.10");
        File.WriteAllText(newerExe, "2.5.0");
        File.WriteAllText(unrelatedExe, "chrome");

        var esoLive = tempDir.CreateDirectory("ESO", "live");
        var clientDir = tempDir.CreateDirectory("ESO", "live", "AddOns", "FissalRelay", "Client");
        var legacyEsoExe = Path.Combine(clientDir, "RedfurSync.exe");
        File.WriteAllText(legacyEsoExe, "1.9.5");

        var versions = new Dictionary<string, (bool isRelay, string? version)>(StringComparer.OrdinalIgnoreCase)
        {
            [staleExe] = (true, "1.9.10"),
            [newerExe] = (true, "2.5.0"),
            [unrelatedExe] = (false, "1.0.0"),
            [legacyEsoExe] = (true, "1.9.5"),
        };

        var shortcuts = new List<(string link, string target)>();
        int swept = AddonInstallerService.SweepLegacyStaleCopies(
            targetExe,
            esoLive,
            currentVersionOverride: "2.4.1",
            candidateDirsOverride: new[] { (dlDir, true), (clientDir, false) },
            inspectorOverride: p => versions.TryGetValue(p, out var v) ? v : (false, null),
            shortcutCreatorOverride: (lnk, tgt) => shortcuts.Add((lnk, tgt)));

        Assert.Equal(2, swept);
        Assert.False(File.Exists(staleExe));
        Assert.True(File.Exists(newerExe));
        Assert.True(File.Exists(unrelatedExe));
        Assert.False(File.Exists(legacyEsoExe));
        Assert.False(Directory.Exists(clientDir));
        Assert.Single(shortcuts);
        Assert.Equal(Path.Combine(dlDir, "Fissal Relay.lnk"), shortcuts[0].link);
    }
}
