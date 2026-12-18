#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(WinSDK)
import WinSDK
#endif
import Foundation
import WirelessADBCore

/// Keeps an `ADBSimulation` in a JSON file so separate `fake-adb` processes share one simulated world.
/// Access is serialized with `flock` (`LockFileEx` on Windows), since the app runs several adb commands at once.
public struct SimulationStore {
    public let url: URL

    public init(url: URL) { self.url = url }

    /// `$FAKE_ADB_STATE`, else `~/Library/Caches/fake-adb/state.json`.
    public static func standard() -> SimulationStore {
        if let path = ProcessInfo.processInfo.environment["FAKE_ADB_STATE"], !path.isEmpty {
            return SimulationStore(url: URL(fileURLWithPath: path))
        }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return SimulationStore(url: caches.appendingPathComponent("fake-adb/state.json"))
    }

    /// Loads the simulation, lets `body` change it, and saves it, all under an exclusive lock.
    public func withSimulation<T>(_ body: (inout ADBSimulation) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(Windows)
        // LockFileEx is Windows' flock: an exclusive lock on the whole file, released when the handle closes.
        let lockPath = url.withUnsafeFileSystemRepresentation { String(cString: $0!) } + ".lock"
        let handle = lockPath.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                        nil, DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { throw CocoaError(.fileWriteNoPermission) }
        defer { CloseHandle(handle) }
        var overlapped = OVERLAPPED()
        guard LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK), 0, .max, .max, &overlapped) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        defer {
            var unlock = OVERLAPPED()
            UnlockFileEx(handle, 0, .max, .max, &unlock)
        }
        #else
        let lockPath = url.path + ".lock"
        let fd = open(lockPath, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(fd) }
        flock(fd, LOCK_EX)
        defer { flock(fd, LOCK_UN) }
        #endif

        var sim = ADBSimulation()
        if let data = try? Data(contentsOf: url), !data.isEmpty {
            sim = (try? JSONDecoder().decode(ADBSimulation.self, from: data)) ?? ADBSimulation() // older format: start over
        }
        let before = sim
        let result = try body(&sim)
        if sim != before {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try ADB.write(encoder.encode(sim), to: url) // see ADB.spawnLock
        }
        return result
    }

    public func reset() throws {
        try? FileManager.default.removeItem(at: url)
    }
}
