using System;
using System.Drawing;
using System.Windows.Forms;

namespace RedfurSync
{
    public sealed partial class RelayMainWindow
    {
        public bool IsCompactMode => _isCompactMode;

        public void ToggleCompactMode()
        {
            SetCompactMode(!_isCompactMode, persist: true);
        }

        public void SetCompactMode(bool compact, bool persist = true)
        {
            if (IsDisposed || !IsHandleCreated) return;
            if (InvokeRequired)
            {
                try { BeginInvoke(() => SetCompactMode(compact, persist)); } catch { }
                return;
            }

            if (_requestCompactWindow != null && compact)
            {
                _requestCompactWindow();
                return;
            }

            if (compact == _isCompactMode)
            {
                if (persist) PersistCompactPreference(compact);
                return;
            }

            if (persist && !PersistCompactPreference(compact))
            {
                return;
            }

            _isCompactMode = compact;

            SuspendLayout();
            try
            {
                if (_isCompactMode)
                {
                    if (WindowState == FormWindowState.Maximized)
                        WindowState = FormWindowState.Normal;

                    _normalSize = Size;
                    _normalLocation = Visible ? Location : null;
                    _logWasCollapsedBeforeCompact = _isLogCollapsed;

                    var scr = Screen.FromControl(this) ?? Screen.PrimaryScreen;
                    UpdateMinimumSizeForScale(scr);
                    _navRail.Visible = false;
                    _rootLayout.ColumnStyles[0].Width = 0;
                    _rootLayout.RowStyles[0].Height = ST(62);

                    if (_microDisplayPanel != null) _microDisplayPanel.Visible = false;
                    int rightDeckBtnSize = S(26);
                    int rightDeckColW = Math.Max(S(130), 4 * (rightDeckBtnSize + S(5)) + S(6));
                    _headerConsole.ColumnStyles[0] = new ColumnStyle(SizeType.Percent, 100);
                    _headerConsole.ColumnStyles[1] = new ColumnStyle(SizeType.Absolute, 0);
                    _headerConsole.ColumnStyles[2] = new ColumnStyle(SizeType.Absolute, rightDeckColW);
                    if (_rightDeck != null && !_rightDeck.IsDisposed)
                        _rightDeck.Padding = new Padding(0, S(10), S(4), 0);

                    if (_btnClearCompleted != null) _btnClearCompleted.Visible = false;
                    if (_btnToggleLog != null) _btnToggleLog.Visible = false;
                    if (_btnRefreshJobs != null && _btnRefreshJobs.Enabled) _btnRefreshJobs.Text = "Sync";

                    if (!_isLogCollapsed)
                        SetTelemetryLogCollapsed(true);

                    SwitchTab("sync");

                    int compactW = Math.Max(S(500), ST(460));
                    int compactH = Math.Max(S(360), ST(340));
                    if (scr != null)
                    {
                        var wa = scr.WorkingArea;
                        compactW = Math.Min(compactW, wa.Width - 16);
                        compactH = Math.Min(compactH, wa.Height - 16);
                        if (Visible)
                        {
                            int clampedX = Math.Clamp(Right - compactW, wa.Left + 8, Math.Max(wa.Left + 8, wa.Right - compactW - 8));
                            int clampedY = Math.Clamp(Top, wa.Top + 8, Math.Max(wa.Top + 8, wa.Bottom - compactH - 8));
                            StartPosition = FormStartPosition.Manual;
                            Location = new Point(clampedX, clampedY);
                        }
                    }
                    Size = new Size(compactW, compactH);
                }
                else
                {
                    var scr = Screen.FromControl(this) ?? Screen.PrimaryScreen;
                    UpdateMinimumSizeForScale(scr);
                    int minW = MinimumSize.Width;
                    int minH = MinimumSize.Height;

                    _navRail.Visible = true;
                    _rootLayout.ColumnStyles[0].Width = S(204);
                    _rootLayout.RowStyles[0].Height = ST(80);

                    if (_microDisplayPanel != null) _microDisplayPanel.Visible = true;
                    int rightDeckBtnSize = S(26);
                    int rightDeckColW = Math.Max(S(130), 4 * (rightDeckBtnSize + S(5)) + S(6));
                    _headerConsole.ColumnStyles[0] = new ColumnStyle(SizeType.Absolute, S(270));
                    _headerConsole.ColumnStyles[1] = new ColumnStyle(SizeType.Percent, 100);
                    _headerConsole.ColumnStyles[2] = new ColumnStyle(SizeType.Absolute, rightDeckColW);
                    if (_rightDeck != null && !_rightDeck.IsDisposed)
                        _rightDeck.Padding = new Padding(0, S(16), S(4), 0);

                    if (_btnClearCompleted != null) _btnClearCompleted.Visible = true;
                    if (_btnToggleLog != null) _btnToggleLog.Visible = true;
                    if (_btnRefreshJobs != null && _btnRefreshJobs.Enabled) _btnRefreshJobs.Text = "Sync Now";

                    if (!_logWasCollapsedBeforeCompact && _isLogCollapsed)
                        SetTelemetryLogCollapsed(false);

                    Size = _normalSize.Width >= minW && _normalSize.Height >= minH
                        ? _normalSize
                        : new Size(S(1060), S(690));

                    if (scr != null)
                    {
                        var wa = scr.WorkingArea;
                        int targetX = _normalLocation.HasValue
                            ? _normalLocation.Value.X
                            : wa.Left + (wa.Width - Width) / 2;
                        int targetY = _normalLocation.HasValue
                            ? _normalLocation.Value.Y
                            : wa.Top + (wa.Height - Height) / 2;
                        int nx = Math.Clamp(targetX, wa.Left + 8, Math.Max(wa.Left + 8, wa.Right - Width - 8));
                        int ny = Math.Clamp(targetY, wa.Top + 8, Math.Max(wa.Top + 8, wa.Bottom - Height - 8));
                        Location = new Point(nx, ny);
                    }
                }
            }
            finally
            {
                ResumeLayout(true);
            }

            if (_compactToggleBtn != null)
            {
                _compactToggleBtn.AccessibleName = _isCompactMode ? "Restore Full Relay Terminal" : "Switch to Compact Mode";
                _winToolTip?.SetToolTip(_compactToggleBtn, _isCompactMode
                    ? "Restore Full Relay Terminal (Esc / Ctrl+M)"
                    : "Switch to Inline Compact Mode (Ctrl+M)");
                _compactToggleBtn.Invalidate();
            }

            ResizeSyncJobCards();
            Invalidate(true);
        }

        public void PositionAboveTray()
        {
            if (IsDisposed) return;
            var scr = Screen.FromPoint(Cursor.Position) ?? Screen.PrimaryScreen;
            var wa = scr?.WorkingArea ?? new Rectangle(0, 0, 1920, 1080);
            StartPosition = FormStartPosition.Manual;
            int x = Math.Max(wa.Left + 8, wa.Right - Width - S(12));
            int y = Math.Max(wa.Top + 8, wa.Bottom - Height - S(12));
            Location = new Point(x, y);
        }

        private bool PersistCompactPreference(bool compact)
        {
            var cfg = AppConfig.Instance;
            bool prev = cfg.CompactMode;
            if (prev == compact) return true;
            cfg.CompactMode = compact;
            if (!cfg.Save())
            {
                cfg.CompactMode = prev;
                return false;
            }
            return true;
        }
    }
}
