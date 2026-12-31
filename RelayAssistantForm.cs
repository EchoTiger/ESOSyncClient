using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using static RedfurSync.FissalTheme;

namespace RedfurSync
{
    internal sealed class RelayAssistantForm : Form
    {
        [DllImport("user32.dll")]
        private static extern int SendMessage(IntPtr hWnd, int message, int wParam, int lParam);
        [DllImport("user32.dll")]
        private static extern bool ReleaseCapture();

        private readonly Func<string, Action<string>?, CancellationToken, Task<(bool ok, string message, string model)>> _askStream;
        private readonly Func<string> _getHarnessContext;
        private readonly FissalHarnessService _harnessService;
        private readonly FlowLayoutPanel _transcript;
        private readonly TextBox _prompt;
        private readonly Label _status;
        private Label _model = null!;
        private readonly Button _send;
        private CheckBox _harness = null!;
        private CheckBox _writePermissions = null!;
        private readonly float _scale;
        private readonly List<(string role, string text)> _history = new();
        private CancellationTokenSource? _activeRequestCts;
        private bool _suppressHarnessCheckEvents;

        private int S(int v) => (int)Math.Round(v * _scale);

        public RelayAssistantForm(FileWatcherService watcher)
            : this(
                watcher.AskFissalStreamAsync,
                watcher.GetAssistantContext,
                async label =>
                {
                    using var cts = new CancellationTokenSource(3000);
                    var (ok, _) = await watcher.UpdateDeviceLabelAsync(label, cts.Token).ConfigureAwait(false);
                    return ok;
                })
        {
        }

        public RelayAssistantForm(
            Func<string, Task<(bool ok, string message, string model)>> ask,
            Func<string> getHarnessContext)
            : this((prompt, _, _) => ask(prompt), getHarnessContext, null)
        {
        }

        public RelayAssistantForm(
            Func<string, Action<string>?, CancellationToken, Task<(bool ok, string message, string model)>> askStream,
            Func<string> getHarnessContext,
            Func<string, Task<bool>>? propagateDisplayNameAsync = null)
        {
            _askStream = askStream;
            _getHarnessContext = getHarnessContext;
            _harnessService = new FissalHarnessService(AppConfig.Instance, StartupHelper.SetStartup, propagateDisplayNameAsync);
            AutoScaleMode = AutoScaleMode.None;
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.CenterScreen;
            BackColor = CBg;
            ForeColor = CText;
            Text = "Ask Fissal - Relay Assistant";
            KeyPreview = true;
            CreateHandle();
            _scale = GetScale(Handle);
            FissalTheme.ApplyWindowDarkMode(Handle);

            var wa = Screen.FromHandle(Handle)?.WorkingArea ?? Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1920, 1080);
            MinimumSize = new Size(Math.Min(S(680), wa.Width - 32), Math.Min(S(540), wa.Height - 40));
            Size = new Size(Math.Min(S(880), wa.Width - 40), Math.Min(S(720), wa.Height - 48));

            var shell = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                Padding = new Padding(S(20)),
                ColumnCount = 1,
                RowCount = 6,
                BackColor = CBg,
            };
            // Row 0: Window bar, Row 1: Header, Row 2: Quick actions, Row 3: Transcript (100%), Row 4: Composer, Row 5: Footer
            shell.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            shell.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            shell.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            shell.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            shell.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            shell.RowStyles.Add(new RowStyle(SizeType.AutoSize));

            shell.Controls.Add(BuildWindowBar(), 0, 0);
            shell.Controls.Add(BuildHeader(), 0, 1);
            shell.Controls.Add(BuildQuickActions(), 0, 2);

            _transcript = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoScroll = true,
                FlowDirection = FlowDirection.TopDown,
                WrapContents = false,
                BackColor = CBg,
                Padding = new Padding(S(12)),
                Margin = new Padding(0, S(10), 0, S(10)),
                AccessibleName = "Conversation with Fissal",
            };
            _transcript.HandleCreated += (_, _) => FissalTheme.ApplyDarkScrollbars(_transcript.Handle);
            _transcript.Resize += (_, _) => ResizeMessageCards();
            shell.Controls.Add(_transcript, 0, 3);

            var composer = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                ColumnCount = 2,
                RowCount = 1,
                BackColor = CPanelBg,
                Padding = new Padding(S(10)),
                Margin = new Padding(0),
            };
            composer.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            composer.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            _prompt = new TextBox
            {
                Dock = DockStyle.Fill,
                Multiline = true,
                AcceptsReturn = true,
                MaxLength = 1200,
                ScrollBars = ScrollBars.Vertical,
                MinimumSize = new Size(0, S(72)),
                BackColor = CPanelBg,
                ForeColor = CText,
                BorderStyle = BorderStyle.FixedSingle,
                Font = Body(9f, _scale),
                AccessibleName = "Message Fissal",
            };
            _prompt.KeyDown += PromptKeyDown;
            composer.Controls.Add(_prompt, 0, 0);

            _send = MakeButton("Send  >", CGreen);
            _send.MinimumSize = new Size(S(104), S(72));
            _send.Margin = new Padding(S(10), 0, 0, 0);
            _send.AccessibleName = "Send message to Fissal";
            _send.Click += async (_, _) => await SendAsync();
            composer.Controls.Add(_send, 1, 0);
            shell.Controls.Add(composer, 0, 4);

            var footer = new TableLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, ColumnCount = 2, Margin = new Padding(0, S(8), 0, 0) };
            footer.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            footer.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            _status = new Label
            {
                AutoSize = true,
                ForeColor = CTextSub,
                Font = Body(8f, _scale),
                Text = "Enter sends. Shift+Enter adds a new line.",
                AccessibleName = "Assistant status",
                Anchor = AnchorStyles.Left,
            };
            footer.Controls.Add(_status, 0, 0);
            var close = MakeButton("Close", CTextSub);
            close.DialogResult = DialogResult.Cancel;
            footer.Controls.Add(close, 1, 0);
            shell.Controls.Add(footer, 0, 5);

            Controls.Add(shell);
            CancelButton = close;
            FormClosing += (_, _) => CancelActiveRequest();
            Paint += (_, args) =>
            {
                using var border = new Pen(CBorder, 1);
                args.Graphics.DrawRectangle(border, 0, 0, ClientSize.Width - 1, ClientSize.Height - 1);
            };
            Shown += (_, _) =>
            {
                AddMessage(false, "Greetings, friend! This one can help verify Relay setup, explain sync activity, and troubleshoot files. The **Fissal Harness** is an optional bridge that gives Fissal local Relay diagnostics for the current conversation. It starts read-only; you can separately allow carefully limited Relay settings changes.");
                _prompt.Focus();
            };
        }

        private void CancelActiveRequest()
        {
            // Only signal cancellation here; SendAsync owns disposing its CancellationTokenSource in finally.
            var cts = Volatile.Read(ref _activeRequestCts);
            if (cts != null)
            {
                try { cts.Cancel(); } catch (ObjectDisposedException) { }
            }
        }

        protected override void WndProc(ref Message message)
        {
            const int WmNcHitTest = 0x0084;
            int resizeGrip = S(8);
            base.WndProc(ref message);
            if (message.Msg != WmNcHitTest || WindowState == FormWindowState.Maximized) return;

            long lp = message.LParam.ToInt64();
            int sx = unchecked((short)(lp & 0xFFFF));
            int sy = unchecked((short)((lp >> 16) & 0xFFFF));
            var cursor = PointToClient(new Point(sx, sy));
            var left = cursor.X <= resizeGrip;
            var right = cursor.X >= ClientSize.Width - resizeGrip;
            var top = cursor.Y <= resizeGrip;
            var bottom = cursor.Y >= ClientSize.Height - resizeGrip;
            if (left && top) message.Result = (IntPtr)13;
            else if (right && top) message.Result = (IntPtr)14;
            else if (left && bottom) message.Result = (IntPtr)16;
            else if (right && bottom) message.Result = (IntPtr)17;
            else if (left) message.Result = (IntPtr)10;
            else if (right) message.Result = (IntPtr)11;
            else if (top) message.Result = (IntPtr)12;
            else if (bottom) message.Result = (IntPtr)15;
        }

        private Control BuildWindowBar()
        {
            var bar = new TableLayoutPanel
            {
                Dock = DockStyle.Fill,
                Height = S(34),
                ColumnCount = 3,
                Margin = new Padding(0, 0, 0, S(12)),
                BackColor = CBarBg,
            };
            bar.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            bar.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, S(42)));
            bar.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, S(42)));
            var title = new Label
            {
                Dock = DockStyle.Fill,
                Text = "  FISSAL // LOCAL RELAY TERMINAL",
                TextAlign = ContentAlignment.MiddleLeft,
                ForeColor = CGoldMid,
                Font = Mono(8f, _scale, FontStyle.Bold),
            };
            title.MouseDown += DragWindow;
            bar.MouseDown += DragWindow;
            bar.Controls.Add(title, 0, 0);

            var minimize = MakeWindowButton("_", "Minimize Ask Fissal");
            minimize.Click += (_, _) => WindowState = FormWindowState.Minimized;
            bar.Controls.Add(minimize, 1, 0);
            var close = MakeWindowButton("X", "Close Ask Fissal");
            close.ForeColor = CBarFail;
            close.Click += (_, _) => Close();
            bar.Controls.Add(close, 2, 0);
            return bar;
        }

        private Button MakeWindowButton(string text, string accessibleName)
        {
            var button = new Button
            {
                Dock = DockStyle.Fill,
                Text = text,
                AccessibleName = accessibleName,
                FlatStyle = FlatStyle.Flat,
                BackColor = CBarBg,
                ForeColor = CTextSub,
                Font = Mono(9f, _scale, FontStyle.Bold),
                TabStop = true,
                Margin = new Padding(0),
            };
            button.FlatAppearance.BorderSize = 0;
            button.FlatAppearance.MouseOverBackColor = CBarBg;
            return button;
        }

        private void DragWindow(object? sender, MouseEventArgs eventArgs)
        {
            if (eventArgs.Button != MouseButtons.Left || WindowState == FormWindowState.Maximized) return;
            ReleaseCapture();
            SendMessage(Handle, 0xA1, 0x2, 0);
        }

        private Control BuildHeader()
        {
            var header = new TableLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, ColumnCount = 2, Margin = new Padding(0) };
            header.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            header.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            var brand = new FlowLayoutPanel { AutoSize = true, FlowDirection = FlowDirection.TopDown, WrapContents = false, Margin = new Padding(0) };
            brand.Controls.Add(new Label
            {
                AutoSize = true,
                Text = "ASK FISSAL",
                ForeColor = CGoldBrt,
                Font = Title(15f, _scale, FontStyle.Bold),
                Margin = new Padding(0),
                AccessibleName = "Ask Fissal header",
            });
            brand.Controls.Add(new Label
            {
                AutoSize = true,
                Text = "Relay support, diagnostics, and guided configuration",
                ForeColor = CTextSub,
                Font = Body(8.5f, _scale),
                Margin = new Padding(0, 3, 0, 0),
            });
            header.Controls.Add(brand, 0, 0);

            var controls = new FlowLayoutPanel { AutoSize = true, FlowDirection = FlowDirection.TopDown, WrapContents = false, Anchor = AnchorStyles.Right };
            _model = new Label
            {
                AutoSize = true,
                Text = "● READY",
                ForeColor = CGreen,
                Font = Mono(8f, _scale, FontStyle.Bold),
                Margin = new Padding(0, 0, 0, 4),
                AccessibleName = "Assistant model status",
            };
            _harness = new CheckBox
            {
                AutoSize = true,
                Text = "Enable Fissal Harness",
                ForeColor = CText,
                Font = Body(8f, _scale),
                FlatStyle = FlatStyle.Flat,
                Checked = AppConfig.Instance.FissalHarnessEnabled,
                AccessibleName = "Enable Fissal Harness diagnostics",
            };
            _harness.CheckedChanged += (_, _) =>
            {
                if (_suppressHarnessCheckEvents) return;
                bool nextHarness = _harness.Checked;
                bool prevHarness = AppConfig.Instance.FissalHarnessEnabled;
                bool prevWrite = AppConfig.Instance.FissalWritePermissions;
                AppConfig.Instance.FissalHarnessEnabled = nextHarness;
                if (!nextHarness) AppConfig.Instance.FissalWritePermissions = false;
                if (!AppConfig.Instance.Save())
                {
                    AppConfig.Instance.FissalHarnessEnabled = prevHarness;
                    AppConfig.Instance.FissalWritePermissions = prevWrite;
                    _suppressHarnessCheckEvents = true;
                    try
                    {
                        _harness.Checked = prevHarness;
                        _writePermissions.Checked = prevHarness && prevWrite;
                        _writePermissions.Enabled = prevHarness;
                    }
                    finally { _suppressHarnessCheckEvents = false; }
                    _status.Text = "Could not save Harness setting to disk; reverted.";
                    return;
                }
                if (!nextHarness)
                {
                    _suppressHarnessCheckEvents = true;
                    try { _writePermissions.Checked = false; }
                    finally { _suppressHarnessCheckEvents = false; }
                }
                _writePermissions.Enabled = nextHarness;
                _status.Text = nextHarness
                    ? "Harness enabled. Read-only Relay diagnostics will accompany requests."
                    : "Harness disabled. No local diagnostics will be shared.";
            };
            _writePermissions = new CheckBox
            {
                AutoSize = true,
                Text = "Allow Relay settings changes",
                ForeColor = CWarn,
                Font = Body(8f, _scale),
                FlatStyle = FlatStyle.Flat,
                Checked = AppConfig.Instance.FissalHarnessEnabled && AppConfig.Instance.FissalWritePermissions,
                Enabled = AppConfig.Instance.FissalHarnessEnabled,
                AccessibleName = "Allow Fissal to change approved Relay settings",
            };
            _writePermissions.CheckedChanged += (_, _) =>
            {
                if (_suppressHarnessCheckEvents) return;
                bool nextWrite = _writePermissions.Checked;
                bool prevWrite = AppConfig.Instance.FissalWritePermissions;
                AppConfig.Instance.FissalWritePermissions = nextWrite;
                if (!AppConfig.Instance.Save())
                {
                    AppConfig.Instance.FissalWritePermissions = prevWrite;
                    _suppressHarnessCheckEvents = true;
                    try { _writePermissions.Checked = prevWrite; }
                    finally { _suppressHarnessCheckEvents = false; }
                    _status.Text = "Could not save write permission setting to disk; reverted.";
                    return;
                }
                _status.Text = nextWrite
                    ? "Write permission enabled for approved Relay settings only. Changes still require confirmation."
                    : "Write permission disabled. Fissal cannot change local settings.";
            };
            controls.Controls.Add(_model);
            controls.Controls.Add(_harness);
            controls.Controls.Add(_writePermissions);
            header.Controls.Add(controls, 1, 0);

            var explanation = new Label
            {
                AutoSize = true,
                MaximumSize = new Size(S(390), 0),
                Text = "Harness means a controlled connection to this Relay. Read mode shares file names, sizes, dates, sync state, and errors, never file contents. Write mode can only change approved Relay settings and creates a recovery backup.",
                ForeColor = CTextSub,
                Font = Body(7.5f, _scale),
                Margin = new Padding(0, S(8), 0, 0),
            };
            controls.Controls.Add(explanation);
            return header;
        }

        private Control BuildQuickActions()
        {
            var actions = new FlowLayoutPanel
            {
                Dock = DockStyle.Fill,
                AutoSize = true,
                WrapContents = true,
                Margin = new Padding(0, S(12), 0, 0),
            };
            AddQuickAction(actions, "Check my data files", "Check whether the Relay can see my ESO data files and explain anything missing.");
            AddQuickAction(actions, "Why is sync idle?", "Review my Relay state and tell me why no files may be syncing.");
            AddQuickAction(actions, "Explain recent activity", "Summarize my recent Relay sync activity and call out failures or stale data.");

            var clear = MakeButton("Clear chat", CTextSub);
            clear.Click += (_, _) =>
            {
                CancelActiveRequest();
                while (_transcript.Controls.Count > 0)
                {
                    var ctrl = _transcript.Controls[0];
                    _transcript.Controls.RemoveAt(0);
                    ctrl.Dispose();
                }
                _history.Clear();
                AddMessage(false, "Fresh page. What should we inspect?");
            };
            actions.Controls.Add(clear);
            return actions;
        }

        private void AddQuickAction(Control parent, string label, string prompt)
        {
            var button = MakeButton(label, CGoldMid);
            button.Click += (_, _) =>
            {
                _prompt.Text = prompt;
                _prompt.Focus();
                _prompt.SelectionStart = _prompt.TextLength;
            };
            parent.Controls.Add(button);
        }

        private Button MakeButton(string text, Color accent)
        {
            var button = new Button
            {
                AutoSize = true,
                Text = text,
                ForeColor = accent,
                BackColor = CBtnBg,
                FlatStyle = FlatStyle.Flat,
                Font = Body(8.5f, _scale, FontStyle.Bold),
                Cursor = Cursors.Hand,
                Padding = new Padding(S(8), S(4), S(8), S(4)),
                Margin = new Padding(0, 0, S(8), 0),
            };
            button.FlatAppearance.BorderColor = CBtnBorder;
            button.FlatAppearance.MouseOverBackColor = CBarBg;
            return button;
        }

        private void PromptKeyDown(object? sender, KeyEventArgs eventArgs)
        {
            if (eventArgs.KeyCode != Keys.Enter || eventArgs.Shift) return;
            eventArgs.SuppressKeyPress = true;
            eventArgs.Handled = true;
            _ = SendAsync();
        }

        private async Task SendAsync()
        {
            var prompt = _prompt.Text.Trim();
            if (string.IsNullOrWhiteSpace(prompt) || !_send.Enabled) return;

            _prompt.Clear();
            AddMessage(true, prompt);
            _history.Add(("User", prompt));
            SetBusy(true);

            CancelActiveRequest();
            var requestCts = new CancellationTokenSource();
            var token = requestCts.Token;
            var prev = Interlocked.Exchange(ref _activeRequestCts, requestCts);
            if (prev != null)
            {
                try { prev.Cancel(); } catch (ObjectDisposedException) { }
            }

            var (streamCard, streamContent, streamHeader, streamCopy) = AddMessage(false, "…", isError: false);
            var streamBuffer = new StringBuilder();
            long lastUiUpdateTick = 0;

            try
            {
                var request = BuildConversationRequest();
                if (_harness.Checked)
                {
                    request += "\n\n[LOCAL RELAY HARNESS - diagnostics supplied with explicit user consent]\n"
                        + _harnessService.DescribePermissions(_writePermissions.Checked) + "\n"
                        + _getHarnessContext();
                    if (_writePermissions.Checked) request += "\n" + _harnessService.GetCommandContract();
                }

                var result = await _askStream(request, chunk =>
                {
                    if (string.IsNullOrEmpty(chunk) || token.IsCancellationRequested) return;
                    string snapshot;
                    lock (streamBuffer)
                    {
                        streamBuffer.Append(chunk);
                        snapshot = streamBuffer.ToString();
                    }

                    long now = Environment.TickCount64;
                    long prevTick = Interlocked.Read(ref lastUiUpdateTick);
                    if (now - prevTick < 65) return;
                    if (Interlocked.CompareExchange(ref lastUiUpdateTick, now, prevTick) != prevTick) return;

                    if (IsDisposed || Disposing || !IsHandleCreated) return;
                    try
                    {
                        BeginInvoke(() =>
                        {
                            if (IsDisposed || streamContent.IsDisposed || token.IsCancellationRequested) return;
                            // Strip partial <fissal-action> tags from live view
                            var display = Regex.Replace(snapshot, @"<fissal-action>.*", string.Empty, RegexOptions.Singleline | RegexOptions.IgnoreCase).TrimEnd();
                            streamContent.Text = string.IsNullOrWhiteSpace(display) ? "…" : display;
                            streamContent.Height = MeasureRichTextHeight(streamContent, streamContent.Width);
                            _transcript.ScrollControlIntoView(streamCard);
                        });
                    }
                    catch { }
                }, token);

                if (IsDisposed || Disposing) return;
                if (token.IsCancellationRequested)
                {
                    if (!streamCard.IsDisposed) { _transcript.Controls.Remove(streamCard); streamCard.Dispose(); }
                    _status.Text = "Request cancelled.";
                    return;
                }

                // Render the visible message FIRST so the user can read Fissal's explanation before any action modal
                const string actionPattern = @"<fissal-action>(.*?)</fissal-action>";
                var rawResponse = result.message;
                var actionMatch = result.ok
                    ? Regex.Match(rawResponse, actionPattern, RegexOptions.Singleline | RegexOptions.IgnoreCase)
                    : Match.Empty;
                var visibleResponse = actionMatch.Success
                    ? Regex.Replace(rawResponse, actionPattern, string.Empty, RegexOptions.Singleline | RegexOptions.IgnoreCase).Trim()
                    : rawResponse;

                if (!result.ok)
                {
                    streamCard.BackColor = CErrBg;
                    streamContent.BackColor = CErrBg;
                    streamHeader.Text = "FISSAL // NEEDS ATTENTION";
                    streamHeader.ForeColor = CBarFail;
                }

                ApplyMarkdown(streamContent, visibleResponse);
                streamContent.Height = MeasureRichTextHeight(streamContent, streamContent.Width);
                streamCopy.Tag = visibleResponse;
                _transcript.ScrollControlIntoView(streamCard);

                if (actionMatch.Success)
                {
                    var finalResponse = await ProcessHarnessActionAsync(visibleResponse, actionMatch.Groups[1].Value, token);
                    if (!IsDisposed && !streamContent.IsDisposed)
                    {
                        ApplyMarkdown(streamContent, finalResponse);
                        streamContent.Height = MeasureRichTextHeight(streamContent, streamContent.Width);
                        streamCopy.Tag = finalResponse;
                        _transcript.ScrollControlIntoView(streamCard);
                    }
                    visibleResponse = finalResponse;
                }

                if (result.ok) _history.Add(("Fissal", visibleResponse));
                _model.Text = result.ok && !string.IsNullOrWhiteSpace(result.model)
                    ? $"● {result.model.ToUpperInvariant()}"
                    : result.ok ? "● CONNECTED" : "● ATTENTION";
                _model.ForeColor = result.ok ? CGreen : CWarn;
                _status.Text = result.ok ? "Response complete." : "Fissal could not complete that request.";
            }
            catch (OperationCanceledException)
            {
                if (!IsDisposed && !Disposing)
                {
                    if (!streamCard.IsDisposed) { _transcript.Controls.Remove(streamCard); streamCard.Dispose(); }
                    _status.Text = "Request cancelled.";
                }
            }
            catch (Exception ex)
            {
                if (!IsDisposed && !Disposing)
                {
                    streamCard.BackColor = CErrBg;
                    streamContent.BackColor = CErrBg;
                    streamHeader.Text = "FISSAL // NEEDS ATTENTION";
                    streamHeader.ForeColor = CBarFail;
                    ApplyMarkdown(streamContent, $"This one could not complete that request. `{ex.Message}`");
                    streamContent.Height = MeasureRichTextHeight(streamContent, streamContent.Width);
                    _status.Text = "Request failed. You can edit your question and try again.";
                }
            }
            finally
            {
                Interlocked.CompareExchange(ref _activeRequestCts, null, requestCts);
                requestCts.Dispose();
                if (!IsDisposed && !Disposing)
                {
                    SetBusy(false);
                    if (!_prompt.IsDisposed) _prompt.Focus();
                }
            }
        }

        private async Task<string> ProcessHarnessActionAsync(string visibleResponse, string actionJson, CancellationToken cancellationToken)
        {
            if (!_harness.Checked || !_writePermissions.Checked)
                return visibleResponse + "\n\n**Local action blocked:** Write permission is disabled.";

            var (valid, setting, newValue, reason) = FissalHarnessService.TryDescribeAction(actionJson);
            if (!valid)
                return visibleResponse + "\n\n**Local action rejected:** The requested action payload could not be parsed.";

            var currentValue = _harnessService.GetCurrentSettingValue(setting);
            var reasonLine = string.IsNullOrWhiteSpace(reason) ? string.Empty : $"\nReason: {reason}";
            var confirmation = FissalBox.Show(
                $"Fissal requested a local Relay setting change:\n\n" +
                $"Setting: {setting}\n" +
                $"Change: {currentValue}  →  {newValue}" +
                $"{reasonLine}\n\n" +
                "The Relay will validate it, create a recovery backup, and restore the previous configuration if anything fails. Apply this change?",
                "Confirm Local Change",
                MessageBoxButtons.YesNo);
            if (confirmation != DialogResult.Yes)
                return visibleResponse + "\n\n**Local action cancelled:** No settings were changed.";

            var execution = await _harnessService.ExecuteAsync(actionJson, cancellationToken);
            return visibleResponse + $"\n\n**Local action {(execution.ok ? "complete" : "failed")}:** {execution.message}";
        }

        private string BuildConversationRequest()
        {
            var builder = new StringBuilder("Continue this Relay support conversation. Reply to the latest user message.\n");
            var start = Math.Max(0, _history.Count - 8);
            for (var index = start; index < _history.Count; index++)
            {
                var turn = _history[index];
                builder.Append(turn.role).Append(": ").AppendLine(turn.text);
            }
            return builder.ToString();
        }

        private void SetBusy(bool busy)
        {
            if (IsDisposed || Disposing) return;
            _send.Enabled = !busy;
            _send.Text = busy ? "Thinking..." : "Send  >";
            _status.Text = busy ? "Fissal is reviewing the Relay signal..." : _status.Text;
            UseWaitCursor = busy;
        }

        private (Panel card, RichTextBox content, Label header, LinkLabel copy) AddMessage(bool fromUser, string text, bool isError = false)
        {
            var card = new Panel
            {
                AutoSize = true,
                AutoSizeMode = AutoSizeMode.GrowAndShrink,
                BackColor = fromUser ? CPanelBgAlt : isError ? CErrBg : CPanelBg,
                Padding = new Padding(S(12)),
                Margin = new Padding(fromUser ? S(64) : 0, 0, fromUser ? 0 : S(64), S(10)),
                Tag = "message-card",
                AccessibleName = fromUser ? "Your message" : "Fissal response",
            };
            var body = new TableLayoutPanel { AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Dock = DockStyle.Top, ColumnCount = 1, RowCount = 3, Margin = new Padding(0) };
            var headerLabel = new Label
            {
                AutoSize = true,
                Text = fromUser ? "YOU" : isError ? "FISSAL // NEEDS ATTENTION" : "FISSAL",
                ForeColor = fromUser ? CGoldBrt : isError ? CBarFail : CGreen,
                Font = Mono(8f, _scale, FontStyle.Bold),
                Margin = new Padding(0, 0, 0, S(6)),
            };
            body.Controls.Add(headerLabel);

            var content = new RichTextBox
            {
                ReadOnly = true,
                BorderStyle = BorderStyle.None,
                BackColor = card.BackColor,
                ForeColor = CText,
                Font = Body(9f, _scale),
                DetectUrls = true,
                ScrollBars = RichTextBoxScrollBars.None,
                TabStop = true,
            };
            ApplyMarkdown(content, text);
            content.Width = Math.Max(S(360), _transcript.ClientSize.Width - S(128));
            content.Height = MeasureRichTextHeight(content, content.Width);
            content.LinkClicked += (_, args) =>
            {
                if (string.IsNullOrWhiteSpace(args.LinkText)) return;
                if (!Uri.TryCreate(args.LinkText, UriKind.Absolute, out var uri)
                    || (uri.Scheme != Uri.UriSchemeHttps && uri.Scheme != Uri.UriSchemeHttp)
                    || !string.IsNullOrEmpty(uri.UserInfo))
                {
                    FissalBox.Show(
                        "Blocked unsafe link. Only standard https:// or http:// links without embedded credentials may be opened from Ask Fissal.",
                        "Link Blocked");
                    return;
                }

                var confirm = FissalBox.Show(
                    $"Open external web link in your default browser?\n\nHost: {uri.Host}\n{uri.AbsoluteUri}",
                    "Open External Link",
                    MessageBoxButtons.YesNo);
                if (confirm != DialogResult.Yes) return;

                try
                {
                    System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true });
                }
                catch { }
            };
            body.Controls.Add(content);

            var copy = new LinkLabel
            {
                AutoSize = true,
                Text = "Copy response",
                LinkColor = CTextSub,
                ActiveLinkColor = CGoldBrt,
                VisitedLinkColor = CTextSub,
                Font = Body(7.5f, _scale),
                Margin = new Padding(0, S(8), 0, 0),
                Visible = !fromUser,
                Tag = text,
                AccessibleName = "Copy Fissal response",
            };
            copy.LinkClicked += (_, _) =>
            {
                var toCopy = copy.Tag as string ?? content.Text;
                try { Clipboard.SetText(toCopy); _status.Text = "Response copied to clipboard."; } catch { _status.Text = "Could not access the clipboard."; }
            };
            body.Controls.Add(copy);
            card.Controls.Add(body);
            _transcript.Controls.Add(card);
            ResizeMessageCards();
            _transcript.ScrollControlIntoView(card);
            return (card, content, headerLabel, copy);
        }

        private void ResizeMessageCards()
        {
            var width = Math.Max(S(400), _transcript.ClientSize.Width - S(32));
            foreach (Control control in _transcript.Controls)
            {
                if (!Equals(control.Tag, "message-card")) continue;
                control.Width = width - control.Margin.Horizontal;
                foreach (Control child in control.Controls)
                {
                    child.Width = control.ClientSize.Width - control.Padding.Horizontal;
                    foreach (Control nested in child.Controls)
                    {
                        if (nested is RichTextBox rich)
                        {
                            rich.Width = child.ClientSize.Width;
                            rich.Height = MeasureRichTextHeight(rich, rich.Width);
                        }
                    }
                }
            }
        }

        private int MeasureRichTextHeight(RichTextBox rich, int width)
        {
            if (rich.TextLength == 0) return S(28);

            var measureFont = Body(9f, _scale, FontStyle.Bold);
            var size = TextRenderer.MeasureText(
                rich.Text + "\n\n  ",
                measureFont,
                new Size(Math.Max(S(100), width - S(16)), int.MaxValue),
                TextFormatFlags.WordBreak | TextFormatFlags.TextBoxControl);

            int gdiH = size.Height + S(24);

            int rtbH = 0;
            if (rich.IsHandleCreated && rich.TextLength > 0)
            {
                var pt = rich.GetPositionFromCharIndex(rich.TextLength - 1);
                int lineH = (int)(rich.Font.GetHeight() * 1.8f);
                rtbH = pt.Y + lineH + S(22);
            }

            return Math.Max(Math.Max(S(28), gdiH), rtbH);
        }

        private void ApplyMarkdown(RichTextBox box, string raw)
        {
            var text = Regex.Replace(raw ?? string.Empty, "(?m)^#{1,6}\\s+", string.Empty);
            text = Regex.Replace(text, "(?m)^[-*]\\s+", "• ");
            bool wasReadOnly = box.ReadOnly;
            box.ReadOnly = false;
            try
            {
                box.Text = text;
                FormatMatches(box, @"\*\*(.+?)\*\*", FontStyle.Bold, CGoldBrt, true);
                FormatMatches(box, @"(?<!\*)\*([^*\r\n]+)\*(?!\*)", FontStyle.Italic, CText, true);
                FormatMatches(box, @"`([^`]+)`", FontStyle.Regular, CWarn, true, true);
            }
            finally
            {
                box.ReadOnly = wasReadOnly;
            }
        }

        private void FormatMatches(RichTextBox box, string pattern, FontStyle style, Color color, bool removeMarkers, bool monospace = false)
        {
            var matches = Regex.Matches(box.Text, pattern);
            for (var index = matches.Count - 1; index >= 0; index--)
            {
                var match = matches[index];
                if (removeMarkers)
                {
                    box.Select(match.Index, match.Length);
                    box.SelectedText = match.Groups[1].Value;
                }
                box.Select(match.Index, match.Groups[1].Value.Length);
                var selectionFont = monospace ? Mono(8.5f, _scale, style) : Body(9f, _scale, style);
                box.SelectionFont = selectionFont;
                box.SelectionColor = color;
            }
            box.Select(0, 0);
        }
    }
}