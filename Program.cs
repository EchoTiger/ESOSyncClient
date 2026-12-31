using System;
using System.IO;
using System.Threading;
using System.Windows.Forms;

namespace RedfurSync
{
    internal static class Program
    {
        private static Mutex? _mutex;
        private static SynchronizationContext? _uiContext;
        private static volatile bool _uiReady;
        private static int _inThreadException;
        public const string MutexName = "FissalCogworkCourier_SingleInstance";
        public const string WakeEventName = "FissalRelay_ActivateEvent";
        [System.Runtime.InteropServices.DllImport("user32.dll")]
        private static extern bool AllowSetForegroundWindow(int dwProcessId);
        private const int ASFW_ANY = -1;


        [STAThread]
        static void Main(string[] args)
        {
            try { AllowSetForegroundWindow(ASFW_ANY); } catch { }
            TraceLog("Main started. Args: " + string.Join(" ", args));

            // ── DPI & Visual Styles (must precede any WinForms handle or dialog) ──
            // Preload CodePages encoding assembly before any single-file self-update renames RedfurSync.exe on disk
            // (prevents FileNotFoundException in RichTextBox.OnHandleDestroyed during update handover exit).
            try
            {
                System.Text.Encoding.RegisterProvider(System.Text.CodePagesEncodingProvider.Instance);
                _ = System.Text.Encoding.GetEncoding(1252);
            }
            catch { }

            Application.SetHighDpiMode(HighDpiMode.PerMonitorV2);
            FissalTheme.EnableDarkModeSupport();
            VisualFxConfig.ReducedMotionProvider = () => !SystemInformation.UIEffectsEnabled;
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            bool isPostUpdateVerify = false;
            bool startMinimized = false;
            string? cleanupOriginPath = null;
            for (int i = 0; i < args.Length; i++)
            {
                var arg = args[i];
                if (arg.Equals("--post-update-verify", StringComparison.OrdinalIgnoreCase))
                    isPostUpdateVerify = true;
                else if (arg.Equals("--startup", StringComparison.OrdinalIgnoreCase) ||
                         arg.Equals("--minimized", StringComparison.OrdinalIgnoreCase) ||
                         arg.Equals("--tray", StringComparison.OrdinalIgnoreCase))
                    startMinimized = true;
                else if (arg.Equals("--cleanup-origin", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                    cleanupOriginPath = args[++i];
            }

            // ── Post-update verification handshake (verify config & theme before HEALTHY) ──
            if (isPostUpdateVerify)
            {
                TraceLog("Executing post-update verification...");
                try
                {
                    var cfg = AppConfig.Instance;
                    FissalTheme.SetTheme(cfg.Theme);
                    var installDir = Path.GetDirectoryName(Environment.ProcessPath) ?? AppDomain.CurrentDomain.BaseDirectory;
                    var healthyPath = Path.Combine(installDir, "HEALTHY");
                    File.WriteAllText(healthyPath, $"HEALTHY {DateTimeOffset.UtcNow:O}");
                    TraceLog("HEALTHY sentinel written successfully.");
                }
                catch (Exception ex)
                {
                    TraceLog($"Post-update verification failed: {ex.Message}");
                    return;
                }
            }

            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += (_, e) =>
            {
                LogCrash(e.Exception);
                if (Interlocked.Exchange(ref _inThreadException, 1) == 1) return;
                try
                {
                    var msg = "Fissal encountered an unexpected apparatus disturbance:\n\n" +
                        e.Exception.Message + "\n\n" +
                        "A trace has been recorded to crash.log.";
                    try
                    {
                        FissalBox.Show(msg, "Fissal Relay // Disturbance");
                    }
                    catch
                    {
                        MessageBox.Show(msg, "Fissal Relay // Disturbance", MessageBoxButtons.OK, MessageBoxIcon.Error);
                    }
                }
                finally
                {
                    Interlocked.Exchange(ref _inThreadException, 0);
                }
            };
            AppDomain.CurrentDomain.UnhandledException += (_, e) =>
            {
                if (e.ExceptionObject is Exception ex)
                {
                    LogCrash(ex);
                    // Never block background / non-UI threads with MessageBox.Show;
                    // fatal details are written durably to crash.log.
                }
            };

            AppConfig.FaultReporter = ShowFaultSafe;

            _mutex = new Mutex(true, MutexName, out bool isNew);
            bool ownsMutex = isNew;
            TraceLog("Mutex checked. isNew: " + isNew);

            try
            {
                if (!isNew)
                {
                    try { AllowSetForegroundWindow(ASFW_ANY); } catch { }

                    if (!isPostUpdateVerify)
                    {
                        // Try to signal the running instance to wake
                        bool signaled = false;
                        try
                        {
                            if (EventWaitHandle.TryOpenExisting(WakeEventName, out var wakeEvent))
                            {
                                using (wakeEvent) { wakeEvent.Set(); }
                                signaled = true;
                            }
                        }
                        catch { }

                        if (signaled)
                        {
                            return;
                        }
                    }

                    // During --post-update-verify, give the previous instance up to 25s to observe HEALTHY and exit.
                    var mutexWait = isPostUpdateVerify ? TimeSpan.FromSeconds(25) : TimeSpan.FromSeconds(5);
                    TraceLog(isPostUpdateVerify
                        ? "Post-update handover — waiting up to 25s for previous instance to release mutex..."
                        : "Wake event not found — previous instance may be dead. Attempting mutex takeover...");
                    try
                    {
                        bool acquired = _mutex.WaitOne(mutexWait, false);
                        if (!acquired)
                        {
                            TraceLog("Could not acquire mutex. Another instance may still be running.");
                            return;
                        }
                        ownsMutex = true;
                        TraceLog("Mutex acquired — proceeding as primary.");
                    }
                    catch (AbandonedMutexException)
                    {
                        ownsMutex = true;
                        TraceLog("Abandoned mutex recovered. Proceeding as primary.");
                    }
                }

                // ── Crash-during-commit recovery (MUST run ONLY after acquiring single-instance mutex) ──
                if (!isPostUpdateVerify)
                {
                    var installDir = Path.GetDirectoryName(Environment.ProcessPath) ?? AppDomain.CurrentDomain.BaseDirectory;
                    UpdateInstaller.RecoverPendingUpdate(installDir);
                }

                string? exePath = Environment.ProcessPath;

                // ── Self-Relocation into %LOCALAPPDATA%\Programs\FissalRelay ──────────
                if (!isPostUpdateVerify && AddonInstallerService.ShouldRelocate(out var targetExePath, out var esoLiveDir))
                {
                    try
                    {
                        bool hadStartup = StartupHelper.IsStartupEnabled();
                        AddonInstallerService.RelocateSelfAndCreateShortcut(esoLiveDir, targetExePath);

                        if (hadStartup || (AppConfig.Instance.RunOnStartup &&
                            !string.IsNullOrWhiteSpace(AppConfig.Instance.DeviceToken)))
                        {
                            StartupHelper.SetStartupForPath(targetExePath, true);
                        }

                        if (!startMinimized)
                        {
                            string addonNote = !string.IsNullOrWhiteSpace(esoLiveDir)
                                ? "A desktop & Start Menu shortcut 'Fissal Relay' has been forged, and the FissalRelay in-game addon is installed!\n\n"
                                : "A desktop & Start Menu shortcut 'Fissal Relay' has been forged! You can link your ESO folder anytime in the Addon tab.\n\n";

                            FissalBox.Show(
                                "Fissal has anchored our Relay in your local programs chamber:\n\n" +
                                targetExePath + "\n\n" +
                                addonNote +
                                "The downloaded copy will be replaced with a live shortcut so future updates always stick. Launching now...",
                                "Fissal's Cogwork Relocation");
                        }

                        // Release mutex BEFORE spawning relocated instance so child acquires ownership immediately
                        if (ownsMutex)
                        {
                            SafeReleaseMutex();
                            ownsMutex = false;
                        }

                        var psi = new System.Diagnostics.ProcessStartInfo
                        {
                            FileName = targetExePath,
                            UseShellExecute = false,
                            WorkingDirectory = Path.GetDirectoryName(targetExePath)
                        };
                        if (startMinimized)
                            psi.ArgumentList.Add("--startup");
                        if (!string.IsNullOrWhiteSpace(exePath) &&
                            !AddonInstallerService.IsProtectedDevOrSystemPath(exePath, targetExePath))
                        {
                            psi.ArgumentList.Add("--cleanup-origin");
                            psi.ArgumentList.Add(exePath);
                        }
                        System.Diagnostics.Process.Start(psi);
                        return;
                    }
                    catch (Exception ex)
                    {
                        System.Diagnostics.Debug.WriteLine($"[Program] Relocation failed: {ex.Message}");
                        TraceLog($"Relocation FAILED: {ex.Message}\n{ex.StackTrace}");
                        if (!ownsMutex && _mutex != null)
                        {
                            try
                            {
                                ownsMutex = _mutex.WaitOne(TimeSpan.FromSeconds(2), false);
                            }
                            catch (AbandonedMutexException)
                            {
                                ownsMutex = true;
                            }
                            catch { }
                        }
                    }
                }
                else
                {
                    var liveDir = AddonInstallerService.FindEsoLiveDirectory();
                    if (!string.IsNullOrEmpty(exePath))
                    {
                        StartupHelper.RepairStartupPathIfEnabled(exePath);
                        AddonInstallerService.CreateStartMenuShortcut(exePath, onlyIfMissing: true);

                        // Clean up the relocated source executable (e.g. Downloads\RedfurSync.exe) and leave a live shortcut
                        if (!string.IsNullOrWhiteSpace(cleanupOriginPath))
                        {
                            try
                            {
                                bool cleaned = AddonInstallerService.CleanupRelocatedOriginAndLeaveShortcut(cleanupOriginPath, exePath, liveDir);
                                if (cleaned) TraceLog($"Replaced relocated origin with shortcut: {cleanupOriginPath}");
                            }
                            catch { }
                        }

                        // Proactively sweep strictly-older stale copies (e.g. pre-v1.9.12 copies in Desktop/Downloads/ESO Client)
                        try
                        {
                            int swept = AddonInstallerService.SweepLegacyStaleCopies(exePath, liveDir);
                            if (swept > 0) TraceLog($"Swept {swept} stale legacy RedfurSync copy(ies) and left live shortcut(s).");
                        }
                        catch { }

                        // Seamlessly auto-apply any SHA-256-verified Update.tmp left ready from a previous session
                        if (!isPostUpdateVerify && TryApplyStagedUpdateOnStartup(exePath, startMinimized))
                        {
                            return;
                        }
                    }

                    if (!string.IsNullOrWhiteSpace(liveDir))
                    {
                        try
                        {
                            var status = AddonInstallerService.CheckAddonInstallStatus(liveDir);
                            if (status.NeedsUpdate)
                            {
                                AddonInstallerService.InstallAddonFiles(liveDir);
                            }
                        }
                        catch { }
                    }
                }

                if (isPostUpdateVerify)
                {
                    _ = System.Threading.Tasks.Task.Run(async () =>
                    {
                        try
                        {
                            using var svc = new UploadService(AppConfig.Instance);
                            await svc.ReportVerifiedUpdateAsync(RelayVersion.Current).ConfigureAwait(false);
                        }
                        catch { }
                    });
                }

                FissalTheme.SetTheme(AppConfig.Instance.Theme);
                TraceLog("Creating TrayApp...");
                // Explicit scope guarantees TrayApp.Dispose() tears down watchers & icons BEFORE mutex release
                using (var app = new TrayApp(startMinimized))
                {
                    _uiContext = SynchronizationContext.Current;
                    _uiReady = true;

                    // Defer stale .prev/.old backup cleanup until TrayApp boots healthy and enters idle loop
                    EventHandler? postBootCleanup = null;
                    postBootCleanup = (_, _) =>
                    {
                        Application.Idle -= postBootCleanup;
                        CleanupStaleUpdateBackups(exePath);
                    };
                    Application.Idle += postBootCleanup;

                    TraceLog("Starting Application.Run...");
                    Application.Run();
                    TraceLog("Application.Run returned!");
                }
            }
            finally
            {
                _uiReady = false;
                _uiContext = null;
                if (ownsMutex)
                {
                    SafeReleaseMutex();
                }
                try { _mutex?.Dispose(); } catch { }
                _mutex = null;
            }
        }

        private static bool TryApplyStagedUpdateOnStartup(string exePath, bool startMinimized)
        {
            string stagedPath = Path.Combine(AppConfig.ConfigDirectory, "Update.tmp");
            var cfg = AppConfig.Instance;
            if (!UpdateInstaller.TryLoadValidStagedUpdate(stagedPath, RelayVersion.Current, cfg.QuarantinedSequences, out var stagedMeta) || stagedMeta == null)
            {
                return false;
            }

            TraceLog($"Auto-applying previously downloaded verified update v{stagedMeta.Version} (seq {stagedMeta.Sequence}) on startup...");
            try
            {
                var installer = new UpdateInstaller(new PhysicalUpdateFileSystem(), path =>
                {
                    var psi = new System.Diagnostics.ProcessStartInfo
                    {
                        FileName = path,
                        UseShellExecute = false,
                        WorkingDirectory = Path.GetDirectoryName(path)
                    };
                    psi.ArgumentList.Add("--post-update-verify");
                    if (startMinimized)
                        psi.ArgumentList.Add("--startup");
                    System.Diagnostics.Process.Start(psi);
                });

                var outcome = installer.ApplyWithHandshake(
                    exePath,
                    stagedPath,
                    sequence: stagedMeta.Sequence,
                    fromVersion: RelayVersion.Current,
                    toVersion: stagedMeta.Version,
                    handshakeTimeout: TimeSpan.FromSeconds(30));

                if (outcome.Ok)
                {
                    UpdateInstaller.ClearStagedUpdate(stagedPath);
                    TraceLog($"Startup auto-apply succeeded -> handing over to v{stagedMeta.Version}.");
                    return true;
                }

                TraceLog($"Startup auto-apply rolled back: {outcome.Message}");
                UpdateInstaller.ClearStagedUpdate(stagedPath);
                if (stagedMeta.Sequence > 0)
                {
                    cfg.WithLock(c =>
                    {
                        c.QuarantinedSequences ??= new();
                        if (!c.QuarantinedSequences.Contains(stagedMeta.Sequence))
                            c.QuarantinedSequences.Add(stagedMeta.Sequence);
                        return true;
                    });
                    if (!cfg.Save())
                    {
                        TraceLog($"Warning: Failed to persist quarantined sequence {stagedMeta.Sequence} to config.json.");
                    }
                }
            }
            catch (Exception ex)
            {
                TraceLog($"Startup auto-apply error: {ex.Message}");
                UpdateInstaller.ClearStagedUpdate(stagedPath);
            }

            return false;
        }

        private static void ShowFaultSafe(string title, string message)
        {
            if (_uiReady && _uiContext != null)
            {
                try
                {
                    _uiContext.Post(_ =>
                    {
                        try { FissalBox.Show(message, title); }
                        catch { MessageBox.Show(message, title, MessageBoxButtons.OK, MessageBoxIcon.Warning); }
                    }, null);
                    return;
                }
                catch { }
            }
            try
            {
                MessageBox.Show(message, title, MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
            catch { }
        }

        private static void CleanupStaleUpdateBackups(string? exePath)
        {
            if (string.IsNullOrEmpty(exePath)) return;
            foreach (var suffix in new[] { ".old", ".prev", ".xvol.tmp", ".new" })
            {
                string stale = exePath + suffix;
                if (File.Exists(stale))
                {
                    try { File.Delete(stale); } catch { }
                }
            }
            try
            {
                var baseDir = Path.GetDirectoryName(exePath) ?? AppDomain.CurrentDomain.BaseDirectory;
                foreach (var p in Directory.EnumerateFiles(baseDir, "*.prev"))
                {
                    try { File.Delete(p); } catch { }
                }
                foreach (var f in Directory.EnumerateFiles(baseDir, "*.failed.*"))
                {
                    try { File.Delete(f); } catch { }
                }
            }
            catch { }
        }

        internal static void SafeReleaseMutex()
        {
            var m = _mutex;
            if (m == null) return;
            try { m.ReleaseMutex(); }
            catch (ApplicationException) { }
            catch (ObjectDisposedException) { }
        }

        private static string GetLogFilePath(string fileName)
        {
            var logDir = Path.Combine(AppConfig.ConfigDirectory, "logs");
            Directory.CreateDirectory(logDir);
            var logPath = Path.Combine(logDir, fileName);
            try
            {
                var fi = new FileInfo(logPath);
                if (fi.Exists && fi.Length > 2 * 1024 * 1024)
                {
                    var rotated = logPath + ".1";
                    File.Move(logPath, rotated, overwrite: true);
                }
            }
            catch { }
            return logPath;
        }

        private static void TraceLog(string msg)
        {
            try
            {
                var p = GetLogFilePath("debug.log");
                File.AppendAllText(p, $"[{DateTime.Now:HH:mm:ss.fff}] {msg}\n");
            }
            catch { }
        }

        private static void LogCrash(Exception ex)
        {
            try
            {
                var crashFile = GetLogFilePath("crash.log");
                File.AppendAllText(crashFile, $"[{DateTime.Now:yyyy-MM-dd HH:mm:ss}] {ex}\n\n");
            }
            catch { }
        }
    }
}
