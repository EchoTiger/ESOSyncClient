using System;

namespace RedfurSync
{
    /// <summary>
    /// Centralized visual fidelity and reduced-motion configuration for the Relay UI.
    /// Lives in RedfurSync.Core (WinForms-free) so tests and core services can inspect or toggle
    /// fidelity without referencing WinForms UI assemblies. The Windows UI host wires
    /// <see cref="ReducedMotionProvider"/> to <c>!SystemInformation.UIEffectsEnabled</c> at startup.
    /// </summary>
    public static class VisualFxConfig
    {
        private static readonly object Sync = new();
        private static FidelityMode _currentMode = FidelityMode.Medium;
        private static int _animIntervalMs = 51;

        /// <summary>
        /// Injected by the Windows UI host at startup (e.g. <c>() =&gt; !SystemInformation.UIEffectsEnabled</c>)
        /// so reduced-motion preferences are honored without coupling Core to WinForms.
        /// </summary>
        public static Func<bool>? ReducedMotionProvider { get; set; }

        /// <summary>
        /// True when the OS or user environment requests reduced motion / disabled UI effects.
        /// </summary>
        public static bool ReducedMotionEnabled
        {
            get
            {
                var provider = ReducedMotionProvider;
                if (provider == null) return false;
                try { return provider(); }
                catch { return false; }
            }
        }

        public static FidelityMode CurrentMode
        {
            get { lock (Sync) return _currentMode; }
        }

        /// <summary>
        /// Effective fidelity accounting for OS reduced-motion preferences.
        /// </summary>
        public static FidelityMode EffectiveMode => ReducedMotionEnabled ? FidelityMode.Low : CurrentMode;

        public static int AnimIntervalMs
        {
            get { lock (Sync) return _animIntervalMs; }
        }

        public static void SetMode(FidelityMode mode)
        {
            if (!Enum.IsDefined(typeof(FidelityMode), mode))
                mode = FidelityMode.Medium;

            lock (Sync)
            {
                _currentMode = mode;

                if (mode == FidelityMode.Low)
                {
                    _animIntervalMs = 68;
                    SetAllLocked(false);
                }
                else if (mode == FidelityMode.High)
                {
                    _animIntervalMs = 45;
                    SetAllLocked(true);
                }
                else
                {
                    _animIntervalMs = 51;
                    FX.ScreenScanlines = false;
                    FX.ScreenVignette = false;
                    FX.ScreenGlassShine = false;
                    FX.ScreenHeavyGlitch = false;
                    FX.BezelShadow = false;
                    FX.EtchedRivets = true;
                    FX.HeaderSocketGlow = true;
                    FX.HeaderGlassGlint = true;
                    FX.HeaderNeonText = true;
                    FX.ButtonGlows = true;
                    FX.BarPulseQueued = true;
                    FX.BarEnergyUpload = true;
                    FX.BarStaticFailed = true;
                    FX.BarCoolGlowDone = false;
                    FX.TextHazyGlitch = false;
                    FX.MarqueeTextAnim = true;
                }
            }
        }

        private static void SetAllLocked(bool state)
        {
            FX.ScreenScanlines = state;
            FX.ScreenVignette = state;
            FX.ScreenGlassShine = state;
            FX.ScreenHeavyGlitch = state;
            FX.BezelShadow = state;
            FX.EtchedRivets = state;
            FX.HeaderSocketGlow = true;
            FX.HeaderGlassGlint = state;
            FX.HeaderNeonText = state;
            FX.ButtonGlows = state;
            FX.BarPulseQueued = state;
            FX.BarEnergyUpload = state;
            FX.BarStaticFailed = state;
            FX.BarCoolGlowDone = state;
            FX.TextHazyGlitch = state;
            FX.MarqueeTextAnim = state;
        }

        public static class FX
        {
            public static volatile bool ScreenScanlines;
            public static volatile bool ScreenVignette;
            public static volatile bool ScreenGlassShine;
            public static volatile bool ScreenHeavyGlitch;
            public static volatile bool BezelShadow;
            public static volatile bool EtchedRivets = true;
            public static volatile bool HeaderSocketGlow = true;
            public static volatile bool HeaderGlassGlint = true;
            public static volatile bool HeaderNeonText = true;
            public static volatile bool ButtonGlows = true;
            public static volatile bool BarPulseQueued = true;
            public static volatile bool BarEnergyUpload = true;
            public static volatile bool BarStaticFailed = true;
            public static volatile bool BarCoolGlowDone;
            public static volatile bool TextHazyGlitch;
            public static volatile bool MarqueeTextAnim = true;
        }
    }
}
