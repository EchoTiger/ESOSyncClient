using System.IO.Compression;
using System.Net;
using System.Net.Http.Headers;
using System.Text;
using RedfurSync;
using Xunit;

namespace RedfurSync.Tests;

[Collection("Serial")]
public sealed class GzipUploadAndMigrationTests
{
    [Fact]
    public async Task UploadAsync_LargeLuaFile_CompressesWithGzipAndPreservesFilenameAndRoundTrips()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        var sb = new StringBuilder();
        sb.AppendLine("FissalRelay_SavedVariables = {");
        for (int i = 0; i < 2000; i++)
        {
            sb.AppendLine($"  [\"sale_{i}\"] = {{ item = \"Dreugh Wax\", price = 45000, seller = \"@Tester\", ts = {1760000000 + i} }},");
        }
        sb.AppendLine("}");
        var originalLua = sb.ToString();
        var sourcePath = temporaryDirectory.WriteFile("source/FissalRelay.lua", originalLua);
        var originalByteCount = Encoding.UTF8.GetByteCount(originalLua);
        Assert.True(originalByteCount > 100 * 1024);

        var handler = new CapturingUploadHandler();
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "ChuTest"
        };

        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        var job = new UploadJob
        {
            FileName = "FissalRelay.lua",
            SourcePath = sourcePath,
            FilePath = sourcePath,
            FileSizeBytes = originalByteCount
        };

        var preExistingTempFiles = Directory.GetFiles(Path.GetTempPath(), "fissal_upload_*.lua.gz")
            .ToHashSet(StringComparer.OrdinalIgnoreCase);

        var ok = await uploader.UploadAsync(job);
        Assert.True(ok, uploader.LastError);

        var captured = Assert.Single(handler.Requests, r => r.RequestUri!.AbsolutePath.EndsWith("/api/relay/v1/files", StringComparison.OrdinalIgnoreCase));
        Assert.True(captured.Headers.TryGetValue("X-Relay-Content-Encoding", out var encValues));
        Assert.Equal("gzip", encValues.Single());
        Assert.True(captured.Headers.TryGetValue("X-Uncompressed-Bytes", out var sizeValues));
        Assert.Equal(originalByteCount.ToString(), sizeValues.Single());

        var partBytes = ExtractMultipartFileBytes(captured.BodyBytes, captured.ContentType!, out var partHeaderText);
        Assert.Matches(@"filename=""?FissalRelay\.lua""?", partHeaderText);
        Assert.True(partBytes.Length >= 2);
        Assert.Equal(0x1f, partBytes[0]);
        Assert.Equal(0x8b, partBytes[1]);
        Assert.True(partBytes.Length < originalByteCount / 5, $"Expected >5x compression on repetitive Lua, got {partBytes.Length} / {originalByteCount} bytes");

        using var gzStream = new GZipStream(new MemoryStream(partBytes), CompressionMode.Decompress);
        using var outStream = new MemoryStream();
        await gzStream.CopyToAsync(outStream, TestContext.Current.CancellationToken);
        var roundTripped = Encoding.UTF8.GetString(outStream.ToArray());
        Assert.Equal(originalLua, roundTripped);

        var leakedTempFiles = Directory.GetFiles(Path.GetTempPath(), "fissal_upload_*.lua.gz")
            .Where(path => !preExistingTempFiles.Contains(path))
            .ToArray();
        Assert.Empty(leakedTempFiles);
    }

    [Fact]
    public async Task UploadAsync_SmallLuaFileBelowThreshold_UploadsRawUncompressed()
    {
        using var temporaryDirectory = new TemporaryDirectory();
        const string smallLua = "-- tiny lua file\nFissalRelay_SavedVariables = { ok = true }\n";
        var sourcePath = temporaryDirectory.WriteFile("source/PriceTableNA.lua", smallLua);

        var handler = new CapturingUploadHandler();
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_fixture_token",
            DisplayName = "ChuTest"
        };

        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        var job = new UploadJob
        {
            FileName = "PriceTableNA.lua",
            SourcePath = sourcePath,
            FilePath = sourcePath,
            FileSizeBytes = Encoding.UTF8.GetByteCount(smallLua)
        };

        var ok = await uploader.UploadAsync(job);
        Assert.True(ok, uploader.LastError);

        var captured = Assert.Single(handler.Requests, r => r.RequestUri!.AbsolutePath.EndsWith("/api/relay/v1/files", StringComparison.OrdinalIgnoreCase));
        Assert.False(captured.Headers.ContainsKey("X-Relay-Content-Encoding"));

        var partBytes = ExtractMultipartFileBytes(captured.BodyBytes, captured.ContentType!, out var partHeaderText);
        Assert.Matches(@"filename=""?PriceTableNA\.lua""?", partHeaderText);
        Assert.Equal(smallLua, Encoding.UTF8.GetString(partBytes));
    }

    [Fact]
    public void AppConfig_NormalizeUpdateUrl_MigratesLegacyUpdateCheckEndpoint()
    {
        const string canonical = "https://redfur.ech-o.net/api/relay/v1/update-manifest";
        Assert.Equal(canonical, AppConfig.NormalizeUpdateUrl("https://redfur.ech-o.net/update/check"));
        Assert.Equal(canonical, AppConfig.NormalizeUpdateUrl("http://redfur.ech-o.net/update/check/"));
        Assert.Equal(canonical, AppConfig.NormalizeUpdateUrl("   "));
        Assert.Equal(canonical, AppConfig.NormalizeUpdateUrl(null));
        Assert.Equal("http://127.0.0.1:5101/custom", AppConfig.NormalizeUpdateUrl("http://127.0.0.1:5101/custom"));

        var cfg = new AppConfig
        {
            ServerUrl = "https://redfur.ech-o.net/upload",
            UpdateUrl = "https://redfur.ech-o.net/update/check"
        };
        Assert.True(cfg.IsConfigured());
        Assert.Equal(canonical, cfg.UpdateUrl);
    }

    private static byte[] ExtractMultipartFileBytes(byte[] multipartBody, string contentType, out string partHeaders)
    {
        var mediaType = MediaTypeHeaderValue.Parse(contentType);
        var boundary = mediaType.Parameters.First(p => p.Name.Equals("boundary", StringComparison.OrdinalIgnoreCase))
            .Value!.Trim('"');
        var boundaryBytes = Encoding.ASCII.GetBytes($"--{boundary}");
        var headerEndMarker = "\r\n\r\n"u8.ToArray();

        int searchFrom = 0;
        while (true)
        {
            int start = multipartBody.AsSpan(searchFrom).IndexOf(boundaryBytes);
            if (start < 0) throw new InvalidOperationException("Multipart boundary not found.");
            start += searchFrom + boundaryBytes.Length;

            if (start + 1 < multipartBody.Length && multipartBody[start] == '-' && multipartBody[start + 1] == '-')
                throw new InvalidOperationException("File part not found in multipart payload.");

            if (start + 1 < multipartBody.Length && multipartBody[start] == '\r' && multipartBody[start + 1] == '\n')
                start += 2;

            int headerEndRel = multipartBody.AsSpan(start).IndexOf(headerEndMarker);
            if (headerEndRel < 0) throw new InvalidOperationException("Multipart headers not terminated.");
            int bodyStart = start + headerEndRel + headerEndMarker.Length;
            string headersText = Encoding.UTF8.GetString(multipartBody, start, headerEndRel);

            int nextBoundaryRel = multipartBody.AsSpan(bodyStart).IndexOf(boundaryBytes);
            if (nextBoundaryRel < 0) throw new InvalidOperationException("Closing multipart boundary not found.");
            int bodyEnd = bodyStart + nextBoundaryRel - 2; // strip trailing \r\n before boundary

            if (headersText.Contains("name=\"file\"", StringComparison.Ordinal) || headersText.Contains("name=file", StringComparison.Ordinal))
            {
                partHeaders = headersText;
                return multipartBody.AsSpan(bodyStart, bodyEnd - bodyStart).ToArray();
            }

            searchFrom = bodyStart + nextBoundaryRel;
        }
    }

    private sealed class CapturingUploadHandler : HttpMessageHandler
    {
        public List<CapturedRequest> Requests { get; } = new();

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var headers = new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase);
            foreach (var h in request.Headers)
                headers[h.Key] = h.Value.ToArray();

            var bytes = request.Content != null
                ? await request.Content.ReadAsByteArrayAsync(cancellationToken)
                : Array.Empty<byte>();
            var contentType = request.Content?.Headers.ContentType?.ToString();

            Requests.Add(new CapturedRequest(request.RequestUri, headers, contentType, bytes));
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent("{\"success\":true}", Encoding.UTF8, "application/json")
            };
        }
    }

    private sealed record CapturedRequest(
        Uri? RequestUri,
        Dictionary<string, string[]> Headers,
        string? ContentType,
        byte[] BodyBytes);
}
