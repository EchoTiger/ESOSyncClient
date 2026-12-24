using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net.Http;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace RedfurSync
{
    public enum AddonInstallState
    {
        EsoNotFound,
        NotInstalled,
        UpdateAvailable,
        UpToDate
    }

    public sealed class AddonStatusResult
    {
        public AddonInstallState State { get; init; }
        public bool EsoLiveFound => State != AddonInstallState.EsoNotFound;
        public string? EsoLiveDirectory { get; init; }
        public string? AddonDirectory { get; init; }
        public bool AddonInstalled => State == AddonInstallState.UpToDate || State == AddonInstallState.UpdateAvailable;
        public string? InstalledVersion { get; init; }
        public int? InstalledVersionCode { get; init; }
        public string LatestVersion { get; init; } = AddonInstallerService.LatestAddonVersion;
        public bool NeedsUpdate => State == AddonInstallState.UpdateAvailable || State == AddonInstallState.NotInstalled;
        public bool LibHistoireInstalled { get; init; }
        public bool LibAddonMenuInstalled { get; init; }
        public string StatusMessage { get; init; } = string.Empty;
    }

    public static class AddonInstallerService
    {
        public const string AddonDirectoryName = "FissalRelay";
        public const string ClientDirectoryName = "Client";
        public const string InstallFolderName = "FissalRelay";
        public const string TargetExeName = "RedfurSync.exe";
        public const string LatestAddonVersion = "2.4.4";
        public const int LatestAddonVersionCode = 24400;
        public static readonly string[] AddonFiles = new[]
        {
            "FissalRelay.txt",
            "FissalRelay.addon",
            "FissalRelay_Templates.xml",
            "FissalRelay.lua",
            "FissalRelay_UI.lua",
            "FissalRelay_RaffleData.lua",
            "FissalRelay_BidPlan.lua",
            "FissalRelay_RaffleMail.lua",
            "FissalRelay_Console.lua",
            "FissalRelay_MotD.lua",
            "FissalRelay_Audit.lua",
            "FissalRelay_KioskRecon.lua",
            "FissalRelay_KioskCoords3D.lua",
            "FissalRelay_Speedrun.lua",
            "FissalRelay_NavCorridors.lua",
            "FissalRelay_Nav3D.lua",
            "FissalRelay_BidTrail.lua",
            "FissalRelay_Bids.lua",
            "FissalRelay_Ranks.lua",
            "Bindings.xml"
        };

        public const string TtcPriceTableUrl = "https://us.tamrieltradecentre.com/download/PriceTable";
        public const string LibHistoireDownloadUrl = "https://redfur.ech-o.net/api/relay/v1/download-dep/libhistoire";
        public const string LibAddonMenuDownloadUrl = "https://redfur.ech-o.net/api/relay/v1/download-dep/lam2";

        public static string ActiveLatestAddonVersion { get; set; } = LatestAddonVersion;
        public static string? RemoteAddonDownloadUrl { get; set; } = null;
        public static string? RemoteAddonSha256 { get; set; } = null;
        public static string? RemoteAddonSignature { get; set; } = null;

        private static string? TryReadJsonString(System.Text.Json.JsonElement root, params string[] names)
        {
            foreach (var name in names)
            {
                if (root.TryGetProperty(name, out var prop) && prop.ValueKind == System.Text.Json.JsonValueKind.String)
                {
                    var val = prop.GetString();
                    if (!string.IsNullOrWhiteSpace(val)) return val.Trim();
                }
            }
            return null;
        }

        public static async Task<bool> CheckRemoteAddonVersionAsync(string? serverUrl = null, HttpClient? httpClient = null)
        {
            try
            {
                using var defaultHttp = httpClient == null ? new HttpClient { Timeout = TimeSpan.FromSeconds(5) } : null;
                var http = httpClient ?? defaultHttp!;
                string baseUri = "https://redfur.ech-o.net";
                if (!string.IsNullOrWhiteSpace(serverUrl))
                {
                    if (Uri.TryCreate(serverUrl, UriKind.Absolute, out var parsedUri))
                    {
                        baseUri = parsedUri.GetLeftPart(UriPartial.Authority);
                    }
                    else
                    {
                        baseUri = serverUrl.TrimEnd('/');
                    }
                }
                string url = $"{baseUri}/api/relay/v1/download";
                var json = await http.GetStringAsync(url);
                using var doc = System.Text.Json.JsonDocument.Parse(json);
                if (doc.RootElement.TryGetProperty("addonVersion", out var verProp))
                {
                    var remoteVer = verProp.GetString();
                    if (!string.IsNullOrWhiteSpace(remoteVer))
                    {
                        ActiveLatestAddonVersion = RelayVersion.IsServerNewer(remoteVer, LatestAddonVersion)
                            ? remoteVer
                            : LatestAddonVersion;
                    }
                }
                RemoteAddonDownloadUrl = null;
                RemoteAddonSha256 = null;
                RemoteAddonSignature = null;
                if (doc.RootElement.TryGetProperty("addonUrl", out var urlProp))
                {
                    var candidateUrl = urlProp.GetString();
                    if (!string.IsNullOrWhiteSpace(candidateUrl) &&
                        UploadService.IsTrustedUpdateUri(candidateUrl, $"{baseUri}/api/relay/v1/download"))
                    {
                        RemoteAddonDownloadUrl = candidateUrl;
                        RemoteAddonSha256 = TryReadJsonString(doc.RootElement, "addonSha256", "addonHash", "sha256", "hash");
                        RemoteAddonSignature = TryReadJsonString(doc.RootElement, "addonSignature", "ed25519Signature", "signature", "sig");
                    }
                }
                return true;
            }
            catch
            {
                return false;
            }
        }

        public static string? FindEsoLiveDirectory(Func<string>? customProvider = null)
        {
            if (customProvider != null)
            {
                try
                {
                    var custom = customProvider();
                    if (!string.IsNullOrWhiteSpace(custom) && Directory.Exists(custom)) return custom;
                }
                catch { }
            }

            try
            {
                var configured = AppConfig.Instance?.CustomEsoLiveDirectory;
                if (!string.IsNullOrWhiteSpace(configured) && Directory.Exists(configured)) return configured;
            }
            catch { }

            var candidates = new List<string>();
            var myDocs = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            if (!string.IsNullOrWhiteSpace(myDocs))
                candidates.Add(Path.Combine(myDocs, "Elder Scrolls Online", "live"));

            var userProfile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (!string.IsNullOrWhiteSpace(userProfile))
            {
                candidates.Add(Path.Combine(userProfile, "Documents", "Elder Scrolls Online", "live"));
                candidates.Add(Path.Combine(userProfile, "OneDrive", "Documents", "Elder Scrolls Online", "live"));
            }

            foreach (var envVar in new[] { "OneDrive", "OneDriveConsumer" })
            {
                var oneDriveRoot = Environment.GetEnvironmentVariable(envVar);
                if (!string.IsNullOrWhiteSpace(oneDriveRoot))
                {
                    candidates.Add(Path.Combine(oneDriveRoot, "Documents", "Elder Scrolls Online", "live"));
                }
            }

            // Check fixed local drives only (skip network/removable/unmounted volumes that could block startup)
            try
            {
                foreach (var drive in DriveInfo.GetDrives())
                {
                    try
                    {
                        if (drive.DriveType != DriveType.Fixed || !drive.IsReady) continue;
                        candidates.Add(Path.Combine(drive.RootDirectory.FullName, "Files", "Documents", "Elder Scrolls Online", "live"));
                        candidates.Add(Path.Combine(drive.RootDirectory.FullName, "Documents", "Elder Scrolls Online", "live"));
                    }
                    catch { }
                }
            }
            catch { }

            foreach (var path in candidates)
            {
                if (Directory.Exists(path) && Directory.Exists(Path.Combine(path, "AddOns")))
                {
                    return path;
                }
            }

            // Secondary check if just live directory exists
            foreach (var path in candidates)
            {
                if (Directory.Exists(path)) return path;
            }

            return null;
        }

        public static string GetTargetExePath(string? esoLiveDir = null, string? localAppDataOverride = null)
        {
            var localAppData = !string.IsNullOrWhiteSpace(localAppDataOverride)
                ? localAppDataOverride
                : Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (string.IsNullOrWhiteSpace(localAppData))
                localAppData = AppConfig.ConfigDirectory;

            return Path.Combine(localAppData, "Programs", InstallFolderName, TargetExeName);
        }

        public static bool ShouldRelocate(out string targetExePath, out string esoLiveDir, Func<string>? customProvider = null, string? localAppDataOverride = null)
        {
            targetExePath = GetTargetExePath(null, localAppDataOverride);
            esoLiveDir = FindEsoLiveDirectory(customProvider) ?? string.Empty;

            var currentExe = Environment.ProcessPath ?? Process.GetCurrentProcess().MainModule?.FileName;
            if (string.IsNullOrWhiteSpace(currentExe) || !File.Exists(currentExe)) return false;

            var currentDir = Path.GetDirectoryName(currentExe);
            var targetDir = Path.GetDirectoryName(targetExePath);

            if (string.IsNullOrWhiteSpace(currentDir) || string.IsNullOrWhiteSpace(targetDir)) return false;

            if (string.Equals(Path.GetFullPath(currentDir), Path.GetFullPath(targetDir), StringComparison.OrdinalIgnoreCase))
                return false;

            return true;
        }

        public static bool IsValidEsoAddonInstalled(string addonsRoot, string folderName)
        {
            if (string.IsNullOrWhiteSpace(addonsRoot) || string.IsNullOrWhiteSpace(folderName))
                return false;

            string dir = Path.Combine(addonsRoot, folderName);
            if (!Directory.Exists(dir)) return false;

            var manifestCandidates = new List<string>
            {
                Path.Combine(dir, folderName + ".addon"),
                Path.Combine(dir, folderName + ".txt")
            };

            try
            {
                foreach (var f in Directory.EnumerateFiles(dir))
                {
                    var ext = Path.GetExtension(f);
                    if (ext.Equals(".addon", StringComparison.OrdinalIgnoreCase) || ext.Equals(".txt", StringComparison.OrdinalIgnoreCase))
                    {
                        if (!manifestCandidates.Contains(f, StringComparer.OrdinalIgnoreCase))
                            manifestCandidates.Add(f);
                    }
                }
            }
            catch { }

            foreach (var manifestPath in manifestCandidates)
            {
                try
                {
                    if (!File.Exists(manifestPath)) continue;
                    var text = File.ReadAllText(manifestPath);
                    if (string.IsNullOrWhiteSpace(text)) continue;
                    // Reject unbuilt GitHub repository checkouts containing unexpanded build tokens
                    if (text.Contains("@BUILD_NUMBER@", StringComparison.Ordinal) ||
                        text.Contains("@API_VERSION@", StringComparison.Ordinal) ||
                        text.Contains("{{", StringComparison.Ordinal))
                    {
                        return false;
                    }
                    if (text.Contains("## Title:", StringComparison.OrdinalIgnoreCase) ||
                        text.Contains("## APIVersion:", StringComparison.OrdinalIgnoreCase))
                    {
                        return true;
                    }
                }
                catch { }
            }

            return false;
        }

        public static (string? version, int? versionCode) ParseManifestVersion(string manifestContent)
        {
            if (string.IsNullOrWhiteSpace(manifestContent)) return (null, null);

            string? version = null;
            int? versionCode = null;

            using var reader = new StringReader(manifestContent);
            string? line;
            while ((line = reader.ReadLine()) != null)
            {
                var trimmed = line.Trim();
                if (trimmed.StartsWith("## Version:", StringComparison.OrdinalIgnoreCase))
                {
                    version = trimmed.Substring("## Version:".Length).Trim();
                }
                else if (trimmed.StartsWith("## AddOnVersion:", StringComparison.OrdinalIgnoreCase))
                {
                    var codeStr = trimmed.Substring("## AddOnVersion:".Length).Trim();
                    if (int.TryParse(codeStr, out var code))
                    {
                        versionCode = code;
                    }
                }
            }

            return (version, versionCode);
        }

        public static string? ParseLuaVersion(string luaContent)
        {
            if (string.IsNullOrWhiteSpace(luaContent)) return null;

            using var reader = new StringReader(luaContent);
            string? line;
            while ((line = reader.ReadLine()) != null)
            {
                var trimmed = line.Trim();
                if (trimmed.StartsWith("--")) continue;

                var match = System.Text.RegularExpressions.Regex.Match(trimmed, @"^(?:FR|FissalRelay)\.version\s*=\s*""([^""]+)""");
                if (match.Success)
                {
                    return match.Groups[1].Value.Trim();
                }
            }

            return null;
        }

        public static AddonStatusResult CheckAddonInstallStatus(string? explicitEsoLiveDir = null, Func<string>? customProvider = null)
        {
            string? liveDir = !string.IsNullOrWhiteSpace(explicitEsoLiveDir)
                ? explicitEsoLiveDir
                : FindEsoLiveDirectory(customProvider);

            if (string.IsNullOrWhiteSpace(liveDir) || !Directory.Exists(liveDir))
            {
                return new AddonStatusResult
                {
                    State = AddonInstallState.EsoNotFound,
                    StatusMessage = "Elder Scrolls Online live directory could not be located. Browse or enter your live folder path.",
                };
            }

            string addonsRoot = Path.Combine(liveDir, "AddOns");
            string addonDir = Path.Combine(addonsRoot, AddonDirectoryName);
            string txtManifestPath = Path.Combine(addonDir, "FissalRelay.txt");
            string addonManifestPath = Path.Combine(addonDir, "FissalRelay.addon");
            string manifestPath = File.Exists(txtManifestPath) ? txtManifestPath : addonManifestPath;
            string mainLuaPath = Path.Combine(addonDir, "FissalRelay.lua");

            bool libAddonMenu = IsValidEsoAddonInstalled(addonsRoot, "LibAddonMenu-2.0");
            bool libHistoire = IsValidEsoAddonInstalled(addonsRoot, "LibHistoire")
                && IsValidEsoAddonInstalled(addonsRoot, "LibAsync")
                && IsValidEsoAddonInstalled(addonsRoot, "LibDebugLogger")
                && IsValidEsoAddonInstalled(addonsRoot, "LibCustomMenu")
                && libAddonMenu;

            string effectiveLatest = RelayVersion.IsServerNewer(ActiveLatestAddonVersion, LatestAddonVersion)
                ? ActiveLatestAddonVersion
                : LatestAddonVersion;

            if (!Directory.Exists(addonDir) || !File.Exists(manifestPath))
            {
                return new AddonStatusResult
                {
                    State = AddonInstallState.NotInstalled,
                    EsoLiveDirectory = liveDir,
                    AddonDirectory = addonDir,
                    LatestVersion = effectiveLatest,
                    LibHistoireInstalled = libHistoire,
                    LibAddonMenuInstalled = libAddonMenu,
                    StatusMessage = $"Fissal Relay addon is not installed in {addonDir}.",
                };
            }

            try
            {
                string manifestText = File.ReadAllText(manifestPath);
                var (installedVer, installedCode) = ParseManifestVersion(manifestText);

                string? luaVer = null;
                if (File.Exists(mainLuaPath))
                {
                    try
                    {
                        luaVer = ParseLuaVersion(File.ReadAllText(mainLuaPath));
                    }
                    catch { }
                }

                bool updateNeeded = false;
                if (!string.IsNullOrWhiteSpace(installedVer))
                {
                    updateNeeded = RelayVersion.IsServerNewer(effectiveLatest, installedVer);
                }
                else if (installedCode.HasValue)
                {
                    updateNeeded = LatestAddonVersionCode > installedCode.Value;
                }
                else
                {
                    updateNeeded = true;
                }

                if (!string.IsNullOrWhiteSpace(luaVer))
                {
                    if (RelayVersion.IsServerNewer(effectiveLatest, luaVer))
                    {
                        updateNeeded = true;
                    }
                    if (!string.IsNullOrWhiteSpace(installedVer) && RelayVersion.IsServerNewer(installedVer, luaVer))
                    {
                        updateNeeded = true;
                    }
                }

                string displayedVer = (!string.IsNullOrWhiteSpace(luaVer) && !string.IsNullOrWhiteSpace(installedVer) && RelayVersion.IsServerNewer(installedVer, luaVer))
                    ? luaVer
                    : (installedVer ?? luaVer ?? "unknown");

                string? missingFile = null;
                foreach (var reqFile in AddonFiles)
                {
                    var reqPath = Path.Combine(addonDir, reqFile);
                    var fi = new FileInfo(reqPath);
                    if (!fi.Exists || fi.Length <= 0)
                    {
                        missingFile = reqFile;
                        updateNeeded = true;
                        break;
                    }
                }

                var state = updateNeeded ? AddonInstallState.UpdateAvailable : AddonInstallState.UpToDate;
                string msg;
                if (updateNeeded)
                {
                    if (missingFile != null && !string.IsNullOrWhiteSpace(installedVer) && !RelayVersion.IsServerNewer(effectiveLatest, installedVer))
                    {
                        msg = $"Update required: Required addon file '{missingFile}' is missing or empty. Reinstall or update to v{effectiveLatest}.";
                    }
                    else if (!string.IsNullOrWhiteSpace(luaVer) && !string.IsNullOrWhiteSpace(installedVer) && luaVer != installedVer)
                    {
                        msg = $"Update required: In-game scripts (v{luaVer}) do not match manifest (v{installedVer}). Reinstall or update to v{effectiveLatest}.";
                    }
                    else if (missingFile != null)
                    {
                        msg = $"Update available: v{displayedVer} is installed (missing '{missingFile}'), latest is v{effectiveLatest}.";
                    }
                    else
                    {
                        msg = $"Update available: v{displayedVer} is installed, latest is v{effectiveLatest}.";
                    }
                }
                else
                {
                    msg = $"Addon is up to date (v{displayedVer}).";
                }

                return new AddonStatusResult
                {
                    State = state,
                    EsoLiveDirectory = liveDir,
                    AddonDirectory = addonDir,
                    InstalledVersion = displayedVer,
                    InstalledVersionCode = installedCode,
                    LatestVersion = effectiveLatest,
                    LibHistoireInstalled = libHistoire,
                    LibAddonMenuInstalled = libAddonMenu,
                    StatusMessage = msg,
                };
            }
            catch (Exception ex)
            {
                return new AddonStatusResult
                {
                    State = AddonInstallState.UpdateAvailable,
                    EsoLiveDirectory = liveDir,
                    AddonDirectory = addonDir,
                    LatestVersion = effectiveLatest,
                    LibHistoireInstalled = libHistoire,
                    LibAddonMenuInstalled = libAddonMenu,
                    StatusMessage = $"Could not read addon manifest: {ex.Message}",
                };
            }
        }

        public static string? GetAddonFileContent(string filename)
        {
            var assembly = typeof(AddonInstallerService).Assembly;
            var resourceNames = assembly.GetManifestResourceNames();
            var match = resourceNames.FirstOrDefault(r => r.EndsWith("." + filename, StringComparison.OrdinalIgnoreCase) || r.Equals(filename, StringComparison.OrdinalIgnoreCase));
            if (match != null)
            {
                using var s = assembly.GetManifestResourceStream(match);
                if (s != null)
                {
                    using var reader = new StreamReader(s);
                    return reader.ReadToEnd();
                }
            }

            // Fallback: check relative path on disk if available
            try
            {
                var candidatePaths = new[]
                {
                    Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "AddOn", AddonDirectoryName, filename),
                    Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "..", "AddOn", AddonDirectoryName, filename),
                    Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "..", "..", "AddOn", AddonDirectoryName, filename),
                };
                foreach (var path in candidatePaths)
                {
                    if (File.Exists(path)) return File.ReadAllText(path);
                }
            }
            catch { }

            // Final fallback to static templates
            return filename.ToLowerInvariant() switch
            {
                "fissalrelay.txt" => AddonManifestTemplate,
                "fissalrelay.addon" => AddonManifestTemplate,
                "fissalrelay.lua" => AddonLuaTemplate,
                "fissalrelay_ui.lua" => AddonUiTemplate,
                _ => null,
            };
        }

        private const long MaxAddonArchiveUncompressedBytes = 25L * 1024 * 1024; // 25 MB zip-bomb ceiling

        private static bool IsAllowedTtcUri(Uri? uri)
        {
            if (uri == null || !uri.IsAbsoluteUri) return false;
            if (!uri.Scheme.Equals(Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase)) return false;
            var host = uri.Host;
            return host.Equals("tamrieltradecentre.com", StringComparison.OrdinalIgnoreCase)
                || host.EndsWith(".tamrieltradecentre.com", StringComparison.OrdinalIgnoreCase);
        }

        private static string? TryGetResponseSignatureHeader(HttpResponseMessage response)
        {
            foreach (var name in new[] { "X-Relay-Signature", "X-Ed25519-Signature", "X-Fissal-Signature" })
            {
                if (response.Headers.TryGetValues(name, out var values))
                {
                    var first = values.FirstOrDefault(v => !string.IsNullOrWhiteSpace(v));
                    if (!string.IsNullOrWhiteSpace(first)) return first.Trim();
                }
            }
            return null;
        }

        private static byte[] ReadStreamBounded(Stream source, long maxBytes)
        {
            using var ms = new MemoryStream();
            var buf = new byte[81920];
            long total = 0;
            int read;
            while ((read = source.Read(buf, 0, buf.Length)) > 0)
            {
                total += read;
                if (total > maxBytes)
                    throw new InvalidDataException($"Archive download exceeds maximum allowed size ({maxBytes} bytes).");
                ms.Write(buf, 0, read);
            }
            return ms.ToArray();
        }

        private static async Task<byte[]> ReadStreamBoundedAsync(Stream source, long maxBytes, CancellationToken ct)
        {
            using var ms = new MemoryStream();
            var buf = new byte[81920];
            long total = 0;
            int read;
            while ((read = await source.ReadAsync(buf.AsMemory(0, buf.Length), ct).ConfigureAwait(false)) > 0)
            {
                total += read;
                if (total > maxBytes)
                    throw new InvalidDataException($"Archive download exceeds maximum allowed size ({maxBytes} bytes).");
                ms.Write(buf, 0, read);
            }
            return ms.ToArray();
        }

        private static void ExtractEntryBounded(ZipArchiveEntry entry, string destPath, ref long totalUncompressed, long maxTotalBytes)
        {
            if (entry.Length < 0 || totalUncompressed + entry.Length > maxTotalBytes)
                throw new InvalidDataException("Archive exceeds maximum allowed uncompressed size.");

            using var entryStream = entry.Open();
            using var outStream = new FileStream(destPath, FileMode.Create, FileAccess.Write, FileShare.None);
            var buf = new byte[81920];
            int read;
            while ((read = entryStream.Read(buf, 0, buf.Length)) > 0)
            {
                totalUncompressed += read;
                if (totalUncompressed > maxTotalBytes)
                    throw new InvalidDataException("Archive exceeds maximum allowed uncompressed size.");
                outStream.Write(buf, 0, read);
            }
        }

        public static Task<(bool ok, string message)> InstallOrUpdateAddonAsync(string esoLiveDir, CancellationToken cancellationToken = default)
        {
            return Task.Run(() =>
            {
                bool ok = InstallOrUpdateAddon(esoLiveDir, out string msg);
                return (ok, msg);
            }, cancellationToken);
        }

        public static bool InstallOrUpdateAddon(string esoLiveDir, out string message)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(esoLiveDir) || !Directory.Exists(esoLiveDir))
                {
                    message = "Invalid Elder Scrolls Online live directory path.";
                    return false;
                }

                var addonDir = Path.Combine(esoLiveDir, "AddOns", AddonDirectoryName);
                Directory.CreateDirectory(addonDir);

                // Clean up legacy empty Client subdirectory if left over from older versions
                var legacyClientDir = Path.Combine(addonDir, ClientDirectoryName);
                try
                {
                    if (Directory.Exists(legacyClientDir) && !Directory.EnumerateFileSystemEntries(legacyClientDir).Any())
                        Directory.Delete(legacyClientDir, false);
                }
                catch { }

                // Priority 1: Download latest verified archive ONLY if remote URL is a trusted HTTPS endpoint,
                // server is strictly newer than embedded version, AND a required SHA-256 digest is present (fail-closed).
                var trustedOrigin = AppConfig.Instance?.UpdateUrl ?? "https://redfur.ech-o.net/api/relay/v1/update-manifest";
                if (!string.IsNullOrWhiteSpace(RemoteAddonDownloadUrl)
                    && UploadService.IsTrustedUpdateUri(RemoteAddonDownloadUrl, trustedOrigin)
                    && RelayVersion.IsServerNewer(ActiveLatestAddonVersion, LatestAddonVersion))
                {
                    if (string.IsNullOrWhiteSpace(RemoteAddonSha256))
                    {
                        Debug.WriteLine("[AddonInstaller] Refusing remote addon archive: missing required SHA-256 hash; falling back to embedded addon.");
                    }
                    else
                    {
                        string stagingDir = Path.Combine(Path.GetTempPath(), $"fissal_addon_stage_{Guid.NewGuid():N}");
                        try
                        {
                            using var handler = new HttpClientHandler { AllowAutoRedirect = false };
                            using var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(15) };
                            using var response = client.GetAsync(RemoteAddonDownloadUrl, HttpCompletionOption.ResponseHeadersRead).GetAwaiter().GetResult();
                            if (response.IsSuccessStatusCode)
                            {
                                using var netStream = response.Content.ReadAsStream();
                                var zipBytes = ReadStreamBounded(netStream, MaxAddonArchiveUncompressedBytes);

                                // Mandatory SHA-256 digest verification (fail closed)
                                var actualHash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(zipBytes)).ToLowerInvariant();
                                if (!string.Equals(actualHash, RemoteAddonSha256.Trim(), StringComparison.OrdinalIgnoreCase))
                                    throw new InvalidDataException("Remote addon archive SHA-256 digest mismatch.");

                                // Verify Ed25519 signature via UpdateTrustVerifier when present
                                var signature = !string.IsNullOrWhiteSpace(RemoteAddonSignature)
                                    ? RemoteAddonSignature
                                    : TryGetResponseSignatureHeader(response);
                                if (!string.IsNullOrWhiteSpace(signature))
                                {
                                    var (sigOk, sigErr) = UpdateTrustVerifier.VerifyRawSignature(zipBytes, signature);
                                    if (!sigOk)
                                        throw new InvalidDataException($"Remote addon archive signature invalid: {sigErr}");
                                }

                                Directory.CreateDirectory(stagingDir);
                                string canonicalStageRoot = Path.GetFullPath(stagingDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
                                using var memStream = new MemoryStream(zipBytes, writable: false);
                                using var archive = new ZipArchive(memStream, ZipArchiveMode.Read);

                                long totalUncompressed = 0;
                                var stagedRelPaths = new List<string>();

                                foreach (var entry in archive.Entries)
                                {
                                    if (string.IsNullOrWhiteSpace(entry.Name)) continue; // directory

                                    var ext = Path.GetExtension(entry.Name);
                                    if (BlockedArchiveExtensions.Contains(ext))
                                        continue;

                                    string entryPath = entry.FullName.Replace('/', Path.DirectorySeparatorChar);
                                    if (entryPath.StartsWith(AddonDirectoryName + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                                    {
                                        entryPath = entryPath.Substring((AddonDirectoryName + Path.DirectorySeparatorChar).Length);
                                    }
                                    if (string.IsNullOrWhiteSpace(entryPath)) continue;

                                    if (entryPath.StartsWith(ClientDirectoryName + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                                        continue; // protect running client binary

                                    if (entryPath.Equals("FissalRelay_RaffleData.lua", StringComparison.OrdinalIgnoreCase) ||
                                        entryPath.Equals("FissalRelay_BidPlan.lua", StringComparison.OrdinalIgnoreCase))
                                    {
                                        string existingDataPath = Path.Combine(addonDir, entryPath);
                                        if (File.Exists(existingDataPath) && new FileInfo(existingDataPath).Length > 0)
                                            continue; // preserve live synced raffle ledger / owner bid plan
                                    }

                                    string stageDest = Path.Combine(stagingDir, entryPath);
                                    if (!Path.GetFullPath(stageDest).StartsWith(canonicalStageRoot, StringComparison.OrdinalIgnoreCase))
                                        throw new InvalidDataException($"Archive entry '{entry.FullName}' escapes addon directory.");

                                    Directory.CreateDirectory(Path.GetDirectoryName(stageDest)!);
                                    ExtractEntryBounded(entry, stageDest, ref totalUncompressed, MaxAddonArchiveUncompressedBytes);
                                    stagedRelPaths.Add(entryPath);
                                }

                                if (stagedRelPaths.Count > 0)
                                {
                                    string canonicalAddonRoot = Path.GetFullPath(addonDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
                                    foreach (var rel in stagedRelPaths)
                                    {
                                        string destFile = Path.Combine(addonDir, rel);
                                        if (!Path.GetFullPath(destFile).StartsWith(canonicalAddonRoot, StringComparison.OrdinalIgnoreCase))
                                            throw new InvalidDataException($"Staged entry '{rel}' escapes addon directory.");
                                        Directory.CreateDirectory(Path.GetDirectoryName(destFile)!);
                                        File.Copy(Path.Combine(stagingDir, rel), destFile, overwrite: true);
                                    }

                                    string effectiveVer = ActiveLatestAddonVersion ?? LatestAddonVersion;
                                    message = $"Fissal Relay addon v{effectiveVer} installed successfully!";
                                    return true;
                                }
                            }
                        }
                        catch (Exception ex)
                        {
                            Debug.WriteLine($"[AddonInstaller] Remote download fallback: {ex.Message}");
                        }
                        finally
                        {
                            try { if (Directory.Exists(stagingDir)) Directory.Delete(stagingDir, recursive: true); } catch { }
                        }
                    }
                }

                var manifest = GetAddonFileContent("FissalRelay.txt") ?? AddonManifestTemplate;
                var lua = GetAddonFileContent("FissalRelay.lua") ?? AddonLuaTemplate;
                var ui = GetAddonFileContent("FissalRelay_UI.lua") ?? AddonUiTemplate;

                var stagedWrites = new List<(string tmpPath, string targetPath)>();
                try
                {
                    void StageWrite(string fileName, string content)
                    {
                        var target = Path.Combine(addonDir, fileName);
                        var tmp = target + $".{Guid.NewGuid():N}.tmp";
                        File.WriteAllText(tmp, content);
                        stagedWrites.Add((tmp, target));
                    }

                    StageWrite("FissalRelay.txt", manifest);
                    StageWrite("FissalRelay.lua", lua);
                    StageWrite("FissalRelay_UI.lua", ui);

                    foreach (var addonFile in AddonFiles)
                    {
                        if (addonFile.Equals("FissalRelay.txt", StringComparison.OrdinalIgnoreCase) ||
                            addonFile.Equals("FissalRelay.lua", StringComparison.OrdinalIgnoreCase) ||
                            addonFile.Equals("FissalRelay_UI.lua", StringComparison.OrdinalIgnoreCase))
                        {
                            continue;
                        }
                        if (addonFile.Equals("FissalRelay_RaffleData.lua", StringComparison.OrdinalIgnoreCase) ||
                            addonFile.Equals("FissalRelay_BidPlan.lua", StringComparison.OrdinalIgnoreCase))
                        {
                            var existingData = Path.Combine(addonDir, addonFile);
                            if (File.Exists(existingData) && new FileInfo(existingData).Length > 0)
                            {
                                continue; // preserve live synced raffle ledger / owner bid plan
                            }
                        }
                        var extraContent = GetAddonFileContent(addonFile);
                        if (!string.IsNullOrWhiteSpace(extraContent))
                        {
                            StageWrite(addonFile, extraContent);
                        }
                    }

                    foreach (var (tmpPath, targetPath) in stagedWrites)
                    {
                        File.Move(tmpPath, targetPath, overwrite: true);
                    }
                }
                finally
                {
                    foreach (var (tmpPath, _) in stagedWrites)
                    {
                        try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
                    }
                }

                // Report actual embedded version (not ActiveLatestAddonVersion) when embedded fallback was installed
                message = $"Fissal Relay addon v{LatestAddonVersion} installed successfully!";
                return true;
            }
            catch (Exception ex)
            {
                message = $"Failed to install addon files: {ex.Message}";
                return false;
            }
        }

        public static void InstallAddonFiles(string esoLiveDir)
        {
            InstallOrUpdateAddon(esoLiveDir, out _);
        }

        internal static bool ShouldOverwriteInstalledExe(string? currentVersion, string? installedVersion)
        {
            if (string.IsNullOrWhiteSpace(installedVersion)) return true;
            if (string.IsNullOrWhiteSpace(currentVersion)) return false;

            var cur = ParseCleanVersion(currentVersion);
            var inst = ParseCleanVersion(installedVersion);
            if (cur == null || inst == null) return true;
            // Never downgrade a newer installed Relay executable when an older copy is accidentally launched
            return cur >= inst;
        }

        internal static Version? ParseCleanVersion(string? v)
        {
            return RelayVersion.TryParseNormalized(v);
        }

        internal static bool IsStrictlyOlderVersion(string? candidateVersion, string? runningVersion)
        {
            var cand = ParseCleanVersion(candidateVersion);
            var cur = ParseCleanVersion(runningVersion);
            if (cand == null || cur == null) return false;
            return cand < cur;
        }

        private static readonly HashSet<string> ProtectedSegmentNames = new(StringComparer.OrdinalIgnoreCase)
        {
            "obj", "publish", "updates"
        };

        private static bool HasReparsePointInPath(string fullPath)
        {
            try
            {
                if (File.Exists(fullPath) && (File.GetAttributes(fullPath) & FileAttributes.ReparsePoint) != 0)
                    return true;
            }
            catch { return true; }

            try
            {
                var dir = Path.GetDirectoryName(fullPath);
                while (!string.IsNullOrWhiteSpace(dir))
                {
                    if (Directory.Exists(dir) && (new DirectoryInfo(dir).Attributes & FileAttributes.ReparsePoint) != 0)
                        return true;
                    var parent = Path.GetDirectoryName(dir);
                    if (string.Equals(parent, dir, StringComparison.OrdinalIgnoreCase)) break;
                    dir = parent;
                }
            }
            catch { return true; }

            return false;
        }

        private static bool IsOfflineCloudPlaceholder(string filePath)
        {
            try
            {
                var attrs = File.GetAttributes(filePath);
                const int RecallOnOpen = 0x00040000;
                const int RecallOnDataAccess = 0x00400000;
                if ((attrs & FileAttributes.Offline) != 0) return true;
                if (((int)attrs & (RecallOnOpen | RecallOnDataAccess)) != 0) return true;
            }
            catch { return true; }
            return false;
        }

        private static bool IsInsideFolder(string fullPath, Environment.SpecialFolder folder)
        {
            try
            {
                var root = Environment.GetFolderPath(folder);
                if (string.IsNullOrWhiteSpace(root)) return false;
                var normRoot = Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
                return fullPath.StartsWith(normRoot, StringComparison.OrdinalIgnoreCase);
            }
            catch { return false; }
        }

        /// <summary>
        /// Guards against ever deleting developer build outputs, git repositories, staging folders,
        /// Windows/Program Files system directories, UNC/reparse-point targets, or the anchored
        /// %LOCALAPPDATA%\Programs\FissalRelay install directory itself.
        /// </summary>
        public static bool IsProtectedDevOrSystemPath(string? filePath, string? targetExePath = null)
        {
            if (string.IsNullOrWhiteSpace(filePath)) return true;

            string trimmed = filePath.Trim();
            if (trimmed.StartsWith(@"\\", StringComparison.Ordinal) || trimmed.StartsWith("//", StringComparison.Ordinal))
                return true;

            string fullPath;
            try
            {
                fullPath = Path.GetFullPath(trimmed);
                if (Uri.TryCreate(fullPath, UriKind.Absolute, out var uri) && uri.IsUnc)
                    return true;
            }
            catch { return true; }

            if (OperatingSystem.IsWindows())
            {
                if (IsInsideFolder(fullPath, Environment.SpecialFolder.Windows)
                    || IsInsideFolder(fullPath, Environment.SpecialFolder.System)
                    || IsInsideFolder(fullPath, Environment.SpecialFolder.ProgramFiles)
                    || IsInsideFolder(fullPath, Environment.SpecialFolder.ProgramFilesX86))
                {
                    return true;
                }
            }

            if (HasReparsePointInPath(fullPath))
                return true;

            if (!string.IsNullOrWhiteSpace(targetExePath))
            {
                try
                {
                    string fullTarget = Path.GetFullPath(targetExePath);
                    if (string.Equals(fullPath, fullTarget, StringComparison.OrdinalIgnoreCase))
                        return true;
                    string? targetDir = Path.GetDirectoryName(fullTarget);
                    string? fileDir = Path.GetDirectoryName(fullPath);
                    if (!string.IsNullOrWhiteSpace(targetDir) && !string.IsNullOrWhiteSpace(fileDir) &&
                        string.Equals(fileDir.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar),
                            targetDir.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar),
                            StringComparison.OrdinalIgnoreCase))
                    {
                        return true;
                    }
                }
                catch { return true; }
            }

            // Segment-boundary checks (never raw substring match against usernames)
            var segments = fullPath.Split(new[] { Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar }, StringSplitOptions.RemoveEmptyEntries);
            for (int i = 0; i < segments.Length - 1; i++)
            {
                var seg = segments[i];
                if (ProtectedSegmentNames.Contains(seg))
                    return true;
                if (seg.StartsWith("fissal-relay-", StringComparison.OrdinalIgnoreCase) && seg.EndsWith("-stage", StringComparison.OrdinalIgnoreCase))
                    return true;
                if (string.Equals(seg, "bin", StringComparison.OrdinalIgnoreCase) && i + 1 < segments.Length - 1 &&
                    (string.Equals(segments[i + 1], "debug", StringComparison.OrdinalIgnoreCase) ||
                     string.Equals(segments[i + 1], "release", StringComparison.OrdinalIgnoreCase)))
                {
                    return true;
                }
                if (string.Equals(seg, "redfurbot", StringComparison.OrdinalIgnoreCase) && i + 1 < segments.Length - 1 &&
                    string.Equals(segments[i + 1], "relay", StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }
            }

            try
            {
                var dir = Path.GetDirectoryName(fullPath);
                while (!string.IsNullOrWhiteSpace(dir))
                {
                    if (Directory.Exists(Path.Combine(dir, ".git")))
                        return true;
                    if (Directory.Exists(dir) &&
                        (Directory.EnumerateFiles(dir, "*.csproj").Any() || Directory.EnumerateFiles(dir, "*.sln").Any()))
                    {
                        return true;
                    }
                    var parent = Path.GetDirectoryName(dir);
                    if (string.Equals(parent, dir, StringComparison.OrdinalIgnoreCase)) break;
                    dir = parent;
                }
            }
            catch { }

            return false;
        }

        internal static bool HasRelayExeFileName(string? filePath)
        {
            if (string.IsNullOrWhiteSpace(filePath)) return false;
            var name = Path.GetFileName(filePath);
            if (!name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) return false;
            return name.StartsWith("RedfurSync", StringComparison.OrdinalIgnoreCase)
                || name.StartsWith("FissalRelay", StringComparison.OrdinalIgnoreCase)
                || name.StartsWith("ESOSyncClient", StringComparison.OrdinalIgnoreCase);
        }

        public static bool IsFissalRelayExecutable(string? filePath, Func<string, (bool isRelay, string? version)>? inspectorOverride = null)
        {
            if (!HasRelayExeFileName(filePath) || string.IsNullOrWhiteSpace(filePath) || !File.Exists(filePath))
                return false;

            if (inspectorOverride != null)
                return inspectorOverride(filePath).isRelay;

            if (!OperatingSystem.IsWindows())
                return false;

            if (IsOfflineCloudPlaceholder(filePath))
                return false;

            try
            {
                var info = FileVersionInfo.GetVersionInfo(filePath);
                bool matchesProduct = !string.IsNullOrWhiteSpace(info.ProductName)
                    && (info.ProductName.Contains("Fissal", StringComparison.OrdinalIgnoreCase)
                        || info.ProductName.Contains("Redfur", StringComparison.OrdinalIgnoreCase));
                bool matchesCompany = !string.IsNullOrWhiteSpace(info.CompanyName)
                    && info.CompanyName.Contains("Redfur", StringComparison.OrdinalIgnoreCase);
                bool matchesOrig = !string.IsNullOrWhiteSpace(info.OriginalFilename)
                    && (info.OriginalFilename.StartsWith("RedfurSync", StringComparison.OrdinalIgnoreCase)
                        || info.OriginalFilename.StartsWith("ESOSyncClient", StringComparison.OrdinalIgnoreCase));
                return matchesProduct || matchesCompany || matchesOrig;
            }
            catch
            {
                return false;
            }
        }

        private static string? ReadExeVersion(string filePath, Func<string, (bool isRelay, string? version)>? inspectorOverride = null)
        {
            if (inspectorOverride != null)
                return inspectorOverride(filePath).version;

            if (!OperatingSystem.IsWindows() || IsOfflineCloudPlaceholder(filePath))
                return null;

            try
            {
                var info = FileVersionInfo.GetVersionInfo(filePath);
                return !string.IsNullOrWhiteSpace(info.ProductVersion) ? info.ProductVersion : info.FileVersion;
            }
            catch
            {
                return null;
            }
        }

        private static bool IsInsideEsoAddOnsDirectory(string dirPath, string? esoLiveDir)
        {
            if (string.IsNullOrWhiteSpace(dirPath)) return false;
            if (!string.IsNullOrWhiteSpace(esoLiveDir))
            {
                try
                {
                    var addonsRoot = Path.GetFullPath(Path.Combine(esoLiveDir, "AddOns"))
                        .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
                    var fullDir = Path.GetFullPath(dirPath)
                        .TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;
                    if (fullDir.StartsWith(addonsRoot, StringComparison.OrdinalIgnoreCase))
                        return true;
                }
                catch { }
            }
            return dirPath.Contains($"{Path.DirectorySeparatorChar}AddOns{Path.DirectorySeparatorChar}FissalRelay", StringComparison.OrdinalIgnoreCase)
                || dirPath.Contains("/AddOns/FissalRelay", StringComparison.OrdinalIgnoreCase);
        }

        /// <summary>
        /// After relocating to %LOCALAPPDATA%\Programs\FissalRelay\RedfurSync.exe, safely removes the
        /// original downloaded/stale executable once the spawning process exits, and leaves behind a
        /// 'Fissal Relay.lnk' shortcut in its place (except inside ESO's AddOns folder) so future
        /// double-clicks always launch the live auto-updated binary.
        /// </summary>
        public static bool CleanupRelocatedOriginAndLeaveShortcut(
            string? originExePath,
            string targetExePath,
            string? esoLiveDir = null,
            int maxRetries = 20,
            int retryDelayMs = 250,
            Func<string, (bool isRelay, string? version)>? inspectorOverride = null,
            Action<string, string>? shortcutCreatorOverride = null)
        {
            if (string.IsNullOrWhiteSpace(originExePath) || string.IsNullOrWhiteSpace(targetExePath))
                return false;
            if (IsProtectedDevOrSystemPath(originExePath, targetExePath))
                return false;
            if (!IsFissalRelayExecutable(originExePath, inspectorOverride))
                return false;

            bool deleted = false;
            for (int attempt = 0; attempt < Math.Max(1, maxRetries); attempt++)
            {
                if (!File.Exists(originExePath))
                {
                    deleted = true;
                    break;
                }
                try
                {
                    File.Delete(originExePath);
                    deleted = true;
                    break;
                }
                catch
                {
                    if (attempt + 1 < maxRetries && retryDelayMs > 0)
                        Thread.Sleep(retryDelayMs);
                }
            }

            if (!deleted) return false;

            var originDir = Path.GetDirectoryName(originExePath);
            if (!string.IsNullOrWhiteSpace(originDir) && Directory.Exists(originDir))
            {
                if (IsInsideEsoAddOnsDirectory(originDir, esoLiveDir))
                {
                    TryRemoveEmptyLegacyClientDir(originDir);
                }
                else
                {
                    var shortcutPath = Path.Combine(originDir, "Fissal Relay.lnk");
                    if (shortcutCreatorOverride != null)
                        shortcutCreatorOverride(shortcutPath, targetExePath);
                    else
                        CreateShortcutAt(shortcutPath, targetExePath);
                }
            }

            return true;
        }

        private static void TryRemoveEmptyLegacyClientDir(string dirPath)
        {
            try
            {
                var name = Path.GetFileName(dirPath.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar));
                if (string.Equals(name, ClientDirectoryName, StringComparison.OrdinalIgnoreCase) &&
                    Directory.Exists(dirPath) &&
                    !Directory.EnumerateFileSystemEntries(dirPath).Any())
                {
                    Directory.Delete(dirPath, false);
                }
            }
            catch { }
        }

        /// <summary>
        /// Proactively sweeps strictly-older RedfurSync executables left behind in common drop zones
        /// (Desktop, Downloads, and legacy ESO AddOns\FissalRelay\Client) and leaves a 'Fissal Relay.lnk'
        /// shortcut in Desktop/Downloads pointing to the anchored install so pre-fix copies (e.g. v1.9.10)
        /// can never downgrade a user again.
        /// </summary>
        public static int SweepLegacyStaleCopies(
            string targetExePath,
            string? esoLiveDir = null,
            string? currentVersionOverride = null,
            IEnumerable<(string dir, bool leaveShortcut)>? candidateDirsOverride = null,
            Func<string, (bool isRelay, string? version)>? inspectorOverride = null,
            Action<string, string>? shortcutCreatorOverride = null)
        {
            if (string.IsNullOrWhiteSpace(targetExePath)) return 0;
            string currentVer = !string.IsNullOrWhiteSpace(currentVersionOverride) ? currentVersionOverride : RelayVersion.Current;

            var dirs = new List<(string dir, bool leaveShortcut)>();
            if (candidateDirsOverride != null)
            {
                dirs.AddRange(candidateDirsOverride);
            }
            else
            {
                try
                {
                    var desktop = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                    if (!string.IsNullOrWhiteSpace(desktop))
                        dirs.Add((desktop, true));
                }
                catch { }

                try
                {
                    var profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                    if (!string.IsNullOrWhiteSpace(profile))
                    {
                        var profileDesktop = Path.Combine(profile, "Desktop");
                        dirs.Add((profileDesktop, true));
                        var downloads = Path.Combine(profile, "Downloads");
                        dirs.Add((downloads, true));
                        dirs.Add((Path.Combine(downloads, "RedfurSync-win-x64"), true));
                    }
                }
                catch { }

                if (!string.IsNullOrWhiteSpace(esoLiveDir))
                {
                    dirs.Add((Path.Combine(esoLiveDir, "AddOns", AddonDirectoryName, ClientDirectoryName), false));
                }
            }

            int swept = 0;
            var seenDirs = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            foreach (var (rawDir, leaveShortcut) in dirs)
            {
                if (string.IsNullOrWhiteSpace(rawDir) || !Directory.Exists(rawDir)) continue;
                string fullDir;
                try { fullDir = Path.GetFullPath(rawDir); }
                catch { continue; }
                if (!seenDirs.Add(fullDir)) continue;

                bool replacedAnyInDir = false;
                try
                {
                    foreach (var exeCandidate in Directory.EnumerateFiles(fullDir, "*.exe", SearchOption.TopDirectoryOnly))
                    {
                        if (!HasRelayExeFileName(exeCandidate)) continue;
                        if (IsProtectedDevOrSystemPath(exeCandidate, targetExePath)) continue;
                        if (!IsFissalRelayExecutable(exeCandidate, inspectorOverride)) continue;

                        var candVer = ReadExeVersion(exeCandidate, inspectorOverride);
                        if (!IsStrictlyOlderVersion(candVer, currentVer)) continue;

                        try
                        {
                            File.Delete(exeCandidate);
                            swept++;
                            replacedAnyInDir = true;
                        }
                        catch { }
                    }
                }
                catch { }

                if (replacedAnyInDir)
                {
                    if (leaveShortcut && !IsInsideEsoAddOnsDirectory(fullDir, esoLiveDir))
                    {
                        var shortcutPath = Path.Combine(fullDir, "Fissal Relay.lnk");
                        if (shortcutCreatorOverride != null)
                            shortcutCreatorOverride(shortcutPath, targetExePath);
                        else
                            CreateShortcutAt(shortcutPath, targetExePath);
                    }
                    else
                    {
                        TryRemoveEmptyLegacyClientDir(fullDir);
                    }
                }
            }

            return swept;
        }

        /// <summary>
        /// Copies <paramref name="src"/> next to <paramref name="dst"/> as <c>dst.new</c>, verifies the length,
        /// then atomically replaces <paramref name="dst"/>. A failure at any point leaves an existing
        /// <paramref name="dst"/> byte-for-byte untouched and removes the <c>.new</c> file.
        /// </summary>
        internal static void CopyExeAtomically(string src, string dst)
        {
            string tmp = dst + ".new";
            try
            {
                File.Copy(src, tmp, overwrite: true);
                if (new FileInfo(tmp).Length != new FileInfo(src).Length)
                    throw new IOException("Copied executable length does not match the source.");
                File.Move(tmp, dst, overwrite: true);
            }
            finally
            {
                try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
            }
        }

        public static void RelocateSelfAndCreateShortcut(string? esoLiveDir, string targetExePath)
        {
            var targetDir = Path.GetDirectoryName(targetExePath);
            if (!string.IsNullOrWhiteSpace(targetDir))
            {
                Directory.CreateDirectory(targetDir);
            }

            var currentExe = Environment.ProcessPath ?? Process.GetCurrentProcess().MainModule?.FileName;
            if (string.IsNullOrWhiteSpace(currentExe) || !File.Exists(currentExe)) return;

            // Install addon files ONLY if missing or older — never downgrade a newer installed addon
            if (!string.IsNullOrWhiteSpace(esoLiveDir) && Directory.Exists(esoLiveDir))
            {
                var status = CheckAddonInstallStatus(esoLiveDir);
                if (status.State == AddonInstallState.NotInstalled || status.NeedsUpdate)
                {
                    InstallAddonFiles(esoLiveDir);
                }
            }

            // Anti-downgrade guard: never overwrite a newer installed RedfurSync.exe with an older copy
            bool shouldCopyExe = true;
            if (File.Exists(targetExePath))
            {
                try
                {
                    var installedInfo = FileVersionInfo.GetVersionInfo(targetExePath);
                    var currentInfo = FileVersionInfo.GetVersionInfo(currentExe);
                    var instVer = !string.IsNullOrWhiteSpace(installedInfo.ProductVersion) ? installedInfo.ProductVersion : installedInfo.FileVersion;
                    var curVer = !string.IsNullOrWhiteSpace(currentInfo.ProductVersion) ? currentInfo.ProductVersion : currentInfo.FileVersion;
                    if (string.IsNullOrWhiteSpace(curVer)) curVer = RelayVersion.Current;
                    shouldCopyExe = ShouldOverwriteInstalledExe(curVer, instVer);
                }
                catch { }
            }

            if (shouldCopyExe)
            {
                CopyExeAtomically(currentExe, targetExePath);
            }

            // Copy app.ico if in the same folder
            var currentDir = Path.GetDirectoryName(currentExe);
            if (!string.IsNullOrWhiteSpace(currentDir) && !string.IsNullOrWhiteSpace(targetDir))
            {
                var icoPath = Path.Combine(currentDir, "app.ico");
                if (File.Exists(icoPath))
                {
                    File.Copy(icoPath, Path.Combine(targetDir, "app.ico"), overwrite: true);
                }
            }

            // Create Desktop & Start Menu Shortcuts via native Windows Shell COM (no PowerShell spawn)
            CreateDesktopShortcut(targetExePath);
            CreateStartMenuShortcut(targetExePath);
        }

        [ComImport]
        [Guid("00021401-0000-0000-C000-000000000046")]
        private class ShellLinkCoClass { }

        [ComImport]
        [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        [Guid("000214F9-0000-0000-C000-000000000046")]
        private interface IShellLinkW
        {
            void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszFile, int cch, IntPtr pfd, uint fFlags);
            void GetIDList(out IntPtr ppidl);
            void SetIDList(IntPtr pidl);
            void GetDescription([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszName, int cch);
            void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string pszName);
            void GetWorkingDirectory([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszDir, int cch);
            void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string pszDir);
            void GetArguments([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszArgs, int cch);
            void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string pszArgs);
            void GetHotkey(out short pwHotkey);
            void SetHotkey(short wHotkey);
            void GetShowCmd(out int piShowCmd);
            void SetShowCmd(int iShowCmd);
            void GetIconLocation([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder pszIconPath, int cch, out int piIcon);
            void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string pszIconPath, int iIcon);
            void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string pszPathRel, uint dwReserved);
            void Resolve(IntPtr hwnd, uint fFlags);
            void SetPath([MarshalAs(UnmanagedType.LPWStr)] string pszFile);
        }

        public static void CreateShortcutAt(string shortcutPath, string targetExePath)
        {
            if (!OperatingSystem.IsWindows()) return;
            if (string.IsNullOrWhiteSpace(shortcutPath) || string.IsNullOrWhiteSpace(targetExePath)) return;

            try
            {
                var shortcutDir = Path.GetDirectoryName(shortcutPath);
                if (string.IsNullOrWhiteSpace(shortcutDir) || !Directory.Exists(shortcutDir)) return;
                var targetDir = Path.GetDirectoryName(targetExePath);
                var workingDir = !string.IsNullOrWhiteSpace(targetDir) ? targetDir : shortcutDir;

                var linkObj = new ShellLinkCoClass();
                try
                {
                    var shellLink = (IShellLinkW)linkObj;
                    shellLink.SetPath(targetExePath);
                    shellLink.SetWorkingDirectory(workingDir);
                    shellLink.SetDescription("Fissal Cogwork Relay for Redfur Guilds");
                    shellLink.SetIconLocation(targetExePath, 0);

                    var persistFile = (IPersistFile)linkObj;
                    persistFile.Save(shortcutPath, true);
                }
                finally
                {
                    if (Marshal.IsComObject(linkObj))
                        Marshal.FinalReleaseComObject(linkObj);
                }
            }
            catch (Exception ex)
            {
                Debug.WriteLine($"[AddonInstaller] Shortcut creation skipped ({shortcutPath}): {ex.Message}");
            }
        }

        public static void CreateDesktopShortcut(string targetExePath)
        {
            if (!OperatingSystem.IsWindows()) return;

            try
            {
                var desktopPath = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
                if (string.IsNullOrWhiteSpace(desktopPath) || !Directory.Exists(desktopPath)) return;
                CreateShortcutAt(Path.Combine(desktopPath, "Fissal Relay.lnk"), targetExePath);
            }
            catch { }
        }

        public static void CreateStartMenuShortcut(string targetExePath, bool onlyIfMissing = false)
        {
            if (!OperatingSystem.IsWindows()) return;

            try
            {
                var programsPath = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
                if (string.IsNullOrWhiteSpace(programsPath) || !Directory.Exists(programsPath)) return;
                var shortcutPath = Path.Combine(programsPath, "Fissal Relay.lnk");
                if (onlyIfMissing && File.Exists(shortcutPath)) return;
                CreateShortcutAt(shortcutPath, targetExePath);
            }
            catch { }
        }

        public static void OpenFolderInExplorer(string path)
        {
            if (string.IsNullOrWhiteSpace(path) || !Directory.Exists(path)) return;

            try
            {
                var psi = new ProcessStartInfo
                {
                    FileName = OperatingSystem.IsWindows() ? "explorer.exe" : "xdg-open",
                    UseShellExecute = false,
                };
                psi.ArgumentList.Add(path);
                Process.Start(psi);
            }
            catch (Exception ex)
            {
                Debug.WriteLine($"[AddonInstaller] OpenFolder failed: {ex.Message}");
            }
        }

        public static async Task<bool> DownloadAndInstallTtcPriceTableAsync(string esoLiveDir, HttpClient? httpClient = null, CancellationToken cancellationToken = default)
        {
            string stagingDir = Path.Combine(Path.GetTempPath(), $"fissal_ttc_stage_{Guid.NewGuid():N}");
            try
            {
                if (string.IsNullOrWhiteSpace(esoLiveDir)) return false;

                var ttcDir = Path.Combine(esoLiveDir, "AddOns", "TamrielTradeCentre");
                Directory.CreateDirectory(ttcDir);
                string canonicalTtcRoot = Path.GetFullPath(ttcDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;

                using var ownedHandler = httpClient == null ? new HttpClientHandler { AllowAutoRedirect = false } : null;
                using var ownedClient = ownedHandler != null ? new HttpClient(ownedHandler) { Timeout = TimeSpan.FromSeconds(30) } : null;
                var client = httpClient ?? ownedClient!;

                var currentUri = new Uri(TtcPriceTableUrl);
                HttpResponseMessage? response = null;
                const int maxRedirects = 3;

                for (int hop = 0; hop <= maxRedirects; hop++)
                {
                    if (!IsAllowedTtcUri(currentUri))
                        return false;

                    using var request = new HttpRequestMessage(HttpMethod.Get, currentUri);
                    request.Headers.UserAgent.ParseAdd("Mozilla/5.0 (Windows NT 10.0; Win64; x64) FissalRelay/1.0");

                    response?.Dispose();
                    response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellationToken).ConfigureAwait(false);

                    int code = (int)response.StatusCode;
                    if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308)
                    {
                        var loc = response.Headers.Location;
                        if (loc == null || hop == maxRedirects)
                        {
                            response.Dispose();
                            return false;
                        }
                        var nextUri = loc.IsAbsoluteUri ? loc : new Uri(currentUri, loc);
                        if (!IsAllowedTtcUri(nextUri))
                        {
                            Debug.WriteLine($"[AddonInstaller] Blocked TTC redirect to untrusted URI: {nextUri}");
                            response.Dispose();
                            return false;
                        }
                        currentUri = nextUri;
                        continue;
                    }

                    break;
                }

                if (response == null) return false;
                using (response)
                {
                    var finalUri = response.RequestMessage?.RequestUri;
                    if (finalUri != null && !IsAllowedTtcUri(finalUri))
                    {
                        Debug.WriteLine($"[AddonInstaller] Blocked TTC final URI outside allowed host: {finalUri}");
                        return false;
                    }
                    if (!response.IsSuccessStatusCode) return false;

                    using var netStream = await response.Content.ReadAsStreamAsync(cancellationToken).ConfigureAwait(false);
                    var zipBytes = await ReadStreamBoundedAsync(netStream, MaxAddonArchiveUncompressedBytes, cancellationToken).ConfigureAwait(false);

                    Directory.CreateDirectory(stagingDir);
                    string canonicalStageRoot = Path.GetFullPath(stagingDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;

                    using var memStream = new MemoryStream(zipBytes, writable: false);
                    using var archive = new ZipArchive(memStream, ZipArchiveMode.Read);

                    long totalUncompressed = 0;
                    var stagedFiles = new List<string>();

                    foreach (var entry in archive.Entries)
                    {
                        if (string.IsNullOrWhiteSpace(entry.Name)) continue;

                        if (entry.FullName.Contains("..", StringComparison.Ordinal))
                            throw new InvalidDataException($"TTC archive entry '{entry.FullName}' contains path traversal.");

                        if (!entry.Name.EndsWith(".lua", StringComparison.OrdinalIgnoreCase))
                            continue;

                        string safeFileName = Path.GetFileName(entry.Name);
                        if (!string.Equals(safeFileName, entry.Name, StringComparison.Ordinal) ||
                            safeFileName.IndexOfAny(new[] { '/', '\\', ':' }) >= 0)
                        {
                            throw new InvalidDataException($"TTC archive entry '{entry.FullName}' has invalid filename.");
                        }

                        string stageDest = Path.Combine(stagingDir, safeFileName);
                        if (!Path.GetFullPath(stageDest).StartsWith(canonicalStageRoot, StringComparison.OrdinalIgnoreCase))
                            throw new InvalidDataException($"TTC archive entry '{entry.FullName}' escapes staging directory.");

                        ExtractEntryBounded(entry, stageDest, ref totalUncompressed, MaxAddonArchiveUncompressedBytes);
                        stagedFiles.Add(safeFileName);
                    }

                    if (stagedFiles.Count == 0) return false;

                    foreach (var fileName in stagedFiles)
                    {
                        var destFile = Path.Combine(ttcDir, fileName);
                        if (!Path.GetFullPath(destFile).StartsWith(canonicalTtcRoot, StringComparison.OrdinalIgnoreCase))
                            throw new InvalidDataException($"TTC staged file '{fileName}' escapes target directory.");
                        File.Copy(Path.Combine(stagingDir, fileName), destFile, overwrite: true);
                    }

                    return true;
                }
            }
            catch (Exception ex)
            {
                Debug.WriteLine($"[AddonInstaller] TTC price table download failed: {ex.Message}");
                return false;
            }
            finally
            {
                try { if (Directory.Exists(stagingDir)) Directory.Delete(stagingDir, recursive: true); } catch { }
            }
        }

        public static bool IsEsoRunning()
        {
            try
            {
                return Process.GetProcessesByName("eso64").Length > 0 || Process.GetProcessesByName("eso").Length > 0;
            }
            catch
            {
                return false;
            }
        }

        private static readonly HashSet<string> AllowedDependencyFolders = new(StringComparer.OrdinalIgnoreCase)
        {
            "LibHistoire",
            "LibAddonMenu-2.0",
            "LibAsync",
            "LibDebugLogger",
            "LibCustomMenu"
        };

        private static readonly HashSet<string> BlockedArchiveExtensions = new(StringComparer.OrdinalIgnoreCase)
        {
            ".exe", ".dll", ".bat", ".cmd", ".ps1", ".vbs", ".msi", ".scr", ".com"
        };

        public static async Task<bool> DownloadAndInstallDependencyAsync(string esoLiveDir, string depName, string downloadUrl, HttpClient? httpClient = null, CancellationToken cancellationToken = default)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(depName)
                    || depName.Contains("..", StringComparison.Ordinal)
                    || depName.IndexOfAny(new[] { '/', '\\', ':' }) >= 0)
                {
                    return false;
                }

                if (!Uri.TryCreate(downloadUrl, UriKind.Absolute, out var depUri)
                    || !depUri.Scheme.Equals(Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
                {
                    return false;
                }

                if (IsEsoRunning())
                {
                    Debug.WriteLine($"[AddonInstaller] Warning: ESO is currently running. Installing {depName} may require /reloadui in-game.");
                }

                var addonsRoot = Path.Combine(esoLiveDir, "AddOns");
                Directory.CreateDirectory(addonsRoot);
                string canonicalAddonsRoot = Path.GetFullPath(addonsRoot).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;

                using var ownedHandler = httpClient == null ? new HttpClientHandler { AllowAutoRedirect = false } : null;
                using var ownedClient = ownedHandler != null ? new HttpClient(ownedHandler) { Timeout = TimeSpan.FromSeconds(25) } : null;
                var client = httpClient ?? ownedClient!;
                using var request = new HttpRequestMessage(HttpMethod.Get, downloadUrl);
                request.Headers.UserAgent.ParseAdd($"Mozilla/5.0 (Windows NT 10.0; Win64; x64) FissalRelay/{LatestAddonVersion}");

                using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
                if (!response.IsSuccessStatusCode) return false;

                using var netStream = await response.Content.ReadAsStreamAsync(cancellationToken);
                var zipBytes = await ReadStreamBoundedAsync(netStream, MaxAddonArchiveUncompressedBytes, cancellationToken).ConfigureAwait(false);

                var depSig = TryGetResponseSignatureHeader(response);
                if (!string.IsNullOrWhiteSpace(depSig))
                {
                    var (sigOk, sigErr) = UpdateTrustVerifier.VerifyRawSignature(zipBytes, depSig);
                    if (!sigOk)
                        throw new InvalidDataException($"Dependency archive signature invalid for {depName}: {sigErr}");
                }

                using var stream = new MemoryStream(zipBytes, writable: false);
                using var archive = new ZipArchive(stream, ZipArchiveMode.Read);

                var fileEntries = archive.Entries.Where(e => !string.IsNullOrEmpty(e.Name)).ToList();
                if (fileEntries.Count == 0) return false;

                long totalDepUncompressed = 0;
                foreach (var fe in fileEntries)
                {
                    totalDepUncompressed += fe.Length;
                    if (totalDepUncompressed > MaxAddonArchiveUncompressedBytes)
                        throw new InvalidDataException($"Dependency archive for {depName} exceeds maximum allowed size.");
                }

                // Determine whether archive already puts files under known AddOns subfolders (e.g. LibHistoire/..., LibAsync/..., LibAddonMenu-2.0/...)
                bool isMultiAddonBundle = fileEntries.All(e =>
                {
                    var norm = e.FullName.Replace('\\', '/');
                    int slash = norm.IndexOf('/');
                    return slash > 0 && AllowedDependencyFolders.Contains(norm.Substring(0, slash));
                });

                string extractBaseDir;
                string canonicalTargetRoot;
                string rootPrefix = string.Empty;

                if (isMultiAddonBundle)
                {
                    extractBaseDir = addonsRoot;
                    canonicalTargetRoot = canonicalAddonsRoot;
                }
                else
                {
                    var targetDir = Path.Combine(addonsRoot, depName);
                    Directory.CreateDirectory(targetDir);
                    extractBaseDir = targetDir;
                    canonicalTargetRoot = Path.GetFullPath(targetDir).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar) + Path.DirectorySeparatorChar;

                    var firstNorm = fileEntries[0].FullName.Replace('\\', '/');
                    int slashIdx = firstNorm.IndexOf('/');
                    if (slashIdx > 0)
                    {
                        var candidatePrefix = firstNorm.Substring(0, slashIdx + 1);
                        if (archive.Entries.All(e => string.IsNullOrEmpty(e.Name) || e.FullName.Replace('\\', '/').StartsWith(candidatePrefix, StringComparison.OrdinalIgnoreCase)))
                        {
                            rootPrefix = candidatePrefix;
                        }
                    }
                }

                int extractedFiles = 0;
                long actualDepBytes = 0;
                foreach (var entry in archive.Entries)
                {
                    string relPath = entry.FullName.Replace('\\', '/');
                    if (!string.IsNullOrEmpty(rootPrefix) && relPath.StartsWith(rootPrefix, StringComparison.OrdinalIgnoreCase))
                    {
                        relPath = relPath.Substring(rootPrefix.Length);
                    }

                    if (string.IsNullOrWhiteSpace(relPath)) continue;

                    if (!string.IsNullOrEmpty(entry.Name))
                    {
                        var ext = Path.GetExtension(entry.Name);
                        if (BlockedArchiveExtensions.Contains(ext))
                            continue;
                    }

                    relPath = relPath.Replace('/', Path.DirectorySeparatorChar);
                    var destPath = Path.Combine(extractBaseDir, relPath);
                    if (!Path.GetFullPath(destPath).StartsWith(canonicalTargetRoot, StringComparison.OrdinalIgnoreCase))
                    {
                        throw new InvalidDataException($"Dependency archive entry '{entry.FullName}' escapes target directory.");
                    }

                    if (string.IsNullOrEmpty(entry.Name))
                    {
                        Directory.CreateDirectory(destPath);
                    }
                    else
                    {
                        var parentDir = Path.GetDirectoryName(destPath);
                        if (!string.IsNullOrEmpty(parentDir))
                        {
                            Directory.CreateDirectory(parentDir);
                        }
                        ExtractEntryBounded(entry, destPath, ref actualDepBytes, MaxAddonArchiveUncompressedBytes);
                        extractedFiles++;
                    }
                }

                return extractedFiles > 0 && IsValidEsoAddonInstalled(addonsRoot, depName);
            }
            catch (Exception ex)
            {
                Debug.WriteLine($"[AddonInstaller] Dependency {depName} download failed: {ex.Message}");
                return false;
            }
        }

        public static async Task<bool> SyncRaffleManifestAsync(UploadService uploader, string? esoLiveDir = null, Action<string>? log = null, CancellationToken cancellationToken = default)
        {
            var (ok, _) = await SyncRaffleManifestWithResultAsync(uploader, esoLiveDir, log, null, cancellationToken).ConfigureAwait(false);
            return ok;
        }

        public static async Task<(bool ok, bool changed)> SyncRaffleManifestWithResultAsync(
            UploadService uploader,
            string? esoLiveDir = null,
            Action<string>? log = null,
            Func<bool>? isEsoRunningOverride = null,
            CancellationToken cancellationToken = default)
        {
            try
            {
                var liveDir = !string.IsNullOrWhiteSpace(esoLiveDir) ? esoLiveDir : FindEsoLiveDirectory();
                if (string.IsNullOrWhiteSpace(liveDir))
                {
                    log?.Invoke("[Raffle Sync] ESO live directory not found.");
                    return (false, false);
                }

                var addonDir = Path.Combine(liveDir, "AddOns", AddonDirectoryName);
                if (!Directory.Exists(addonDir))
                {
                    Directory.CreateDirectory(addonDir);
                }

                var manifestFilePath = Path.Combine(addonDir, "FissalRelay_RaffleData.lua");

                var (ok, luaContent, weekLabel, _, expectedHash, signature, err) = await uploader.FetchLatestRaffleManifestAsync(cancellationToken).ConfigureAwait(false);
                if (!ok || string.IsNullOrWhiteSpace(luaContent))
                {
                    log?.Invoke($"[Raffle Sync] Could not fetch raffle manifest: {err ?? "Empty payload"}");
                    return (false, false);
                }

                if (!luaContent.Contains("FR.OfficialRaffleLedger", StringComparison.Ordinal))
                {
                    log?.Invoke("[Raffle Sync] Rejected raffle manifest: unexpected payload structure.");
                    return (false, false);
                }

                // Fail closed: require SHA-256 digest on every manifest payload
                if (string.IsNullOrWhiteSpace(expectedHash))
                {
                    log?.Invoke("[Raffle Sync] Rejected raffle manifest: missing required SHA-256 hash.");
                    return (false, false);
                }

                var payloadBytes = Encoding.UTF8.GetBytes(luaContent);
                var actualHash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(payloadBytes)).ToLowerInvariant();
                if (!string.Equals(actualHash, expectedHash.Trim(), StringComparison.OrdinalIgnoreCase))
                {
                    log?.Invoke("[Raffle Sync] Rejected raffle manifest: SHA-256 digest mismatch.");
                    return (false, false);
                }

                if (!string.IsNullOrWhiteSpace(signature))
                {
                    var (sigOk, sigErr) = UpdateTrustVerifier.VerifyRawSignature(payloadBytes, signature);
                    if (!sigOk)
                    {
                        log?.Invoke($"[Raffle Sync] Rejected raffle manifest: {sigErr}");
                        return (false, false);
                    }
                }

                luaContent = luaContent.TrimStart('\uFEFF');
                if (File.Exists(manifestFilePath))
                {
                    var existingContent = (await File.ReadAllTextAsync(manifestFilePath, cancellationToken).ConfigureAwait(false)).TrimStart('\uFEFF');
                    if (string.Equals(existingContent.Trim(), luaContent.Trim(), StringComparison.Ordinal))
                    {
                        return (true, false);
                    }
                }

                var tmpPath = manifestFilePath + $".{Guid.NewGuid():N}.tmp";
                try
                {
                    await File.WriteAllTextAsync(tmpPath, luaContent, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false), cancellationToken).ConfigureAwait(false);
                    File.Move(tmpPath, manifestFilePath, overwrite: true);
                }
                finally
                {
                    try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
                }

                log?.Invoke($"[Raffle Sync] ✓ Updated in-game raffle manifest ({weekLabel ?? "latest"}) at {manifestFilePath}");
                bool esoActive = isEsoRunningOverride != null ? isEsoRunningOverride() : IsEsoRunning();
                if (esoActive)
                {
                    log?.Invoke($"[Raffle Sync] New raffle draw synced ({weekLabel ?? "latest"}) — run /reloadui in ESO to load winners!");
                }
                return (true, true);
            }
            catch (Exception ex)
            {
                log?.Invoke($"[Raffle Sync] Error updating manifest: {ex.Message}");
                return (false, false);
            }
        }

        public static async Task<bool> SyncBidPlanManifestAsync(UploadService uploader, string? esoLiveDir = null, Action<string>? log = null, CancellationToken cancellationToken = default)
        {
            var (ok, _) = await SyncBidPlanManifestWithResultAsync(uploader, esoLiveDir, log, null, cancellationToken).ConfigureAwait(false);
            return ok;
        }

        public static async Task<(bool ok, bool changed)> SyncBidPlanManifestWithResultAsync(
            UploadService uploader,
            string? esoLiveDir = null,
            Action<string>? log = null,
            Func<bool>? isEsoRunningOverride = null,
            CancellationToken cancellationToken = default)
        {
            try
            {
                var liveDir = !string.IsNullOrWhiteSpace(esoLiveDir) ? esoLiveDir : FindEsoLiveDirectory();
                if (string.IsNullOrWhiteSpace(liveDir))
                {
                    return (false, false);
                }

                var addonDir = Path.Combine(liveDir, "AddOns", AddonDirectoryName);
                if (!Directory.Exists(addonDir))
                {
                    Directory.CreateDirectory(addonDir);
                }

                var (ok, forbidden, luaContent, label, _, expectedHash, signature, err) = await uploader.FetchLatestBidPlanManifestAsync(cancellationToken).ConfigureAwait(false);
                if (forbidden)
                {
                    // Non-owner guild member or anonymous relay device — silently skip without error
                    return (false, false);
                }
                if (!ok || string.IsNullOrWhiteSpace(luaContent))
                {
                    if (!string.IsNullOrWhiteSpace(err))
                    {
                        Debug.WriteLine($"[BidPlan Sync] Skipped: {err}");
                    }
                    return (false, false);
                }

                if (!luaContent.Contains("FR.ActiveBidPlan", StringComparison.Ordinal))
                {
                    log?.Invoke("[BidPlan Sync] Rejected bid plan manifest: unexpected payload structure.");
                    return (false, false);
                }

                // Fail closed: require SHA-256 digest on every manifest payload
                if (string.IsNullOrWhiteSpace(expectedHash))
                {
                    log?.Invoke("[BidPlan Sync] Rejected bid plan manifest: missing required SHA-256 hash.");
                    return (false, false);
                }

                var payloadBytes = Encoding.UTF8.GetBytes(luaContent);
                var actualHash = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(payloadBytes)).ToLowerInvariant();
                if (!string.Equals(actualHash, expectedHash.Trim(), StringComparison.OrdinalIgnoreCase))
                {
                    log?.Invoke("[BidPlan Sync] Rejected bid plan manifest: SHA-256 digest mismatch.");
                    return (false, false);
                }

                if (!string.IsNullOrWhiteSpace(signature))
                {
                    var (sigOk, sigErr) = UpdateTrustVerifier.VerifyRawSignature(payloadBytes, signature);
                    if (!sigOk)
                    {
                        log?.Invoke($"[BidPlan Sync] Rejected bid plan manifest: {sigErr}");
                        return (false, false);
                    }
                }

                var bidPlanFilePath = Path.Combine(addonDir, "FissalRelay_BidPlan.lua");
                luaContent = luaContent.TrimStart('\uFEFF');
                if (File.Exists(bidPlanFilePath))
                {
                    var existingContent = (await File.ReadAllTextAsync(bidPlanFilePath, cancellationToken).ConfigureAwait(false)).TrimStart('\uFEFF');
                    if (string.Equals(existingContent.Trim(), luaContent.Trim(), StringComparison.Ordinal))
                    {
                        return (true, false);
                    }
                }

                var tmpPath = bidPlanFilePath + $".{Guid.NewGuid():N}.tmp";
                try
                {
                    await File.WriteAllTextAsync(tmpPath, luaContent, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false), cancellationToken).ConfigureAwait(false);
                    File.Move(tmpPath, bidPlanFilePath, overwrite: true);
                }
                finally
                {
                    try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
                }

                log?.Invoke($"[BidPlan Sync] ✓ Updated confidential owner Bid Plan ({label ?? "active"}) at {bidPlanFilePath}");
                bool esoActive = isEsoRunningOverride != null ? isEsoRunningOverride() : IsEsoRunning();
                if (esoActive)
                {
                    log?.Invoke("New Fissal Bid Plan synced — type /reloadui in ESO (or paste FBP1 code) to activate!");
                }
                return (true, true);
            }
            catch (Exception ex)
            {
                Debug.WriteLine($"[BidPlan Sync] Error updating bid plan: {ex.Message}");
                return (false, false);
            }
        }

        private const string AddonManifestTemplate = @"## Title: |cFF9900Fissal's|r Cogwork Relay |c888888v2.4.4|r
## Author: Echo & Fissal
## Version: 2.4.4
## AddOnVersion: 24400
## APIVersion: 101051 101052
## SavedVariables: FissalRelay_SavedVariables
## OptionalDependsOn: LibHistoire>=1062 LibAddonMenu-2.0>=41 LibCustomMenu TamrielTradeCentre MasterMerchant LibGuildStore AwesomeGuildStore RaffleGold

FissalRelay_Templates.xml
FissalRelay.lua
FissalRelay_UI.lua
FissalRelay_RaffleData.lua
FissalRelay_BidPlan.lua
FissalRelay_RaffleMail.lua
FissalRelay_Console.lua
FissalRelay_MotD.lua
FissalRelay_Audit.lua
FissalRelay_KioskRecon.lua
FissalRelay_KioskCoords3D.lua
FissalRelay_Speedrun.lua
FissalRelay_NavCorridors.lua
FissalRelay_Nav3D.lua
FissalRelay_BidTrail.lua
FissalRelay_Bids.lua
FissalRelay_Ranks.lua
Bindings.xml
";

        // NOTE: This template is a last-resort fallback used only if the embedded
        // resource lookup AND all disk-path searches in GetAddonFileContent() fail.
        // It installs a minimal stub that displays an error in-game so the user
        // knows to reinstall. It deliberately does NOT attempt to replicate the
        // full addon logic, which would quickly become stale and dangerous.
        private const string AddonLuaTemplate = @"--[[ FissalRelay -- EMERGENCY STUB ]]--
-- The full FissalRelay.lua could not be located during installation.
-- Please reinstall the Fissal Relay application to restore the addon.
FissalRelay = FissalRelay or {}
local FR = FissalRelay
FR.name = ""FissalRelay""
FR.version = ""0.0.0-stub""
FR.processors = {}
EVENT_MANAGER:RegisterForEvent(FR.name, EVENT_ADD_ON_LOADED, function(_, name)
    if name ~= FR.name then return end
    EVENT_MANAGER:UnregisterForEvent(FR.name, EVENT_ADD_ON_LOADED)
    df(""|cFF0000[FissalRelay]|r STUB LOADED — full addon missing. Please reinstall Fissal Relay."")
end)
";

        private const string AddonUiTemplate = @"--[[ FissalRelay_UI.lua ]]--
FissalRelay = FissalRelay or {}
";
    }
}
