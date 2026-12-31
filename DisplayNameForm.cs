using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using System.Windows.Forms.VisualStyles;
using static RedfurSync.FissalTheme;

namespace RedfurSync
{
    public sealed class DisplayNameForm : Form
    {
        // ── Native magic to allow dragging borderless forms ──
        [DllImport("user32.dll")]
        private static extern int SendMessage(IntPtr hWnd, int Msg, int wParam, int lParam);
        [DllImport("user32.dll")]
        private static extern bool ReleaseCapture();

        private const int BaseW       = 430;
        private const int BaseHeaderH = 69;
        private const int BasePad     = 14;

        private readonly float _scale;
        private readonly int   _pad;
        private readonly int   _headerH;
        private readonly int   _closeBtnRightReserve;
        private readonly int   _consoleLineStep;

        private readonly TextBox _input;
        private readonly TextBox _codeInput;
        private readonly Button  _saveBtn;
        private readonly Button  _cancelBtn;
        private readonly Button  _checkBtn;
        private readonly Button  _checkNameBtn;
        private readonly ToolTip _closeTip;

        private readonly int     _dividerY;

        // ── Pulse & Tuning Variables ──
        private readonly System.Windows.Forms.Timer _pulseTimer;
        private int _glowAlpha = 40;
        private int _glowStep = 24;
        private Color _lightColor = CAccent;
        
        private bool _isTuning = true;
        private int _tuningTicks = 0;
        private string _lockedFrequency = "0.00";

        // ── Advanced Organic Tuning Dynamics ──
        private double _currentFreqValue = 100.00;
        private string _currentFreqString = "100.00";
        private Color _currentFreqColor = CGoldBrt;

        // Controls for the natural stutter and pacing
        private int _nextScrambleTick = 0;
        private int _minScrambleDelay = 2; // The fastest jump (frantic)
        private int _maxScrambleDelay = 8; // The longest pause (listening closely)

        // Controls for the visual static
        private int _glitchChance = 1; // Percentage chance (0-100) to show visual static (#, ?, %, !)
        
        private readonly List<(string Text, Color Color)> _consoleLines = new List<(string, Color)>();
        
        // ── The Mechanical Camera Scroll ──
        private int _cameraY = 0;
        private int _targetCameraY = 0;

        // ── The Spark of Chaos ──
        private readonly Random _rnd = new Random();

        public string DisplayName => _input.Text.Trim();

        public DisplayNameForm(string currentName)
        {
            AutoScaleMode   = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar   = true;
            TopMost         = true;
            BackColor       = CBg;
            DoubleBuffered  = true;
            StartPosition   = FormStartPosition.CenterScreen;

            CreateHandle();
            _scale   = GetScale(Handle);
            _pad     = S(BasePad);
            _headerH = ST(BaseHeaderH);
            var scr = Screen.FromHandle(Handle) ?? Screen.PrimaryScreen;
            int maxFormW = scr != null ? Math.Max(S(BaseW), scr.WorkingArea.Width - S(32)) : ST(BaseW);
            Width = Math.Min(ST(BaseW), maxFormW);
            var consoleBodyFont = Body(8f, _scale, FontStyle.Regular);
            _consoleLineStep = Math.Max(ST(13), (int)Math.Ceiling(consoleBodyFont.Height * 0.88f));

            // Seed the initial terminal thought 
            if (VisualFxConfig.ReducedMotionEnabled)
            {
                _isTuning = false;
                _tuningTicks = 200;
                _glowAlpha = 180;
                _lightColor = CGreen;
                _consoleLines.Add(("# [FIS-DBG] Connection stabilized!", CGreen));
                _consoleLines.Add(("# [FIS-DBG] Data stream ready!", CAccent));
            }
            else
            {
                _consoleLines.Add(("# [FIS-DBG] Tuning frequency: ", CGreen));
            }

            var closeFont = Body(8.5f, _scale, FontStyle.Bold);
            int closeH = Math.Max(ST(22), closeFont.Height + S(4));
            int closeW = Math.Max(ST(24), closeH + S(2));
            _closeBtnRightReserve = closeW + S(14);
            var closeBtn = new Button
            {
                Text = "✕",
                Size = new Size(closeW, closeH),
                Location = new Point(Width - closeW - S(6), S(6)),
                FlatStyle = FlatStyle.Flat,
                BackColor = CBtnBg,
                ForeColor = CGoldMid,
                Font = closeFont,
                Cursor = Cursors.Hand,
                TabStop = true,
                AccessibleName = "Close setup dialog",
            };
            closeBtn.FlatAppearance.BorderColor = CGoldDim;
            closeBtn.FlatAppearance.BorderSize = 1;
            closeBtn.MouseEnter += (_, _) => { closeBtn.BackColor = CErrBg; closeBtn.ForeColor = Color.White; };
            closeBtn.MouseLeave += (_, _) => { closeBtn.BackColor = CBtnBg; closeBtn.ForeColor = CGoldMid; };
            closeBtn.Click += (_, _) => { DialogResult = DialogResult.Cancel; Close(); };
            _closeTip = new ToolTip();
            _closeTip.SetToolTip(closeBtn, "Skip for now (configure later in Setup)");
            Controls.Add(closeBtn);
            CancelButton = closeBtn;

            // Sequential layout calculation
            int curY = _headerH + S(14);

            var explanationLabel = new Label
            {
                Text            = "Set a name to be credited for sync data on Discord & the Web.\nTo link an identity, include your ESO @Tag or Discord @Tag.\n(Please specify which one, e.g. 'Discord @User' or 'ESO @User')",
                Location        = new Point(_pad, curY),
                Width           = Width - (_pad * 2),
                AutoSize        = true,
                MaximumSize     = new Size(Width - (_pad * 2), 0),
                BackColor       = Color.Transparent,
                ForeColor       = CText,
                Font            = Body(8.5f, _scale, FontStyle.Regular),
            };
            Controls.Add(explanationLabel);

            curY = explanationLabel.Bottom + S(16);

            // ── Section 1: Identity / @Tag ──
            var nameLabel = new Label
            {
                Text      = "Identity / @Tag",
                Location  = new Point(_pad, curY),
                AutoSize  = true,
                BackColor = Color.Transparent,
                ForeColor = CGoldBrt,
                Font      = Body(9.5f, _scale, FontStyle.Bold),
            };
            Controls.Add(nameLabel);

            curY = nameLabel.Bottom + S(6);

            var inputFont = Body(11.5f, _scale);
            var codeFont  = Title(13f, _scale, FontStyle.Bold);
            var btnFont   = Title(9f, _scale, FontStyle.Bold);
            int inputTextH = Math.Max(ST(20), inputFont.Height + S(2));
            int codeTextH  = Math.Max(ST(22), codeFont.Height + S(2));

            int measuredCheckW = Math.Max(
                TextRenderer.MeasureText("Check Format", btnFont).Width,
                TextRenderer.MeasureText("Linked ✔", btnFont).Width) + S(20);
            int checkBtnW = Math.Max(ST(110), measuredCheckW);
            int inputH    = Math.Max(ST(32), Math.Max(inputTextH, codeTextH) + S(12));
            int inputW    = Math.Max(S(120), Width - (_pad * 2) - checkBtnW - S(10));

            var inputHousing = new Panel
            {
                Location  = new Point(_pad, curY),
                Size      = new Size(inputW, inputH),
                BackColor = CScreenBg,
            };

            inputHousing.Paint += (s, e) =>
            {
                var g = e.Graphics;
                using var p = new Pen(CGoldDim, 1);
                g.DrawRectangle(p, 0, 0, inputHousing.Width - 1, inputHousing.Height - 1);
                using var ap = new Pen(CGoldMid, 1);
                g.DrawLine(ap, 0, 0, S(4), 0);
                g.DrawLine(ap, 0, 0, 0, S(4));
                g.DrawLine(ap, inputHousing.Width - 1, inputHousing.Height - 1, inputHousing.Width - 1 - S(4), inputHousing.Height - 1);
                g.DrawLine(ap, inputHousing.Width - 1, inputHousing.Height - 1, inputHousing.Width - 1, inputHousing.Height - 1 - S(4));
            };

            _input = new TextBox
            {
                Text            = currentName is "Redfur Trader" or "Unknown" or "" ? "" : currentName,
                PlaceholderText = "e.g. Discord @User or ESO @User",
                BackColor       = inputHousing.BackColor,
                ForeColor       = CText,
                BorderStyle     = BorderStyle.None,
                AutoSize        = false,
                Font            = inputFont,
                MaxLength       = 32,
                Location        = new Point(S(6), Math.Max(S(4), (inputH - inputTextH) / 2)),
                Width           = inputHousing.Width - S(12),
                Height          = inputTextH,
            };
            inputHousing.Controls.Add(_input);

            _checkNameBtn = MakeBtn("Check Format", CAccent, new Point(inputHousing.Right + S(10), curY));
            _checkNameBtn.Size = new Size(checkBtnW, inputH);
            _checkNameBtn.Click += async (_, _) =>
            {
                bool allowReserved = AppConfig.Instance.IsVerifiedPaired;
                if (string.IsNullOrWhiteSpace(_input.Text))
                {
                    _checkNameBtn.Text = "Empty";
                    _checkNameBtn.ForeColor = CBarFail;
                    _checkNameBtn.FlatAppearance.BorderColor = CBarFail;
                    AddConsoleLine("# [FIS-DBG] Name cannot be empty.", CBarFail);
                }
                else if (!allowReserved && UploadService.IsReservedLabel(_input.Text))
                {
                    _checkNameBtn.Text = "Reserved";
                    _checkNameBtn.ForeColor = CBarFail;
                    _checkNameBtn.FlatAppearance.BorderColor = CBarFail;
                    AddConsoleLine("# [FIS-DBG] That label is reserved for staff systems.", CBarFail);
                }
                else if (UploadService.NormalizeLabel(_input.Text, allowReserved) is not string normalizedName)
                {
                    _checkNameBtn.Text = "Invalid";
                    _checkNameBtn.ForeColor = CBarFail;
                    _checkNameBtn.FlatAppearance.BorderColor = CBarFail;
                    AddConsoleLine("# [FIS-DBG] Use letters, numbers, spaces, @, ., _, or -.", CBarFail);
                }
                else
                {
                    _checkNameBtn.Text = "Format OK";
                    _checkNameBtn.ForeColor = CGreen;
                    _checkNameBtn.FlatAppearance.BorderColor = CGreen;
                    AddConsoleLine($"# [FIS-DBG] Name format valid: {normalizedName}", CGreen);
                }

                await System.Threading.Tasks.Task.Delay(2000);
                if (!IsDisposed && !_checkNameBtn.IsDisposed)
                {
                    _checkNameBtn.Text = "Check Format";
                    _checkNameBtn.ForeColor = CAccent;
                    _checkNameBtn.FlatAppearance.BorderColor = CAccent;
                }
            };

            _input.KeyDown += (_, e) =>
            {
                if (e.KeyCode == Keys.Enter)  { e.SuppressKeyPress = true; TrySave(); }
                if (e.KeyCode == Keys.Escape) { DialogResult = DialogResult.Cancel; Close(); }
            };

            curY = inputHousing.Bottom + S(16);

            // ── Section 2: Pairing Code ──
            var codeLabel = new Label
            {
                Text      = "Pairing Code (6 Digits)",
                Location  = new Point(_pad, curY),
                AutoSize  = true,
                BackColor = Color.Transparent,
                ForeColor = CGoldBrt,
                Font      = Body(9.5f, _scale, FontStyle.Bold),
            };
            Controls.Add(codeLabel);

            curY = codeLabel.Bottom + S(6);

            int measuredCodeW = Math.Max(
                TextRenderer.MeasureText("Paired (Token)", codeFont).Width,
                TextRenderer.MeasureText("6 digits (Anon)", codeFont).Width) + S(20);
            int maxCodeW = Math.Max(S(140), Width - (_pad * 2) - checkBtnW - S(10));
            int codeW = Math.Min(Math.Max(ST(140), measuredCodeW), maxCodeW);
            var codeHousing = new Panel
            {
                Location  = new Point(_pad, curY),
                Size      = new Size(codeW, inputH),
                BackColor = CScreenBg,
            };

            codeHousing.Paint += (s, e) =>
            {
                var g = e.Graphics;
                using var p = new Pen(CGoldDim, 1);
                g.DrawRectangle(p, 0, 0, codeHousing.Width - 1, codeHousing.Height - 1);
                using var ap = new Pen(CGoldMid, 1);
                g.DrawLine(ap, 0, 0, S(4), 0);
                g.DrawLine(ap, 0, 0, 0, S(4));
                g.DrawLine(ap, codeHousing.Width - 1, codeHousing.Height - 1, codeHousing.Width - 1 - S(4), codeHousing.Height - 1);
                g.DrawLine(ap, codeHousing.Width - 1, codeHousing.Height - 1, codeHousing.Width - 1, codeHousing.Height - 1 - S(4));
            };

            bool isAlreadyPaired = AppConfig.Instance.IsVerifiedPaired;

            _codeInput = new TextBox
            {
                Text            = AppConfig.Instance.PairingCode,
                PlaceholderText = isAlreadyPaired
                    ? "Paired (Token)"
                    : (AppConfig.Instance.IsAnonymousToken ? "6 digits (Anon)" : "6 digits"),
                BackColor       = codeHousing.BackColor,
                ForeColor       = CGoldBrt,
                BorderStyle     = BorderStyle.None,
                AutoSize        = false,
                Font            = codeFont,
                MaxLength       = 12,
                Location        = new Point(S(6), Math.Max(S(4), (inputH - codeTextH) / 2)),
                Width           = codeHousing.Width - S(12),
                Height          = codeTextH,
                TextAlign       = HorizontalAlignment.Center,
            };

            _codeInput.KeyPress += (_, e) =>
            {
                if (!char.IsControl(e.KeyChar) && !char.IsDigit(e.KeyChar)) e.Handled = true;
            };
            _codeInput.KeyDown += (_, e) =>
            {
                if (e.KeyCode == Keys.Enter)  { e.SuppressKeyPress = true; TrySave(); }
                if (e.KeyCode == Keys.Escape) { DialogResult = DialogResult.Cancel; Close(); }
            };

            codeHousing.Controls.Add(_codeInput);

            _checkBtn = MakeBtn(isAlreadyPaired && string.IsNullOrWhiteSpace(_codeInput.Text) ? "Linked ✔" : "Pair Code",
                isAlreadyPaired && string.IsNullOrWhiteSpace(_codeInput.Text) ? CGreen : CAccent,
                new Point(codeHousing.Right + S(10), curY));
            _checkBtn.Size = new Size(checkBtnW, inputH);

            _codeInput.TextChanged += (_, _) =>
            {
                var digitsOnly = new string(System.Linq.Enumerable.ToArray(System.Linq.Enumerable.Take(System.Linq.Enumerable.Where(_codeInput.Text, char.IsDigit), 6)));
                if (_codeInput.Text != digitsOnly)
                {
                    int sel = Math.Min(_codeInput.SelectionStart, digitsOnly.Length);
                    _codeInput.Text = digitsOnly;
                    _codeInput.SelectionStart = sel;
                }
                if (_checkBtn.Text == "Linked ✔" && _codeInput.Text.Trim().Length > 0)
                {
                    _checkBtn.Text = "Pair Code";
                    _checkBtn.ForeColor = CAccent;
                    _checkBtn.FlatAppearance.BorderColor = CAccent;
                }
            };

            _checkBtn.Click += async (_, _) =>
            {
                var code = _codeInput.Text.Trim();
                if (code.Length != 6)
                {
                    if (isAlreadyPaired && string.IsNullOrEmpty(code))
                    {
                        AddConsoleLine("# [FIS-DBG] Device is already authenticated with Lattice.", CGreen);
                        return;
                    }
                    AddConsoleLine("# [FIS-DBG] Pairing code must be exactly 6 digits.", CBarFail);
                    return;
                }

                _checkBtn.Text = "Syncing...";
                _checkBtn.Enabled = false;
                bool ok = false;
                try
                {
                    AppConfig.Instance.PairingCode = code;
                    using var svc = new UploadService(AppConfig.Instance);
                    string msg;
                    (ok, msg) = await svc.PairAsync();
                    if (IsDisposed) return;

                    if (ok)
                    {
                        isAlreadyPaired = true;
                        _codeInput.Text = string.Empty;
                        _codeInput.PlaceholderText = "Paired (Token)";
                        _checkBtn.Text = "Synced!";
                        _checkBtn.ForeColor = CGreen;
                        _checkBtn.FlatAppearance.BorderColor = CGreen;
                        AddConsoleLine("# [FIS-DBG] " + msg, CGreen);
                    }
                    else
                    {
                        _checkBtn.Text = "Failed";
                        _checkBtn.ForeColor = CBarFail;
                        _checkBtn.FlatAppearance.BorderColor = CBarFail;
                        AddConsoleLine("# [FIS-DBG] " + msg, CBarFail);
                    }

                    await System.Threading.Tasks.Task.Delay(2000);
                }
                catch (Exception ex)
                {
                    if (!IsDisposed)
                        AddConsoleLine("# [FIS-DBG] Pair error: " + ex.Message, CBarFail);
                }
                finally
                {
                    if (!IsDisposed && !_checkBtn.IsDisposed)
                    {
                        _checkBtn.Text = ok ? "Linked ✔" : "Pair Code";
                        _checkBtn.Enabled = true;
                        _checkBtn.ForeColor = ok ? CGreen : CAccent;
                        _checkBtn.FlatAppearance.BorderColor = ok ? CGreen : CAccent;
                    }
                }
            };

            curY = codeHousing.Bottom + S(20);

            // ── Section 3: Divider & Action Buttons ──
            _dividerY = curY;
            curY += S(14);

            int measuredActionW = TextRenderer.MeasureText("Sync Anonymously", btnFont).Width + S(22);
            int maxActionW = Math.Max(S(135), (Width - (_pad * 2) - S(12)) / 2);
            int actionBtnW = Math.Min(Math.Max(ST(135), measuredActionW), maxActionW);
            int actionBtnH = Math.Max(ST(34), btnFont.Height + S(12));
            _saveBtn   = MakeBtn("Transmit", CGreen, new Point(_pad, curY));
            _saveBtn.Size = new Size(actionBtnW, actionBtnH);

            _cancelBtn = MakeBtn("Sync Anonymously", CTextSub, new Point(Width - _pad - actionBtnW, curY));
            _cancelBtn.Size = new Size(actionBtnW, actionBtnH);
            _input.AccessibleName = "Trader display name or tag";
            _codeInput.AccessibleName = "Six-digit pairing code";
            _saveBtn.AccessibleName = "Save and pair relay";
            _cancelBtn.AccessibleName = "Continue in anonymous sync mode";

            _saveBtn.Click   += (_, _) => TrySave();
            _cancelBtn.Click += async (_, _) =>
            {
                _cancelBtn.Enabled = false;
                try
                {
                    using var svc = new UploadService(AppConfig.Instance);
                    await svc.EnrollAnonymousAsync();
                }
                catch { }
                if (IsDisposed) return;
                DialogResult = DialogResult.OK;
                Close();
            };

            curY += actionBtnH + _pad;
            Height = curY;

            Controls.AddRange(new Control[] { inputHousing, _checkNameBtn, codeHousing, _checkBtn, _saveBtn, _cancelBtn });
            Shown += (_, _) => { _input.Focus(); _input.SelectAll(); };

            // ── The Drag Snare ──
            MouseDown += (_, e) =>
            {
                if (e.Button == MouseButtons.Left)
                {
                    ReleaseCapture();
                    SendMessage(Handle, 0xA1, 0x2, 0); 
                }
            };

            // ── The Waking Sequence (honors OS Reduced Motion) ──
            _pulseTimer = new System.Windows.Forms.Timer { Interval = 40 }; 
            _pulseTimer.Tick += (_, _) =>
            {
                // ── Advance the Camera Motor ──
                if (_cameraY < _targetCameraY)
                {
                    _cameraY += Math.Max(1, S(3)); 
                    if (_cameraY > _targetCameraY) _cameraY = _targetCameraY;
                }

                if (_isTuning)
                {
                    _tuningTicks++;
                    
                    // Only generate new numbers when we reach the randomized target tick
                    if (_tuningTicks >= _nextScrambleTick && _tuningTicks < 80)
                    {
                        // Calculate the next time the dial should "jump"
                        _nextScrambleTick = _tuningTicks + _rnd.Next(_minScrambleDelay, _maxScrambleDelay + 1);

                        _currentFreqValue = _rnd.NextDouble() * 899.99 + 100.00;
                        _currentFreqString = _currentFreqValue.ToString("0.00");

                        // Apply organic glitching based on your adjustable percentage
                        if (_rnd.Next(100) < _glitchChance) 
                        {
                            if (_rnd.Next(2) == 0) _currentFreqString = _currentFreqString.Replace('4', '#').Replace('7', '?');
                            else _currentFreqString = _currentFreqString.Replace('2', '%').Replace('9', '!');
                        }
                        
                        // Natural Color Shift: Blend the color smoothly based on how high the frequency is
                        float blendRatio = (float)((_currentFreqValue - 100.0) / 899.99);
                        _currentFreqColor = BlendColor(CGoldBrt, CWarn, blendRatio);
                    }

                    if (_tuningTicks == 80) // ~1.2s
                    {
                        _lockedFrequency = (_rnd.NextDouble() * 899.99 + 100.00).ToString("0.00");
                        _consoleLines[0] = ($"# [FIS-DBG] Frequency Tuned! @ {_lockedFrequency}hz", CGreen);
                    }
                    else if (_tuningTicks == 100)
                    {
                        AddConsoleLine("# [FIS-DBG] Stabilizing connection...", CWarn);
                    }
                    else if (_tuningTicks == 120) // ~2.2s
                    {
                        AddConsoleLine("# [FIS-DBG] Synchronizing...", CWarn);
                    }
                    else if (_tuningTicks == 160) // ~3.2s
                    {
                        AddConsoleLine("# [FIS-DBG] Connection stabilized!", CGreen);
                    }
                    else if (_tuningTicks == 200) // ~4.0s
                    {
                        AddConsoleLine("# [FIS-DBG] Data stream ready!", CAccent);
                        _isTuning = false; 
                        _lightColor = CGreen;
                        if (_cameraY >= _targetCameraY)
                            _pulseTimer.Interval = 200;
                    }
                }
                else if (_cameraY >= _targetCameraY && _pulseTimer.Interval != 200)
                {
                    _pulseTimer.Interval = 200;
                }

                int targetStep = _isTuning ? 24 : 8; 
                _glowStep = _glowStep > 0 ? targetStep : -targetStep;
                _glowAlpha += _glowStep;

                if (_glowAlpha >= 240) { _glowAlpha = 240; _glowStep = -targetStep; }
                if (_glowAlpha <= 40)  { _glowAlpha = 40;  _glowStep = targetStep; }

                // Invalidate only the header region so form inputs do not repaint every tick
                Invalidate(new Rectangle(0, 0, Width, _headerH));
            };
            if (!VisualFxConfig.ReducedMotionEnabled)
            {
                _pulseTimer.Start();
            }
        }

        private void AddConsoleLine(string text, Color color)
        {
            _consoleLines.Add((text, color));
            // If we have more than 2 lines, slide or snap the camera down by one line height
            if (_consoleLines.Count > 2)
            {
                _targetCameraY += _consoleLineStep;
                if (VisualFxConfig.ReducedMotionEnabled)
                {
                    _cameraY = _targetCameraY;
                    Invalidate(new Rectangle(0, 0, Width, _headerH));
                }
                else if (_pulseTimer != null && _pulseTimer.Interval != 40)
                {
                    _pulseTimer.Interval = 40;
                }
            }
            else if (VisualFxConfig.ReducedMotionEnabled)
            {
                Invalidate(new Rectangle(0, 0, Width, _headerH));
            }
        }

        private Color BlendColor(Color c1, Color c2, float ratio)
        {
            // Ensure the ratio stays strictly between 0 and 1
            ratio = Math.Max(0f, Math.Min(1f, ratio));
            
            int r = (int)(c1.R + (c2.R - c1.R) * ratio);
            int g = (int)(c1.G + (c2.G - c1.G) * ratio);
            int b = (int)(c1.B + (c2.B - c1.B) * ratio);
            
            return Color.FromArgb(r, g, b);
        }

        private float TextHeightScale => Math.Clamp(FissalTheme.GlobalTextScale, 0.75f, 1.75f);
        private int S(int v) => (int)Math.Round(v * _scale);
        private int ST(int v) => (int)Math.Round(v * _scale * Math.Max(1.0f, TextHeightScale));

        private async void TrySave()
        {
            if (!_saveBtn.Enabled) return;

            var rawName = _input.Text.Trim();
            bool allowReserved = AppConfig.Instance.IsVerifiedPaired;
            var name = UploadService.NormalizeLabel(rawName, allowReserved);
            if (string.IsNullOrWhiteSpace(name))
            {
                if (!string.IsNullOrWhiteSpace(rawName))
                {
                    string errReason = !allowReserved && UploadService.IsReservedLabel(rawName)
                        ? "That display name is reserved. Please enter your own ESO or Discord @Tag."
                        : "Display name may only contain letters, numbers, spaces, @, ., _, or -.";
                    AddConsoleLine("# [FIS-DBG] " + errReason, CBarFail);
                    FissalBox.Show(errReason, "Invalid Display Name");
                }
                _input.BackColor = CErrBg;
                var t = new System.Windows.Forms.Timer { Interval = 500 };
                t.Tick += (_, _) => { if (!_input.IsDisposed) _input.BackColor = CScreenBg; t.Stop(); t.Dispose(); };
                t.Start();
                return;
            }

            _saveBtn.Enabled = false;
            _cancelBtn.Enabled = false;
            _checkBtn.Enabled = false;
            _checkNameBtn.Enabled = false;

            string previousName = AppConfig.Instance.DisplayName;
            try
            {
                AppConfig.Instance.DisplayName = name;
                var code = new string(System.Linq.Enumerable.ToArray(System.Linq.Enumerable.Where(_codeInput.Text, char.IsDigit)));
                if (!string.IsNullOrWhiteSpace(code))
                {
                    if (code.Length != 6)
                    {
                        AppConfig.Instance.DisplayName = previousName;
                        AddConsoleLine("# [FIS-DBG] Pairing code must be exactly 6 digits.", CBarFail);
                        FissalBox.Show("Your pairing code must be a 6-digit number from the Redfur web dashboard.", "Pairing Code Required");
                        return;
                    }

                    AppConfig.Instance.PairingCode = code;
                    try
                    {
                        using var svc = new UploadService(AppConfig.Instance);
                        var (ok, msg) = await svc.PairAsync();
                        if (IsDisposed) return;
                        if (ok)
                        {
                            AddConsoleLine("# [FIS-DBG] " + msg, CGreen);
                        }
                        else
                        {
                            AppConfig.Instance.DisplayName = previousName;
                            AddConsoleLine("# [FIS-DBG] Auto-pair failed: " + msg, CBarFail);
                            FissalBox.Show($"Could not pair with the Redfur Relay:\n\n{msg}\n\nPlease verify your 6-digit code and try again.", "Pairing Failed");
                            return;
                        }
                    }
                    catch (Exception ex)
                    {
                        AppConfig.Instance.DisplayName = previousName;
                        if (IsDisposed) return;
                        AddConsoleLine("# [FIS-DBG] Pair error: " + ex.Message, CBarFail);
                        FissalBox.Show($"Pairing encountered an error:\n\n{ex.Message}", "Pairing Error");
                        return;
                    }
                }
                if (string.IsNullOrWhiteSpace(code) && string.IsNullOrWhiteSpace(AppConfig.Instance.DeviceToken))
                {
                    try
                    {
                        using var svc = new UploadService(AppConfig.Instance);
                        await svc.EnrollAnonymousAsync();
                        if (IsDisposed) return;
                    }
                    catch { }
                }
                if (!AppConfig.Instance.Save())
                {
                    AppConfig.Instance.DisplayName = previousName;
                    AddConsoleLine("# [FIS-DBG] Failed to save config.json to disk.", CBarFail);
                    FissalBox.Show("Could not save your Relay settings to disk. Previous settings have been restored.", "Save Failed");
                    return;
                }

                // Track D: propagate DisplayName to server device label when paired (best-effort with clean cancellation)
                try
                {
                    if (!string.IsNullOrWhiteSpace(AppConfig.Instance.DeviceToken))
                    {
                        var label = AppConfig.Instance.DisplayName;
                        using var svc = new UploadService(AppConfig.Instance);
                        using var cts = new System.Threading.CancellationTokenSource(3000);
                        await svc.UpdateDeviceLabelAsync(label, cts.Token);
                    }
                }
                catch { /* non-fatal: local save already succeeded */ }

                if (IsDisposed) return;
                DialogResult = DialogResult.OK;
                Close();
            }
            finally
            {
                if (!IsDisposed && DialogResult != DialogResult.OK)
                {
                    _saveBtn.Enabled = true;
                    _cancelBtn.Enabled = true;
                    _checkBtn.Enabled = true;
                    _checkNameBtn.Enabled = true;
                }
            }
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            g.SmoothingMode     = SmoothingMode.AntiAlias;
            g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
            g.PixelOffsetMode   = PixelOffsetMode.HighQuality;

            using var bgBrush = new SolidBrush(CBg);
            g.FillRectangle(bgBrush, 0, 0, Width, Height);
            
            using var borderPen = new Pen(CBorder, S(1));
            g.DrawRectangle(borderPen, 0, 0, Width - 1, Height - 1);
            
            using var dimPen = new Pen(Color.FromArgb(32, CGoldDim), S(1));
            g.DrawRectangle(dimPen, S(3), S(3), Width - S(6), Height - S(6));

            DrawCornerRivets(g, Width, Height, S(7), CGoldDim);

            // Header
            using var hg = new LinearGradientBrush(
                new Point(0, 0), new Point(0, _headerH),
                CHeaderTop, CHeaderBottom);
            g.FillRectangle(hg, 0, 0, Width, _headerH);
            DrawDivider(g, S(10), Width - S(10), _headerH - 1, CGoldDim, CGoldMid);

            // ── The Mechanical Indicator Light ──
            int rimSize = S(16);
            int dy = _headerH / 3 - rimSize / 3 - S(5); 
            int dx = _pad;

            using var glowPen = new Pen(Color.FromArgb(Math.Min(255, _glowAlpha), _lightColor), S(4));
            g.DrawEllipse(glowPen, dx - S(1), dy - S(1), rimSize + S(2), rimSize + S(2));

            using var rimBrush = new LinearGradientBrush(
                new Rectangle(dx, dy, rimSize, rimSize),
                CBtnDark, CBtnLight, LinearGradientMode.ForwardDiagonal);
            g.FillEllipse(rimBrush, dx, dy, rimSize, rimSize);

            using var rimBorder = new Pen(CBorderSub, S(1));
            g.DrawEllipse(rimBorder, dx, dy, rimSize, rimSize);

            int glassPad = S(3);
            int gSize = rimSize - glassPad * 2;
            int gx = dx + glassPad;
            int gy = dy + glassPad;

            using var shadowBrush = new SolidBrush(Color.FromArgb(180, 5, 5, 5));
            g.FillEllipse(shadowBrush, gx, gy, gSize, gSize);

            int coreAlpha = Math.Max(60, _glowAlpha);
            using var coreBrush = new SolidBrush(Color.FromArgb(coreAlpha, _lightColor));
            g.FillEllipse(coreBrush, gx, gy, gSize, gSize);

            using var glintBrush = new SolidBrush(Color.FromArgb(160, Color.White));
            g.FillEllipse(glintBrush, gx + gSize / 4, gy + gSize / 6, gSize / 3, gSize / 3);

            // ── The Digital Screen Cutout ──
            int screenX = _pad + rimSize + S(8);
            int screenY = S(8);
            int screenW = Math.Max(S(100), Width - screenX - _closeBtnRightReserve);
            int screenH = _headerH - S(16);

            using var screenBg = new SolidBrush(CScreenBg);
            g.FillRectangle(screenBg, screenX, screenY, screenW, screenH);

            using var screenBorder = new Pen(Color.FromArgb(80, CAccent), S(1));
            g.DrawRectangle(screenBorder, screenX, screenY, screenW, screenH);

            using var scanlinePen = new Pen(Color.FromArgb(12, CGreen), 2);
            for (int i = screenY; i < screenY + screenH; i += 3)
            {
                g.DrawLine(scanlinePen, screenX, i, screenX + screenW, i);
            }

            Action<string, Font, Color, PointF> DrawGlowingText = (text, font, color, pt) =>
            {
                int dynamicAlpha = Math.Max(10, _glowAlpha / 3); 
                using var glowBrush = new SolidBrush(Color.FromArgb(dynamicAlpha, color));
                
                int spread = 1; 
                int offset = Math.Max(1, S(1)); 
                
                for (int hx = -spread; hx <= spread; hx++)
                {
                    for (int hy = -spread; hy <= spread; hy++)
                    {
                        if (hx == 0 && hy == 0) continue;
                        g.DrawString(text, font, glowBrush, new PointF(pt.X + (hx * offset), pt.Y + (hy * offset)));
                    }
                }
                
                using var coreBrush = new SolidBrush(color);
                g.DrawString(text, font, coreBrush, pt);
            };

            // ── Static Header (Drawn ABOVE the scrolling mask) ──
            var tf = Title(12f, _scale, FontStyle.Bold);
            DrawGlowingText("> TONAL_RECOGNITION.4md", tf, CGoldBrt, new PointF(screenX + S(1), screenY + S(-1)));

            // ── Apply Clipping Mask so old text slides cleanly under the header ──
            int clipOffset = Math.Max(ST(15), tf.Height + S(1));
            g.SetClip(new Rectangle(screenX, screenY + clipOffset, screenW, Math.Max(1, screenH - clipOffset)));

            var sf = Body(8f, _scale, FontStyle.Regular);
            
            // Decouple the blink from the tuner state (static when Reduced Motion is enabled)
            bool showCursor = !VisualFxConfig.ReducedMotionEnabled && (Environment.TickCount / 500) % 2 == 0;
            
            int firstLineOffset = Math.Max(ST(24), clipOffset + S(2));
            for (int i = 0; i < _consoleLines.Count; i++)
            {
                var line = _consoleLines[i];
                string lineText = line.Text;
                Color lineColor = line.Color;

                if (i == 0 && _tuningTicks < 80)
                {
                    // Use the stored, slower-updating values
                    lineText = $"# [FIS-DBG] Tuning frequency: {_currentFreqString}hz";
                    lineColor = _currentFreqColor;
                }

                // Append the blinking block cursor ONLY to the final line
                if (i == _consoleLines.Count - 1 && showCursor)
                {
                    lineText += "_";
                }

                // ── The Retro Camera Offset Formula ──
                int yPos = screenY + firstLineOffset + (i * _consoleLineStep) - _cameraY; 
                
                // Only render if it's currently inside the visible screen bounds
                if (yPos > screenY - _consoleLineStep && yPos < screenY + screenH)
                {
                    DrawGlowingText(lineText, sf, lineColor, new PointF(screenX + S(12), yPos));
                }
            }

            // Remove the mask so the rest of the form draws normally
            g.ResetClip();

            DrawDivider(g, _pad, Width - _pad, _dividerY, CGoldDim, CGoldMid);
        }

        private Button MakeBtn(string label, Color accent, Point loc)
        {
            var b = new Button
            {
                Text      = label,
                Location  = loc,
                Width     = S(130),
                Height    = S(34),
                FlatStyle = FlatStyle.Flat,
                BackColor = Color.FromArgb(28, accent),
                ForeColor = accent,
                Font      = Title(9f, _scale, FontStyle.Bold), 
                Cursor    = Cursors.Hand,
            };
            b.FlatAppearance.BorderColor = accent;
            b.FlatAppearance.BorderSize  = 1;
            b.MouseEnter += (_, _) =>
            {
                var currentAccent = b.FlatAppearance.BorderColor;
                b.BackColor = Color.FromArgb(60, currentAccent);
                b.ForeColor = Color.White;
            };
            b.MouseLeave += (_, _) =>
            {
                var currentAccent = b.FlatAppearance.BorderColor;
                b.BackColor = Color.FromArgb(28, currentAccent);
                b.ForeColor = currentAccent;
            };
            return b;
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing)
            {
                _pulseTimer?.Stop();
                _pulseTimer?.Dispose();
                _closeTip?.Dispose();
            }
            base.Dispose(disposing);
        }
    }
}