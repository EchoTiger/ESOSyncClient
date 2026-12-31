using System;
using System.Diagnostics;
using System.IO;
using System.Threading;
using System.Threading.Tasks;

namespace RedfurSync
{
    /// <summary>
    /// Wraps a readable stream and fires a throttled progress callback as bytes are read.
    /// Overrides both sync and async read methods to avoid sync-over-async overhead in HttpClient.
    /// </summary>
    public class ProgressStream : Stream
    {
        private readonly Stream _inner;
        private readonly long _totalLength;
        private readonly Action<float> _onProgress;
        private long _bytesRead = 0;
        // Throttle progress callbacks to ~64KB or 16ms to avoid UI churn on fast reads
        private long _bytesSinceLastReport = 0;
        private readonly Stopwatch _sw = Stopwatch.StartNew();

        public ProgressStream(Stream inner, long totalLength, Action<float> onProgress)
        {
            _inner = inner;
            _totalLength = totalLength;
            _onProgress = onProgress;
        }

        private void RecordRead(int n)
        {
            if (n <= 0) return;
            _bytesRead += n;
            _bytesSinceLastReport += n;
            if (_totalLength > 0)
            {
                bool shouldReport = _bytesSinceLastReport >= 65536 || _sw.ElapsedMilliseconds >= 16 || _bytesRead >= _totalLength;
                if (shouldReport)
                {
                    _onProgress(Math.Clamp((float)_bytesRead / _totalLength, 0f, 1f));
                    _bytesSinceLastReport = 0;
                    _sw.Restart();
                }
            }
        }

        public override int Read(byte[] buffer, int offset, int count)
        {
            int n = _inner.Read(buffer, offset, count);
            RecordRead(n);
            return n;
        }

        public override int Read(Span<byte> buffer)
        {
            int n = _inner.Read(buffer);
            RecordRead(n);
            return n;
        }

        public override async Task<int> ReadAsync(byte[] buffer, int offset, int count, CancellationToken cancellationToken)
        {
            int n = await _inner.ReadAsync(buffer, offset, count, cancellationToken).ConfigureAwait(false);
            RecordRead(n);
            return n;
        }

        public override async ValueTask<int> ReadAsync(Memory<byte> buffer, CancellationToken cancellationToken = default)
        {
            int n = await _inner.ReadAsync(buffer, cancellationToken).ConfigureAwait(false);
            RecordRead(n);
            return n;
        }

        public override bool CanRead  => _inner.CanRead;
        public override bool CanSeek  => _inner.CanSeek;
        public override bool CanWrite => false;
        public override long Length   => _inner.Length;

        public override long Position
        {
            get => _inner.Position;
            set
            {
                _inner.Position = value;
                SyncReadCounterToPosition(_inner.Position);
            }
        }

        public override void Flush() => _inner.Flush();

        public override long Seek(long offset, SeekOrigin origin)
        {
            long pos = _inner.Seek(offset, origin);
            SyncReadCounterToPosition(pos);
            return pos;
        }

        private void SyncReadCounterToPosition(long pos)
        {
            _bytesRead = Math.Max(0, pos);
            _bytesSinceLastReport = 0;
            _sw.Restart();
            if (_totalLength > 0)
            {
                _onProgress(Math.Clamp((float)_bytesRead / _totalLength, 0f, 1f));
            }
        }
        public override void SetLength(long value) => _inner.SetLength(value);
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();

        protected override void Dispose(bool disposing)
        {
            if (disposing) _inner.Dispose();
            base.Dispose(disposing);
        }

        public override ValueTask DisposeAsync() => _inner.DisposeAsync();
    }
}
