using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using static RedfurSync.FissalTheme;

namespace RedfurSync
{
    public sealed partial class RelayMainWindow
    {
        private sealed class JobCardControls
        {
            public Panel Card { get; init; } = null!;
            public Label StatusLabel { get; init; } = null!;
            public Label DetailLabel { get; init; } = null!;
            public FlowLayoutPanel ActionFlow { get; init; } = null!;
        }

        private sealed class SessionCardControls
        {
            public Panel Card { get; init; } = null!;
            public FocusablePanelControl HeaderPanel { get; init; } = null!;
            public Label ChevronLabel { get; init; } = null!;
            public Label TitleLabel { get; init; } = null!;
            public Label SubtitleLabel { get; init; } = null!;
            public Label StatusLabel { get; init; } = null!;
            public Label DetailLabel { get; init; } = null!;
            public FlowLayoutPanel ActionFlow { get; init; } = null!;
            public Panel FilesContainer { get; init; } = null!;
            public Dictionary<UploadJob, CompactFileRowControls> FileRows { get; } = new();
            public SyncSessionModel Session { get; set; } = null!;
        }

        private sealed class CompactFileRowControls
        {
            public Panel Row { get; init; } = null!;
            public Label NameLabel { get; init; } = null!;
            public Label MetaLabel { get; init; } = null!;
            public Label StatusLabel { get; init; } = null!;
            public FlowLayoutPanel ActionFlow { get; init; } = null!;
        }

        private sealed class SyncSessionModel
        {
            public string Id { get; init; } = string.Empty;
            public DateTime Timestamp { get; init; }
            public string Title { get; init; } = string.Empty;
            public List<UploadJob> Jobs { get; } = new();

            public int TotalCount => Jobs.Count;
            public int DoneCount => Jobs.Count(j => j.Status == UploadStatus.Done);
            public int UploadingCount => Jobs.Count(j => j.Status == UploadStatus.Uploading);
            public int QueuedCount => Jobs.Count(j => j.Status == UploadStatus.Queued);
            public int FailedCount => Jobs.Count(j => j.Status is UploadStatus.Failed or UploadStatus.Cancelled);
            public long TotalBytes => Jobs.Sum(j => j.FileSizeBytes);

            public string TotalSizeDisplay
            {
                get
                {
                    long b = TotalBytes;
                    if (b < 1024) return $"{b} B";
                    if (b < 1024 * 1024) return $"{b / 1024.0:0.0} KB";
                    return $"{b / (1024.0 * 1024):0.0} MB";
                }
            }

            public float AggregateProgress
            {
                get
                {
                    if (Jobs.Count == 0) return 0f;
                    float sum = 0f;
                    foreach (var j in Jobs)
                    {
                        if (j.Status == UploadStatus.Done) sum += 1f;
                        else if (j.Status == UploadStatus.Uploading) sum += Math.Clamp(j.Progress, 0f, 1f);
                    }
                    return Math.Clamp(sum / Jobs.Count, 0f, 1f);
                }
            }

            public UploadStatus AggregateStatus
            {
                get
                {
                    if (UploadingCount > 0) return UploadStatus.Uploading;
                    if (QueuedCount > 0) return UploadStatus.Queued;
                    if (FailedCount > 0) return UploadStatus.Failed;
                    if (DoneCount == TotalCount && TotalCount > 0) return UploadStatus.Done;
                    return UploadStatus.Queued;
                }
            }
        }

        // ═════════════════════════════════════════════════════════════════════
        // 1. LIVE SYNC & LOGS VIEW
        // ═════════════════════════════════════════════════════════════════════
        private void InitSyncView()
        {
            var layout = new DoubleBufferedTableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 1,
                RowCount = 4,
                BackColor = Color.Transparent,
            };
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));       // Row 0: Inline Quick Readiness Strip
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, ST(44))); // Row 1: Top status ribbon
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 62f));   // Row 2: Active transmissions & session cards
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 38f));   // Row 3: Collapsible Live Tonal Telemetry Slate
            _syncMainLayout = layout;

            // Row 0: Inline Quick Readiness Strip (dismissible, hidden when healthy)
            _syncReadinessBanner = new DoubleBufferedPanel
            {
                Dock = DockStyle.Top,
                AutoSize = true,
                Visible = false,
                BackColor = CPanelBgAlt,
                Margin = new Padding(0, 0, 0, S(4)),
                Padding = new Padding(S(10), S(5), S(8), S(5)),
                Tag = "semantic-readiness",
            };
            _syncReadinessBanner.Paint += (s, e) =>
            {
                using var p = new Pen(Color.FromArgb(140, CGoldMid), 1f);
                e.Graphics.DrawRectangle(p, 0, 0, _syncReadinessBanner.Width - 1, _syncReadinessBanner.Height - 1);
            };

            var readinessRow = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 3,
                RowCount = 1,
                AutoSize = true,
                BackColor = Color.Transparent,
                Margin = new Padding(0),
            };
            readinessRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            readinessRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            readinessRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            _lblSyncReadinessText = new Label
            {
                Text = "",
                ForeColor = CGoldBrt,
                Font = Mono(8f, _scale, FontStyle.Bold),
                AutoSize = true,
                Anchor = AnchorStyles.Left,
                Margin = new Padding(0, 0, S(8), 0),
                Tag = "semantic-readiness-lbl",
            };
            readinessRow.Controls.Add(_lblSyncReadinessText, 0, 0);

            _btnSyncReadinessAction = MakeStyledButton("Action", CGoldBrt);
            _btnSyncReadinessAction.Height = ST(26);
            _btnSyncReadinessAction.Margin = new Padding(0, 0, S(6), 0);
            _btnSyncReadinessAction.Click += async (_, _) => await ExecuteReadinessActionAsync();
            readinessRow.Controls.Add(_btnSyncReadinessAction, 1, 0);

            var btnDismissReadiness = new Button
            {
                Text = "✕",
                AccessibleName = "Dismiss readiness notice",
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.Transparent,
                ForeColor = CTextSub,
                Font = Mono(8.5f, _scale, FontStyle.Bold),
                Cursor = Cursors.Hand,
                AutoSize = true,
                Anchor = AnchorStyles.Right,
                Padding = new Padding(S(4), S(1), S(4), S(1)),
                TabStop = true,
                Tag = "flat-btn",
            };
            btnDismissReadiness.FlatAppearance.BorderSize = 0;
            btnDismissReadiness.FlatAppearance.MouseOverBackColor = CBarBg;
            _winToolTip?.SetToolTip(btnDismissReadiness, "Dismiss notice for this session");
            btnDismissReadiness.Click += (_, _) =>
            {
                _readinessDismissed = true;
                _syncReadinessBanner.Visible = false;
            };
            readinessRow.Controls.Add(btnDismissReadiness, 2, 0);
            _syncReadinessBanner.Controls.Add(readinessRow);
            layout.Controls.Add(_syncReadinessBanner, 0, 0);

            // Row 1: Top Header Bar
            var topBar = new DoubleBufferedTableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 5,
                RowCount = 1,
                BackColor = CPanelBg,
                Padding = new Padding(S(10), S(4), S(10), S(4)),
            };
            topBar.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize)); // Badge
            topBar.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100)); // Summary
            topBar.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize)); // Refresh
            topBar.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize)); // Clear
            topBar.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize)); // Hide/Show Log
            topBar.Paint += (s, e) =>
            {
                var g = e.Graphics;
                g.SmoothingMode = SmoothingMode.AntiAlias;
                int w = topBar.Width;
                int h = topBar.Height;
                if (w <= 5 || h <= 5) return;

                using (var ribbonBg = new SolidBrush(CPanelBgAlt))
                    g.FillRectangle(ribbonBg, 0, 0, w, h);

                DrawTerminalMesh(g, new Rectangle(0, 0, w, h), _scale, 5);

                using (var p = new Pen(Color.FromArgb(70, CGoldDark), 1f))
                    g.DrawRectangle(p, 0, 0, w - 1, h - 1);

                using (var hiPen = new Pen(Color.FromArgb(40, CGoldBrt), 1f))
                    g.DrawLine(hiPen, S(4), 1, w - S(4), 1);
            };

            _syncStateBadge = new Label
            {
                Text = "⚡ SYNC STREAM",
                ForeColor = CGreen,
                Font = Title(9f, _scale, FontStyle.Bold),
                AutoSize = true,
                Anchor = AnchorStyles.Left,
                Tag = "semantic-sync-badge",
            };
            topBar.Controls.Add(_syncStateBadge, 0, 0);

            _syncSummaryLabel = new Label
            {
                Text = "Ready — Monitoring ESO Sales Data",
                ForeColor = CText,
                Font = Body(8f, _scale),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                Margin = new Padding(S(10), 0, S(6), 0),
                Tag = "value",
            };
            topBar.Controls.Add(_syncSummaryLabel, 1, 0);

            _btnRefreshJobs = MakeStyledButton("Sync Now", CGreen);
            _btnRefreshJobs.MinimumSize = new Size(S(80), ST(28));
            _btnRefreshJobs.Height = ST(28);
            _btnRefreshJobs.Margin = new Padding(S(4), 0, S(4), 0);
            _btnRefreshJobs.Click += async (_, _) =>
            {
                if (_btnRefreshJobs.IsDisposed) return;
                _btnRefreshJobs.Enabled = false;
                _btnRefreshJobs.Text = "Syncing...";
                try
                {
                    await _watcher.ForceSyncNowAsync();
                }
                finally
                {
                    if (!IsDisposed && !_btnRefreshJobs.IsDisposed)
                    {
                        _btnRefreshJobs.Enabled = true;
                        _btnRefreshJobs.Text = _isCompactMode ? "Sync" : "Sync Now";
                        RefreshSyncView();
                        LogTelemetry("SYNC NOW", $"Scanned SavedVariables & audited {_watcher.GetJobsSnapshot().Length} transmission cassette(s).", CGoldBrt);
                    }
                }
            };
            topBar.Controls.Add(_btnRefreshJobs, 2, 0);

            _btnClearCompleted = MakeStyledButton("Clear Done", CTextSub);
            _btnClearCompleted.MinimumSize = new Size(S(80), ST(28));
            _btnClearCompleted.Height = ST(28);
            _btnClearCompleted.Margin = new Padding(S(4), 0, S(4), 0);
            _btnClearCompleted.Click += (_, _) =>
            {
                int removed = _watcher.RemoveCompletedJobs();
                RefreshSyncView();
                LogTelemetry("CLEARED", $"Cleared {removed} completed sync records from live deck.", CTextSub);
            };
            topBar.Controls.Add(_btnClearCompleted, 3, 0);

            _btnToggleLog = MakeStyledButton("▾ Hide Log", CTextSub);
            _btnToggleLog.MinimumSize = new Size(S(80), ST(28));
            _btnToggleLog.Height = ST(28);
            _btnToggleLog.Margin = new Padding(S(4), 0, 0, 0);
            _btnToggleLog.Click += (_, _) => ToggleTelemetryLog();
            topBar.Controls.Add(_btnToggleLog, 4, 0);

            layout.Controls.Add(topBar, 0, 1);

            // Center Scrollable Jobs List (Upper Deck)
            _syncJobsList = new DoubleBufferedFlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoScroll = true,
                FlowDirection = FlowDirection.TopDown,
                WrapContents = false,
                BackColor = CScreenBg,
                Padding = new Padding(S(6)),
                AccessibleName = "Sync transmission batches",
                Tag = "screen-host",
            };
            _syncJobsList.HandleCreated += (_, _) => FissalTheme.ApplyDarkScrollbars(_syncJobsList.Handle);
            _syncJobsList.Resize += (_, _) => ResizeSyncJobCards();
            _syncJobsList.Paint += (s, e) =>
            {
                var g = e.Graphics;
                int w = _syncJobsList.Width;
                int h = _syncJobsList.Height;
                if (w <= 5 || h <= 5) return;

                DrawTerminalMesh(g, new Rectangle(0, 0, w, h), _scale, 5);

                if (!VisualFxConfig.ReducedMotionEnabled && (VisualFxConfig.FX.ScreenScanlines || VisualFxConfig.FX.ScreenHeavyGlitch))
                {
                    int scanAlpha = VisualFxConfig.FX.ScreenScanlines ? 28 : 14;
                    using var scanPen = new Pen(Color.FromArgb(scanAlpha, CAccent), 1.2f);
                    for (float sy = _scanPhase; sy < h; sy += 3.5f)
                        g.DrawLine(scanPen, 0, sy, w, sy);

                    if (VisualFxConfig.EffectiveMode != FidelityMode.Low)
                    {
                        float sweepY = ((_animFrame * 2.2f) % Math.Max(20, h));
                        using var sweepBrush = new LinearGradientBrush(
                            new RectangleF(0, sweepY - 15, w, 30),
                            Color.Transparent,
                            Color.FromArgb((int)(16 * _crtFlicker), CAccent),
                            LinearGradientMode.Vertical);
                        g.FillRectangle(sweepBrush, 0, sweepY - 15, w, 30);
                    }
                }
            };
            layout.Controls.Add(_syncJobsList, 0, 2);

            // Lower Live Tonal Telemetry Slate
            var telemetrySlate = new DoubleBufferedPanel
            {
                Dock = DockStyle.Fill,
                BackColor = CPanelBg,
                Margin = new Padding(0, S(4), 0, 0),
                Padding = new Padding(S(6)),
            };
            _telemetrySlate = telemetrySlate;
            telemetrySlate.Paint += (s, e) =>
            {
                var g = e.Graphics;
                DrawTerminalMesh(g, new Rectangle(0, 0, telemetrySlate.Width, telemetrySlate.Height), _scale, 5);
                using var pen = new Pen(CBorderSub, 1f);
                g.DrawRectangle(pen, 0, 0, telemetrySlate.Width - 1, telemetrySlate.Height - 1);
            };

            var telTable = new DoubleBufferedTableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 1,
                RowCount = 3,
                BackColor = Color.Transparent,
            };
            telTable.RowStyles.Add(new RowStyle(SizeType.Absolute, ST(24))); // Header
            telTable.RowStyles.Add(new RowStyle(SizeType.Absolute, ST(40))); // Dual monitor: Oscilloscope & Ticker
            telTable.RowStyles.Add(new RowStyle(SizeType.Percent, 100));     // Log Box

            var telHeader = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 1,
                BackColor = Color.Transparent,
            };
            telHeader.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            telHeader.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            var telTitle = new Label
            {
                Text = "📡 TONAL TRANSMISSION TELEMETRY & SYSTEM LOG",
                ForeColor = CGoldBrt,
                Font = Mono(8f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                Tag = "header",
            };
            var btnClearLog = new Button
            {
                Text = "[Clear]",
                AccessibleName = "Clear telemetry log",
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.Transparent,
                ForeColor = CTextSub,
                Font = Mono(7.5f, _scale),
                Cursor = Cursors.Hand,
                AutoSize = true,
                Anchor = AnchorStyles.Right,
                TabStop = true,
                Tag = "flat-btn",
            };
            btnClearLog.FlatAppearance.BorderSize = 0;
            btnClearLog.FlatAppearance.MouseOverBackColor = CBarBg;
            btnClearLog.Click += (_, _) => _syncLogBox?.Clear();
            telHeader.Controls.Add(telTitle, 0, 0);
            telHeader.Controls.Add(btnClearLog, 1, 0);
            telTable.Controls.Add(telHeader, 0, 0);

            var dualMonitorStrip = new DoubleBufferedTableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 1,
                BackColor = Color.Transparent,
                Margin = new Padding(0, 0, 0, S(2)),
            };
            dualMonitorStrip.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, S(180)));
            dualMonitorStrip.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            dualMonitorStrip.RowStyles.Add(new RowStyle(SizeType.Percent, 100));

            _oscilloscopePanel = new DoubleBufferedPanel
            {
                Dock = DockStyle.Fill,
                BackColor = CScreenBg,
                Margin = new Padding(0, 0, S(4), 0),
                Tag = "screen-host",
            };
            _oscilloscopePanel.Paint += (s, e) =>
            {
                var g = e.Graphics;
                bool isTx = _cachedHasActiveUpload;
                Color waveCol = isTx ? CGoldBrt : CGreen;
                float phase = VisualFxConfig.ReducedMotionEnabled ? 0f : _animFrame * 0.22f;
                DrawTonalWaveform(g, new Rectangle(0, 0, _oscilloscopePanel.Width, _oscilloscopePanel.Height), phase, waveCol, isTx, _scale);
            };
            dualMonitorStrip.Controls.Add(_oscilloscopePanel, 0, 0);

            _tickerPanel = new DoubleBufferedPanel
            {
                Dock = DockStyle.Fill,
                BackColor = CPanelBgAlt,
                Padding = new Padding(S(8), 0, S(8), 0),
                Tag = "card-alt",
            };
            _tickerPanel.Paint += (s, e) =>
            {
                var g = e.Graphics;
                using var pen = new Pen(Color.FromArgb(40, CGoldMid), 1f);
                g.DrawRectangle(pen, 0, 0, _tickerPanel.Width - 1, _tickerPanel.Height - 1);
            };

            _tickerLabel = new Label
            {
                Text = _cachedIdleMetricsText,
                ForeColor = CGreen,
                Font = Mono(7.5f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                BackColor = Color.Transparent,
                Tag = "semantic-ticker",
            };
            _tickerPanel.Controls.Add(_tickerLabel);
            dualMonitorStrip.Controls.Add(_tickerPanel, 1, 0);

            telTable.Controls.Add(dualMonitorStrip, 0, 1);

            _animTimer = new System.Windows.Forms.Timer { Interval = 1000 };
            _animTimer.Tick += (_, _) => OnAnimTimerTick();

            _syncLogBox = new RichTextBox
            {
                Dock = DockStyle.Fill,
                ReadOnly = true,
                BackColor = CScreenBg,
                ForeColor = CText,
                Font = Mono(8f, _scale),
                BorderStyle = BorderStyle.None,
                ScrollBars = RichTextBoxScrollBars.Vertical,
                AccessibleName = "Live telemetry log",
            };
            _syncLogBox.HandleCreated += (_, _) => FissalTheme.ApplyDarkScrollbars(_syncLogBox.Handle);
            telTable.Controls.Add(_syncLogBox, 0, 2);
            telemetrySlate.Controls.Add(telTable);
            layout.Controls.Add(telemetrySlate, 0, 3);

            _syncView.Controls.Add(layout);
        }

        private void ToggleTelemetryLog()
        {
            SetTelemetryLogCollapsed(!_isLogCollapsed);
        }

        private void SetTelemetryLogCollapsed(bool collapsed)
        {
            if (_syncMainLayout == null || _telemetrySlate == null) return;
            _isLogCollapsed = collapsed;
            _syncMainLayout.SuspendLayout();
            try
            {
                if (_isLogCollapsed)
                {
                    _telemetrySlate.Visible = false;
                    _syncMainLayout.RowStyles[2].Height = 100f;
                    _syncMainLayout.RowStyles[3].Height = 0f;
                    _btnToggleLog.Text = "▴ Show Log";
                }
                else
                {
                    _telemetrySlate.Visible = true;
                    _syncMainLayout.RowStyles[2].Height = 62f;
                    _syncMainLayout.RowStyles[3].Height = 38f;
                    _btnToggleLog.Text = "▾ Hide Log";
                }
            }
            finally
            {
                _syncMainLayout.ResumeLayout(true);
            }
            ResizeSyncJobCards();
        }

        private async Task ExecuteReadinessActionAsync()
        {
            if (_readinessActionMode == "pair")
            {
                if (_isCompactMode) SetCompactMode(false, persist: false);
                SwitchTab("setup");
                _txtPairingCode?.Focus();
                return;
            }

            if (_readinessActionMode == "addon")
            {
                string? live = _txtAddonEsoPath?.Text.Trim();
                if (string.IsNullOrWhiteSpace(live) || !Directory.Exists(live))
                    live = AddonInstallerService.FindEsoLiveDirectory();

                if (string.IsNullOrWhiteSpace(live) || !Directory.Exists(live))
                {
                    if (_isCompactMode) SetCompactMode(false, persist: false);
                    SwitchTab("addon");
                    return;
                }

                _btnSyncReadinessAction.Enabled = false;
                _btnSyncReadinessAction.Text = "Installing...";
                try
                {
                    string resolvedLive = live;
                    var statusBefore = await Task.Run(() => AddonInstallerService.CheckAddonInstallStatus(resolvedLive));
                    if (statusBefore.State != AddonInstallState.UpToDate)
                    {
                        await AddonInstallerService.InstallOrUpdateAddonAsync(resolvedLive);
                    }
                    if (!statusBefore.LibHistoireInstalled)
                    {
                        await AddonInstallerService.DownloadAndInstallDependencyAsync(resolvedLive, "LibHistoire", AddonInstallerService.LibHistoireDownloadUrl);
                    }
                    if (!statusBefore.LibAddonMenuInstalled)
                    {
                        await AddonInstallerService.DownloadAndInstallDependencyAsync(resolvedLive, "LibAddonMenu-2.0", AddonInstallerService.LibAddonMenuDownloadUrl);
                    }
                    if (IsDisposed) return;
                    _lastReadinessCheckUtc = DateTime.MinValue;
                    RefreshAddonView();
                    RefreshSetupView();
                    RefreshSyncView();
                    LogTelemetry("UPGRADE", "ESO Addon & required dependencies installed. Type /reloadui if ESO is running.", CGreen);
                }
                finally
                {
                    if (!IsDisposed && _btnSyncReadinessAction != null && !_btnSyncReadinessAction.IsDisposed)
                        _btnSyncReadinessAction.Enabled = true;
                }
            }
        }

        private void UpdateSyncReadinessAndMetrics(bool forceDiskCheck = false)
        {
            var nowUtc = DateTime.UtcNow;
            if ((forceDiskCheck || (nowUtc - _lastReadinessCheckUtc).TotalSeconds >= 30)
                && Interlocked.CompareExchange(ref _readinessCheckInFlight, 1, 0) == 0)
            {
                _lastReadinessCheckUtc = nowUtc;
                _ = Task.Run(() =>
                {
                    AddonStatusResult? status = null;
                    try
                    {
                        status = AddonInstallerService.CheckAddonInstallStatus();
                    }
                    catch { }
                    finally
                    {
                        Interlocked.Exchange(ref _readinessCheckInFlight, 0);
                    }

                    if (status == null || IsDisposed || !IsHandleCreated) return;
                    try
                    {
                        BeginInvoke(() => ApplyAddonReadinessStatus(status));
                    }
                    catch { }
                });
            }

            ApplyIdleMetricsText();
        }

        private void ApplyAddonReadinessStatus(AddonStatusResult status)
        {
            if (IsDisposed) return;
            string addonVer = status.InstalledVersion != null ? $"v{status.InstalledVersion}" : "Missing";
            string lhTag = status.LibHistoireInstalled ? "LibHistoire ✓" : "LibHistoire Missing";
            _cachedAddonMetricsPart = status.EsoLiveFound
                ? $"Addon: {addonVer} ({lhTag})"
                : "Addon: ESO folder not set";

            if (!_readinessDismissed && _syncReadinessBanner != null && !_syncReadinessBanner.IsDisposed)
            {
                var cfg = AppConfig.Instance;
                bool isAnon = cfg.IsAnonymousToken;
                bool isPaired = cfg.IsVerifiedPaired;

                if (!status.EsoLiveFound || status.State == AddonInstallState.NotInstalled || status.State == AddonInstallState.UpdateAvailable || !status.LibHistoireInstalled)
                {
                    _readinessActionMode = "addon";
                    string issue = !status.EsoLiveFound
                        ? "⚠ ESO Live folder not located — configure your ESO AddOns path so Fissal can sync."
                        : status.State == AddonInstallState.NotInstalled
                            ? "⚠ FissalRelay ESO Addon is not installed yet."
                            : !status.LibHistoireInstalled
                                ? "⚠ LibHistoire is missing — required for in-game guild sales history sync."
                                : $"▲ Addon update v{status.LatestVersion} is ready to install.";
                    _lblSyncReadinessText.Text = issue;
                    _lblSyncReadinessText.ForeColor = CWarn;
                    _btnSyncReadinessAction.Text = !status.EsoLiveFound ? "Configure ESO Path →" : "⚡ Install Addon & Dependencies";
                    _syncReadinessBanner.Visible = true;
                }
                else if (!isPaired)
                {
                    _readinessActionMode = "pair";
                    _lblSyncReadinessText.Text = isAnon
                        ? "● Anonymous Mode (Bank-Only) — Pair a 6-digit Discord code for full sales & raffle credit."
                        : "⚠ Device Unpaired — Enter your 6-digit Discord pairing code to start syncing.";
                    _lblSyncReadinessText.ForeColor = CGoldBrt;
                    _btnSyncReadinessAction.Text = "Pair 6-Digit Code →";
                    _syncReadinessBanner.Visible = true;
                }
                else
                {
                    _readinessActionMode = "";
                    _syncReadinessBanner.Visible = false;
                }
            }

            ApplyIdleMetricsText();
        }

        private void ApplyIdleMetricsText()
        {
            var nowUtc = DateTime.UtcNow;
            string lastSyncText;
            var lastSyncUtc = _watcher.LastCompletedSyncUtc;
            if (lastSyncUtc.HasValue)
            {
                var elapsed = nowUtc - lastSyncUtc.Value;
                if (elapsed.TotalSeconds < 60) lastSyncText = "Just now";
                else if (elapsed.TotalMinutes < 60) lastSyncText = $"{(int)elapsed.TotalMinutes}m ago";
                else if (elapsed.TotalHours < 24) lastSyncText = $"{(int)elapsed.TotalHours}h ago";
                else lastSyncText = lastSyncUtc.Value.ToLocalTime().ToString("MMM d HH:mm");
            }
            else
            {
                lastSyncText = "Awaiting /reloadui";
            }

            string watchedSummary = AppConfig.Instance.SyncMasterMerchantFiles
                ? "FissalRelay + MM (GS00–17)"
                : "FissalRelay.lua";

            _cachedIdleMetricsText = $"● Last Sync: {lastSyncText}  •  Watching: {watchedSummary}  •  {_cachedAddonMetricsPart}";
        }

        private void SeedInitialTelemetry()
        {
            LogTelemetry("SYSTEM", $"Fissal Relay client online (v{RelayVersion.Current}) • Connected to homelab lattice.", CGreen);
            LogTelemetry("HARVEST", "Continuous sales and bank deposit ingestion engine active.", CGreen);
            LogTelemetry("RECON", "In-person guild kiosk observer active on EVENT_OPEN_TRADING_HOUSE.", CGoldBrt);
            LogTelemetry("WATCH", "Monitoring ESO SavedVariables directory for live trade and raffle data.", CGreen);
        }

        private void OnAnimTimerTick()
        {
            if (IsDisposed || !Visible || WindowState == FormWindowState.Minimized) return;
            _animFrame++;

            bool reducedMotion = VisualFxConfig.ReducedMotionEnabled;
            if (!reducedMotion)
            {
                _scanPhase = (_scanPhase + 0.35f) % 4f;
                _shimmer += 0.1f;
            }

            if (!reducedMotion && VisualFxConfig.EffectiveMode != FidelityMode.Low)
            {
                float baseNoise = ((float)_rand.NextDouble() - 0.5f) * (_batchInProgress ? 0.08f : 0.04f);
                float sinRipple = (float)Math.Sin(_shimmer * 0.8f) * 0.02f;
                _crtFlicker = Math.Clamp(1.0f + baseNoise + sinRipple, 0.88f, 1.12f);
            }
            else
            {
                _crtFlicker = 1.0f;
            }

            var jobsSnapshot = _watcher.GetJobsSnapshot();
            _cachedPaintJobs = jobsSnapshot;
            bool isUploading = jobsSnapshot.Any(j => j.Status == UploadStatus.Uploading);
            if (_cachedHasActiveUpload != isUploading)
            {
                _cachedHasActiveUpload = isUploading;
                UpdateIdleTimerInterval();
            }
            bool hasError = jobsSnapshot.Any(j => j.Status == UploadStatus.Failed || j.Status == UploadStatus.Cancelled);
            bool hasUpdate = jobsSnapshot.Any(j => j.Status == UploadStatus.UpdateReady);

            if (!reducedMotion)
            {
                int targetStep = hasError ? 2 : isUploading ? 3 : 1;
                _glowStep = _glowStep > 0 ? targetStep : -targetStep;
                _glowAlpha += _glowStep;
                if (_glowAlpha >= 240) { _glowAlpha = 240; _glowStep = -targetStep; }
                if (_glowAlpha <= 40) { _glowAlpha = 40; _glowStep = targetStep; }
            }
            else
            {
                _glowAlpha = 180;
            }

            _coreColor = !_isConnected ? CBarFail
                       : hasError ? CBarFail
                       : isUploading ? CBarActive
                       : hasUpdate ? CAccent
                       : CGoldBrt;

            _auraColor = !_isConnected ? CBarFail
                       : hasError ? CBarFail
                       : isUploading ? CBarActive
                       : hasUpdate ? CAccent
                       : CGoldMid;

            bool statusRotated = false;
            if (!reducedMotion)
            {
                int tickUnits = Math.Max(1, (_animTimer?.Interval ?? 100) / 100);
                _dispWait -= tickUnits;
                if (_dispWait <= 0)
                {
                    _dispWait = 35;
                    _dispStatusIdx++;
                    statusRotated = true;
                }
            }

            var activeJob = jobsSnapshot.FirstOrDefault(j => j.Status == UploadStatus.Uploading);
            bool isLowFidelity = VisualFxConfig.EffectiveMode == FidelityMode.Low;
            bool shouldRepaintIdle = !isLowFidelity && !reducedMotion;

            if (activeJob != null || statusRotated || shouldRepaintIdle)
            {
                _titlePlatePanel?.Invalidate();
                if (_microDisplayPanel != null && _microDisplayPanel.Visible)
                    _microDisplayPanel.Invalidate();
            }

            if (_activeTabId == "sync" && !_isLogCollapsed && (activeJob != null || shouldRepaintIdle))
            {
                _oscilloscopePanel?.Invalidate();
            }

            if (activeJob == null)
            {
                int queued = jobsSnapshot.Count(j => j.Status == UploadStatus.Queued);
                if (queued > 0)
                {
                    if (_tickerLabel != null && !_tickerLabel.IsDisposed)
                    {
                        string queuedText = $"⏳ [QUEUED] {queued} file{(queued == 1 ? "" : "s")} awaiting tonal frequency window...";
                        if (_tickerLabel.Text != queuedText) _tickerLabel.Text = queuedText;
                        if (_tickerLabel.ForeColor != CWarn) _tickerLabel.ForeColor = CWarn;
                    }
                }
                else
                {
                    UpdateSyncReadinessAndMetrics(forceDiskCheck: false);
                    if (_tickerLabel != null && !_tickerLabel.IsDisposed)
                    {
                        if (_tickerLabel.Text != _cachedIdleMetricsText) _tickerLabel.Text = _cachedIdleMetricsText;
                        if (_tickerLabel.ForeColor != CGreen) _tickerLabel.ForeColor = CGreen;
                    }
                }
                return;
            }

            if (_tickerLabel != null && !_tickerLabel.IsDisposed)
            {
                int pct = (int)(activeJob.Progress * 100);
                string bar = BuildAsciiBar(activeJob.Progress, 8);
                if (reducedMotion)
                {
                    _tickerLabel.Text = $"● [TRANSMITTING] {activeJob.FileName} • {pct}% {bar} REDFUR RELAY";
                }
                else
                {
                    string[] spinners = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" };
                    string spin = spinners[_animFrame % spinners.Length];
                    string[] waves = { " ▃▅▆", "▃▅▆▇", "▅▆▇▆", "▆▇▆▅", "▇▆▅▃", "▆▅▃ ", "▅▃  ", "▃   " };
                    string wave = waves[_animFrame % waves.Length];
                    _tickerLabel.Text = $"{spin} [TRANSMITTING] {activeJob.FileName} • {pct}% {bar} {wave} REDFUR RELAY";
                }
                _tickerLabel.ForeColor = CGoldBrt;
            }

            if (isUploading && _activeTabId == "sync")
            {
                int animCycle = (_animFrame / 2) % 4;
                string waveGlyph = reducedMotion ? "•••" : (animCycle switch { 0 => "▪▫▫▫", 1 => "▫▪▫▫", 2 => "▫▫▪▫", _ => "▫▫▫▪" });

                foreach (var sc in _sessionCards.Values)
                {
                    if (sc.Session.AggregateStatus == UploadStatus.Uploading)
                    {
                        sc.HeaderPanel?.Invalidate();
                        if (sc.StatusLabel != null && !sc.StatusLabel.IsDisposed)
                        {
                            sc.StatusLabel.Text = $"⚡ TRANSMITTING {waveGlyph} ({sc.Session.DoneCount}/{sc.Session.TotalCount})";
                        }
                    }

                    foreach (var kvp in sc.FileRows)
                    {
                        if (kvp.Key.Status == UploadStatus.Uploading)
                        {
                            kvp.Value.Row.Invalidate();
                            if (kvp.Value.StatusLabel != null && !kvp.Value.StatusLabel.IsDisposed)
                            {
                                kvp.Value.StatusLabel.Text = $"⚡ TRANSMITTING {waveGlyph} {(int)(kvp.Key.Progress * 100)}%";
                            }
                        }
                    }
                }

                foreach (var kvp in _jobCards)
                {
                    if (kvp.Key.Status == UploadStatus.Uploading)
                    {
                        kvp.Value.Card.Invalidate();
                        if (kvp.Value.StatusLabel != null && !kvp.Value.StatusLabel.IsDisposed)
                        {
                            kvp.Value.StatusLabel.Text = $"⚡ TRANSMITTING {waveGlyph} {(int)(kvp.Key.Progress * 100)}%";
                        }
                    }
                }
            }
        }

        private static string BuildAsciiBar(float progress, int width)
        {
            int filled = Math.Clamp((int)(progress * width), 0, width);
            return $"[{new string('■', filled)}{new string('□', width - filled)}]";
        }

        public void LogTelemetry(string tag, string message, Color color)
        {
            if (IsDisposed || !IsHandleCreated) return;
            if (InvokeRequired)
            {
                try { BeginInvoke(() => LogTelemetry(tag, message, color)); } catch { }
                return;
            }
            if (_syncLogBox == null || _syncLogBox.IsDisposed) return;

            string ts = DateTime.Now.ToString("HH:mm:ss");
            int lineCount = _syncLogBox.GetLineFromCharIndex(_syncLogBox.TextLength);
            if (lineCount > 300)
            {
                int charIdx = _syncLogBox.GetFirstCharIndexFromLine(50);
                if (charIdx > 0)
                {
                    bool wasReadOnly = _syncLogBox.ReadOnly;
                    _syncLogBox.ReadOnly = false;
                    try
                    {
                        _syncLogBox.Select(0, charIdx);
                        _syncLogBox.SelectedText = "";
                    }
                    finally
                    {
                        _syncLogBox.ReadOnly = wasReadOnly;
                    }
                }
            }

            string tagPrefix = tag switch
            {
                "TRANSMIT" => "⚡ TRANSMIT",
                "VERIFIED" => "✓ VERIFIED",
                "BATCH" => "📦 BATCH",
                "ALERT" => "⚠ ALERT",
                "UPGRADE" => "📦 UPGRADE",
                "RECON" => "✦ RECON",
                "BANK" => "⚖ BANK",
                "ONLINE" => "● ONLINE",
                "SYSTEM" => "⚙ SYSTEM",
                "HARVEST" => "🌾 HARVEST",
                "WATCH" => "👁 WATCH",
                "REFRESH" => "🔄 REFRESH",
                "CLEARED" => "🧹 CLEARED",
                _ => tag
            };

            _syncLogBox.SelectionStart = _syncLogBox.TextLength;
            _syncLogBox.SelectionLength = 0;

            _syncLogBox.SelectionColor = CTextSub;
            _syncLogBox.AppendText($"[{ts}] ");

            _syncLogBox.SelectionColor = color;
            _syncLogBox.AppendText($"[{tagPrefix}] ");

            _syncLogBox.SelectionColor = CText;
            _syncLogBox.AppendText($"{message}\n");

            _syncLogBox.SelectionStart = _syncLogBox.TextLength;
            if (_syncLogBox.IsHandleCreated)
            {
                SendMessage(_syncLogBox.Handle, WM_VSCROLL, SB_BOTTOM, 0);
            }
            else
            {
                _syncLogBox.ScrollToCaret();
            }
        }

        private bool IsSessionExpanded(SyncSessionModel session)
        {
            if (_userCollapsedSessions.Contains(session.Id)) return false;
            if (_userExpandedSessions.Contains(session.Id)) return true;
            return session.AggregateStatus is UploadStatus.Uploading or UploadStatus.Failed;
        }

        private void RefreshSyncView()
        {
            if (IsDisposed || !IsHandleCreated) return;
            if (InvokeRequired)
            {
                try { BeginInvoke(RefreshSyncView); } catch { }
                return;
            }

            if (!Visible || WindowState == FormWindowState.Minimized) return;
            if (_isRefreshingSyncView) return;
            _isRefreshingSyncView = true;

            try
            {
                Interlocked.Exchange(ref _lastRenderedJobVersion, _watcher.CurrentJobVersion);
                var jobs = _watcher.GetJobsSnapshot();
                _cachedPaintJobs = jobs;
                int queued = jobs.Count(j => j.Status == UploadStatus.Queued);
                int uploading = jobs.Count(j => j.Status == UploadStatus.Uploading);
                int done = jobs.Count(j => j.Status == UploadStatus.Done);
                int failed = jobs.Count(j => j.Status is UploadStatus.Failed or UploadStatus.Cancelled);
                _cachedHasActiveUpload = uploading > 0;
                UpdateSyncReadinessAndMetrics(forceDiskCheck: false);
                UpdateIdleTimerInterval();

                if (uploading > 0)
                {
                    _syncStateBadge.Text = "⚡ TRANSMITTING...";
                    _syncStateBadge.ForeColor = CGoldBrt;
                }
                else if (queued > 0)
                {
                    _syncStateBadge.Text = "⏳ QUEUED";
                    _syncStateBadge.ForeColor = CWarn;
                }
                else
                {
                    bool isAnonMode = AppConfig.Instance.IsAnonymousToken;
                    _syncStateBadge.Text = isAnonMode ? "● ANON IDLE" : "● SYNC IDLE";
                    _syncStateBadge.ForeColor = isAnonMode ? CGoldBrt : CGreen;
                }

                if (uploading > 0 && !_batchInProgress)
                {
                    _batchInProgress = true;
                    LogTelemetry("BATCH", $"┌─── ⚙ INGESTION STREAM ENGAGED: {uploading + queued} file(s) queued for transmission ───", CGoldBrt);
                }
                else if (uploading == 0 && queued == 0 && _batchInProgress)
                {
                    _batchInProgress = false;
                    LogTelemetry("BATCH", $"└─── ✓ BATCH COMPLETE: All telemetry cassettes synchronized to Redfur Relay ───", CGreen);
                }

                foreach (var job in jobs)
                {
                    if (!_loggedJobStates.TryGetValue(job, out var lastStatus) || lastStatus != job.Status)
                    {
                        _loggedJobStates[job] = job.Status;
                        if (job.Status == UploadStatus.Done)
                            LogTelemetry("VERIFIED", $"{job.FileName} synchronized to Redfur Relay ({job.FileSizeDisplay})", CGreen);
                        else if (job.Status == UploadStatus.Failed)
                            LogTelemetry("ALERT", $"{job.FileName} failed: {job.ErrorMessage}", CBarFail);
                        else if (job.Status == UploadStatus.UpdateReady)
                            LogTelemetry("UPGRADE", $"{job.FileName} ready for deployment ({job.FileSizeDisplay})", CAccent);
                        else if (job.Status == UploadStatus.Uploading)
                            LogTelemetry("TRANSMIT", $"{job.FileName} uploading ({job.FileSizeDisplay})...", CGoldBrt);
                    }
                }

                if (_loggedJobStates.Count > jobs.Length + 64)
                {
                    var activeSet = new HashSet<UploadJob>(jobs);
                    var staleJobs = _loggedJobStates.Keys.Where(k => !activeSet.Contains(k)).ToList();
                    foreach (var stale in staleJobs)
                        _loggedJobStates.Remove(stale);
                }

                var updateJobs = jobs.Where(j => j.IsUpdate).ToList();
                var normalJobs = jobs.Where(j => !j.IsUpdate).OrderBy(j => j.QueuedAt).ToList();

                var sessions = new List<SyncSessionModel>();
                SyncSessionModel? currentSession = null;
                foreach (var job in normalJobs)
                {
                    if (currentSession == null || Math.Abs((currentSession.Timestamp - job.QueuedAt).TotalSeconds) > 60)
                    {
                        string sessionId = $"session_{job.QueuedAt:yyyyMMdd_HHmmss}";
                        currentSession = new SyncSessionModel
                        {
                            Id = sessionId,
                            Timestamp = job.QueuedAt,
                            Title = $"ESO DATA BATCH • {job.QueuedAt:HH:mm:ss}",
                        };
                        sessions.Add(currentSession);
                    }
                    currentSession.Jobs.Add(job);
                }

                var orderedSessions = sessions
                    .OrderBy(s => GetJobStatusPriority(s.AggregateStatus))
                    .ThenByDescending(s => s.Timestamp)
                    .ToList();

                _syncSummaryLabel.Text = _isCompactMode
                    ? $"Active: {uploading} | Synced: {done} | Errors: {failed}"
                    : $"Sessions: {sessions.Count}  |  Active: {uploading}  |  Queued: {queued}  |  Synced: {done}  |  Errors: {failed}  |  Total: {jobs.Length}";

                _syncJobsList.SuspendLayout();

                if (jobs.Length > 0)
                {
                    for (int i = _syncJobsList.Controls.Count - 1; i >= 0; i--)
                    {
                        if (Equals(_syncJobsList.Controls[i].Tag, "empty-card"))
                        {
                            var c = _syncJobsList.Controls[i];
                            _syncJobsList.Controls.RemoveAt(i);
                            c.Dispose();
                        }
                    }
                }

                var existingUpdateJobs = _jobCards.Keys.ToList();
                foreach (var ej in existingUpdateJobs)
                {
                    if (!updateJobs.Contains(ej))
                    {
                        var card = _jobCards[ej];
                        _syncJobsList.Controls.Remove(card.Card);
                        card.Card.Dispose();
                        _jobCards.Remove(ej);
                    }
                }

                foreach (var uj in updateJobs)
                {
                    if (_jobCards.TryGetValue(uj, out var cardControls))
                    {
                        UpdateJobCard(uj, cardControls);
                    }
                    else
                    {
                        var newControls = BuildJobCard(uj);
                        _jobCards.Add(uj, newControls);
                        _syncJobsList.Controls.Add(newControls.Card);
                    }
                }

                var currentSessionIds = orderedSessions.Select(s => s.Id).ToHashSet(StringComparer.OrdinalIgnoreCase);
                var existingSessionIds = _sessionCards.Keys.ToList();
                foreach (var oldId in existingSessionIds)
                {
                    if (!currentSessionIds.Contains(oldId))
                    {
                        var sc = _sessionCards[oldId];
                        _syncJobsList.Controls.Remove(sc.Card);
                        sc.Card.Dispose();
                        _sessionCards.Remove(oldId);
                    }
                }

                foreach (var session in orderedSessions)
                {
                    if (_sessionCards.TryGetValue(session.Id, out var cardControls))
                    {
                        UpdateSessionCard(session, cardControls);
                    }
                    else
                    {
                        var newControls = BuildSessionCard(session);
                        _sessionCards.Add(session.Id, newControls);
                        _syncJobsList.Controls.Add(newControls.Card);
                    }
                }

                int controlIndex = 0;
                foreach (var uj in updateJobs)
                {
                    if (_jobCards.TryGetValue(uj, out var uc))
                    {
                        if (_syncJobsList.Controls.GetChildIndex(uc.Card) != controlIndex)
                            _syncJobsList.Controls.SetChildIndex(uc.Card, controlIndex);
                        controlIndex++;
                    }
                }
                foreach (var s in orderedSessions)
                {
                    if (_sessionCards.TryGetValue(s.Id, out var sc))
                    {
                        if (_syncJobsList.Controls.GetChildIndex(sc.Card) != controlIndex)
                            _syncJobsList.Controls.SetChildIndex(sc.Card, controlIndex);
                        controlIndex++;
                    }
                }

                if (jobs.Length == 0 && _syncJobsList.Controls.Count == 0)
                {
                    var emptyCard = new DoubleBufferedPanel
                    {
                        Width = Math.Max(300, _syncJobsList.ClientSize.Width - 16),
                        Height = ST(44),
                        BackColor = CCardBg,
                        Margin = new Padding(0, 4, 0, 4),
                        Padding = new Padding(S(12), 0, S(12), 0),
                        Tag = "empty-card",
                    };
                    emptyCard.Paint += (s, e) =>
                    {
                        var g = e.Graphics;
                        using var pen = new Pen(Color.FromArgb(40, CBorderSub), 1f);
                        g.DrawRectangle(pen, 0, 0, emptyCard.Width - 1, emptyCard.Height - 1);
                    };
                    var emptyLabel = new Label
                    {
                        Text = AppConfig.Instance.IsAnonymousToken
                            ? "● Anonymous Mode (Bank-Only) active. Pair with a 6-digit code in Setup for Discord credit & full sync."
                            : "✓ All guild data synchronized with Redfur Relay. Monitoring for changes.",
                        ForeColor = CTextSub,
                        Font = Body(8.5f, _scale, FontStyle.Italic),
                        Dock = DockStyle.Fill,
                        TextAlign = ContentAlignment.MiddleLeft,
                        Tag = "sub",
                    };
                    emptyCard.Controls.Add(emptyLabel);
                    _syncJobsList.Controls.Add(emptyCard);
                }

                ResizeSyncJobCards();
                _syncJobsList.ResumeLayout(true);
            }
            finally
            {
                _isRefreshingSyncView = false;
            }
        }

        private SessionCardControls BuildSessionCard(SyncSessionModel session)
        {
            SessionCardControls controls = null!;
            var card = new DoubleBufferedPanel
            {
                BackColor = CCardBg,
                Margin = new Padding(0, 0, 0, S(8)),
                Padding = new Padding(0),
                Tag = "session-card",
                AutoSize = false,
                Height = ST(48),
            };

            card.Paint += (s, e) =>
            {
                var cur = controls?.Session ?? session;
                var g = e.Graphics;
                g.SmoothingMode = SmoothingMode.AntiAlias;

                var bounds = new Rectangle(0, 0, card.Width - 1, card.Height - 1);
                using (var bgBrush = new SolidBrush(CCardBg))
                    g.FillRectangle(bgBrush, bounds);
                DrawTerminalMesh(g, bounds, _scale, 7);

                Color borderCol = cur.AggregateStatus switch
                {
                    UploadStatus.Done => Color.FromArgb(100, CGreen),
                    UploadStatus.Uploading => CGoldBrt,
                    UploadStatus.Queued => Color.FromArgb(110, CWarn),
                    UploadStatus.Failed => Color.FromArgb(160, CBarFail),
                    _ => Color.FromArgb(70, CBorderSub)
                };

                using (var pen = new Pen(borderCol, 1.25f))
                    g.DrawRectangle(pen, bounds);

                Color accentCol = cur.AggregateStatus switch
                {
                    UploadStatus.Done => CGreen,
                    UploadStatus.Uploading => CBarActive,
                    UploadStatus.Failed => CBarFail,
                    _ => CWarn
                };

                int pillarW = S(5);
                using (var pillarBrush = new SolidBrush(accentCol))
                    g.FillRectangle(pillarBrush, 1, 1, pillarW, card.Height - 2);

                int flareAlpha = (cur.AggregateStatus == UploadStatus.Uploading && !VisualFxConfig.ReducedMotionEnabled)
                    ? (int)(50 + 20 * Math.Sin(_animFrame * 0.3f))
                    : 30;
                using (var flareBrush = new SolidBrush(Color.FromArgb(Math.Clamp(flareAlpha, 15, 80), accentCol)))
                    g.FillRectangle(flareBrush, 1 + pillarW, 1, S(8), card.Height - 2);

                DrawCornerRivets(g, card.Width, card.Height, S(6), Color.FromArgb(90, CGoldMid));
            };

            var filesContainer = new DoubleBufferedFlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = false,
                AutoScroll = true,
                FlowDirection = FlowDirection.TopDown,
                WrapContents = false,
                BackColor = CScreenBg,
                Padding = new Padding(S(10), S(4), S(10), S(6)),
                Margin = new Padding(0),
                Visible = false,
                Tag = "screen-host",
            };
            filesContainer.HandleCreated += (_, _) => FissalTheme.ApplyDarkScrollbars(filesContainer.Handle);
            filesContainer.Paint += (s, e) =>
            {
                DrawTerminalMesh(e.Graphics, new Rectangle(0, 0, filesContainer.Width, filesContainer.Height), _scale, 4);
            };

            var headerPanel = new FocusablePanelControl($"Toggle batch {session.Title}")
            {
                Dock = DockStyle.Top,
                Height = ST(48),
                BackColor = Color.Transparent,
                Padding = new Padding(S(14), S(4), S(12), S(4)),
            };

            headerPanel.Paint += (s, e) =>
            {
                var cur = controls?.Session ?? session;
                var g = e.Graphics;
                g.SmoothingMode = SmoothingMode.AntiAlias;

                if (IsSessionExpanded(cur))
                {
                    using var divPen = new Pen(Color.FromArgb(70, CGoldMid), 1f);
                    g.DrawLine(divPen, S(8), headerPanel.Height - 1, headerPanel.Width - S(8), headerPanel.Height - 1);
                }

                if (cur.AggregateStatus == UploadStatus.Uploading)
                {
                    int barH = Math.Max(3, S(3));
                    int barPadX = S(14);
                    int barY = headerPanel.Height - barH - S(2);
                    int barW = headerPanel.Width - barPadX * 2;

                    if (barW > 20)
                    {
                        using var grooveBrush = new SolidBrush(CScreenBg);
                        g.FillRectangle(grooveBrush, barPadX, barY, barW, barH);
                        using var groovePen = new Pen(Color.FromArgb(40, CGoldMid), 1f);
                        g.DrawRectangle(groovePen, barPadX, barY, barW, barH);

                        float prog = Math.Clamp(cur.AggregateProgress, 0.05f, 1f);
                        int fillW = (int)(barW * prog);
                        if (fillW > 0)
                        {
                            var fillRect = new Rectangle(barPadX, barY, fillW, barH);
                            using var plasmaBrush = new LinearGradientBrush(fillRect, CBarActive, CGoldBrt, LinearGradientMode.Horizontal);
                            g.FillRectangle(plasmaBrush, fillRect);
                        }
                    }
                }
            };

            var headerLayout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 5,
                RowCount = 2,
                BackColor = Color.Transparent,
            };
            headerLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, S(28)));
            headerLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 44));
            headerLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 32));
            headerLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 24));
            headerLayout.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            var chevronLabel = new Label
            {
                Text = "▶",
                ForeColor = CGoldBrt,
                Font = Title(10f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleCenter,
                BackColor = Color.Transparent,
                Tag = "header",
            };
            headerLayout.Controls.Add(chevronLabel, 0, 0);
            headerLayout.SetRowSpan(chevronLabel, 2);

            var titleLabel = new Label
            {
                Text = session.Title,
                ForeColor = CGoldBrt,
                Font = Mono(8.5f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                BackColor = Color.Transparent,
                Tag = "header",
            };
            headerLayout.Controls.Add(titleLabel, 1, 0);

            var subtitleLabel = new Label
            {
                Text = $"{session.TotalCount} files • {session.TotalSizeDisplay}",
                ForeColor = CTextSub,
                Font = Mono(7.5f, _scale),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                BackColor = Color.Transparent,
                Tag = "sub",
            };
            headerLayout.Controls.Add(subtitleLabel, 1, 1);

            var statusLabel = new Label
            {
                Font = Mono(8f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                BackColor = Color.Transparent,
                Tag = "semantic-session-status",
            };
            headerLayout.Controls.Add(statusLabel, 2, 0);
            headerLayout.SetRowSpan(statusLabel, 2);

            var detailLabel = new Label
            {
                Font = Body(8f, _scale),
                ForeColor = CTextSub,
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                BackColor = Color.Transparent,
                Tag = "sub",
            };
            headerLayout.Controls.Add(detailLabel, 3, 0);
            headerLayout.SetRowSpan(detailLabel, 2);

            var actionFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.RightToLeft,
                WrapContents = false,
                AutoSize = true,
                BackColor = Color.Transparent,
            };
            headerLayout.Controls.Add(actionFlow, 4, 0);
            headerLayout.SetRowSpan(actionFlow, 2);

            headerPanel.Controls.Add(headerLayout);

            void ToggleSession()
            {
                var cur = controls?.Session ?? session;
                bool isExp = IsSessionExpanded(cur);
                if (isExp)
                {
                    _userExpandedSessions.Remove(cur.Id);
                    _userCollapsedSessions.Add(cur.Id);
                }
                else
                {
                    _userCollapsedSessions.Remove(cur.Id);
                    _userExpandedSessions.Add(cur.Id);
                }
                RefreshSyncView();
            }

            headerPanel.Activated += ToggleSession;
            chevronLabel.Click += (_, _) => { headerPanel.Focus(); ToggleSession(); };
            titleLabel.Click += (_, _) => { headerPanel.Focus(); ToggleSession(); };
            subtitleLabel.Click += (_, _) => { headerPanel.Focus(); ToggleSession(); };
            statusLabel.Click += (_, _) => { headerPanel.Focus(); ToggleSession(); };
            detailLabel.Click += (_, _) => { headerPanel.Focus(); ToggleSession(); };

            card.Controls.Add(filesContainer);
            card.Controls.Add(headerPanel);
            card.Controls.SetChildIndex(headerPanel, 1);
            card.Controls.SetChildIndex(filesContainer, 0);

            controls = new SessionCardControls
            {
                Card = card,
                HeaderPanel = headerPanel,
                ChevronLabel = chevronLabel,
                TitleLabel = titleLabel,
                SubtitleLabel = subtitleLabel,
                StatusLabel = statusLabel,
                DetailLabel = detailLabel,
                ActionFlow = actionFlow,
                FilesContainer = filesContainer,
                Session = session,
            };

            UpdateSessionCard(session, controls);
            return controls;
        }

        private static int GetJobStatusPriority(UploadStatus status) => status switch
        {
            UploadStatus.Failed => 0,
            UploadStatus.Uploading => 1,
            UploadStatus.Queued or UploadStatus.Cancelled => 2,
            UploadStatus.Done => 3,
            _ => 4
        };

        private void UpdateSessionCard(SyncSessionModel session, SessionCardControls controls)
        {
            controls.Session = session;
            bool isExpanded = IsSessionExpanded(session);

            controls.HeaderPanel.AccessibleName = $"{session.Title} - {(isExpanded ? "Collapse" : "Expand")} ({session.TotalCount} files)";
            controls.ChevronLabel.Text = isExpanded ? "▼" : "▶";
            if (controls.DetailLabel != null) controls.DetailLabel.Visible = isExpanded;
            controls.TitleLabel.Text = session.Title;
            controls.SubtitleLabel.Text = $"{session.TotalCount} files • {session.TotalSizeDisplay}";
            controls.SubtitleLabel.ForeColor = isExpanded ? CTextSub : Color.FromArgb(140, CTextSub);

            int animCycle = (_animFrame / 2) % 4;
            string wave = VisualFxConfig.ReducedMotionEnabled ? "•••" : (animCycle switch { 0 => "▪▫▫▫", 1 => "▫▪▫▫", 2 => "▫▫▪▫", _ => "▫▫▫▪" });

            controls.StatusLabel.Text = session.AggregateStatus switch
            {
                UploadStatus.Uploading => $"⚡ TRANSMITTING {wave} ({session.DoneCount}/{session.TotalCount})",
                UploadStatus.Queued => $"⏳ QUEUED ({session.TotalCount} files)",
                UploadStatus.Done => $"✓ ALL SYNCHRONIZED ({session.TotalCount} files)",
                UploadStatus.Failed => $"⚠ {session.FailedCount} FAILED",
                _ => session.AggregateStatus.ToString().ToUpperInvariant()
            };
            controls.StatusLabel.ForeColor = session.AggregateStatus switch
            {
                UploadStatus.Done => CGreen,
                UploadStatus.Uploading => CBarActive,
                UploadStatus.Queued => CWarn,
                UploadStatus.Failed => CBarFail,
                _ => CTextSub
            };

            bool hasRetryBtn = controls.ActionFlow.Controls.Count > 0;
            bool needsRetryBtn = session.FailedCount > 0;
            if (hasRetryBtn != needsRetryBtn)
            {
                controls.ActionFlow.SuspendLayout();
                foreach (Control oldCtrl in controls.ActionFlow.Controls) oldCtrl.Dispose();
                controls.ActionFlow.Controls.Clear();
                if (needsRetryBtn)
                {
                    var btnRetryAll = MakeStyledButton("Retry Failed", CGoldBrt);
                    btnRetryAll.Click += (_, _) =>
                    {
                        foreach (var f in controls.Session.Jobs.Where(j => j.CanRetry))
                            _watcher.RetryJob(f);
                    };
                    controls.ActionFlow.Controls.Add(btnRetryAll);
                }
                controls.ActionFlow.ResumeLayout(true);
            }

            int headerH = ST(48);
            controls.HeaderPanel.Height = headerH;
            if (isExpanded)
            {
                controls.FilesContainer.SuspendLayout();

                var currentJobs = session.Jobs
                    .OrderBy(j => GetJobStatusPriority(j.Status))
                    .ThenBy(j => FileWatcherService.IsGsFile(j.FileName) ? 1 : 0)
                    .ThenBy(j => j.FileName, StringComparer.OrdinalIgnoreCase)
                    .ToList();
                var existingJobKeys = controls.FileRows.Keys.ToList();

                foreach (var oldJob in existingJobKeys)
                {
                    if (!currentJobs.Contains(oldJob))
                    {
                        var rowCtrl = controls.FileRows[oldJob];
                        controls.FilesContainer.Controls.Remove(rowCtrl.Row);
                        rowCtrl.Row.Dispose();
                        controls.FileRows.Remove(oldJob);
                    }
                }

                int rowH = ST(32);
                int rowGap = S(3);
                int containerInnerPad = S(14);

                for (int i = 0; i < currentJobs.Count; i++)
                {
                    var job = currentJobs[i];
                    if (controls.FileRows.TryGetValue(job, out var rowControls))
                    {
                        rowControls.Row.Height = rowH;
                        UpdateCompactFileRow(job, rowControls);
                        if (controls.FilesContainer.Controls.GetChildIndex(rowControls.Row) != i)
                        {
                            controls.FilesContainer.Controls.SetChildIndex(rowControls.Row, i);
                        }
                    }
                    else
                    {
                        var newRow = BuildCompactFileRow(job);
                        newRow.Row.Height = rowH;
                        controls.FileRows.Add(job, newRow);
                        controls.FilesContainer.Controls.Add(newRow.Row);
                        controls.FilesContainer.Controls.SetChildIndex(newRow.Row, i);
                    }
                }

                int totalFileH = currentJobs.Count * (rowH + rowGap) + containerInnerPad;
                int maxDeckH = S(250);
                int deckH = Math.Min(totalFileH, maxDeckH);
                bool needsScroll = totalFileH > maxDeckH;
                if (controls.FilesContainer.AutoScroll != needsScroll)
                    controls.FilesContainer.AutoScroll = needsScroll;

                if (!controls.FilesContainer.Visible)
                    controls.FilesContainer.Visible = true;
                controls.FilesContainer.ResumeLayout(true);

                if (controls.Card.Height != headerH + deckH)
                    controls.Card.Height = headerH + deckH;
            }
            else
            {
                if (controls.FilesContainer.Visible)
                    controls.FilesContainer.Visible = false;
                if (controls.Card.Height != headerH)
                    controls.Card.Height = headerH;
            }

            controls.Card.Invalidate();
        }

        private CompactFileRowControls BuildCompactFileRow(UploadJob job)
        {
            var row = new DoubleBufferedPanel
            {
                BackColor = CCardRowBg,
                Margin = new Padding(0, 1, 0, S(3)),
                Tag = "file-row",
            };

            row.Paint += (s, e) =>
            {
                var g = e.Graphics;
                g.SmoothingMode = SmoothingMode.AntiAlias;

                var bounds = new Rectangle(0, 0, row.Width - 1, row.Height - 1);
                Color rowBg = job.Status switch
                {
                    UploadStatus.Uploading => CPanelBgAlt,
                    UploadStatus.Failed => CErrBg,
                    _ => CCardRowBg
                };
                using (var bgBrush = new SolidBrush(rowBg))
                    g.FillRectangle(bgBrush, bounds);

                Color borderCol = job.Status switch
                {
                    UploadStatus.Uploading => Color.FromArgb(90, CGoldMid),
                    UploadStatus.Done => Color.FromArgb(40, CGreen),
                    UploadStatus.Failed => Color.FromArgb(100, CBarFail),
                    UploadStatus.Queued => Color.FromArgb(40, CWarn),
                    _ => Color.FromArgb(30, CBorderSub)
                };
                using (var borderPen = new Pen(borderCol, 1f))
                    g.DrawRectangle(borderPen, bounds);

                Color pillarCol = job.Status switch
                {
                    UploadStatus.Uploading => CBarActive,
                    UploadStatus.Done => CGreen,
                    UploadStatus.Failed => CBarFail,
                    UploadStatus.Queued => CWarn,
                    _ => CTextSub
                };

                int pillarW = S(4);
                using (var pillarBrush = new SolidBrush(pillarCol))
                    g.FillRectangle(pillarBrush, 1, 1, pillarW, row.Height - 2);

                int flareAlpha = (job.Status == UploadStatus.Uploading && !VisualFxConfig.ReducedMotionEnabled)
                    ? (int)(50 + 25 * Math.Sin(_animFrame * 0.3f))
                    : 25;
                using (var flareBrush = new SolidBrush(Color.FromArgb(Math.Clamp(flareAlpha, 15, 80), pillarCol)))
                    g.FillRectangle(flareBrush, 1 + pillarW, 1, S(6), row.Height - 2);

                if (job.Status == UploadStatus.Uploading)
                {
                    int barH = Math.Max(3, S(3));
                    int barPadX = S(12);
                    int barY = row.Height - barH - S(2);
                    int barW = row.Width - barPadX * 2;

                    if (barW > 20)
                    {
                        using var grooveBrush = new SolidBrush(CScreenBg);
                        g.FillRectangle(grooveBrush, barPadX, barY, barW, barH);
                        using var groovePen = new Pen(Color.FromArgb(40, CGoldMid), 1f);
                        g.DrawRectangle(groovePen, barPadX, barY, barW, barH);

                        float prog = Math.Clamp(job.Progress, 0.05f, 1f);
                        int fillW = (int)(barW * prog);
                        if (fillW > 0)
                        {
                            var fillRect = new Rectangle(barPadX, barY, fillW, barH);
                            using var plasmaBrush = new LinearGradientBrush(fillRect, CBarActive, CGoldBrt, LinearGradientMode.Horizontal);
                            g.FillRectangle(plasmaBrush, fillRect);
                        }
                    }
                }
            };

            var layout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 4,
                RowCount = 1,
                BackColor = Color.Transparent,
                Padding = new Padding(S(6), 0, S(6), 0),
            };
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 40));
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 25));
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 35));
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            var nameLabel = new Label
            {
                Text = "📄 " + job.FileName,
                ForeColor = CGoldBrt,
                Font = Mono(8f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                BackColor = Color.Transparent,
                Tag = "header",
            };
            layout.Controls.Add(nameLabel, 0, 0);

            var metaLabel = new Label
            {
                Text = $"{job.QueuedAt:HH:mm:ss} • {job.FileSizeDisplay}",
                ForeColor = CTextSub,
                Font = Mono(7.5f, _scale),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                BackColor = Color.Transparent,
                Tag = "sub",
            };
            layout.Controls.Add(metaLabel, 1, 0);

            var statusLabel = new Label
            {
                Font = Mono(7.5f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                BackColor = Color.Transparent,
                Tag = "semantic-row-status",
            };
            layout.Controls.Add(statusLabel, 2, 0);

            var actionFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.RightToLeft,
                WrapContents = false,
                AutoSize = true,
                BackColor = Color.Transparent,
            };
            layout.Controls.Add(actionFlow, 3, 0);

            row.Controls.Add(layout);
            row.Height = ST(32);

            var controls = new CompactFileRowControls
            {
                Row = row,
                NameLabel = nameLabel,
                MetaLabel = metaLabel,
                StatusLabel = statusLabel,
                ActionFlow = actionFlow
            };
            UpdateCompactFileRow(job, controls);
            return controls;
        }

        private void UpdateCompactFileRow(UploadJob job, CompactFileRowControls controls)
        {
            controls.NameLabel.Text = "📄 " + job.FileName;
            controls.MetaLabel.Text = $"{job.QueuedAt:HH:mm:ss} • {job.FileSizeDisplay}";

            int animCycle = (_animFrame / 2) % 4;
            string wave = VisualFxConfig.ReducedMotionEnabled ? "•••" : (animCycle switch { 0 => "▪▫▫▫", 1 => "▫▪▫▫", 2 => "▫▫▪▫", _ => "▫▫▫▪" });

            controls.StatusLabel.Text = job.Status switch
            {
                UploadStatus.Queued => "⏳ QUEUED",
                UploadStatus.Uploading => $"⚡ TRANSMITTING {wave} {(int)(job.Progress * 100)}%",
                UploadStatus.Done => "✦ SYNCHRONIZED",
                UploadStatus.Failed => string.IsNullOrWhiteSpace(job.ErrorMessage) ? "⚠ FAILED" : $"⚠ {job.ErrorMessage}",
                UploadStatus.Cancelled => "CANCELLED",
                _ => job.Status.ToString().ToUpperInvariant()
            };
            controls.StatusLabel.ForeColor = job.Status switch
            {
                UploadStatus.Done => CGreen,
                UploadStatus.Uploading => CBarActive,
                UploadStatus.Queued => CWarn,
                UploadStatus.Failed => CBarFail,
                _ => CTextSub
            };

            string neededAction = job.Status == UploadStatus.Failed ? "retry"
                : (job.Status is UploadStatus.Uploading or UploadStatus.Queued ? "cancel" : "none");
            string currentAction = controls.ActionFlow.Tag as string ?? "none";
            if (neededAction != currentAction)
            {
                controls.ActionFlow.Tag = neededAction;
                controls.ActionFlow.SuspendLayout();
                foreach (Control oldCtrl in controls.ActionFlow.Controls) oldCtrl.Dispose();
                controls.ActionFlow.Controls.Clear();
                if (neededAction == "retry")
                {
                    var btnRetry = MakeStyledButton("Retry", CGoldBrt);
                    btnRetry.Padding = new Padding(S(8), S(2), S(8), S(2));
                    btnRetry.MinimumSize = new Size(S(64), ST(22));
                    btnRetry.Height = ST(22);
                    btnRetry.Font = Mono(7f, _scale);
                    btnRetry.Click += (_, _) => _watcher.RetryJob(job);
                    controls.ActionFlow.Controls.Add(btnRetry);
                }
                else if (neededAction == "cancel")
                {
                    var btnCancel = MakeStyledButton("Cancel", CBarFail);
                    btnCancel.Padding = new Padding(S(8), S(2), S(8), S(2));
                    btnCancel.MinimumSize = new Size(S(64), ST(22));
                    btnCancel.Height = ST(22);
                    btnCancel.Font = Mono(7f, _scale);
                    btnCancel.Click += (_, _) => _watcher.CancelJob(job);
                    controls.ActionFlow.Controls.Add(btnCancel);
                }
                controls.ActionFlow.ResumeLayout(true);
            }

            controls.Row.Invalidate();
        }

        private JobCardControls BuildJobCard(UploadJob job)
        {
            var card = new DoubleBufferedPanel
            {
                BackColor = CPanelBg,
                Padding = new Padding(12, 6, 12, 6),
                Margin = new Padding(0, 0, 0, S(4)),
                Tag = "sync-card",
            };

            card.Paint += (s, e) =>
            {
                var g = e.Graphics;
                g.SmoothingMode = SmoothingMode.AntiAlias;

                var bounds = new Rectangle(0, 0, card.Width - 1, card.Height - 1);
                using (var bgBrush = new SolidBrush(CCardBg))
                    g.FillRectangle(bgBrush, bounds);
                DrawTerminalMesh(g, bounds, _scale, 7);

                Color borderCol = job.Status switch
                {
                    UploadStatus.Done => Color.FromArgb(80, CGreen),
                    UploadStatus.Uploading => CGoldBrt,
                    UploadStatus.Queued => Color.FromArgb(100, CWarn),
                    UploadStatus.UpdateReady => CAccent,
                    UploadStatus.Failed => Color.FromArgb(150, CBarFail),
                    _ => CBorderSub
                };

                using (var pen = new Pen(borderCol, 1.25f))
                    g.DrawRectangle(pen, bounds);

                Color accentCol = job.Status switch
                {
                    UploadStatus.Done => CGreen,
                    UploadStatus.Uploading => CBarActive,
                    UploadStatus.UpdateReady => CAccent,
                    UploadStatus.Failed => CBarFail,
                    _ => CWarn
                };

                int pillarW = S(4);
                using (var dotBrush = new SolidBrush(accentCol))
                    g.FillRectangle(dotBrush, 1, 1, pillarW, card.Height - 2);

                int flareAlpha = (job.Status == UploadStatus.Uploading && !VisualFxConfig.ReducedMotionEnabled)
                    ? (int)(50 + 25 * Math.Sin(_animFrame * 0.3f))
                    : 30;
                using (var flareBrush = new SolidBrush(Color.FromArgb(Math.Clamp(flareAlpha, 15, 80), accentCol)))
                    g.FillRectangle(flareBrush, 1 + pillarW, 1, S(6), card.Height - 2);

                if (job.Status == UploadStatus.Uploading)
                {
                    int barH = Math.Max(3, S(3));
                    int barPadX = S(14);
                    int barY = card.Height - barH - S(3);
                    int barW = card.Width - barPadX * 2;

                    if (barW > 20)
                    {
                        using var grooveBrush = new SolidBrush(CScreenBg);
                        g.FillRectangle(grooveBrush, barPadX, barY, barW, barH);
                        using var groovePen = new Pen(Color.FromArgb(40, CGoldMid), 1f);
                        g.DrawRectangle(groovePen, barPadX, barY, barW, barH);

                        float prog = Math.Clamp(job.Progress, 0.05f, 1f);
                        int fillW = (int)(barW * prog);
                        if (fillW > 0)
                        {
                            var fillRect = new Rectangle(barPadX, barY, fillW, barH);
                            using var plasmaBrush = new LinearGradientBrush(fillRect, CBarActive, CGoldBrt, LinearGradientMode.Horizontal);
                            g.FillRectangle(plasmaBrush, fillRect);
                        }
                    }
                }

                DrawCornerRivets(g, card.Width, card.Height, S(5), Color.FromArgb(80, CGoldMid));
            };

            var layout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 4,
                RowCount = 2,
                BackColor = Color.Transparent,
            };
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 35));
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 25));
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 40));
            layout.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            var nameLabel = new Label
            {
                Text = (job.IsUpdate ? "📦 " : "📄 ") + job.FileName,
                ForeColor = job.IsUpdate ? CAccent : CGoldBrt,
                Font = Mono(8.5f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                BackColor = Color.Transparent,
                Tag = job.IsUpdate ? "semantic-update-name" : "header",
            };
            layout.Controls.Add(nameLabel, 0, 0);

            var timeLabel = new Label
            {
                Text = $"{job.QueuedAt:HH:mm:ss} • {job.FileSizeDisplay}",
                ForeColor = CTextSub,
                Font = Mono(7.5f, _scale),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                BackColor = Color.Transparent,
                Tag = "sub",
            };
            layout.Controls.Add(timeLabel, 0, 1);

            var statusLabel = new Label
            {
                Font = Mono(8f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                BackColor = Color.Transparent,
                Tag = "semantic-job-status",
            };
            layout.Controls.Add(statusLabel, 1, 0);
            layout.SetRowSpan(statusLabel, 2);

            var detailLabel = new Label
            {
                Font = Body(8f, _scale),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                BackColor = Color.Transparent,
                Tag = "semantic-job-detail",
            };
            layout.Controls.Add(detailLabel, 2, 0);
            layout.SetRowSpan(detailLabel, 2);

            var actionFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.LeftToRight,
                WrapContents = false,
                AutoSize = true,
                Anchor = AnchorStyles.Right,
                BackColor = Color.Transparent,
            };

            layout.Controls.Add(actionFlow, 3, 0);
            layout.SetRowSpan(actionFlow, 2);

            card.Controls.Add(layout);
            card.Height = ST(54);
            var controls = new JobCardControls { Card = card, StatusLabel = statusLabel, DetailLabel = detailLabel, ActionFlow = actionFlow };
            UpdateJobCard(job, controls);
            return controls;
        }

        private void UpdateJobCard(UploadJob job, JobCardControls controls)
        {
            controls.StatusLabel.Text = job.Status switch
            {
                UploadStatus.Queued => "⏳ QUEUED",
                UploadStatus.Uploading => $"⚡ UPLOADING {(int)(job.Progress * 100)}%",
                UploadStatus.Done => "✓ SYNCHRONIZED",
                UploadStatus.UpdateReady => "📦 UPDATE READY",
                UploadStatus.Failed => "⚠ FAILED",
                UploadStatus.Cancelled => "CANCELLED",
                _ => job.Status.ToString().ToUpperInvariant()
            };
            controls.StatusLabel.ForeColor = job.Status switch
            {
                UploadStatus.Done => CGreen,
                UploadStatus.Uploading => CGoldBrt,
                UploadStatus.Queued => CWarn,
                UploadStatus.UpdateReady => CAccent,
                UploadStatus.Failed => CBarFail,
                _ => CTextSub
            };
            controls.DetailLabel.Text = string.IsNullOrWhiteSpace(job.ErrorMessage)
                ? (job.Status == UploadStatus.Done ? "Verified • Synchronized to Redfur Relay" : "")
                : job.ErrorMessage;
            controls.DetailLabel.ForeColor = string.IsNullOrWhiteSpace(job.ErrorMessage) ? CTextSub : CBarFail;

            string neededJobAction = job.Status == UploadStatus.UpdateReady ? "upgrade"
                : (job.Status == UploadStatus.Failed ? "retry"
                : (job.Status is UploadStatus.Uploading or UploadStatus.Queued ? "cancel" : "none"));
            string currentJobAction = controls.ActionFlow.Tag as string ?? "none";
            if (neededJobAction != currentJobAction)
            {
                controls.ActionFlow.Tag = neededJobAction;
                controls.ActionFlow.SuspendLayout();
                foreach (Control oldCtrl in controls.ActionFlow.Controls) oldCtrl.Dispose();
                controls.ActionFlow.Controls.Clear();
                if (neededJobAction == "upgrade")
                {
                    var btnApply = MakeStyledButton("Apply Upgrade", CAccent, "btn-accent");
                    btnApply.Click += (_, _) => _applyUpdateAction(job);
                    controls.ActionFlow.Controls.Add(btnApply);
                }
                else if (neededJobAction == "retry")
                {
                    var btnRetry = MakeStyledButton("Retry", CGoldBrt);
                    btnRetry.Click += (_, _) => _watcher.RetryJob(job);
                    controls.ActionFlow.Controls.Add(btnRetry);
                }
                else if (neededJobAction == "cancel")
                {
                    var btnCancel = MakeStyledButton("Cancel", CBarFail);
                    btnCancel.Click += (_, _) => _watcher.CancelJob(job);
                    controls.ActionFlow.Controls.Add(btnCancel);
                }
                controls.ActionFlow.ResumeLayout(true);
            }

            controls.Card.Height = ST(54);
            controls.Card.Invalidate();
        }

        private void ResizeSyncJobCards()
        {
            if (_isResizingSyncCards || _syncJobsList == null || _syncJobsList.IsDisposed) return;
            _isResizingSyncCards = true;
            try
            {
                int targetWidth = Math.Max(200, _syncJobsList.ClientSize.Width - S(20));
                foreach (Control ctrl in _syncJobsList.Controls)
                {
                    if (Equals(ctrl.Tag, "session-card") || Equals(ctrl.Tag, "sync-card") || Equals(ctrl.Tag, "empty-card"))
                    {
                        if (ctrl.Width != targetWidth)
                            ctrl.Width = targetWidth;
                    }
                }

                foreach (var jc in _jobCards.Values)
                {
                    if (jc.Card.Height != ST(54))
                        jc.Card.Height = ST(54);
                    foreach (Control act in jc.ActionFlow.Controls)
                    {
                        if (act is Button btn && !btn.IsDisposed)
                        {
                            btn.Padding = new Padding(S(12), S(5), S(12), S(5));
                            btn.MinimumSize = new Size(S(80), ST(26));
                        }
                    }
                }

                foreach (var sc in _sessionCards.Values)
                {
                    foreach (Control act in sc.ActionFlow.Controls)
                    {
                        if (act is Button btn && !btn.IsDisposed)
                        {
                            btn.Padding = new Padding(S(12), S(5), S(12), S(5));
                            btn.MinimumSize = new Size(S(80), ST(26));
                        }
                    }
                    int rowWidth = Math.Max(180, sc.FilesContainer.ClientSize.Width - S(16));
                    int rowH = ST(32);
                    var compactBtnPad = new Padding(S(8), S(2), S(8), S(2));
                    var compactBtnMin = new Size(S(64), ST(22));
                    foreach (var rowCtrl in sc.FileRows.Values)
                    {
                        if (rowCtrl.Row.Width != rowWidth)
                            rowCtrl.Row.Width = rowWidth;
                        if (rowCtrl.Row.Height != rowH)
                            rowCtrl.Row.Height = rowH;
                        foreach (Control act in rowCtrl.ActionFlow.Controls)
                        {
                            if (act is Button btn && !btn.IsDisposed)
                            {
                                btn.Padding = compactBtnPad;
                                btn.MinimumSize = compactBtnMin;
                                btn.Height = compactBtnMin.Height;
                            }
                        }
                    }

                    int headerH = ST(48);
                    sc.HeaderPanel.Height = headerH;
                    if (IsSessionExpanded(sc.Session))
                    {
                        int rowGap = S(3);
                        int containerInnerPad = S(14);
                        int totalFileH = sc.Session.Jobs.Count * (rowH + rowGap) + containerInnerPad;
                        int maxDeckH = S(250);
                        int deckH = Math.Min(totalFileH, maxDeckH);
                        bool needsScroll = totalFileH > maxDeckH;
                        if (sc.FilesContainer.AutoScroll != needsScroll)
                            sc.FilesContainer.AutoScroll = needsScroll;

                        if (sc.Card.Height != headerH + deckH)
                            sc.Card.Height = headerH + deckH;
                    }
                    else
                    {
                        if (sc.Card.Height != headerH)
                            sc.Card.Height = headerH;
                    }
                }
            }
            finally
            {
                _isResizingSyncCards = false;
            }
        }
    }
}
