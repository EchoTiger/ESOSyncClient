using System;
using System.Reflection;

namespace RedfurSync
{
    public static class RelayVersion
    {
        private static string? _cachedVersion;

        public static string Current
        {
            get
            {
                if (_cachedVersion != null) return _cachedVersion;

                // Check entry assembly first (RedfurSync.exe), then fallback to Core assembly
                var entry = Assembly.GetEntryAssembly();
                var ver = entry?.GetName().Version;

                if (ver == null || (ver.Major <= 1 && ver.Minor == 0 && ver.Build == 0))
                {
                    ver = typeof(RelayVersion).Assembly.GetName().Version;
                }

                _cachedVersion = ver != null ? $"{ver.Major}.{ver.Minor}.{Math.Max(0, ver.Build)}" : "1.5.0";
                return _cachedVersion;
            }
        }

        public static void ResetCacheForTesting()
        {
            _cachedVersion = null;
        }

        public static Version? TryParseNormalized(string? raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return null;
            var clean = NormalizeVersionString(raw);
            if (!Version.TryParse(clean, out var parsed)) return null;
            // Normalize -1 unset Build/Revision components to 0 so "2.4.1" == "2.4.1.0" and "2.4" == "2.4.0.0"
            return new Version(parsed.Major, parsed.Minor, Math.Max(0, parsed.Build), Math.Max(0, parsed.Revision));
        }

        public static bool IsServerNewer(string? serverVersionStr, string? localVersionStr)
        {
            var serverVer = TryParseNormalized(serverVersionStr);
            var localVer = TryParseNormalized(localVersionStr);
            if (serverVer != null && localVer != null)
            {
                return serverVer > localVer;
            }

            return false;
        }

        public static string NormalizeVersionString(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw)) return "0.0.0";
            var s = raw.Trim().TrimStart('v', 'V');
            int plus = s.IndexOf('+');
            if (plus >= 0) s = s[..plus];
            int dash = s.IndexOf('-');
            if (dash >= 0) s = s[..dash];
            return s.Trim();
        }
    }
}
