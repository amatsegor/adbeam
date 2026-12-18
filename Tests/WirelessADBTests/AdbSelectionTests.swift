import Foundation
import Testing
@testable import WirelessADBCore

/// Finding adb, choosing it by hand, and what happens when it's missing or isn't adb at all.
/// Uses throwaway shell scripts as adb binaries.
@Suite("Choosing adb")
@MainActor
final class AdbSelectionTests {
    let dir: URL
    let suite = "wadb-tests-\(UUID().uuidString)"
    let defaults: UserDefaults

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("wadb-adb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: suite)!
    }

    deinit {
        try? FileManager.default.removeItem(at: dir)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// A script that answers like adb (`version`, `mdns check`, the rest silently).
    @discardableResult
    func fakeAdb(at relative: String, version: String = "99.0.0-test") throws -> String {
        try script(at: relative, """
            case "$1" in
              version) printf 'Android Debug Bridge version 1.0.41\\nVersion \(version)\\n' ;;
              mdns) echo 'mdns daemon version [test]' ;;
              devices) echo 'List of devices attached' ;;
            esac
            """)
    }

    @discardableResult
    func script(at relative: String, _ body: String, executable: Bool = true) throws -> String {
        let url = dir.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "#!/bin/bash\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: url.path)
        return url.path
    }

    /// Like the app's real factory, but auto-detection only knows `autoPaths`.
    func model(autoPaths: [String] = []) -> PairingModel {
        PairingModel(timing: .fast, defaults: defaults, makeRunner: { custom in
            ([custom].compactMap { $0 } + autoPaths)
                .first { FileManager.default.isExecutableFile(atPath: $0) }
                .map { ProcessADB(path: $0) }
        })
    }

    // MARK: Resolving what the user picked

    @Test func resolvesBinaryPlatformToolsAndSdkFolders() throws {
        let adb = try fakeAdb(at: "sdk/platform-tools/adb")
        #expect(PairingModel.resolveAdb(adb) == adb)
        #expect(PairingModel.resolveAdb(dir.appendingPathComponent("sdk/platform-tools").path) == adb)
        #expect(PairingModel.resolveAdb(dir.appendingPathComponent("sdk").path) == adb)
        #expect(PairingModel.resolveAdb(dir.appendingPathComponent("sdk").path + "/") == adb)
        #expect(PairingModel.resolveAdb("  \(adb)  ") == adb)
    }

    @Test func rejectsWhatIsNotRunnable() throws {
        let notExecutable = try script(at: "plain/adb", "echo hi", executable: false)
        #expect(PairingModel.resolveAdb(notExecutable) == nil)
        #expect(PairingModel.resolveAdb(dir.appendingPathComponent("plain").path) == nil) // folder without a runnable adb
        #expect(PairingModel.resolveAdb(dir.appendingPathComponent("nothing-here").path) == nil)
        #expect(PairingModel.resolveAdb("") == nil)
    }

    // MARK: Missing adb

    @Test func missingAdb() async {
        let model = model()
        await model.setUp()
        #expect(model.adbPath == nil)
        #expect(model.adbProblem == nil) // nothing was chosen, so nothing is wrong with a choice
        #expect(model.log.last?.hasPrefix("adb not found") == true)

        await model.setUp()
        #expect(model.log.filter { $0.hasPrefix("adb not found") }.count == 1) // said once, not on every retry
    }

    @Test func choosingAnSdkFolderWhenAdbIsMissing() async throws {
        let adb = try fakeAdb(at: "Android/sdk/platform-tools/adb")
        let model = model()
        await model.setUp()
        #expect(model.adbPath == nil)

        await model.useAdb(at: dir.appendingPathComponent("Android/sdk").path).value

        #expect(model.adbPath == adb)
        #expect(model.adbVersion == "99.0.0-test")
        #expect(model.adbProblem == nil)
        #expect(model.customAdbPath == adb)
    }

    @Test func adbInstalledWhileTheAppIsOpen() async throws {
        let later = dir.appendingPathComponent("brew/adb").path
        let model = model(autoPaths: [later])
        model.start()
        defer { model.stop() }
        try await waitUntil { model.log.contains { $0.hasPrefix("adb not found") } }

        try fakeAdb(at: "brew/adb") // e.g. `brew install android-platform-tools`

        try await waitUntil { model.adbPath == later }
    }

    // MARK: Wrong choices

    @Test func somethingThatIsNotAdb() async throws {
        let impostor = try script(at: "bin/adb", "echo 'hello'")
        let model = model()
        await model.useAdb(at: impostor).value

        #expect(model.adbProblem == "\(impostor) isn't adb: `adb version` didn't answer like adb does.")
        #expect(model.customAdbPath == nil) // not saved
        #expect(model.adbPath == nil)
    }

    @Test func rejectionStaysWhileTheAppKeepsLookingForAdb() async throws {
        let model = model()
        await model.useAdb(at: "/nowhere").value
        let message = model.adbProblem
        #expect(message != nil)

        await model.setUp() // the periodic re-check while adb is missing
        #expect(model.adbProblem == message)

        await model.useAutomaticAdb().value
        #expect(model.adbProblem == nil)
    }

    @Test func aPathWithNoAdb() async throws {
        let good = try fakeAdb(at: "good/adb")
        let model = model()
        await model.useAdb(at: good).value
        #expect(model.adbPath == good)

        await model.useAdb(at: "/nowhere/adb").value

        #expect(model.adbProblem?.hasPrefix("There's no adb at /nowhere/adb") == true)
        #expect(model.adbPath == good) // the working adb stays in use
        #expect(model.customAdbPath == good)
    }

    @Test func chosenAdbDisappearsLater() async throws {
        let chosen = try fakeAdb(at: "chosen/adb")
        let fallback = try fakeAdb(at: "fallback/adb", version: "1.0.0-fallback")
        let model = model(autoPaths: [fallback])
        await model.useAdb(at: chosen).value
        #expect(model.adbPath == chosen)

        try FileManager.default.removeItem(atPath: chosen) // e.g. the SDK was moved
        await model.setUp()

        #expect(model.adbPath == fallback)
        #expect(model.adbProblem == "The adb you chose (\(chosen)) can't be run any more. Using \(fallback) instead.")
    }

    @Test func listsClearWhenAdbGoesAway() async throws {
        let adb = try script(at: "gone/adb", """
            case "$1" in
              version) printf 'Android Debug Bridge version 1.0.41\\nVersion 1\\n' ;;
              devices) printf 'List of devices attached\\nR5CT1234\\tdevice model:Pixel_8\\n' ;;
              mdns) [ "$2" = services ] && printf 'adb-R5CT1234-abc\\t_adb-tls-pairing._tcp\\t10.0.0.2:4000\\n' ;;
            esac
            """)
        let model = model()
        await model.useAdb(at: adb).value
        await model.refresh()
        #expect(model.devices.count == 1)
        #expect(model.pairingServices.count == 1)

        try FileManager.default.removeItem(atPath: adb)
        await model.setUp()

        #expect(model.adbPath == nil)
        #expect(model.devices.isEmpty)
        #expect(model.pairingServices.isEmpty)
    }

    @Test func backToAutomatic() async throws {
        let chosen = try fakeAdb(at: "chosen/adb")
        let auto = try fakeAdb(at: "auto/adb")
        let model = model(autoPaths: [auto])
        await model.useAdb(at: chosen).value
        #expect(model.adbPath == chosen)

        await model.useAutomaticAdb().value
        #expect(model.customAdbPath == nil)
        #expect(model.adbPath == auto)

        // An empty path in Settings means the same.
        await model.useAdb(at: chosen).value
        await model.useAdb(at: "  ").value
        #expect(model.adbPath == auto)
    }

    #if os(macOS)
    @Test func autoDetectionOrder() {
        // The chosen path wins, then the shell's PATH, ANDROID_HOME, the Android Studio SDK, Homebrew.
        let paths = ADB.candidatePaths(custom: "/chosen/adb", shellPath: { "/shell/adb" },
                                       environment: ["ANDROID_SDK_ROOT": "/root"], home: "/Users/x")
        #expect(paths.prefix(3) == ["/chosen/adb", "/shell/adb", "/root/platform-tools/adb"])
    }
    #endif
}
