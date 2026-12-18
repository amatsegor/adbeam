import Foundation
@testable import WirelessADBCore

/// Throwaway programs that stand in for adb in tests: a bash script, or on Windows a batch file.
enum StandInAdb {
    /// Writes the stand-in at `url` and returns the path to run.
    ///
    /// On Windows only .exe files run as programs, and the app looks for `adb.exe`. With `wrapInExe`, the batch
    /// file goes to `<url>.cmd` and a copy of the `cmd-shim` test helper to `<url>.exe`, which runs it; the .exe's
    /// path is returned. Without it, the batch file is written as `<url>.cmd` and that path is returned.
    /// `executable: false` writes something that exists but can't be run.
    @discardableResult
    static func write(at url: URL, posix: String, windows: String, wrapInExe: Bool = true,
                      executable: Bool = true) throws -> String {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(Windows)
        let batch = "@echo off\r\n" + windows.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n"
        let cmd = url.appendingPathExtension("cmd")
        try ADB.write(Data(batch.utf8), to: cmd) // see ADB.spawnLock
        guard wrapInExe else { return cmd.nativePath }
        let exe = url.appendingPathExtension("exe")
        if executable {
            guard let shim = CmdShim.path else { throw CocoaError(.fileNoSuchFile) }
            try? FileManager.default.removeItem(at: exe)
            try ADB.excludingFileWrites { try FileManager.default.copyItem(atPath: shim, toPath: exe.nativePath) }
        } else {
            try ADB.write(Data("not a program".utf8), to: exe)
        }
        return exe.nativePath
        #else
        try "#!/bin/bash\n\(posix)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: url.path)
        return url.path
        #endif
    }
}

#if os(Windows)
/// The `cmd-shim` helper built next to the tests (Windows only; see the root Package.swift).
enum CmdShim {
    static let path: String? = {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let build = root.appendingPathComponent(".build")
        return ["debug/cmd-shim.exe", "aarch64-unknown-windows-msvc/debug/cmd-shim.exe", "x86_64-unknown-windows-msvc/debug/cmd-shim.exe"]
            .map { build.appendingPathComponent($0).nativePath }
            .first { FileManager.default.fileExists(atPath: $0) }
    }()
}
#endif

extension URL {
    /// The path as this OS writes it (`C:\…` on Windows, where `.path` gives `/C:/…`).
    var nativePath: String { withUnsafeFileSystemRepresentation { String(cString: $0!) } }
}

extension String {
    /// With Windows line endings turned into `\n`.
    var lf: String { replacingOccurrences(of: "\r\n", with: "\n") }
}
