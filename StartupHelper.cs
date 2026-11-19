using Microsoft.Win32;
using System;

namespace RedfurSync
{
    internal static class StartupHelper
    {
        private const string AppName      = "FissalCogworkCourier";
        private const string RegistryPath = @"SOFTWARE\Microsoft\Windows\CurrentVersion\Run";

        public static void SetStartup(bool enable)
        {
            var exePath = Environment.ProcessPath ?? AppContext.BaseDirectory;
            SetStartupForPath(exePath, enable);
        }

        public static void SetStartupForPath(string exePath, bool enable)
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RegistryPath, writable: true);
                if (key == null) return;

                if (enable && !string.IsNullOrWhiteSpace(exePath))
                {
                    key.SetValue(AppName, $"\"{exePath}\" --startup");
                }
                else
                {
                    key.DeleteValue(AppName, throwOnMissingValue: false);
                }

                // Clean up any stale legacy run keys
                key.DeleteValue("ESOSyncClient", throwOnMissingValue: false);
                key.DeleteValue("RedfurSync", throwOnMissingValue: false);
            }
            catch (Exception ex)
            {
                Console.WriteLine($"[Fissal] Could not update startup registry: {ex.Message}");
            }
        }

        public static bool IsStartupEnabled()
        {
            try
            {
                using var readKey = Registry.CurrentUser.OpenSubKey(RegistryPath, writable: false);
                if (readKey == null) return false;

                var val = readKey.GetValue(AppName) as string;
                return !string.IsNullOrWhiteSpace(val);
            }
            catch
            {
                return false;
            }
        }

        /// <summary>
        /// Explicitly repairs the HKCU Run entry to point to the confirmed target executable
        /// if startup is already enabled (never called as a side effect of IsStartupEnabled).
        /// </summary>
        public static void RepairStartupPathIfEnabled(string targetExePath)
        {
            if (string.IsNullOrWhiteSpace(targetExePath)) return;
            try
            {
                using var readKey = Registry.CurrentUser.OpenSubKey(RegistryPath, writable: false);
                var val = readKey?.GetValue(AppName) as string;
                if (string.IsNullOrWhiteSpace(val)) return;

                string expected = $"\"{targetExePath}\" --startup";
                if (!string.Equals(val, expected, StringComparison.OrdinalIgnoreCase))
                {
                    using var writeKey = Registry.CurrentUser.OpenSubKey(RegistryPath, writable: true);
                    writeKey?.SetValue(AppName, expected);
                }
            }
            catch { }
        }
    }
}
