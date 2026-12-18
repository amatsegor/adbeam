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
        try script(at: relative, posix: """
            case "$1" in
              version) printf 'Android Debug Bridge version 1.0.41\\nVersion \(version)\\n' ;;
              mdns) echo 'mdns daemon version [test]' ;;
              devices) echo 'List of devices attached' ;;
            esac
            """, windows: """
            if "%~1"=="version" (
              echo Android Debug Bridge version 1.0.41
              echo Version \(version)
            )
            if "%~1"=="mdns" echo mdns daemon version [test]
            if "%~1"=="devices" echo List of devices attached
            exit /b 0
            """)
    }

    /// A stand-in adb at `relative` (`adb` there is `adb.exe` on Windows). Returns its path.
    @discardableResult
    func script(at relative: String, posix: String, windows: String, executable: Bool = true) throws -> String {
        try StandInAdb.write(at: dir.appendingPathComponent(relative), posix: posix, windows: windows, executable: executable)
    }

    /// A folder or file under the test directory, as the user would type it.
    func path(_ relative: String) -> String {
        dir.appendingPathComponent(relative).nativePath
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
        #expect(PairingModel.resolveAdb(path("sdk/platform-tools")) == adb)
        #expect(PairingModel.resolveAdb(path("sdk")) == adb)
        #expect(PairingModel.resolveAdb(path("sdk") + ADB.path("", "")) == adb) // trailing separator
        #expect(PairingModel.resolveAdb("  \(adb)  ") == adb)
    }

    @Test func rejectsWhatIsNotRunnable() throws {
        let notExecutable = try script(at: "plain/adb", posix: "echo hi", windows: "echo hi", executable: false)
        #expect(PairingModel.resolveAdb(notExecutable) == nil)
        #expect(PairingModel.resolveAdb(path("plain")) == nil) // folder without a runnable adb
        #expect(PairingModel.resolveAdb(path("nothing-here")) == nil)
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

        await model.useAdb(at: path("Android/sdk")).value

        #expect(model.adbPath == adb)
        #expect(model.adbVersion == "99.0.0-test")
        #expect(model.adbProblem == nil)
        #expect(model.customAdbPath == adb)
    }

    @Test func adbInstalledWhileTheAppIsOpen() async throws {
        let later = path("brew/adb" + (ADB.executableName.hasSuffix(".exe") ? ".exe" : ""))
        let model = model(autoPaths: [later])
        model.start()
        defer { model.stop() }
        try await waitUntil { model.log.contains { $0.hasPrefix("adb not found") } }

        try fakeAdb(at: "brew/adb") // e.g. `brew install android-platform-tools`

        try await waitUntil { model.adbPath == later }
    }

    // MARK: Wrong choices

    @Test func somethingThatIsNotAdb() async throws {
        let impostor = try script(at: "bin/adb", posix: "echo 'hello'", windows: "echo hello")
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
        let adb = try script(at: "gone/adb", posix: """
            case "$1" in
              version) printf 'Android Debug Bridge version 1.0.41\\nVersion 1\\n' ;;
              devices) printf 'List of devices attached\\nR5CT1234\\tdevice model:Pixel_8\\n' ;;
              mdns) [ "$2" = services ] && printf 'adb-R5CT1234-abc\\t_adb-tls-pairing._tcp\\t10.0.0.2:4000\\n' ;;
            esac
            """, windows: """
            if "%~1"=="version" (
              echo Android Debug Bridge version 1.0.41
              echo Version 1
            )
            if "%~1"=="devices" (
              echo List of devices attached
              echo R5CT1234 device model:Pixel_8
            )
            if "%~1"=="mdns" if "%~2"=="services" echo adb-R5CT1234-abc _adb-tls-pairing._tcp 10.0.0.2:4000
            exit /b 0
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

    // MARK: Choosing adb while the app is still setting one up

    /// The app found adb on its own and is still asking it for its version when the user picks another
    /// (the Windows app does that at startup): the late answer mustn't land next to the chosen path.
    @Test func lateVersionFromAnEarlierAdbIsDropped() async throws {
        let chosen = try fakeAdb(at: "chosen/adb", version: "99.0.0-chosen")
        let model = PairingModel(timing: .fast, defaults: defaults, makeRunner: { custom -> (any ADBRunning)? in
            if let custom { return ProcessADB(path: custom) }
            return SlowVersionADB()
        })
        let first = Task { await model.setUp() }
        try await waitUntil { model.adbPath == SlowVersionADB.path } // now waiting for its `adb version`

        await model.useAdb(at: chosen).value
        await first.value

        #expect(model.adbPath == chosen)
        #expect(model.adbVersion == "99.0.0-chosen")
        #expect(model.log.last == "Using \(chosen) 99.0.0-chosen")
    }

    // MARK: Settings kept between launches

    @Test func settingsFileLocation() {
        #if os(Windows)
        let file = ADB.settingsFile(environment: ["APPDATA": #"C:\Users\me\AppData\Roaming"#], home: #"C:\Users\me"#)
        #expect(file.nativePath == #"C:\Users\me\AppData\Roaming\ADBeam\settings.json"#)
        #else
        #expect(ADB.settingsFile(environment: ["XDG_CONFIG_HOME": "/x/cfg"], home: "/h").path == "/x/cfg/ADBeam/settings.json")
        #expect(ADB.settingsFile(environment: [:], home: "/h").path == "/h/.config/ADBeam/settings.json")
        #expect(ADB.settingsFile(environment: ["XDG_CONFIG_HOME": "relative"], home: "/h").path == "/h/.config/ADBeam/settings.json")
        #endif
        #if os(macOS)
        #expect(ADB.settings === UserDefaults.standard) // the Mac app keeps using its defaults
        #endif
    }

    /// Windows and Linux keep settings in a JSON file: what the user set is there on the next launch.
    @Test func settingsSurviveARestart() async throws {
        let adb = try fakeAdb(at: "chosen/adb")
        let file = dir.appendingPathComponent("config/ADBeam/settings.json")
        let suites = [suite + "-a", suite + "-b"]
        defer { for s in suites { UserDefaults.standard.removePersistentDomain(forName: s) } }

        let before = PairingModel(timing: .fast, defaults: try #require(FileBackedDefaults(file: file, suiteName: suites[0])))
        await before.useAdb(at: adb).value
        before.alwaysDiscover = false
        let settings = try #require(FileBackedDefaults(file: file, suiteName: suites[0]))
        settings.set("gone soon", forKey: "scratch")
        settings.set(["serial-1": "Pixel 8"], forKey: PairingModel.knownNamesKey)
        settings.removeObject(forKey: "scratch")

        // Another suite, so only the file can carry the values over.
        let after = try #require(FileBackedDefaults(file: file, suiteName: suites[1]))
        #expect(PairingModel(timing: .fast, defaults: after).customAdbPath == adb)
        #expect(PairingModel(timing: .fast, defaults: after).alwaysDiscover == false)
        #expect(after.dictionary(forKey: PairingModel.knownNamesKey) as? [String: String] == ["serial-1": "Pixel 8"])
        #expect(after.object(forKey: "scratch") == nil)

        after.set(true, forKey: PairingModel.alwaysDiscoverKey)
        #expect(try #require(FileBackedDefaults(file: file, suiteName: suites[0])).bool(forKey: PairingModel.alwaysDiscoverKey))
    }
}

/// An adb that takes a while to say its version.
private struct SlowVersionADB: ADBRunning {
    static let path = "/found/automatically/adb"
    var path: String { Self.path }
    func run(_ args: [String], timeout: TimeInterval) async -> CommandResult {
        guard args == ["version"] else { return CommandResult(status: 0, stdout: "") }
        try? await Task.sleep(for: .seconds(1.5))
        return CommandResult(status: 0, stdout: "Android Debug Bridge version 1.0.41\nVersion 1.0-automatic\n")
    }
    func serverLogMark() async -> UInt64 { 0 }
    func serverLog(since mark: UInt64) async -> String { "" }
}
