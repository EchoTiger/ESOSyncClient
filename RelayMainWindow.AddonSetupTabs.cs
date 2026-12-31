using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using static RedfurSync.FissalTheme;

namespace RedfurSync
{
    public sealed partial class RelayMainWindow
    {
        // ═════════════════════════════════════════════════════════════════════
        // 2. ESO ADDON INSTALL & UPDATE MANAGEMENT VIEW
        // ═════════════════════════════════════════════════════════════════════
        private void InitAddonView()
        {
            var layout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 1,
                RowCount = 3,
                AutoScroll = true,
                Padding = new Padding(S(16)),
                BackColor = Color.Transparent,
            };
            layout.HorizontalScroll.Enabled = false;
            layout.HorizontalScroll.Visible = false;
            layout.HandleCreated += (_, _) => FissalTheme.ApplyDarkScrollbars(layout.Handle);
            layout.Resize += (_, _) =>
            {
                layout.HorizontalScroll.Maximum = 0;
                layout.HorizontalScroll.Visible = false;
            };
            _addonLayout = layout;

            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));

            // Card 1: Addon Status & Install/Update Actions
            var formPanel = new TableLayoutPanel
            {
                Dock = DockStyle.Top,
                ColumnCount = 2,
                RowCount = 7,
                BackColor = CPanelBg,
                Padding = new Padding(S(16)),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, S(12)),
                Tag = "card",
            };
            formPanel.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            formPanel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));

            var sectionLabel = new Label
            {
                Text = "FISSAL'S COGWORK RELAY — ESO ADDON INSTALL & SYNC",
                UseMnemonic = false,
                ForeColor = CGoldBrt,
                Font = Title(11f, _scale, FontStyle.Bold),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, S(14)),
                Tag = "header",
            };
            formPanel.Controls.Add(sectionLabel, 0, 0);
            formPanel.SetColumnSpan(sectionLabel, 2);

            formPanel.Controls.Add(MakeFieldLabel("Addon State:"), 0, 1);
            var statusFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.TopDown,
                AutoSize = true,
                Margin = new Padding(0),
            };
            _lblAddonStatusBadge = new Label
            {
                Text = "Checking addon status...",
                UseMnemonic = false,
                ForeColor = CGoldBrt,
                Font = Mono(9.5f, _scale, FontStyle.Bold),
                AutoSize = true,
                Tag = "semantic-badge",
            };
            _lblAddonStatusDetail = new Label
            {
                Text = "Scanning Elder Scrolls Online directories...",
                UseMnemonic = false,
                ForeColor = CTextSub,
                Font = Mono(8f, _scale),
                AutoSize = true,
                Margin = new Padding(0, S(3), 0, 0),
                Tag = "sub",
            };
            statusFlow.Controls.Add(_lblAddonStatusBadge);
            statusFlow.Controls.Add(_lblAddonStatusDetail);
            formPanel.Controls.Add(statusFlow, 1, 1);

            formPanel.Controls.Add(MakeFieldLabel("Installed Version:"), 0, 2);
            _lblAddonInstalledVer = new Label
            {
                Text = "Detecting...",
                ForeColor = CText,
                Font = Mono(9f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                Tag = "semantic-installed-ver",
            };
            formPanel.Controls.Add(_lblAddonInstalledVer, 1, 2);

            formPanel.Controls.Add(MakeFieldLabel("Latest Available:"), 0, 3);
            _lblAddonLatestVer = new Label
            {
                Text = $"v{AddonInstallerService.ActiveLatestAddonVersion} (Latest Available)",
                ForeColor = CGoldBrt,
                Font = Mono(9f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                Tag = "header",
            };
            formPanel.Controls.Add(_lblAddonLatestVer, 1, 3);

            formPanel.Controls.Add(MakeFieldLabel("ESO Live Directory:"), 0, 4);
            var pathLayout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 3,
                AutoSize = true,
                Margin = new Padding(0),
            };
            pathLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            pathLayout.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            pathLayout.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            string initialLivePath = AppConfig.Instance.CustomEsoLiveDirectory ?? "";
            _txtAddonEsoPath = MakeStyledTextBox(initialLivePath);
            _txtAddonEsoPath.AccessibleName = "ESO Live Directory Path";
            _txtAddonEsoPath.Leave += (_, _) =>
            {
                var text = _txtAddonEsoPath.Text.Trim();
                if (!string.IsNullOrWhiteSpace(text) && Directory.Exists(text))
                {
                    var cfg = AppConfig.Instance;
                    if (!string.Equals(cfg.CustomEsoLiveDirectory, text, StringComparison.OrdinalIgnoreCase))
                    {
                        var prevPath = cfg.CustomEsoLiveDirectory;
                        cfg.CustomEsoLiveDirectory = text;
                        if (!cfg.Save())
                        {
                            cfg.CustomEsoLiveDirectory = prevPath;
                            _txtAddonEsoPath.Text = prevPath ?? "";
                            FissalBox.Show("Could not save custom ESO path to config.json; reverted.", "Save Failed");
                            return;
                        }
                        AddonInstallerService.InvalidateEsoLiveDirectoryCache();
                        RefreshAddonView();
                        RefreshSetupView();
                    }
                }
            };
            pathLayout.Controls.Add(_txtAddonEsoPath, 0, 0);

            _btnBrowseEsoPath = MakeStyledButton("Browse...", CText);
            _btnBrowseEsoPath.Click += (_, _) =>
            {
                using var fbd = new FolderBrowserDialog
                {
                    Description = "Select your Elder Scrolls Online 'live' folder",
                    UseDescriptionForTitle = true,
                    ShowNewFolderButton = false,
                };
                if (!string.IsNullOrWhiteSpace(_txtAddonEsoPath.Text) && Directory.Exists(_txtAddonEsoPath.Text))
                {
                    fbd.SelectedPath = _txtAddonEsoPath.Text;
                }
                if (fbd.ShowDialog() == DialogResult.OK)
                {
                    var cfg = AppConfig.Instance;
                    var prevPath = cfg.CustomEsoLiveDirectory;
                    cfg.CustomEsoLiveDirectory = fbd.SelectedPath;
                    if (!cfg.Save())
                    {
                        cfg.CustomEsoLiveDirectory = prevPath;
                        FissalBox.Show("Could not save selected ESO folder to config.json; reverted.", "Save Failed");
                        return;
                    }
                    _txtAddonEsoPath.Text = fbd.SelectedPath;
                    AddonInstallerService.InvalidateEsoLiveDirectoryCache();
                    RefreshAddonView();
                    RefreshSetupView();
                }
            };
            pathLayout.Controls.Add(_btnBrowseEsoPath, 1, 0);

            _btnOpenAddonFolder = MakeStyledButton("Open AddOns", CText);
            _btnOpenAddonFolder.Click += (_, _) =>
            {
                string live = _txtAddonEsoPath.Text.Trim();
                if (string.IsNullOrWhiteSpace(live)) live = AddonInstallerService.FindEsoLiveDirectory() ?? string.Empty;
                if (!string.IsNullOrWhiteSpace(live) && Directory.Exists(live))
                {
                    string target = Path.Combine(live, "AddOns", AddonInstallerService.AddonDirectoryName);
                    if (!Directory.Exists(target)) target = Path.Combine(live, "AddOns");
                    AddonInstallerService.OpenFolderInExplorer(target);
                }
                else
                {
                    FissalBox.Show("Elder Scrolls Online live folder could not be found.", "Folder Error");
                }
            };
            pathLayout.Controls.Add(_btnOpenAddonFolder, 2, 0);
            formPanel.Controls.Add(pathLayout, 1, 4);

            formPanel.Controls.Add(MakeFieldLabel("Addon Actions:"), 0, 5);
            var actionFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.LeftToRight,
                WrapContents = true,
                AutoSize = true,
                Margin = new Padding(0, S(6), 0, 0),
            };

            _btnInstallOrUpdateAddon = MakeStyledButton("Install / Update Addon", CGreen);
            _btnInstallOrUpdateAddon.Margin = new Padding(0, 0, S(8), S(6));
            _btnInstallOrUpdateAddon.Click += async (_, _) =>
            {
                string? path = _txtAddonEsoPath.Text.Trim();
                if (string.IsNullOrWhiteSpace(path) || !Directory.Exists(path))
                {
                    path = await Task.Run(() => AddonInstallerService.FindEsoLiveDirectory());
                }

                if (string.IsNullOrWhiteSpace(path) || !Directory.Exists(path))
                {
                    FissalBox.Show("Please select or enter a valid Elder Scrolls Online 'live' directory first.", "ESO Directory Required");
                    return;
                }

                var cfg = AppConfig.Instance;
                if (!string.Equals(cfg.CustomEsoLiveDirectory, path, StringComparison.OrdinalIgnoreCase))
                {
                    var prevPath = cfg.CustomEsoLiveDirectory;
                    cfg.CustomEsoLiveDirectory = path;
                    if (!cfg.Save())
                    {
                        cfg.CustomEsoLiveDirectory = prevPath;
                        FissalBox.Show("Could not persist ESO directory path to config.json.", "Save Warning");
                    }
                    else
                    {
                        AddonInstallerService.InvalidateEsoLiveDirectoryCache();
                    }
                }

                _btnInstallOrUpdateAddon.Enabled = false;
                _btnInstallOrUpdateAddon.Text = "Installing...";
                try
                {
                    string resolvedPath = path;
                    var (ok, msg) = await AddonInstallerService.InstallOrUpdateAddonAsync(resolvedPath);
                    if (IsDisposed) return;

                    RefreshAddonView();
                    RefreshSetupView();

                    string fullMsg = ok
                        ? $"{msg}\n\nNotice: If Elder Scrolls Online is currently running, remember to type /reloadui in-game chat to load the new scripts into memory!"
                        : msg;
                    FissalBox.Show(fullMsg, ok ? "Addon Installation Successful" : "Installation Notice");
                }
                catch (Exception ex)
                {
                    if (!IsDisposed)
                        FissalBox.Show($"Addon installation error:\n\n{ex.Message}", "Installation Notice");
                }
                finally
                {
                    if (!IsDisposed && !_btnInstallOrUpdateAddon.IsDisposed)
                    {
                        _btnInstallOrUpdateAddon.Enabled = true;
                        RefreshAddonView();
                    }
                }
            };
            actionFlow.Controls.Add(_btnInstallOrUpdateAddon);

            _btnRefreshAddon = MakeStyledButton("Check Status", CGoldBrt);
            _btnRefreshAddon.Margin = new Padding(0, 0, S(8), S(6));
            _btnRefreshAddon.Click += async (_, _) =>
            {
                _btnRefreshAddon.Enabled = false;
                _btnRefreshAddon.Text = "Checking...";
                try
                {
                    AddonInstallerService.InvalidateEsoLiveDirectoryCache();
                    await AddonInstallerService.CheckRemoteAddonVersionAsync(AppConfig.Instance.ServerUrl);
                    if (IsDisposed) return;
                    RefreshAddonView();
                    FissalBox.Show("Addon installation status refreshed from server & disk.", "Status Refreshed");
                }
                catch (Exception ex)
                {
                    if (!IsDisposed)
                        FissalBox.Show($"Could not refresh status: {ex.Message}", "Status Check Error");
                }
                finally
                {
                    if (!IsDisposed && !_btnRefreshAddon.IsDisposed)
                    {
                        _btnRefreshAddon.Enabled = true;
                        _btnRefreshAddon.Text = "Check Status";
                    }
                }
            };
            actionFlow.Controls.Add(_btnRefreshAddon);

            _btnOpenSavedVars = MakeStyledButton("Open SavedVariables", CTextSub);
            _btnOpenSavedVars.Margin = new Padding(0, 0, S(8), S(6));
            _btnOpenSavedVars.Click += (_, _) =>
            {
                string live = _txtAddonEsoPath.Text.Trim();
                if (string.IsNullOrWhiteSpace(live)) live = AddonInstallerService.FindEsoLiveDirectory() ?? string.Empty;
                if (!string.IsNullOrWhiteSpace(live) && Directory.Exists(live))
                {
                    string target = Path.Combine(live, "SavedVariables");
                    if (!Directory.Exists(target)) Directory.CreateDirectory(target);
                    AddonInstallerService.OpenFolderInExplorer(target);
                }
                else
                {
                    FissalBox.Show("Elder Scrolls Online live folder not found.", "Folder Error");
                }
            };
            actionFlow.Controls.Add(_btnOpenSavedVars);

            formPanel.Controls.Add(actionFlow, 1, 5);

            formPanel.Controls.Add(MakeFieldLabel("In-Game Notice:"), 0, 6);
            var noticeLabel = new Label
            {
                Text = "⚡ Note: If ESO is running when installing or updating, type /reloadui in-game to load new scripts.",
                ForeColor = CGoldBrt,
                Font = Mono(8f, _scale, FontStyle.Italic),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                Tag = "sub",
            };
            formPanel.Controls.Add(noticeLabel, 1, 6);

            layout.Controls.Add(formPanel, 0, 0);

            // Card 2: Required Dependencies & Data Utilities
            var depsPanel = new TableLayoutPanel
            {
                Dock = DockStyle.Top,
                ColumnCount = 3,
                RowCount = 4,
                BackColor = CPanelBg,
                Padding = new Padding(S(16)),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, S(12)),
                Tag = "card"
            };
            depsPanel.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            depsPanel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            depsPanel.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            var depsHeader = new Label
            {
                Text = "ESO ADDON DEPENDENCIES & DATA UTILITIES",
                UseMnemonic = false,
                ForeColor = CGoldBrt,
                Font = Title(11f, _scale, FontStyle.Bold),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, S(14)),
                Tag = "header"
            };
            depsPanel.Controls.Add(depsHeader, 0, 0);
            depsPanel.SetColumnSpan(depsHeader, 3);

            depsPanel.Controls.Add(MakeFieldLabel("LibHistoire:"), 0, 1);
            _lblLibHistoireStatus = new Label
            {
                Text = "Checking...",
                ForeColor = CTextSub,
                Font = Mono(8.5f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                Tag = "semantic-status",
            };
            depsPanel.Controls.Add(_lblLibHistoireStatus, 1, 1);

            _btnInstallLibHistoire = MakeStyledButton("⚡ Install LibHistoire", CGoldBrt);
            _btnInstallLibHistoire.AutoSize = true;
            _btnInstallLibHistoire.Click += async (_, _) =>
            {
                string live = _txtAddonEsoPath.Text.Trim();
                if (string.IsNullOrWhiteSpace(live)) live = AddonInstallerService.FindEsoLiveDirectory() ?? string.Empty;
                if (string.IsNullOrWhiteSpace(live) || !Directory.Exists(live))
                {
                    FissalBox.Show("Elder Scrolls Online live folder not found.", "Folder Error");
                    return;
                }
                _btnInstallLibHistoire.Enabled = false;
                _btnInstallLibHistoire.Text = "Installing...";
                try
                {
                    bool ok = await AddonInstallerService.DownloadAndInstallDependencyAsync(live, "LibHistoire", AddonInstallerService.LibHistoireDownloadUrl);
                    if (IsDisposed) return;
                    RefreshAddonView();
                    FissalBox.Show(ok ? "LibHistoire installed successfully! If ESO is running, type /reloadui in-game." : "Failed to verify or install signed LibHistoire package from repository mirror.", "LibHistoire");
                }
                catch (Exception ex)
                {
                    if (!IsDisposed) FissalBox.Show($"LibHistoire install error: {ex.Message}", "LibHistoire");
                }
                finally
                {
                    if (!IsDisposed && !_btnInstallLibHistoire.IsDisposed)
                    {
                        _btnInstallLibHistoire.Enabled = true;
                        _btnInstallLibHistoire.Text = "⚡ Install LibHistoire";
                    }
                }
            };
            depsPanel.Controls.Add(_btnInstallLibHistoire, 2, 1);

            depsPanel.Controls.Add(MakeFieldLabel("LibAddonMenu-2.0:"), 0, 2);
            _lblLibAddonMenuStatus = new Label
            {
                Text = "Checking...",
                ForeColor = CTextSub,
                Font = Mono(8.5f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                Tag = "semantic-status",
            };
            depsPanel.Controls.Add(_lblLibAddonMenuStatus, 1, 2);

            _btnInstallLibAddonMenu = MakeStyledButton("⚡ Install LibAddonMenu", CGoldBrt);
            _btnInstallLibAddonMenu.AutoSize = true;
            _btnInstallLibAddonMenu.Click += async (_, _) =>
            {
                string live = _txtAddonEsoPath.Text.Trim();
                if (string.IsNullOrWhiteSpace(live)) live = AddonInstallerService.FindEsoLiveDirectory() ?? string.Empty;
                if (string.IsNullOrWhiteSpace(live) || !Directory.Exists(live))
                {
                    FissalBox.Show("Elder Scrolls Online live folder not found.", "Folder Error");
                    return;
                }
                _btnInstallLibAddonMenu.Enabled = false;
                _btnInstallLibAddonMenu.Text = "Installing...";
                try
                {
                    bool ok = await AddonInstallerService.DownloadAndInstallDependencyAsync(live, "LibAddonMenu-2.0", AddonInstallerService.LibAddonMenuDownloadUrl);
                    if (IsDisposed) return;
                    RefreshAddonView();
                    FissalBox.Show(ok ? "LibAddonMenu-2.0 installed successfully! If ESO is running, type /reloadui in-game." : "Failed to verify or install signed LibAddonMenu-2.0 package from repository mirror.", "LibAddonMenu-2.0");
                }
                catch (Exception ex)
                {
                    if (!IsDisposed) FissalBox.Show($"LibAddonMenu install error: {ex.Message}", "LibAddonMenu-2.0");
                }
                finally
                {
                    if (!IsDisposed && !_btnInstallLibAddonMenu.IsDisposed)
                    {
                        _btnInstallLibAddonMenu.Enabled = true;
                        _btnInstallLibAddonMenu.Text = "⚡ Install LibAddonMenu";
                    }
                }
            };
            depsPanel.Controls.Add(_btnInstallLibAddonMenu, 2, 2);

            depsPanel.Controls.Add(MakeFieldLabel("TamrielTradeCentre:"), 0, 3);
            _lblTtcStatus = new Label
            {
                Text = "ℹ Optional — Required for in-game store bumping & price lookups",
                ForeColor = CTextSub,
                Font = Mono(8f, _scale),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                AutoEllipsis = true,
                Tag = "sub"
            };
            depsPanel.Controls.Add(_lblTtcStatus, 1, 3);

            var ttcFlow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.LeftToRight,
                AutoSize = true,
                WrapContents = false,
                Margin = new Padding(0)
            };
            _btnUpdateTtcPriceTable = MakeStyledButton("⚡ Update Price Table", CGoldBrt);
            _btnUpdateTtcPriceTable.AutoSize = true;
            _btnUpdateTtcPriceTable.Margin = new Padding(0, 0, S(6), 0);
            _btnUpdateTtcPriceTable.Click += async (_, _) =>
            {
                string live = _txtAddonEsoPath.Text.Trim();
                if (string.IsNullOrWhiteSpace(live)) live = AddonInstallerService.FindEsoLiveDirectory() ?? string.Empty;
                if (string.IsNullOrWhiteSpace(live) || !Directory.Exists(live))
                {
                    FissalBox.Show("Elder Scrolls Online live folder not found.", "Folder Error");
                    return;
                }
                _btnUpdateTtcPriceTable.Enabled = false;
                _btnUpdateTtcPriceTable.Text = "Downloading...";
                try
                {
                    bool ok = await AddonInstallerService.DownloadAndInstallTtcPriceTableAsync(live);
                    if (IsDisposed) return;
                    FissalBox.Show(ok ? "TTC PriceTable downloaded and updated successfully! If ESO is running, type /reloadui in-game." : "Failed to download TTC PriceTable from server.", "TTC PriceTable");
                }
                catch (Exception ex)
                {
                    if (!IsDisposed) FissalBox.Show($"TTC PriceTable error: {ex.Message}", "TTC PriceTable");
                }
                finally
                {
                    if (!IsDisposed && !_btnUpdateTtcPriceTable.IsDisposed)
                    {
                        _btnUpdateTtcPriceTable.Enabled = true;
                        _btnUpdateTtcPriceTable.Text = "⚡ Update Price Table";
                    }
                }
            };
            ttcFlow.Controls.Add(_btnUpdateTtcPriceTable);

            var btnVisitTtc = MakeStyledButton("Visit TTC Web", CTextSub);
            btnVisitTtc.AutoSize = true;
            btnVisitTtc.Click += (_, _) =>
            {
                try { Process.Start(new ProcessStartInfo("https://tamrieltradecentre.com") { UseShellExecute = true }); } catch { }
            };
            ttcFlow.Controls.Add(btnVisitTtc);

            depsPanel.Controls.Add(ttcFlow, 2, 3);
            layout.Controls.Add(depsPanel, 0, 1);

            // Card 3: In-Game Guide / Overview
            var guidePanel = new TableLayoutPanel
            {
                Dock = DockStyle.Top,
                ColumnCount = 1,
                RowCount = 2,
                BackColor = CPanelBg,
                Padding = new Padding(S(16)),
                AutoSize = true,
                Tag = "card",
            };
            var guideHeader = new Label
            {
                Text = "IN-GAME COMMANDS & COURIER PROTOCOL",
                UseMnemonic = false,
                ForeColor = CGoldBrt,
                Font = Title(11f, _scale, FontStyle.Bold),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, S(12)),
                Tag = "header",
            };
            guidePanel.Controls.Add(guideHeader, 0, 0);

            var guideText = new Label
            {
                Text = "• /fissal — Displays recorded sales count and courier telemetry in chat.\n" +
                       "• /reloadui — Flushes in-game history and SavedVariables to disk so Fissal Relay can sync immediately.\n" +
                       "• /fissal speedrun — Opens Flip Speedrun open-kiosk checklist with fastest house/shrine/player ports.\n" +
                       "• In-Person Kiosk Ground Recon: Automatically captures trader ownership, locations, and guild bids.\n" +
                       "• All-Guild Staff Management: Automatically snapshots roster states, bank deposits, and inactivity audits.",
                ForeColor = CTextSub,
                Font = Mono(8f, _scale),
                AutoSize = true,
                Tag = "sub",
            };
            guidePanel.Controls.Add(guideText, 0, 1);

            layout.Controls.Add(guidePanel, 0, 2);
            _addonView.Controls.Add(layout);
        }

        private void RefreshAddonView()
        {
            if (IsDisposed || !IsHandleCreated) return;
            string? customPath = _txtAddonEsoPath?.Text.Trim();
            if (string.IsNullOrWhiteSpace(customPath)) customPath = null;

            int seq = Interlocked.Increment(ref _addonRefreshSeq);
            _ = Task.Run(() =>
            {
                var status = AddonInstallerService.CheckAddonInstallStatus(customPath);
                if (IsDisposed || !IsHandleCreated || seq != Volatile.Read(ref _addonRefreshSeq)) return;
                try
                {
                    BeginInvoke(() =>
                    {
                        if (IsDisposed || seq != Volatile.Read(ref _addonRefreshSeq)) return;
                        ApplyAddonStatusToView(status);
                    });
                }
                catch { }
            });
        }

        private void ApplyAddonStatusToView(AddonStatusResult status)
        {
            if (_txtAddonEsoPath != null && !_txtAddonEsoPath.IsDisposed
                && string.IsNullOrWhiteSpace(_txtAddonEsoPath.Text)
                && !string.IsNullOrWhiteSpace(status.EsoLiveDirectory))
            {
                _txtAddonEsoPath.Text = status.EsoLiveDirectory;
            }

            _lblAddonInstalledVer.Text = status.InstalledVersion != null ? $"v{status.InstalledVersion}" : "Not Installed";
            _lblAddonInstalledVer.ForeColor = status.InstalledVersion != null ? CText : CBarFail;

            _lblAddonLatestVer.Text = $"v{status.LatestVersion} (Latest Available)";
            _lblAddonLatestVer.ForeColor = CGoldBrt;

            switch (status.State)
            {
                case AddonInstallState.UpToDate:
                    _lblAddonStatusBadge.Text = "● ADDON IS INSTALLED & UP TO DATE";
                    _lblAddonStatusBadge.ForeColor = CGreen;
                    _lblAddonStatusDetail.Text = $"Version {status.InstalledVersion} is active in ESO live directory.";
                    _lblAddonStatusDetail.ForeColor = CTextSub;
                    _btnInstallOrUpdateAddon.Text = "Repair / Reinstall Addon (v" + status.LatestVersion + ")";
                    _btnInstallOrUpdateAddon.ForeColor = CGoldBrt;
                    _btnInstallOrUpdateAddon.FlatAppearance.BorderColor = CGoldBrt;
                    _btnInstallOrUpdateAddon.BackColor = CBtnBg;
                    _btnInstallOrUpdateAddon.Tag = "btn-gold";
                    break;

                case AddonInstallState.UpdateAvailable:
                    _lblAddonStatusBadge.Text = "▲ ADDON UPDATE REQUIRED";
                    _lblAddonStatusBadge.ForeColor = CWarn;
                    _lblAddonStatusDetail.Text = status.StatusMessage;
                    _lblAddonStatusDetail.ForeColor = CTextSub;
                    _btnInstallOrUpdateAddon.Text = "Update Addon to v" + status.LatestVersion + " Now";
                    _btnInstallOrUpdateAddon.ForeColor = CGreen;
                    _btnInstallOrUpdateAddon.FlatAppearance.BorderColor = CGreen;
                    _btnInstallOrUpdateAddon.BackColor = CBtnBg;
                    _btnInstallOrUpdateAddon.Tag = "btn-green";
                    break;

                case AddonInstallState.NotInstalled:
                    _lblAddonStatusBadge.Text = "✖ ADDON NOT INSTALLED";
                    _lblAddonStatusBadge.ForeColor = CBarFail;
                    _lblAddonStatusDetail.Text = "FissalRelay folder is missing from ESO live AddOns directory.";
                    _lblAddonStatusDetail.ForeColor = CTextSub;
                    _btnInstallOrUpdateAddon.Text = "Install Fissal Relay Addon (v" + status.LatestVersion + ")";
                    _btnInstallOrUpdateAddon.ForeColor = CGreen;
                    _btnInstallOrUpdateAddon.FlatAppearance.BorderColor = CGreen;
                    _btnInstallOrUpdateAddon.BackColor = CBtnBg;
                    _btnInstallOrUpdateAddon.Tag = "btn-green";
                    break;

                case AddonInstallState.EsoNotFound:
                default:
                    _lblAddonStatusBadge.Text = "? ESO LIVE DIRECTORY NOT FOUND";
                    _lblAddonStatusBadge.ForeColor = CWarn;
                    _lblAddonStatusDetail.Text = "Could not locate Elder Scrolls Online live folder. Use 'Browse...' to select it.";
                    _lblAddonStatusDetail.ForeColor = CTextSub;
                    _btnInstallOrUpdateAddon.Text = "Install Addon";
                    _btnInstallOrUpdateAddon.ForeColor = CTextSub;
                    _btnInstallOrUpdateAddon.FlatAppearance.BorderColor = CTextSub;
                    _btnInstallOrUpdateAddon.BackColor = CBtnBg;
                    _btnInstallOrUpdateAddon.Tag = "btn-sub";
                    break;
            }

            if (status.EsoLiveFound)
            {
                if (status.LibHistoireInstalled)
                {
                    _lblLibHistoireStatus.Text = "● LibHistoire: Installed";
                    _lblLibHistoireStatus.ForeColor = CGreen;
                    _btnInstallLibHistoire.Text = "✓ Reinstall / Update";
                    _btnInstallLibHistoire.ForeColor = CTextSub;
                    _btnInstallLibHistoire.FlatAppearance.BorderColor = CTextSub;
                    _btnInstallLibHistoire.BackColor = CBtnBg;
                    _btnInstallLibHistoire.Tag = "btn-sub";
                }
                else
                {
                    _lblLibHistoireStatus.Text = "▲ LibHistoire: Missing (Required for Sales Sync)";
                    _lblLibHistoireStatus.ForeColor = CBarFail;
                    _btnInstallLibHistoire.Text = "⚡ Install LibHistoire";
                    _btnInstallLibHistoire.ForeColor = CGoldBrt;
                    _btnInstallLibHistoire.FlatAppearance.BorderColor = CGoldBrt;
                    _btnInstallLibHistoire.BackColor = CBtnBg;
                    _btnInstallLibHistoire.Tag = "btn-gold";
                }

                if (status.LibAddonMenuInstalled)
                {
                    _lblLibAddonMenuStatus.Text = "● LibAddonMenu-2.0: Installed";
                    _lblLibAddonMenuStatus.ForeColor = CGreen;
                    _btnInstallLibAddonMenu.Text = "✓ Reinstall / Update";
                    _btnInstallLibAddonMenu.ForeColor = CTextSub;
                    _btnInstallLibAddonMenu.FlatAppearance.BorderColor = CTextSub;
                    _btnInstallLibAddonMenu.BackColor = CBtnBg;
                    _btnInstallLibAddonMenu.Tag = "btn-sub";
                }
                else
                {
                    _lblLibAddonMenuStatus.Text = "▲ LibAddonMenu-2.0: Missing (Required for Settings)";
                    _lblLibAddonMenuStatus.ForeColor = CWarn;
                    _btnInstallLibAddonMenu.Text = "⚡ Install LibAddonMenu";
                    _btnInstallLibAddonMenu.ForeColor = CGoldBrt;
                    _btnInstallLibAddonMenu.FlatAppearance.BorderColor = CGoldBrt;
                    _btnInstallLibAddonMenu.BackColor = CBtnBg;
                    _btnInstallLibAddonMenu.Tag = "btn-gold";
                }
            }
            else
            {
                _lblLibHistoireStatus.Text = "● LibHistoire: Unknown (ESO Path needed)";
                _lblLibHistoireStatus.ForeColor = CTextSub;
                _lblLibAddonMenuStatus.Text = "● LibAddonMenu-2.0: Unknown (ESO Path needed)";
                _lblLibAddonMenuStatus.ForeColor = CTextSub;
            }
        }

        // ═════════════════════════════════════════════════════════════════════
        // 3. SETUP & PAIRING VIEW
        // ═════════════════════════════════════════════════════════════════════
        private void InitSetupView()
        {
            var layout = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                ColumnCount = 1,
                RowCount = 4,
                AutoScroll = true,
                Padding = new Padding(S(16)),
            };
            layout.HorizontalScroll.Enabled = false;
            layout.HorizontalScroll.Visible = false;
            layout.HandleCreated += (_, _) => FissalTheme.ApplyDarkScrollbars(layout.Handle);
            layout.Resize += (_, _) =>
            {
                layout.HorizontalScroll.Maximum = 0;
                layout.HorizontalScroll.Visible = false;
            };
            _setupLayout = layout;

            layout.AutoScrollMargin = new Size(0, S(24));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));

            // Card 1: Device Authentication & Pairing
            var authPanel = new TableLayoutPanel
            {
                Dock = DockStyle.Top,
                ColumnCount = 2,
                RowCount = 5,
                BackColor = CPanelBg,
                Padding = new Padding(S(16)),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, S(12)),
                Tag = "card",
            };
            authPanel.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            authPanel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));

            var authHeader = new Label
            {
                Text = "DEVICE AUTHENTICATION & PAIRING",
                UseMnemonic = false,
                ForeColor = CGoldBrt,
                Font = Title(11f, _scale, FontStyle.Bold),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, S(14)),
                Tag = "header",
            };
            authPanel.Controls.Add(authHeader, 0, 0);
            authPanel.SetColumnSpan(authHeader, 2);

            authPanel.Controls.Add(MakeFieldLabel("Trader Display Name:"), 0, 1);
            _txtDisplayName = MakeStyledTextBox(AppConfig.Instance.DisplayName);
            _txtDisplayName.AccessibleName = "Trader Display Name";
            _txtDisplayName.Margin = new Padding(0, S(3), 0, S(6));
            authPanel.Controls.Add(_txtDisplayName, 1, 1);

            authPanel.Controls.Add(MakeFieldLabel("Relay Pairing Code:"), 0, 2);
            var pairLayout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, AutoSize = true, Margin = new Padding(0, S(3), 0, S(6)) };
            pairLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            pairLayout.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            _txtPairingCode = MakeStyledTextBox(AppConfig.Instance.PairingCode);
            _txtPairingCode.AccessibleName = "Relay 6-digit pairing code";
            pairLayout.Controls.Add(_txtPairingCode, 0, 0);

            _btnPairDevice = MakeStyledButton("Pair Device Now", CGreen);
            _btnPairDevice.Margin = new Padding(S(8), 0, 0, 0);
            _btnPairDevice.Click += async (_, _) => await RunDevicePairingAsync();
            pairLayout.Controls.Add(_btnPairDevice, 1, 0);
            authPanel.Controls.Add(pairLayout, 1, 2);

            authPanel.Controls.Add(MakeFieldLabel("Pairing Status:"), 0, 3);
            _lblPairingStatus = new Label
            {
                Text = "Inspecting...",
                ForeColor = CText,
                Font = Mono(9f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                Margin = new Padding(0, S(4), 0, S(6)),
                Tag = "semantic-pairing-status",
            };
            authPanel.Controls.Add(_lblPairingStatus, 1, 3);

            authPanel.Controls.Add(MakeFieldLabel("Device Details:"), 0, 4);
            _lblDeviceInfo = new Label
            {
                Text = "Loading...",
                ForeColor = CTextSub,
                Font = Mono(8f, _scale),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                Margin = new Padding(0, S(3), 0, 0),
                Tag = "sub",
            };
            authPanel.Controls.Add(_lblDeviceInfo, 1, 4);

            layout.Controls.Add(authPanel, 0, 0);

            // Card 2: Lightweight 1-line ESO Addon Status Banner
            var addonBanner = new TableLayoutPanel
            {
                Dock = DockStyle.Top,
                ColumnCount = 2,
                RowCount = 1,
                BackColor = CPanelBg,
                Padding = new Padding(S(14), S(10), S(14), S(10)),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, S(12)),
                Tag = "card"
            };
            addonBanner.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            addonBanner.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            _lblSetupAddonStatus = new Label
            {
                Text = "● Checking addon...",
                ForeColor = CGoldBrt,
                Font = Mono(8.5f, _scale, FontStyle.Bold),
                Dock = DockStyle.Fill,
                TextAlign = ContentAlignment.MiddleLeft,
                Tag = "semantic-setup-addon",
            };
            addonBanner.Controls.Add(_lblSetupAddonStatus, 0, 0);

            var btnGoToAddon = MakeStyledButton("Go to ESO Addon Manager →", CText);
            btnGoToAddon.AutoSize = true;
            btnGoToAddon.Click += (_, _) => SwitchTab("addon");
            addonBanner.Controls.Add(btnGoToAddon, 1, 0);

            layout.Controls.Add(addonBanner, 0, 1);

            // Card 3: Relay Preferences & Network Endpoints
            var prefsPanel = new TableLayoutPanel
            {
                Dock = DockStyle.Top,
                ColumnCount = 2,
                RowCount = 6,
                BackColor = CPanelBg,
                Padding = new Padding(S(16)),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, S(12)),
                Tag = "card",
            };
            prefsPanel.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            prefsPanel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));

            var prefsHeader = new Label
            {
                Text = "RELAY PREFERENCES & ENDPOINTS",
                UseMnemonic = false,
                ForeColor = CGoldBrt,
                Font = Title(11f, _scale, FontStyle.Bold),
                AutoSize = true,
                Margin = new Padding(0, 0, 0, S(14)),
                Tag = "header",
            };
            prefsPanel.Controls.Add(prefsHeader, 0, 0);
            prefsPanel.SetColumnSpan(prefsHeader, 2);

            prefsPanel.Controls.Add(MakeFieldLabel("Sync Server URL:"), 0, 1);
            _txtServerUrl = MakeStyledTextBox(AppConfig.Instance.ServerUrl);
            _txtServerUrl.AccessibleName = "Sync Server URL";
            _txtServerUrl.Margin = new Padding(0, S(3), 0, S(8));
            prefsPanel.Controls.Add(_txtServerUrl, 1, 1);

            int toggleH = ST(28);

            prefsPanel.Controls.Add(MakeFieldLabel("Windows Startup:"), 0, 2);
            _tglRunOnStartup = new DwemerToggleControl("Launch Fissal Relay automatically on login", () => CGreen, () => _scale, StartupHelper.IsStartupEnabled(), toggleH)
            {
                Margin = new Padding(0, S(3), 0, S(6))
            };
            _tglRunOnStartup.CheckedChanged += (_, _) =>
            {
                if (_suppressPrefToggleEvents) return;
                bool nowOn = _tglRunOnStartup.Checked;
                var cfg = AppConfig.Instance;
                bool prev = cfg.RunOnStartup;
                StartupHelper.SetStartup(nowOn);
                cfg.RunOnStartup = nowOn;
                if (!cfg.Save())
                {
                    cfg.RunOnStartup = prev;
                    StartupHelper.SetStartup(prev);
                    _suppressPrefToggleEvents = true;
                    try { _tglRunOnStartup.Checked = prev; } finally { _suppressPrefToggleEvents = false; }
                    FissalBox.Show("Could not save Windows Startup preference to config.json; reverted.", "Save Failed");
                    return;
                }
                _notifyStartupChanged?.Invoke(nowOn);
            };
            prefsPanel.Controls.Add(_tglRunOnStartup, 1, 2);

            prefsPanel.Controls.Add(MakeFieldLabel("Background Alerts:"), 0, 3);
            _tglSilentSync = new DwemerToggleControl("Mute routine sync popups & chimes", () => CGreen, () => _scale, AppConfig.Instance.SilentSync, toggleH)
            {
                Margin = new Padding(0, S(3), 0, S(6))
            };
            _tglSilentSync.CheckedChanged += (_, _) =>
            {
                if (_suppressPrefToggleEvents) return;
                var cfg = AppConfig.Instance;
                bool prev = cfg.SilentSync;
                bool next = _tglSilentSync.Checked;
                cfg.SilentSync = next;
                if (!cfg.Save())
                {
                    cfg.SilentSync = prev;
                    _suppressPrefToggleEvents = true;
                    try { _tglSilentSync.Checked = prev; } finally { _suppressPrefToggleEvents = false; }
                    FissalBox.Show("Could not save Silent Sync preference to config.json; reverted.", "Save Failed");
                    return;
                }
                _notifySilentSyncChanged?.Invoke(cfg.SilentSync);
            };
            prefsPanel.Controls.Add(_tglSilentSync, 1, 3);

            prefsPanel.Controls.Add(MakeFieldLabel("MasterMerchant Sync:"), 0, 4);
            _tglSyncMm = new DwemerToggleControl("Upload legacy GS00–GS17 files (off = auto-optimized)", () => CWarn, () => _scale, AppConfig.Instance.SyncMasterMerchantFiles, toggleH)
            {
                Margin = new Padding(0, S(3), 0, S(8))
            };
            _tglSyncMm.CheckedChanged += (_, _) =>
            {
                if (_suppressPrefToggleEvents) return;
                var cfg = AppConfig.Instance;
                bool prev = cfg.SyncMasterMerchantFiles;
                cfg.SyncMasterMerchantFiles = _tglSyncMm.Checked;
                if (!cfg.Save())
                {
                    cfg.SyncMasterMerchantFiles = prev;
                    _suppressPrefToggleEvents = true;
                    try { _tglSyncMm.Checked = prev; } finally { _suppressPrefToggleEvents = false; }
                    FissalBox.Show("Could not save MasterMerchant sync setting to config.json; reverted.", "Save Failed");
                    return;
                }
                UpdateSyncReadinessAndMetrics(forceDiskCheck: false);
            };
            prefsPanel.Controls.Add(_tglSyncMm, 1, 4);

            prefsPanel.Controls.Add(MakeFieldLabel("Preferences Actions:"), 0, 5);
            var btnRow = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                FlowDirection = FlowDirection.LeftToRight,
                AutoSize = true,
                Margin = new Padding(0, S(4), 0, 0),
            };

            _btnSaveSetup = MakeStyledButton("Save Settings", CGoldBrt);
            _btnSaveSetup.Margin = new Padding(0, 0, S(8), S(4));
            _btnSaveSetup.Click += async (_, _) =>
            {
                var cfg = AppConfig.Instance;
                var candidateUrl = _txtServerUrl.Text.Trim();
                if (!string.IsNullOrWhiteSpace(candidateUrl) && candidateUrl.StartsWith("http://redfur.ech-o.net", StringComparison.OrdinalIgnoreCase))
                {
                    candidateUrl = "https://" + candidateUrl.Substring("http://".Length);
                    _txtServerUrl.Text = candidateUrl;
                }
                if (string.IsNullOrWhiteSpace(candidateUrl) || !AppConfig.IsSecureEndpoint(candidateUrl))
                {
                    FissalBox.Show("Server URL must use HTTPS (or localhost for local development).", "Insecure Server URL");
                    return;
                }

                var rawName = _txtDisplayName.Text.Trim();
                bool allowReserved = cfg.IsVerifiedPaired;
                string finalName = cfg.DisplayName;
                if (!string.IsNullOrWhiteSpace(rawName))
                {
                    var normalized = UploadService.NormalizeLabel(rawName, allowReserved);
                    if (normalized == null)
                    {
                        FissalBox.Show(
                            !allowReserved && UploadService.IsReservedLabel(rawName)
                                ? "That display name is reserved. Please use your own ESO or Discord @Tag."
                                : "Display name may only contain letters, numbers, spaces, @, ., _, or -.",
                            "Invalid Display Name");
                        return;
                    }
                    finalName = normalized;
                }

                string prevName = cfg.DisplayName;
                string prevCode = cfg.PairingCode;
                string prevUrl = cfg.ServerUrl;
                bool nameChanged = !string.Equals(prevName, finalName, StringComparison.Ordinal);

                cfg.WithLock(c =>
                {
                    c.DisplayName = finalName;
                    c.PairingCode = _txtPairingCode.Text.Trim();
                    c.ServerUrl = candidateUrl;
                });

                if (!cfg.Save())
                {
                    cfg.WithLock(c =>
                    {
                        c.DisplayName = prevName;
                        c.PairingCode = prevCode;
                        c.ServerUrl = prevUrl;
                    });
                    RefreshSetupView();
                    FissalBox.Show("Could not save settings to config.json. Previous values were restored.", "Save Failed");
                    return;
                }
                RefreshSetupView();

                _btnSaveSetup.Enabled = false;
                try
                {
                    if (nameChanged && !string.IsNullOrWhiteSpace(cfg.DeviceToken))
                    {
                        try
                        {
                            using var cts = new CancellationTokenSource(3000);
                            await _watcher.UpdateDeviceLabelAsync(cfg.DisplayName, cts.Token);
                        }
                        catch { }
                    }
                    if (IsDisposed) return;
                    FissalBox.Show("Relay settings saved successfully!", "Settings Saved");
                }
                finally
                {
                    if (!IsDisposed && !_btnSaveSetup.IsDisposed)
                        _btnSaveSetup.Enabled = true;
                }
            };
            btnRow.Controls.Add(_btnSaveSetup);

            _btnTestConnection = MakeStyledButton("Test Server Ping", CText);
            _btnTestConnection.Margin = new Padding(0, 0, S(8), S(4));
            _btnTestConnection.Click += async (_, _) =>
            {
                _btnTestConnection.Enabled = false;
                _btnTestConnection.Text = "Pinging...";
                try
                {
                    var (ok, msg) = await _watcher.PingServerAsync();
                    if (IsDisposed) return;
                    FissalBox.Show(ok ? $"Connected to Redfur server lattice! ({msg})" : $"Could not establish signal to the upload endpoint: {msg}", "Connection Test");
                }
                catch (Exception ex)
                {
                    if (!IsDisposed)
                        FissalBox.Show($"Ping error: {ex.Message}", "Connection Test");
                }
                finally
                {
                    if (!IsDisposed && !_btnTestConnection.IsDisposed)
                    {
                        _btnTestConnection.Enabled = true;
                        _btnTestConnection.Text = "Test Server Ping";
                    }
                }
            };
            btnRow.Controls.Add(_btnTestConnection);

            prefsPanel.Controls.Add(btnRow, 1, 5);
            layout.Controls.Add(prefsPanel, 0, 2);

            _setupView.Controls.Add(layout);
        }

        private async Task RunDevicePairingAsync()
        {
            string code = _txtPairingCode.Text.Replace(" ", "").Replace("-", "").Trim();
            var cfg = AppConfig.Instance;
            if (string.IsNullOrWhiteSpace(code))
            {
                FissalBox.Show("Please enter a 6-digit pairing code from the Redfur web interface.", "Pairing Code Missing");
                return;
            }

            var candidateUrl = _txtServerUrl.Text.Trim();
            if (!string.IsNullOrWhiteSpace(candidateUrl))
            {
                if (candidateUrl.StartsWith("http://redfur.ech-o.net", StringComparison.OrdinalIgnoreCase))
                {
                    candidateUrl = "https://" + candidateUrl.Substring("http://".Length);
                    _txtServerUrl.Text = candidateUrl;
                }
                if (!AppConfig.IsSecureEndpoint(candidateUrl))
                {
                    FissalBox.Show("Server URL must use HTTPS (or localhost for local development).", "Insecure Server URL");
                    return;
                }
            }

            _btnPairDevice.Enabled = false;
            _btnPairDevice.Text = "Pairing...";

            string prevName = cfg.DisplayName;
            string prevCode = cfg.PairingCode;
            string prevUrl = cfg.ServerUrl;

            try
            {
                cfg.WithLock(c =>
                {
                    c.PairingCode = code;
                    var rawName = _txtDisplayName.Text.Trim();
                    if (!string.IsNullOrWhiteSpace(rawName))
                    {
                        var normalized = UploadService.NormalizeLabel(rawName, allowReserved: c.IsVerifiedPaired);
                        if (normalized != null) c.DisplayName = normalized;
                    }
                    if (!string.IsNullOrWhiteSpace(candidateUrl))
                        c.ServerUrl = candidateUrl;
                });

                if (!cfg.Save())
                {
                    cfg.WithLock(c =>
                    {
                        c.DisplayName = prevName;
                        c.PairingCode = prevCode;
                        c.ServerUrl = prevUrl;
                    });
                    FissalBox.Show("Could not write Relay settings to config.json before pairing.", "Save Failed");
                    return;
                }

                var (paired, message) = await _watcher.PairDeviceAsync();
                if (IsDisposed) return;

                if (paired)
                {
                    _txtPairingCode.Text = string.Empty;
                    RefreshSetupView();
                    try
                    {
                        if (!string.IsNullOrWhiteSpace(cfg.DisplayName))
                        {
                            using var cts = new CancellationTokenSource(3000);
                            await _watcher.UpdateDeviceLabelAsync(cfg.DisplayName, cts.Token);
                        }
                    }
                    catch { }
                    if (IsDisposed) return;
                    _ = _watcher.StartAsync();
                    RefreshSyncView();
                    FissalBox.Show(message, "Pairing Complete");
                }
                else
                {
                    FissalBox.Show($"Pairing failed: {message}", "Pairing Error");
                }
            }
            catch (Exception ex)
            {
                if (!IsDisposed)
                    FissalBox.Show($"Exception during pairing: {ex.Message}", "Pairing Exception");
            }
            finally
            {
                if (!IsDisposed && !_btnPairDevice.IsDisposed)
                {
                    _btnPairDevice.Enabled = true;
                    _btnPairDevice.Text = "Pair Device Now";
                    RefreshSetupView();
                }
            }
        }

        private void RefreshSetupView()
        {
            if (IsDisposed || !IsHandleCreated) return;
            var cfg = AppConfig.Instance;
            if (!_txtDisplayName.Focused) _txtDisplayName.Text = cfg.DisplayName;
            if (!_txtPairingCode.Focused) _txtPairingCode.Text = cfg.PairingCode;
            if (!_txtServerUrl.Focused) _txtServerUrl.Text = cfg.ServerUrl;

            bool hasToken = !string.IsNullOrWhiteSpace(cfg.DeviceToken);
            bool isAnon = cfg.IsAnonymousToken;

            if (hasToken && !isAnon)
            {
                _lblPairingStatus.Text = "✔ PAIRED WITH LATTICE (Verified Device Token Active)";
                _lblPairingStatus.ForeColor = CGreen;
            }
            else if (isAnon)
            {
                _lblPairingStatus.Text = "● ANONYMOUS SYNC MODE (Bank-Only / Quarantine Flagged — Enter 6-Digit Code for Full Recognition)";
                _lblPairingStatus.ForeColor = CGoldBrt;
            }
            else
            {
                _lblPairingStatus.Text = "✖ UNPAIRED / CODE REQUIRED";
                _lblPairingStatus.ForeColor = CBarFail;
            }

            _navBadgePanel?.Invalidate();

            string authMode = (hasToken && isAnon)
                ? "Anonymous Token (rfr_anon_... / Bank-Only Quarantine)"
                : hasToken
                    ? "Verified Device Token (rfr_... / DPAPI Encrypted)"
                    : "Unlinked";
            _lblDeviceInfo.Text = $"Auth Mode: {authMode}\nToken Storage: DPAPI Encrypted (CurrentUser)\nUpdate Endpoint: {cfg.UpdateUrl}";
            RefreshPreferencesControls();
            UpdateSyncReadinessAndMetrics(forceDiskCheck: true);

            if (_lblSetupAddonStatus != null && !_lblSetupAddonStatus.IsDisposed)
            {
                int seq = Interlocked.Increment(ref _setupRefreshSeq);
                _ = Task.Run(() =>
                {
                    var addonStatus = AddonInstallerService.CheckAddonInstallStatus();
                    if (IsDisposed || !IsHandleCreated || seq != Volatile.Read(ref _setupRefreshSeq)) return;
                    try
                    {
                        BeginInvoke(() =>
                        {
                            if (IsDisposed || _lblSetupAddonStatus.IsDisposed || seq != Volatile.Read(ref _setupRefreshSeq)) return;
                            switch (addonStatus.State)
                            {
                                case AddonInstallState.UpToDate:
                                    _lblSetupAddonStatus.Text = $"● Addon v{addonStatus.InstalledVersion} is Installed & Up to Date";
                                    _lblSetupAddonStatus.ForeColor = CGreen;
                                    break;
                                case AddonInstallState.UpdateAvailable:
                                    _lblSetupAddonStatus.Text = $"▲ Update Available: v{addonStatus.InstalledVersion ?? "?"} installed → v{addonStatus.LatestVersion} available";
                                    _lblSetupAddonStatus.ForeColor = CWarn;
                                    break;
                                case AddonInstallState.NotInstalled:
                                    _lblSetupAddonStatus.Text = "✖ Addon Not Installed";
                                    _lblSetupAddonStatus.ForeColor = CBarFail;
                                    break;
                                case AddonInstallState.EsoNotFound:
                                default:
                                    _lblSetupAddonStatus.Text = "⚠ ESO Directory Not Found";
                                    _lblSetupAddonStatus.ForeColor = CWarn;
                                    break;
                            }
                        });
                    }
                    catch { }
                });
            }
        }

        public void RefreshPreferencesControls()
        {
            if (IsDisposed || !IsHandleCreated) return;
            if (InvokeRequired)
            {
                try { BeginInvoke(RefreshPreferencesControls); } catch { }
                return;
            }
            _suppressPrefToggleEvents = true;
            try
            {
                var cfg = AppConfig.Instance;
                if (_tglRunOnStartup != null && !_tglRunOnStartup.IsDisposed)
                    _tglRunOnStartup.Checked = StartupHelper.IsStartupEnabled();
                if (_tglSilentSync != null && !_tglSilentSync.IsDisposed)
                    _tglSilentSync.Checked = cfg.SilentSync;
                if (_tglSyncMm != null && !_tglSyncMm.IsDisposed)
                    _tglSyncMm.Checked = cfg.SyncMasterMerchantFiles;
            }
            finally
            {
                _suppressPrefToggleEvents = false;
            }
        }
    }
}
