using System.Net;
using System.Text.Json;
using RedfurSync;
using Xunit;

namespace RedfurSync.Tests;

public sealed class PairingAndAssistantTests
{
    [Fact]
    public async Task PairAsync_WithEmptyPairingCodeAndDeviceToken_ReturnsAlreadyPaired()
    {
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_verified_token_abc",
            PairingCode = string.Empty,
        };

        var handler = new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)));
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        var (ok, message) = await uploader.PairAsync(TestContext.Current.CancellationToken);

        Assert.True(ok);
        Assert.Equal("Already paired", message);
        Assert.Empty(handler.Requests); // Did not make a dummy HTTP request
    }

    [Fact]
    public async Task PairAsync_WithPairingCode_ExchangesForDeviceToken()
    {
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            PairingCode = "744424",
        };

        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            Assert.Equal(HttpMethod.Post, req.Method);
            Assert.Equal("https://relay.invalid/api/relay/v1/pair", req.RequestUri?.ToString());
            var json = JsonSerializer.Serialize(new { token = "rfr_mock_token_abc123" });
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Created)
            {
                Content = new StringContent(json, System.Text.Encoding.UTF8, "application/json")
            });
        });

        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        var (ok, message) = await uploader.PairAsync(TestContext.Current.CancellationToken);

        Assert.True(ok);
        Assert.Contains("paired successfully", message, StringComparison.OrdinalIgnoreCase);
        Assert.Equal("rfr_mock_token_abc123", config.DeviceToken);
        Assert.Empty(config.PairingCode);
    }

    [Fact]
    public async Task AskFissalAsync_WithDeviceToken_SendsBearerHeaderAndReturnsModel()
    {
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = "rfr_device_token_xyz",
        };

        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            Assert.Equal(HttpMethod.Post, req.Method);
            Assert.Equal("https://relay.invalid/api/relay/v1/assistant", req.RequestUri?.ToString());
            Assert.Equal("Bearer", req.Headers.Authorization?.Scheme);
            Assert.Equal("rfr_device_token_xyz", req.Headers.Authorization?.Parameter);

            var json = JsonSerializer.Serialize(new { text = "Purrs warmly, all gears mesh!", model = "gemini-3.8-flash" });
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(json, System.Text.Encoding.UTF8, "application/json")
            });
        });

        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        var (ok, reply, model) = await uploader.AskFissalAsync("Status report?", cancellationToken: TestContext.Current.CancellationToken);

        Assert.True(ok);
        Assert.Equal("Purrs warmly, all gears mesh!", reply);
        Assert.Equal("gemini-3.8-flash", model);
    }

    [Fact]
    public async Task AskFissalAsync_WithNoDeviceToken_FailsPreflightWithoutNetwork()
    {
        var config = new AppConfig
        {
            ServerUrl = "https://relay.invalid/upload",
            DeviceToken = string.Empty,
        };

        var handler = new FakeHttpMessageHandler((_, _) => Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)));
        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));

        var (ok, reply, _) = await uploader.AskFissalAsync("Hello?", cancellationToken: TestContext.Current.CancellationToken);

        Assert.False(ok);
        Assert.Contains("Pair Fissal Relay", reply);
        Assert.Empty(handler.Requests);
    }

    [Fact]
    public void AppConfigSave_WhenStandaloneInstanceWithoutStoragePath_DoesNotTouchProductionConfig()
    {
        var standalone = new AppConfig
        {
            ServerUrl = "https://isolated.test/upload",
            DisplayName = "IsolatedUnitTestName",
        };
        standalone.Save();
        Assert.NotEqual("IsolatedUnitTestName", AppConfig.Instance.DisplayName);
    }

    [Fact]
    public async Task PairAsync_WhenAlreadyPairedButNewPairingCodeEntered_RePairsWithServer()
    {
        var config = new AppConfig
        {
            ServerUrl = "http://redfur.ech-o.net/upload",
            DeviceToken = "rfr_old_stale_token",
            PairingCode = " 884-219 ",
            DisplayName = "Discord @Chu",
        };

        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            Assert.Equal(HttpMethod.Post, req.Method);
            Assert.Equal("https://redfur.ech-o.net/api/relay/v1/pair", req.RequestUri?.ToString());
            var json = JsonSerializer.Serialize(new { token = "rfr_new_chu_token" });
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Created)
            {
                Content = new StringContent(json, System.Text.Encoding.UTF8, "application/json")
            });
        });

        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        var (ok, message) = await uploader.PairAsync(TestContext.Current.CancellationToken);

        Assert.True(ok);
        Assert.Equal("rfr_new_chu_token", config.DeviceToken);
        Assert.Empty(config.PairingCode);
        Assert.Single(handler.Requests);
    }

    [Fact]
    public async Task EnrollAnonymousAsync_EnrollsWithServerAndStoresAnonToken()
    {
        var config = new AppConfig
        {
            ServerUrl = "https://redfur.ech-o.net/upload",
            DeviceToken = string.Empty,
            PairingCode = string.Empty,
        };

        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            Assert.Equal(HttpMethod.Post, req.Method);
            Assert.Equal("https://redfur.ech-o.net/api/relay/v1/pair/anonymous", req.RequestUri?.ToString());
            var json = JsonSerializer.Serialize(new { token = "rfr_anon_test_token_123", anonymous = true });
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Created)
            {
                Content = new StringContent(json, System.Text.Encoding.UTF8, "application/json")
            });
        });

        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        var (ok, message) = await uploader.EnrollAnonymousAsync(TestContext.Current.CancellationToken);

        Assert.True(ok);
        Assert.True(config.IsAnonymousToken);
        Assert.Equal("rfr_anon_test_token_123", config.DeviceToken);
        Assert.Contains("Anonymous", message);
    }

    [Fact]
    public async Task PairAsync_WhenUpgradingFromAnonymousToken_SendsBearerHeaderAndClearsSyncedHashes()
    {
        var config = new AppConfig
        {
            ServerUrl = "https://redfur.ech-o.net/upload",
            DeviceToken = "rfr_anon_existing_123",
            PairingCode = "654321",
            DisplayName = "its_chu",
        };
        config.SyncedFileHashes["C:\\fake\\FissalRelay.lua"] = "deadbeef";

        var handler = new FakeHttpMessageHandler((req, _) =>
        {
            Assert.Equal(HttpMethod.Post, req.Method);
            Assert.Equal("https://redfur.ech-o.net/api/relay/v1/pair", req.RequestUri?.ToString());
            Assert.Equal("Bearer", req.Headers.Authorization?.Scheme);
            Assert.Equal("rfr_anon_existing_123", req.Headers.Authorization?.Parameter);
            var json = JsonSerializer.Serialize(new { token = "rfr_verified_chu_999" });
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Created)
            {
                Content = new StringContent(json, System.Text.Encoding.UTF8, "application/json")
            });
        });

        using var uploader = new UploadService(config, handler, FakeHttpMessageHandler.Returning(HttpStatusCode.OK));
        var (ok, _) = await uploader.PairAsync(TestContext.Current.CancellationToken);

        Assert.True(ok);
        Assert.False(config.IsAnonymousToken);
        Assert.Equal("rfr_verified_chu_999", config.DeviceToken);
        Assert.Empty(config.SyncedFileHashes);
    }
}
