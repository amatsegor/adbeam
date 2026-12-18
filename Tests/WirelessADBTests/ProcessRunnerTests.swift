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

    func script(_ name: String, _ body: String) throws -> String {
        let url = dir.appendingPathComponent(name)
        try "#!/bin/bash\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    @Test func capturesStdoutStderrAndStatus() async throws {
        let path = try script("adb", #"echo "out: $*"; echo "err" >&2; exit 3"#)
        let r = await ProcessADB(path: path).run(["pair", "1.2.3.4:5", "p@ss;w*rd"], timeout: 5)
        #expect(r.status == 3)
        #expect(r.stdout == "out: pair 1.2.3.4:5 p@ss;w*rd\n") // arguments are passed verbatim, no shell
        #expect(r.stderr == "err\n")
    }

    @Test func largeOutputDoesNotDeadlock() async throws {
        let path = try script("adb", "head -c 1000000 /dev/zero | tr '\\0' 'a'; head -c 500000 /dev/zero | tr '\\0' 'b' >&2")
        let r = await ProcessADB(path: path).run([], timeout: 10)
        #expect(r.stdout.count == 1_000_000)
        #expect(r.stderr.count == 500_000)
    }

    @Test func hangingCommandIsKilledAtTimeout() async throws {
        let path = try script("adb", "exec sleep 30")
        let start = Date()
        let r = await ProcessADB(path: path).run([], timeout: 0.5)
        #expect(Date().timeIntervalSince(start) < 5)
        #expect(r.status == ADB.timedOutStatus)
    }

    @Test func missingExecutable() async {
        let r = await ProcessADB(path: "/nonexistent/adb").run(["version"], timeout: 5)
        #expect(r.status == -1)
        #expect(!r.stderr.isEmpty)
    }

    @Test func readsServerLogWrittenAfterMark() async throws {
        let log = dir.appendingPathComponent("adb.501.log")
        try "old line\n".write(to: log, atomically: true, encoding: .utf8)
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
        try String(repeating: "x", count: 1000).write(to: log, atomically: true, encoding: .utf8)
        let adb = ProcessADB(path: "/usr/bin/true", logPath: log.path)
        let mark = await adb.serverLogMark()
        try "--- adb starting ---\n".write(to: log, atomically: true, encoding: .utf8)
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
}
