using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.UI.Dispatching;
using Windows.ApplicationModel.DataTransfer;

namespace ADBeam;

/// The model behind the window: one wadb_model, its main-queue pump, the view state and the actions.
///
/// The listener only schedules a refresh; the refresh (a DispatcherQueue turn later, on the UI thread) pulls
/// wadb_view_state, so the UI always shows the model as it is now, never a snapshot older than the user's last
/// keystroke. Every action also schedules a refresh, applied even when the JSON didn't change (a filtered
/// keystroke leaves the draft as it was, but the box still has to drop the character).
internal sealed unsafe class Bridge : IDisposable
{
    readonly DispatcherQueue _queue;
    readonly MainQueuePump _pump;
    GCHandle _self;
    nint _model;
    string? _lastJson;
    bool _refreshQueued, _forceNext;

    public ViewState? State { get; private set; }

    /// True while Changed handlers run: control events raised by bringing controls in line are not user
    /// actions, so Perform ignores them.
    public bool Applying { get; private set; }

    /// Raised on the UI thread with each new state (and again after an action).
    public event Action<ViewState>? Changed;

    public Bridge(DispatcherQueue queue)
    {
        _queue = queue;
        int abi = Native.wadb_abi_version();
        if (abi != Native.AbiVersion)
            throw new InvalidOperationException($"WirelessADBBridge ABI {abi}, this app needs {Native.AbiVersion}");
        nint error = 0;
        _model = Native.wadb_create(out error);
        if (_model == 0)
            throw new InvalidOperationException($"wadb_create: {Native.TakeString(error) ?? "failed"}");
        _pump = new MainQueuePump(queue);
        _self = GCHandle.Alloc(this);
    }

    /// Starts the model and applies the first state at once (before the window shows).
    public void Start()
    {
        Native.wadb_set_listener(_model, &OnViewState, GCHandle.ToIntPtr(_self));
        Native.wadb_start(_model);
        Refresh(force: true);
    }

    [UnmanagedCallersOnly]
    static void OnViewState(nint context, byte* json)
    {
        // Runs inside wadb_drain_main_queue: don't call back into the bridge here.
        try
        {
            if (GCHandle.FromIntPtr(context).Target is Bridge bridge) bridge.ScheduleRefresh(force: false);
        }
        catch (Exception e)
        {
            Program.Log($"listener: {e}");
        }
    }

    void ScheduleRefresh(bool force)
    {
        _forceNext |= force;
        if (_refreshQueued) return;
        _refreshQueued = true;
        _queue.TryEnqueue(DispatcherQueuePriority.Normal, () =>
        {
            _refreshQueued = false;
            bool f = _forceNext;
            _forceNext = false;
            Refresh(f);
        });
    }

    void Refresh(bool force)
    {
        if (_model == 0) return;
        string? json = Native.TakeString(Native.wadb_view_state(_model));
        if (json is null || (!force && json == _lastJson)) return;
        if (json != _lastJson)
        {
            ViewState? state;
            try
            {
                state = JsonSerializer.Deserialize(json, StateJson.Default.ViewState);
            }
            catch (JsonException e)
            {
                Program.Log($"view state doesn't decode: {e.Message}");
                return;
            }
            if (state is null) return;
            _lastJson = json;
            State = state;
        }
        if (State is not { } current) return;
        Trace($"apply draft={current.Code.Draft}");
        Applying = true;
        try
        {
            Changed?.Invoke(current);
        }
        finally
        {
            Applying = false;
        }
    }

    /// Sends one action (see Actions). Results: {"copy"} goes on the clipboard; {"ignored"} (stale id, busy, …)
    /// and {"error"} (JSON the core can't decode: a bug here) only go to the diagnostic log.
    public void Perform(string action)
    {
        if (_model == 0) return;
        if (Applying)
        {
            Trace($"not sent while applying state: {action}");
            return;
        }
        Trace($"perform {action}");
        string? result = Native.TakeString(Native.wadb_perform(_model, action));
        if (result is not null) HandleResult(action, result);
        ScheduleRefresh(force: true);
    }

    static readonly bool Tracing = Environment.GetEnvironmentVariable("ADBEAM_TRACE") == "1";

    /// ADBEAM_TRACE=1: actions and applied drafts in the log (stdout).
    internal static void Trace(string line)
    {
        if (Tracing) Program.Log(line); else System.Diagnostics.Debug.WriteLine(line);
    }

    static void HandleResult(string action, string result)
    {
        try
        {
            using var doc = JsonDocument.Parse(result);
            foreach (var field in doc.RootElement.EnumerateObject())
            {
                string text = field.Value.ValueKind == JsonValueKind.String ? field.Value.GetString() ?? "" : field.Value.ToString();
                switch (field.Name)
                {
                    case "copy":
                        CopyToClipboard(text);
                        break;
                    case "ignored":
                        System.Diagnostics.Debug.WriteLine($"{action} ignored: {text}");
                        break;
                    case "error":
                        Program.Log($"BUG: the core rejected {action}: {text}");
                        System.Diagnostics.Debug.Assert(false, $"the core rejected {action}", text);
                        break;
                    default:
                        Program.Log($"{action}: unknown result {result}");
                        break;
                }
            }
        }
        catch (JsonException)
        {
            Program.Log($"{action}: unreadable result {result}");
        }
    }

    static void CopyToClipboard(string text)
    {
        try
        {
            var package = new DataPackage();
            package.SetText(text);
            Clipboard.SetContent(package);
            Clipboard.Flush(); // keep it after the app quits
        }
        catch (Exception e)
        {
            Program.Log($"clipboard: {e.Message}");
        }
    }

    public void Dispose()
    {
        if (_model == 0) return;
        Changed = null;
        Native.wadb_stop(_model); // also clears the listener
        _pump.Dispose();
        Native.wadb_destroy(_model);
        _model = 0;
        if (_self.IsAllocated) _self.Free();
    }
}
