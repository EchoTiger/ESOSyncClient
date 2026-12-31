using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using static RedfurSync.FissalTheme;

namespace RedfurSync
{
    public sealed class TrayApp : IDisposable
    {
        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool DestroyIcon(IntPtr hIcon);

        private readonly NotifyIcon        _trayIcon;
        private readonly Icon              _trayIconImage;
        private readonly ContextMenuStrip  _menu;
        private readonly FileWatcherService _watcher;
        private ToolStripMenuItem _statusItem  = null!;
        private ToolStripMenuItem _startupItem = null!;
        private ToolStripMenuItem _silentSyncItem = null!;
        
        // Performance menu items
        private ToolStripMenuItem _perfLowItem  = null!;
        private ToolStripMenuItem _perfMedItem  = null!;
        private ToolStripMenuItem _perfHighItem = null!;

        private readonly SynchronizationContext? _uiContext;
        private RelayMainWindow?    _mainWindow;
        private EventWaitHandle?    _wakeEvent;
        private RegisteredWaitHandle? _wakeRegistration;
        private bool                _shuttingDown;
        private bool                _goodbyeDialogOpen;

        // Mono glyphs derived from v2 tokens.css --theme-mark '◈' / '◆' — not emoji.
        private const string Checked   = "◆  ";
        private const string Unchecked = "   ";

        private int  _prevActiveCount  = 0;
        private readonly HashSet<UploadJob> _notifiedFinishedJobs = new();

        public TrayApp(bool startMinimized = false)
        {
            _uiContext = SynchronizationContext.Current ?? new WindowsFormsSynchronizationContext();
            _menu     = BuildMenu();
            
            // Force the menu handle to exist immediately so we can safely invoke on it
            var _ = _menu.Handle;

            _trayIconImage = BuildFissalIcon();
            _trayIcon = new NotifyIcon
            {
                Icon             = _trayIconImage,
                ContextMenuStrip = _menu,
                Text             = "Fissal's Tonal Relay",
                Visible          = true
            };

            _trayIcon.MouseClick += OnTrayClick;

            _watcher = new FileWatcherService(UpdateStatus, _uiContext);
            _watcher.JobsChanged       += OnJobsChanged;
            _watcher.ConnectionChecked += OnConnectionChecked;
            AppConfig.SettingsChanged  += OnConfigSettingsChanged;

            // ── Read her unified mind and restore the visual fidelity right as she wakes ──
            var config = AppConfig.Instance;
            SetPerformanceMode(config.VisualFidelity, saveConfig: false);

            CheckFirstRun(startMinimized);

            // ── Register wake event AFTER first-run dialog finishes so second launches don't race DisplayNameForm ──
            try
            {
                _wakeEvent = new EventWaitHandle(false, EventResetMode.AutoReset, Program.WakeEventName);
                _wakeRegistration = ThreadPool.RegisterWaitForSingleObject(
                    _wakeEvent,
                    (_, _) => SafeInvokeOnUi(() => OpenMainWindow("sync")),
                    null,
                    -1,
                    false);
            }
            catch (Exception ex)
            {
                Debug.WriteLine($"[TrayApp] Single-instance wake event registration skipped: {ex.Message}");
            }

            if (!startMinimized)
            {
                // If the watcher never started (user canceled first-run), show setup tab
                // so the app visibly launches instead of sitting invisibly in the tray
                bool needsSetup = string.IsNullOrWhiteSpace(AppConfig.Instance.DeviceToken);
                Action showInitial = needsSetup
                    ? () => OpenMainWindow("setup", forceFull: true)
                    : AppConfig.Instance.CompactMode
                        ? () => OpenCompactWindow()
                        : () => OpenMainWindow("sync");
                SafeInvokeOnUi(showInitial);
            }
        }

        private void SafeInvokeOnUi(Action action)
        {
            if (_disposed) return;
            if (_uiContext != null)
            {
                try
                {
                    _uiContext.Post(_ =>
                    {
                        if (!_disposed) action();
                    }, null);
                }
                catch { }
                return;
            }

            try
            {
                if (_menu.IsDisposed || !_menu.IsHandleCreated) return;
                if (_menu.InvokeRequired)
                    _menu.BeginInvoke(() => { if (!_disposed) action(); });
                else
                    action();
            }
            catch (ObjectDisposedException) { }
            catch (InvalidOperationException) { }
        }
        private System.Windows.Forms.Timer? _batchAlertTimer;
        private bool _disposed;
        private void CheckFirstRun(bool startMinimized)
        {
            var config = AppConfig.Instance;

            bool isPaired = !string.IsNullOrWhiteSpace(config.DeviceToken);
            bool needsPairing = !isPaired;

            if (needsPairing)
            {
                if (startMinimized)
                {
                    UpdateStatus("Waiting for a Relay pairing code");
                }
                else
                {
                    using var form = new DisplayNameForm(config.DisplayName);
                    var dr = form.ShowDialog();

                    // If they canceled or still haven't paired, stand by quietly without raising alarming error popups
                    if (dr != DialogResult.OK && string.IsNullOrWhiteSpace(config.DeviceToken) && string.IsNullOrWhiteSpace(config.PairingCode))
                    {
                        UpdateStatus("Waiting for a Relay pairing code");
                    }
                }
            }

            bool hasConfiguredIdentity = !string.IsNullOrWhiteSpace(config.DeviceToken);
            bool on = StartupHelper.IsStartupEnabled();
            if (config.RunOnStartup && !on && hasConfiguredIdentity)
            {
                StartupHelper.SetStartup(true);
                on = true;
            }
            UpdateStartupText(on);
            UpdateSilentSyncText(config.SilentSync);
            var _ = _watcher.StartAsync();
        }

        private void OnConfigSettingsChanged()
        {
            SafeInvokeOnUi(SyncMenuFromConfig);
        }

        private void SyncMenuFromConfig()
        {
            if (_disposed) return;
            var cfg = AppConfig.Instance;
            SetPerformanceMode(cfg.VisualFidelity, saveConfig: false);
            UpdateStartupText(cfg.RunOnStartup);
            UpdateSilentSyncText(cfg.SilentSync);
            try
            {
                float sysScale = _menu.IsHandleCreated ? GetScale(_menu.Handle) : GetSystemScale();
                _menu.Font = Title(11f, sysScale);
                _statusItem.Font = Body(9.5f, sysScale, FontStyle.Italic);
            }
            catch { }
        }

        private void OnConnectionChecked(bool ok, string msg)
        {
            if (_disposed) return;
            if (ok)
            {
                if (!AppConfig.Instance.SilentSync)
                {
                    ShowCustomAlert("Frequencies Synced!",
                        "Fissal is carefully monitoring your tracked sales!",
                        CAccent,
                        10,
                        5000,
                        () => OpenMainWindow("sync"));
                }
            }
            else
                ShowAlert("Fissal's meow was lost in the void…",
                    $"The signal to the moons could not be established:\n{msg}\n\n" +
                    "Fissal will clear her mechanical throat. Do not panic.",
                    FissalAlert.AlertLevel.TotalError,
                    9000,
                    () => OpenMainWindow("diagnostics"));
        }

        private void OnTrayClick(object? sender, MouseEventArgs e)
        {
            if (e.Button != MouseButtons.Left) return;

            if (_mainWindow != null && !_mainWindow.IsDisposed && _mainWindow.Visible)
            {
                _mainWindow.Hide();
                return;
            }

            if (AppConfig.Instance.CompactMode)
                OpenCompactWindow();
            else
                OpenMainWindow("sync");
        }

        private RelayMainWindow EnsureMainWindow()
        {
            if (_mainWindow == null || _mainWindow.IsDisposed)
            {
                _mainWindow = new RelayMainWindow(_watcher, ApplyUpdate, null, UpdateStartupText, UpdateSilentSyncText);
            }
            return _mainWindow;
        }

        public void ActivateMainWindow()
        {
            if (_mainWindow == null || _mainWindow.IsDisposed) return;
            if (!_mainWindow.Visible) _mainWindow.Show();
            if (_mainWindow.WindowState == FormWindowState.Minimized)
                _mainWindow.WindowState = FormWindowState.Normal;
            _mainWindow.TopMost = true;
            _mainWindow.TopMost = false;
            _mainWindow.BringToFront();
            _mainWindow.Activate();
            _mainWindow.Focus();
        }

        private void OpenCompactWindow()
        {
            if (_disposed) return;
            if (_menu.InvokeRequired)
            {
                SafeInvokeOnUi(OpenCompactWindow);
                return;
            }

            bool newlyCreated = _mainWindow == null || _mainWindow.IsDisposed;
            var win = EnsureMainWindow();
            win.SetCompactMode(true, persist: false);
            if (newlyCreated)
            {
                win.PositionAboveTray();
            }
            ActivateMainWindow();
        }

        private void SwapToCompactWindow()
        {
            if (_disposed) return;
            if (_menu.InvokeRequired)
            {
                SafeInvokeOnUi(SwapToCompactWindow);
                return;
            }

            bool newlyCreated = _mainWindow == null || _mainWindow.IsDisposed;
            var win = EnsureMainWindow();
            win.SetCompactMode(true, persist: true);
            if (newlyCreated)
            {
                win.PositionAboveTray();
            }
            ActivateMainWindow();
        }

        private void SwapToFullWindow()
        {
            if (_disposed) return;
            if (_menu.InvokeRequired)
            {
                SafeInvokeOnUi(SwapToFullWindow);
                return;
            }

            var win = EnsureMainWindow();
            win.SetCompactMode(false, persist: true);
            win.NavigateToTab("sync");
            ActivateMainWindow();
        }

        private void OpenMainWindow(string tabId = "sync", bool forceFull = false)
        {
            if (_disposed) return;
            if (_menu.InvokeRequired)
            {
                SafeInvokeOnUi(() => OpenMainWindow(tabId, forceFull));
                return;
            }

            if (!forceFull && tabId == "sync" && AppConfig.Instance.CompactMode)
            {
                OpenCompactWindow();
                return;
            }

            var win = EnsureMainWindow();
            if (win.IsCompactMode)
            {
                // Persist CompactMode=false only when user explicitly opens the full Sync terminal
                win.SetCompactMode(false, persist: forceFull && tabId == "sync");
            }

            win.NavigateToTab(tabId);
            ActivateMainWindow();
        }

        private void OpenAssistantDialog()
        {
            if (_disposed) return;
            if (_menu.InvokeRequired)
            {
                SafeInvokeOnUi(OpenAssistantDialog);
                return;
            }

            using var dlg = new RelayAssistantForm(_watcher);
            if (_mainWindow != null && !_mainWindow.IsDisposed && _mainWindow.Visible)
                dlg.ShowDialog(_mainWindow);
            else
                dlg.ShowDialog();
        }

        private void OnJobsChanged()
        {
            SafeInvokeOnUi(HandleJobsChangedOnUI);
        }

        private void HandleJobsChangedOnUI()
        {
            if (_disposed) return;
            // [Req 1 & Req 5] Delay slightly to group alerts together and prevent spam
            if (_batchAlertTimer == null)
            {
                _batchAlertTimer = new System.Windows.Forms.Timer { Interval = 2000 };
                _batchAlertTimer.Tick += (_, _) => 
                { 
                    _batchAlertTimer.Stop(); 
                    CheckBatchCompletion();
                };
            }
            _batchAlertTimer.Stop();
            _batchAlertTimer.Start();
        }

        private void CheckBatchCompletion()
        {
            if (_disposed) return;
            try
            {
                var jobs = _watcher.GetJobsSnapshot();
                if (jobs.Length == 0)
                {
                    _prevActiveCount = 0;
                    _notifiedFinishedJobs.Clear();
                    return;
                }

                // Prune any removed jobs from tracking set
                if (_notifiedFinishedJobs.Count > 128)
                {
                    var currentSet = new HashSet<UploadJob>(jobs);
                    _notifiedFinishedJobs.IntersectWith(currentSet);
                }

                DateTime newestTime = jobs.Max(j => j.QueuedAt);
                var recentGroup = jobs
                    .Where(j => Math.Abs((j.QueuedAt - newestTime).TotalMinutes) <= 15)
                    .ToList();

                int activeNow = recentGroup.Count(j => j.Status is UploadStatus.Uploading or UploadStatus.Queued);

                // Routine transmission start toast (muted when SilentSync is on)
                if (_prevActiveCount == 0 && activeNow > 0)
                {
                    var activeJobs = recentGroup.Where(j => j.Status is UploadStatus.Uploading or UploadStatus.Queued).ToList();
                    string names = activeJobs.Count == 1 ? activeJobs[0].FileName : $"{activeJobs.Count} files";
                    if (!AppConfig.Instance.SilentSync)
                    {
                        ShowCustomAlert("Transmission Initiated", $"Fissal is syncing {names} to the Redfur lattice!", CGoldBrt, 6, 4000, () => OpenMainWindow("sync"));
                    }
                }

                // When all jobs in the batch have settled, report any newly finished jobs (catches sub-2s batches too!)
                if (activeNow == 0)
                {
                    var newlyFinished = recentGroup
                        .Where(j => j.Status is UploadStatus.Done or UploadStatus.Failed or UploadStatus.Cancelled or UploadStatus.UpdateReady)
                        .Where(j => !_notifiedFinishedJobs.Contains(j))
                        .ToList();

                    if (newlyFinished.Count > 0)
                    {
                        foreach (var j in newlyFinished) _notifiedFinishedJobs.Add(j);

                        bool hasReadyUpdate  = newlyFinished.Any(j => j.Status == UploadStatus.UpdateReady);
                        bool hasFailedUpdate = newlyFinished.Any(j => j.IsUpdate && j.Status is UploadStatus.Failed or UploadStatus.Cancelled);
                        int totalSynced      = newlyFinished.Count(j => j.Status == UploadStatus.Done);
                        int totalErrors      = newlyFinished.Count(j => j.Status == UploadStatus.Failed);

                        // Update alerts & failure alerts ALWAYS surface even under SilentSync
                        if (hasReadyUpdate)
                        {
                            ShowCustomAlert("Update Prepared!",
                                "A new module has been received from Redfur!\n\nOpen the terminal to apply the upgrade.",
                                CAccent, 4, 10000, () => OpenMainWindow("sync"));
                        }
                        else if (hasFailedUpdate)
                        {
                            ShowAlert("Update Interrupted",
                                "Fissal's claws slipped while pulling the new module!\n\nCheck diagnostics for details!",
                                FissalAlert.AlertLevel.TotalError, 9000, () => OpenMainWindow("diagnostics"));
                        }
                        else if (totalErrors > 0)
                        {
                            string msg = $"[SYNC SUMMARY]\n\n" +
                                         $"✦ Verified: {totalSynced} files\n" +
                                         $"✖ Errors: {totalErrors} files\n\n" +
                                         $"Interference detected! Open diagnostics to review log anomalies.";
                            ShowAlert("Sync Completed With Errors", msg, FissalAlert.AlertLevel.TotalError, 10000, () => OpenMainWindow("diagnostics"));
                        }
                        else if (totalSynced > 0 && !AppConfig.Instance.SilentSync)
                        {
                            string msg = $"[SYNC SUMMARY]\n\n" +
                                         $"✦ Verified: {totalSynced} files\n" +
                                         $"✦ Errors: 0\n\n" +
                                         $"All data securely delivered to the lattice!";
                            ShowCustomAlert("Sync Complete!", msg, CGreen, 6, 6000, () => OpenMainWindow("sync"));
                        }
                    }
                }

                _prevActiveCount = activeNow;
            }
            catch { }
        }
        
        private ContextMenuStrip BuildMenu()
        {
            var menu = new ContextMenuStrip
            {
                Renderer = new FissalMenuRenderer(),
                ShowImageMargin = false
            };
            // DPI: prefer handle-aware per-monitor scale; fallback to system scale
            // if handle not yet created (BuildMenu runs before _menu assigned).
            float sysScale;
            try { var _ = menu.Handle; sysScale = GetScale(menu.Handle); }
            catch { sysScale = GetSystemScale(); }
            menu.Font = Title(11f, sysScale);

            _statusItem = new ToolStripMenuItem("⚙  Fissal is harmonizing her mechanical purr…")
            {
                Enabled = false,
                Font    = Body(9.5f, sysScale, FontStyle.Italic)
            };
            _statusItem.Tag = "status_light";

            menu.Items.Add(_statusItem);
            menu.Items.Add(new ToolStripSeparator());

            // ── Themed Visual Fidelity Menu ──
            var perfMenu = new ToolStripMenuItem("⚡  Visual Fidelity");
            ((ToolStripDropDownMenu)perfMenu.DropDown).ShowImageMargin = false;

            _perfLowItem  = new ToolStripMenuItem(Unchecked + "Minimal (Low FX)");
            _perfMedItem  = new ToolStripMenuItem(Checked   + "Balanced");
            _perfHighItem = new ToolStripMenuItem(Unchecked + "Full Glow (Max FX)");

            _perfLowItem.Click  += (_, _) => SetPerformanceMode(FidelityMode.Low, true);
            _perfMedItem.Click  += (_, _) => SetPerformanceMode(FidelityMode.Medium, true);
            _perfHighItem.Click += (_, _) => SetPerformanceMode(FidelityMode.High, true);

            perfMenu.DropDownItems.Add(_perfLowItem);
            perfMenu.DropDownItems.Add(_perfMedItem);
            perfMenu.DropDownItems.Add(_perfHighItem);

            menu.Items.Add(perfMenu);
            menu.Items.Add(new ToolStripSeparator());

            _startupItem = new ToolStripMenuItem(Unchecked + "Run Fissal on startup");
            _startupItem.Click += (_, _) =>
            {
                bool nowOn = _startupItem?.Text != null && !_startupItem.Text.StartsWith(Checked);
                var cfg = AppConfig.Instance;
                bool prev = cfg.RunOnStartup;
                StartupHelper.SetStartup(nowOn);
                cfg.RunOnStartup = nowOn;
                if (!cfg.Save())
                {
                    cfg.RunOnStartup = prev;
                    StartupHelper.SetStartup(prev);
                    UpdateStartupText(prev);
                    return;
                }
                UpdateStartupText(nowOn);
            };
            menu.Items.Add(_startupItem);

            _silentSyncItem = new ToolStripMenuItem((AppConfig.Instance.SilentSync ? Checked : Unchecked) + "Silent Background Sync")
            {
                ToolTipText = "Mute routine popups and chimes during automatic background file syncs."
            };
            _silentSyncItem.Click += (_, _) =>
            {
                var cfg = AppConfig.Instance;
                bool prev = cfg.SilentSync;
                bool nowSilent = !prev;
                cfg.SilentSync = nowSilent;
                if (!cfg.Save())
                {
                    cfg.SilentSync = prev;
                    UpdateSilentSyncText(prev);
                    return;
                }
                UpdateSilentSyncText(nowSilent);
            };
            menu.Items.Add(_silentSyncItem);
            menu.Items.Add(new ToolStripSeparator());

            menu.Items.Add("⚡  Open Relay Terminal",     null, (_, _) => OpenMainWindow("sync", forceFull: true));
            menu.Items.Add("💬  Ask Fissal...",          null, (_, _) => OpenAssistantDialog());
            menu.Items.Add("◱  Toggle Compact Mode",     null, (_, _) => {
                if (AppConfig.Instance.CompactMode)
                    SwapToFullWindow();
                else
                    SwapToCompactWindow();
            });
            menu.Items.Add("🛠️  Setup & Pairing",         null, (_, _) => OpenMainWindow("setup", forceFull: true));
            menu.Items.Add("🎨  Terminal Themes",         null, (_, _) => OpenMainWindow("themes", forceFull: true));
            menu.Items.Add("⚙️  Diagnostics",             null, (_, _) => OpenMainWindow("diagnostics", forceFull: true));
            menu.Items.Add(new ToolStripSeparator());
            menu.Items.Add("🔌  Cut Connection",          null, OnShutdown);

            return menu;
        }

        private void SetPerformanceMode(FidelityMode mode, bool saveConfig)
        {
            var prevMode = VisualFxConfig.CurrentMode;
            if (saveConfig)
            {
                var config = AppConfig.Instance;
                var prevCfgMode = config.VisualFidelity;
                config.VisualFidelity = mode;
                if (!config.Save())
                {
                    config.VisualFidelity = prevCfgMode;
                    VisualFxConfig.SetMode(prevMode);
                    return;
                }
            }

            VisualFxConfig.SetMode(mode);
            _mainWindow?.UpdateIdleTimerInterval();

            _perfLowItem.Text  = (mode == FidelityMode.Low ? Checked : Unchecked) + "Minimal (Low FX)";
            _perfMedItem.Text  = (mode == FidelityMode.Medium ? Checked : Unchecked) + "Balanced";
            _perfHighItem.Text = (mode == FidelityMode.High ? Checked : Unchecked) + "Full Glow (Max FX)";
        }

        private void UpdateStartupText(bool on)
        {
            if (_disposed) return;
            if (_menu.InvokeRequired)
            {
                SafeInvokeOnUi(() => UpdateStartupText(on));
                return;
            }
            _startupItem.Text = (on ? Checked : Unchecked) + "Run Fissal on startup";
            _mainWindow?.RefreshPreferencesControls();
        }

        private void UpdateSilentSyncText(bool silent)
        {
            if (_disposed) return;
            if (_menu.InvokeRequired)
            {
                SafeInvokeOnUi(() => UpdateSilentSyncText(silent));
                return;
            }
            if (_silentSyncItem != null)
                _silentSyncItem.Text = (silent ? Checked : Unchecked) + "Silent Background Sync";
            _mainWindow?.RefreshPreferencesControls();
        }

        private void UpdateStatus(string msg)
        {
            if (_disposed) return;
            if (_menu.InvokeRequired)
            {
                SafeInvokeOnUi(() => UpdateStatus(msg));
                return;
            }
            _statusItem.Text = "⚙  " + msg;
            var full = "" + msg;
            _trayIcon.Text = full.Length > 63 ? full[..63] : full;
        }

        private async void OnShutdown(object? sender, EventArgs e)
        {
            if (_shuttingDown || _disposed || _goodbyeDialogOpen) return;
            _goodbyeDialogOpen = true;
            DialogResult dr;
            try
            {
                using var goodbye = new GoodbyeForm();
                dr = goodbye.ShowDialog();
            }
            finally
            {
                _goodbyeDialogOpen = false;
            }
            if (dr != DialogResult.OK || _disposed) return;

            _shuttingDown = true;
            _trayIcon.Visible = false;
            try { _mainWindow?.Hide(); } catch { }
            try
            {
                await _watcher.DisposeAsync();
            }
            catch { }
            Application.Exit();
        }

        private void ShowAlert(string title, string text, FissalAlert.AlertLevel level = FissalAlert.AlertLevel.Normal, int timeoutMs = 7000, Action? onClick = null)
        {
            if (_disposed) return;
            if (_menu.InvokeRequired)
            {
                SafeInvokeOnUi(() => ShowAlert(title, text, level, timeoutMs, onClick));
                return;
            }
            FissalAlert.Show(title, text, level, timeoutMs, onClick);
        }

        private void ShowCustomAlert(string title, string text, Color lightColor, int flashSpeed, int timeoutMs = 7000, Action? onClick = null)
        {
            if (_disposed) return;
            if (_menu.InvokeRequired)
            {
                SafeInvokeOnUi(() => ShowCustomAlert(title, text, lightColor, flashSpeed, timeoutMs, onClick));
                return;
            }
            FissalAlert.ShowCustom(title, text, lightColor, flashSpeed, timeoutMs, onClick);
        }

        private bool _applyingUpdate;
        private async void ApplyUpdate(UploadJob job)
        {
            if (_applyingUpdate || _disposed) return;
            _applyingUpdate = true;

            var result = FissalBox.Show(
                "A new module has been prepared for Fissal.\n\nDo you want to restart the program to apply the upgrade?", 
                "Update Ready!", 
                MessageBoxButtons.YesNo);

            if (result != DialogResult.Yes)
            {
                _applyingUpdate = false;
                return;
            }

            string exePath;
            try
            {
                exePath = Environment.ProcessPath ?? throw new InvalidOperationException("Could not determine the executable path.");
            }
            catch (Exception ex)
            {
                _applyingUpdate = false;
                ShowAlert("Update Failed!", $"Fissal's claws slipped: {ex.Message}", FissalAlert.AlertLevel.TotalError);
                return;
            }

            UpdateStatus("Applying update & verifying health...");

            try
            {
                long seq = job.UpdateSequence > 0 ? job.UpdateSequence : AppConfig.Instance.WithLock(c => c.LastVerifiedSequence);
                string fromVer = RelayVersion.Current;
                string toVer = job.UpdateVersion;
                string stagedPath = job.FilePath;

                // Run handshake off the UI thread so the message pump stays responsive during the 30s health check
                var outcome = await System.Threading.Tasks.Task.Run(() =>
                {
                    var installer = new UpdateInstaller(new PhysicalUpdateFileSystem(), path =>
                    {
                        var psi = new ProcessStartInfo
                        {
                            FileName = path,
                            UseShellExecute = false,
                            WorkingDirectory = Path.GetDirectoryName(path)
                        };
                        psi.ArgumentList.Add("--post-update-verify");
                        Process.Start(psi);
                    });
                    return installer.ApplyWithHandshake(
                        exePath,
                        stagedPath,
                        sequence: seq,
                        fromVersion: fromVer,
                        toVersion: toVer,
                        handshakeTimeout: TimeSpan.FromSeconds(30));
                });

                if (_disposed) return;

                if (!outcome.Ok)
                {
                    UpdateInstaller.ClearStagedUpdate(stagedPath);
                    _watcher.MarkUpdateApplyFailed(job, outcome.Message);
                    if (seq > 0)
                    {
                        var cfg = AppConfig.Instance;
                        cfg.WithLock(c =>
                        {
                            c.QuarantinedSequences ??= new();
                            if (!c.QuarantinedSequences.Contains(seq))
                                c.QuarantinedSequences.Add(seq);
                            return true;
                        });
                        if (!cfg.Save())
                        {
                            Debug.WriteLine($"[TrayApp] Failed to persist quarantined sequence {seq}.");
                        }
                    }
                    _applyingUpdate = false;
                    UpdateStatus($"Update failed — running v{RelayVersion.Current}");
                    ShowAlert("Update Failed!", $"Fissal's claws slipped: {outcome.Message}", FissalAlert.AlertLevel.TotalError);
                    return;
                }

                // Exit message loop cleanly; Program.Main disposes TrayApp BEFORE releasing the single-instance mutex
                UpdateInstaller.ClearStagedUpdate(stagedPath);
                _trayIcon.Visible = false;
                try { await _watcher.DisposeAsync(); } catch { }
                Application.Exit();
            }
            catch (Exception ex)
            {
                _applyingUpdate = false;
                if (!_disposed)
                {
                    UpdateStatus($"Update failed — running v{RelayVersion.Current}");
                    ShowAlert("Update Failed!", $"Fissal's claws slipped: {ex.Message}", FissalAlert.AlertLevel.TotalError);
                }
            }
        }
        
        private static Icon BuildFissalIcon()
        {
            using var bmp = new Bitmap(64, 64);
            using var g   = Graphics.FromImage(bmp);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);

            try
            {
                var assembly = System.Reflection.Assembly.GetExecutingAssembly();
                string? actualResourceName = null;

                foreach (string name in assembly.GetManifestResourceNames())
                {
                    if (name.EndsWith("fiss.png", StringComparison.OrdinalIgnoreCase))
                    {
                        actualResourceName = name;
                        break;
                    }
                }

                if (actualResourceName != null)
                {
                    using var stream = assembly.GetManifestResourceStream(actualResourceName);
                    using var img    = Image.FromStream(stream!);

                    using var path = new GraphicsPath();
                    path.AddEllipse(2, 2, 60, 60);
                    g.SetClip(path);

                    g.DrawImage(img, 2, 2, 60, 60);
                    g.ResetClip();
                }
                else
                {
                    using var fillBrush = new SolidBrush(Color.FromArgb(22, 17, 10));
                    g.FillEllipse(fillBrush, 2, 2, 60, 60);
                }
            }
            catch { }

            using var ring = new Pen(Color.FromArgb(160, 128, 48), 2.5f);
            g.DrawEllipse(ring, 2, 2, 60, 60);

            IntPtr hIcon = bmp.GetHicon();
            try
            {
                using var tempIcon = Icon.FromHandle(hIcon);
                return (Icon)tempIcon.Clone();
            }
            finally
            {
                DestroyIcon(hIcon);
            }
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;

            AppConfig.SettingsChanged  -= OnConfigSettingsChanged;
            _watcher.JobsChanged       -= OnJobsChanged;
            _watcher.ConnectionChecked -= OnConnectionChecked;
            _watcher.Dispose();

            if (_wakeRegistration != null)
            {
                try
                {
                    using var waitDone = new System.Threading.ManualResetEvent(false);
                    if (_wakeRegistration.Unregister(waitDone))
                        waitDone.WaitOne(1000);
                }
                catch { }
            }
            _wakeEvent?.Dispose();

            _batchAlertTimer?.Stop();
            _batchAlertTimer?.Dispose();
            _mainWindow?.Dispose();
            _trayIcon.Icon = null;
            _trayIcon.Dispose();
            _trayIconImage.Dispose();
            _menu.Dispose();
        }
    }

    internal sealed class FissalMenuRenderer : ToolStripRenderer
    {
        // Derived from FissalTheme — single source of truth (tokens.css parity).
        private static Color CBg    => FissalTheme.CPanelBg;
        private static Color CText  => FissalTheme.CText;
        private static Color CDim   => FissalTheme.CTextSub;
        private static Color CGold  => FissalTheme.CGoldBrt;
        private static Color CSep   => FissalTheme.CSep;
        private static Color CBord  => FissalTheme.CBorder;
        private static Color CDmnd  => FissalTheme.CGoldDim;

        protected override void OnRenderToolStripBackground(ToolStripRenderEventArgs e)
        {
            var g = e.Graphics;
            using var bgBrush = new SolidBrush(CBg);
            g.FillRectangle(bgBrush, new Rectangle(0, 0, e.ToolStrip.Width, e.ToolStrip.Height));
            using var borderPen = new Pen(CBord);
            g.DrawRectangle(borderPen, 0, 0, e.ToolStrip.Width - 1, e.ToolStrip.Height - 1);
        }

        protected override void OnRenderImageMargin(ToolStripRenderEventArgs e) { }

        protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e)
        {
            var g  = e.Graphics;
            var rc = new Rectangle(1, 1, e.Item.Width - 2, e.Item.Height - 2);
            if (rc.Width <= 0 || rc.Height <= 0) return;

            if (!e.Item.Enabled)
            {
                using var disabledBrush = new SolidBrush(FissalTheme.DarkenColor(CBg, 0.2f));
                g.FillRectangle(disabledBrush, rc);
                return;
            }

            if (e.Item.Selected)
            {
                var hiStart = FissalTheme.BrightenColor(FissalTheme.CBarBg, 0.12f);
                var hiEnd   = FissalTheme.CBarBg;
                using var hg = new LinearGradientBrush(rc, hiStart, hiEnd, LinearGradientMode.Horizontal);
                g.FillRectangle(hg, rc);
                using var goldBrush = new SolidBrush(CGold);
                g.FillRectangle(goldBrush, new Rectangle(1, rc.Y + 2, 3, Math.Max(1, rc.Height - 4)));
            }
            else
            {
                using var bgBrush = new SolidBrush(CBg);
                g.FillRectangle(bgBrush, rc);
            }
        }

        protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
        {
            e.Graphics.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
            e.TextColor = !e.Item.Enabled ? CDim
                        : e.Item.Selected ? CGold
                        : CText;

            var rect = e.TextRectangle;
            rect.Y -= 4;
            e.TextRectangle = rect;

            base.OnRenderItemText(e);
        }

        protected override void OnRenderSeparator(ToolStripSeparatorRenderEventArgs e)
        {
            var g  = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            int y  = e.Item.Height / 3;
            int cx = e.Item.Width  / 2;

            using var sepPen = new Pen(CSep);
            g.DrawLine(sepPen, 8, y, e.Item.Width - 8, y);

            using var dmndBrush = new SolidBrush(CDmnd);
            g.FillPolygon(dmndBrush, new[]
            {
                new Point(cx,     y - 4),
                new Point(cx + 4, y),
                new Point(cx,     y + 4),
                new Point(cx - 4, y),
            });

            using var dmndPen = new Pen(Color.FromArgb(80, CGold), 0.5f);
            g.DrawPolygon(dmndPen, new[]
            {
                new Point(cx,     y - 4),
                new Point(cx + 4, y),
                new Point(cx,     y + 4),
                new Point(cx - 4, y),
            });
        }

        protected override void OnRenderArrow(ToolStripArrowRenderEventArgs e)
        {
            e.ArrowColor = CDmnd;
            base.OnRenderArrow(e);
        }
    }
}