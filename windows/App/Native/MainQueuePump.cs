using Microsoft.UI.Dispatching;
using Microsoft.Win32.SafeHandles;

namespace ADBeam;

/// Runs Swift's main queue (where the @MainActor model lives) on the WinUI UI thread.
///
/// libdispatch signals a Win32 event when work is queued on the main queue. A one-shot thread-pool wait on
/// that event posts a drain to the UI thread's DispatcherQueue; the drain re-arms the wait. Work queued during
/// a drain leaves the event set, so the next wait fires at once and nothing is lost.
internal sealed class MainQueuePump : IDisposable
{
    sealed class NativeEvent : WaitHandle
    {
        public NativeEvent(nint handle) => SafeWaitHandle = new SafeWaitHandle(handle, ownsHandle: false);
    }

    readonly DispatcherQueue _queue;
    readonly nint _handle;
    readonly NativeEvent _event;
    readonly bool _resetBeforeDrain;
    RegisteredWaitHandle? _wait;
    bool _disposed;
    long _wakeups;

    public long Wakeups => Interlocked.Read(ref _wakeups);
    public bool? ManualReset { get; }

    public MainQueuePump(DispatcherQueue queue)
    {
        _queue = queue;
        _handle = Native.wadb_main_queue_handle();
        if (_handle == 0) throw new InvalidOperationException("dispatch main queue handle not available");
        _event = new NativeEvent(_handle);
        ManualReset = Native.IsManualReset(_handle);
        // A manual-reset event stays set after the wait fires, so the re-armed wait would fire forever.
        // Resetting *before* draining loses nothing: work queued during the drain sets it again.
        _resetBeforeDrain = ManualReset != false && Environment.GetEnvironmentVariable("WADB_NO_RESET") != "1";
        Drain(); // work queued before the wait existed
        // Diagnostic: WADB_PUMP_TIMER_MS=50 also drains on a timer, to tell a lost wake-up from a stuck model.
        if (int.TryParse(Environment.GetEnvironmentVariable("WADB_PUMP_TIMER_MS"), out int ms) && ms > 0)
        {
            _timer = queue.CreateTimer();
            _timer.Interval = TimeSpan.FromMilliseconds(ms);
            _timer.Tick += (_, _) => Native.wadb_drain_main_queue();
            _timer.Start();
        }
    }

    DispatcherQueueTimer? _timer;

    void Arm()
    {
        if (_disposed) return;
        _wait = ThreadPool.RegisterWaitForSingleObject(_event, OnSignaled, null, Timeout.Infinite, executeOnlyOnce: true);
    }

    void OnSignaled(object? state, bool timedOut)
    {
        Interlocked.Increment(ref _wakeups);
        _queue.TryEnqueue(DispatcherQueuePriority.Normal, Drain);
    }

    void Drain()
    {
        _wait?.Unregister(null);
        _wait = null;
        if (_disposed) return;
        if (_resetBeforeDrain) Native.ResetEvent(_handle);
        Native.wadb_drain_main_queue();
        Arm();
    }

    public void Dispose()
    {
        _disposed = true;
        _timer?.Stop();
        _wait?.Unregister(null);
        _wait = null;
    }
}
