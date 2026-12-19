using System.Runtime.InteropServices;

namespace ADBeam;

/// WirelessADBBridge.dll (see Sources/WirelessADBBridge/include/wadb.h, ABI 2).
/// All but wadb_abi_version, wadb_free and wadb_qr_modules: UI thread only. `model` is the opaque wadb_model*.
internal static unsafe partial class Native
{
    const string Lib = "WirelessADBBridge";
    internal const int AbiVersion = 2;

    [LibraryImport(Lib)] internal static partial int wadb_abi_version();
    [LibraryImport(Lib)] internal static partial void wadb_free(nint p);

    /// 0 + error (a bridge string, see TakeString) when not called on the UI thread.
    [LibraryImport(Lib)] internal static partial nint wadb_create(out nint error);
    [LibraryImport(Lib)] internal static partial void wadb_start(nint model);
    [LibraryImport(Lib)] internal static partial void wadb_stop(nint model);
    [LibraryImport(Lib)] internal static partial void wadb_destroy(nint model);

    [LibraryImport(Lib)] internal static partial nint wadb_main_queue_handle();
    [LibraryImport(Lib)] internal static partial void wadb_drain_main_queue();

    [LibraryImport(Lib)] internal static partial void wadb_set_listener(nint model, delegate* unmanaged<nint, byte*, void> cb, nint context);
    [LibraryImport(Lib)] internal static partial nint wadb_view_state(nint model);

    /// 0 = done; else {"error":..}, {"ignored":..} or {"copy":..} (TakeString it).
    [LibraryImport(Lib, StringMarshalling = StringMarshalling.Utf8)]
    internal static partial nint wadb_perform(nint model, string actionJson);

    /// size*size bytes, row-major, 1 = dark, no quiet zone; 0 for empty text. Any thread.
    [LibraryImport(Lib, StringMarshalling = StringMarshalling.Utf8)]
    internal static partial byte* wadb_qr_modules(string text, out int size);

    /// Takes ownership of a string the bridge returned (null for 0).
    internal static string? TakeString(nint p)
    {
        if (p == 0) return null;
        try { return Marshal.PtrToStringUTF8(p); } finally { wadb_free(p); }
    }

    /// The QR modules of text (see wadb_qr_modules), or (0, empty).
    internal static (int Size, byte[] Modules) QrModules(string text)
    {
        byte* p = wadb_qr_modules(text, out int size);
        if (p == null) return (0, []);
        try { return (size, new ReadOnlySpan<byte>(p, size * size).ToArray()); } finally { wadb_free((nint)p); }
    }

    [LibraryImport("kernel32", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    internal static partial bool ResetEvent(nint handle);

    [LibraryImport("kernel32")] internal static partial uint GetCurrentThreadId();

    [StructLayout(LayoutKind.Sequential)]
    internal struct EventBasicInformation { public int EventType; public int EventState; }

    [LibraryImport("ntdll")]
    private static partial int NtQueryEvent(nint handle, int infoClass, out EventBasicInformation info, int length, out int returned);

    /// true = manual-reset (NotificationEvent), false = auto-reset (SynchronizationEvent), null = unknown.
    internal static bool? IsManualReset(nint handle)
    {
        int status = NtQueryEvent(handle, 0, out var info, sizeof(EventBasicInformation), out _);
        return status == 0 ? info.EventType == 0 : null;
    }
}
