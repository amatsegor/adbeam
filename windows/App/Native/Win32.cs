using System.Runtime.InteropServices;

namespace ADBeam;

/// The few things done straight through Win32.
internal static unsafe partial class Win32
{
    // TEMPORARY: the Open dialog's file-type names are not in ViewState.texts yet (reported to the parent).
    const string FilterAdb = "adb (adb.exe)";
    const string FilterPrograms = "Programs (*.exe)";
    const string FilterAll = "All files";

    /// Asks for adb.exe with the classic Open dialog (GetOpenFileNameW). Not FileOpenPicker: that fails in an
    /// elevated process, and the new Microsoft.Windows.Storage.Pickers can't start in a given folder.
    /// Returns the chosen path, or null when cancelled.
    public static string? ChooseAdb(nint owner, string title)
    {
        string filter = $"{FilterAdb}\0adb.exe\0{FilterPrograms}\0*.exe\0{FilterAll}\0*.*\0\0";
        string? localAppData = Environment.GetEnvironmentVariable("LOCALAPPDATA");
        string? sdk = localAppData is null ? null : Path.Combine(localAppData, "Android", "Sdk", "platform-tools");
        string initialDir = sdk is not null && Directory.Exists(sdk) ? sdk : "";

        const int capacity = 32768;
        char[] file = new char[capacity];
        fixed (char* pFilter = filter)
        fixed (char* pTitle = title)
        fixed (char* pInitial = initialDir)
        fixed (char* pFile = file)
        {
            var ofn = new OPENFILENAMEW
            {
                lStructSize = (uint)sizeof(OPENFILENAMEW),
                hwndOwner = owner,
                lpstrFilter = (nint)pFilter,
                lpstrFile = (nint)pFile,
                nMaxFile = capacity,
                lpstrTitle = title.Length > 0 ? (nint)pTitle : 0,
                lpstrInitialDir = initialDir.Length > 0 ? (nint)pInitial : 0,
                Flags = OFN_FILEMUSTEXIST | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR | OFN_EXPLORER,
            };
            if (!GetOpenFileNameW(&ofn)) return null;
            return new string(pFile);
        }
    }

    const uint OFN_PATHMUSTEXIST = 0x00000800;
    const uint OFN_FILEMUSTEXIST = 0x00001000;
    const uint OFN_NOCHANGEDIR = 0x00000008;
    const uint OFN_EXPLORER = 0x00080000;

    [StructLayout(LayoutKind.Sequential)]
    struct OPENFILENAMEW
    {
        public uint lStructSize;
        public nint hwndOwner;
        public nint hInstance;
        public nint lpstrFilter;
        public nint lpstrCustomFilter;
        public uint nMaxCustFilter;
        public uint nFilterIndex;
        public nint lpstrFile;
        public uint nMaxFile;
        public nint lpstrFileTitle;
        public uint nMaxFileTitle;
        public nint lpstrInitialDir;
        public nint lpstrTitle;
        public uint Flags;
        public ushort nFileOffset;
        public ushort nFileExtension;
        public nint lpstrDefExt;
        public nint lCustData;
        public nint lpfnHook;
        public nint lpTemplateName;
        public nint pvReserved;
        public uint dwReserved;
        public uint FlagsEx;
    }

    [LibraryImport("comdlg32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetOpenFileNameW(OPENFILENAMEW* ofn);

    [LibraryImport("user32.dll")]
    internal static partial uint GetDpiForWindow(nint hwnd);

    /// Loads a DLL by full path, looking for the DLLs it imports in its own folder first, then the exe's folder
    /// and System32. Plain LoadLibrary would only look next to the exe, and a single-file build runs from an
    /// extraction folder (AppContext.BaseDirectory) elsewhere: that's where the bridge's Swift runtime DLLs are.
    internal static void LoadLibraryWithDependencies(string path)
    {
        const uint LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR = 0x100, LOAD_LIBRARY_SEARCH_DEFAULT_DIRS = 0x1000;
        if (LoadLibraryExW(path, 0, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS) != 0) return;
        int error = Marshal.GetLastPInvokeError();
        throw new DllNotFoundException($"{path}: {new System.ComponentModel.Win32Exception(error).Message} (0x{error:X})");
    }

    [LibraryImport("kernel32.dll", StringMarshalling = StringMarshalling.Utf16, SetLastError = true)]
    private static partial nint LoadLibraryExW(string fileName, nint file, uint flags);

    /// adb is a console program. A GUI process has no console, so every adb it starts would open (flash) a
    /// console window of its own. With a console of our own that has no window, children inherit it instead.
    /// Windows 11 24H2+: AllocConsoleWithOptions(NO_WINDOW); older: AllocConsole, then hide its window.
    internal static void AttachWindowlessConsole()
    {
        if (GetConsoleWindow() != 0) return; // started with a console already (e.g. from a terminal)
        if (NativeLibrary.TryGetExport(NativeLibrary.Load("kernel32.dll"), "AllocConsoleWithOptions", out nint alloc))
        {
            var options = new AllocConsoleOptions { mode = 2 /* ALLOC_CONSOLE_MODE_NO_WINDOW */ };
            int result;
            int hr = ((delegate* unmanaged<AllocConsoleOptions*, int*, int>)alloc)(&options, &result);
            if (hr >= 0) return;
        }
        if (AllocConsole()) ShowWindow(GetConsoleWindow(), 0 /* SW_HIDE */);
    }

    [StructLayout(LayoutKind.Sequential)]
    struct AllocConsoleOptions
    {
        public int mode;
        public int useShowWindow;
        public ushort showWindow;
    }

    [LibraryImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool AllocConsole();

    [LibraryImport("kernel32.dll")]
    private static partial nint GetConsoleWindow();

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool ShowWindow(nint hwnd, int command);
}
