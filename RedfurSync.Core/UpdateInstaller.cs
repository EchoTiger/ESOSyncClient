using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Security.Cryptography;
using System.Text.Json;
using System.Threading;

namespace RedfurSync
{
    /// <summary>Metadata persisted beside a verified staged Update.tmp for seamless auto-apply on next startup.</summary>
    public sealed class StagedUpdateMeta
    {
        public string Version { get; set; } = string.Empty;
        public long Sequence { get; set; }
        public string Sha256 { get; set; } = string.Empty;
        public long SizeBytes { get; set; }
        public long DownloadedAt { get; set; }
    }
    /// <summary>
    /// Filesystem surface used by <see cref="UpdateInstaller"/> so the backup →
    /// replace → launch sequence can be driven against a fake in tests without
    /// touching real files. Kept WinForms-free so it runs on Linux in CI.
    /// </summary>
    public interface IUpdateFileSystem
    {
        bool FileExists(string path);
        void DeleteFile(string path);
        void MoveFile(string sourcePath, string destinationPath);
        string ReadAllText(string path) => System.IO.File.ReadAllText(path);
        void WriteAllText(string path, string content) => System.IO.File.WriteAllText(path, content);
        IEnumerable<string> EnumerateFiles(string path, string searchPattern) => System.IO.Directory.EnumerateFiles(path, searchPattern);
    }

    /// <summary>Real implementation backed by <see cref="System.IO.File"/>.</summary>
    public sealed class PhysicalUpdateFileSystem : IUpdateFileSystem
    {
        public bool FileExists(string path) => System.IO.File.Exists(path);
        public void DeleteFile(string path) => System.IO.File.Delete(path);
        public void MoveFile(string sourcePath, string destinationPath)
        {
            string fullSrc = Path.GetFullPath(sourcePath);
            string fullDst = Path.GetFullPath(destinationPath);
            string? srcRoot = Path.GetPathRoot(fullSrc);
            string? dstRoot = Path.GetPathRoot(fullDst);

            if (!string.IsNullOrEmpty(srcRoot) && !string.IsNullOrEmpty(dstRoot) &&
                !string.Equals(srcRoot, dstRoot, StringComparison.OrdinalIgnoreCase))
            {
                string sameVolTmp = fullDst + ".xvol.tmp";
                try
                {
                    System.IO.File.Copy(fullSrc, sameVolTmp, overwrite: true);
                    System.IO.File.Move(sameVolTmp, fullDst, overwrite: true);
                    try { System.IO.File.Delete(fullSrc); } catch { }
                    return;
                }
                catch
                {
                    try { if (System.IO.File.Exists(sameVolTmp)) System.IO.File.Delete(sameVolTmp); } catch { }
                    throw;
                }
            }

            System.IO.File.Move(fullSrc, fullDst, overwrite: true);
        }
        public string ReadAllText(string path) => System.IO.File.ReadAllText(path);
        public void WriteAllText(string path, string content) => System.IO.File.WriteAllText(path, content);
        public IEnumerable<string> EnumerateFiles(string path, string searchPattern) => System.IO.Directory.EnumerateFiles(path, searchPattern);
    }

    /// <summary>Pending update record persisted in pending.json for atomic recovery.</summary>
    public sealed class PendingUpdateRecord
    {
        public long Sequence { get; set; }
        public string FromVersion { get; set; } = string.Empty;
        public string ToVersion { get; set; } = string.Empty;
        public string State { get; set; } = "applying";
        public long Started { get; set; }
        public string? Reason { get; set; }
        public string? TargetExePath { get; set; }
        public string? BackupPath { get; set; }
    }

    /// <summary>Outcome of an update apply attempt.</summary>
    public sealed class UpdateApplyResult
    {
        private UpdateApplyResult(bool ok, string message)
        {
            Ok = ok;
            Message = message;
        }

        public bool Ok { get; }
        public string Message { get; }

        public static UpdateApplyResult Success => new(true, string.Empty);
        public static UpdateApplyResult Failure(string message) => new(false, message);
    }

    /// <summary>
    /// Update installer implementing Fable 5.1 Ruling 3.5:
    /// - Executable backup to .prev and .old
    /// - Atomic replace
    /// - Launch verification with HEALTHY sentinel handshake
    /// - Rollback on timeout or process error
    /// - Crash-during-commit recovery
    /// </summary>
    public sealed class UpdateInstaller
    {
        private readonly IUpdateFileSystem _fileSystem;
        private readonly Action<string> _launch;

        public UpdateInstaller(IUpdateFileSystem fileSystem, Action<string> launch)
        {
            _fileSystem = fileSystem ?? throw new ArgumentNullException(nameof(fileSystem));
            _launch = launch ?? throw new ArgumentNullException(nameof(launch));
        }

        public UpdateApplyResult Apply(string exePath, string stagedPath)
        {
            if (string.IsNullOrWhiteSpace(exePath))
                throw new ArgumentException("The executable path must not be empty.", nameof(exePath));
            if (string.IsNullOrWhiteSpace(stagedPath))
                throw new ArgumentException("The staged update path must not be empty.", nameof(stagedPath));

            // Never touch the live exe when there is no payload to replace it with.
            if (!_fileSystem.FileExists(stagedPath))
                return UpdateApplyResult.Failure("The staged update file is missing.");

            var oldPath = exePath + ".old";
            var originalMoved = false;

            try
            {
                // A stale ".old" from a previous install would block the backup move.
                if (_fileSystem.FileExists(oldPath))
                    _fileSystem.DeleteFile(oldPath);

                _fileSystem.MoveFile(exePath, oldPath);
                originalMoved = true;

                _fileSystem.MoveFile(stagedPath, exePath);

                _launch(exePath);
                return UpdateApplyResult.Success;
            }
            catch (Exception ex)
            {
                var message = ex.Message;
                try
                {
                    if (originalMoved && _fileSystem.FileExists(oldPath))
                    {
                        if (_fileSystem.FileExists(exePath))
                            _fileSystem.DeleteFile(exePath);
                        _fileSystem.MoveFile(oldPath, exePath);
                    }
                }
                catch (Exception rollbackEx)
                {
                    message += $" The original executable could not be restored: {rollbackEx.Message}";
                }

                return UpdateApplyResult.Failure(message);
            }
        }

        public UpdateApplyResult ApplyWithHandshake(
            string exePath,
            string stagedPath,
            long sequence,
            string fromVersion,
            string toVersion,
            TimeSpan? handshakeTimeout = null)
        {
            if (string.IsNullOrWhiteSpace(exePath))
                throw new ArgumentException("The executable path must not be empty.", nameof(exePath));
            if (string.IsNullOrWhiteSpace(stagedPath))
                throw new ArgumentException("The staged update path must not be empty.", nameof(stagedPath));

            // Fail before any write or move (pending.json, HEALTHY, .prev) when the staged payload is gone.
            if (!_fileSystem.FileExists(stagedPath))
                return UpdateApplyResult.Failure("The staged update file is missing.");

            string? dir = Path.GetDirectoryName(exePath);
            string installDir = !string.IsNullOrEmpty(dir) ? dir : (Path.GetDirectoryName(Path.GetFullPath(exePath)) ?? string.Empty);
            string pendingPath = Path.Combine(installDir, "pending.json");
            string healthyPath = Path.Combine(installDir, "HEALTHY");
            string prevPath = exePath + ".prev";
            string oldPath = exePath + ".old";
            bool originalMoved = false;

            try
            {
                if (_fileSystem.FileExists(healthyPath))
                    _fileSystem.DeleteFile(healthyPath);

                if (_fileSystem.FileExists(prevPath))
                {
                    try { _fileSystem.DeleteFile(prevPath); }
                    catch { prevPath = exePath + "." + DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() + ".prev"; }
                }
                if (_fileSystem.FileExists(oldPath))
                {
                    try { _fileSystem.DeleteFile(oldPath); } catch { }
                }

                var pendingRecord = new PendingUpdateRecord
                {
                    Sequence = sequence,
                    FromVersion = fromVersion,
                    ToVersion = toVersion,
                    State = "applying",
                    Started = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
                    TargetExePath = exePath,
                    BackupPath = prevPath
                };
                _fileSystem.WriteAllText(pendingPath, JsonSerializer.Serialize(pendingRecord));

                _fileSystem.MoveFile(exePath, prevPath);
                originalMoved = true;

                _fileSystem.MoveFile(stagedPath, exePath);

                pendingRecord.State = "launching";
                _fileSystem.WriteAllText(pendingPath, JsonSerializer.Serialize(pendingRecord));

                _launch(exePath);

                var timeout = handshakeTimeout ?? TimeSpan.FromSeconds(30);
                var pollInterval = TimeSpan.FromMilliseconds(100);
                var sw = Stopwatch.StartNew();
                bool healthy = false;

                while (sw.Elapsed < timeout)
                {
                    if (_fileSystem.FileExists(healthyPath))
                    {
                        healthy = true;
                        break;
                    }
                    Thread.Sleep(pollInterval);
                }

                if (!healthy)
                {
                    throw new TimeoutException($"New relay instance failed to confirm health within {timeout.TotalSeconds}s.");
                }

                try
                {
                    if (_fileSystem.FileExists(prevPath))
                        _fileSystem.DeleteFile(prevPath);
                }
                catch
                {
                    // On Windows, the process image cannot be deleted while the running instance lives.
                    // Program.cs cleans up stale .prev files on next startup.
                }

                try
                {
                    if (_fileSystem.FileExists(pendingPath))
                        _fileSystem.DeleteFile(pendingPath);
                }
                catch { }

                try
                {
                    if (_fileSystem.FileExists(healthyPath))
                        _fileSystem.DeleteFile(healthyPath);
                }
                catch { }

                return UpdateApplyResult.Success;
            }
            catch (Exception ex)
            {
                var message = ex.Message;
                try
                {
                    if (originalMoved && _fileSystem.FileExists(prevPath))
                    {
                        if (_fileSystem.FileExists(exePath))
                        {
                            try
                            {
                                _fileSystem.DeleteFile(exePath);
                            }
                            catch
                            {
                                // On Windows, a hung child process locks DeleteFile on exePath,
                                // but renaming a running executable out of the way succeeds!
                                string quarantinePath = exePath + ".failed." + DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                                _fileSystem.MoveFile(exePath, quarantinePath);
                            }
                        }
                        _fileSystem.MoveFile(prevPath, exePath);

                        var rollbackRecord = new PendingUpdateRecord
                        {
                            Sequence = sequence,
                            FromVersion = fromVersion,
                            ToVersion = toVersion,
                            State = "rolled_back",
                            Started = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
                            Reason = message,
                            TargetExePath = exePath,
                            BackupPath = prevPath
                        };
                        _fileSystem.WriteAllText(pendingPath, JsonSerializer.Serialize(rollbackRecord));
                    }
                }
                catch (Exception rollbackEx)
                {
                    message += $" The original executable could not be restored: {rollbackEx.Message}";
                }

                return UpdateApplyResult.Failure(message);
            }
        }

        public static void RecoverPendingUpdate(string installDir, IUpdateFileSystem? fileSystem = null)
        {
            if (string.IsNullOrWhiteSpace(installDir)) return;
            var fs = fileSystem ?? new PhysicalUpdateFileSystem();
            string pendingPath = Path.Combine(installDir, "pending.json");
            string healthyPath = Path.Combine(installDir, "HEALTHY");

            if (!fs.FileExists(pendingPath)) return;

            try
            {
                var json = fs.ReadAllText(pendingPath);
                var pending = JsonSerializer.Deserialize<PendingUpdateRecord>(json, new JsonSerializerOptions { PropertyNameCaseInsensitive = true });
                if (pending == null) return;

                if ((string.Equals(pending.State, "applying", StringComparison.OrdinalIgnoreCase) || string.Equals(pending.State, "launching", StringComparison.OrdinalIgnoreCase)) && !fs.FileExists(healthyPath))
                {
                    if (!string.IsNullOrWhiteSpace(pending.BackupPath)
                        && !string.IsNullOrWhiteSpace(pending.TargetExePath)
                        && fs.FileExists(pending.BackupPath))
                    {
                        RestoreBackup(fs, pending.BackupPath, pending.TargetExePath);
                    }
                    else
                    {
                        foreach (var prevFile in fs.EnumerateFiles(installDir, "*.prev").ToList())
                        {
                            // Handle both "RedfurSync.exe.prev" and timestamped "RedfurSync.exe.1763570000000.prev"
                            string targetFile = StripPrevSuffix(prevFile);
                            RestoreBackup(fs, prevFile, targetFile);
                        }
                    }

                    pending.State = "recovered_rollback";
                    pending.Reason = "Crashed during previous update commit";
                    fs.WriteAllText(pendingPath, JsonSerializer.Serialize(pending));
                }
                else if (fs.FileExists(healthyPath))
                {
                    // New instance already confirmed HEALTHY before old instance finished cleanup;
                    // remove stale pending.json and HEALTHY sentinel so future boots stay clean.
                    try { fs.DeleteFile(pendingPath); } catch { }
                    try { fs.DeleteFile(healthyPath); } catch { }
                }
            }
            catch (Exception ex)
            {
                Console.WriteLine($"[Update Recovery Error] {ex.Message}");
            }
        }

        private static string StripPrevSuffix(string prevFile)
        {
            string withoutPrev = prevFile.Substring(0, prevFile.Length - ".prev".Length);
            int lastDot = withoutPrev.LastIndexOf('.');
            if (lastDot > 0)
            {
                var trailing = withoutPrev.AsSpan(lastDot + 1);
                if (trailing.Length >= 10 && trailing.Length <= 16)
                {
                    bool allDigits = true;
                    for (int i = 0; i < trailing.Length; i++)
                    {
                        if (!char.IsAsciiDigit(trailing[i])) { allDigits = false; break; }
                    }
                    if (allDigits)
                        return withoutPrev.Substring(0, lastDot);
                }
            }
            return withoutPrev;
        }

        private static void RestoreBackup(IUpdateFileSystem fs, string prevFile, string targetFile)
        {
            try
            {
                if (fs.FileExists(targetFile))
                {
                    try { fs.DeleteFile(targetFile); }
                    catch
                    {
                        string quarantinePath = targetFile + ".failed." + DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                        fs.MoveFile(targetFile, quarantinePath);
                    }
                }
                fs.MoveFile(prevFile, targetFile);
            }
            catch { }
        }

        public static string GetStagedMetaPath(string stagedPath) => stagedPath + ".meta.json";

        public static void WriteStagedUpdateMeta(string stagedPath, StagedUpdateMeta meta)
        {
            if (string.IsNullOrWhiteSpace(stagedPath) || meta == null) return;
            string metaPath = GetStagedMetaPath(stagedPath);
            string tmpPath = metaPath + ".tmp";
            try
            {
                File.WriteAllText(tmpPath, JsonSerializer.Serialize(meta));
                File.Move(tmpPath, metaPath, overwrite: true);
            }
            catch { }
            finally
            {
                try { if (File.Exists(tmpPath)) File.Delete(tmpPath); } catch { }
            }
        }

        public static void ClearStagedUpdate(string stagedPath)
        {
            if (string.IsNullOrWhiteSpace(stagedPath)) return;
            try { if (File.Exists(stagedPath)) File.Delete(stagedPath); } catch { }
            try
            {
                string metaPath = GetStagedMetaPath(stagedPath);
                if (File.Exists(metaPath)) File.Delete(metaPath);
            }
            catch { }
        }

        public static bool TryLoadValidStagedUpdate(
            string stagedPath,
            string currentVersion,
            IReadOnlyCollection<long>? quarantinedSequences,
            out StagedUpdateMeta? meta)
        {
            meta = null;
            if (string.IsNullOrWhiteSpace(stagedPath) || !File.Exists(stagedPath))
                return false;

            string metaPath = GetStagedMetaPath(stagedPath);
            if (!File.Exists(metaPath))
                return false;

            try
            {
                var parsed = JsonSerializer.Deserialize<StagedUpdateMeta>(
                    File.ReadAllText(metaPath),
                    new JsonSerializerOptions { PropertyNameCaseInsensitive = true });

                if (parsed == null
                    || string.IsNullOrWhiteSpace(parsed.Version)
                    || string.IsNullOrWhiteSpace(parsed.Sha256)
                    || parsed.Sha256.Length != 64)
                {
                    ClearStagedUpdate(stagedPath);
                    return false;
                }

                if (!RelayVersion.IsServerNewer(parsed.Version, currentVersion))
                {
                    ClearStagedUpdate(stagedPath);
                    return false;
                }

                if (parsed.Sequence > 0 && quarantinedSequences != null)
                {
                    foreach (var q in quarantinedSequences)
                    {
                        if (q == parsed.Sequence)
                        {
                            ClearStagedUpdate(stagedPath);
                            return false;
                        }
                    }
                }

                var fi = new FileInfo(stagedPath);
                if (!fi.Exists || fi.Length <= 0 || fi.Length > 500L * 1024 * 1024)
                {
                    ClearStagedUpdate(stagedPath);
                    return false;
                }
                if (parsed.SizeBytes > 0 && fi.Length != parsed.SizeBytes)
                {
                    ClearStagedUpdate(stagedPath);
                    return false;
                }

                byte[] expectedHash;
                try { expectedHash = Convert.FromHexString(parsed.Sha256); }
                catch
                {
                    ClearStagedUpdate(stagedPath);
                    return false;
                }

                byte[] actualHash;
                using (var stream = File.OpenRead(stagedPath))
                {
                    actualHash = SHA256.HashData(stream);
                }

                if (!CryptographicOperations.FixedTimeEquals(actualHash, expectedHash))
                {
                    ClearStagedUpdate(stagedPath);
                    return false;
                }

                meta = parsed;
                return true;
            }
            catch (IOException)
            {
                // Transient AV/file lock — keep staged update intact for next startup instead of destroying it
                return false;
            }
            catch (UnauthorizedAccessException)
            {
                return false;
            }
            catch
            {
                ClearStagedUpdate(stagedPath);
                return false;
            }
        }
    }
}
