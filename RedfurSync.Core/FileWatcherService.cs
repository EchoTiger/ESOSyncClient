using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Collections.Immutable;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Runtime.CompilerServices;

[assembly: InternalsVisibleTo("RedfurSync.Tests")]

namespace RedfurSync
{
    public class FileWatcherService : IDisposable, IAsyncDisposable
    {
        internal static readonly HashSet<string> WatchedFiles = new(StringComparer.OrdinalIgnoreCase)
        {
            "GS00Data.lua",  "GS01Data.lua",  "GS02Data.lua",  "GS03Data.lua",
            "GS04Data.lua",  "GS05Data.lua",  "GS06Data.lua",  "GS07Data.lua",
            "GS08Data.lua",  "GS09Data.lua",  "GS10Data.lua",  "GS11Data.lua",
            "GS12Data.lua",  "GS13Data.lua",  "GS14Data.lua",  "GS15Data.lua",
            "GS16Data.lua",  "GS17Data.lua",  "RaffleGold.lua", "RaffleGoldRTP.lua", "RaffleGoldRD.lua",
            "FissalRelay.lua"
        };

        public static bool IsGsFile(string? fileName)
        {
            if (string.IsNullOrWhiteSpace(fileName)) return false;
            return fileName.StartsWith("GS", StringComparison.OrdinalIgnoreCase) &&
                   fileName.EndsWith("Data.lua", StringComparison.OrdinalIgnoreCase);
        }

        private readonly AppConfig _config;
        private readonly UploadService _uploader;
        private readonly Action<string> _onStatus;
        private readonly string _spoolDirectory;
        private readonly Action<AppConfig> _saveConfig;
        private readonly SynchronizationContext? _uiContext;

        private readonly List<UploadJob> _jobs = new();
        private ImmutableArray<UploadJob> _jobsSnapshot = ImmutableArray<UploadJob>.Empty;
        private long _jobVersion = 0;

        public ImmutableArray<UploadJob> GetJobsSnapshot()
        {
            lock (_jobLock)
            {
                if (_jobsSnapshot.IsDefaultOrEmpty && _jobs.Count > 0)
                {
                    _jobsSnapshot = _jobs.ToImmutableArray();
                }
                return _jobsSnapshot;
            }
        }

        public long CurrentJobVersion
        {
            get
            {
                lock (_jobLock) return _jobVersion;
            }
        }

        public void MarkUpdateApplyFailed(UploadJob job, string errorMessage)
        {
            if (job == null) return;
            lock (_jobLock)
            {
                job.ErrorMessage = errorMessage;
                job.Status = UploadStatus.Failed;
            }
            NotifyChanged();
        }

        private static void DisposeJobCts(UploadJob job)
        {
            try { job.Cts.Dispose(); } catch { }
        }

        public int RemoveCompletedJobs()
        {
            List<UploadJob> done;
            lock (_jobLock)
            {
                done = _jobs.Where(j => j.Status is UploadStatus.Done or UploadStatus.Cancelled && !_activeJobWorkers.Contains(j)).ToList();
                foreach (var j in done)
                {
                    CleanupSnapshot(j);
                    _jobs.Remove(j);
                    DisposeJobCts(j);
                }
            }
            if (done.Count > 0) NotifyChanged();
            return done.Count;
        }

        public bool RemoveJob(UploadJob job)
        {
            bool removed;
            lock (_jobLock)
            {
                if (job.Status is UploadStatus.Queued or UploadStatus.Uploading)
                {
                    try { job.Cts.Cancel(); } catch (ObjectDisposedException) { }
                    job.Status = UploadStatus.Cancelled;
                }
                bool isIdle = !_activeJobWorkers.Contains(job);
                if (isIdle)
                    CleanupSnapshot(job);
                removed = _jobs.Remove(job);
                if (removed && isIdle)
                    DisposeJobCts(job);
            }
            if (removed) NotifyChanged();
            return removed;
        }

        public int RemoveJobs(IEnumerable<UploadJob> jobsToRemove)
        {
            int count = 0;
            lock (_jobLock)
            {
                foreach (var job in jobsToRemove)
                {
                    if (job.Status is UploadStatus.Queued or UploadStatus.Uploading)
                    {
                        try { job.Cts.Cancel(); } catch (ObjectDisposedException) { }
                        job.Status = UploadStatus.Cancelled;
                    }
                    bool isIdle = !_activeJobWorkers.Contains(job);
                    if (isIdle)
                        CleanupSnapshot(job);
                    if (_jobs.Remove(job))
                    {
                        count++;
                        if (isIdle) DisposeJobCts(job);
                    }
                }
            }
            if (count > 0) NotifyChanged();
            return count;
        }

        public DateTime? LastCompletedSyncUtc { get; private set; }

        public event Action? JobsChanged;
        public event Action<bool, string>? ConnectionChecked;

        public Task<(bool ok, string msg)> PingServerAsync()
            => _uploader.PingAsync(_lifetimeCts.Token);

        public async Task<(bool ok, string msg)> PairDeviceAsync()
        {
            var res = await _uploader.PairAsync(_lifetimeCts.Token).ConfigureAwait(false);
            if (res.ok)
            {
                lock (_hashLock)
                {
                    Interlocked.Increment(ref _syncEpoch);
                    _lastFileHashes.Clear();
                    _lastKioskDigest = null;
                    _lastFissalStaffDigest = null;
                }
            }
            return res;
        }

        public Task<(bool ok, string msg)> EnrollAnonymousDeviceAsync()
            => _uploader.EnrollAnonymousAsync(_lifetimeCts.Token);

        public Task<(bool ok, string msg)> UpdateDeviceLabelAsync(string label, CancellationToken ct = default)
            => _uploader.UpdateDeviceLabelAsync(label, ct);

        public async Task ForceSyncNowAsync()
        {
            if (_disposed) return;
            if (!await _forceSyncLock.WaitAsync(0).ConfigureAwait(false)) return;
            try
            {
                if (_disposed) return;
                lock (_hashLock)
                {
                    Interlocked.Increment(ref _syncEpoch);
                    _lastFileHashes.Clear();
                    _lastKioskDigest = null;
                    _lastFissalStaffDigest = null;
                }
                _config.WithLock(cfg => cfg.SyncedFileHashes.Clear());
                _saveConfig(_config);
                if (ActiveWatcherCount == 0) SetupWatchers();
                else TryEnsureEsoLogWatcher();
                try
                {
                    await SyncBidPlanManifestAsync(_lifetimeCts.Token).ConfigureAwait(false);
                }
                catch { /* best-effort owner bid plan refresh on manual Force Sync */ }
                await ReconcileExistingFilesAsync().ConfigureAwait(false);
            }
            finally
            {
                _forceSyncLock.Release();
            }
        }

        public Task<(bool ok, string message, string model)> AskFissalAsync(string prompt, CancellationToken ct = default)
            => _uploader.AskFissalAsync(prompt, ct);

        public Task<(bool ok, string message, string model)> AskFissalStreamAsync(
            string prompt,
            Action<string>? onChunk = null,
            CancellationToken ct = default)
            => _uploader.AskFissalStreamAsync(prompt, onChunk, ct);

        public string GetAssistantContext()
        {
            var esoBase = WatchRootProvider();
            var savedVarsDir = Path.Combine(esoBase, "SavedVariables");
            bool folderExists = Directory.Exists(savedVarsDir);

            var files = Array.Empty<FileInfo>();
            if (folderExists)
            {
                bool hasFissalRelay = File.Exists(Path.Combine(savedVarsDir, "FissalRelay.lua"));
                files = WatchedFiles
                    .Where(name => !(hasFissalRelay && !_config.SyncMasterMerchantFiles && IsGsFile(name)))
                    .Select(name => Path.Combine(savedVarsDir, name))
                    .Where(File.Exists)
                    .Select(path => new FileInfo(path))
                    .OrderByDescending(file => file.LastWriteTimeUtc)
                    .Take(20)
                    .ToArray();
            }

            UploadJob[] jobs;
            lock (_jobLock) jobs = _jobs.OrderByDescending(job => job.QueuedAt).Take(8).ToArray();

            var builder = new StringBuilder();
            string authMode = _config.IsAnonymousToken
                ? "Anonymous (Quarantine-Isolated Bank Sync)"
                : (!string.IsNullOrWhiteSpace(_config.DeviceToken) ? "Verified Paired" : "Unpaired");
            builder.AppendLine($"Paired: {!string.IsNullOrWhiteSpace(_config.DeviceToken)} ({authMode})");
            builder.AppendLine($"Active FileSystemWatchers: {ActiveWatcherCount}");
            builder.AppendLine($"ESO SavedVariables folder: {(folderExists ? "detected" : "missing")}");
            builder.AppendLine($"Recognized data files found: {files.Length}");
            foreach (var file in files)
                builder.AppendLine($"- {file.Name}: {file.Length:N0} bytes, modified {file.LastWriteTimeUtc:O}");
            builder.AppendLine($"Recent sync jobs: {jobs.Length}");
            foreach (var job in jobs)
                builder.AppendLine($"- {job.FileName}: {job.Status}, queued {job.QueuedAt:O}, error: {(string.IsNullOrWhiteSpace(job.ErrorMessage) ? "none" : job.ErrorMessage)}");
            builder.AppendLine("Harness policy: read-only Relay metadata only; no file contents, hostnames, or local paths shared.");
            return builder.ToString();
        }

        private readonly List<FileSystemWatcher> _watchers = new();
        private FileSystemWatcher? _esoLogWatcher;
        private readonly Dictionary<string, System.Timers.Timer> _debounceTimers = new(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, string> _lastFileHashes = new(StringComparer.OrdinalIgnoreCase);
        private readonly HashSet<string> _pendingSources = new(StringComparer.OrdinalIgnoreCase);
        private readonly HashSet<UploadJob> _activeJobWorkers = new();
        private readonly HashSet<UploadJob> _pendingRetries = new();
        private readonly ConcurrentDictionary<Task, byte> _trackedTasks = new();
        private readonly CancellationTokenSource _lifetimeCts = new();
        private readonly object _timerLock = new();
        private readonly object _jobLock = new();
        private readonly object _hashLock = new();
        private readonly object _watcherLock = new();
        private readonly System.Timers.Timer _updateTimer = new();
        private readonly System.Timers.Timer _raffleTimer = new();
        private readonly System.Timers.Timer _bidPlanTimer = new();
        private readonly SemaphoreSlim _updateCheckLock = new(1, 1);
        private readonly SemaphoreSlim _raffleSyncLock = new(1, 1);
        private readonly SemaphoreSlim _bidPlanSyncLock = new(1, 1);
        private readonly SemaphoreSlim _uploadThrottle = new(3, 3); // Max 3 concurrent uploads
        private readonly SemaphoreSlim _diskScanThrottle = new(1, 1); // Max 1 concurrent file scan/snapshot on HDD
        private readonly SemaphoreSlim _startLock = new(1, 1);
        private readonly SemaphoreSlim _forceSyncLock = new(1, 1);
        private string? _lastKioskDigest;
        private string? _lastFissalStaffDigest;
        private DateTime _lastEsoLaunchSyncUtc = DateTime.MinValue;
        private int _svWatcherRecoveryPending;
        private int _logWatcherRecoveryPending;
        private long _syncEpoch;
        private int _disposeState;
        private bool _disposed
        {
            get => Volatile.Read(ref _disposeState) != 0;
            set => Volatile.Write(ref _disposeState, value ? 1 : 0);
        }

        /// <summary>Inject the ESO "live" watch root so tests can point watchers at a temp dir.</summary>
        internal Func<string> WatchRootProvider { get; set; } =
            () => AddonInstallerService.FindEsoLiveDirectory() ?? Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
                "Elder Scrolls Online",
                "live");

        /// <summary>Inject clock for deterministic BidPlan cadence testing.</summary>
        internal Func<DateTime> UtcNowProvider { get; set; } = () => DateTime.UtcNow;

        /// <summary>Inject ESO process check for deterministic reload notification testing.</summary>
        internal Func<bool>? IsEsoRunningProvider { get; set; }

        /// <summary>Cadence of the self-re-arming update timer.</summary>
        internal TimeSpan UpdateInterval { get; set; } = TimeSpan.FromMinutes(60);

        /// <summary>Delay before the one-shot startup update check.</summary>
        internal TimeSpan StartupUpdateDelay { get; set; } = TimeSpan.FromSeconds(8);

        /// <summary>Cadence of the background raffle manifest sync timer.</summary>
        internal TimeSpan RaffleSyncInterval { get; set; } = TimeSpan.FromHours(1);

        /// <summary>Delay before the one-shot startup raffle manifest check.</summary>
        internal TimeSpan StartupRaffleDelay { get; set; } = TimeSpan.FromSeconds(5);

        /// <summary>Delay before the one-shot startup BidPlan manifest check.</summary>
        internal TimeSpan StartupBidPlanDelay { get; set; } = TimeSpan.FromSeconds(3);

        /// <summary>Optional test override for the BidPlan poll timer interval.</summary>
        internal TimeSpan? BidPlanPollIntervalOverride { get; set; }

        /// <summary>Debounce cooldown for ESO client.log launch pre-sync.</summary>
        internal TimeSpan EsoLaunchSyncCooldown { get; set; } = TimeSpan.FromSeconds(30);

        /// <summary>
        /// Polls the confidential BidPlan manifest every 60 seconds during the Tuesday 11:00–20:00 UTC
        /// auction window, and every 10 minutes at all other times.
        /// </summary>
        public static TimeSpan GetBidPlanPollInterval(DateTime utcNow)
        {
            if (utcNow.DayOfWeek == DayOfWeek.Tuesday && utcNow.Hour >= 11 && utcNow.Hour < 20)
                return TimeSpan.FromSeconds(60);
            return TimeSpan.FromMinutes(10);
        }

        private TimeSpan ResolveBidPlanPollInterval()
            => BidPlanPollIntervalOverride ?? GetBidPlanPollInterval(UtcNowProvider());

        public int ActiveWatcherCount
        {
            get { lock (_watcherLock) return _watchers.Count; }
        }

        private bool _updateCheckScheduled;
        private bool _raffleSyncScheduled;
        private bool _bidPlanSyncScheduled;

        public FileWatcherService(Action<string> onStatus, SynchronizationContext? uiContext = null)
            : this(
                onStatus,
                AppConfig.Instance,
                new UploadService(AppConfig.Instance),
                Path.Combine(AppConfig.ConfigDirectory, "spool"),
                config =>
                {
                    if (!config.Save())
                        Console.WriteLine("[RedfurSync] Warning: Failed to persist SyncedFileHashes to config.json.");
                },
                uiContext)
        {
        }

        internal FileWatcherService(
            Action<string> onStatus,
            AppConfig config,
            UploadService uploader,
            string spoolDirectory,
            Action<AppConfig> saveConfig,
            SynchronizationContext? uiContext = null)
        {
            _onStatus = onStatus;
            _config = config;
            _uploader = uploader;
            _spoolDirectory = spoolDirectory;
            _saveConfig = saveConfig;
            _uiContext = uiContext;

            _config.WithLock(cfg =>
            {
                foreach (var entry in cfg.SyncedFileHashes)
                    _lastFileHashes[entry.Key] = entry.Value;
            });

            _updateTimer.Interval = UpdateInterval.TotalMilliseconds;
            _updateTimer.AutoReset = false;
            _updateTimer.Elapsed += (_, _) =>
            {
                if (_disposed) return;
                TrackTask(Task.Run(async () =>
                {
                    try { await CheckForUpdatesAsync().ConfigureAwait(false); }
                    finally
                    {
                        lock (_timerLock)
                        {
                            if (!_disposed)
                            {
                                try { _updateTimer.Start(); } catch (ObjectDisposedException) { }
                            }
                        }
                    }
                }));
            };

            _raffleTimer.Interval = RaffleSyncInterval.TotalMilliseconds;
            _raffleTimer.AutoReset = false;
            _raffleTimer.Elapsed += (_, _) =>
            {
                if (_disposed) return;
                TrackTask(Task.Run(async () =>
                {
                    try { await SyncRaffleManifestAsync(_lifetimeCts.Token).ConfigureAwait(false); }
                    finally
                    {
                        lock (_timerLock)
                        {
                            if (!_disposed)
                            {
                                try { _raffleTimer.Start(); } catch (ObjectDisposedException) { }
                            }
                        }
                    }
                }));
            };

            _bidPlanTimer.Interval = ResolveBidPlanPollInterval().TotalMilliseconds;
            _bidPlanTimer.AutoReset = false;
            _bidPlanTimer.Elapsed += (_, _) =>
            {
                if (_disposed) return;
                TrackTask(Task.Run(async () =>
                {
                    try
                    {
                        TryEnsureEsoLogWatcher();
                        await SyncBidPlanManifestAsync(_lifetimeCts.Token).ConfigureAwait(false);
                    }
                    finally
                    {
                        lock (_timerLock)
                        {
                            if (!_disposed)
                            {
                                try
                                {
                                    _bidPlanTimer.Interval = ResolveBidPlanPollInterval().TotalMilliseconds;
                                    _bidPlanTimer.Start();
                                }
                                catch (ObjectDisposedException) { }
                            }
                        }
                    }
                }));
            };
        }

        private void TrackTask(Task task)
        {
            if (task.IsCompleted) return;
            _trackedTasks[task] = 0;
            _ = task.ContinueWith(
                static (t, state) => ((ConcurrentDictionary<Task, byte>)state!).TryRemove(t, out _),
                _trackedTasks,
                CancellationToken.None,
                TaskContinuationOptions.ExecuteSynchronously,
                TaskScheduler.Default);
        }

        private async Task CheckForUpdatesAsync()
        {
            if (_disposed || string.IsNullOrWhiteSpace(_config.UpdateUrl)) return;
            if (!await _updateCheckLock.WaitAsync(0).ConfigureAwait(false)) return;

            try
            {
                if (_disposed) return;
                Console.WriteLine("[RedfurSync] Checking for updates...");

                if (GetJobsSnapshot().Any(j => j.Status == UploadStatus.Uploading)) return;

                var version = RelayVersion.Current;
                var payload = await _uploader.CheckForUpdateAsync(version, _lifetimeCts.Token).ConfigureAwait(false);

                if (payload == null || _disposed)
                    return;

                UploadJob? existingUpdate;
                lock (_jobLock)
                {
                    existingUpdate = _jobs.LastOrDefault(j => j.IsUpdate && j.UpdateVersion == payload.Version);
                }

                if (existingUpdate != null)
                {
                    if (existingUpdate.Status is not (UploadStatus.Failed or UploadStatus.Cancelled)) return;
                    RetryJob(existingUpdate);
                    return;
                }

                string tmpPath = Path.Combine(AppConfig.ConfigDirectory, "Update.tmp");

                var job = new UploadJob
                {
                    IsUpdate = true,
                    CurrentVersion = version,
                    UpdateVersion = payload.Version,
                    UpdateSequence = payload.Sequence,
                    Changelog = payload.Changelog,
                    DownloadUrl = payload.DownloadUrl,
                    UpdateSha256 = payload.Sha256,
                    FilePath = tmpPath,
                    FileName = $"RedfurSync v{payload.Version}",
                    FileSizeBytes = payload.SizeBytes,
                    QueuedAt = DateTime.Now,
                    Status = UploadStatus.Queued,
                    IsExpanded = true
                };

                lock (_jobLock)
                {
                    // Remove any superseded older UpdateReady jobs sharing Update.tmp
                    for (int i = _jobs.Count - 1; i >= 0; i--)
                    {
                        if (_jobs[i].IsUpdate && _jobs[i].Status == UploadStatus.UpdateReady &&
                            !string.Equals(_jobs[i].UpdateVersion, payload.Version, StringComparison.OrdinalIgnoreCase))
                        {
                            var superseded = _jobs[i];
                            _jobs.RemoveAt(i);
                            if (!_activeJobWorkers.Contains(superseded))
                                DisposeJobCts(superseded);
                        }
                    }
                    PruneOldJobs();
                    _jobs.Add(job);
                }
                NotifyChanged();

                await ProcessUpdateDownloadAsync(job).ConfigureAwait(false);
            }
            catch (OperationCanceledException) when (_disposed)
            {
            }
            catch (Exception ex)
            {
                if (!_disposed)
                {
                    _onStatus($"Update check failed: {ex.Message}");
                    Console.WriteLine($"[Update Error] ✖ Error: {ex.Message}");
                }
            }
            finally
            {
                _updateCheckLock.Release();
            }
        }

        private async Task ProcessUpdateDownloadAsync(UploadJob job)
        {
            lock (_jobLock)
            {
                if (_disposed) return;
                if (!_activeJobWorkers.Add(job)) return;
            }

            try
            {
                job.Status = UploadStatus.Uploading;
                NotifyChanged();

                bool success = await _uploader.DownloadUpdateAsync(job, _lifetimeCts.Token).ConfigureAwait(false);

                job.Status = job.Cts.Token.IsCancellationRequested
                    ? UploadStatus.Cancelled
                    : success ? UploadStatus.UpdateReady : UploadStatus.Failed;
                NotifyChanged();
            }
            finally
            {
                bool shouldRetry;
                bool shouldDisposeCts = false;
                lock (_jobLock)
                {
                    _activeJobWorkers.Remove(job);
                    shouldRetry = !_disposed && _pendingRetries.Remove(job);
                    if (!shouldRetry && (!_jobs.Contains(job) || job.Status == UploadStatus.UpdateReady))
                        shouldDisposeCts = true;
                }
                if (shouldDisposeCts) DisposeJobCts(job);
                if (shouldRetry)
                    RetryJob(job);
            }
        }

        public async Task StartAsync()
        {
            if (_disposed) return;
            await _startLock.WaitAsync(_lifetimeCts.Token).ConfigureAwait(false);
            try
            {
                if (_disposed) return;

                if (Directory.Exists(_spoolDirectory))
                {
                    bool hasActiveJobs;
                    lock (_jobLock)
                    {
                        hasActiveJobs = _jobs.Any(j => j.Status is UploadStatus.Queued or UploadStatus.Uploading);
                    }
                    if (!hasActiveJobs)
                    {
                        var cutoffUtc = UtcNowProvider().AddHours(-24);
                        foreach (var staleFile in Directory.EnumerateFiles(_spoolDirectory))
                        {
                            try
                            {
                                if (File.GetLastWriteTimeUtc(staleFile) < cutoffUtc)
                                    File.Delete(staleFile);
                            }
                            catch { }
                        }
                    }
                }

                SetupWatchers();

                if (!_config.IsConfigured())
                {
                    _onStatus("Fissal requires calibration!");
                    return;
                }

                if (!_updateCheckScheduled)
                {
                    _updateCheckScheduled = true;
                    lock (_timerLock)
                    {
                        if (!_disposed)
                        {
                            _updateTimer.Interval = UpdateInterval.TotalMilliseconds;
                            _updateTimer.Stop();
                            _updateTimer.Start();
                        }
                    }
                    TrackTask(Task.Run(async () =>
                    {
                        try
                        {
                            await Task.Delay(StartupUpdateDelay, _lifetimeCts.Token).ConfigureAwait(false);
                            if (!_disposed)
                                await CheckForUpdatesAsync().ConfigureAwait(false);
                        }
                        catch (OperationCanceledException) { }
                    }));
                }

                _onStatus("Establishing connection...");
                var (paired, pairingMessage) = await _uploader.PairAsync(_lifetimeCts.Token).ConfigureAwait(false);
                if (_disposed) return;

                if (!paired && AutoEnrollAnonymousOnStart && string.IsNullOrWhiteSpace(_config.DeviceToken))
                {
                    var (anonOk, anonMsg) = await _uploader.EnrollAnonymousAsync(_lifetimeCts.Token).ConfigureAwait(false);
                    if (anonOk)
                    {
                        paired = true;
                        pairingMessage = anonMsg;
                    }
                }
                if (!paired)
                {
                    _onStatus(pairingMessage);
                    if (!string.IsNullOrWhiteSpace(_config.PairingCode) || !string.IsNullOrWhiteSpace(_config.DeviceToken))
                    {
                        ConnectionChecked?.Invoke(false, pairingMessage);
                    }
                    return;
                }

                var (ok, msg) = await _uploader.PingAsync(_lifetimeCts.Token).ConfigureAwait(false);
                if (_disposed) return;

                _onStatus(ok ? (_config.IsAnonymousToken ? "Anonymous sync active (guild bank only)" : "Connection established!") : $"Signal lost: {msg}");
                ConnectionChecked?.Invoke(ok, msg);
                if (ok) TrackTask(ReconcileExistingFilesAsync());

                if (!_raffleSyncScheduled)
                {
                    _raffleSyncScheduled = true;
                    lock (_timerLock)
                    {
                        if (!_disposed)
                        {
                            _raffleTimer.Interval = RaffleSyncInterval.TotalMilliseconds;
                            _raffleTimer.Stop();
                            _raffleTimer.Start();
                        }
                    }
                    TrackTask(Task.Run(async () =>
                    {
                        try
                        {
                            await Task.Delay(StartupRaffleDelay, _lifetimeCts.Token).ConfigureAwait(false);
                            if (!_disposed)
                                await SyncRaffleManifestAsync(_lifetimeCts.Token).ConfigureAwait(false);
                        }
                        catch (OperationCanceledException) { }
                    }));
                }

                if (!_bidPlanSyncScheduled)
                {
                    _bidPlanSyncScheduled = true;
                    lock (_timerLock)
                    {
                        if (!_disposed)
                        {
                            _bidPlanTimer.Interval = ResolveBidPlanPollInterval().TotalMilliseconds;
                            _bidPlanTimer.Stop();
                            _bidPlanTimer.Start();
                        }
                    }
                    TrackTask(Task.Run(async () =>
                    {
                        try
                        {
                            await Task.Delay(StartupBidPlanDelay, _lifetimeCts.Token).ConfigureAwait(false);
                            if (!_disposed)
                                await SyncBidPlanManifestAsync(_lifetimeCts.Token).ConfigureAwait(false);
                        }
                        catch (OperationCanceledException) { }
                    }));
                }
            }
            catch (OperationCanceledException) when (_disposed)
            {
            }
            finally
            {
                _startLock.Release();
            }
        }

        public bool AutoEnrollAnonymousOnStart { get; set; } = false;

        private void SetupWatchers()
        {
            if (_disposed) return;
            int count = 0;
            lock (_watcherLock)
            {
                foreach (var watcher in _watchers)
                {
                    try { watcher.EnableRaisingEvents = false; watcher.Dispose(); } catch { }
                }
                _watchers.Clear();

                if (_esoLogWatcher != null)
                {
                    try { _esoLogWatcher.EnableRaisingEvents = false; _esoLogWatcher.Dispose(); } catch { }
                    _esoLogWatcher = null;
                }

                var esoBase = WatchRootProvider();

                if (!string.IsNullOrWhiteSpace(esoBase) && Directory.Exists(esoBase))
                {
                    var savedVarsDir = Path.Combine(esoBase, "SavedVariables");
                    if (!Directory.Exists(savedVarsDir))
                    {
                        try { Directory.CreateDirectory(savedVarsDir); } catch { }
                    }
                    if (Directory.Exists(savedVarsDir))
                    {
                        AddWatcherLocked(savedVarsDir);
                        count++;
                    }

                    // Watch <esoLive>\Logs\client.log for immediate pre-login BidPlan & Raffle manifest sync
                    var logsDir = Path.Combine(esoBase, "Logs");
                    if (Directory.Exists(logsDir))
                    {
                        TryAttachEsoLogWatcherLocked(logsDir);
                    }
                }
            }

            _onStatus(count == 0 ? "Cannot find target directories!" : $"Monitoring {count} folder(s)");
        }

        private void TryEnsureEsoLogWatcher()
        {
            if (_disposed) return;
            lock (_watcherLock)
            {
                if (_disposed || _esoLogWatcher != null) return;
                var esoBase = WatchRootProvider();
                if (string.IsNullOrWhiteSpace(esoBase) || !Directory.Exists(esoBase)) return;
                var logsDir = Path.Combine(esoBase, "Logs");
                if (Directory.Exists(logsDir))
                {
                    TryAttachEsoLogWatcherLocked(logsDir);
                }
            }
        }

        internal async Task ReconcileExistingFilesAsync()
        {
            if (_disposed) return;
            TryEnsureEsoLogWatcher();
            bool configEmpty = _config.WithLock(cfg => cfg.SyncedFileHashes.Count == 0);
            if (configEmpty)
            {
                lock (_hashLock)
                {
                    _lastFileHashes.Clear();
                }
            }

            var esoBase = WatchRootProvider();
            var folders = new[]
            {
                Path.Combine(esoBase, "SavedVariables"),
            };

            foreach (var folder in folders.Where(Directory.Exists))
            {
                if (_disposed) return;
                bool hasFissalRelay = File.Exists(Path.Combine(folder, "FissalRelay.lua"));
                foreach (var fileName in WatchedFiles)
                {
                    if (_disposed) return;
                    if (_config.IsAnonymousToken && !FissalRelayScanner.IsFissalRelayFile(fileName))
                        continue;
                    if (hasFissalRelay && !_config.SyncMasterMerchantFiles && IsGsFile(fileName))
                        continue;

                    var filePath = Path.Combine(folder, fileName);
                    if (File.Exists(filePath))
                    {
                        await EnqueueUploadAsync(filePath).ConfigureAwait(false);
                    }
                }
            }
        }

        internal async Task RecoverSavedVarsWatcherAsync(TimeSpan? delay = null)
        {
            if (_disposed) return;
            if (Interlocked.CompareExchange(ref _svWatcherRecoveryPending, 1, 0) != 0) return;

            try
            {
                var wait = delay ?? TimeSpan.FromMilliseconds(2000);
                if (wait > TimeSpan.Zero)
                    await Task.Delay(wait, _lifetimeCts.Token).ConfigureAwait(false);
                if (_disposed) return;
                RecreateSavedVarsWatchers();
                await ReconcileExistingFilesAsync().ConfigureAwait(false);
            }
            catch (OperationCanceledException) { }
            catch (ObjectDisposedException) { }
            catch (Exception ex)
            {
                Console.WriteLine($"[RedfurSync] Watcher recovery failed: {ex.Message}");
            }
            finally
            {
                Interlocked.Exchange(ref _svWatcherRecoveryPending, 0);
            }
        }

        internal async Task RecoverLogWatcherAsync(TimeSpan? delay = null)
        {
            if (_disposed) return;
            if (Interlocked.CompareExchange(ref _logWatcherRecoveryPending, 1, 0) != 0) return;

            try
            {
                var wait = delay ?? TimeSpan.FromMilliseconds(2000);
                if (wait > TimeSpan.Zero)
                    await Task.Delay(wait, _lifetimeCts.Token).ConfigureAwait(false);
                if (_disposed) return;
                RecreateEsoLogWatcher();
            }
            catch (OperationCanceledException) { }
            catch (ObjectDisposedException) { }
            catch (Exception ex)
            {
                Console.WriteLine($"[RedfurSync] ESO Logs watcher recovery failed: {ex.Message}");
            }
            finally
            {
                Interlocked.Exchange(ref _logWatcherRecoveryPending, 0);
            }
        }

        private void RecreateSavedVarsWatchers()
        {
            if (_disposed) return;
            int count = 0;
            lock (_watcherLock)
            {
                foreach (var watcher in _watchers)
                {
                    try { watcher.EnableRaisingEvents = false; watcher.Dispose(); } catch { }
                }
                _watchers.Clear();

                var esoBase = WatchRootProvider();
                if (!string.IsNullOrWhiteSpace(esoBase) && Directory.Exists(esoBase))
                {
                    var savedVarsDir = Path.Combine(esoBase, "SavedVariables");
                    if (!Directory.Exists(savedVarsDir))
                    {
                        try { Directory.CreateDirectory(savedVarsDir); } catch { }
                    }
                    if (Directory.Exists(savedVarsDir))
                    {
                        AddWatcherLocked(savedVarsDir);
                        count++;
                    }
                }
            }
            _onStatus(count == 0 ? "Cannot find target directories!" : $"Monitoring {count} folder(s)");
        }

        private void RecreateEsoLogWatcher()
        {
            if (_disposed) return;
            lock (_watcherLock)
            {
                if (_esoLogWatcher != null)
                {
                    try { _esoLogWatcher.EnableRaisingEvents = false; _esoLogWatcher.Dispose(); } catch { }
                    _esoLogWatcher = null;
                }
                var esoBase = WatchRootProvider();
                if (string.IsNullOrWhiteSpace(esoBase) || !Directory.Exists(esoBase)) return;
                var logsDir = Path.Combine(esoBase, "Logs");
                if (Directory.Exists(logsDir))
                {
                    TryAttachEsoLogWatcherLocked(logsDir);
                }
            }
        }

        private void AddWatcherLocked(string folder)
        {
            var w = new FileSystemWatcher(folder, "*.lua")
            {
                NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.Size | NotifyFilters.CreationTime | NotifyFilters.FileName,
                InternalBufferSize = 65536,
                EnableRaisingEvents = true,
                IncludeSubdirectories = false
            };

            w.Changed += OnFileChanged;
            w.Created += OnFileChanged;
            w.Renamed += (sender, e) => OnFileChanged(sender, new FileSystemEventArgs(WatcherChangeTypes.Changed, Path.GetDirectoryName(e.FullPath)!, e.Name!));
            w.Error += (_, e) =>
            {
                Console.WriteLine($"[RedfurSync] ⚠ Watcher lost the scent (Buffer Overflow / Handle Error): {e.GetException().Message}");
                if (_disposed) return;
                TrackTask(Task.Run(() => RecoverSavedVarsWatcherAsync()));
            };
            _watchers.Add(w);
        }

        private void TryAttachEsoLogWatcherLocked(string logsDir)
        {
            try
            {
                var logWatcher = new FileSystemWatcher(logsDir, "client.log")
                {
                    NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.Size | NotifyFilters.CreationTime | NotifyFilters.FileName,
                    InternalBufferSize = 16384,
                    EnableRaisingEvents = true,
                    IncludeSubdirectories = false,
                };
                logWatcher.Changed += OnEsoClientLogTouched;
                logWatcher.Created += OnEsoClientLogTouched;
                logWatcher.Renamed += OnEsoClientLogTouched;
                logWatcher.Error += (_, e) =>
                {
                    Console.WriteLine($"[RedfurSync] ESO Logs watcher error: {e.GetException().Message}");
                    if (_disposed) return;
                    TrackTask(Task.Run(() => RecoverLogWatcherAsync()));
                };
                _esoLogWatcher = logWatcher;
            }
            catch (Exception ex)
            {
                Console.WriteLine($"[RedfurSync] ESO Logs watcher skipped: {ex.Message}");
            }
        }

        internal void OnEsoClientLogTouched(object? sender, FileSystemEventArgs e)
        {
            if (_disposed || string.IsNullOrWhiteSpace(_config.DeviceToken)) return;

            var nowUtc = UtcNowProvider();
            lock (_timerLock)
            {
                if (_disposed) return;
                var elapsed = nowUtc - _lastEsoLaunchSyncUtc;
                if (elapsed >= TimeSpan.Zero && elapsed < EsoLaunchSyncCooldown)
                    return;
                _lastEsoLaunchSyncUtc = nowUtc;
                try
                {
                    TrackTask(Task.Run(async () =>
                    {
                        try
                        {
                            if (_disposed) return;
                            await SyncBidPlanManifestAsync(_lifetimeCts.Token).ConfigureAwait(false);
                            if (_disposed) return;
                            await SyncRaffleManifestAsync(_lifetimeCts.Token).ConfigureAwait(false);
                        }
                        catch (OperationCanceledException) { }
                        catch (ObjectDisposedException) { }
                        catch (Exception ex)
                        {
                            Console.WriteLine($"[RedfurSync] ESO launch pre-sync notice: {ex.Message}");
                        }
                    }));
                }
                catch (ObjectDisposedException) { }
            }
        }

        private void OnFileChanged(object sender, FileSystemEventArgs e)
        {
            if (_disposed) return;
            var fileName = Path.GetFileName(e.FullPath);
            if (!WatchedFiles.Contains(fileName)) return;
            if (_config.IsAnonymousToken && !FissalRelayScanner.IsFissalRelayFile(fileName)) return;

            var dir = Path.GetDirectoryName(e.FullPath);
            if (IsGsFile(fileName) && !_config.SyncMasterMerchantFiles &&
                !string.IsNullOrEmpty(dir) && File.Exists(Path.Combine(dir, "FissalRelay.lua")))
            {
                return;
            }

            int debounceMs = Math.Clamp(_config.DebounceMs, 500, 60000);
            lock (_timerLock)
            {
                if (_disposed) return;
                if (_debounceTimers.TryGetValue(e.FullPath, out var existing))
                {
                    existing.Stop();
                    existing.Dispose();
                }

                var t = new System.Timers.Timer(debounceMs) { AutoReset = false };
                var fullPath = e.FullPath;
                t.Elapsed += (_, _) =>
                {
                    lock (_timerLock)
                    {
                        if (_debounceTimers.TryGetValue(fullPath, out var current) && ReferenceEquals(current, t))
                        {
                            _debounceTimers.Remove(fullPath);
                        }
                        try { t.Dispose(); } catch { }
                    }
                    if (!_disposed)
                    {
                        TrackTask(EnqueueUploadAsync(fullPath));
                    }
                };
                t.Start();
                _debounceTimers[fullPath] = t;
            }
        }

        public void RetryJob(UploadJob original)
        {
            lock (_jobLock)
            {
                if (_disposed) return;
                if (original.Status == UploadStatus.Queued || original.Status == UploadStatus.Uploading)
                    return;

                // If the previous worker for this job is still unwinding from cancellation,
                // mark it for deferred retry instead of disposing its CTS mid-flight!
                if (_activeJobWorkers.Contains(original))
                {
                    _pendingRetries.Add(original);
                    return;
                }

                CancellationTokenSource nextCts;
                try
                {
                    nextCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetimeCts.Token);
                }
                catch (ObjectDisposedException)
                {
                    return;
                }

                var prevCts = original.Cts;
                original.Cts = nextCts;
                try { prevCts.Dispose(); } catch { }

                original.Status = UploadStatus.Queued;
                original.Progress = 0f;
                original.ErrorMessage = string.Empty;
                original.RetryCount++;
            }
            NotifyChanged();

            if (original.IsUpdate)
                TrackTask(ProcessUpdateDownloadAsync(original));
            else
                TrackTask(ProcessUploadAsync(original));
        }

        public void CancelJob(UploadJob job)
        {
            lock (_jobLock)
            {
                _pendingRetries.Remove(job);
                try { job.Cts.Cancel(); } catch (ObjectDisposedException) { }
                job.Status = UploadStatus.Cancelled;
            }
            NotifyChanged();
        }

        private string GetFileHash(string filePath)
        {
            try
            {
                using var sha256 = SHA256.Create();
                using var stream = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                var hash = sha256.ComputeHash(stream);
                return BitConverter.ToString(hash).Replace("-", "").ToLowerInvariant();
            }
            catch { return string.Empty; }
        }

        private (string SnapshotPath, string ContentHash, long SizeBytes) CreateSnapshotAndHash(string sourcePath)
        {
            Directory.CreateDirectory(_spoolDirectory);
            var snapshotPath = Path.Combine(_spoolDirectory, $"{Guid.NewGuid():N}-{Path.GetFileName(sourcePath)}");
            byte[] buffer = System.Buffers.ArrayPool<byte>.Shared.Rent(65536);
            try
            {
                var beforeInfo = new FileInfo(sourcePath);
                long beforeLen = beforeInfo.Length;
                DateTime beforeUtc = beforeInfo.LastWriteTimeUtc;

                using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                using var source = new FileStream(sourcePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 65536, FileOptions.SequentialScan);
                using var destination = new FileStream(snapshotPath, FileMode.CreateNew, FileAccess.Write, FileShare.None, 65536);
                long totalBytes = 0;
                int bytesRead;
                while ((bytesRead = source.Read(buffer, 0, buffer.Length)) > 0)
                {
                    destination.Write(buffer, 0, bytesRead);
                    hasher.AppendData(buffer, 0, bytesRead);
                    totalBytes += bytesRead;
                }
                destination.Flush();

                var afterInfo = new FileInfo(sourcePath);
                if (!afterInfo.Exists || afterInfo.Length != beforeLen || afterInfo.LastWriteTimeUtc != beforeUtc || totalBytes != beforeLen)
                {
                    throw new IOException("Source file changed while creating snapshot.");
                }

                var hashBytes = hasher.GetHashAndReset();
                var hashHex = Convert.ToHexString(hashBytes).ToLowerInvariant();
                return (snapshotPath, hashHex, totalBytes);
            }
            catch
            {
                try { if (File.Exists(snapshotPath)) File.Delete(snapshotPath); } catch { }
                throw;
            }
            finally
            {
                System.Buffers.ArrayPool<byte>.Shared.Return(buffer);
            }
        }

        private static void CleanupSnapshot(UploadJob job)
        {
            if (!job.IsSnapshot || string.IsNullOrWhiteSpace(job.FilePath)) return;
            try { File.Delete(job.FilePath); } catch { }
        }

        private void RecordSuccessfulSync(UploadJob job)
        {
            if (job.SyncEpoch != Volatile.Read(ref _syncEpoch)) return;
            LastCompletedSyncUtc = DateTime.UtcNow;
            if (string.IsNullOrWhiteSpace(job.SourcePath)) return;

            var syncedHash = !string.IsNullOrEmpty(job.ContentHash) ? job.ContentHash : GetFileHash(job.FilePath);
            if (string.IsNullOrEmpty(syncedHash)) return;

            lock (_hashLock)
            {
                if (job.SyncEpoch != Volatile.Read(ref _syncEpoch)) return;
                _lastFileHashes[job.SourcePath] = syncedHash;
            }
            _config.WithLock(cfg => cfg.SyncedFileHashes[job.SourcePath] = syncedHash);
            _saveConfig(_config);
        }

        internal Task EnqueueFileForTestAsync(string filePath) => EnqueueUploadAsync(filePath);

        private async Task EnqueueUploadAsync(string filePath, int lockDeferAttempt = 0)
        {
            if (_disposed) return;

            UploadJob job;

            lock (_jobLock)
            {
                if (_jobs.Any(existing => existing.SourcePath == filePath && existing.Status is UploadStatus.Queued or UploadStatus.Uploading))
                {
                    _pendingSources.Add(filePath);
                    return;
                }
            }

            int lockWaitRetries = 0;
            CancellationTokenSource lockWaitCts;
            try
            {
                lockWaitCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetimeCts.Token);
            }
            catch (ObjectDisposedException)
            {
                return;
            }
            using var _lockWaitDispose = lockWaitCts;
            lockWaitCts.CancelAfter(TimeSpan.FromSeconds(30));
            while (IsFileLocked(filePath) && lockWaitRetries < 5)
            {
                try { await Task.Delay(2000, lockWaitCts.Token).ConfigureAwait(false); }
                catch (OperationCanceledException) { break; }
                lockWaitRetries++;
            }

            if (_disposed) return;

            if (IsFileLocked(filePath))
            {
                if (lockDeferAttempt < 3)
                {
                    int backoffMs = 10000 * (lockDeferAttempt + 1);
                    Console.WriteLine($"[RedfurSync] File {Path.GetFileName(filePath)} is locked; retrying in {backoffMs / 1000}s (attempt {lockDeferAttempt + 1}/3).");
                    TrackTask(Task.Run(async () =>
                    {
                        try
                        {
                            await Task.Delay(backoffMs, _lifetimeCts.Token).ConfigureAwait(false);
                            if (!_disposed) await EnqueueUploadAsync(filePath, lockDeferAttempt + 1).ConfigureAwait(false);
                        }
                        catch (OperationCanceledException) { }
                        catch (ObjectDisposedException) { }
                    }));
                }
                else
                {
                    Console.WriteLine($"[RedfurSync] File {Path.GetFileName(filePath)} remained locked after 3 deferred retries.");
                    _onStatus($"Deferred sync paused: {Path.GetFileName(filePath)} remained locked.");
                }
                return;
            }

            long jobEpoch = Volatile.Read(ref _syncEpoch);
            string snapshotPath;
            string currentHash;
            long snapshotSize;
            try
            {
                await _diskScanThrottle.WaitAsync(lockWaitCts.Token).ConfigureAwait(false);
                try
                {
                    (snapshotPath, currentHash, snapshotSize) = CreateSnapshotAndHash(filePath);
                }
                finally
                {
                    _diskScanThrottle.Release();
                }
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                if (lockDeferAttempt < 3 && !_disposed)
                {
                    int backoffMs = 10000 * (lockDeferAttempt + 1);
                    Console.WriteLine($"[RedfurSync] Snapshot retry for {Path.GetFileName(filePath)} in {backoffMs / 1000}s ({ex.Message}).");
                    TrackTask(Task.Run(async () =>
                    {
                        try
                        {
                            await Task.Delay(backoffMs, _lifetimeCts.Token).ConfigureAwait(false);
                            if (!_disposed) await EnqueueUploadAsync(filePath, lockDeferAttempt + 1).ConfigureAwait(false);
                        }
                        catch (OperationCanceledException) { }
                        catch (ObjectDisposedException) { }
                    }));
                }
                else
                {
                    Console.WriteLine($"[RedfurSync] Could not snapshot/hash {Path.GetFileName(filePath)}: {ex.Message}");
                    _onStatus($"Deferred sync paused: {Path.GetFileName(filePath)} unreadable.");
                }
                return;
            }
            catch (Exception ex)
            {
                Console.WriteLine($"[RedfurSync] Could not snapshot/hash {Path.GetFileName(filePath)}: {ex.Message}");
                return;
            }

            if (_disposed)
            {
                try { File.Delete(snapshotPath); } catch { }
                return;
            }

            lock (_hashLock)
            {
                if (!string.IsNullOrEmpty(currentHash))
                {
                    if (_lastFileHashes.TryGetValue(filePath, out var lastHash) && lastHash == currentHash)
                    {
                        Console.WriteLine($"[RedfurSync] {Path.GetFileName(filePath)} contents have not changed. Ignoring.");
                        try { File.Delete(snapshotPath); } catch { }
                        return;
                    }
                }
            }

            lock (_jobLock)
            {
                if (_disposed)
                {
                    try { File.Delete(snapshotPath); } catch { }
                    return;
                }
                foreach (var ex in _jobs)
                {
                    if (ex.SourcePath == filePath && ex.Status is UploadStatus.Queued or UploadStatus.Uploading)
                    {
                        _pendingSources.Add(filePath);
                        try { File.Delete(snapshotPath); } catch { }
                        return;
                    }
                }

                CancellationTokenSource jobCts;
                try
                {
                    jobCts = CancellationTokenSource.CreateLinkedTokenSource(_lifetimeCts.Token);
                }
                catch (ObjectDisposedException)
                {
                    try { File.Delete(snapshotPath); } catch { }
                    return;
                }

                job = new UploadJob
                {
                    FilePath = snapshotPath,
                    SourcePath = filePath,
                    ContentHash = currentHash,
                    IsSnapshot = true,
                    FileName = Path.GetFileName(filePath),
                    FileSizeBytes = snapshotSize,
                    QueuedAt = DateTime.Now,
                    RetryCount = 0,
                    SyncEpoch = jobEpoch,
                    Cts = jobCts
                };

                PruneOldJobs();
                _jobs.Add(job);
            }

            NotifyChanged();
            TrackTask(ProcessUploadAsync(job));
        }

        private async Task EnqueuePendingSourceAsync(UploadJob job)
        {
            if (_disposed || string.IsNullOrWhiteSpace(job.SourcePath)) return;

            lock (_jobLock)
            {
                if (!_pendingSources.Remove(job.SourcePath)) return;
            }

            await EnqueueUploadAsync(job.SourcePath).ConfigureAwait(false);
        }

        private static void AppendLenPrefixed(StringBuilder sb, string? value)
        {
            var s = value ?? string.Empty;
            sb.Append(s.Length).Append(':').Append(s).Append('|');
        }

        private static string ComputeKioskPayloadDigest(
            IReadOnlyList<KioskObservation> kiosks,
            IReadOnlyDictionary<int, string>? knownGuilds,
            IReadOnlyList<PostFlipVacancyRecord>? postFlipVacancies = null)
        {
            var sb = new StringBuilder(kiosks.Count * 128);
            foreach (var k in kiosks.OrderBy(x => x.Trader, StringComparer.OrdinalIgnoreCase))
            {
                sb.Append("K:");
                AppendLenPrefixed(sb, k.Trader);
                sb.Append(k.GuildId).Append('|');
                AppendLenPrefixed(sb, k.GuildName);
                AppendLenPrefixed(sb, k.Zone);
                AppendLenPrefixed(sb, k.City);
                AppendLenPrefixed(sb, k.X);
                AppendLenPrefixed(sb, k.Y);
                sb.Append(k.Timestamp).Append('|');
                AppendLenPrefixed(sb, k.ObservedBy);
                AppendLenPrefixed(sb, k.Source);
                sb.Append(k.FirstVacantAt ?? 0).Append('\n');
            }
            if (postFlipVacancies != null)
            {
                foreach (var v in postFlipVacancies.OrderBy(x => x.WeekStart).ThenBy(x => x.Trader, StringComparer.OrdinalIgnoreCase))
                {
                    sb.Append("PFV:").Append(v.WeekStart).Append('|');
                    AppendLenPrefixed(sb, v.Trader);
                    AppendLenPrefixed(sb, v.City);
                    AppendLenPrefixed(sb, v.Zone);
                    AppendLenPrefixed(sb, v.Status);
                    sb.Append(v.FirstVacantAt).Append('|').Append(v.LastVacantAt).Append('|');
                    AppendLenPrefixed(sb, v.VacantObservedBy);
                    AppendLenPrefixed(sb, v.VacantSource);
                    sb.Append(v.PriorGuildId).Append('|');
                    AppendLenPrefixed(sb, v.PriorGuildName);
                    sb.Append(v.ClaimedAt).Append('|').Append(v.ClaimedByGuildId).Append('|');
                    AppendLenPrefixed(sb, v.ClaimedByGuildName);
                    AppendLenPrefixed(sb, v.ClaimedObservedBy);
                    AppendLenPrefixed(sb, v.ClaimSource);
                    AppendLenPrefixed(sb, v.DisplacedFromTrader);
                    AppendLenPrefixed(sb, v.DisplacedFromCity);
                    sb.Append('\n');
                }
            }
            if (knownGuilds != null)
            {
                foreach (var kv in knownGuilds.OrderBy(x => x.Key))
                {
                    sb.Append("G:").Append(kv.Key).Append('=');
                    AppendLenPrefixed(sb, kv.Value);
                    sb.Append('\n');
                }
            }
            var hash = SHA256.HashData(Encoding.UTF8.GetBytes(sb.ToString()));
            return Convert.ToHexString(hash);
        }

        private async Task ProcessUploadAsync(UploadJob job)
        {
            lock (_jobLock)
            {
                if (_disposed) return;
                if (!_activeJobWorkers.Add(job)) return;
            }

            try
            {
                _onStatus($"Dispatching {job.FileName}...");

                // Recreate snapshot off the UI thread if this is a retry whose previous snapshot was cleaned up
                if (job.IsSnapshot && !File.Exists(job.FilePath) &&
                    !string.IsNullOrWhiteSpace(job.SourcePath) && File.Exists(job.SourcePath))
                {
                    try
                    {
                        await _diskScanThrottle.WaitAsync(job.Cts.Token).ConfigureAwait(false);
                        try
                        {
                            var (recreatedSnapshot, hash, sizeBytes) = CreateSnapshotAndHash(job.SourcePath);
                            job.FilePath = recreatedSnapshot;
                            job.ContentHash = hash;
                            job.FileSizeBytes = sizeBytes;
                        }
                        finally
                        {
                            _diskScanThrottle.Release();
                        }
                    }
                    catch (OperationCanceledException) when (job.Cts.Token.IsCancellationRequested)
                    {
                        job.Status = UploadStatus.Cancelled;
                        NotifyChanged();
                        return;
                    }
                    catch (Exception ex)
                    {
                        job.ErrorMessage = $"Failed to recreate snapshot: {ex.Message}";
                        job.Status = UploadStatus.Failed;
                        NotifyChanged();
                        return;
                    }
                }

                bool success = false;
                int uploadRetries = 0;
                const int maxUploadRetries = 3;

                bool isSales = MasterMerchantSaleScanner.IsSalesFile(job.FileName);
                bool isFissal = FissalRelayScanner.IsFissalRelayFile(job.FileName);

                string? pendingFissalStaffDigest = null;

                if (isSales)
                {
                    try
                    {
                        await _diskScanThrottle.WaitAsync(job.Cts.Token).ConfigureAwait(false);
                        IReadOnlyList<string> saleIds;
                        try
                        {
                            saleIds = MasterMerchantSaleScanner.ReadSaleIds(job.FilePath, cancellationToken: job.Cts.Token);
                        }
                        finally
                        {
                            _diskScanThrottle.Release();
                        }

                        if (saleIds.Count > 0 && !job.Cts.Token.IsCancellationRequested)
                        {
                            _onStatus($"Comparing {saleIds.Count:N0} sales in {job.FileName}...");
                            var missing = await _uploader.GetMissingSaleIdsAsync(saleIds, job.Cts.Token).ConfigureAwait(false);
                            if (missing is { Count: 0 })
                            {
                                RecordSuccessfulSync(job);
                                CleanupSnapshot(job);
                                job.Progress = 1f;
                                job.ErrorMessage = "No upload needed; every sale is already stored by Redfur.";
                                job.Status = UploadStatus.Done;
                                NotifyChanged();
                                _onStatus($"{job.FileName} is already synchronized.");
                                await EnqueuePendingSourceAsync(job).ConfigureAwait(false);
                                return;
                            }
                            if (missing is { Count: > 0 })
                            {
                                _onStatus($"{missing.Count:N0} new sale(s) found; sending the source file safely...");
                            }
                        }
                    }
                    catch (OperationCanceledException) when (job.Cts.Token.IsCancellationRequested)
                    {
                        // fall through to cancelled handling
                    }
                    catch (Exception ex)
                    {
                        Console.WriteLine($"[RedfurSync] Sale comparison skipped for {job.FileName}: {ex.Message}");
                    }
                }
                else if (isFissal && !_config.IsAnonymousToken)
                {
                    bool kioskStepOk = true;
                    bool kiosksSynced = false;
                    FissalSyncMetadata? meta = null;
                    try
                    {
                        await _diskScanThrottle.WaitAsync(job.Cts.Token).ConfigureAwait(false);
                        try
                        {
                            meta = FissalRelayScanner.ScanSyncMetadata(job.FilePath, cancellationToken: job.Cts.Token);
                        }
                        finally
                        {
                            _diskScanThrottle.Release();
                        }
                    }
                    catch (OperationCanceledException) when (job.Cts.Token.IsCancellationRequested)
                    {
                    }
                    catch (Exception ex)
                    {
                        kioskStepOk = false;
                        Console.WriteLine($"[RedfurSync] Single-pass metadata scan skipped for {job.FileName}: {ex.Message}");
                    }

                    if (meta != null && !job.Cts.Token.IsCancellationRequested)
                    {
                        try
                        {
                            if (meta.Kiosks.Count > 0)
                            {
                                var digest = ComputeKioskPayloadDigest(meta.Kiosks, meta.KnownGuilds, meta.PostFlipVacancies);
                                bool digestChanged;
                                lock (_hashLock)
                                {
                                    digestChanged = !string.Equals(_lastKioskDigest, digest, StringComparison.Ordinal);
                                }

                                if (digestChanged)
                                {
                                    _onStatus($"Syncing {meta.Kiosks.Count} ground recon kiosk(s)...");
                                    bool kioskOk = await _uploader.UploadKioskObservationsAsync(
                                        meta.Kiosks, job.Cts.Token, meta.KnownGuilds, meta.PostFlipVacancies).ConfigureAwait(false);
                                    if (kioskOk)
                                    {
                                        kiosksSynced = true;
                                        lock (_hashLock)
                                        {
                                            if (job.SyncEpoch == Volatile.Read(ref _syncEpoch))
                                                _lastKioskDigest = digest;
                                        }
                                    }
                                    else
                                    {
                                        kioskStepOk = false;
                                    }
                                }
                            }
                            else if (meta.KnownGuilds.Count > 0 || meta.PostFlipVacancies.Count > 0)
                            {
                                // /v1/kiosks/ingest requires non-empty kiosks; fall back to /v1/files so vacancies/knownGuilds are never dropped
                                kioskStepOk = false;
                            }
                        }
                        catch (OperationCanceledException) when (job.Cts.Token.IsCancellationRequested)
                        {
                        }
                        catch (Exception ex)
                        {
                            kioskStepOk = false;
                            Console.WriteLine($"[RedfurSync] Kiosk recon sync skipped for {job.FileName}: {ex.Message}");
                        }

                        // Incremental sales delta sync via /v1/sales/known + /v1/sales/ingest
                        try
                        {
                            if (!job.Cts.Token.IsCancellationRequested)
                            {
                                pendingFissalStaffDigest = meta.HasStaffContent ? meta.StaffDigest : string.Empty;

                                bool staffUnchanged;
                                lock (_hashLock)
                                {
                                    staffUnchanged = !meta.HasStaffContent
                                        ? string.IsNullOrEmpty(_lastFissalStaffDigest)
                                        : !string.IsNullOrEmpty(meta.StaffDigest) &&
                                          string.Equals(_lastFissalStaffDigest, meta.StaffDigest, StringComparison.Ordinal);
                                }

                                if (meta.SaleIds.Count == 0 && staffUnchanged && kioskStepOk)
                                {
                                    RecordSuccessfulSync(job);
                                    CleanupSnapshot(job);
                                    job.Progress = 1f;
                                    job.ErrorMessage = kiosksSynced
                                        ? $"Synced {meta.Kiosks.Count:N0} ground recon kiosk(s); no full file upload needed."
                                        : "No upload needed; sales, kiosks, and staff data are already synchronized.";
                                    job.Status = UploadStatus.Done;
                                    NotifyChanged();
                                    _onStatus(kiosksSynced
                                        ? $"{job.FileName} kiosk recon delivered ({meta.Kiosks.Count:N0} kiosk(s))!"
                                        : $"{job.FileName} is already synchronized.");
                                    await EnqueuePendingSourceAsync(job).ConfigureAwait(false);
                                    return;
                                }

                                if (meta.SaleIds.Count > 0 && !job.Cts.Token.IsCancellationRequested)
                                {
                                    _onStatus($"Checking {meta.SaleIds.Count:N0} Fissal sales for delta sync...");
                                    var missing = await _uploader.GetMissingSaleIdsAsync(meta.SaleIds, job.Cts.Token, "/sales/known").ConfigureAwait(false);
                                    if (missing != null && !job.Cts.Token.IsCancellationRequested)
                                    {
                                        bool salesDeltaOk = true;
                                        int uploadedSales = 0;

                                        if (missing.Count > 0)
                                        {
                                            IReadOnlyList<FissalSaleRecord> missingSales;
                                            await _diskScanThrottle.WaitAsync(job.Cts.Token).ConfigureAwait(false);
                                            try
                                            {
                                                missingSales = FissalRelayScanner.ReadSalesByIds(job.FilePath, missing, job.Cts.Token);
                                            }
                                            finally
                                            {
                                                _diskScanThrottle.Release();
                                            }

                                            if (missingSales.Count == missing.Count)
                                            {
                                                _onStatus($"Uploading {missingSales.Count:N0} new Fissal sale(s) via delta sync...");
                                                salesDeltaOk = await _uploader.UploadSalesBatchAsync(missingSales, job.Cts.Token).ConfigureAwait(false);
                                                if (salesDeltaOk) uploadedSales = missingSales.Count;
                                            }
                                            else
                                            {
                                                // Partial or empty extraction — fall back to full /v1/files upload so no sales are dropped
                                                salesDeltaOk = false;
                                            }
                                        }

                                        if (salesDeltaOk && staffUnchanged && kioskStepOk)
                                        {
                                            RecordSuccessfulSync(job);
                                            CleanupSnapshot(job);
                                            job.Progress = 1f;
                                            job.ErrorMessage = uploadedSales > 0
                                                ? (kiosksSynced
                                                    ? $"Incremental sync delivered {uploadedSales:N0} new sale(s) and {meta.Kiosks.Count:N0} ground recon kiosk(s)."
                                                    : $"Incremental sync delivered {uploadedSales:N0} new sale(s).")
                                                : (kiosksSynced
                                                    ? $"Synced {meta.Kiosks.Count:N0} ground recon kiosk(s); sales and staff data are already synchronized."
                                                    : "No upload needed; sales and staff data are already synchronized.");
                                            job.Status = UploadStatus.Done;
                                            NotifyChanged();
                                            _onStatus(uploadedSales > 0
                                                ? (kiosksSynced
                                                    ? $"{job.FileName} delta delivered ({uploadedSales:N0} sale(s), {meta.Kiosks.Count:N0} kiosk(s))!"
                                                    : $"{job.FileName} delta delivered ({uploadedSales:N0} sale(s))!")
                                                : (kiosksSynced
                                                    ? $"{job.FileName} kiosk recon delivered ({meta.Kiosks.Count:N0} kiosk(s))!"
                                                    : $"{job.FileName} is already synchronized."));
                                            if (_raffleSyncScheduled && !_disposed)
                                            {
                                                TrackTask(Task.Run(async () =>
                                                {
                                                    try { await SyncRaffleManifestAsync(_lifetimeCts.Token).ConfigureAwait(false); }
                                                    catch { }
                                                }));
                                            }
                                            await EnqueuePendingSourceAsync(job).ConfigureAwait(false);
                                            return;
                                        }
                                    }
                                }
                            }
                        }
                        catch (OperationCanceledException) when (job.Cts.Token.IsCancellationRequested)
                        {
                        }
                        catch (Exception ex)
                        {
                            Console.WriteLine($"[RedfurSync] Incremental sales delta skipped for {job.FileName}: {ex.Message}");
                        }
                    }
                }

                while (uploadRetries < maxUploadRetries && !success && !job.Cts.Token.IsCancellationRequested)
                {
                    job.Status = UploadStatus.Queued;
                    NotifyChanged();

                    try
                    {
                        await _uploadThrottle.WaitAsync(job.Cts.Token).ConfigureAwait(false);
                    }
                    catch (OperationCanceledException) when (job.Cts.Token.IsCancellationRequested)
                    {
                        break;
                    }

                    UploadOutcome outcome;
                    try
                    {
                        if (job.Cts.Token.IsCancellationRequested) break;

                        job.Status = UploadStatus.Uploading;
                        NotifyChanged();

                        outcome = await _uploader.UploadWithOutcomeAsync(job, _lifetimeCts.Token).ConfigureAwait(false);
                    }
                    finally
                    {
                        _uploadThrottle.Release();
                    }

                    if (outcome == UploadOutcome.Succeeded)
                    {
                        success = true;
                        break;
                    }

                    if (outcome is UploadOutcome.PermanentError or UploadOutcome.Cancelled)
                    {
                        break;
                    }

                    if (!job.Cts.Token.IsCancellationRequested)
                    {
                        uploadRetries++;
                        job.Status = UploadStatus.Queued;
                        if (string.IsNullOrWhiteSpace(job.ErrorMessage))
                            job.ErrorMessage = "Transmission failed.";

                        NotifyChanged();

                        if (uploadRetries >= maxUploadRetries)
                            break;

                        try { await Task.Delay(3000 * uploadRetries, job.Cts.Token).ConfigureAwait(false); }
                        catch (OperationCanceledException) { break; }

                        int lockWait = 0;
                        while (IsFileLocked(job.FilePath) && lockWait < 6 && !job.Cts.Token.IsCancellationRequested)
                        {
                            try { await Task.Delay(2000, job.Cts.Token).ConfigureAwait(false); }
                            catch (OperationCanceledException) { break; }
                            lockWait++;
                        }
                    }
                }

                var terminalStatus = job.Cts.Token.IsCancellationRequested
                    ? UploadStatus.Cancelled
                    : (success ? UploadStatus.Done : UploadStatus.Failed);

                // Reclaim the spool file and commit digests BEFORE exposing the terminal status,
                // so no observer polling GetJobsSnapshot() ever sees a finished job whose snapshot is still on disk.
                if (success)
                {
                    if (pendingFissalStaffDigest != null && job.SyncEpoch == Volatile.Read(ref _syncEpoch))
                    {
                        lock (_hashLock)
                        {
                            if (job.SyncEpoch == Volatile.Read(ref _syncEpoch))
                                _lastFissalStaffDigest = pendingFissalStaffDigest;
                        }
                    }
                    RecordSuccessfulSync(job);
                }
                CleanupSnapshot(job);
                job.Status = terminalStatus;

                NotifyChanged();

                if (success)
                {
                    Console.WriteLine($"[RedfurSync] ✦ {job.FileName} uploaded successfully.");
                    _onStatus($"{job.FileName} delivered!");
                    if (_raffleSyncScheduled && !_disposed)
                    {
                        TrackTask(Task.Run(async () =>
                        {
                            try { await SyncRaffleManifestAsync(_lifetimeCts.Token).ConfigureAwait(false); }
                            catch { /* best-effort event-driven sync */ }
                        }));
                    }
                }
                else if (job.Status == UploadStatus.Cancelled)
                {
                    _onStatus("Transmission aborted.");
                }
                else
                {
                    _onStatus($"Transmission failed: {job.FileName}");
                }

                await EnqueuePendingSourceAsync(job).ConfigureAwait(false);
            }
            finally
            {
                bool shouldRetry;
                bool shouldDisposeCts = false;
                lock (_jobLock)
                {
                    _activeJobWorkers.Remove(job);
                    shouldRetry = !_disposed && _pendingRetries.Remove(job);
                    if (!shouldRetry && (job.Status == UploadStatus.Done || !_jobs.Contains(job)))
                    {
                        shouldDisposeCts = true;
                    }
                }
                if (shouldDisposeCts)
                {
                    DisposeJobCts(job);
                }
                if (shouldRetry)
                {
                    RetryJob(job);
                }
                else if (!_disposed && !string.IsNullOrWhiteSpace(job.SourcePath))
                {
                    bool hasPending;
                    lock (_jobLock) hasPending = _pendingSources.Contains(job.SourcePath);
                    if (hasPending)
                    {
                        TrackTask(EnqueuePendingSourceAsync(job));
                    }
                }
            }
        }

        internal static bool IsFileLocked(string filePath)
        {
            try
            {
                if (!File.Exists(filePath)) return false;
                // FileShare.Read fails only while a writer is active; concurrent readers (OneDrive, AV, indexer) do not count as locked.
                using FileStream stream = new FileStream(filePath, FileMode.Open, FileAccess.Read, FileShare.Read);
            }
            catch (FileNotFoundException) { return false; }
            catch (DirectoryNotFoundException) { return false; }
            catch (IOException) { return true; }
            catch (UnauthorizedAccessException) { return true; }
            catch (Exception) { return false; }
            return false;
        }

        private void PruneOldJobs()
        {
            if (_jobs.Count == 0) return;

            var groups = new List<List<UploadJob>>();
            List<UploadJob>? currentGroup = null;
            DateTime? groupStartTime = null;
            bool? lastWasUpdate = null;

            var sortedJobs = _jobs.OrderBy(j => j.QueuedAt).ToList();

            foreach (var job in sortedJobs)
            {
                bool isNewGroup = groupStartTime == null ||
                                  job.QueuedAt.Date != groupStartTime.Value.Date ||
                                  (lastWasUpdate.HasValue && lastWasUpdate.Value != job.IsUpdate);

                if (isNewGroup || currentGroup == null)
                {
                    currentGroup = new List<UploadJob>();
                    groups.Add(currentGroup);
                    groupStartTime = job.QueuedAt;
                }
                currentGroup.Add(job);
                lastWasUpdate = job.IsUpdate;
            }

            int maxLogs = Math.Clamp(_config.MaxLogsKept, 1, 100);

            if (groups.Count > maxLogs)
            {
                int groupsToRemove = groups.Count - maxLogs;
                for (int i = 0; i < groupsToRemove; i++)
                {
                    foreach (var jobToRemove in groups[i])
                    {
                        if (jobToRemove.Status is UploadStatus.Done or UploadStatus.Failed or UploadStatus.Cancelled
                            && !_activeJobWorkers.Contains(jobToRemove))
                        {
                            CleanupSnapshot(jobToRemove);
                            _jobs.Remove(jobToRemove);
                            DisposeJobCts(jobToRemove);
                        }
                    }
                }
            }
        }

        private void NotifyChanged()
        {
            lock (_jobLock)
            {
                _jobVersion++;
                _jobsSnapshot = _jobs.ToImmutableArray();
            }
            if (_disposed) return;

            var handler = JobsChanged;
            if (handler == null) return;

            if (_uiContext != null)
            {
                try
                {
                    _uiContext.Post(_ =>
                    {
                        if (!_disposed) handler.Invoke();
                    }, null);
                }
                catch { }
            }
            else
            {
                handler.Invoke();
            }
        }

        public async Task<bool> SyncBidPlanManifestAsync(CancellationToken ct = default)
        {
            if (_disposed || string.IsNullOrWhiteSpace(_config.DeviceToken) || _config.IsAnonymousToken) return false;
            CancellationTokenSource linked;
            try { linked = CancellationTokenSource.CreateLinkedTokenSource(_lifetimeCts.Token, ct); }
            catch (ObjectDisposedException) { return false; }
            using var _linkedDispose = linked;
            if (!await _bidPlanSyncLock.WaitAsync(0, linked.Token).ConfigureAwait(false)) return false;
            try
            {
                if (_disposed) return false;
                var esoBase = WatchRootProvider();
                var (ok, _) = await AddonInstallerService.SyncBidPlanManifestWithResultAsync(
                    _uploader, esoBase, _onStatus, IsEsoRunningProvider, linked.Token).ConfigureAwait(false);
                return ok;
            }
            catch (OperationCanceledException)
            {
                return false;
            }
            catch
            {
                return false;
            }
            finally
            {
                _bidPlanSyncLock.Release();
            }
        }

        public async Task<bool> SyncRaffleManifestAsync(CancellationToken ct = default)
        {
            if (_disposed || string.IsNullOrWhiteSpace(_config.DeviceToken) || _config.IsAnonymousToken) return false;
            CancellationTokenSource linked;
            try { linked = CancellationTokenSource.CreateLinkedTokenSource(_lifetimeCts.Token, ct); }
            catch (ObjectDisposedException) { return false; }
            using var _linkedDispose = linked;
            if (!await _raffleSyncLock.WaitAsync(0, linked.Token).ConfigureAwait(false)) return false;
            try
            {
                if (_disposed) return false;
                var esoBase = WatchRootProvider();
                var (raffleOk, _) = await AddonInstallerService.SyncRaffleManifestWithResultAsync(
                    _uploader, esoBase, _onStatus, IsEsoRunningProvider, linked.Token).ConfigureAwait(false);
                try
                {
                    await SyncBidPlanManifestAsync(linked.Token).ConfigureAwait(false);
                }
                catch { /* owner-only confidential bid plan sync is best-effort */ }
                return raffleOk;
            }
            catch (OperationCanceledException)
            {
                return false;
            }
            catch (Exception ex)
            {
                if (!_disposed) _onStatus($"[Raffle] Sync error: {ex.Message}");
                return false;
            }
            finally
            {
                _raffleSyncLock.Release();
            }
        }

        private void BeginShutdown()
        {
            _disposed = true;
            try { _lifetimeCts.Cancel(); } catch { }

            lock (_timerLock)
            {
                try { _updateTimer.Stop(); _updateTimer.Dispose(); } catch { }
                try { _raffleTimer.Stop(); _raffleTimer.Dispose(); } catch { }
                try { _bidPlanTimer.Stop(); _bidPlanTimer.Dispose(); } catch { }
                foreach (var t in _debounceTimers.Values)
                {
                    try { t.Stop(); t.Dispose(); } catch { }
                }
                _debounceTimers.Clear();
            }

            lock (_watcherLock)
            {
                foreach (var w in _watchers)
                {
                    try { w.EnableRaisingEvents = false; w.Dispose(); } catch { }
                }
                _watchers.Clear();
                if (_esoLogWatcher != null)
                {
                    try { _esoLogWatcher.EnableRaisingEvents = false; _esoLogWatcher.Dispose(); } catch { }
                    _esoLogWatcher = null;
                }
            }

            lock (_jobLock)
            {
                _pendingRetries.Clear();
                foreach (var job in _jobs.Where(job => job.Status is UploadStatus.Queued or UploadStatus.Uploading))
                {
                    try { job.Cts.Cancel(); } catch (ObjectDisposedException) { }
                }
            }
        }

        private void DisposeAllJobCts()
        {
            lock (_jobLock)
            {
                foreach (var job in _jobs)
                {
                    if (!_activeJobWorkers.Contains(job))
                        DisposeJobCts(job);
                }
            }
        }

        public async ValueTask DisposeAsync()
        {
            if (Interlocked.Exchange(ref _disposeState, 1) != 0) return;
            BeginShutdown();

            var pending = _trackedTasks.Keys.ToArray();
            if (pending.Length > 0)
            {
                try
                {
                    await Task.WhenAll(pending).WaitAsync(TimeSpan.FromSeconds(5)).ConfigureAwait(false);
                }
                catch { }
            }

            DisposeAllJobCts();
            _uploader.Dispose();
            _lifetimeCts.Dispose();
        }

        public void Dispose()
        {
            if (Interlocked.Exchange(ref _disposeState, 1) != 0) return;
            BeginShutdown();

            var pending = _trackedTasks.Keys.ToArray();
            if (pending.Length > 0)
            {
                try { Task.WaitAll(pending, TimeSpan.FromMilliseconds(500)); } catch { }
            }

            // Do not dispose SemaphoreSlim instances synchronously while background continuations may still release them;
            // only dispose job CTSes, _uploader, and _lifetimeCts after cancellation/drain.
            DisposeAllJobCts();
            _uploader.Dispose();
            _lifetimeCts.Dispose();
        }
    }
}
