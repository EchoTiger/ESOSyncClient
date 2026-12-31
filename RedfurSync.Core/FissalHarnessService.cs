using System;
using System.Globalization;
using System.IO;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace RedfurSync
{
    public sealed class FissalHarnessService
    {
        private readonly AppConfig _config;
        private readonly Action<bool>? _setStartup;
        private readonly Func<string, Task<bool>>? _propagateDisplayNameAsync;

        public FissalHarnessService(
            AppConfig config,
            Action<bool>? setStartup = null,
            Func<string, Task<bool>>? propagateDisplayNameAsync = null)
        {
            _config = config ?? throw new ArgumentNullException(nameof(config));
            _setStartup = setStartup;
            _propagateDisplayNameAsync = propagateDisplayNameAsync;
        }

        public string DescribePermissions(bool writeEnabled)
        {
            return writeEnabled
                ? "Write access: Relay settings only (display name, startup, debounce, log retention, scale, and visual fidelity). Every change is validated, backed up, and restored if saving fails. ESO files and arbitrary paths remain read-only."
                : "Read access: Relay status, recognized ESO file names, sizes, timestamps, and recent sync errors. File contents and arbitrary paths are never shared.";
        }

        public string GetCommandContract()
        {
            return "If a local settings change is needed, append exactly one line in this format: "
                + "<fissal-action>{\"action\":\"set_setting\",\"setting\":\"DebounceMs\",\"value\":\"5000\",\"reason\":\"brief reason\"}</fissal-action>. "
                + "Allowed settings: DisplayName, RunOnStartup, SilentSync, DebounceMs, MaxLogsKept, AppScale, VisualFidelity. "
                + "Do not claim the change succeeded; the Relay executes, validates, and reports the result locally.";
        }

        public static (bool valid, string setting, string value, string reason) TryDescribeAction(string actionJson)
        {
            try
            {
                using var document = JsonDocument.Parse(actionJson);
                var root = document.RootElement;
                if (!root.TryGetProperty("action", out var action)
                    || !string.Equals(action.GetString(), "set_setting", StringComparison.OrdinalIgnoreCase))
                    return (false, string.Empty, string.Empty, string.Empty);

                var setting = root.TryGetProperty("setting", out var settingValue) ? settingValue.GetString() ?? string.Empty : string.Empty;
                var value = root.TryGetProperty("value", out var valueElement) ? valueElement.ToString() : string.Empty;
                var reason = root.TryGetProperty("reason", out var reasonElement) ? reasonElement.GetString() ?? string.Empty : string.Empty;
                return (!string.IsNullOrWhiteSpace(setting), setting, value, reason);
            }
            catch
            {
                return (false, string.Empty, string.Empty, string.Empty);
            }
        }

        public string GetCurrentSettingValue(string setting)
        {
            return _config.WithLock(cfg => setting.ToLowerInvariant() switch
            {
                "displayname" => cfg.DisplayName,
                "runonstartup" => cfg.RunOnStartup.ToString(),
                "silentsync" => cfg.SilentSync.ToString(),
                "debouncems" => cfg.DebounceMs.ToString(CultureInfo.InvariantCulture),
                "maxlogskept" => cfg.MaxLogsKept.ToString(CultureInfo.InvariantCulture),
                "appscale" => cfg.AppScale.ToString(CultureInfo.InvariantCulture),
                "visualfidelity" => cfg.VisualFidelity.ToString(),
                _ => "(unsupported)"
            });
        }

        public (bool ok, string message) Execute(string actionJson)
        {
            var (ok, message, _, _) = ExecuteCore(actionJson);
            return (ok, message);
        }

        public async Task<(bool ok, string message)> ExecuteAsync(string actionJson, CancellationToken cancellationToken = default)
        {
            var (ok, message, appliedSetting, appliedValue) = ExecuteCore(actionJson);
            if (!ok) return (false, message);

            if (string.Equals(appliedSetting, "displayname", StringComparison.OrdinalIgnoreCase)
                && !string.IsNullOrWhiteSpace(appliedValue)
                && _propagateDisplayNameAsync != null)
            {
                try
                {
                    cancellationToken.ThrowIfCancellationRequested();
                    bool synced = await _propagateDisplayNameAsync(appliedValue).ConfigureAwait(false);
                    if (!synced)
                    {
                        return (true, message + " (Saved locally; server device label sync will retry on next connection.)");
                    }
                }
                catch (OperationCanceledException)
                {
                    return (true, message + " (Saved locally; server device label sync cancelled.)");
                }
                catch (Exception ex)
                {
                    return (true, message + $" (Saved locally; server device label sync skipped: {ex.Message})");
                }
            }

            return (true, message);
        }

        private (bool ok, string message, string? setting, string? normalizedValue) ExecuteCore(string actionJson)
        {
            string? configPath = _config.ResolveStoragePath();
            string? backupPath = null;
            string? setting = null;
            string? previousValue = null;
            string? appliedValue = null;
            bool startupToggled = false;
            bool previousStartup = false;

            try
            {
                using var document = JsonDocument.Parse(actionJson);
                var root = document.RootElement;
                if (!root.TryGetProperty("action", out var action)
                    || !string.Equals(action.GetString(), "set_setting", StringComparison.OrdinalIgnoreCase))
                    return (false, "The requested local action is not supported.", null, null);

                setting = root.TryGetProperty("setting", out var settingValue) ? settingValue.GetString() : null;
                var value = root.TryGetProperty("value", out var valueElement) ? valueElement.ToString() : null;
                if (string.IsNullOrWhiteSpace(setting) || value == null)
                    return (false, "The local action did not include a setting and value.", null, null);

                if (!string.IsNullOrWhiteSpace(configPath))
                    backupPath = BackupConfiguration(configPath);

                (previousValue, appliedValue, startupToggled, previousStartup) = _config.WithLock(cfg =>
                    ApplySettingLocked(cfg, setting, value, isRollback: false));

                if (startupToggled && _setStartup != null)
                {
                    _setStartup(bool.Parse(appliedValue));
                }

                if (!_config.Save())
                {
                    throw new IOException("Configuration persistence returned failure.");
                }

                if (!string.IsNullOrWhiteSpace(configPath))
                {
                    ValidateSavedConfiguration(configPath);
                }

                CleanupBackup(backupPath);
                AppConfig.NotifySettingsChanged();
                return (true, $"Updated {setting} from {previousValue} to {appliedValue}. Configuration validated and saved.", setting, appliedValue);
            }
            catch (Exception ex)
            {
                if (!string.IsNullOrWhiteSpace(backupPath) && !string.IsNullOrWhiteSpace(configPath))
                    RestoreConfiguration(backupPath, configPath);

                if (!string.IsNullOrWhiteSpace(setting) && previousValue != null)
                {
                    try
                    {
                        _config.WithLock(cfg => ApplySettingLocked(cfg, setting, previousValue, isRollback: true));
                        if (startupToggled && _setStartup != null)
                        {
                            _setStartup(previousStartup);
                        }
                    }
                    catch { }
                }

                CleanupBackup(backupPath);
                return (false, $"The change was rejected and the previous configuration was restored: {ex.Message}", null, null);
            }
        }

        private static (string previousValue, string appliedValue, bool startupToggled, bool previousStartup) ApplySettingLocked(
            AppConfig cfg,
            string setting,
            string value,
            bool isRollback)
        {
            switch (setting.ToLowerInvariant())
            {
                case "displayname":
                {
                    // Block reserved staff labels via harness unless rolling back to an already-set value
                    bool allowReserved = isRollback || string.Equals(value.Trim(), cfg.DisplayName, StringComparison.OrdinalIgnoreCase);
                    var normalized = UploadService.NormalizeLabel(value, allowReserved)
                        ?? throw new InvalidOperationException("Display name is reserved or contains unsupported characters.");
                    var previousName = cfg.DisplayName;
                    cfg.DisplayName = normalized;
                    return (previousName, normalized, false, false);
                }
                case "runonstartup":
                {
                    var previousStartup = cfg.RunOnStartup;
                    bool nextStartup = ParseBool(value);
                    cfg.RunOnStartup = nextStartup;
                    return (previousStartup.ToString(), nextStartup.ToString(), true, previousStartup);
                }
                case "silentsync":
                {
                    var previousSilent = cfg.SilentSync;
                    bool nextSilent = ParseBool(value);
                    cfg.SilentSync = nextSilent;
                    return (previousSilent.ToString(), nextSilent.ToString(), false, false);
                }
                case "debouncems":
                {
                    var previousDebounce = cfg.DebounceMs;
                    int nextDebounce = ParseInt(value, 500, 60000, "DebounceMs");
                    cfg.DebounceMs = nextDebounce;
                    return (previousDebounce.ToString(CultureInfo.InvariantCulture), nextDebounce.ToString(CultureInfo.InvariantCulture), false, false);
                }
                case "maxlogskept":
                {
                    var previousLogs = cfg.MaxLogsKept;
                    int nextLogs = ParseInt(value, 1, 100, "MaxLogsKept");
                    cfg.MaxLogsKept = nextLogs;
                    return (previousLogs.ToString(CultureInfo.InvariantCulture), nextLogs.ToString(CultureInfo.InvariantCulture), false, false);
                }
                case "appscale":
                {
                    var previousScale = cfg.AppScale;
                    if (!float.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out var scale)
                        || !float.IsFinite(scale)
                        || scale < 0.75f
                        || scale > 1.75f)
                        throw new InvalidOperationException("AppScale must be between 0.75 and 1.75.");
                    cfg.AppScale = scale;
                    return (previousScale.ToString(CultureInfo.InvariantCulture), scale.ToString(CultureInfo.InvariantCulture), false, false);
                }
                case "visualfidelity":
                {
                    var previousFidelity = cfg.VisualFidelity;
                    if (!Enum.TryParse<FidelityMode>(value, true, out var fidelity) || !Enum.IsDefined(typeof(FidelityMode), fidelity))
                        throw new InvalidOperationException("VisualFidelity must be Low, Medium, or High.");
                    cfg.VisualFidelity = fidelity;
                    return (previousFidelity.ToString(), fidelity.ToString(), false, false);
                }
                default:
                    throw new InvalidOperationException($"{setting} is outside the Relay settings sandbox.");
            }
        }

        private static bool ParseBool(string value)
        {
            if (bool.TryParse(value, out var parsed)) return parsed;
            throw new InvalidOperationException("The value must be true or false.");
        }

        private static int ParseInt(string value, int minimum, int maximum, string setting)
        {
            if (int.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsed)
                && parsed >= minimum && parsed <= maximum) return parsed;
            throw new InvalidOperationException($"{setting} must be between {minimum} and {maximum}.");
        }

        private static string BackupConfiguration(string configPath)
        {
            var dir = Path.GetDirectoryName(configPath) ?? AppConfig.ConfigDirectory;
            Directory.CreateDirectory(dir);
            var backupPath = Path.Combine(dir, $"config.fissal-recovery.{Guid.NewGuid():N}.json");
            if (File.Exists(configPath)) File.Copy(configPath, backupPath, true);
            return backupPath;
        }

        private static void ValidateSavedConfiguration(string configPath)
        {
            using var document = JsonDocument.Parse(File.ReadAllText(configPath));
            if (document.RootElement.ValueKind != JsonValueKind.Object)
                throw new InvalidOperationException("Saved configuration did not pass validation.");
        }

        private static void RestoreConfiguration(string backupPath, string configPath)
        {
            try
            {
                if (File.Exists(backupPath)) File.Copy(backupPath, configPath, true);
            }
            catch
            {
            }
        }

        private static void CleanupBackup(string? backupPath)
        {
            if (string.IsNullOrWhiteSpace(backupPath)) return;
            try
            {
                if (File.Exists(backupPath)) File.Delete(backupPath);
            }
            catch { }
        }
    }
}
