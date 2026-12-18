import Foundation

/// A phone on the network with Wireless debugging on that adb isn't connected to over Wi-Fi.
public struct NearbyPhone: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// Advertises the connect service: `adb connect` works if this Mac is paired with it.
        case readyToConnect
        /// Has its "Pair device with pairing code" dialog open.
        case waitingToPair
    }

    public let service: MdnsService
    public let kind: Kind
    /// The model, when this Mac has seen the phone connected before.
    public let knownName: String?
    /// Connected over USB already (so only Wi-Fi is missing).
    public let onUsb: Bool

    /// One entry per phone, whatever service it shows.
    public var id: String { service.deviceSerialHint ?? service.name }
    public var name: String { knownName ?? service.deviceSerialHint ?? service.name }

    public init(service: MdnsService, kind: Kind, knownName: String? = nil, onUsb: Bool = false) {
        self.service = service
        self.kind = kind
        self.knownName = knownName
        self.onUsb = onUsb
    }

    /// The phones in `services` adb has no Wi-Fi transport to, one entry per phone: an open pairing dialog
    /// wins over the connect service. QR pairing sessions (ours and other tools') are left out, and so are
    /// phones at `busyHosts` (being paired or connected by this app right now).
    public static func list(services: [MdnsService], devices: [ADBDevice], knownNames: [String: String] = [:],
                            busyHosts: Set<String> = []) -> [NearbyPhone] {
        func connected(_ svc: MdnsService) -> Bool {
            devices.contains { $0.serial.hasPrefix(svc.name + ".") || $0.serial == svc.address }
        }
        var byPhone: [String: NearbyPhone] = [:]
        for svc in services where !svc.isQrSession && !busyHosts.contains(svc.host) {
            let kind: Kind
            switch svc.kind {
            case .connect:
                guard !connected(svc) else { continue }
                kind = .readyToConnect
            case .pairing:
                kind = .waitingToPair
            case .legacy:
                continue
            }
            let serial = svc.deviceSerialHint
            let entry = NearbyPhone(
                service: svc, kind: kind,
                knownName: serial.flatMap { knownNames[$0] },
                onUsb: serial.map { s in devices.contains { $0.serial == s } } ?? false)
            if let existing = byPhone[entry.id], existing.kind == .waitingToPair { continue }
            byPhone[entry.id] = entry
        }
        return byPhone.values
            .sorted { ($0.kind == .waitingToPair ? 0 : 1, $0.name) < ($1.kind == .waitingToPair ? 0 : 1, $1.name) }
    }
}
