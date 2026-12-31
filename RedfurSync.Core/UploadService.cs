using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace RedfurSync
{
    public enum UploadOutcome
    {
        Succeeded,
        RetryableError,
        PermanentError,
        Cancelled
    }

    public class UploadService : IDisposable
    {
        private const int MaxUpdateRedirects = 3;
        private const int MaxManifestBytes = 1024 * 1024;      // 1 MB
        private const int MaxRaffleManifestBytes = 2 * 1024 * 1024; // 2 MB
        private const int KioskIngestBatchSize = 400;
        private const int VacancyIngestBatchSize = 1000;
        private const int SalesIngestBatchSize = 500;
        private const int MaxAssistantPromptChars = 16000;

        private readonly HttpClient _syncHttp;
        private readonly HttpClient _updateHttp;
        private readonly AppConfig _config;

        public string? LastError { get; private set; }
        public long GzipThresholdBytes { get; set; } = 64 * 1024;

        public UploadService(AppConfig config)
            : this(config, new HttpClientHandler(), new HttpClientHandler { AllowAutoRedirect = false })
        {
        }

        public UploadService(AppConfig config, HttpMessageHandler syncHandler, HttpMessageHandler updateHandler)
        {
            _config = config ?? throw new ArgumentNullException(nameof(config));
            _syncHttp = new HttpClient(syncHandler ?? throw new ArgumentNullException(nameof(syncHandler)))
            {
                Timeout = TimeSpan.FromSeconds(600)
            };
            _updateHttp = new HttpClient(updateHandler ?? throw new ArgumentNullException(nameof(updateHandler)))
            {
                Timeout = TimeSpan.FromSeconds(600)
            };
        }

        /// <summary>
        /// Performs a GET for update resources while explicitly validating every redirect hop
        /// and the final URI against the trusted update origin.
        /// </summary>
        private async Task<HttpResponseMessage> SendTrustedUpdateGetAsync(
            string url,
            HttpCompletionOption completionOption,
            CancellationToken cancellationToken)
        {
            string currentUrl = url;
            for (int hop = 0; hop <= MaxUpdateRedirects; hop++)
            {
                if (!IsTrustedUpdateUri(currentUrl, _config.UpdateUrl))
                    throw new InvalidOperationException($"Update URI is not on a trusted HTTPS host: {currentUrl}");

                using var req = new HttpRequestMessage(HttpMethod.Get, currentUrl);
                var resp = await _updateHttp.SendAsync(req, completionOption, cancellationToken).ConfigureAwait(false);

                if ((int)resp.StatusCode is 301 or 302 or 303 or 307 or 308)
                {
                    var loc = resp.Headers.Location;
                    resp.Dispose();
                    if (loc == null)
                        throw new InvalidOperationException("Update server returned a redirect without a Location header.");

                    var resolved = loc.IsAbsoluteUri
                        ? loc
                        : new Uri(new Uri(currentUrl, UriKind.Absolute), loc);

                    if (!IsTrustedUpdateUri(resolved.AbsoluteUri, _config.UpdateUrl))
                        throw new InvalidOperationException($"Blocked untrusted update redirect to {resolved.Scheme}://{resolved.Host}.");

                    currentUrl = resolved.AbsoluteUri;
                    continue;
                }

                // Also verify final RequestUri in case an injected custom handler performed a redirect.
                var finalUri = resp.RequestMessage?.RequestUri?.AbsoluteUri;
                if (!string.IsNullOrWhiteSpace(finalUri) && !IsTrustedUpdateUri(finalUri, _config.UpdateUrl))
                {
                    resp.Dispose();
                    throw new InvalidOperationException($"Blocked untrusted final update host: {finalUri}");
                }

                return resp;
            }

            throw new InvalidOperationException("Update server exceeded the maximum redirect limit.");
        }

        private static async Task<byte[]> ReadBoundedBytesAsync(HttpContent content, int maxBytes, CancellationToken ct)
        {
            if (content.Headers.ContentLength is long cl && cl > maxBytes)
                throw new InvalidOperationException($"Response body ({cl:N0} bytes) exceeds maximum allowed size ({maxBytes:N0} bytes).");

            await using var stream = await content.ReadAsStreamAsync(ct).ConfigureAwait(false);
            using var ms = new MemoryStream();
            var buf = new byte[8192];
            int read;
            while ((read = await stream.ReadAsync(buf.AsMemory(0, buf.Length), ct).ConfigureAwait(false)) > 0)
            {
                if (ms.Length + read > maxBytes)
                    throw new InvalidOperationException($"Response body exceeded maximum allowed size ({maxBytes:N0} bytes).");
                ms.Write(buf, 0, read);
            }
            return ms.ToArray();
        }

        public async Task<UpdatePayload?> CheckForUpdateAsync(string currentVersion, CancellationToken cancellationToken = default)
        {
            try
            {
                LastError = null;
                if (!IsTrustedUpdateUri(_config.UpdateUrl, _config.UpdateUrl))
                {
                    LastError = "The update manifest URL is not a trusted HTTPS endpoint.";
                    return null;
                }

                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(10));
                using var response = await SendTrustedUpdateGetAsync(_config.UpdateUrl, HttpCompletionOption.ResponseHeadersRead, cts.Token).ConfigureAwait(false);

                if (!response.IsSuccessStatusCode)
                {
                    LastError = $"Update manifest returned HTTP {(int)response.StatusCode}.";
                    return null;
                }

                var manifestBytes = await ReadBoundedBytesAsync(response.Content, MaxManifestBytes, cts.Token).ConfigureAwait(false);

                // Require detached Ed25519 signature (.sig) — unsigned manifests are never trusted
                byte[]? sigBytes = null;
                try
                {
                    using var sigCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                    sigCts.CancelAfter(TimeSpan.FromSeconds(5));
                    using var sigResp = await SendTrustedUpdateGetAsync(_config.UpdateUrl + ".sig", HttpCompletionOption.ResponseHeadersRead, sigCts.Token).ConfigureAwait(false);
                    if (sigResp.IsSuccessStatusCode)
                    {
                        sigBytes = await ReadBoundedBytesAsync(sigResp.Content, 256, sigCts.Token).ConfigureAwait(false);
                    }
                }
                catch { }

                if (sigBytes == null || sigBytes.Length != 64)
                {
                    LastError = "Update manifest signature (.sig) is missing or invalid.";
                    Console.WriteLine($"[Update Error] ✖ {LastError}");
                    return null;
                }

                var (extraTrusted, revokedSnapshot, lastSeq) = _config.WithLock(cfg =>
                {
                    var extras = new List<byte[]>();
                    if (cfg.ExtraTrustedKeysB64 != null)
                    {
                        foreach (var keyB64 in cfg.ExtraTrustedKeysB64)
                        {
                            if (string.IsNullOrWhiteSpace(keyB64)) continue;
                            try
                            {
                                var decoded = Convert.FromBase64String(keyB64.Trim());
                                if (decoded.Length == 32) extras.Add(decoded);
                            }
                            catch { }
                        }
                    }
                    var revoked = cfg.RevokedKeyIds != null ? new List<string>(cfg.RevokedKeyIds) : new List<string>();
                    return (extras, revoked, cfg.LastVerifiedSequence);
                });

                var (ok, manifest, err) = UpdateTrustVerifier.VerifyAndParse(
                    manifestBytes,
                    sigBytes,
                    extraTrustedKeys: extraTrusted,
                    revokedKeyIds: revokedSnapshot,
                    lastVerifiedSequence: lastSeq);

                if (!ok || manifest == null)
                {
                    LastError = $"Manifest verification failed: {err}";
                    Console.WriteLine($"[Update Error] ✖ {LastError}");
                    return null;
                }

                bool configDirty = _config.WithLock(cfg =>
                {
                    bool dirty = false;
                    if (manifest.Sequence > cfg.LastVerifiedSequence)
                    {
                        cfg.LastVerifiedSequence = manifest.Sequence;
                        dirty = true;
                    }

                    cfg.RevokedKeyIds ??= new();
                    if (manifest.RevokedKeys != null)
                    {
                        foreach (var revId in manifest.RevokedKeys)
                        {
                            if (!string.IsNullOrWhiteSpace(revId) &&
                                !cfg.RevokedKeyIds.Contains(revId.Trim(), StringComparer.OrdinalIgnoreCase))
                            {
                                cfg.RevokedKeyIds.Add(revId.Trim().ToLowerInvariant());
                                dirty = true;
                            }
                        }
                    }

                    if (manifest.KeyRotation != null)
                    {
                        cfg.ExtraTrustedKeysB64 ??= new();
                        if (manifest.KeyRotation.Add != null)
                        {
                            foreach (var addB64 in manifest.KeyRotation.Add)
                            {
                                if (string.IsNullOrWhiteSpace(addB64)) continue;
                                try
                                {
                                    var raw = Convert.FromBase64String(addB64.Trim());
                                    string normB64 = Convert.ToBase64String(raw);
                                    if (raw.Length == 32 && !cfg.ExtraTrustedKeysB64.Contains(normB64, StringComparer.Ordinal))
                                    {
                                        cfg.ExtraTrustedKeysB64.Add(normB64);
                                        dirty = true;
                                    }
                                }
                                catch { }
                            }
                        }
                        if (manifest.KeyRotation.Revoke != null)
                        {
                            foreach (var revId in manifest.KeyRotation.Revoke)
                            {
                                if (!string.IsNullOrWhiteSpace(revId) &&
                                    !cfg.RevokedKeyIds.Contains(revId.Trim(), StringComparer.OrdinalIgnoreCase))
                                {
                                    cfg.RevokedKeyIds.Add(revId.Trim().ToLowerInvariant());
                                    dirty = true;
                                }
                            }
                        }
                    }

                    return dirty;
                });

                if (configDirty)
                {
                    if (!_config.Save())
                    {
                        Console.WriteLine("[Update Warning] Verified update sequence/key-rotation state could not be persisted to disk.");
                    }
                }

                bool isQuarantined = _config.WithLock(cfg =>
                    cfg.QuarantinedSequences != null && cfg.QuarantinedSequences.Contains(manifest.Sequence));
                if (isQuarantined)
                {
                    LastError = $"Update sequence {manifest.Sequence} is quarantined on this device.";
                    return null;
                }

                if (!string.IsNullOrWhiteSpace(manifest.MinUpdaterVersion) &&
                    RelayVersion.IsServerNewer(manifest.MinUpdaterVersion, currentVersion))
                {
                    LastError = $"Manual update required: release v{manifest.Version} requires updater v{manifest.MinUpdaterVersion} or newer (running v{currentVersion}).";
                    Console.WriteLine($"[Update Error] ✖ {LastError}");
                    return null;
                }

                if (RelayVersion.IsServerNewer(manifest.Version, currentVersion))
                {
                    var primaryArtifact = manifest.Files.FirstOrDefault(f => f.Path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
                                       ?? manifest.Files.FirstOrDefault();
                    if (primaryArtifact != null)
                    {
                        var payload = new UpdatePayload
                        {
                            Version = manifest.Version,
                            Sequence = manifest.Sequence,
                            DownloadUrl = primaryArtifact.Url,
                            SizeBytes = primaryArtifact.Size,
                            Sha256 = primaryArtifact.Sha256,
                            Changelog = !string.IsNullOrWhiteSpace(manifest.Changelog) ? manifest.Changelog : $"Fissal Relay v{manifest.Version} (Sequence {manifest.Sequence})"
                        };
                        if (IsValidUpdatePayload(payload))
                            return payload;
                    }
                }
                return null;
            }
            catch (Exception ex)
            {
                LastError = $"Update check failed: {ex.Message}";
                Console.WriteLine($"[Update Error] ✖ Error: {ex.Message}");
            }
            return null;
        }

        public Task<bool> DownloadUpdateAsync(UploadJob job)
            => DownloadUpdateAsync(job, CancellationToken.None);

        public async Task<bool> DownloadUpdateAsync(UploadJob job, CancellationToken shutdownToken)
        {
            bool wroteFile = false;
            try
            {
                LastError = null;
                if (!IsTrustedUpdateUri(job.DownloadUrl, _config.UpdateUrl) || !IsValidSha256(job.UpdateSha256))
                    throw new InvalidOperationException("Update manifest did not provide a trusted HTTPS download and SHA-256 hash.");

                using var response = await SendTrustedUpdateGetAsync(job.DownloadUrl, HttpCompletionOption.ResponseHeadersRead, job.Cts.Token).ConfigureAwait(false);
                response.EnsureSuccessStatusCode();

                long? contentLength = response.Content.Headers.ContentLength;
                if (contentLength.HasValue && (contentLength.Value <= 0 || contentLength.Value > 500L * 1024 * 1024))
                    throw new InvalidOperationException("Update size is outside the allowed limit.");
                if (contentLength.HasValue && contentLength.Value != job.FileSizeBytes)
                    throw new InvalidOperationException("Update size did not match the update manifest.");

                long progressTotal = contentLength ?? job.FileSizeBytes;

                await using var contentStream = await response.Content.ReadAsStreamAsync(job.Cts.Token).ConfigureAwait(false);
                await using (var fileStream = new FileStream(job.FilePath, FileMode.Create, FileAccess.Write, FileShare.None, 65536, useAsync: true))
                {
                    wroteFile = true;
                    var buffer = new byte[65536];
                    long totalRead = 0;
                    long bytesSinceReport = 0;
                    var progressSw = Stopwatch.StartNew();
                    using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                    int bytesRead;

                    while ((bytesRead = await contentStream.ReadAsync(buffer.AsMemory(0, buffer.Length), job.Cts.Token).ConfigureAwait(false)) != 0)
                    {
                        await fileStream.WriteAsync(buffer.AsMemory(0, bytesRead), job.Cts.Token).ConfigureAwait(false);
                        hasher.AppendData(buffer, 0, bytesRead);
                        totalRead += bytesRead;
                        bytesSinceReport += bytesRead;

                        if (totalRead > 500L * 1024 * 1024)
                            throw new InvalidOperationException("Update exceeds the allowed size.");

                        if (progressTotal > 0 && (bytesSinceReport >= 65536 || progressSw.ElapsedMilliseconds >= 16 || totalRead >= progressTotal))
                        {
                            job.Progress = Math.Clamp((float)totalRead / progressTotal, 0f, 1f);
                            bytesSinceReport = 0;
                            progressSw.Restart();
                        }
                    }

                    if (totalRead != job.FileSizeBytes)
                        throw new InvalidOperationException("Downloaded update size did not match the update manifest.");

                    var actualHash = Convert.ToHexString(hasher.GetHashAndReset());
                    if (!CryptographicOperations.FixedTimeEquals(
                        Convert.FromHexString(actualHash), Convert.FromHexString(job.UpdateSha256)))
                    {
                        throw new InvalidOperationException("Downloaded update hash did not match the update manifest.");
                    }
                }

                job.Progress = 1f;
                if (!string.IsNullOrWhiteSpace(job.UpdateVersion) && !string.IsNullOrWhiteSpace(job.FilePath))
                {
                    long seq = job.UpdateSequence > 0 ? job.UpdateSequence : _config.WithLock(c => c.LastVerifiedSequence);
                    UpdateInstaller.WriteStagedUpdateMeta(job.FilePath, new StagedUpdateMeta
                    {
                        Version = job.UpdateVersion,
                        Sequence = seq,
                        Sha256 = job.UpdateSha256,
                        SizeBytes = job.FileSizeBytes,
                        DownloadedAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds()
                    });
                }
                await ReportEventAsync("update_available", targetVersion: job.UpdateVersion, bytes: job.FileSizeBytes, detail: "staged_ready", cancellationToken: shutdownToken).ConfigureAwait(false);
                return true;
            }
            catch (Exception ex)
            {
                if (wroteFile && !string.IsNullOrWhiteSpace(job.FilePath))
                {
                    UpdateInstaller.ClearStagedUpdate(job.FilePath);
                }
                LastError = job.ErrorMessage = $"Download failed: {ex.Message}";
                return false;
            }
        }

        public async Task<(bool ok, string message)> PingAsync(CancellationToken cancellationToken = default)
        {
            try
            {
                bool hasToken = !string.IsNullOrWhiteSpace(_config.DeviceToken);
                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(8));
                using var request = CreateSyncRequest(HttpMethod.Get, BuildHealthUri());
                using var response = await _syncHttp.SendAsync(request, cts.Token).ConfigureAwait(false);

                if (response.StatusCode == HttpStatusCode.Unauthorized)
                    return (false, "Server reached but device token was rejected (401)");

                if (response.StatusCode == HttpStatusCode.Forbidden)
                    return (false, "Server reached but this client is not allowed (403)");

                if (!response.IsSuccessStatusCode)
                    return (false, $"Relay service is unhealthy: {(int)response.StatusCode} {response.ReasonPhrase}");

                var body = await response.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false);
                if (string.IsNullOrWhiteSpace(body))
                    return (false, "Relay service returned an empty health response.");

                try
                {
                    using var doc = JsonDocument.Parse(body);
                    if (doc.RootElement.ValueKind != JsonValueKind.Object)
                        return (false, "Relay service returned an unexpected JSON payload.");

                    bool hasOkTrue = doc.RootElement.TryGetProperty("ok", out var okProp)
                        && okProp.ValueKind == JsonValueKind.True;
                    if (hasToken)
                    {
                        if (!hasOkTrue)
                            return (false, "Relay health payload did not confirm ok: true.");
                    }
                    else
                    {
                        bool hasClientVersion = doc.RootElement.TryGetProperty("clientVersion", out var verProp)
                            && verProp.ValueKind == JsonValueKind.String
                            && !string.IsNullOrWhiteSpace(verProp.GetString());
                        if (!hasOkTrue && !hasClientVersion)
                            return (false, "Relay download probe did not return valid relay metadata.");
                    }
                }
                catch (JsonException)
                {
                    return (false, "Server returned non-JSON content (possible proxy/HTML fallback).");
                }

                return (true, "Connected — relay service is healthy");
            }
            catch (OperationCanceledException)
            {
                return (false, "Connection timed out — server did not respond in 8 s");
            }
            catch (HttpRequestException ex)
            {
                return (false, $"Cannot reach server: {ex.Message}");
            }
            catch (Exception ex)
            {
                return (false, ex.Message);
            }
        }

        private Uri BuildHealthUri() => !string.IsNullOrWhiteSpace(_config.DeviceToken)
            ? BuildRelayUri("/health")
            : BuildRelayUri("/download");

        public async Task<(bool ok, string message)> EnrollAnonymousAsync(CancellationToken cancellationToken = default)
        {
            if (!string.IsNullOrWhiteSpace(_config.DeviceToken))
                return (true, _config.IsAnonymousToken ? "Anonymous mode active" : "Already paired");

            try
            {
                var (displayName, installId) = _config.WithLock(cfg =>
                {
                    if (string.IsNullOrWhiteSpace(cfg.InstallId))
                        cfg.InstallId = Guid.NewGuid().ToString("N");
                    return (cfg.DisplayName, cfg.InstallId);
                });

                var initialDeviceName = NormalizeLabel(displayName, allowReserved: false);
                if (string.IsNullOrWhiteSpace(initialDeviceName) || initialDeviceName.Equals("Redfur Trader", StringComparison.OrdinalIgnoreCase))
                    initialDeviceName = "AnonRelay";

                var payload = JsonSerializer.Serialize(new { deviceName = initialDeviceName, installId });
                using var request = new HttpRequestMessage(HttpMethod.Post, BuildRelayUri("/pair/anonymous"))
                {
                    Content = new StringContent(payload, Encoding.UTF8, "application/json"),
                };
                request.Headers.TryAddWithoutValidation("X-Relay-Version", RelayVersion.Current);
                request.Headers.TryAddWithoutValidation("X-Relay-Platform", "windows-x64");

                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(10));
                using var response = await _syncHttp.SendAsync(request, cts.Token).ConfigureAwait(false);
                if (!response.IsSuccessStatusCode)
                    return (false, $"Anonymous enrollment unavailable ({(int)response.StatusCode})");

                using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false));
                if (!json.RootElement.TryGetProperty("token", out var token) || string.IsNullOrWhiteSpace(token.GetString()))
                    return (false, "Anonymous enrollment response did not include a device token.");

                string newToken = token.GetString()!.Trim();
                string prevToken = string.Empty;
                _config.WithLock(cfg =>
                {
                    prevToken = cfg.DeviceToken;
                    cfg.DeviceToken = newToken;
                });
                if (!_config.Save())
                {
                    _config.WithLock(cfg => cfg.DeviceToken = prevToken);
                    return (false, "Anonymous token received, but saving configuration failed.");
                }
                return (true, "Anonymous sync mode active (guild bank only)");
            }
            catch (Exception ex)
            {
                return (false, $"Anonymous enrollment failed: {ex.Message}");
            }
        }

        // Pairing uses DisplayName (or fallback) as initial label; post-pair renames flow via PATCH /api/relay/v1/devices/{id}.
        public async Task<(bool ok, string message)> PairAsync(CancellationToken cancellationToken = default)
        {
            var (rawCode, existingToken, isAnon, displayName, installId) = _config.WithLock(cfg =>
                (cfg.PairingCode, cfg.DeviceToken, cfg.IsAnonymousToken, cfg.DisplayName, cfg.InstallId));

            var cleanCode = (rawCode ?? string.Empty).Replace(" ", "").Replace("-", "").Trim();
            if (string.IsNullOrWhiteSpace(cleanCode))
            {
                if (!string.IsNullOrWhiteSpace(existingToken))
                    return (true, isAnon ? "Anonymous sync mode active" : "Already paired");
                return (false, "A pairing code is required.");
            }

            try
            {
                var initialDeviceName = NormalizeLabel(displayName);
                if (string.IsNullOrWhiteSpace(initialDeviceName) || initialDeviceName.Equals("Redfur Trader", StringComparison.OrdinalIgnoreCase))
                    initialDeviceName = "Fissal Relay";

                var payload = JsonSerializer.Serialize(new
                {
                    code = cleanCode,
                    deviceName = initialDeviceName,
                    installId
                });
                using var request = new HttpRequestMessage(HttpMethod.Post, BuildRelayUri("/pair"))
                {
                    Content = new StringContent(payload, Encoding.UTF8, "application/json"),
                };
                if (isAnon && !string.IsNullOrWhiteSpace(existingToken))
                {
                    request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", existingToken.Trim());
                }

                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(15));
                using var response = await _syncHttp.SendAsync(request, cts.Token).ConfigureAwait(false);
                if (!response.IsSuccessStatusCode)
                {
                    string errDetail = "Pairing code was rejected or expired.";
                    try
                    {
                        using var errDoc = JsonDocument.Parse(await response.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false));
                        if (errDoc.RootElement.TryGetProperty("error", out var errProp) && !string.IsNullOrWhiteSpace(errProp.GetString()))
                            errDetail = errProp.GetString()!;
                    }
                    catch { }
                    if (!string.IsNullOrWhiteSpace(existingToken))
                    {
                        _config.WithLock(cfg => cfg.PairingCode = string.Empty);
                        if (!_config.Save())
                            Console.WriteLine("[RedfurSync] Warning: Failed to clear rejected pairing code from config.json.");
                    }
                    return (false, errDetail);
                }

                using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false));
                if (!json.RootElement.TryGetProperty("token", out var token) || string.IsNullOrWhiteSpace(token.GetString()))
                    return (false, "Pairing response did not include a device token.");

                string newToken = token.GetString()!.Trim();
                Dictionary<string, string>? prevHashes = null;
                _config.WithLock(cfg =>
                {
                    prevHashes = new Dictionary<string, string>(cfg.SyncedFileHashes, StringComparer.OrdinalIgnoreCase);
                    cfg.DeviceToken = newToken;
                    cfg.PairingCode = string.Empty;
                    cfg.SyncedFileHashes.Clear();
                });
                if (!_config.Save())
                {
                    _config.WithLock(cfg =>
                    {
                        cfg.DeviceToken = existingToken;
                        if (prevHashes != null)
                        {
                            cfg.SyncedFileHashes.Clear();
                            foreach (var kv in prevHashes) cfg.SyncedFileHashes[kv.Key] = kv.Value;
                        }
                    });
                    return (false, "Device paired on server, but saving configuration to disk failed.");
                }
                return (true, "Device paired successfully with the Redfur Lattice");
            }
            catch (OperationCanceledException)
            {
                return (false, "Pairing timed out — server did not respond in 15 s.");
            }
            catch (Exception ex)
            {
                return (false, $"Pairing failed: {ex.Message}");
            }
        }

        public async Task<(bool ok, string message, string model)> AskFissalAsync(string prompt, CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(_config.DeviceToken) || _config.IsAnonymousToken)
                return (false, "Pair Fissal Relay with a 6-digit Discord code before using the assistant.", string.Empty);
            if (string.IsNullOrWhiteSpace(prompt) || prompt.Trim().Length > MaxAssistantPromptChars)
                return (false, "The assistant request is too large. Clear the chat and try a shorter question.", string.Empty);

            try
            {
                var payload = JsonSerializer.Serialize(new { prompt = prompt.Trim() });
                using var request = CreateSyncRequest(HttpMethod.Post, BuildRelayUri("/assistant"),
                    new StringContent(payload, Encoding.UTF8, "application/json"));
                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(90));
                using var response = await _syncHttp.SendAsync(request, cts.Token).ConfigureAwait(false);
                var json = await response.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false);
                using var document = JsonDocument.Parse(string.IsNullOrWhiteSpace(json) ? "{}" : json);
                if (!response.IsSuccessStatusCode)
                {
                    var error = document.RootElement.TryGetProperty("error", out var errorValue)
                        ? errorValue.GetString()
                        : null;
                    return (false, error ?? $"Fissal returned HTTP {(int)response.StatusCode}.", string.Empty);
                }
                var text = document.RootElement.TryGetProperty("text", out var textValue) ? textValue.GetString() : null;
                var model = document.RootElement.TryGetProperty("model", out var modelValue) ? modelValue.GetString() : null;
                return string.IsNullOrWhiteSpace(text)
                    ? (false, "Fissal returned an empty response.", string.Empty)
                    : (true, text, model ?? string.Empty);
            }
            catch (OperationCanceledException)
            {
                return (false, cancellationToken.IsCancellationRequested
                    ? "Request cancelled."
                    : "Fissal did not answer before the request timed out.", string.Empty);
            }
            catch (Exception ex)
            {
                return (false, $"Could not reach Fissal: {ex.Message}", string.Empty);
            }
        }

        public async Task<(bool ok, string message, string model)> AskFissalStreamAsync(
            string prompt,
            Action<string>? onChunk = null,
            CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(_config.DeviceToken) || _config.IsAnonymousToken)
                return (false, "Pair Fissal Relay with a 6-digit Discord code before using the assistant.", string.Empty);
            if (string.IsNullOrWhiteSpace(prompt) || prompt.Trim().Length > MaxAssistantPromptChars)
                return (false, "The assistant request is too large. Clear the chat and try a shorter question.", string.Empty);

            try
            {
                var payload = JsonSerializer.Serialize(new { prompt = prompt.Trim(), stream = true });
                using var request = CreateSyncRequest(HttpMethod.Post, BuildRelayUri("/assistant?stream=true"),
                    new StringContent(payload, Encoding.UTF8, "application/json"));
                request.Headers.Accept.Clear();
                request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("text/event-stream"));

                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(90));

                using var response = await _syncHttp.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cts.Token).ConfigureAwait(false);

                var contentType = response.Content.Headers.ContentType?.MediaType ?? string.Empty;
                if (!contentType.Contains("event-stream", StringComparison.OrdinalIgnoreCase))
                {
                    var json = await response.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false);
                    using var document = JsonDocument.Parse(string.IsNullOrWhiteSpace(json) ? "{}" : json);
                    if (!response.IsSuccessStatusCode)
                    {
                        var error = document.RootElement.TryGetProperty("error", out var errorValue) ? errorValue.GetString() : null;
                        return (false, error ?? $"Fissal returned HTTP {(int)response.StatusCode}.", string.Empty);
                    }
                    var text = document.RootElement.TryGetProperty("text", out var textValue) ? textValue.GetString() : null;
                    var model = document.RootElement.TryGetProperty("model", out var modelValue) ? modelValue.GetString() : null;
                    if (!string.IsNullOrWhiteSpace(text)) onChunk?.Invoke(text);
                    return string.IsNullOrWhiteSpace(text)
                        ? (false, "Fissal returned an empty response.", string.Empty)
                        : (true, text, model ?? string.Empty);
                }

                if (!response.IsSuccessStatusCode)
                {
                    return (false, $"Fissal returned HTTP {(int)response.StatusCode}.", string.Empty);
                }

                using var stream = await response.Content.ReadAsStreamAsync(cts.Token).ConfigureAwait(false);
                using var reader = new StreamReader(stream, Encoding.UTF8);

                var accumulated = new StringBuilder();
                string modelName = string.Empty;

                while (!cts.Token.IsCancellationRequested)
                {
                    var line = await reader.ReadLineAsync(cts.Token).ConfigureAwait(false);
                    if (line == null) break;
                    if (string.IsNullOrWhiteSpace(line)) continue;
                    if (line.StartsWith("data: ", StringComparison.Ordinal))
                    {
                        var json = line.Substring(6).Trim();
                        try
                        {
                            using var doc = JsonDocument.Parse(json);
                            if (doc.RootElement.TryGetProperty("error", out var errVal))
                            {
                                return (false, errVal.GetString() ?? "Communication interrupted.", modelName);
                            }
                            if (doc.RootElement.TryGetProperty("chunk", out var chunkVal))
                            {
                                var piece = chunkVal.GetString();
                                if (!string.IsNullOrEmpty(piece))
                                {
                                    accumulated.Append(piece);
                                    onChunk?.Invoke(piece);
                                }
                            }
                            if (doc.RootElement.TryGetProperty("done", out var doneVal) && doneVal.GetBoolean())
                            {
                                if (doc.RootElement.TryGetProperty("model", out var mVal)) modelName = mVal.GetString() ?? modelName;
                                if (doc.RootElement.TryGetProperty("text", out var fullVal))
                                {
                                    var full = fullVal.GetString();
                                    if (!string.IsNullOrEmpty(full) && accumulated.Length == 0) accumulated.Append(full);
                                }
                                break;
                            }
                        }
                        catch { }
                    }
                }

                string finalMessage = accumulated.ToString().Trim();
                return string.IsNullOrWhiteSpace(finalMessage)
                    ? (false, "Fissal returned an empty response.", modelName)
                    : (true, finalMessage, modelName);
            }
            catch (OperationCanceledException)
            {
                return (false, cancellationToken.IsCancellationRequested
                    ? "Request cancelled."
                    : "Fissal did not answer before the request timed out.", string.Empty);
            }
            catch (Exception ex)
            {
                return (false, $"Could not reach Fissal: {ex.Message}", string.Empty);
            }
        }

        private static readonly HashSet<string> ReservedDeviceLabels = new(StringComparer.OrdinalIgnoreCase)
        {
            "echo",
            "echotiger",
            "echotiger1",
            "admin",
            "fissal",
            "system",
            "echo workstation"
        };

        public static bool IsReservedLabel(string? raw)
        {
            var v = (raw ?? "").Trim();
            if (v.StartsWith("@")) v = v.Substring(1).Trim();
            return !string.IsNullOrEmpty(v) && ReservedDeviceLabels.Contains(v);
        }

        public static string? NormalizeLabel(string raw, bool allowReserved = true)
        {
            var v = (raw ?? "").Trim();
            if (v.StartsWith("@")) v = v.Substring(1);
            if (v.Length > 32) v = v.Substring(0, 32);
            if (string.IsNullOrWhiteSpace(v)) return null;
            foreach (var ch in v)
                if (!(char.IsLetterOrDigit(ch) || ch == '.' || ch == '-' || ch == '_' || ch == '@' || ch == ' '))
                    return null;
            if (!allowReserved && ReservedDeviceLabels.Contains(v.Trim()))
                return null;
            return v;
        }

        public async Task<(bool ok, string message)> UpdateDeviceLabelAsync(string label, CancellationToken cancellationToken = default)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(_config.DeviceToken)) return (false, "Not paired");
                var normalized = NormalizeLabel(label);
                if (normalized == null) return (false, "Invalid displayName");

                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(15));

                using var healthReq = CreateSyncRequest(HttpMethod.Get, BuildRelayUri("/health"));
                using var healthResp = await _syncHttp.SendAsync(healthReq, cts.Token).ConfigureAwait(false);
                if (!healthResp.IsSuccessStatusCode) return (false, $"Could not resolve device ({(int)healthResp.StatusCode})");

                using var healthDoc = JsonDocument.Parse(await healthResp.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false));
                if (!healthDoc.RootElement.TryGetProperty("device", out var deviceEl)
                    || !deviceEl.TryGetProperty("id", out var idEl)
                    || !idEl.TryGetInt32(out var deviceId))
                {
                    return (false, "Device id not available");
                }

                var payload = JsonSerializer.Serialize(new { displayName = normalized });
                using var patchReq = CreateSyncRequest(new HttpMethod("PATCH"), BuildRelayUri($"/devices/{deviceId}"),
                    new StringContent(payload, Encoding.UTF8, "application/json"));
                using var patchResp = await _syncHttp.SendAsync(patchReq, cts.Token).ConfigureAwait(false);
                if (!patchResp.IsSuccessStatusCode)
                {
                    var body = await patchResp.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false);
                    return (false, string.IsNullOrWhiteSpace(body) ? $"PATCH {(int)patchResp.StatusCode}" : SanitizeHttpErrorBody(body));
                }
                return (true, normalized);
            }
            catch (OperationCanceledException)
            {
                return (false, "Device label update timed out.");
            }
            catch (Exception ex) { return (false, ex.Message); }
        }

        public async Task<HashSet<string>?> GetMissingSaleIdsAsync(
            IReadOnlyList<string> saleIds,
            CancellationToken cancellationToken,
            string endpointPath = "/mm/known")
        {
            if (string.IsNullOrWhiteSpace(_config.DeviceToken)) return null;
            var missing = new HashSet<string>(StringComparer.Ordinal);
            try
            {
                for (int offset = 0; offset < saleIds.Count; offset += 400)
                {
                    using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                    cts.CancelAfter(TimeSpan.FromSeconds(20));

                    var count = Math.Min(400, saleIds.Count - offset);
                    var batch = saleIds.Skip(offset).Take(count).ToArray();
                    var payload = JsonSerializer.Serialize(new { saleIds = batch });
                    using var request = CreateSyncRequest(HttpMethod.Post, BuildRelayUri(endpointPath),
                        new StringContent(payload, Encoding.UTF8, "application/json"));
                    using var response = await _syncHttp.SendAsync(request, cts.Token).ConfigureAwait(false);
                    if (!response.IsSuccessStatusCode) return null;
                    using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(cts.Token).ConfigureAwait(false));
                    if (!document.RootElement.TryGetProperty("missingSaleIds", out var values)
                        || values.ValueKind != JsonValueKind.Array)
                        return null;
                    foreach (var value in values.EnumerateArray())
                    {
                        var saleId = value.GetString();
                        if (!string.IsNullOrWhiteSpace(saleId)) missing.Add(saleId);
                    }
                }
                return missing;
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
            {
                throw;
            }
            catch
            {
                return null;
            }
        }

        public async Task<bool> UploadSalesBatchAsync(
            IReadOnlyList<FissalSaleRecord> sales,
            CancellationToken cancellationToken)
        {
            if (string.IsNullOrWhiteSpace(_config.DeviceToken) || sales == null || sales.Count == 0)
                return false;
            try
            {
                bool allOk = true;
                for (int offset = 0; offset < sales.Count; offset += SalesIngestBatchSize)
                {
                    var batch = sales.Skip(offset).Take(SalesIngestBatchSize).ToList();
                    var payload = JsonSerializer.Serialize(new { sales = batch });
                    using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                    cts.CancelAfter(TimeSpan.FromSeconds(30));

                    using var request = CreateSyncRequest(HttpMethod.Post, BuildRelayUri("/sales/ingest"),
                        new StringContent(payload, Encoding.UTF8, "application/json"));
                    using var response = await _syncHttp.SendAsync(request, cts.Token).ConfigureAwait(false);
                    if (!response.IsSuccessStatusCode) allOk = false;
                }
                return allOk;
            }
            catch
            {
                return false;
            }
        }

        public async Task<bool> UploadKioskObservationsAsync(
            IReadOnlyList<KioskObservation> kiosks,
            CancellationToken cancellationToken,
            IReadOnlyDictionary<int, string>? knownTradingGuilds = null,
            IReadOnlyList<PostFlipVacancyRecord>? postFlipVacancies = null)
        {
            if (string.IsNullOrWhiteSpace(_config.DeviceToken) || kiosks == null || kiosks.Count == 0) return false;
            try
            {
                // Deduplicate by trader (keeping newest observation) and batch <= 400 per request (server limit is 1000)
                var deduped = kiosks
                    .GroupBy(k => k.Trader, StringComparer.OrdinalIgnoreCase)
                    .Select(g => g.OrderByDescending(x => x.Timestamp).First())
                    .ToList();

                var vacancyChunks = new List<List<PostFlipVacancyRecord>>();
                if (postFlipVacancies is { Count: > 0 })
                {
                    for (int vOffset = 0; vOffset < postFlipVacancies.Count; vOffset += VacancyIngestBatchSize)
                    {
                        vacancyChunks.Add(postFlipVacancies.Skip(vOffset).Take(VacancyIngestBatchSize).ToList());
                    }
                }

                var kioskBatches = new List<List<KioskObservation>>();
                for (int offset = 0; offset < deduped.Count; offset += KioskIngestBatchSize)
                {
                    kioskBatches.Add(deduped.Skip(offset).Take(KioskIngestBatchSize).ToList());
                }

                int totalBatches = Math.Max(kioskBatches.Count, vacancyChunks.Count);
                var anchorKiosk = deduped.Take(1).ToList();

                bool allOk = true;
                for (int batchIdx = 0; batchIdx < totalBatches; batchIdx++)
                {
                    var batch = batchIdx < kioskBatches.Count ? kioskBatches[batchIdx] : anchorKiosk;
                    bool includeKnownGuilds = batchIdx == 0 && knownTradingGuilds is { Count: > 0 };
                    var vacChunk = batchIdx < vacancyChunks.Count ? vacancyChunks[batchIdx] : null;
                    bool includeVacancies = vacChunk is { Count: > 0 };
                    string payload;
                    if (includeKnownGuilds && includeVacancies)
                        payload = JsonSerializer.Serialize(new { kiosks = batch, knownTradingGuilds, postFlipVacancies = vacChunk });
                    else if (includeKnownGuilds)
                        payload = JsonSerializer.Serialize(new { kiosks = batch, knownTradingGuilds });
                    else if (includeVacancies)
                        payload = JsonSerializer.Serialize(new { kiosks = batch, postFlipVacancies = vacChunk });
                    else
                        payload = JsonSerializer.Serialize(new { kiosks = batch });

                    using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                    cts.CancelAfter(TimeSpan.FromSeconds(20));

                    using var request = CreateSyncRequest(HttpMethod.Post, BuildRelayUri("/kiosks/ingest"),
                        new StringContent(payload, Encoding.UTF8, "application/json"));
                    using var response = await _syncHttp.SendAsync(request, cts.Token).ConfigureAwait(false);
                    if (!response.IsSuccessStatusCode) allOk = false;
                }
                return allOk;
            }
            catch
            {
                return false;
            }
        }

        private Uri BuildUploadUri() => BuildRelayUri("/files");

        private Uri BuildRelayUri(string suffix)
        {
            if (!Uri.TryCreate(_config.ServerUrl, UriKind.Absolute, out var endpoint))
                throw new InvalidOperationException("The configured server URL is invalid.");
            var scheme = endpoint.Scheme;
            int port = endpoint.IsDefaultPort ? -1 : endpoint.Port;
            if (scheme.Equals(Uri.UriSchemeHttp, StringComparison.OrdinalIgnoreCase) && endpoint.Host.EndsWith("ech-o.net", StringComparison.OrdinalIgnoreCase))
            {
                scheme = Uri.UriSchemeHttps;
                if (port == 80) port = -1;
            }
            return new UriBuilder(scheme, endpoint.Host, port, $"/api/relay/v1{suffix}").Uri;
        }

        private HttpRequestMessage CreateSyncRequest(HttpMethod method, Uri uri, HttpContent? content = null)
        {
            var request = new HttpRequestMessage(method, uri) { Content = content };
            request.Headers.Add("X-Relay-Version", CurrentVersion);
            request.Headers.Add("X-Relay-Platform", "windows-x64");
            if (!string.IsNullOrWhiteSpace(_config.DeviceToken))
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _config.DeviceToken.Trim());
            return request;
        }

        private static string CurrentVersion => RelayVersion.Current;

        public Task ReportVerifiedUpdateAsync(string targetVersion, string detail = "verified_boot", CancellationToken cancellationToken = default)
        {
            return ReportEventAsync("updated", targetVersion: targetVersion, detail: detail, cancellationToken: cancellationToken);
        }

        private async Task ReportEventAsync(string type, string? targetVersion = null, string? filename = null,
            long? bytes = null, long? durationMs = null, string? detail = null, CancellationToken cancellationToken = default)
        {
            if (string.IsNullOrWhiteSpace(_config.DeviceToken) || cancellationToken.IsCancellationRequested) return;
            try
            {
                string? scrubbedDetail = detail == null ? null : ScrubLocalPaths(detail);
                using var body = new StringContent(JsonSerializer.Serialize(new
                {
                    type,
                    clientVersion = CurrentVersion,
                    targetVersion,
                    filename,
                    bytes,
                    durationMs,
                    detail = scrubbedDetail
                }), Encoding.UTF8, "application/json");
                using var request = CreateSyncRequest(HttpMethod.Post, BuildRelayUri("/events"), body);
                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(5));
                using var response = await _syncHttp.SendAsync(request, cts.Token).ConfigureAwait(false);
            }
            catch
            {
            }
        }

        internal static string ScrubLocalPaths(string? input)
        {
            if (string.IsNullOrWhiteSpace(input)) return string.Empty;
            string s = input;
            // Scrub Windows drive paths (e.g. C:\Users\Echo\My Folder\FissalRelay.lua) and UNC paths (\\nas01\Echo Private Share\...)
            // Supports spaces inside directory segments and filenames before an extension, while stopping cleanly
            // before trailing English diagnostic prose (e.g. "...\FissalRelay.lua because it is being used...") or punctuation.
            const string segmentTail = @"(?:(?:[^\r\n\\/'""<>|*?:;,]+\\(?!\\))*(?:[^\r\n\\/'""<>|*?:;,]*?(?:\.[A-Za-z0-9]{1,8})+(?=$|[\s'""<>|*?:;,)\]])|[^\s\r\n\\/'""<>|*?:;,]+)?)";
            s = Regex.Replace(s, @"[A-Za-z]:\\" + segmentTail, "[redacted-path]");
            s = Regex.Replace(s, @"\\\\[^\s\\/\r\n'""<>|*?:;,]+(?:\\" + segmentTail + @")?", "[redacted-path]");
            // Scrub Unix home paths (e.g. /home/echo/... or /Users/echo/...)
            s = Regex.Replace(s, @"/(?:home|Users)/[^\s\r\n'""<>|*?:;,]+", "[redacted-path]");
            var userName = Environment.UserName;
            if (!string.IsNullOrWhiteSpace(userName) && userName.Length >= 3)
            {
                s = Regex.Replace(s, @"\b" + Regex.Escape(userName) + @"\b", "[user]", RegexOptions.IgnoreCase);
            }
            return s;
        }

        private static bool IsValidSha256(string value) => !string.IsNullOrEmpty(value) && value.Length == 64 && value.All(Uri.IsHexDigit);

        internal static bool IsTrustedUpdateUri(string candidate, string manifestUrl)
        {
            if (!Uri.TryCreate(candidate, UriKind.Absolute, out var target) || !Uri.TryCreate(manifestUrl, UriKind.Absolute, out var manifest)) return false;
            return target.Scheme == Uri.UriSchemeHttps
                && manifest.Scheme == Uri.UriSchemeHttps
                && string.IsNullOrEmpty(target.UserInfo)
                && target.Host.Equals(manifest.Host, StringComparison.OrdinalIgnoreCase);
        }

        private bool IsValidUpdatePayload(UpdatePayload payload) =>
            payload.SizeBytes > 0 && payload.SizeBytes <= 500L * 1024 * 1024 && IsValidSha256(payload.Sha256) && IsTrustedUpdateUri(payload.DownloadUrl, _config.UpdateUrl);

        internal static string SanitizeHttpErrorBody(string rawBody, int maxLen = 240)
        {
            if (string.IsNullOrWhiteSpace(rawBody)) return string.Empty;
            var trimmed = rawBody.Trim();

            // Prefer structured JSON "error" field when present
            if (trimmed.StartsWith('{'))
            {
                try
                {
                    using var doc = JsonDocument.Parse(trimmed);
                    if (doc.RootElement.TryGetProperty("error", out var errProp) && errProp.ValueKind == JsonValueKind.String)
                    {
                        var msg = errProp.GetString()?.Trim();
                        if (!string.IsNullOrWhiteSpace(msg))
                            return msg.Length > maxLen ? msg[..maxLen] + "..." : msg;
                    }
                }
                catch { }
            }

            // Strip HTML tags from gateway 502/504 error pages
            if (trimmed.StartsWith('<'))
            {
                trimmed = Regex.Replace(trimmed, "<[^>]+>", " ");
                trimmed = Regex.Replace(trimmed, @"\s+", " ").Trim();
            }

            return trimmed.Length > maxLen ? trimmed[..maxLen] + "..." : trimmed;
        }

        private static bool IsPermanentUploadStatus(HttpStatusCode statusCode) => (int)statusCode is 400 or 401 or 403 or 410 or 413;

        public async Task<bool> UploadAsync(UploadJob job)
            => await UploadWithOutcomeAsync(job, CancellationToken.None).ConfigureAwait(false) == UploadOutcome.Succeeded;

        public async Task<UploadOutcome> UploadWithOutcomeAsync(UploadJob job, CancellationToken shutdownToken = default)
        {
            var stopwatch = Stopwatch.StartNew();
            string? tempGzipPath = null;
            string? uploadError = null;
            string? telemetryDetail = null;
            try
            {
                if (string.IsNullOrWhiteSpace(_config.DeviceToken))
                {
                    uploadError = "Pair Fissal Relay before uploading.";
                    job.ErrorMessage = uploadError;
                    LastError = uploadError;
                    return UploadOutcome.PermanentError;
                }

                var fileInfo = new FileInfo(job.FilePath);
                if (!fileInfo.Exists)
                {
                    uploadError = "File not found on disk";
                    job.ErrorMessage = uploadError;
                    LastError = uploadError;
                    return UploadOutcome.PermanentError;
                }

                string uploadPath = job.FilePath;
                long uploadLength = fileInfo.Length;
                bool shouldGzip = GzipThresholdBytes >= 0
                    && fileInfo.Length >= GzipThresholdBytes
                    && job.FileName.EndsWith(".lua", StringComparison.OrdinalIgnoreCase);

                if (shouldGzip)
                {
                    tempGzipPath = Path.Combine(Path.GetTempPath(), $"fissal_upload_{Guid.NewGuid():N}.lua.gz");
                    await using (var sourceStream = new FileStream(
                        job.FilePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 65536, useAsync: true))
                    await using (var targetStream = new FileStream(
                        tempGzipPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536, useAsync: true))
                    await using (var gzipStream = new GZipStream(targetStream, CompressionLevel.Fastest))
                    {
                        await sourceStream.CopyToAsync(gzipStream, 65536, job.Cts.Token).ConfigureAwait(false);
                    }
                    uploadPath = tempGzipPath;
                    uploadLength = new FileInfo(tempGzipPath).Length;
                }

                await using var fileStream = new FileStream(
                    uploadPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete, 65536, useAsync: true);

                await using var progressStream = new ProgressStream(
                    fileStream, uploadLength, p => job.Progress = p);

                using var form = new MultipartFormDataContent();

                var streamContent = new StreamContent(progressStream);
                streamContent.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
                streamContent.Headers.ContentLength = uploadLength;

                form.Add(streamContent, "file", job.FileName);

                using var request = CreateSyncRequest(HttpMethod.Post, BuildUploadUri(), form);
                if (shouldGzip)
                {
                    request.Headers.TryAddWithoutValidation("X-Relay-Content-Encoding", "gzip");
                    request.Headers.TryAddWithoutValidation("X-Uncompressed-Bytes", fileInfo.Length.ToString(CultureInfo.InvariantCulture));
                }
                using var response = await _syncHttp.SendAsync(request, job.Cts.Token).ConfigureAwait(false);

                if (!response.IsSuccessStatusCode)
                {
                    var body = await response.Content.ReadAsStringAsync(job.Cts.Token).ConfigureAwait(false);
                    var cleanBody = SanitizeHttpErrorBody(body);
                    uploadError = $"Server returned {(int)response.StatusCode} {response.ReasonPhrase}" +
                        (string.IsNullOrWhiteSpace(cleanBody) ? "" : $": {cleanBody}");
                    telemetryDetail = uploadError;
                    job.ErrorMessage = uploadError;
                    LastError = uploadError;
                    return IsPermanentUploadStatus(response.StatusCode)
                        ? UploadOutcome.PermanentError
                        : UploadOutcome.RetryableError;
                }

                job.Progress = 1f;
                await ReportEventAsync("sync_completed", filename: job.FileName,
                    bytes: fileInfo.Length, durationMs: stopwatch.ElapsedMilliseconds,
                    detail: shouldGzip ? $"gzip:{uploadLength}" : null,
                    cancellationToken: shutdownToken).ConfigureAwait(false);
                return UploadOutcome.Succeeded;
            }
            catch (OperationCanceledException)
            {
                bool userCancelled = job.Cts.Token.IsCancellationRequested;
                uploadError = userCancelled
                    ? "Cancelled by user"
                    : "Upload timed out. The connection may be unstable or too slow.";
                telemetryDetail = uploadError;
                job.ErrorMessage = uploadError;
                LastError = uploadError;
                return userCancelled ? UploadOutcome.Cancelled : UploadOutcome.RetryableError;
            }
            catch (IOException ex)
            {
                string scrubbed = ScrubLocalPaths(ex.Message);
                uploadError = $"File IO error (possibly locked): {scrubbed}";
                telemetryDetail = uploadError;
                job.ErrorMessage = uploadError;
                LastError = uploadError;
                return UploadOutcome.RetryableError;
            }
            catch (HttpRequestException ex)
            {
                uploadError = $"Connection failed: {ex.Message}" +
                    (ex.InnerException != null ? $" ({ex.InnerException.Message})" : "");
                telemetryDetail = ScrubLocalPaths(uploadError);
                job.ErrorMessage = uploadError;
                LastError = uploadError;
                return UploadOutcome.RetryableError;
            }
            catch (Exception ex)
            {
                uploadError = ex.Message;
                telemetryDetail = ScrubLocalPaths(ex.Message);
                job.ErrorMessage = uploadError;
                LastError = uploadError;
                return UploadOutcome.RetryableError;
            }
            finally
            {
                if (tempGzipPath != null)
                {
                    try { File.Delete(tempGzipPath); } catch { }
                }
                if (!string.IsNullOrWhiteSpace(uploadError) && !job.Cts.Token.IsCancellationRequested)
                {
                    await ReportEventAsync("sync_failed", filename: job.FileName,
                        durationMs: stopwatch.ElapsedMilliseconds, detail: telemetryDetail ?? uploadError,
                        cancellationToken: shutdownToken).ConfigureAwait(false);
                }
            }
        }

        private static string? TryGetOptionalString(JsonElement root, params string[] names)
        {
            foreach (var name in names)
            {
                if (root.TryGetProperty(name, out var prop) && prop.ValueKind == JsonValueKind.String)
                {
                    var val = prop.GetString();
                    if (!string.IsNullOrWhiteSpace(val)) return val;
                }
            }
            return null;
        }

        public sealed record RaffleManifestFetchResult(
            bool Ok,
            string? LuaContent,
            string? RawDataJson,
            string? WeekLabel,
            long? WeekStart,
            string? Hash,
            string? DataHash,
            string? Signature,
            string? Error);

        public sealed record BidPlanManifestFetchResult(
            bool Ok,
            bool Forbidden,
            string? LuaContent,
            string? RawDataJson,
            string? Label,
            long? UpdatedAt,
            string? Hash,
            string? DataHash,
            string? Signature,
            string? Error);

        public async Task<RaffleManifestFetchResult> FetchLatestRaffleManifestAsync(CancellationToken cancellationToken = default)
        {
            try
            {
                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(15));
                using var request = CreateSyncRequest(HttpMethod.Get, BuildRelayUri("/raffle/manifest"));
                using var response = await _syncHttp.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cts.Token).ConfigureAwait(false);
                if (!response.IsSuccessStatusCode)
                {
                    return new RaffleManifestFetchResult(false, null, null, null, null, null, null, null, $"HTTP {(int)response.StatusCode}: {response.ReasonPhrase}");
                }

                var rawBytes = await ReadBoundedBytesAsync(response.Content, MaxRaffleManifestBytes, cts.Token).ConfigureAwait(false);
                using var doc = JsonDocument.Parse(rawBytes);
                if (doc.RootElement.TryGetProperty("ok", out var okProp) && okProp.GetBoolean())
                {
                    string? lua = doc.RootElement.TryGetProperty("lua", out var luaProp) && luaProp.ValueKind == JsonValueKind.String
                        ? luaProp.GetString()
                        : null;
                    string? rawDataJson = doc.RootElement.TryGetProperty("data", out var dataProp) && dataProp.ValueKind == JsonValueKind.Object
                        ? dataProp.GetRawText()
                        : null;
                    string? label = doc.RootElement.TryGetProperty("weekLabel", out var labelProp) && labelProp.ValueKind == JsonValueKind.String
                        ? labelProp.GetString()
                        : null;
                    string? hash = TryGetOptionalString(doc.RootElement, "hash", "sha256");
                    string? dataHash = TryGetOptionalString(doc.RootElement, "dataHash", "dataSha256");
                    string? signature = TryGetOptionalString(doc.RootElement, "signature", "ed25519Signature", "sig");
                    long? weekStart = null;
                    if (doc.RootElement.TryGetProperty("weekStart", out var wsProp) && wsProp.TryGetInt64(out var wsVal))
                    {
                        weekStart = wsVal;
                    }

                    if (!string.IsNullOrWhiteSpace(rawDataJson) || !string.IsNullOrWhiteSpace(lua))
                    {
                        return new RaffleManifestFetchResult(true, lua, rawDataJson, label, weekStart, hash, dataHash, signature, null);
                    }
                }
                return new RaffleManifestFetchResult(false, null, null, null, null, null, null, null, "Invalid manifest payload received from server.");
            }
            catch (Exception ex)
            {
                return new RaffleManifestFetchResult(false, null, null, null, null, null, null, null, ex.Message);
            }
        }

        public async Task<BidPlanManifestFetchResult> FetchLatestBidPlanManifestAsync(CancellationToken cancellationToken = default)
        {
            try
            {
                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(15));
                using var request = CreateSyncRequest(HttpMethod.Get, BuildRelayUri("/bid-plan/manifest"));
                using var response = await _syncHttp.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cts.Token).ConfigureAwait(false);
                if (response.StatusCode == System.Net.HttpStatusCode.Unauthorized ||
                    response.StatusCode == System.Net.HttpStatusCode.Forbidden)
                {
                    return new BidPlanManifestFetchResult(false, true, null, null, null, null, null, null, null, null);
                }
                if (!response.IsSuccessStatusCode)
                {
                    return new BidPlanManifestFetchResult(false, false, null, null, null, null, null, null, null, $"HTTP {(int)response.StatusCode}: {response.ReasonPhrase}");
                }

                var rawBytes = await ReadBoundedBytesAsync(response.Content, MaxRaffleManifestBytes, cts.Token).ConfigureAwait(false);
                using var doc = JsonDocument.Parse(rawBytes);
                if (doc.RootElement.TryGetProperty("ok", out var okProp) && okProp.GetBoolean())
                {
                    string? lua = doc.RootElement.TryGetProperty("lua", out var luaProp) && luaProp.ValueKind == JsonValueKind.String
                        ? luaProp.GetString()
                        : null;
                    string? rawDataJson = doc.RootElement.TryGetProperty("data", out var dataProp) && dataProp.ValueKind == JsonValueKind.Object
                        ? dataProp.GetRawText()
                        : null;
                    string? label = doc.RootElement.TryGetProperty("label", out var labelProp) && labelProp.ValueKind == JsonValueKind.String
                        ? labelProp.GetString()
                        : null;
                    string? hash = TryGetOptionalString(doc.RootElement, "hash", "sha256");
                    string? dataHash = TryGetOptionalString(doc.RootElement, "dataHash", "dataSha256");
                    string? signature = TryGetOptionalString(doc.RootElement, "signature", "ed25519Signature", "sig");
                    long? updatedAt = null;
                    if (doc.RootElement.TryGetProperty("updatedAt", out var updProp) && updProp.TryGetInt64(out var updVal))
                    {
                        updatedAt = updVal;
                    }

                    if (!string.IsNullOrWhiteSpace(rawDataJson) || !string.IsNullOrWhiteSpace(lua))
                    {
                        return new BidPlanManifestFetchResult(true, false, lua, rawDataJson, label, updatedAt, hash, dataHash, signature, null);
                    }
                }
                return new BidPlanManifestFetchResult(false, false, null, null, null, null, null, null, null, "Invalid bid plan manifest payload received from server.");
            }
            catch (Exception ex)
            {
                return new BidPlanManifestFetchResult(false, false, null, null, null, null, null, null, null, ex.Message);
            }
        }

        public void Dispose()
        {
            _syncHttp.Dispose();
            _updateHttp.Dispose();
        }
    }
}
