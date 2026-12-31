using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Windows.Forms;
using static RedfurSync.FissalTheme;

namespace RedfurSync
{
    public sealed partial class RelayMainWindow
    {
        // ═════════════════════════════════════════════════════════════════════
        // 4. THEMES & DISPLAY VIEW
        // ═════════════════════════════════════════════════════════════════════
        private void InitThemesView()
        {
            var layout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 1,
                RowCount = 3,
                Padding = new Padding(S(12)),
            };
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, ST(40)));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, ST(92)));
            _themesLayout = layout;

            var header = new Label
            {
                Text = "SELECT TERMINAL THEME & VISUAL FIDELITY",
                UseMnemonic = false,
                ForeColor = CGoldBrt,
                Font = Title(11f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                Tag = "header",
            };
            layout.Controls.Add(header, 0, 0);

            _themeCardsHost = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoScroll = true,
                FlowDirection = FlowDirection.LeftToRight,
                WrapContents = true,
                BackColor = CScreenBg,
                Padding = new Padding(S(8)),
                AccessibleName = "Terminal color themes",
                Tag = "screen-host",
            };
            _themeCardsHost.HandleCreated += (_, _) => FissalTheme.ApplyDarkScrollbars(_themeCardsHost.Handle);
            PopulateThemeCards();
            layout.Controls.Add(_themeCardsHost, 0, 1);

            var footer = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 4,
                RowCount = 1,
                BackColor = CPanelBg,
                Padding = new Padding(S(14), S(10), S(14), S(10)),
                Margin = new Padding(0, S(8), 0, 0),
                Tag = "card",
            };
            footer.Paint += (s, e) =>
            {
                using var pen = new Pen(CBorderSub, 1f);
                e.Graphics.DrawRectangle(pen, 0, 0, footer.Width - 1, footer.Height - 1);
            };
            footer.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            footer.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            footer.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            footer.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));

            footer.Controls.Add(MakeFieldLabel("Visual Fidelity:"), 0, 0);

            _fidelityCombo = new ComboBox
            {
                DropDownStyle = ComboBoxStyle.DropDownList,
                BackColor = CPanelBgAlt,
                ForeColor = CText,
                FlatStyle = FlatStyle.Flat,
                Font = Body(9f, _scale),
                Dock = DockStyle.Fill,
                AccessibleName = "Visual fidelity mode",
            };
            _fidelityCombo.Items.AddRange(new object[] { "Low (Minimal FX)", "Medium (Balanced)", "High (Full Glow / FX)" });
            _fidelityCombo.SelectedIndex = (int)AppConfig.Instance.VisualFidelity;
            _fidelityCombo.SelectedIndexChanged += (_, _) =>
            {
                if (_suppressFidelityEvent) return;
                var mode = (FidelityMode)_fidelityCombo.SelectedIndex;
                var cfg = AppConfig.Instance;
                var prevMode = cfg.VisualFidelity;
                cfg.VisualFidelity = mode;
                if (!cfg.Save())
                {
                    cfg.VisualFidelity = prevMode;
                    _suppressFidelityEvent = true;
                    try { _fidelityCombo.SelectedIndex = (int)prevMode; }
                    finally { _suppressFidelityEvent = false; }
                    FissalBox.Show("Could not save Visual Fidelity preference to config.json; reverted.", "Save Failed");
                    return;
                }
                VisualFxConfig.SetMode(mode);
                AppConfig.NotifySettingsChanged();
                UpdateIdleTimerInterval();
            };
            footer.Controls.Add(_fidelityCombo, 1, 0);

            footer.Controls.Add(MakeFieldLabel("UI Text Scaling:"), 2, 0);

            var scaleLayout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, AutoSize = true };
            scaleLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            scaleLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, ST(58)));

            _scaleTrackBar = new TrackBar
            {
                Minimum = 75,
                Maximum = 175,
                Value = Math.Clamp((int)Math.Round(AppConfig.Instance.AppScale * 100), 75, 175),
                TickFrequency = 25,
                Dock = DockStyle.Fill,
                AccessibleName = "UI text scaling percentage",
            };
            _scaleValueLabel = new Label
            {
                Text = $"{_scaleTrackBar.Value}%",
                ForeColor = CGoldBrt,
                Font = Mono(8.5f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                Tag = "header",
            };

            _scaleSaveTimer = new System.Windows.Forms.Timer { Interval = 350 };
            _scaleSaveTimer.Tick += (_, _) =>
            {
                _scaleSaveTimer.Stop();
                var cfg = AppConfig.Instance;
                if (cfg.Save())
                {
                    _savedAppScale = cfg.AppScale;
                    AppConfig.NotifySettingsChanged();
                }
                else
                {
                    cfg.AppScale = _savedAppScale;
                    int prevPct = Math.Clamp((int)Math.Round(_savedAppScale * 100), _scaleTrackBar.Minimum, _scaleTrackBar.Maximum);
                    if (!_scaleTrackBar.IsDisposed) _scaleTrackBar.Value = prevPct;
                    if (!_scaleValueLabel.IsDisposed) _scaleValueLabel.Text = $"{prevPct}%";
                    ApplyDynamicTextScale();
                }
            };

            _scaleTrackBar.Scroll += (_, _) =>
            {
                _scaleValueLabel.Text = $"{_scaleTrackBar.Value}%";
                AppConfig.Instance.AppScale = _scaleTrackBar.Value / 100f;
                ApplyDynamicTextScale();
                _scaleSaveTimer.Stop();
                _scaleSaveTimer.Start();
            };

            scaleLayout.Controls.Add(_scaleTrackBar, 0, 0);
            scaleLayout.Controls.Add(_scaleValueLabel, 1, 0);
            footer.Controls.Add(scaleLayout, 3, 0);

            layout.Controls.Add(footer, 0, 2);
            _themesView.Controls.Add(layout);
        }

        private void PopulateThemeCards()
        {
            if (_themeCardsHost == null || _themeCardsHost.IsDisposed) return;
            for (int i = _themeCardsHost.Controls.Count - 1; i >= 0; i--)
            {
                var oldCard = _themeCardsHost.Controls[i];
                _themeCardsHost.Controls.RemoveAt(i);
                oldCard.Dispose();
            }
            int cardW = ST(210);
            int cardH = ST(118);

            foreach (var kvp in FissalTheme.AllPalettes)
            {
                var p = kvp.Value;
                bool isSelected = string.Equals(FissalTheme.Current.Id, p.Id, StringComparison.OrdinalIgnoreCase);

                var card = new FocusablePanelControl($"{p.DisplayName} theme - {p.Description}{(isSelected ? " (Active)" : "")}")
                {
                    Width = cardW,
                    Height = cardH,
                    BackColor = p.PanelBg,
                    Margin = new Padding(S(6)),
                    Padding = new Padding(S(8)),
                    Tag = "semantic-theme-card",
                };

                var layout = new TableLayoutPanel
                {
                    Dock = DockStyle.Fill,
                    ColumnCount = 1,
                    RowCount = 3,
                    BackColor = Color.Transparent,
                };
                layout.RowStyles.Add(new RowStyle(SizeType.Absolute, ST(26)));
                layout.RowStyles.Add(new RowStyle(SizeType.Absolute, S(24)));
                layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));

                var title = new Label
                {
                    Text = $"{p.Mark} {p.DisplayName.ToUpperInvariant()}",
                    ForeColor = p.GoldBrt,
                    Font = Title(9.5f, _scale, FontStyle.Bold),
                    Dock = DockStyle.Fill,
                    Tag = "semantic-theme-title",
                };
                layout.Controls.Add(title, 0, 0);

                var swatches = new FlowLayoutPanel
                {
                    Dock = DockStyle.Fill,
                    FlowDirection = FlowDirection.LeftToRight,
                    Margin = new Padding(0),
                };
                AddSwatch(swatches, p.Bg);
                AddSwatch(swatches, p.PanelBg);
                AddSwatch(swatches, p.Border);
                AddSwatch(swatches, p.GoldBrt);
                AddSwatch(swatches, p.Green);
                AddSwatch(swatches, p.Accent);
                layout.Controls.Add(swatches, 0, 1);

                var desc = new Label
                {
                    Text = p.Description,
                    ForeColor = p.TextSub,
                    Font = Body(7.5f, _scale),
                    Dock = DockStyle.Fill,
                    Tag = "semantic-theme-desc",
                };
                layout.Controls.Add(desc, 0, 2);

                card.Controls.Add(layout);

                card.Paint += (_, e) =>
                {
                    var g = e.Graphics;
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    Color borderCol = isSelected ? p.Green : p.BorderSub;
                    float borderW = isSelected ? 2f : 1f;
                    using var pen = new Pen(borderCol, borderW);
                    g.DrawRectangle(pen, 0, 0, card.Width - 1, card.Height - 1);

                    if (isSelected)
                    {
                        using var jewelBrush = new SolidBrush(p.Green);
                        g.FillPolygon(jewelBrush, new[] {
                            new PointF(card.Width - S(14), 0),
                            new PointF(card.Width, 0),
                            new PointF(card.Width, S(14))
                        });
                    }
                };

                void ActivateTheme() => FissalTheme.SetTheme(p.Id);
                card.Activated += ActivateTheme;

                void WireChildClicks(Control c)
                {
                    if (!ReferenceEquals(c, card))
                    {
                        c.Click += (_, _) => { card.Focus(); ActivateTheme(); };
                    }
                    foreach (Control child in c.Controls) WireChildClicks(child);
                }
                WireChildClicks(card);

                _themeCardsHost.Controls.Add(card);
            }
        }

        private void AddSwatch(FlowLayoutPanel host, Color color)
        {
            var swatch = new Panel
            {
                Width = S(22),
                Height = S(14),
                BackColor = color,
                Margin = new Padding(0, 0, S(4), 0),
                Tag = "semantic-swatch",
            };
            swatch.Paint += (s, e) =>
            {
                using var p = new Pen(Color.FromArgb(60, 255, 255, 255), 1f);
                e.Graphics.DrawRectangle(p, 0, 0, swatch.Width - 1, swatch.Height - 1);
            };
            host.Controls.Add(swatch);
        }

        // ═════════════════════════════════════════════════════════════════════
        // 5. DIAGNOSTICS & CONFIG VIEW
        // ═════════════════════════════════════════════════════════════════════
        private void InitDiagnosticsView()
        {
            var layout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 1,
                RowCount = 3,
                Padding = new Padding(S(12)),
            };
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, ST(88)));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            layout.RowStyles.Add(new RowStyle(SizeType.Absolute, ST(48)));
            _diagLayout = layout;

            var topCard = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 2,
                RowCount = 3,
                BackColor = CPanelBg,
                Padding = new Padding(S(10), S(6), S(10), S(6)),
                Tag = "card",
            };
            topCard.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, S(140)));
            topCard.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));

            topCard.Controls.Add(MakeFieldLabel("ESO Directory:"), 0, 0);
            _esoPathLabel = new Label { Text = "Detecting...", ForeColor = CTextSub, Font = Mono(7.5f, _scale), Dock = DockStyle.Fill, Tag = "semantic-eso-path" };
            topCard.Controls.Add(_esoPathLabel, 1, 0);

            topCard.Controls.Add(MakeFieldLabel("Watcher Telemetry:"), 0, 1);
            _watcherStatusLabel = new Label { Text = "Active", ForeColor = CGreen, Font = Mono(8.5f, _scale, FontStyle.Bold), Dock = DockStyle.Fill, Tag = "semantic-watcher-status" };
            topCard.Controls.Add(_watcherStatusLabel, 1, 1);

            topCard.Controls.Add(MakeFieldLabel("Config Path:"), 0, 2);
            _configPathLabel = new Label { Text = AppConfig.ConfigPath, ForeColor = CTextSub, Font = Mono(7.5f, _scale), Dock = DockStyle.Fill, Tag = "sub" };
            topCard.Controls.Add(_configPathLabel, 1, 2);

            layout.Controls.Add(topCard, 0, 0);

            _diagLogBox = new RichTextBox
            {
                Dock = DockStyle.Fill,
                ReadOnly = true,
                BackColor = CScreenBg,
                ForeColor = CText,
                Font = Mono(8.5f, _scale),
                BorderStyle = BorderStyle.FixedSingle,
                AccessibleName = "Relay diagnostics snapshot",
            };
            _diagLogBox.HandleCreated += (_, _) => FissalTheme.ApplyDarkScrollbars(_diagLogBox.Handle);
            layout.Controls.Add(_diagLogBox, 0, 1);

            var btnBar = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.LeftToRight,
                WrapContents = true,
                AutoSize = true,
                BackColor = CPanelBg,
                Padding = new Padding(S(8), S(6), S(8), S(6)),
                Tag = "card",
            };

            _btnOpenConfigDir = MakeStyledButton("Open AppData Folder", CGoldMid);
            _btnOpenConfigDir.Click += (_, _) => AddonInstallerService.OpenFolderInExplorer(AppConfig.ConfigDirectory);
            btnBar.Controls.Add(_btnOpenConfigDir);

            _btnOpenConfigFile = MakeStyledButton("Open config.json", CText);
            _btnOpenConfigFile.Click += (_, _) =>
            {
                if (!File.Exists(AppConfig.ConfigPath) && !AppConfig.Instance.Save())
                {
                    FissalBox.Show("Could not initialize config.json on disk.", "Open Config Failed");
                    return;
                }
                try
                {
                    Process.Start(new ProcessStartInfo("notepad.exe", $"\"{AppConfig.ConfigPath}\"") { UseShellExecute = true });
                }
                catch (Exception ex)
                {
                    FissalBox.Show($"Could not open config.json: {ex.Message}", "Open Config Failed");
                }
            };
            btnBar.Controls.Add(_btnOpenConfigFile);

            _btnRestartWatcher = MakeStyledButton("Restart File Watcher", CGreen);
            _btnRestartWatcher.Click += async (_, _) =>
            {
                _btnRestartWatcher.Enabled = false;
                try
                {
                    await _watcher.StartAsync();
                    if (IsDisposed) return;
                    RefreshDiagnosticsView();
                }
                catch (Exception ex)
                {
                    if (!IsDisposed) FissalBox.Show($"Watcher restart failed: {ex.Message}", "Watcher Error");
                }
                finally
                {
                    if (!IsDisposed && !_btnRestartWatcher.IsDisposed)
                        _btnRestartWatcher.Enabled = true;
                }
            };
            btnBar.Controls.Add(_btnRestartWatcher);

            var btnAskFissal = MakeStyledButton("💬 Ask Fissal", CGoldBrt);
            btnAskFissal.Click += (_, _) =>
            {
                using var dlg = new RelayAssistantForm(_watcher);
                dlg.ShowDialog(this);
            };
            btnBar.Controls.Add(btnAskFissal);

            layout.Controls.Add(btnBar, 0, 2);
            _diagnosticsView.Controls.Add(layout);
        }

        private void RefreshDiagnosticsView()
        {
            if (IsDisposed || !IsHandleCreated) return;
            string resolvedEsoPath = AppConfig.Instance.CustomEsoLiveDirectory ?? AddonInstallerService.FindEsoLiveDirectory() ?? "";
            bool hasValidEsoDir = !string.IsNullOrWhiteSpace(resolvedEsoPath) && Directory.Exists(resolvedEsoPath);

            if (hasValidEsoDir)
            {
                _esoPathLabel.Text = resolvedEsoPath;
                _esoPathLabel.ForeColor = CText;
            }
            else
            {
                _esoPathLabel.Text = "Not Detected — Configure in Setup or Addon Tab";
                _esoPathLabel.ForeColor = CWarn;
            }

            if (!hasValidEsoDir)
            {
                _watcherStatusLabel.Text = "⚠ Inactive (ESO Directory inaccessible)";
                _watcherStatusLabel.ForeColor = CWarn;
            }
            else if (_watcher.ActiveWatcherCount == 0)
            {
                _watcherStatusLabel.Text = "⚠ Watcher Inactive (Click Restart File Watcher)";
                _watcherStatusLabel.ForeColor = CWarn;
            }
            else if (_watcher.GetJobsSnapshot().Any(j => j.Status == UploadStatus.Uploading))
            {
                _watcherStatusLabel.Text = "● Transmitting File Data...";
                _watcherStatusLabel.ForeColor = CGoldBrt;
            }
            else
            {
                _watcherStatusLabel.Text = $"● Actively Monitoring ({_watcher.ActiveWatcherCount} SavedVariables watcher)";
                _watcherStatusLabel.ForeColor = CGreen;
            }

            string context = _watcher.GetAssistantContext();
            _diagLogBox.Text = $"[FISSAL TONAL RELAY DIAGNOSTICS SNAPSHOT — {DateTime.Now:yyyy-MM-dd HH:mm:ss}]\n\n" + context;
        }
    }
}
