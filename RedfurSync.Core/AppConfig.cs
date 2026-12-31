using System;
using System.Collections.Generic;
using System.IO;
using System.Reflection;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace RedfurSync
{
    [Obfuscation(Exclude = true, ApplyToMembers = true)]
    public class AppConfig
    {
        // Network variables
        [JsonPropertyName("ServerUrl")]
        public string ServerUrl { get; set; } = "https://redfur.ech-o.net";

        [JsonPropertyName("UpdateUrl")]
        public string UpdateUrl { get; set; } = "https://redfur.ech-o.net/api/relay/v1/update-manifest";

        [JsonIgnore]
        public string DeviceToken { get; set; } = string.Empty;

        [JsonPropertyName("DeviceTokenProtected")]
        public string DeviceTokenProtected
        {
            get
            {
                if (string.IsNullOrWhiteSpace(DeviceToken)) return string.Empty;
                // DPAPI is Windows-only; the relay only ships on Windows, so fail closed elsewhere.
                if (!OperatingSystem.IsWindows()) return string.Empty;
                try
                {
                    var encrypted = System.Security.Cryptography.ProtectedData.Protect(
                        System.Text.Encoding.UTF8.GetBytes(DeviceToken),
                        optionalEntropy: null,
                        System.Security.Cryptography.DataProtectionScope.CurrentUser);
                    return Convert.ToBase64String(encrypted);
                }
                catch (Exception ex)
                {
                    System.Diagnostics.Debug.WriteLine($"[Fissal] DPAPI protect failed: {ex.Message}");
                    // fail-closed: prompt re-pair
                    return string.Empty;
                }
            }
            set
            {
                if (string.IsNullOrWhiteSpace(value)) { DeviceToken = string.Empty; return; }
                if (!OperatingSystem.IsWindows()) { DeviceToken = string.Empty; return; }
                try
                {
                    var decrypted = System.Security.Cryptography.ProtectedData.Unprotect(
                        Convert.FromBase64String(value),
                        optionalEntropy: null,
                        System.Security.Cryptography.DataProtectionScope.CurrentUser);
                    DeviceToken = System.Text.Encoding.UTF8.GetString(decrypted);
                }
                catch (Exception ex)
                {
                    System.Diagnostics.Debug.WriteLine($"[Fissal] DPAPI unprotect failed: {ex.Message}");
                    // fail-closed: prompt re-pair
                    DeviceToken = string.Empty;
                }
            }
        }

        [JsonPropertyName("InstallId")]
        public string InstallId { get; set; } = Guid.NewGuid().ToString("N");

        [JsonIgnore]
        public bool IsAnonymousToken => !string.IsNullOrWhiteSpace(DeviceToken) && DeviceToken.StartsWith("rfr_anon_", StringComparison.OrdinalIgnoreCase);

        [JsonIgnore]
        public bool IsVerifiedPaired => !string.IsNullOrWhiteSpace(DeviceToken) && !IsAnonymousToken;

        // Transient in-memory pairing code — never persisted to config.json in plaintext.
        [JsonIgnore]
        public string PairingCode { get; set; } = string.Empty;

        [JsonPropertyName("DisplayName")]
        public string DisplayName { get; set; } = "Redfur Trader";

        [JsonPropertyName("Theme")]
        public string Theme { get; set; } = "fissal";

        [JsonPropertyName("CustomEsoLiveDirectory")]
        public string? CustomEsoLiveDirectory { get; set; } = null;

        // Polling and application state behavior variables
        [JsonPropertyName("DebounceMs")]
        public int DebounceMs { get; set; } = 4000;

        [JsonPropertyName("MaxLogsKept")]
        public int MaxLogsKept { get; set; } = 8;

        [JsonPropertyName("RunOnStartup")]
        public bool RunOnStartup { get; set; } = true;

        [JsonPropertyName("SilentSync")]
        public bool SilentSync { get; set; } = true;

        [JsonPropertyName("SyncMasterMerchantFiles")]
        public bool SyncMasterMerchantFiles { get; set; } = false;

        [JsonPropertyName("FissalHarnessEnabled")]
        public bool FissalHarnessEnabled { get; set; } = false;

        [JsonPropertyName("FissalWritePermissions")]
        public bool FissalWritePermissions { get; set; } = false;

        private float _appScale = 1.0f;
        private static volatile float _cachedAppScale = 1.0f;

        /// <summary>
        /// Lock-free cached text scale for GDI+ paint paths (avoids acquiring _fileLock on UI paints).
        /// </summary>
        public static float CachedAppScale => Math.Clamp(_cachedAppScale, 0.75f, 1.75f);

        [JsonPropertyName("AppScale")]
        public float AppScale
        {
            get => _appScale;
            set
            {
                float clamped = float.IsFinite(value) ? Math.Clamp(value, 0.75f, 1.75f) : 1.0f;
                _appScale = clamped;
                if (ReferenceEquals(this, _instance))
                    _cachedAppScale = clamped;
            }
        }

        [JsonPropertyName("CompactMode")]
        public bool CompactMode { get; set; } = false;

        [JsonPropertyName("LastUpdatePrompt")]
        public DateTime LastUpdatePrompt { get; set; } = DateTime.MinValue;

        [JsonPropertyName("LastVerifiedSequence")]
        public long LastVerifiedSequence { get; set; } = 0;

        [JsonPropertyName("RevokedKeyIds")]
        public List<string> RevokedKeyIds { get; set; } = new();

        [JsonPropertyName("ExtraTrustedKeysB64")]
        public List<string> ExtraTrustedKeysB64 { get; set; } = new();

        [JsonPropertyName("QuarantinedSequences")]
        public List<long> QuarantinedSequences { get; set; } = new();

        [JsonPropertyName("SyncedFileHashes")]
        public Dictionary<string, string> SyncedFileHashes { get; set; } = new(StringComparer.OrdinalIgnoreCase);

        [JsonIgnore]
        public FidelityMode VisualFidelity { get; set; } = FidelityMode.Medium;

        [JsonPropertyName("VisualFidelity")]
        public int VisualFidelityInt
        {
            get => (int)VisualFidelity;
            set
            {
                if (Enum.IsDefined(typeof(FidelityMode), value))
                    VisualFidelity = (FidelityMode)value;
                else
                    VisualFidelity = FidelityMode.Medium;
            }
        }

        private static readonly JsonSerializerOptions _opts = new()
        {
            WriteIndented = true,
            PropertyNameCaseInsensitive = true,
            IncludeFields = true
        };

        public static string ConfigDirectory { get; } = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
            "FissalCogworkCourier");

        public static string? OverrideConfigPath { get; set; }

        public static string ConfigPath => OverrideConfigPath ?? Path.Combine(ConfigDirectory, "config.json");

        [JsonIgnore]
        public string? StoragePath { get; set; }

        private static AppConfig? _instance;
        private static readonly object _fileLock = new();

        /// <summary>Set by the UI host so config faults surface as a dialog; falls back to stderr in tests/headless.</summary>
        public static Action<string, string>? FaultReporter { get; set; }

        /// <summary>Fired when live settings (such as VisualFidelity, AppScale, or preferences) change.</summary>
        public static event Action? SettingsChanged;

        public static void NotifySettingsChanged()
        {
            try { SettingsChanged?.Invoke(); } catch { }
        }

        private static void ReportFault(string title, string message)
        {
            var reporter = FaultReporter;
            if (reporter is not null)
            {
                try { reporter(title, message); return; } catch { }
            }
            Console.Error.WriteLine($"[Fissal] {title}: {message}");
        }

        /// <summary>Execute a mutation against this config synchronized with file serialization.</summary>
        public void WithLock(Action<AppConfig> action)
        {
            lock (_fileLock)
            {
                action(this);
            }
        }

        /// <summary>Execute a read against this config synchronized with file serialization.</summary>
        public T WithLock<T>(Func<AppConfig, T> func)
        {
            lock (_fileLock)
            {
                return func(this);
            }
        }

        // ── A singular, unified mind ──
        public static AppConfig Instance
        {
            get
            {
                (string Title, string Message)? deferredFault = null;
                AppConfig result;
                lock (_fileLock)
                {
                    if (_instance == null)
                    {
                        (_instance, deferredFault) = LoadLocked();
                        _cachedAppScale = _instance.AppScale;
                    }
                    result = _instance;
                }
                if (deferredFault.HasValue)
                    ReportFault(deferredFault.Value.Title, deferredFault.Value.Message);
                return result;
            }
        }

        internal static void ResetInstanceForTesting()
        {
            lock (_fileLock)
            {
                _instance = null;
                _cachedAppScale = 1.0f;
            }
        }

        private static string ReadAllTextWithRetry(string path)
        {
            const int maxAttempts = 3;
            int delayMs = 50;
            for (int attempt = 1; ; attempt++)
            {
                try
                {
                    return File.ReadAllText(path);
                }
                catch (IOException) when (attempt < maxAttempts)
                {
                    System.Threading.Thread.Sleep(delayMs);
                    delayMs *= 3;
                }
            }
        }

        private static (AppConfig Config, (string Title, string Message)? Fault) LoadLocked()
            => LoadFromPathLocked(ConfigPath);

        internal static (AppConfig Config, (string Title, string Message)? Fault) LoadFromPathLocked(string path)
        {
            var dir = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            if (!File.Exists(path))
            {
                var d = new AppConfig();
                var saveFault = SaveInternal(d, path);
                return (d, saveFault);
            }

            string json;
            try
            {
                json = ReadAllTextWithRetry(path);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                // Transient lock or permission fault: NEVER overwrite config.json with a blank default!
                return (new AppConfig(), ("Load Error", $"Fissal could not read memory (existing config preserved on disk):\n\n{ex.Message}"));
            }

            try
            {
                if (string.IsNullOrWhiteSpace(json) || json.Trim() == "{}")
                {
                    var d = new AppConfig();
                    var saveFault = SaveInternal(d, path);
                    return (d, saveFault);
                }

                var config = JsonSerializer.Deserialize<AppConfig>(json, _opts) ?? new AppConfig();
                bool dirty = config.NormalizeValues();

                // Strip legacy plaintext ApiKey or PairingCode if present in an older config file
                if (!dirty && (json.Contains("\"ApiKey\"", StringComparison.OrdinalIgnoreCase)
                    || json.Contains("\"PairingCode\"", StringComparison.OrdinalIgnoreCase)))
                {
                    dirty = true;
                }

                (string Title, string Message)? saveFaultAfterLoad = null;
                if (dirty)
                {
                    saveFaultAfterLoad = SaveInternal(config, path);
                }

                return (config, saveFaultAfterLoad);
            }
            catch (JsonException ex)
            {
                try
                {
                    if (File.Exists(path))
                    {
                        File.Copy(path, path + ".corrupted.bak", true);
                    }
                }
                catch { }

                var d = new AppConfig();
                SaveInternal(d, path);
                return (d, ("Load Error", $"Fissal's memory clouded (corrupt JSON backed up to .corrupted.bak):\n\n{ex.Message}"));
            }
            catch (Exception ex)
            {
                // Non-JSON unexpected failure: preserve on-disk file instead of clobbering it
                return (new AppConfig(), ("Load Error", $"Fissal's memory clouded (existing config preserved):\n\n{ex.Message}"));
            }
        }

        /// <summary>
        /// Normalizes out-of-range values, nulls, and legacy URLs. Returns true if any value changed.
        /// </summary>
        public bool NormalizeValues()
        {
            bool changed = false;

            if (string.IsNullOrWhiteSpace(InstallId))
            {
                InstallId = Guid.NewGuid().ToString("N");
                changed = true;
            }

            if (string.IsNullOrWhiteSpace(ServerUrl))
            {
                ServerUrl = "https://redfur.ech-o.net";
                changed = true;
            }
            else if (ServerUrl.StartsWith("http://redfur.ech-o.net", StringComparison.OrdinalIgnoreCase))
            {
                ServerUrl = "https://" + ServerUrl.Substring("http://".Length);
                changed = true;
            }

            var normalizedUpdate = NormalizeUpdateUrl(UpdateUrl);
            if (!string.Equals(UpdateUrl, normalizedUpdate, StringComparison.Ordinal))
            {
                UpdateUrl = normalizedUpdate;
                changed = true;
            }

            int clampedDebounce = Math.Clamp(DebounceMs, 500, 60000);
            if (DebounceMs != clampedDebounce)
            {
                DebounceMs = clampedDebounce;
                changed = true;
            }

            int clampedLogs = Math.Clamp(MaxLogsKept, 1, 100);
            if (MaxLogsKept != clampedLogs)
            {
                MaxLogsKept = clampedLogs;
                changed = true;
            }

            float clampedScale = float.IsFinite(_appScale) ? Math.Clamp(_appScale, 0.75f, 1.75f) : 1.0f;
            if (Math.Abs(_appScale - clampedScale) > 0.0001f || !float.IsFinite(_appScale))
            {
                _appScale = clampedScale;
                changed = true;
            }

            if (RevokedKeyIds == null) { RevokedKeyIds = new(); changed = true; }
            if (ExtraTrustedKeysB64 == null) { ExtraTrustedKeysB64 = new(); changed = true; }
            if (QuarantinedSequences == null) { QuarantinedSequences = new(); changed = true; }
            if (SyncedFileHashes == null) { SyncedFileHashes = new(StringComparer.OrdinalIgnoreCase); changed = true; }

            return changed;
        }

        internal string? ResolveStoragePath()
        {
            lock (_fileLock)
            {
                return StoragePath ?? OverrideConfigPath ?? (ReferenceEquals(this, _instance) ? ConfigPath : null);
            }
        }

        public bool Save()
        {
            (string Title, string Message)? fault;
            lock (_fileLock)
            {
                string? targetPath = StoragePath ?? OverrideConfigPath ?? (ReferenceEquals(this, _instance) ? ConfigPath : null);
                if (string.IsNullOrWhiteSpace(targetPath)) return true; // safe no-op for detached/unit test instances
                if (ReferenceEquals(this, _instance))
                    _cachedAppScale = _appScale;
                fault = SaveInternal(this, targetPath);
            }
            if (fault.HasValue)
            {
                ReportFault(fault.Value.Title, fault.Value.Message);
                return false;
            }
            return true;
        }

        public void SaveOrThrow()
        {
            lock (_fileLock)
            {
                string? targetPath = StoragePath ?? OverrideConfigPath ?? (ReferenceEquals(this, _instance) ? ConfigPath : null);
                if (string.IsNullOrWhiteSpace(targetPath))
                    throw new InvalidOperationException("Configuration storage path is not set.");
                if (ReferenceEquals(this, _instance))
                    _cachedAppScale = _appScale;
                WriteAtomic(this, targetPath);
            }
        }

        private static (string Title, string Message)? SaveInternal(AppConfig cfg, string targetPath)
        {
            try
            {
                WriteAtomic(cfg, targetPath);
                return null;
            }
            catch (Exception ex)
            {
                return ("Save Error", $"Fissal's claws slipped while writing memory:\n\n{ex.Message}");
            }
        }

        private static void WriteAtomic(AppConfig cfg, string targetPath)
        {
            var dir = Path.GetDirectoryName(targetPath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            string json = JsonSerializer.Serialize(cfg, _opts);
            string tempPath = targetPath + $".{Guid.NewGuid():N}.tmp";
            try
            {
                File.WriteAllText(tempPath, json);
                File.Move(tempPath, targetPath, overwrite: true);
            }
            catch
            {
                try { if (File.Exists(tempPath)) File.Delete(tempPath); } catch { }
                throw;
            }
        }

        public static string NormalizeUpdateUrl(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw))
                return "https://redfur.ech-o.net/api/relay/v1/update-manifest";

            var trimmed = raw.Trim();
            if (trimmed.StartsWith("http://redfur.ech-o.net", StringComparison.OrdinalIgnoreCase))
                trimmed = "https://" + trimmed.Substring("http://".Length);

            if (Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)
                && uri.Host.Equals("redfur.ech-o.net", StringComparison.OrdinalIgnoreCase)
                && uri.AbsolutePath.TrimEnd('/').Equals("/update/check", StringComparison.OrdinalIgnoreCase))
            {
                return "https://redfur.ech-o.net/api/relay/v1/update-manifest";
            }

            return trimmed;
        }

        public bool IsConfigured()
        {
            string serverUrl;
            string updateUrl;
            lock (_fileLock)
            {
                if (!string.IsNullOrWhiteSpace(ServerUrl) && ServerUrl.StartsWith("http://redfur.ech-o.net", StringComparison.OrdinalIgnoreCase))
                    ServerUrl = "https://" + ServerUrl.Substring("http://".Length);
                if (!string.IsNullOrWhiteSpace(UpdateUrl))
                    UpdateUrl = NormalizeUpdateUrl(UpdateUrl);
                serverUrl = ServerUrl;
                updateUrl = UpdateUrl;
            }

            if (!IsSecureEndpoint(serverUrl))
                return false;

            return string.IsNullOrWhiteSpace(updateUrl) || IsSecureEndpoint(updateUrl);
        }

        public static bool IsSecureEndpoint(string value)
        {
            if (!Uri.TryCreate(value, UriKind.Absolute, out var uri))
                return false;

            if (uri.Scheme.Equals(Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase))
                return string.IsNullOrEmpty(uri.UserInfo);

            return uri.Scheme.Equals(Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase)
                && uri.IsLoopback
                && string.IsNullOrEmpty(uri.UserInfo);
        }
    }
}
