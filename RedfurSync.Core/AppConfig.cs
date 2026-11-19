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
        public string ServerUrl    { get; set; } = "https://redfur.ech-o.net/upload";
        
        [JsonPropertyName("UpdateUrl")]
        public string UpdateUrl    { get; set; } = "https://redfur.ech-o.net/api/relay/v1/update-manifest";
        
        [JsonPropertyName("ApiKey")]
        public string ApiKey       { get; set; } = string.Empty;

        [JsonIgnore]
        public string DeviceToken  { get; set; } = string.Empty;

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
        public string InstallId    { get; set; } = Guid.NewGuid().ToString("N");

        [JsonIgnore]
        public bool IsAnonymousToken => !string.IsNullOrWhiteSpace(DeviceToken) && DeviceToken.StartsWith("rfr_anon_", StringComparison.OrdinalIgnoreCase);

        [JsonPropertyName("PairingCode")]
        public string PairingCode  { get; set; } = string.Empty;
        
        [JsonPropertyName("DisplayName")]
        public string DisplayName  { get; set; } = "Redfur Trader";

        [JsonPropertyName("Theme")]
        public string Theme { get; set; } = "fissal";

        [JsonPropertyName("CustomEsoLiveDirectory")]
        public string? CustomEsoLiveDirectory { get; set; } = null;
        
        // Polling and application state behavior variables
        [JsonPropertyName("DebounceMs")]
        public int    DebounceMs   { get; set; } = 4000;
        
        [JsonPropertyName("MaxLogsKept")]
        public int    MaxLogsKept  { get; set; } = 8;
        
        [JsonPropertyName("RunOnStartup")]
        public bool   RunOnStartup { get; set; } = true;

        [JsonPropertyName("SilentSync")]
        public bool   SilentSync   { get; set; } = true;

        [JsonPropertyName("SyncMasterMerchantFiles")]
        public bool   SyncMasterMerchantFiles { get; set; } = false;

        [JsonPropertyName("FissalHarnessEnabled")]
        public bool FissalHarnessEnabled { get; set; } = false;

        [JsonPropertyName("FissalWritePermissions")]
        public bool FissalWritePermissions { get; set; } = false;
        
        [JsonPropertyName("AppScale")]
        public float  AppScale { get; set; } = 1.0f;

        [JsonPropertyName("CompactMode")]
        public bool   CompactMode { get; set; } = false;
        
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
                if (Enum.IsDefined(typeof(FidelityMode), value) && value != 0)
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
        private static readonly object _fileLock = new object();

        /// Set by the UI host so config faults surface as a dialog; falls back to stderr in tests/headless.
        public static Action<string, string>? FaultReporter { get; set; }

        private static void ReportFault(string title, string message)
        {
            var reporter = FaultReporter;
            if (reporter is not null)
            {
                try { reporter(title, message); return; } catch { }
            }
            Console.Error.WriteLine($"[Fissal] {title}: {message}");
        }

        // ── A singular, unified mind ──
        public static AppConfig Instance 
        {
            get 
            {
                lock (_fileLock) 
                {
                    if (_instance == null) _instance = LoadLocked();
                    return _instance;
                }
            }
        }

        private static AppConfig LoadLocked()
        {
            var path = ConfigPath;
            var dir = Path.GetDirectoryName(path);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            if (!File.Exists(path)) 
            { 
                var d = new AppConfig(); 
                SaveInternal(d, path); 
                return d; 
            }
            
            try 
            { 
                string json = File.ReadAllText(path);
                if (string.IsNullOrWhiteSpace(json) || json.Trim() == "{}")
                {
                    var d = new AppConfig();
                    SaveInternal(d, path);
                    return d; 
                }
                var config = JsonSerializer.Deserialize<AppConfig>(json, _opts) ?? new AppConfig();
                if (string.IsNullOrWhiteSpace(config.InstallId))
                    config.InstallId = Guid.NewGuid().ToString("N");
                if (string.IsNullOrWhiteSpace(config.ServerUrl))
                    config.ServerUrl = "https://redfur.ech-o.net/upload";
                else if (config.ServerUrl.StartsWith("http://redfur.ech-o.net", StringComparison.OrdinalIgnoreCase))
                    config.ServerUrl = "https://" + config.ServerUrl.Substring("http://".Length);

                config.UpdateUrl = NormalizeUpdateUrl(config.UpdateUrl);
                
                // Immediately re-save so defaults are stamped
                SaveInternal(config, path);
                
                return config;
            }
            catch (Exception ex)
            { 
                ReportFault("Load Error", $"Fissal's memory clouded:\n\n{ex.Message}\n\n{ex.StackTrace}");
                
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
                return d; 
            }
        }

        public void Save()
        {
            string? targetPath = StoragePath ?? OverrideConfigPath ?? (this == _instance ? ConfigPath : null);
            if (string.IsNullOrWhiteSpace(targetPath)) return; // safe no-op for detached/unit test instances!
            lock (_fileLock)
            {
                SaveInternal(this, targetPath);
            }
        }

        private static void SaveInternal(AppConfig cfg, string targetPath)
        {
            try 
            {
                var dir = Path.GetDirectoryName(targetPath);
                if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                string json = JsonSerializer.Serialize(cfg, _opts);
                string tempPath = targetPath + ".tmp";
                File.WriteAllText(tempPath, json);
                File.Move(tempPath, targetPath, true);
            }
            catch (Exception ex)
            { 
                ReportFault("Save Error", $"Fissal's claws slipped while writing memory:\n\n{ex.Message}\n\n{ex.StackTrace}");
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
            if (!string.IsNullOrWhiteSpace(ServerUrl) && ServerUrl.StartsWith("http://redfur.ech-o.net", StringComparison.OrdinalIgnoreCase))
                ServerUrl = "https://" + ServerUrl.Substring("http://".Length);
            if (!string.IsNullOrWhiteSpace(UpdateUrl))
                UpdateUrl = NormalizeUpdateUrl(UpdateUrl);

            if (!IsSecureEndpoint(ServerUrl))
                return false;

            return string.IsNullOrWhiteSpace(UpdateUrl) || IsSecureEndpoint(UpdateUrl);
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