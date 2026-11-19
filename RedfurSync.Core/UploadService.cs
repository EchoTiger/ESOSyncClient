using System;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Linq;
using System.Security.Cryptography;
using System.Diagnostics;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace RedfurSync
{
    public class UploadService : IDisposable
    {
        private readonly HttpClient _syncHttp;
        private readonly HttpClient _updateHttp;
        private readonly AppConfig  _config;

        public string? LastError { get; private set; }
        public long GzipThresholdBytes { get; set; } = 64 * 1024;

        public async Task<UpdatePayload?> CheckForUpdateAsync(string currentVersion)
        {
            try
            {
                LastError = null;
                if (!IsTrustedUpdateUri(_config.UpdateUrl, _config.UpdateUrl))
                {
                    LastError = "The update manifest URL is not a trusted HTTPS endpoint.";
                    return null;
                }
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(10));
                using var response = await _updateHttp.GetAsync(_config.UpdateUrl, cts.Token);
                
                if (!response.IsSuccessStatusCode)
                {
                    LastError = $"Update manifest returned HTTP {(int)response.StatusCode}.";
                    return null;
                }

                var manifestBytes = await response.Content.ReadAsByteArrayAsync();

                // Require detached Ed25519 signature (.sig) — unsigned manifests are never trusted
                byte[]? sigBytes = null;
                try
                {
                    using var sigCts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                    using var sigResp = await _updateHttp.GetAsync(_config.UpdateUrl + ".sig", sigCts.Token);
                    if (sigResp.IsSuccessStatusCode)
                    {
                        sigBytes = await sigResp.Content.ReadAsByteArrayAsync();
                    }
                }
                catch { }

                if (sigBytes == null || sigBytes.Length != 64)
                {
                    LastError = "Update manifest signature (.sig) is missing or invalid.";
                    Console.WriteLine($"[Update Error] ✖ {LastError}");
                    return null;
                }

                var extraTrusted = new System.Collections.Generic.List<byte[]>();
                if (_config.ExtraTrustedKeysB64 != null)
                {
                    foreach (var keyB64 in _config.ExtraTrustedKeysB64)
                    {
                        if (string.IsNullOrWhiteSpace(keyB64)) continue;
                        try
                        {
                            var decoded = Convert.FromBase64String(keyB64.Trim());
                            if (decoded.Length == 32) extraTrusted.Add(decoded);
                        }
                        catch { }
                    }
                }

                var (ok, manifest, err) = UpdateTrustVerifier.VerifyAndParse(
                    manifestBytes,
                    sigBytes,
                    extraTrustedKeys: extraTrusted,
                    revokedKeyIds: _config.RevokedKeyIds,
                    lastVerifiedSequence: _config.LastVerifiedSequence);

                if (!ok || manifest == null)
                {
                    LastError = $"Manifest verification failed: {err}";
                    Console.WriteLine($"[Update Error] ✖ {LastError}");
                    return null;
                }

                bool configDirty = false;
                if (manifest.Sequence > _config.LastVerifiedSequence)
                {
                    _config.LastVerifiedSequence = manifest.Sequence;
                    configDirty = true;
                }

                if (manifest.RevokedKeys != null)
                {
                    foreach (var revId in manifest.RevokedKeys)
                    {
                        if (!string.IsNullOrWhiteSpace(revId) &&
                            !_config.RevokedKeyIds.Contains(revId.Trim(), StringComparer.OrdinalIgnoreCase))
                        {
                            _config.RevokedKeyIds.Add(revId.Trim().ToLowerInvariant());
                            configDirty = true;
                        }
                    }
                }

                if (manifest.KeyRotation != null)
                {
                    _config.ExtraTrustedKeysB64 ??= new();
                    if (manifest.KeyRotation.Add != null)
                    {
                        foreach (var addB64 in manifest.KeyRotation.Add)
                        {
                            if (string.IsNullOrWhiteSpace(addB64)) continue;
                            try
                            {
                                var raw = Convert.FromBase64String(addB64.Trim());
                                string normB64 = Convert.ToBase64String(raw);
                                if (raw.Length == 32 && !_config.ExtraTrustedKeysB64.Contains(normB64, StringComparer.Ordinal))
                                {
                                    _config.ExtraTrustedKeysB64.Add(normB64);
                                    configDirty = true;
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
                                !_config.RevokedKeyIds.Contains(revId.Trim(), StringComparer.OrdinalIgnoreCase))
                            {
                                _config.RevokedKeyIds.Add(revId.Trim().ToLowerInvariant());
                                configDirty = true;
                            }
                        }
                    }
                }

                if (configDirty)
                {
                    _config.Save();
                }

                if (_config.QuarantinedSequences != null && _config.QuarantinedSequences.Contains(manifest.Sequence))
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

        public async Task<bool> DownloadUpdateAsync(UploadJob job)
        {
            try
            {
                LastError = null;
                if (!IsTrustedUpdateUri(job.DownloadUrl, _config.UpdateUrl) || !IsValidSha256(job.UpdateSha256))
                    throw new InvalidOperationException("Update manifest did not provide a trusted HTTPS download and SHA-256 hash.");

                using var response = await _updateHttp.GetAsync(job.DownloadUrl, HttpCompletionOption.ResponseHeadersRead, job.Cts.Token);
                response.EnsureSuccessStatusCode();

                long? totalBytes = response.Content.Headers.ContentLength;
                if (totalBytes.HasValue && (totalBytes.Value <= 0 || totalBytes.Value > 500L * 1024 * 1024))
                    throw new InvalidOperationException("Update size is outside the allowed limit.");
                if (totalBytes.HasValue && totalBytes.Value != job.FileSizeBytes)
                    throw new InvalidOperationException("Update size did not match the update manifest.");
                await using var contentStream = await response.Content.ReadAsStreamAsync(job.Cts.Token);
                
                await using var fileStream = new FileStream(job.FilePath, FileMode.Create, FileAccess.Write, FileShare.None, 8192, true);

                var buffer = new byte[8192];
                long totalRead = 0;
                using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                int bytesRead;

                while ((bytesRead = await contentStream.ReadAsync(buffer.AsMemory(0, buffer.Length), job.Cts.Token)) != 0)
                {
                    await fileStream.WriteAsync(buffer.AsMemory(0, bytesRead), job.Cts.Token);
                    hasher.AppendData(buffer, 0, bytesRead);
                    totalRead += bytesRead;
                    if (totalRead > 500L * 1024 * 1024) throw new InvalidOperationException("Update exceeds the allowed size.");
                    if (totalBytes.HasValue)
                    {
                        job.Progress = (float)totalRead / totalBytes.Value;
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

                job.Progress = 1f;
                await ReportEventAsync("updated", targetVersion: job.UpdateVersion, bytes: totalRead);
                return true;
            }
            catch (Exception ex)
            {
                LastError = job.ErrorMessage = $"Download failed: {ex.Message}";
                return false;
            }
        }

        public UploadService(AppConfig config)
            : this(config, new HttpClientHandler(), new HttpClientHandler())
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

        public async Task<(bool ok, string message)> PingAsync()
        {
            try
            {
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(8));
                using var response = await _syncHttp.SendAsync(CreateSyncRequest(HttpMethod.Get, BuildHealthUri()), cts.Token);

                if (response.StatusCode == System.Net.HttpStatusCode.Unauthorized)
                    return (false, "Server reached but API key was rejected (401)");

                if (response.StatusCode == System.Net.HttpStatusCode.Forbidden)
                    return (false, "Server reached but this client is not allowed (403)");

                if (!response.IsSuccessStatusCode)
                    return (false, $"Relay service is unhealthy: {(int)response.StatusCode} {response.ReasonPhrase}");

                return (true, "Connected — relay service is healthy");
            }
            catch (TaskCanceledException)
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

        private Uri BuildHealthUri() => (!string.IsNullOrWhiteSpace(_config.DeviceToken) || !string.IsNullOrWhiteSpace(_config.ApiKey))
            ? BuildRelayUri("/health")
            : new Uri(_config.ServerUrl, UriKind.Absolute);

        public async Task<(bool ok, string message)> EnrollAnonymousAsync()
        {
            if (!string.IsNullOrWhiteSpace(_config.DeviceToken) || !string.IsNullOrWhiteSpace(_config.ApiKey))
                return (true, _config.IsAnonymousToken ? "Anonymous mode active" : "Already paired");

            try
            {
                var initialDeviceName = NormalizeLabel(_config.DisplayName);
                if (string.IsNullOrWhiteSpace(initialDeviceName) || initialDeviceName.Equals("Redfur Trader", StringComparison.OrdinalIgnoreCase))
                    initialDeviceName = Environment.MachineName;

                if (string.IsNullOrWhiteSpace(_config.InstallId))
                    _config.InstallId = Guid.NewGuid().ToString("N");

                var payload = JsonSerializer.Serialize(new { deviceName = initialDeviceName, installId = _config.InstallId });
                using var request = new HttpRequestMessage(HttpMethod.Post, BuildRelayUri("/pair/anonymous"))
                {
                    Content = new StringContent(payload, System.Text.Encoding.UTF8, "application/json"),
                };
                request.Headers.TryAddWithoutValidation("X-Relay-Version", RelayVersion.Current);
                request.Headers.TryAddWithoutValidation("X-Relay-Platform", "windows");

                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(10));
                using var response = await _syncHttp.SendAsync(request, cts.Token);
                if (!response.IsSuccessStatusCode)
                    return (false, $"Anonymous enrollment unavailable ({(int)response.StatusCode})");

                using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync(cts.Token));
                if (!json.RootElement.TryGetProperty("token", out var token) || string.IsNullOrWhiteSpace(token.GetString()))
                    return (false, "Anonymous enrollment response did not include a device token.");

                _config.DeviceToken = token.GetString()!;
                _config.Save();
                return (true, "Anonymous sync mode active (guild bank only)");
            }
            catch (Exception ex)
            {
                return (false, $"Anonymous enrollment failed: {ex.Message}");
            }
        }

        // Pairing uses Environment.MachineName as initial label; post-pair renames flow via PATCH /api/relay/v1/devices/{id} (UpdateDeviceLabelAsync).
        public async Task<(bool ok, string message)> PairAsync()
        {
            var cleanCode = (_config.PairingCode ?? string.Empty).Replace(" ", "").Replace("-", "").Trim();
            if (string.IsNullOrWhiteSpace(cleanCode))
            {
                if (!string.IsNullOrWhiteSpace(_config.DeviceToken))
                    return (true, _config.IsAnonymousToken ? "Anonymous sync mode active" : "Already paired");
                if (!string.IsNullOrWhiteSpace(_config.ApiKey)) return (true, "API key mode active");
                return (false, "A pairing code is required.");
            }

            try
            {
                var initialDeviceName = NormalizeLabel(_config.DisplayName);
                if (string.IsNullOrWhiteSpace(initialDeviceName) || initialDeviceName.Equals("Redfur Trader", StringComparison.OrdinalIgnoreCase))
                    initialDeviceName = Environment.MachineName;

                var payload = JsonSerializer.Serialize(new
                {
                    code = cleanCode,
                    deviceName = initialDeviceName,
                    installId = _config.InstallId
                });
                using var request = new HttpRequestMessage(HttpMethod.Post, BuildRelayUri("/pair"))
                {
                    Content = new StringContent(payload, System.Text.Encoding.UTF8, "application/json"),
                };
                if (!string.IsNullOrWhiteSpace(_config.ApiKey))
                {
                    request.Headers.Add("X-Api-Key", _config.ApiKey.Trim());
                }
                if (_config.IsAnonymousToken)
                {
                    request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", _config.DeviceToken.Trim());
                }

                using var response = await _syncHttp.SendAsync(request);
                if (!response.IsSuccessStatusCode)
                {
                    string errDetail = "Pairing code was rejected or expired.";
                    try
                    {
                        using var errDoc = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
                        if (errDoc.RootElement.TryGetProperty("error", out var errProp) && !string.IsNullOrWhiteSpace(errProp.GetString()))
                            errDetail = errProp.GetString()!;
                    }
                    catch { }
                    if (!string.IsNullOrWhiteSpace(_config.DeviceToken))
                    {
                        _config.PairingCode = string.Empty;
                        _config.Save();
                    }
                    return (false, errDetail);
                }
                using var json = JsonDocument.Parse(await response.Content.ReadAsStringAsync());
                if (!json.RootElement.TryGetProperty("token", out var token) || string.IsNullOrWhiteSpace(token.GetString()))
                    return (false, "Pairing response did not include a device token.");
                _config.DeviceToken = token.GetString()!;
                _config.PairingCode = string.Empty;
                _config.SyncedFileHashes.Clear();
                _config.Save();
                return (true, "Device paired successfully with the Redfur Lattice");
            }
            catch (Exception ex)
            {
                return (false, $"Pairing failed: {ex.Message}");
            }
        }

        public async Task<(bool ok, string message, string model)> AskFissalAsync(string prompt)
        {
            if (string.IsNullOrWhiteSpace(_config.DeviceToken) && string.IsNullOrWhiteSpace(_config.ApiKey))
                return (false, "Pair Fissal Relay before using the assistant.", string.Empty);
            if (string.IsNullOrWhiteSpace(prompt) || prompt.Trim().Length > 12000)
                return (false, "The assistant request is too large. Clear the chat and try a shorter question.", string.Empty);

            try
            {
                var payload = JsonSerializer.Serialize(new { prompt = prompt.Trim() });
                using var request = CreateSyncRequest(HttpMethod.Post, BuildRelayUri("/assistant"),
                    new StringContent(payload, System.Text.Encoding.UTF8, "application/json"));
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(90));
                using var response = await _syncHttp.SendAsync(request, cts.Token);
                var json = await response.Content.ReadAsStringAsync(cts.Token);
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
            catch (TaskCanceledException)
            {
                return (false, "Fissal did not answer before the request timed out.", string.Empty);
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
            if (string.IsNullOrWhiteSpace(_config.DeviceToken) && string.IsNullOrWhiteSpace(_config.ApiKey))
                return (false, "Pair Fissal Relay before using the assistant.", string.Empty);
            if (string.IsNullOrWhiteSpace(prompt) || prompt.Trim().Length > 12000)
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

                using var response = await _syncHttp.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cts.Token);

                var contentType = response.Content.Headers.ContentType?.MediaType ?? string.Empty;
                if (!contentType.Contains("event-stream", StringComparison.OrdinalIgnoreCase))
                {
                    var json = await response.Content.ReadAsStringAsync(cts.Token);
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

                using var stream = await response.Content.ReadAsStreamAsync(cts.Token);
                using var reader = new StreamReader(stream, Encoding.UTF8);

                var accumulated = new StringBuilder();
                string modelName = string.Empty;

                while (!cts.Token.IsCancellationRequested)
                {
                    var line = await reader.ReadLineAsync(cts.Token);
                    if (line == null) break;
                    if (string.IsNullOrWhiteSpace(line)) continue;
                    if (line.StartsWith("data: "))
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
            catch (TaskCanceledException)
            {
                return (false, "Fissal did not answer before the request timed out.", string.Empty);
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

        public async Task<(bool ok, string message)> UpdateDeviceLabelAsync(string label)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(_config.DeviceToken)) return (false, "Not paired");
                var normalized = NormalizeLabel(label);
                if (normalized == null) return (false, "Invalid displayName");
                // Need device id — fetch via GET /health (cheap, already paired) then PATCH by id
                using var healthReq = CreateSyncRequest(HttpMethod.Get, BuildRelayUri("/health"));
                using var healthResp = await _syncHttp.SendAsync(healthReq);
                if (!healthResp.IsSuccessStatusCode) return (false, $"Could not resolve device ({(int)healthResp.StatusCode})");
                using var healthDoc = JsonDocument.Parse(await healthResp.Content.ReadAsStringAsync());
                if (!healthDoc.RootElement.TryGetProperty("device", out var deviceEl) || !deviceEl.TryGetProperty("id", out var idEl) || !idEl.TryGetInt32(out var deviceId))
                    return (false, "Device id not available");
                var payload = JsonSerializer.Serialize(new { displayName = normalized });
                using var patchReq = CreateSyncRequest(new HttpMethod("PATCH"), BuildRelayUri($"/devices/{deviceId}"),
                    new StringContent(payload, System.Text.Encoding.UTF8, "application/json"));
                using var patchResp = await _syncHttp.SendAsync(patchReq);
                if (!patchResp.IsSuccessStatusCode)
                {
                    var body = await patchResp.Content.ReadAsStringAsync();
                    return (false, string.IsNullOrWhiteSpace(body) ? $"PATCH {(int)patchResp.StatusCode}" : body.Trim());
                }
                return (true, normalized);
            }
            catch (Exception ex) { return (false, ex.Message); }
        }

        public async Task<HashSet<string>?> GetMissingSaleIdsAsync(IReadOnlyList<string> saleIds, CancellationToken cancellationToken)
        {
            if (string.IsNullOrWhiteSpace(_config.DeviceToken) && string.IsNullOrWhiteSpace(_config.ApiKey)) return null;
            var missing = new HashSet<string>(StringComparer.Ordinal);
            try
            {
                for (int offset = 0; offset < saleIds.Count; offset += 400)
                {
                    var count = Math.Min(400, saleIds.Count - offset);
                    var batch = saleIds.Skip(offset).Take(count).ToArray();
                    var payload = JsonSerializer.Serialize(new { saleIds = batch });
                    using var request = CreateSyncRequest(HttpMethod.Post, BuildRelayUri("/mm/known"),
                        new StringContent(payload, System.Text.Encoding.UTF8, "application/json"));
                    using var response = await _syncHttp.SendAsync(request, cancellationToken);
                    if (!response.IsSuccessStatusCode) return null;
                    using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(cancellationToken));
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
            catch
            {
                return null;
            }
        }

        public async Task<bool> UploadKioskObservationsAsync(IReadOnlyList<KioskObservation> kiosks, CancellationToken cancellationToken, IReadOnlyDictionary<int, string>? knownTradingGuilds = null)
        {
            if ((string.IsNullOrWhiteSpace(_config.DeviceToken) && string.IsNullOrWhiteSpace(_config.ApiKey)) || kiosks == null || kiosks.Count == 0) return false;
            try
            {
                var payload = knownTradingGuilds is { Count: > 0 }
                    ? JsonSerializer.Serialize(new { kiosks, knownTradingGuilds })
                    : JsonSerializer.Serialize(new { kiosks });
                using var request = CreateSyncRequest(HttpMethod.Post, BuildRelayUri("/kiosks/ingest"),
                    new StringContent(payload, System.Text.Encoding.UTF8, "application/json"));
                using var response = await _syncHttp.SendAsync(request, cancellationToken);
                return response.IsSuccessStatusCode;
            }
            catch
            {
                return false;
            }
        }

        private Uri BuildUploadUri() => !string.IsNullOrWhiteSpace(_config.DeviceToken)
            ? BuildRelayUri("/files")
            : new Uri(_config.ServerUrl, UriKind.Absolute);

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
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _config.DeviceToken);
            else if (!string.IsNullOrWhiteSpace(_config.ApiKey))
                request.Headers.Add("X-Api-Key", _config.ApiKey);
            return request;
        }

        private static string CurrentVersion => RelayVersion.Current;

        private async Task ReportEventAsync(string type, string? targetVersion = null, string? filename = null,
            long? bytes = null, long? durationMs = null, string? detail = null)
        {
            if (string.IsNullOrWhiteSpace(_config.DeviceToken)) return;
            try
            {
                using var body = new StringContent(JsonSerializer.Serialize(new
                {
                    type,
                    clientVersion = CurrentVersion,
                    targetVersion,
                    filename,
                    bytes,
                    durationMs,
                    detail
                }), System.Text.Encoding.UTF8, "application/json");
                using var request = CreateSyncRequest(HttpMethod.Post, BuildRelayUri("/events"), body);
                using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                using var response = await _syncHttp.SendAsync(request, cts.Token);
            }
            catch
            {
            }
        }

        private static bool IsValidSha256(string value) => value.Length == 64 && value.All(Uri.IsHexDigit);

        private static bool IsTrustedUpdateUri(string candidate, string manifestUrl)
        {
            if (!Uri.TryCreate(candidate, UriKind.Absolute, out var target) || !Uri.TryCreate(manifestUrl, UriKind.Absolute, out var manifest)) return false;
            return target.Scheme == Uri.UriSchemeHttps && manifest.Scheme == Uri.UriSchemeHttps && target.Host.Equals(manifest.Host, StringComparison.OrdinalIgnoreCase);
        }

        private bool IsValidUpdatePayload(UpdatePayload payload) =>
            payload.SizeBytes > 0 && payload.SizeBytes <= 500L * 1024 * 1024 && IsValidSha256(payload.Sha256) && IsTrustedUpdateUri(payload.DownloadUrl, _config.UpdateUrl);

        public async Task<bool> UploadAsync(UploadJob job)
        {
            var stopwatch = Stopwatch.StartNew();
            string? tempGzipPath = null;
            try
            {
                LastError = null;

                var fileInfo = new FileInfo(job.FilePath);
                if (!fileInfo.Exists)
                {
                    LastError = job.ErrorMessage = "File not found on disk";
                    return false;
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
                        job.FilePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    await using (var targetStream = new FileStream(
                        tempGzipPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536, useAsync: true))
                    await using (var gzipStream = new GZipStream(targetStream, CompressionLevel.Fastest))
                    {
                        await sourceStream.CopyToAsync(gzipStream, 65536, job.Cts.Token);
                    }
                    uploadPath = tempGzipPath;
                    uploadLength = new FileInfo(tempGzipPath).Length;
                }

                await using var fileStream = new FileStream(
                    uploadPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);

                await using var progressStream = new ProgressStream(
                    fileStream, uploadLength, p => job.Progress = p);

                using var form = new MultipartFormDataContent();

                var streamContent = new StreamContent(progressStream);
                streamContent.Headers.ContentType      = new MediaTypeHeaderValue("application/octet-stream");
                streamContent.Headers.ContentLength    = uploadLength;

                form.Add(streamContent, "file", job.FileName);
                
                if (string.IsNullOrWhiteSpace(_config.DeviceToken))
                {
                    string finalName = _config.DisplayName;
                    if (string.IsNullOrWhiteSpace(finalName)) finalName = "Redfur Trader";
                    form.Add(new StringContent(finalName), "displayName");
                }

                using var request = CreateSyncRequest(HttpMethod.Post, BuildUploadUri(), form);
                if (shouldGzip)
                {
                    request.Headers.TryAddWithoutValidation("X-Relay-Content-Encoding", "gzip");
                    request.Headers.TryAddWithoutValidation("X-Uncompressed-Bytes", fileInfo.Length.ToString(CultureInfo.InvariantCulture));
                }
                using var response = await _syncHttp.SendAsync(request, job.Cts.Token);

                if (!response.IsSuccessStatusCode)
                {
                    var body = await response.Content.ReadAsStringAsync();
                    LastError = job.ErrorMessage =
                        $"Server returned {(int)response.StatusCode} {response.ReasonPhrase}" +
                        (string.IsNullOrWhiteSpace(body) ? "" : $": {body.Trim()}");
                    return false;
                }

                job.Progress = 1f;
                await ReportEventAsync("sync_completed", filename: job.FileName,
                    bytes: fileInfo.Length, durationMs: stopwatch.ElapsedMilliseconds,
                    detail: shouldGzip ? $"gzip:{uploadLength}" : null);
                return true;
            }
            catch (OperationCanceledException)
            {
                if (job.Cts.Token.IsCancellationRequested)
                {
                    LastError = job.ErrorMessage = "Cancelled by user";
                }
                else
                {
                    LastError = job.ErrorMessage = "Upload timed out. The connection may be unstable or too slow.";
                }
                return false;
            }
            catch (IOException ex)
            {
                LastError = job.ErrorMessage = $"File IO error (possibly locked): {ex.Message}";
                return false;
            }
            catch (HttpRequestException ex)
            {
                LastError = job.ErrorMessage =
                    $"Connection failed: {ex.Message}" +
                    (ex.InnerException != null ? $" ({ex.InnerException.Message})" : "");
                return false;
            }
            catch (Exception ex)
            {
                LastError = job.ErrorMessage = ex.Message;
                return false;
            }
            finally
            {
                if (tempGzipPath != null)
                {
                    try { File.Delete(tempGzipPath); } catch { }
                }
                if (!string.IsNullOrWhiteSpace(LastError))
                {
                    await ReportEventAsync("sync_failed", filename: job.FileName,
                        durationMs: stopwatch.ElapsedMilliseconds, detail: LastError);
                }
            }
        }

        public async Task<(bool ok, string? luaContent, string? weekLabel, long? weekStart, string? error)> FetchLatestRaffleManifestAsync(CancellationToken cancellationToken = default)
        {
            try
            {
                using var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
                cts.CancelAfter(TimeSpan.FromSeconds(15));
                using var request = CreateSyncRequest(HttpMethod.Get, BuildRelayUri("/raffle/manifest"));
                using var response = await _syncHttp.SendAsync(request, cts.Token);
                if (!response.IsSuccessStatusCode)
                {
                    return (false, null, null, null, $"HTTP {(int)response.StatusCode}: {response.ReasonPhrase}");
                }

                var json = await response.Content.ReadAsStringAsync(cts.Token);
                using var doc = JsonDocument.Parse(json);
                if (doc.RootElement.TryGetProperty("ok", out var okProp) && okProp.GetBoolean())
                {
                    string? lua = doc.RootElement.TryGetProperty("lua", out var luaProp) ? luaProp.GetString() : null;
                    string? label = doc.RootElement.TryGetProperty("weekLabel", out var labelProp) ? labelProp.GetString() : null;
                    long? weekStart = null;
                    if (doc.RootElement.TryGetProperty("weekStart", out var wsProp) && wsProp.TryGetInt64(out var wsVal))
                    {
                        weekStart = wsVal;
                    }

                    if (!string.IsNullOrWhiteSpace(lua))
                    {
                        return (true, lua, label, weekStart, null);
                    }
                }
                return (false, null, null, null, "Invalid manifest payload received from server.");
            }
            catch (Exception ex)
            {
                return (false, null, null, null, ex.Message);
            }
        }

        public void Dispose()
        {
            _syncHttp.Dispose();
            _updateHttp.Dispose();
        }
    }
}