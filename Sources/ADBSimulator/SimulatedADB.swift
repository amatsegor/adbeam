import Foundation
import WirelessADBCore

/// An in-process adb backed by `ADBSimulation`, for tests. Records every command it receives.
public actor SimulatedADB: ADBRunning {
    public nonisolated let path = "/simulated/adb"
    public private(set) var simulation: ADBSimulation
    public private(set) var commands: [[String]] = []

    public init(_ simulation: ADBSimulation = ADBSimulation(autoConnectDelay: 0.05)) {
        self.simulation = simulation
    }

    public func run(_ args: [String], timeout: TimeInterval) async -> CommandResult {
        commands.append(args)
        return simulation.handle(args)
    }

    /// Act on the simulated world: add phones, open pairing dialogs, scan QR codes…
    @discardableResult
    public func act<T: Sendable>(_ change: (inout ADBSimulation) throws -> T) rethrows -> T {
        try change(&simulation)
    }

    public func commands(named name: String) -> [[String]] {
        commands.filter { $0.first == name }
    }
}

extension SimulatedADB {
    public func serverLogMark() async -> UInt64 { UInt64(simulation.serverLog.count) }

    public func serverLog(since mark: UInt64) async -> String {
        simulation.serverLog.dropFirst(Int(mark)).joined(separator: "\n")
    }
}
