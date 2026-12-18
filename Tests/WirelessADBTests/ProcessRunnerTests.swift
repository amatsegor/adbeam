import Foundation
import Testing
@testable import WirelessADBCore

/// Exercises the real Process-based runner with throwaway shell scripts standing in for adb.
@Suite("Running adb as a process")
final class ProcessRunnerTests {
    let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("wadb-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    /// A throwaway stand-in for adb: a bash script, or on Windows a batch file (`posix` / `windows` bodies).
    func script(_ name: String, posix: String, windows: String) throws -> String {
        try StandInAdb.write(at: dir.appendingPathComponent(name), posix: posix, windows: windows, wrapInExe: false)
    }

    @Test func capturesStdoutStderrAndStatus() async throws {
        let path = try script("adb", posix: #"echo "out: $*"; echo "err" >&2; exit 3"#,
                              windows: "echo out: %*\n>&2 echo err\nexit /b 3")
        #if os(Windows)
        // A batch file sees its arguments through cmd.exe's own parsing, so only plain ones here; the end-to-end
        // tests pass arguments to a real .exe (fake-adb).
        let args = ["pair", "1.2.3.4:5", "p@ssw0rd"]
        #else
        let args = ["pair", "1.2.3.4:5", "p@ss;w*rd"]
        #endif
        let r = await ProcessADB(path: path).run(args, timeout: 5)
        #expect(r.status == 3)
        #expect(r.stdout.lf == "out: \(args.joined(separator: " "))\n") // arguments are passed verbatim, no shell
        #expect(r.stderr.lf == "err\n")
    }

    @Test func largeOutputDoesNotDeadlock() async throws {
        let path = try script("adb",
            posix: "head -c 1000000 /dev/zero | tr '\\0' 'a'; head -c 500000 /dev/zero | tr '\\0' 'b' >&2",
            windows: #"powershell -NoProfile -Command "[Console]::Out.Write('a' * 1000000); [Console]::Error.Write('b' * 500000)""#)
        let r = await ProcessADB(path: path).run([], timeout: 20)
        #expect(r.stdout.count == 1_000_000)
        #expect(r.stderr.count == 500_000)
    }

    @Test func hangingCommandIsKilledAtTimeout() async throws {
        #if os(Windows)
        // A program that hangs by itself: killing a batch file would leave its children holding the pipes.
        let path = ADB.path(ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows", "System32", "PING.EXE")
        let args = ["-n", "30", "127.0.0.1"]
        #else
        let path = try script("adb", posix: "exec sleep 30", windows: "")
        let args: [String] = []
        #endif
        let start = Date()
        let r = await ProcessADB(path: path).run(args, timeout: 0.5)
        #expect(Date().timeIntervalSince(start) < 5)
        #expect(r.status == ADB.timedOutStatus)
    }

    #if os(Windows)
    /// An adb command that auto-starts the server leaves the server holding the pipes' write ends: once the command
    /// has exited, run must not wait for an EOF that only comes when the server quits. (On macOS and Linux the
    /// server doesn't keep them, and a background child that did would rightly be waited for, so Windows only.)
    @Test func returnsWhenAGrandchildKeepsThePipesOpen() async throws {
        // `start /b` children inherit cmd's handle table, pipes included, even with their output sent to NUL.
        let path = try script("adb", posix: "", windows: """
            echo started
            >&2 echo warn
            start /b "" %SystemRoot%\\System32\\PING.EXE -n 20 127.0.0.1 >nul 2>&1
            exit /b 4
            """)
        let start = Date()
        let r = await ProcessADB(path: path).run(["start-server"], timeout: 15)
        #expect(Date().timeIntervalSince(start) < 5)
        #expect(r.status == 4)
        #expect(r.stdout.lf == "started\n")
        #expect(r.stderr.lf == "warn\n")
    }
    #endif

    @Test func missingExecutable() async {
        let r = await ProcessADB(path: "/nonexistent/adb").run(["version"], timeout: 5)
        #expect(r.status == -1)
        #expect(!r.stderr.isEmpty)
    }

    @Test func readsServerLogWrittenAfterMark() async throws {
        let log = dir.appendingPathComponent("adb.501.log")
        try ADB.write(Data("old line\n".utf8), to: log)
        let adb = ProcessADB(path: "/usr/bin/true", logPath: log.path)
        let mark = await adb.serverLogMark()

        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("Unable to decrypt data\n".utf8))
        try handle.close()

        #expect(await adb.serverLog(since: mark) == "Unable to decrypt data\n")
    }

    @Test func serverLogAfterServerRestartTruncatedIt() async throws {
        let log = dir.appendingPathComponent("adb.501.log")
        try ADB.write(Data(String(repeating: "x", count: 1000).utf8), to: log)
        let adb = ProcessADB(path: "/usr/bin/true", logPath: log.path)
        let mark = await adb.serverLogMark()
        try ADB.write(Data("--- adb starting ---\n".utf8), to: log)
        #expect(await adb.serverLog(since: mark) == "--- adb starting ---\n")
    }

    @Test func missingServerLog() async {
        let adb = ProcessADB(path: "/usr/bin/true", logPath: "/nonexistent/adb.log")
        #expect(await adb.serverLogMark() == 0)
        #expect(await adb.serverLog(since: 0) == "")
    }

    @Test func searchesThePathTheAppGot() {
        let sep = ADB.executableName.hasSuffix(".exe") ? ";" : ":"
        let paths = ADB.candidatePaths(custom: nil, shellPath: { nil },
                                       environment: ["PATH": ["one", "two"].joined(separator: sep)], home: "h")
        #expect(paths.prefix(2) == [ADB.path("one", ADB.executableName), ADB.path("two", ADB.executableName)])
    }

    #if os(macOS)
    @Test func candidateOrder() {
        let paths = ADB.candidatePaths(
            custom: "/custom/adb",
            shellPath: { "/opt/homebrew/bin/adb" },
            environment: ["ANDROID_HOME": "/sdk"],
            home: "/Users/me")
        #expect(paths == [
            "/custom/adb",
            "/opt/homebrew/bin/adb",
            "/sdk/platform-tools/adb",
            "/Users/me/Library/Android/sdk/platform-tools/adb",
            "/usr/local/bin/adb",
        ])
    }

    @Test func emptyCustomPathIsIgnored() {
        let paths = ADB.candidatePaths(custom: "", shellPath: { nil }, environment: [:], home: "/h")
        #expect(paths.first == "/h/Library/Android/sdk/platform-tools/adb")
    }
    #endif

    // MARK: Files written while processes start

    /// On Windows a process started while a file is being written inherits the temporary file and keeps it open,
    /// and the write fails (Win32 error 32, NSCocoaErrorDomain 513). Writes and process starts take turns.
    @Test func writesFilesWhileProcessesStart() async throws {
        let path = try script("adb", posix: "sleep 0.3", windows: "ping -n 2 127.0.0.1 >nul")
        let files = dir.appendingPathComponent("files")
        try FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<6 {
                group.addTask { for _ in 0..<3 { _ = await ADB.run(path, ["version"], timeout: 10) } }
            }
            group.addTask {
                for i in 0..<60 {
                    let file = files.appendingPathComponent("f\(i % 5).json")
                    try ADB.write(Data("{\"i\": \(i)}".utf8), to: file)
                    try await Task.sleep(for: .milliseconds(5))
                }
            }
            try await group.waitForAll()
        }
        #expect(try String(contentsOf: files.appendingPathComponent("f4.json"), encoding: .utf8) == "{\"i\": 59}")
    }
}
