using System;
using System.Collections.Generic;
using System.IO;
using System.Text.Json;
using System.Threading.Tasks;
using RedfurSync;
using Xunit;

namespace RedfurSync.Tests;

[Collection("Serial")]
public sealed class FissalHarnessServiceTests
{
    [Fact]
    public void Execute_ValidSetting_PersistsToDiskAndCleansRecoveryBackup()
    {
        using var tmp = new TemporaryDirectory();
        var cfgPath = Path.Combine(tmp.Path, "config.json");
        var cfg = new AppConfig { StoragePath = cfgPath, DebounceMs = 2000, AppScale = 1.0f };
        Assert.True(cfg.Save());

        var harness = new FissalHarnessService(cfg);
        var (ok, msg) = harness.Execute("{\"action\":\"set_setting\",\"setting\":\"DebounceMs\",\"value\":\"5000\",\"reason\":\"slower disk\"}");

        Assert.True(ok);
        Assert.Contains("5000", msg, StringComparison.Ordinal);
        Assert.Equal(5000, cfg.DebounceMs);
        Assert.Equal("5000", harness.GetCurrentSettingValue("DebounceMs"));

        // Verify persisted on disk and recovery backups cleaned up
        var reloaded = JsonSerializer.Deserialize<AppConfig>(File.ReadAllText(cfgPath));
        Assert.NotNull(reloaded);
        Assert.Equal(5000, reloaded!.DebounceMs);
        Assert.Empty(Directory.GetFiles(tmp.Path, "config.fissal-recovery.*.json"));
    }

    [Fact]
    public void Execute_AppScaleBounds_Enforces075To175()
    {
        using var tmp = new TemporaryDirectory();
        var cfgPath = Path.Combine(tmp.Path, "config.json");
        var cfg = new AppConfig { StoragePath = cfgPath, AppScale = 1.0f };
        Assert.True(cfg.Save());
        var harness = new FissalHarnessService(cfg);

        var (okTooLow, _) = harness.Execute("{\"action\":\"set_setting\",\"setting\":\"AppScale\",\"value\":\"0.74\"}");
        Assert.False(okTooLow);
        Assert.Equal(1.0f, cfg.AppScale);

        var (okTooHigh, _) = harness.Execute("{\"action\":\"set_setting\",\"setting\":\"AppScale\",\"value\":\"1.76\"}");
        Assert.False(okTooHigh);
        Assert.Equal(1.0f, cfg.AppScale);

        var (okMin, _) = harness.Execute("{\"action\":\"set_setting\",\"setting\":\"AppScale\",\"value\":\"0.75\"}");
        Assert.True(okMin);
        Assert.Equal(0.75f, cfg.AppScale);

        var (okMax, _) = harness.Execute("{\"action\":\"set_setting\",\"setting\":\"AppScale\",\"value\":\"1.75\"}");
        Assert.True(okMax);
        Assert.Equal(1.75f, cfg.AppScale);
    }

    [Fact]
    public void Execute_RejectsReservedDisplayNameAndUnsupportedSetting()
    {
        using var tmp = new TemporaryDirectory();
        var cfgPath = Path.Combine(tmp.Path, "config.json");
        var cfg = new AppConfig { StoragePath = cfgPath, DisplayName = "Merchant" };
        Assert.True(cfg.Save());
        var harness = new FissalHarnessService(cfg);

        var (okReserved, _) = harness.Execute("{\"action\":\"set_setting\",\"setting\":\"DisplayName\",\"value\":\"Echo\"}");
        Assert.False(okReserved);
        Assert.Equal("Merchant", cfg.DisplayName);

        var (okUnsupported, _) = harness.Execute("{\"action\":\"set_setting\",\"setting\":\"ServerUrl\",\"value\":\"https://evil.invalid\"}");
        Assert.False(okUnsupported);
    }

    [Fact]
    public void Execute_WhenSaveFails_RollsBackInMemoryConfigAndStartupDelegate()
    {
        using var tmp = new TemporaryDirectory();
        // Directory as file path causes AppConfig.Save() to return false deterministically
        var blockedPath = tmp.CreateDirectory("blocked-config");
        var cfg = new AppConfig { StoragePath = blockedPath, RunOnStartup = false };
        var startupCalls = new List<bool>();
        var harness = new FissalHarnessService(cfg, enabled => startupCalls.Add(enabled));

        var prevReporter = AppConfig.FaultReporter;
        try
        {
            AppConfig.FaultReporter = (_, _) => { };
            var (ok, msg) = harness.Execute("{\"action\":\"set_setting\",\"setting\":\"RunOnStartup\",\"value\":\"true\"}");

            Assert.False(ok);
            Assert.Contains("restored", msg, StringComparison.OrdinalIgnoreCase);
            Assert.False(cfg.RunOnStartup);
            Assert.Equal(new[] { true, false }, startupCalls);
        }
        finally
        {
            AppConfig.FaultReporter = prevReporter;
        }
    }

    [Fact]
    public async Task ExecuteAsync_DisplayNameChange_PropagatesToServerDelegate()
    {
        using var tmp = new TemporaryDirectory();
        var cfgPath = Path.Combine(tmp.Path, "config.json");
        var cfg = new AppConfig { StoragePath = cfgPath, DisplayName = "OldCourier" };
        Assert.True(cfg.Save());

        string? propagatedLabel = null;
        var harness = new FissalHarnessService(
            cfg,
            propagateDisplayNameAsync: label =>
            {
                propagatedLabel = label;
                return Task.FromResult(true);
            });

        var (ok, msg) = await harness.ExecuteAsync(
            "{\"action\":\"set_setting\",\"setting\":\"DisplayName\",\"value\":\"KhajiitTrader\"}",
            TestContext.Current.CancellationToken);

        Assert.True(ok);
        Assert.Equal("KhajiitTrader", cfg.DisplayName);
        Assert.Equal("KhajiitTrader", propagatedLabel);
        Assert.DoesNotContain("will retry", msg, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public async Task ExecuteAsync_DisplayNameChange_WhenPropagationFails_StillSucceedsLocallyWithNotice()
    {
        using var tmp = new TemporaryDirectory();
        var cfgPath = Path.Combine(tmp.Path, "config.json");
        var cfg = new AppConfig { StoragePath = cfgPath, DisplayName = "OldCourier" };
        Assert.True(cfg.Save());

        var harness = new FissalHarnessService(
            cfg,
            propagateDisplayNameAsync: _ => Task.FromResult(false));

        var (ok, msg) = await harness.ExecuteAsync(
            "{\"action\":\"set_setting\",\"setting\":\"DisplayName\",\"value\":\"NewCourier\"}",
            TestContext.Current.CancellationToken);

        Assert.True(ok);
        Assert.Equal("NewCourier", cfg.DisplayName);
        Assert.Contains("Saved locally", msg, StringComparison.OrdinalIgnoreCase);
    }
}
