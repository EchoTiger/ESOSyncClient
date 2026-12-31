using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;
using RedfurSync;
using Xunit;

namespace RedfurSync.Tests;

public sealed class ProgressStreamTests
{
    [Fact]
    public async Task SeekAndPositionRewind_ResetsBytesReadCounterAndReportsRewoundProgress()
    {
        var data = new byte[128 * 1024];
        using var mem = new MemoryStream(data);
        var reports = new List<float>();
        await using var stream = new ProgressStream(mem, data.Length, p => reports.Add(p));

        var buf = new byte[65536];
        int firstRead = await stream.ReadAsync(buf, 0, buf.Length, TestContext.Current.CancellationToken);
        Assert.Equal(65536, firstRead);
        Assert.True(reports.Count > 0);
        Assert.InRange(reports[^1], 0.49f, 0.51f);

        // Rewind via Seek(0, SeekOrigin.Begin) must reset counter back to 0% instead of climbing past 100%
        long pos = stream.Seek(0, SeekOrigin.Begin);
        Assert.Equal(0, pos);
        Assert.Equal(0f, reports[^1]);

        int secondRead = await stream.ReadAsync(buf, 0, buf.Length, TestContext.Current.CancellationToken);
        Assert.Equal(65536, secondRead);
        Assert.InRange(reports[^1], 0.49f, 0.51f);

        // Rewind via Position setter to 25% must report 0.25f and advance accurately to 0.75f
        stream.Position = data.Length / 4;
        Assert.InRange(reports[^1], 0.24f, 0.26f);

        int thirdRead = await stream.ReadAsync(buf, 0, buf.Length, TestContext.Current.CancellationToken);
        Assert.Equal(65536, thirdRead);
        Assert.InRange(reports[^1], 0.74f, 0.76f);
    }

    [Fact]
    public void Read_ToEnd_ReportsFullProgressOnePointZero()
    {
        var data = new byte[1024];
        using var mem = new MemoryStream(data);
        float last = 0f;
        using var stream = new ProgressStream(mem, data.Length, p => last = p);

        var buf = new byte[2048];
        int total = 0;
        int n;
        while ((n = stream.Read(buf, 0, buf.Length)) > 0)
            total += n;

        Assert.Equal(1024, total);
        Assert.Equal(1.0f, last);
    }
}
