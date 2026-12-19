using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace ADBeam;

public static class Program
{
    /// Diagnostics: stdout (seen when started from a console) and the debugger's output.
    public static void Log(string line)
    {
        string stamped = $"{DateTime.Now:HH:mm:ss.fff} [tid {Native.GetCurrentThreadId()}] {line}";
        Console.WriteLine(stamped);
        System.Diagnostics.Debug.WriteLine(stamped);
    }

    [STAThread]
    static int Main(string[] args)
    {
        // First thing on the thread that becomes the UI thread: loading the bridge loads dispatch.dll,
        // swiftCore and Foundation, which take this thread as their main thread. Its Swift runtime DLLs sit next
        // to it, which in a single-file build is the extraction folder, not the exe's (see Win32).
        Win32.LoadLibraryWithDependencies(Path.Combine(AppContext.BaseDirectory, "WirelessADBBridge.dll"));
        Log($"bridge loaded, abi {Native.wadb_abi_version()}");
        Win32.AttachWindowlessConsole(); // after the first Log: Console.Out stays where it was redirected

        WinRT.ComWrappersSupport.InitializeComWrappers();
        Application.Start(p =>
        {
            SynchronizationContext.SetSynchronizationContext(
                new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            _ = new App();
        });
        Log("exit");
        return 0;
    }
}
