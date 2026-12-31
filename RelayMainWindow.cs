using System;
using System.Collections.Generic;
using System.Collections.Immutable;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using static RedfurSync.FissalTheme;

namespace RedfurSync
{
    internal sealed class DoubleBufferedPanel : Panel
    {
        public DoubleBufferedPanel()
        {
            DoubleBuffered = true;
            SetStyle(ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.OptimizedDoubleBuffer |
                     ControlStyles.ResizeRedraw, true);
            UpdateStyles();
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            if (BackColor != Color.Transparent)
            {
                using var brush = new SolidBrush(BackColor);
                e.Graphics.FillRectangle(brush, ClientRectangle);
            }
            else
            {
                base.OnPaintBackground(e);
            }
        }
    }

    internal sealed class DoubleBufferedTableLayoutPanel : TableLayoutPanel
    {
        public DoubleBufferedTableLayoutPanel()
        {
            DoubleBuffered = true;
            SetStyle(ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.OptimizedDoubleBuffer |
                     ControlStyles.ResizeRedraw, true);
            UpdateStyles();
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            if (BackColor != Color.Transparent)
            {
                using var brush = new SolidBrush(BackColor);
                e.Graphics.FillRectangle(brush, ClientRectangle);
            }
            else
            {
                base.OnPaintBackground(e);
            }
        }
    }

    internal sealed class DoubleBufferedFlowLayoutPanel : FlowLayoutPanel
    {
        public DoubleBufferedFlowLayoutPanel()
        {
            DoubleBuffered = true;
            SetStyle(ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.OptimizedDoubleBuffer |
                     ControlStyles.ResizeRedraw, true);
            UpdateStyles();
        }

        protected override void OnPaintBackground(PaintEventArgs e)
        {
            if (BackColor != Color.Transparent)
            {
                using var brush = new SolidBrush(BackColor);
                e.Graphics.FillRectangle(brush, ClientRectangle);
            }
            else
            {
                base.OnPaintBackground(e);
            }
        }
    }

    public sealed partial class RelayMainWindow : Form
    {
        [DllImport("user32.dll")] private static extern bool ReleaseCapture();
        [DllImport("user32.dll")] private static extern IntPtr SendMessage(IntPtr hWnd, int msg, int wParam, int lParam);
        private const int WM_VSCROLL = 0x0115;
        private const int SB_BOTTOM = 7;
        private const int WM_DPICHANGED = 0x02E0;
        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hWnd);

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT
        {
            public int Left;
            public int Top;
            public int Right;
            public int Bottom;
        }

        private readonly FileWatcherService _watcher;
        private readonly Action<UploadJob> _applyUpdateAction;
        private readonly Action? _requestCompactWindow;
        private readonly Action<bool>? _notifyStartupChanged;
        private readonly Action<bool>? _notifySilentSyncChanged;
        private float _scale = 1f;
        private ToolTip? _winToolTip;

        // Top-level layout
        private DoubleBufferedTableLayoutPanel _rootLayout = null!;
        private DoubleBufferedTableLayoutPanel _headerConsole = null!;
        private FlowLayoutPanel? _rightDeck;
        private Panel _navRail = null!;
        private Button? _askFissalBtn;
        private Panel _contentHost = null!;

        // Vacuum tube & micro-display CRT marquee state
        private readonly Random _rand = new();
        private int _glowAlpha = 140;
        private int _glowStep = 2;
        private Color _coreColor = CGoldBrt;
        private Color _auraColor = CGoldMid;
        private float _crtFlicker = 1.0f;
        private float _scanPhase = 0f;
        private float _shimmer = 0f;
        private int _dispStatusIdx = 0;
        private int _dispWait = 35;
        private DoubleBufferedPanel? _titlePlatePanel;
        private DoubleBufferedPanel? _microDisplayPanel;
        private FocusablePanelControl? _navBadgePanel;
        private Font? _navFontRegular;
        private Font? _navFontBold;
        private Font? _headerTitleFont;
        private Font? _headerSubFont;
        private Font? _microDispFont;
        private Font? _badgeTitleFont;
        private Font? _badgeSubFont;
        private Font? _badgeStatusFont;
        private ImmutableArray<UploadJob> _cachedPaintJobs = ImmutableArray<UploadJob>.Empty;
        private bool _cachedHasActiveUpload = false;
        private float _lastAppliedTextScale = 1f;
        private readonly Dictionary<Control, (string familyName, float basePxAt1x, FontStyle style)> _baseControlFonts = new();
        private volatile bool _isWindowActiveVisible;
        private int _readinessCheckInFlight;
        private System.Windows.Forms.Timer? _scaleSaveTimer;
        private bool _suppressFidelityEvent;
        private float _savedAppScale = 1.0f;

        // Nav buttons
        private readonly List<(string id, Panel panel, Button btn, Panel viewPanel)> _navItems = new();
        private string _activeTabId = "sync";

        // View Panels
        private Panel _syncView = null!;
        private Panel _addonView = null!;
        private Panel _setupView = null!;
        private Panel _themesView = null!;
        private Panel _diagnosticsView = null!;

        // ── 1. Sync View Controls ──
        private DoubleBufferedFlowLayoutPanel _syncJobsList = null!;
        private Label _syncSummaryLabel = null!;
        private Label _syncStateBadge = null!;
        private Button _btnRefreshJobs = null!;
        private Button _btnClearCompleted = null!;
        private Button _btnToggleLog = null!;
        private DoubleBufferedTableLayoutPanel _syncMainLayout = null!;
        private DoubleBufferedPanel _telemetrySlate = null!;
        private bool _isLogCollapsed = false;
        private bool _logWasCollapsedBeforeCompact = false;
        private Panel _syncReadinessBanner = null!;
        private Label _lblSyncReadinessText = null!;
        private Button _btnSyncReadinessAction = null!;
        private bool _readinessDismissed = false;
        private string _readinessActionMode = "";
        private DateTime _lastReadinessCheckUtc = DateTime.MinValue;
        private string _cachedAddonMetricsPart = "Addon: Checking...";
        private string _cachedIdleMetricsText = "● Last Sync: Never (awaiting /reloadui)  •  Watching: FissalRelay.lua";
        private RichTextBox _syncLogBox = null!;
        private DoubleBufferedPanel? _oscilloscopePanel;
        private readonly Dictionary<UploadJob, UploadStatus> _loggedJobStates = new();
        private bool _isRefreshingSyncView = false;
        private bool _isResizingSyncCards = false;
        private readonly Dictionary<UploadJob, JobCardControls> _jobCards = new();
        private readonly HashSet<string> _userCollapsedSessions = new(StringComparer.OrdinalIgnoreCase);
        private readonly HashSet<string> _userExpandedSessions = new(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, SessionCardControls> _sessionCards = new(StringComparer.OrdinalIgnoreCase);
        private System.Windows.Forms.Timer? _animTimer;
        private int _animFrame = 0;
        private Label _tickerLabel = null!;
        private Panel _tickerPanel = null!;
        private bool _batchInProgress = false;
        private bool _isConnected = true;
        private readonly SynchronizationContext? _syncContext;
        private readonly System.Threading.Timer? _syncCoalesceTimer;
        private long _lastRenderedJobVersion = -1;

        // ── Compact Mode State ──
        private bool _isCompactMode = false;
        private Size _normalSize;
        private Point? _normalLocation;
        private DwemerCircularButtonControl? _compactToggleBtn;
        private TableLayoutPanel? _themesLayout;
        private TableLayoutPanel? _diagLayout;

        // ── 2. ESO Addon Controls ──
        private Label _lblAddonStatusBadge = null!;
        private Label _lblAddonStatusDetail = null!;
        private Label _lblAddonInstalledVer = null!;
        private Label _lblAddonLatestVer = null!;
        private TextBox _txtAddonEsoPath = null!;
        private Label _lblLibHistoireStatus = null!;
        private Button _btnInstallLibHistoire = null!;
        private Label _lblLibAddonMenuStatus = null!;
        private Button _btnInstallLibAddonMenu = null!;
        private Label _lblTtcStatus = null!;
        private Button _btnInstallOrUpdateAddon = null!;
        private Button _btnBrowseEsoPath = null!;
        private Button _btnRefreshAddon = null!;
        private Button _btnOpenAddonFolder = null!;
        private Button _btnOpenSavedVars = null!;
        private Button _btnUpdateTtcPriceTable = null!;
        private Label _lblSetupAddonStatus = null!;
        private TableLayoutPanel? _addonLayout;
        private TableLayoutPanel? _setupLayout;
        private int _addonRefreshSeq;
        private int _setupRefreshSeq;

        // ── 3. Setup Controls ──
        private TextBox _txtDisplayName = null!;
        private TextBox _txtPairingCode = null!;
        private TextBox _txtServerUrl = null!;
        private Label _lblPairingStatus = null!;
        private Label _lblDeviceInfo = null!;
        private DwemerToggleControl _tglRunOnStartup = null!;
        private DwemerToggleControl _tglSilentSync = null!;
        private DwemerToggleControl _tglSyncMm = null!;
        private bool _suppressPrefToggleEvents = false;
        private Button _btnPairDevice = null!;
        private Button _btnSaveSetup = null!;
        private Button _btnTestConnection = null!;

        // ── 4. Themes View Controls ──
        private FlowLayoutPanel _themeCardsHost = null!;
        private ComboBox _fidelityCombo = null!;
        private TrackBar _scaleTrackBar = null!;
        private Label _scaleValueLabel = null!;

        // ── 5. Diagnostics Controls ──
        private RichTextBox _diagLogBox = null!;
        private Label _watcherStatusLabel = null!;
        private Label _esoPathLabel = null!;
        private Label _configPathLabel = null!;
        private Button _btnOpenConfigDir = null!;
        private Button _btnOpenConfigFile = null!;
        private Button _btnRestartWatcher = null!;

        private float TextHeightScale => Math.Clamp(FissalTheme.GlobalTextScale, 0.75f, 1.75f);
        private int S(int basePx) => (int)Math.Round(basePx * _scale);
        private int ST(int basePx) => (int)Math.Round(basePx * _scale * Math.Max(1.0f, TextHeightScale));

        public RelayMainWindow(
            FileWatcherService watcher,
            Action<UploadJob> applyUpdateAction,
            Action? requestCompactWindow = null,
            Action<bool>? notifyStartupChanged = null,
            Action<bool>? notifySilentSyncChanged = null)
        {
            _watcher = watcher;
            _applyUpdateAction = applyUpdateAction;
            _requestCompactWindow = requestCompactWindow;
            _notifyStartupChanged = notifyStartupChanged;
            _notifySilentSyncChanged = notifySilentSyncChanged;
            _syncContext = SynchronizationContext.Current;
            _syncCoalesceTimer = new System.Threading.Timer(OnSyncCoalesceTick, null, Timeout.Infinite, Timeout.Infinite);
            _lastAppliedTextScale = FissalTheme.GlobalTextScale;
            _savedAppScale = AppConfig.Instance.AppScale;
            _winToolTip = new ToolTip { InitialDelay = 250, ReshowDelay = 100, ShowAlways = true };

            SetStyle(ControlStyles.AllPaintingInWmPaint |
                     ControlStyles.UserPaint |
                     ControlStyles.OptimizedDoubleBuffer |
                     ControlStyles.ResizeRedraw, true);

            AutoScaleMode = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = CBg;
            ForeColor = CText;
            ShowInTaskbar = true;
            KeyPreview = true;
            Text = "Fissal Relay // Dwemer Tonal Terminal";

            // Ensure handle is created BEFORE querying per-monitor DPI via GetScale(Handle)
            CreateHandle();
            float winScale = GetScale(Handle);
            _scale = winScale > 0 ? winScale : FissalTheme.GetSystemScale();

            int baseW = 1060;
            int baseH = 690;
            int initialW = S(baseW);
            int initialH = S(baseH);

            var activeScreen = Screen.FromHandle(Handle) ?? Screen.FromPoint(Cursor.Position) ?? Screen.PrimaryScreen;
            int minW = S(920);
            int minH = S(580);
            if (activeScreen != null)
            {
                var work = activeScreen.WorkingArea;
                if (initialW > work.Width * 0.94f) initialW = (int)(work.Width * 0.94f);
                if (initialH > work.Height * 0.94f) initialH = (int)(work.Height * 0.94f);
                minW = Math.Min(minW, Math.Max(480, work.Width - 16));
                minH = Math.Min(minH, Math.Max(360, work.Height - 16));
            }

            MinimumSize = new Size(minW, minH);
            Size = new Size(initialW, initialH);

            FissalTheme.SetTheme(AppConfig.Instance.Theme);
            _coreColor = CGoldBrt;
            _auraColor = CGoldMid;

            SuspendLayout();
            try
            {
                BuildShell();
                BuildViewPanels();
                SwitchTab("sync");
            }
            finally
            {
                ResumeLayout(true);
            }

            _watcher.JobsChanged += OnWatcherJobsChanged;
            _watcher.ConnectionChecked += OnWatcherConnectionChecked;
            FissalTheme.ThemeChanged += OnGlobalThemeChanged;
            AppConfig.SettingsChanged += OnAppConfigSettingsChanged;

            KeyDown += (_, e) =>
            {
                if (e.KeyCode == Keys.Escape && _isCompactMode)
                {
                    e.Handled = true;
                    SetCompactMode(false, persist: true);
                }
                else if (e.Control && e.KeyCode == Keys.M)
                {
                    e.Handled = true;
                    ToggleCompactMode();
                }
            };

            Shown += (_, _) =>
            {
                _isWindowActiveVisible = Visible && WindowState != FormWindowState.Minimized;
                RefreshAllViews();
                SeedInitialTelemetry();
                ApplyDarkModeScrollbars();
                UpdateIdleTimerInterval();
            };

            FormClosing += (s, e) =>
            {
                if (e.CloseReason == CloseReason.UserClosing)
                {
                    e.Cancel = true;
                    Hide(); // Minimize to system tray
                }
            };
        }

        private void RebuildCachedPaintFonts()
        {
            // All fonts come from FissalTheme's centralized HFONT pool — do NOT dispose pooled fonts.
            _headerTitleFont = Title(12f, _scale, FontStyle.Bold);
            _headerSubFont = Mono(7.2f, _scale, FontStyle.Bold);
            _microDispFont = Mono(8.2f, _scale, FontStyle.Bold);
            _badgeTitleFont = Mono(8f, _scale, FontStyle.Bold);
            _badgeSubFont = Mono(7f, _scale, FontStyle.Regular);
            _badgeStatusFont = Mono(7f, _scale, FontStyle.Bold);
            _navFontRegular = Body(8.5f, _scale, FontStyle.Regular);
            _navFontBold = Body(8.5f, _scale, FontStyle.Bold);
        }

        public void UpdateIdleTimerInterval()
        {
            if (_animTimer == null || IsDisposed) return;

            bool shouldRun = Visible && WindowState != FormWindowState.Minimized;
            if (!shouldRun)
            {
                if (_animTimer.Enabled) _animTimer.Stop();
                return;
            }

            if (VisualFxConfig.ReducedMotionEnabled && !_cachedHasActiveUpload)
            {
                if (_animTimer.Enabled) _animTimer.Stop();
                return;
            }

            int targetMs = _cachedHasActiveUpload
                ? (VisualFxConfig.ReducedMotionEnabled ? 350 : 100)
                : VisualFxConfig.EffectiveMode switch
                {
                    FidelityMode.High => 500,
                    FidelityMode.Low => 2000,
                    _ => 1000,
                };

            if (_animTimer.Interval != targetMs)
                _animTimer.Interval = targetMs;

            if (!_animTimer.Enabled)
                _animTimer.Start();
        }

        protected override void OnVisibleChanged(EventArgs e)
        {
            base.OnVisibleChanged(e);
            _isWindowActiveVisible = !IsDisposed && IsHandleCreated && Visible && WindowState != FormWindowState.Minimized;
            UpdateIdleTimerInterval();
            if (_isWindowActiveVisible && Interlocked.Read(ref _lastRenderedJobVersion) != _watcher.CurrentJobVersion)
            {
                RefreshSyncView();
            }
        }

        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            _isWindowActiveVisible = !IsDisposed && IsHandleCreated && Visible && WindowState != FormWindowState.Minimized;
            UpdateIdleTimerInterval();
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                _isWindowActiveVisible = false;
                _syncCoalesceTimer?.Dispose();
                _scaleSaveTimer?.Stop();
                _scaleSaveTimer?.Dispose();
                _animTimer?.Stop();
                _animTimer?.Dispose();
                _winToolTip?.Dispose();
                _watcher.JobsChanged -= OnWatcherJobsChanged;
                _watcher.ConnectionChecked -= OnWatcherConnectionChecked;
                FissalTheme.ThemeChanged -= OnGlobalThemeChanged;
                AppConfig.SettingsChanged -= OnAppConfigSettingsChanged;
            }
            base.Dispose(disposing);
        }

        private void OnAppConfigSettingsChanged()
        {
            if (IsDisposed || !IsHandleCreated) return;
            if (InvokeRequired)
            {
                try { BeginInvoke(OnAppConfigSettingsChanged); } catch { }
                return;
            }

            var cfg = AppConfig.Instance;
            _savedAppScale = cfg.AppScale;
            if (_fidelityCombo != null && !_fidelityCombo.IsDisposed)
            {
                int idx = (int)cfg.VisualFidelity;
                if (idx >= 0 && idx < _fidelityCombo.Items.Count && _fidelityCombo.SelectedIndex != idx)
                {
                    _suppressFidelityEvent = true;
                    try { _fidelityCombo.SelectedIndex = idx; }
                    finally { _suppressFidelityEvent = false; }
                }
            }
            if (_scaleTrackBar != null && !_scaleTrackBar.IsDisposed)
            {
                int scaleVal = Math.Clamp((int)Math.Round(cfg.AppScale * 100), _scaleTrackBar.Minimum, _scaleTrackBar.Maximum);
                if (_scaleTrackBar.Value != scaleVal)
                {
                    _scaleTrackBar.Value = scaleVal;
                    if (_scaleValueLabel != null && !_scaleValueLabel.IsDisposed)
                        _scaleValueLabel.Text = $"{scaleVal}%";
                }
            }
            ApplyDynamicTextScale();
            RefreshPreferencesControls();
            UpdateIdleTimerInterval();
        }

        public void NavigateToTab(string tabId)
        {
            if (IsDisposed) return;
            if (InvokeRequired)
            {
                if (!IsHandleCreated) return;
                try { BeginInvoke(() => NavigateToTab(tabId)); } catch { }
                return;
            }
            SwitchTab(tabId);
            if (!Visible)
            {
                Show();
            }
            if (tabId == "sync" && Interlocked.Read(ref _lastRenderedJobVersion) != _watcher.CurrentJobVersion)
            {
                RefreshSyncView();
            }
            if (WindowState == FormWindowState.Minimized)
            {
                WindowState = FormWindowState.Normal;
            }
            TopMost = true;
            Activate();
            BringToFront();
            TopMost = false;
            try { SetForegroundWindow(Handle); } catch { }
        }

        // ── Window Resizing, Frame & Per-Monitor DPI Handling ────────────────
        protected override void WndProc(ref Message m)
        {
            const int WM_NCHITTEST = 0x0084;
            int resizeGrip = Math.Max(6, S(8));

            if (m.Msg == WM_DPICHANGED)
            {
                int newDpi = (int)((m.WParam.ToInt64() >> 16) & 0xFFFF);
                if (newDpi > 0)
                {
                    float nextScale = newDpi / 96f;
                    if (Math.Abs(nextScale - _scale) > 0.01f)
                    {
                        float oldScale = _scale;
                        _scale = nextScale;
                        if (m.LParam != IntPtr.Zero)
                        {
                            var suggested = Marshal.PtrToStructure<RECT>(m.LParam);
                            int sw = Math.Max(320, suggested.Right - suggested.Left);
                            int sh = Math.Max(240, suggested.Bottom - suggested.Top);
                            var suggestedRect = new Rectangle(suggested.Left, suggested.Top, sw, sh);
                            UpdateMinimumSizeForScale(Screen.FromRectangle(suggestedRect));
                            SetBounds(suggested.Left, suggested.Top, sw, sh);
                        }
                        else
                        {
                            UpdateMinimumSizeForScale(Screen.FromHandle(Handle));
                        }
                        ApplyDpiRescale(oldScale, nextScale);
                    }
                }
                m.Result = IntPtr.Zero;
                return;
            }

            base.WndProc(ref m);

            if (m.Msg == WM_NCHITTEST && WindowState != FormWindowState.Maximized)
            {
                long lp = m.LParam.ToInt64();
                int x = unchecked((short)(lp & 0xFFFF));
                int y = unchecked((short)((lp >> 16) & 0xFFFF));
                var pt = PointToClient(new Point(x, y));
                bool left = pt.X <= resizeGrip;
                bool right = pt.X >= ClientSize.Width - resizeGrip;
                bool top = pt.Y <= resizeGrip;
                bool bottom = pt.Y >= ClientSize.Height - resizeGrip;

                if (left && top) m.Result = (IntPtr)13;
                else if (right && top) m.Result = (IntPtr)14;
                else if (left && bottom) m.Result = (IntPtr)16;
                else if (right && bottom) m.Result = (IntPtr)17;
                else if (left) m.Result = (IntPtr)10;
                else if (right) m.Result = (IntPtr)11;
                else if (top) m.Result = (IntPtr)12;
                else if (bottom) m.Result = (IntPtr)15;
            }
        }

        private void UpdateMinimumSizeForScale(Screen? targetScreen = null)
        {
            var scr = targetScreen ?? Screen.FromHandle(Handle) ?? Screen.PrimaryScreen;
            int minW = _isCompactMode ? S(400) : S(920);
            int minH = _isCompactMode ? S(300) : S(580);
            if (scr != null)
            {
                var wa = scr.WorkingArea;
                minW = Math.Min(minW, Math.Max(_isCompactMode ? 320 : 480, wa.Width - 16));
                minH = Math.Min(minH, Math.Max(_isCompactMode ? 240 : 360, wa.Height - 16));
            }
            MinimumSize = new Size(minW, minH);
        }

        private void ApplyDpiRescale(float oldScale, float newScale)
        {
            if (IsDisposed || oldScale <= 0f || newScale <= 0f) return;
            float ratio = newScale / oldScale;
            SuspendLayout();
            try
            {
                RebuildCachedPaintFonts();
                RescaleControlFontsForDpiRecursive(this, ratio);
                foreach (var item in _navItems)
                {
                    item.btn.Font = item.id == _activeTabId ? _navFontBold : _navFontRegular;
                }
                ReflowScaledContainers();
                PopulateThemeCards();
                ResizeSyncJobCards();
            }
            finally
            {
                ResumeLayout(true);
            }
            Invalidate(true);
        }

        private void RescaleControlFontsForDpiRecursive(Control parent, float ratio)
        {
            foreach (Control c in parent.Controls)
            {
                bool isNavBtn = _navItems.Any(n => ReferenceEquals(n.btn, c));
                if (!isNavBtn && c.Font != null)
                {
                    if (!_baseControlFonts.TryGetValue(c, out var info))
                    {
                        float currentPx = c.Font.Unit == GraphicsUnit.Pixel
                            ? c.Font.Size
                            : c.Font.SizeInPoints * (96f / 72f);
                        float basePx = currentPx / Math.Max(0.5f, _lastAppliedTextScale);
                        info = (c.Font.Name, basePx, c.Font.Style);
                        c.Disposed += (_, _) => _baseControlFonts.Remove(c);
                    }

                    var scaled = (info.familyName, info.basePxAt1x * ratio, info.style);
                    _baseControlFonts[c] = scaled;
                    var prevFont = c.Font;
                    c.Font = FissalTheme.GetPooledFontByFamilyPx(scaled.familyName, scaled.Item2 * _lastAppliedTextScale, scaled.style);
                    if (!ReferenceEquals(prevFont, parent.Font)
                        && !ReferenceEquals(prevFont, Font)
                        && !FissalTheme.IsPooledOrSystemFont(prevFont))
                    {
                        try { prevFont.Dispose(); } catch { }
                    }
                }

                if (c.HasChildren)
                    RescaleControlFontsForDpiRecursive(c, ratio);
            }
        }

        private void BuildShell()
        {
            RebuildCachedPaintFonts();
            _rootLayout = new DoubleBufferedTableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 2,
                BackColor = CBg,
                Padding = new Padding(S(12), S(10), S(12), S(10)),
            };
            _rootLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, S(204))); // Nav rail
            _rootLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));     // Content area
            _rootLayout.RowStyles.Add(new RowStyle(SizeType.Absolute, ST(80)));       // Authentic Dwemer header console
            _rootLayout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));           // Body

            _rootLayout.Paint += (s, e) =>
            {
                DrawTerminalChassis(e.Graphics, _rootLayout.Width, _rootLayout.Height, _scale);
            };

            // ── 1. Unified Master Header Console (Row 0) ──
            _headerConsole = new DoubleBufferedTableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 3,
                RowCount = 1,
                BackColor = CHeaderBottom,
                Margin = new Padding(S(4)),
                Padding = new Padding(S(8), S(4), S(8), S(4)),
            };
            _headerConsole.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, S(270))); // Left Identity Plate
            _headerConsole.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));     // Center Micro-Display CRT Console
            _headerConsole.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, S(130))); // Right Window Controls
            _headerConsole.RowStyles.Add(new RowStyle(SizeType.Percent, 100));

            _headerConsole.MouseDown += OnTitleBarMouseDown;
            _headerConsole.Paint += (s, e) =>
            {
                var g = e.Graphics;
                g.SmoothingMode = SmoothingMode.AntiAlias;
                int w = _headerConsole.Width;
                int h = _headerConsole.Height;
                if (w <= 10 || h <= 10) return;

                using (var hg = new LinearGradientBrush(new Point(0, 0), new Point(0, h), CHeaderTop, CHeaderBottom))
                {
                    g.FillRectangle(hg, 0, 0, w, h);
                }

                using (var bezelEdgePen = new Pen(Color.FromArgb(50, CGoldBrt), Math.Max(2f, 3f * _scale)))
                {
                    g.DrawLine(bezelEdgePen, 0, h - S(3), w, h - S(3));
                }
                using (var bezelInnerPen = new Pen(CBorderSub, Math.Max(1.5f, 2f * _scale)))
                {
                    g.DrawLine(bezelInnerPen, 0, h - 1, w, h - 1);
                }
                using (var topPen = new Pen(Color.FromArgb(45, CGoldBrt), 1f))
                {
                    g.DrawLine(topPen, 0, 0, w, 0);
                }
                DrawCornerRivets(g, w, h, S(5), Color.FromArgb(100, CGoldMid));
            };

            // 1A. Left Identity Slate: Stamped Metallic Plate with Vacuum Tube & Title
            _titlePlatePanel = new DoubleBufferedPanel
            {
                Dock = DockStyle.Fill,
                BackColor = Color.Transparent,
                Margin = new Padding(S(2), S(6), S(4), S(6)),
                Cursor = Cursors.Default,
            };
            _titlePlatePanel.MouseDown += OnTitleBarMouseDown;
            _titlePlatePanel.Paint += (s, e) =>
            {
                var g = e.Graphics;
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;

                int w = _titlePlatePanel.Width;
                int h = _titlePlatePanel.Height;
                if (w <= 10 || h <= 10) return;

                using var platePath = FissalTheme.RoundRect(0, 0, w - 1, h - 1, S(4));
                using (var plateBg = new LinearGradientBrush(
                    new Rectangle(0, 0, w, h),
                    CScreenBg, CPanelBg, LinearGradientMode.Vertical))
                {
                    g.FillPath(plateBg, platePath);
                }

                using (var plateShadow = new Pen(CBorderSub, Math.Max(1.5f, 2f * _scale)))
                    g.DrawPath(plateShadow, platePath);

                using (var plateHi = new Pen(Color.FromArgb(40, CGoldBrt), 1f))
                    g.DrawLine(plateHi, S(4), h - 1, w - S(4), h - 1);

                // Physical Vacuum Tube / Nixie Lamp
                int tubeSize = Math.Min(h - S(10), S(38));
                int tubeX = S(10);
                int tubeY = (h - tubeSize) / 2;
                var tubeBounds = new Rectangle(tubeX, tubeY, tubeSize, tubeSize);
                FissalTheme.DrawDwemerVacuumTube(g, tubeBounds, _coreColor, _auraColor, _glowAlpha, _scale);

                // Neon Title ("Fissal Relay") using palette tokens
                float titleX = tubeBounds.Right + S(10);
                float titleY = S(6);
                int glowA = VisualFxConfig.ReducedMotionEnabled ? 50 : (int)(Math.Sin(_shimmer * 0.4f) * 35 + 65);
                var fTitle = _headerTitleFont ?? Title(12f, _scale, FontStyle.Bold);

                using (var outerGlow = new SolidBrush(Color.FromArgb(Math.Clamp(glowA, 20, 120), CGoldMid)))
                {
                    g.DrawString("Fissal Relay", fTitle, outerGlow, titleX - 1, titleY - 1);
                    g.DrawString("Fissal Relay", fTitle, outerGlow, titleX + 1, titleY + 1);
                }
                using (var coreNeon = new SolidBrush(BrightenColor(CGoldBrt, 0.35f, LightFilter.Natural)))
                {
                    g.DrawString("Fissal Relay", fTitle, coreNeon, titleX, titleY);
                }

                // Embossed Subtitle & Active Palette Badge
                float subX = titleX;
                float subY = titleY + ST(22);
                string subText = _isCompactMode
                    ? $"v{RelayVersion.Current} • COMPACT"
                    : $"Masser Matrix v{RelayVersion.Current} • [{Current.DisplayName.ToUpperInvariant()}]";
                var fSub = _headerSubFont ?? Mono(7.2f, _scale, FontStyle.Bold);

                using (var subShadow = new SolidBrush(CScreenBg))
                    g.DrawString(subText, fSub, subShadow, subX - 1, subY - 1);
                using (var subCore = new SolidBrush(Color.FromArgb(220, CGoldMid)))
                    g.DrawString(subText, fSub, subCore, subX, subY);
            };
            _headerConsole.Controls.Add(_titlePlatePanel, 0, 0);

            // 1B. Center Live Status Banner: Recessed Cathode Micro-Display Console with LED lamps
            _microDisplayPanel = new DoubleBufferedPanel
            {
                Dock = DockStyle.Fill,
                BackColor = Color.Transparent,
                Margin = new Padding(S(6)),
                Cursor = Cursors.Default,
            };
            _microDisplayPanel.MouseDown += OnTitleBarMouseDown;
            _microDisplayPanel.Paint += PaintMicroDisplay;
            _headerConsole.Controls.Add(_microDisplayPanel, 1, 0);

            // 1C. Right Window Controls Deck (Focusable, accessible circular buttons)
            var rightDeck = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.RightToLeft,
                WrapContents = false,
                BackColor = Color.Transparent,
                Margin = new Padding(0),
                Padding = new Padding(0, S(16), S(4), 0),
            };
            _rightDeck = rightDeck;
            rightDeck.MouseDown += OnTitleBarMouseDown;

            DwemerCircularButtonControl MakeCircularWinBtn(Func<string> getSymbol, Func<Color> getCapColor, string accessibleName, string tooltip, Action onClick)
            {
                int btnSize = S(26);
                var btn = new DwemerCircularButtonControl(getSymbol, getCapColor, () => _scale, accessibleName)
                {
                    Width = btnSize,
                    Height = btnSize,
                    Margin = new Padding(S(5), 0, 0, 0),
                };
                _winToolTip?.SetToolTip(btn, tooltip);
                btn.Click += (_, _) => onClick();
                return btn;
            }

            rightDeck.Controls.Add(MakeCircularWinBtn(() => "✕", () => CBarFail, "Hide window to system tray", "Hide to System Tray", () => Hide()));
            rightDeck.Controls.Add(MakeCircularWinBtn(() => "□", () => CBtnBg, "Maximize or restore window", "Maximize / Restore", () =>
            {
                if (_isCompactMode) SetCompactMode(false, persist: true);
                else WindowState = WindowState == FormWindowState.Maximized ? FormWindowState.Normal : FormWindowState.Maximized;
            }));
            rightDeck.Controls.Add(MakeCircularWinBtn(() => "—", () => CBtnBg, "Minimize window", "Minimize", () => WindowState = FormWindowState.Minimized));
            _compactToggleBtn = MakeCircularWinBtn(
                () => _isCompactMode ? "◰" : "◱",
                () => CBtnBg,
                "Toggle Compact Mode",
                "Switch between Full Terminal and Compact Mode (Ctrl+M)",
                ToggleCompactMode);
            rightDeck.Controls.Add(_compactToggleBtn);

            _headerConsole.Controls.Add(rightDeck, 2, 0);

            _rootLayout.Controls.Add(_headerConsole, 0, 0);
            _rootLayout.SetColumnSpan(_headerConsole, 2);

            // ── 2. Content Area Host (Row 1, Col 1) - Created BEFORE AddNavButton ──
            _contentHost = new Panel
            {
                Dock = DockStyle.Fill,
                BackColor = CBg,
                Margin = new Padding(0, 0, S(6), S(6)),
                Padding = new Padding(S(4)),
            };
            _rootLayout.Controls.Add(_contentHost, 1, 1);

            // ── 3. Navigation Rail (Row 1, Col 0) ──
            _navRail = new Panel
            {
                Dock = DockStyle.Fill,
                BackColor = CPanelBg,
                Margin = new Padding(S(6), 0, S(4), S(6)),
                Padding = new Padding(0, S(4), 0, S(4)),
            };
            _navRail.Paint += (s, e) =>
            {
                var g = e.Graphics;
                DrawTerminalMesh(g, new Rectangle(0, 0, _navRail.Width, _navRail.Height), _scale, 5);
                using var p = new Pen(Color.FromArgb(40, CBorderSub), 1f);
                g.DrawRectangle(p, 0, 0, _navRail.Width - 1, _navRail.Height - 1);
            };

            var navStack = new FlowLayoutPanel
            {
                Dock = DockStyle.Top,
                FlowDirection = FlowDirection.TopDown,
                WrapContents = false,
                AutoSize = true,
                BackColor = Color.Transparent,
            };

            AddNavButton(navStack, "sync",        "⚡ Live Sync & Logs", "Live file sync monitor and batch history");
            AddNavButton(navStack, "addon",       "📜 ESO Addon",        "Addon install, version sync & game path");
            AddNavButton(navStack, "setup",       "🛠️ Setup & Pairing",  "Device token, display name, and pairing code");
            AddNavButton(navStack, "themes",      "🎨 Themes & Display", "12 Terminal color palettes and UI scaling");
            AddNavButton(navStack, "diagnostics", "⚙️ Diagnostics",      "Watcher status, log viewers, and debug controls");

            // Ask Fissal launcher button in the nav rail
            var askFissalBtn = MakeStyledButton("💬 Ask Fissal...", CGoldBrt);
            askFissalBtn.AutoSize = false;
            askFissalBtn.Width = S(188);
            askFissalBtn.Height = ST(36);
            askFissalBtn.MinimumSize = new Size(S(188), ST(36));
            askFissalBtn.Margin = new Padding(S(4), S(8), S(4), S(3));
            askFissalBtn.AccessibleName = "Open Ask Fissal assistant dialog";
            askFissalBtn.Click += (_, _) =>
            {
                using var dlg = new RelayAssistantForm(_watcher);
                dlg.ShowDialog(this);
            };
            _askFissalBtn = askFissalBtn;
            navStack.Controls.Add(askFissalBtn);

            _navRail.Controls.Add(navStack);

            var navBadge = new FocusablePanelControl("Relay connection status badge - open Setup")
            {
                Dock = DockStyle.Bottom,
                Height = ST(62),
                BackColor = Color.Transparent,
                Padding = new Padding(S(8), S(4), S(8), S(4)),
            };
            _navBadgePanel = navBadge;
            navBadge.Paint += (s, e) =>
            {
                var g = e.Graphics;
                g.SmoothingMode = SmoothingMode.AntiAlias;

                int w = navBadge.Width;
                int h = navBadge.Height;
                using (var plateBg = new LinearGradientBrush(
                    new Rectangle(2, 2, Math.Max(1, w - 4), Math.Max(1, h - 4)),
                    CPanelBgAlt, CScreenBg, LinearGradientMode.Vertical))
                {
                    g.FillRectangle(plateBg, 2, 2, w - 4, h - 4);
                }

                using (var plateBorder = new Pen(Color.FromArgb(80, CBorder), 1f))
                {
                    g.DrawRectangle(plateBorder, 2, 2, w - 5, h - 5);
                }

                DrawDivider(g, S(6), w - S(6), 2, CBorderSub, CGoldBrt);

                var f1 = _badgeTitleFont ?? Mono(8f, _scale, FontStyle.Bold);
                using var b1 = new SolidBrush(CGoldBrt);
                g.DrawString("REDFUR SYNC", f1, b1, S(8), S(8));

                var f2 = _badgeSubFont ?? Mono(7f, _scale, FontStyle.Regular);
                using var b2 = new SolidBrush(CTextSub);
                g.DrawString($"v{RelayVersion.Current} • WIN-X64", f2, b2, S(8), ST(24));

                bool isAnon = AppConfig.Instance.IsAnonymousToken;
                bool isPaired = AppConfig.Instance.IsVerifiedPaired;
                string badgeStatus = isAnon ? "● ANON (BANK)" : (!isPaired ? "● UNPAIRED" : (_isConnected ? "● ONLINE" : "● OFFLINE"));
                Color badgeCol = (isAnon || !isPaired) ? CWarn : (_isConnected ? CGreen : CBarFail);

                var f3 = _badgeStatusFont ?? Mono(7f, _scale, FontStyle.Bold);
                using var b3 = new SolidBrush(badgeCol);
                g.DrawString(badgeStatus, f3, b3, S(8), ST(40));

                DrawCornerRivets(g, w - 4, h - 4, S(2), Color.FromArgb(100, CGoldMid));
            };
            navBadge.Activated += () => SwitchTab("setup");
            _navRail.Controls.Add(navBadge);
            _rootLayout.Controls.Add(_navRail, 0, 1);

            Controls.Add(_rootLayout);
        }

        private void PaintMicroDisplay(object? sender, PaintEventArgs e)
        {
            if (_microDisplayPanel == null) return;
            var g = e.Graphics;
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;

            int w = _microDisplayPanel.Width;
            int h = _microDisplayPanel.Height;
            if (w <= 10 || h <= 10) return;

            using var mcPath = FissalTheme.RoundRect(0, 0, w - 1, h - 1, S(4));
            using (var mcBg = new SolidBrush(Color.FromArgb(245, CPanelBgAlt)))
                g.FillPath(mcBg, mcPath);

            using (var mcInnerShadow = new LinearGradientBrush(
                new Rectangle(0, 0, w, h),
                Color.FromArgb(160, CBg), Color.Transparent, LinearGradientMode.Vertical))
            {
                mcInnerShadow.SetBlendTriangularShape(0.25f);
                g.FillPath(mcInnerShadow, mcPath);
            }

            using (var mcScanPen = new Pen(Color.FromArgb(16, CAccent), 1f))
            {
                for (int sy = 2; sy < h - 1; sy += 3)
                    g.DrawLine(mcScanPen, 1, sy, w - 2, sy);
            }

            using (var mcBorder = new Pen(CBorderSub, Math.Max(1.5f, 2f * _scale)))
                g.DrawPath(mcBorder, mcPath);

            using (var mcHighlight = new Pen(Color.FromArgb(50, CGoldBrt), 1f))
                g.DrawLine(mcHighlight, S(3), h - 1, w - S(3), h - 1);

            var statuses = new List<(string text, Color color, int type)>();
            int active = 0, pending = 0;
            string errorFile = "";
            bool hasError = false, hasReadyUpdate = false;

            var safeJobs = _cachedPaintJobs;
            foreach (var j in safeJobs)
            {
                if (j.Status == UploadStatus.UpdateReady) hasReadyUpdate = true;
                if (j.Status == UploadStatus.Failed || j.Status == UploadStatus.Cancelled)
                {
                    hasError = true;
                    if (string.IsNullOrEmpty(errorFile)) errorFile = j.FileName;
                }
                if (j.Status == UploadStatus.Uploading) active++;
                if (j.Status == UploadStatus.Queued) pending++;
            }

            if (!_isConnected)
                statuses.Add(("⚠ DISCONNECTED FROM REDFUR RELAY // RETRYING TONAL LINK", CBarFail, 2));
            if (hasError)
                statuses.Add(($"!! ERROR IN {errorFile.ToUpper()} !!", CBarFail, 2));
            if (hasReadyUpdate)
                statuses.Add(("!! UPDATE AVAILABLE! CHECK LOGS TO APPLY", CAccent, 3));
            if (active > 0)
            {
                var activeJobs = safeJobs.Where(j => j.Status == UploadStatus.Uploading).ToList();
                string txt = active == 1 ? $"> {activeJobs[0].FileName.ToUpper()} SYNCING" : $"> {active} FILES TRANSMITTING";
                statuses.Add((txt, CWarn, 1));
            }
            else if (pending > 0)
            {
                statuses.Add(($"# {pending} FILES PENDING TRANSMISSION", CWarn, 1));
            }

            if (statuses.Count == 0)
            {
                string dispName = AppConfig.Instance.DisplayName;
                string userStatus = AppConfig.Instance.IsAnonymousToken
                    ? "> ANONYMOUS MODE (BANK-ONLY) • PAIR IN SETUP FOR DISCORD CREDIT"
                    : (string.IsNullOrWhiteSpace(dispName) ? "" : $"> OPERATOR: {dispName.ToUpper()}");

                statuses.Add(("> STAND BY... MONITORING ESO LIVE", CAccent, 0));
                statuses.Add(("● TONAL TRANSCEIVER RESONANT • REDFUR RELAY", CGoldBrt, 0));
                if (!string.IsNullOrEmpty(userStatus)) statuses.Add((userStatus, CText, 0));
                if (safeJobs.Length > 0)
                {
                    int doneCount = safeJobs.Count(j => j.Status == UploadStatus.Done);
                    statuses.Add(($"> {doneCount} TRANSMISSIONS ARCHIVED", CGreen, 0));
                }
            }

            if (_dispStatusIdx >= statuses.Count) _dispStatusIdx = 0;
            var cur = statuses[_dispStatusIdx];
            string displayBadge = cur.text;
            Color badgeColor = cur.color;

            bool showLamps = w >= S(260);
            int lightDia = Math.Max(7, S(8));
            int lightSpacing = Math.Max(14, S(16));
            int totalLampsW = 3 * lightSpacing + lightDia + S(12);
            int lampsStartX = showLamps ? (w - totalLampsW - S(10)) : (w - S(10));
            int lampsY = (h - lightDia) / 2;

            if (showLamps)
            {
                Color[] lightColors = { CGreen, CWarn, CBarFail, CAccent };

                for (int i = 0; i < 4; i++)
                {
                    bool isLampActive = statuses.Exists(s => s.type == i);
                    bool isCurrent = cur.type == i;
                    int lx = lampsStartX + (i * lightSpacing);

                    using (var offBrush = new LinearGradientBrush(
                        new Rectangle(lx, lampsY, lightDia, lightDia),
                        DarkenColor(lightColors[i], 0.75f),
                        CScreenBg, LinearGradientMode.ForwardDiagonal))
                    {
                        g.FillEllipse(offBrush, lx, lampsY, lightDia, lightDia);
                    }

                    using (var rimPen = new Pen(Color.FromArgb(80, lightColors[i]), 1f))
                        g.DrawEllipse(rimPen, lx, lampsY, lightDia, lightDia);

                    if (isLampActive)
                    {
                        double wave = VisualFxConfig.ReducedMotionEnabled ? 0.85 : ((Math.Sin(_shimmer * 1.2) + 1.0) / 2.0);
                        int alpha = (int)((isCurrent ? wave : 0.85) * 200 + 55);
                        alpha = Math.Clamp(alpha, 60, 255);

                        using (var litBrush = new SolidBrush(Color.FromArgb(alpha, lightColors[i])))
                            g.FillEllipse(litBrush, lx + 1, lampsY + 1, lightDia - 2, lightDia - 2);

                        using (var whiteCore = new SolidBrush(Color.FromArgb(alpha, Color.White)))
                            g.FillEllipse(whiteCore, lx + lightDia / 2 - 1, lampsY + lightDia / 2 - 1, 2, 2);
                    }

                    using (var glintBrush = new SolidBrush(Color.FromArgb(isLampActive ? 220 : 120, Color.White)))
                        g.FillEllipse(glintBrush, lx + 2, lampsY + 1, Math.Max(2, lightDia / 3), Math.Max(1, lightDia / 4));
                }
            }

            int textMaxW = Math.Max(60, lampsStartX - S(16));
            var textClip = new Rectangle(S(12), 0, textMaxW, h);
            var gState = g.Save();
            g.SetClip(textClip);

            var textFont = _microDispFont ?? Mono(8.2f, _scale, FontStyle.Bold);
            var textSz = g.MeasureString(displayBadge, textFont);
            float drawX = S(12);
            float drawY = (h - textSz.Height) / 2f;

            if (textSz.Width > textMaxW && !VisualFxConfig.ReducedMotionEnabled)
            {
                float overflow = textSz.Width - textMaxW;
                float cycle = (_animFrame * 1.5f) % (overflow + (80 * _scale));
                if (cycle > overflow) cycle = 0;
                drawX -= cycle;
            }

            using (var glowTextBrush = new SolidBrush(Color.FromArgb(50, badgeColor)))
            {
                g.DrawString(displayBadge, textFont, glowTextBrush, drawX - 1, drawY);
                g.DrawString(displayBadge, textFont, glowTextBrush, drawX + 1, drawY);
            }

            using (var coreTextBrush = new SolidBrush(badgeColor))
            {
                g.DrawString(displayBadge, textFont, coreTextBrush, drawX, drawY);
            }

            g.Restore(gState);
        }

        private void AddNavButton(FlowLayoutPanel container, string id, string title, string description)
        {
            int btnHeight = ST(52);
            int btnWidth = S(188);

            var itemPanel = new DoubleBufferedPanel
            {
                Width = btnWidth,
                Height = btnHeight,
                Margin = new Padding(S(4), S(3), S(4), S(3)),
                BackColor = Color.Transparent,
            };

            itemPanel.Paint += (s, e) =>
            {
                var g = e.Graphics;
                g.SmoothingMode = SmoothingMode.AntiAlias;
                bool active = _activeTabId == id;

                int w = itemPanel.Width;
                int h = itemPanel.Height;

                if (active)
                {
                    using var bgBrush = new LinearGradientBrush(
                        new Rectangle(0, 0, w, h),
                        CPanelBgAlt, CCardBg, LinearGradientMode.Vertical);
                    g.FillRectangle(bgBrush, 0, 0, w - 1, h - 1);

                    using var borderPen = new Pen(CGoldMid, 1.25f);
                    g.DrawRectangle(borderPen, 0, 0, w - 1, h - 1);

                    int barW = S(6);
                    using var jewelBrush = new SolidBrush(CGreen);
                    g.FillRectangle(jewelBrush, 1, 1, barW, h - 2);

                    using var glowBrush = new SolidBrush(Color.FromArgb(110, CGreen));
                    g.FillRectangle(glowBrush, barW + 1, 1, S(3), h - 2);
                }
                else
                {
                    using var slotBrush = new SolidBrush(CCardBg);
                    g.FillRectangle(slotBrush, 0, 0, w - 1, h - 1);

                    using var borderPen = new Pen(Color.FromArgb(45, CBorderSub), 1f);
                    g.DrawRectangle(borderPen, 0, 0, w - 1, h - 1);

                    int pipW = S(3);
                    using var pipBrush = new SolidBrush(Color.FromArgb(50, CGoldDark));
                    g.FillRectangle(pipBrush, 1, 1, pipW, h - 2);
                }
            };

            var btn = new Button
            {
                Dock = DockStyle.Fill,
                Text = title,
                AccessibleName = title,
                AccessibleDescription = description,
                TextAlign = ContentAlignment.MiddleLeft,
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.Transparent,
                ForeColor = CTextSub,
                Font = _navFontRegular ?? Body(8.5f, _scale, FontStyle.Regular),
                Cursor = Cursors.Hand,
                Margin = new Padding(0),
                Padding = new Padding(S(12), 0, 0, 0),
                TabStop = true,
                Tag = "nav-btn",
            };
            btn.FlatAppearance.BorderSize = 0;
            btn.FlatAppearance.MouseOverBackColor = Color.FromArgb(35, CGoldMid);
            _winToolTip?.SetToolTip(btn, description);

            var viewPanel = new Panel
            {
                Dock = DockStyle.Fill,
                BackColor = CBg,
                Visible = false,
                Tag = "view-root",
            };

            btn.Click += (_, _) => SwitchTab(id);

            itemPanel.Controls.Add(btn);
            container.Controls.Add(itemPanel);

            _navItems.Add((id, itemPanel, btn, viewPanel));
            _contentHost.Controls.Add(viewPanel);
        }

        private void SwitchTab(string id)
        {
            _activeTabId = id;
            _navFontRegular ??= Body(8.5f, _scale, FontStyle.Regular);
            _navFontBold ??= Body(8.5f, _scale, FontStyle.Bold);
            foreach (var item in _navItems)
            {
                bool active = item.id == id;
                item.btn.ForeColor = active ? CGoldBrt : CTextSub;
                item.btn.Font = active ? _navFontBold : _navFontRegular;
                item.panel.Invalidate();
                item.viewPanel.Visible = active;
                if (active) item.viewPanel.BringToFront();
            }

            if (id == "sync") RefreshSyncView();
            else if (id == "addon")
            {
                RefreshAddonView();
                _ = System.Threading.Tasks.Task.Run(async () =>
                {
                    bool found = await AddonInstallerService.CheckRemoteAddonVersionAsync(AppConfig.Instance.ServerUrl).ConfigureAwait(false);
                    if (found && _addonView != null && !_addonView.IsDisposed)
                    {
                        try { BeginInvoke(() => RefreshAddonView()); } catch { }
                    }
                });
            }
            else if (id == "diagnostics") RefreshDiagnosticsView();
            else if (id == "setup") RefreshSetupView();
        }

        private void BuildViewPanels()
        {
            _syncView = _navItems.First(x => x.id == "sync").viewPanel;
            _addonView = _navItems.First(x => x.id == "addon").viewPanel;
            _setupView = _navItems.First(x => x.id == "setup").viewPanel;
            _themesView = _navItems.First(x => x.id == "themes").viewPanel;
            _diagnosticsView = _navItems.First(x => x.id == "diagnostics").viewPanel;

            InitSyncView();
            InitAddonView();
            InitSetupView();
            InitThemesView();
            InitDiagnosticsView();
        }

        // ═════════════════════════════════════════════════════════════════════
        // RECURSIVE THEME VISITOR & DYNAMIC SCALE REFLOW
        // ═════════════════════════════════════════════════════════════════════
        private void ApplyThemeToHierarchy(Control root)
        {
            foreach (Control c in root.Controls)
            {
                // Preserve semantic controls (green status indicators, warning badges, error labels)
                if (c.Tag is string tag && tag.StartsWith("semantic", StringComparison.OrdinalIgnoreCase))
                {
                    if (c.HasChildren) ApplyThemeToHierarchy(c);
                    continue;
                }

                if (c is Panel or TableLayoutPanel or FlowLayoutPanel)
                {
                    if (c.Tag as string == "card")
                    {
                        c.BackColor = CPanelBg;
                        c.ForeColor = CText;
                    }
                    else if (c.Tag as string == "card-alt")
                    {
                        c.BackColor = CPanelBgAlt;
                        c.ForeColor = CText;
                    }
                    else if (c.Tag as string == "screen-host")
                    {
                        c.BackColor = CScreenBg;
                        c.ForeColor = CText;
                    }
                    else if (c.Tag as string == "session-card" || c.Tag as string == "sync-card" || c.Tag as string == "empty-card")
                    {
                        c.BackColor = CCardBg;
                        c.ForeColor = CText;
                    }
                    else if (c.Tag as string == "file-row")
                    {
                        c.BackColor = CCardRowBg;
                        c.ForeColor = CText;
                    }
                    else if (c.Tag as string == "view-root" || c.Parent == _contentHost)
                    {
                        c.BackColor = CBg;
                        c.ForeColor = CText;
                    }
                    else if (c.BackColor != Color.Transparent)
                    {
                        c.BackColor = CPanelBg;
                        c.ForeColor = CText;
                    }
                }
                else if (c is Button btn)
                {
                    if (btn.Tag as string == "nav-btn")
                    {
                        btn.BackColor = Color.Transparent;
                        btn.FlatAppearance.BorderSize = 0;
                        btn.FlatAppearance.MouseOverBackColor = Color.FromArgb(35, CGoldMid);
                    }
                    else if (btn.Tag as string == "flat-btn")
                    {
                        btn.BackColor = Color.Transparent;
                        btn.ForeColor = CTextSub;
                        btn.FlatAppearance.BorderSize = 0;
                        btn.FlatAppearance.MouseOverBackColor = CBarBg;
                    }
                    else
                    {
                        btn.BackColor = CBtnBg;
                        Color accent = CGoldBrt;
                        if (btn.Tag is string btag)
                        {
                            if (btag == "btn-green") accent = CGreen;
                            else if (btag == "btn-accent") accent = CAccent;
                            else if (btag == "btn-warn") accent = CWarn;
                            else if (btag == "btn-fail") accent = CBarFail;
                            else if (btag == "btn-sub") accent = CTextSub;
                            else if (btag == "btn-text") accent = CText;
                            else accent = CGoldBrt;
                        }
                        btn.ForeColor = accent;
                        btn.FlatAppearance.BorderColor = accent;
                        btn.FlatAppearance.MouseOverBackColor = Color.FromArgb(45, accent.R, accent.G, accent.B);
                    }
                }
                else if (c is Label lbl)
                {
                    if (lbl.Tag is string ltag)
                    {
                        if (ltag == "header") lbl.ForeColor = CGoldBrt;
                        else if (ltag == "field") lbl.ForeColor = CGoldBrt;
                        else if (ltag == "sub") lbl.ForeColor = CTextSub;
                        else if (ltag == "value") lbl.ForeColor = CText;
                        else lbl.ForeColor = CText;
                    }
                    else
                    {
                        if (lbl.Font.Bold || lbl.Font.SizeInPoints >= 10f) lbl.ForeColor = CGoldBrt;
                        else if (lbl.Font.Italic || lbl.Font.SizeInPoints <= 8f) lbl.ForeColor = CTextSub;
                        else lbl.ForeColor = CText;
                    }
                }
                else if (c is TextBox tb)
                {
                    tb.BackColor = CBg;
                    tb.ForeColor = CText;
                }
                else if (c is RichTextBox rtb)
                {
                    rtb.BackColor = CScreenBg;
                    if (rtb.TextLength == 0)
                        rtb.ForeColor = CText;
                }
                else if (c is ComboBox cmb)
                {
                    cmb.BackColor = CPanelBgAlt;
                    cmb.ForeColor = CText;
                }
                else if (c is CheckBox cb)
                {
                    cb.ForeColor = CText;
                }
                else if (c is TrackBar trk)
                {
                    trk.BackColor = CPanelBg;
                }

                if (c.HasChildren) ApplyThemeToHierarchy(c);
            }
        }

        private void ApplyDynamicTextScale()
        {
            float targetScale = FissalTheme.GlobalTextScale;
            if (Math.Abs(targetScale - _lastAppliedTextScale) < 0.005f) return;

            SuspendLayout();
            try
            {
                RebuildCachedPaintFonts();
                ApplyTextScaleRecursive(this, _lastAppliedTextScale, targetScale);
                _lastAppliedTextScale = targetScale;

                foreach (var item in _navItems)
                {
                    item.btn.Font = item.id == _activeTabId ? _navFontBold : _navFontRegular;
                }

                ReflowScaledContainers();
                PopulateThemeCards();
                ResizeSyncJobCards();
            }
            finally
            {
                ResumeLayout(true);
            }
            Invalidate(true);
        }

        private void ReflowScaledContainers()
        {
            if (_rootLayout != null && !_rootLayout.IsDisposed)
            {
                _rootLayout.RowStyles[0].Height = _isCompactMode ? ST(62) : ST(80);
                _rootLayout.ColumnStyles[0].Width = _isCompactMode ? 0 : S(204);
            }
            int rightDeckBtnSize = S(26);
            int rightDeckColW = Math.Max(S(130), 4 * (rightDeckBtnSize + S(5)) + S(6));
            if (_headerConsole != null && !_headerConsole.IsDisposed && _headerConsole.ColumnStyles.Count >= 3)
            {
                if (_isCompactMode)
                {
                    _headerConsole.ColumnStyles[0].SizeType = SizeType.Percent;
                    _headerConsole.ColumnStyles[0].Width = 100;
                    _headerConsole.ColumnStyles[1].SizeType = SizeType.Absolute;
                    _headerConsole.ColumnStyles[1].Width = 0;
                }
                else
                {
                    _headerConsole.ColumnStyles[0].SizeType = SizeType.Absolute;
                    _headerConsole.ColumnStyles[0].Width = S(270);
                    _headerConsole.ColumnStyles[1].SizeType = SizeType.Percent;
                    _headerConsole.ColumnStyles[1].Width = 100;
                }
                _headerConsole.ColumnStyles[2].SizeType = SizeType.Absolute;
                _headerConsole.ColumnStyles[2].Width = rightDeckColW;
            }
            if (_rightDeck != null && !_rightDeck.IsDisposed)
            {
                _rightDeck.Padding = new Padding(0, _isCompactMode ? S(10) : S(16), S(4), 0);
                foreach (Control ctrl in _rightDeck.Controls)
                {
                    if (ctrl is DwemerCircularButtonControl && !ctrl.IsDisposed)
                    {
                        ctrl.Size = new Size(rightDeckBtnSize, rightDeckBtnSize);
                        ctrl.Margin = new Padding(S(5), 0, 0, 0);
                    }
                }
            }
            if (_navBadgePanel != null && !_navBadgePanel.IsDisposed)
            {
                _navBadgePanel.Height = ST(62);
            }
            foreach (var item in _navItems)
            {
                if (!item.panel.IsDisposed)
                {
                    item.panel.Width = S(188);
                    item.panel.Height = ST(52);
                }
            }
            if (_askFissalBtn != null && !_askFissalBtn.IsDisposed)
            {
                _askFissalBtn.MinimumSize = new Size(S(188), ST(36));
                _askFissalBtn.Size = new Size(S(188), ST(36));
            }
            if (_syncMainLayout != null && !_syncMainLayout.IsDisposed && _syncMainLayout.RowStyles.Count > 1)
            {
                _syncMainLayout.RowStyles[1].Height = ST(44);
            }
            if (_themesLayout != null && !_themesLayout.IsDisposed && _themesLayout.RowStyles.Count >= 3)
            {
                _themesLayout.RowStyles[0].Height = ST(40);
                _themesLayout.RowStyles[2].Height = ST(92);
            }
            if (_diagLayout != null && !_diagLayout.IsDisposed && _diagLayout.RowStyles.Count >= 3)
            {
                _diagLayout.RowStyles[0].Height = ST(88);
                _diagLayout.RowStyles[2].Height = ST(48);
            }
            if (_tglRunOnStartup != null && !_tglRunOnStartup.IsDisposed)
            {
                _tglRunOnStartup.Height = ST(28);
                _tglRunOnStartup.Invalidate();
            }
            if (_tglSilentSync != null && !_tglSilentSync.IsDisposed)
            {
                _tglSilentSync.Height = ST(28);
                _tglSilentSync.Invalidate();
            }
            if (_tglSyncMm != null && !_tglSyncMm.IsDisposed)
            {
                _tglSyncMm.Height = ST(28);
                _tglSyncMm.Invalidate();
            }
            if (_btnRefreshJobs != null && !_btnRefreshJobs.IsDisposed)
            {
                _btnRefreshJobs.MinimumSize = new Size(S(80), ST(28));
                _btnRefreshJobs.Height = ST(28);
            }
            if (_btnClearCompleted != null && !_btnClearCompleted.IsDisposed)
            {
                _btnClearCompleted.MinimumSize = new Size(S(80), ST(28));
                _btnClearCompleted.Height = ST(28);
            }
            if (_btnToggleLog != null && !_btnToggleLog.IsDisposed)
            {
                _btnToggleLog.MinimumSize = new Size(S(80), ST(28));
                _btnToggleLog.Height = ST(28);
            }
            if (_btnSyncReadinessAction != null && !_btnSyncReadinessAction.IsDisposed)
            {
                _btnSyncReadinessAction.MinimumSize = new Size(S(80), ST(26));
                _btnSyncReadinessAction.Height = ST(26);
            }
        }

        private void ApplyTextScaleRecursive(Control parent, float prevTextScale, float newTextScale)
        {
            foreach (Control c in parent.Controls)
            {
                bool isNavBtn = _navItems.Any(n => ReferenceEquals(n.btn, c));
                if (!isNavBtn && c.Font != null)
                {
                    if (!_baseControlFonts.TryGetValue(c, out var baseFontInfo))
                    {
                        float currentPx = c.Font.Unit == GraphicsUnit.Pixel
                            ? c.Font.Size
                            : c.Font.SizeInPoints * (96f / 72f);
                        float basePx = currentPx / Math.Max(0.5f, prevTextScale);
                        baseFontInfo = (c.Font.Name, basePx, c.Font.Style);
                        _baseControlFonts[c] = baseFontInfo;
                        c.Disposed += (_, _) => _baseControlFonts.Remove(c);
                    }

                    float scaledPx = Math.Max(8f, (float)Math.Round(baseFontInfo.basePxAt1x * newTextScale));
                    var prevFont = c.Font;
                    c.Font = FissalTheme.GetPooledFontByFamilyPx(baseFontInfo.familyName, scaledPx, baseFontInfo.style);
                    if (!ReferenceEquals(prevFont, parent.Font)
                        && !ReferenceEquals(prevFont, Font)
                        && !FissalTheme.IsPooledOrSystemFont(prevFont))
                    {
                        try { prevFont.Dispose(); } catch { }
                    }
                }

                if (c.HasChildren)
                {
                    ApplyTextScaleRecursive(c, prevTextScale, newTextScale);
                }
            }
        }

        // ═════════════════════════════════════════════════════════════════════
        // THEME & EVENT HANDLERS
        // ═════════════════════════════════════════════════════════════════════
        private void OnGlobalThemeChanged()
        {
            if (IsDisposed || !IsHandleCreated) return;
            if (InvokeRequired)
            {
                try { BeginInvoke(OnGlobalThemeChanged); } catch { }
                return;
            }

            BackColor = CBg;
            ForeColor = CText;

            _rootLayout.BackColor = CBg;
            _headerConsole.BackColor = CHeaderBottom;

            _navRail.BackColor = CPanelBg;
            _contentHost.BackColor = CBg;

            foreach (var item in _navItems)
            {
                item.viewPanel.BackColor = CBg;
                item.viewPanel.ForeColor = CText;
                item.panel.BackColor = CPanelBg;
            }

            if (_syncJobsList != null)
            {
                _syncJobsList.BackColor = CScreenBg;
                _syncJobsList.Invalidate();
            }
            if (_syncLogBox != null)
            {
                _syncLogBox.BackColor = CScreenBg;
            }
            if (_oscilloscopePanel != null)
            {
                _oscilloscopePanel.BackColor = CScreenBg;
                _oscilloscopePanel.Invalidate();
            }
            if (_tickerPanel != null)
            {
                _tickerPanel.BackColor = CPanelBgAlt;
                _tickerPanel.Invalidate();
            }
            if (_syncReadinessBanner != null && !_syncReadinessBanner.IsDisposed)
            {
                _syncReadinessBanner.BackColor = CPanelBgAlt;
                _syncReadinessBanner.Invalidate();
            }
            if (_themeCardsHost != null)
            {
                _themeCardsHost.BackColor = CScreenBg;
            }

            ApplyThemeToHierarchy(_contentHost);
            ApplyThemeToHierarchy(_headerConsole);
            ApplyThemeToHierarchy(_navRail);

            PopulateThemeCards();
            foreach (var item in _navItems)
            {
                bool active = item.id == _activeTabId;
                item.btn.ForeColor = active ? CGoldBrt : CTextSub;
                item.btn.Font = active ? (_navFontBold ?? Body(8.5f, _scale, FontStyle.Bold)) : (_navFontRegular ?? Body(8.5f, _scale, FontStyle.Regular));
                item.panel.Invalidate();
            }
            RefreshAllViews();
            Invalidate(true);
        }

        private void RefreshAllViews()
        {
            RefreshSyncView();
            RefreshAddonView();
            RefreshSetupView();
            RefreshDiagnosticsView();
        }

        private void OnSyncCoalesceTick(object? state)
        {
            if (!_isWindowActiveVisible) return;
            if (_isRefreshingSyncView) return;
            long currentVer = _watcher.CurrentJobVersion;
            if (currentVer != Interlocked.Read(ref _lastRenderedJobVersion))
            {
                _syncContext?.Post(_ =>
                {
                    if (!IsDisposed && IsHandleCreated && Visible && WindowState != FormWindowState.Minimized)
                    {
                        RefreshSyncView();
                    }
                }, null);
            }
        }

        private void OnWatcherJobsChanged()
        {
            try
            {
                _syncCoalesceTimer?.Change(120, Timeout.Infinite);
            }
            catch (ObjectDisposedException) { }
        }

        private void OnWatcherConnectionChecked(bool ok, string msg)
        {
            if (IsDisposed || !IsHandleCreated) return;
            if (InvokeRequired)
            {
                try { BeginInvoke(() => OnWatcherConnectionChecked(ok, msg)); } catch { }
                return;
            }
            _isConnected = ok;
            _navBadgePanel?.Invalidate();
            _microDisplayPanel?.Invalidate();

            LogTelemetry(ok ? "ONLINE" : "ALERT", ok ? $"Server connection verified: {msg}" : $"Connection issue: {msg}", ok ? CGreen : CBarFail);
        }

        private void OnTitleBarMouseDown(object? sender, MouseEventArgs e)
        {
            if (e.Button != MouseButtons.Left || WindowState == FormWindowState.Maximized) return;
            ReleaseCapture();
            SendMessage(Handle, 0xA1, 0x2, 0);
        }

        // ── Shared Helper UI Controls ─────────────────────────────────────────
        private Button MakeStyledButton(string text, Color accent, string? role = null)
        {
            var btn = new Button
            {
                Text = text,
                AccessibleName = text,
                ForeColor = accent,
                BackColor = CBtnBg,
                FlatStyle = FlatStyle.Flat,
                Font = Title(8.5f, _scale, FontStyle.Bold),
                Cursor = Cursors.Hand,
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                Padding = new Padding(S(12), S(5), S(12), S(5)),
                Margin = new Padding(0, 0, S(8), 0),
                Tag = role ?? (accent == CGreen ? "btn-green"
                    : (accent == CWarn ? "btn-warn"
                    : (accent == CBarFail ? "btn-fail"
                    : (accent == CTextSub ? "btn-sub"
                    : (accent == CText ? "btn-text"
                    : (accent == CGoldBrt ? "btn-gold"
                    : (accent == CAccent ? "btn-accent" : "btn-gold"))))))),
            };
            btn.AutoEllipsis = false;
            btn.TextAlign = ContentAlignment.MiddleCenter;
            btn.MinimumSize = new Size(S(80), ST(26));
            btn.FlatAppearance.BorderColor = accent;
            btn.FlatAppearance.BorderSize = 1;
            btn.FlatAppearance.MouseOverBackColor = Color.FromArgb(45, accent.R, accent.G, accent.B);
            return btn;
        }

        private TextBox MakeStyledTextBox(string initialText)
        {
            return new TextBox
            {
                Text = initialText,
                BackColor = CBg,
                ForeColor = CText,
                BorderStyle = BorderStyle.FixedSingle,
                Font = Mono(9.5f, _scale),
                Dock = DockStyle.Fill,
            };
        }

        private Label MakeFieldLabel(string text)
        {
            return new Label
            {
                Text = text,
                ForeColor = CGoldBrt,
                Font = Body(8.5f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                Tag = "field",
            };
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            ApplyDarkModeScrollbars();
        }

        private void ApplyDarkModeScrollbars()
        {
            try
            {
                if (IsHandleCreated)
                    FissalTheme.ApplyWindowDarkMode(Handle);
                if (_syncJobsList != null && _syncJobsList.IsHandleCreated)
                    FissalTheme.ApplyDarkScrollbars(_syncJobsList.Handle);
                if (_syncLogBox != null && _syncLogBox.IsHandleCreated)
                    FissalTheme.ApplyDarkScrollbars(_syncLogBox.Handle);
                if (_diagLogBox != null && _diagLogBox.IsHandleCreated)
                    FissalTheme.ApplyDarkScrollbars(_diagLogBox.Handle);
                if (_addonLayout != null && _addonLayout.IsHandleCreated)
                    FissalTheme.ApplyDarkScrollbars(_addonLayout.Handle);
                if (_setupLayout != null && _setupLayout.IsHandleCreated)
                    FissalTheme.ApplyDarkScrollbars(_setupLayout.Handle);
                if (_themeCardsHost != null && _themeCardsHost.IsHandleCreated)
                    FissalTheme.ApplyDarkScrollbars(_themeCardsHost.Handle);
            }
            catch { }
        }

        internal sealed class FocusablePanelControl : Panel
        {
            public event Action? Activated;

            public FocusablePanelControl(string accessibleName, AccessibleRole role = AccessibleRole.PushButton)
            {
                DoubleBuffered = true;
                SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.Selectable, true);
                TabStop = true;
                Cursor = Cursors.Hand;
                AccessibleName = accessibleName;
                AccessibleRole = role;
            }

            protected override void OnClick(EventArgs e)
            {
                base.OnClick(e);
                Focus();
                Activated?.Invoke();
            }

            protected override void OnKeyDown(KeyEventArgs e)
            {
                base.OnKeyDown(e);
                if (e.KeyCode is Keys.Enter or Keys.Space)
                {
                    e.Handled = true;
                    e.SuppressKeyPress = true;
                    Activated?.Invoke();
                }
            }

            protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
            protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }

            protected override void OnPaint(PaintEventArgs e)
            {
                base.OnPaint(e);
                if (Focused && ShowFocusCues)
                {
                    ControlPaint.DrawFocusRectangle(e.Graphics, new Rectangle(1, 1, Math.Max(1, Width - 2), Math.Max(1, Height - 2)));
                }
            }
        }

        private sealed class DwemerCircularButtonControl : Control
        {
            private readonly Func<string> _getSymbol;
            private readonly Func<Color> _getBaseColor;
            private readonly Func<float> _getScale;
            private bool _isHover;
            private bool _isPressed;

            public DwemerCircularButtonControl(
                Func<string> getSymbol,
                Func<Color> getBaseColor,
                Func<float> getScale,
                string accessibleName)
            {
                _getSymbol = getSymbol;
                _getBaseColor = getBaseColor;
                _getScale = getScale;
                SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.Selectable | ControlStyles.SupportsTransparentBackColor, true);
                BackColor = Color.Transparent;
                TabStop = true;
                Cursor = Cursors.Hand;
                AccessibleName = accessibleName;
                AccessibleRole = AccessibleRole.PushButton;
            }

            protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); _isHover = true; Invalidate(); }
            protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); _isHover = false; _isPressed = false; Invalidate(); }
            protected override void OnMouseDown(MouseEventArgs e) { base.OnMouseDown(e); if (e.Button == MouseButtons.Left) { _isPressed = true; Focus(); Invalidate(); } }
            protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); if (e.Button == MouseButtons.Left) { _isPressed = false; Invalidate(); } }
            protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
            protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }

            protected override void OnKeyDown(KeyEventArgs e)
            {
                base.OnKeyDown(e);
                if (e.KeyCode is Keys.Space or Keys.Enter)
                {
                    e.Handled = true;
                    e.SuppressKeyPress = true;
                    OnClick(EventArgs.Empty);
                }
            }

            protected override void OnPaint(PaintEventArgs e)
            {
                base.OnPaint(e);
                FissalTheme.DrawDwemerCircularButton(e.Graphics, new Rectangle(0, 0, Width, Height), _getSymbol(), _getBaseColor(), _isHover || Focused, _isPressed, _getScale());
                if (Focused && ShowFocusCues)
                {
                    ControlPaint.DrawFocusRectangle(e.Graphics, new Rectangle(1, 1, Math.Max(1, Width - 2), Math.Max(1, Height - 2)));
                }
            }
        }

        private sealed class DwemerToggleControl : Control
        {
            private bool _checked;
            private readonly string _label;
            private readonly Func<Color> _activeColorProvider;
            private readonly Func<float> _scaleProvider;

            public event EventHandler? CheckedChanged;

            [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)]
            public bool Checked
            {
                get => _checked;
                set
                {
                    if (_checked != value)
                    {
                        _checked = value;
                        Invalidate();
                        CheckedChanged?.Invoke(this, EventArgs.Empty);
                    }
                }
            }

            public DwemerToggleControl(string label, Func<Color> activeColorProvider, Func<float> scaleProvider, bool initialChecked, int heightPx = 28)
            {
                _label = label;
                _activeColorProvider = activeColorProvider;
                _scaleProvider = scaleProvider;
                _checked = initialChecked;
                SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.Selectable, true);
                TabStop = true;
                AccessibleName = label;
                AccessibleRole = AccessibleRole.CheckButton;
                Cursor = Cursors.Hand;
                Dock = DockStyle.Fill;
                Height = Math.Max(24, heightPx);
            }

            protected override void OnClick(EventArgs e)
            {
                base.OnClick(e);
                Focus();
                if (Enabled) Checked = !Checked;
            }

            protected override void OnKeyDown(KeyEventArgs e)
            {
                base.OnKeyDown(e);
                if (Enabled && (e.KeyCode == Keys.Space || e.KeyCode == Keys.Enter))
                {
                    e.Handled = true;
                    e.SuppressKeyPress = true;
                    Checked = !Checked;
                }
            }

            protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
            protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }

            protected override void OnPaint(PaintEventArgs e)
            {
                base.OnPaint(e);
                FissalTheme.DrawDwemerToggle(e.Graphics, ClientRectangle, _label, _checked && Enabled, Enabled ? _activeColorProvider() : Color.FromArgb(80, CBorderSub), _scaleProvider());
                if (Focused && ShowFocusCues)
                {
                    ControlPaint.DrawFocusRectangle(e.Graphics, new Rectangle(1, 1, Math.Max(1, Width - 2), Math.Max(1, Height - 2)));
                }
            }
        }
    }
}
