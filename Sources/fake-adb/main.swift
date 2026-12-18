import ADBSimulator
import Foundation

// A stand-in for `adb` backed by a simulated phone network, so the app can be tried without a phone.
// Point the app at it in Settings, then play the phone with the `sim` subcommands below.

let usage = """
fake-adb: a simulated adb with simulated phones.

adb commands it answers: version, start-server, kill-server, mdns check|services,
devices [-l], pair, connect, disconnect.

Playing the phone:
  fake-adb sim add-phone [--serial S] [--model M] [--host IP] [--no-autoconnect] [--refuse-connect]
  fake-adb sim show-code [--serial S] [--code 123456]   open "Pair device with pairing code"
  fake-adb sim scan '<WIFI:T:ADB;…;;>' [--serial S]     scan the app's QR code (right-click it › Copy pairing payload)
  fake-adb sim close [--serial S]                       close the pairing dialog
  fake-adb sim wifi on|off [--serial S]                 toggle Wireless debugging
  fake-adb sim network blocked|ok                       simulate macOS cutting the adb server off the LAN
                                                        (a restart of the server, e.g. from the app, unblocks it)
  fake-adb sim usb on|off [--serial S]                  plug in / unplug the USB cable
  fake-adb sim status                                   print the simulated world as JSON
  fake-adb sim reset                                    forget all phones

--serial defaults to the first phone. State lives in $FAKE_ADB_STATE or ~/Library/Caches/fake-adb/state.json.
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// Pulls `--name value` (or a bare `--flag`) out of `args`.
func option(_ name: String, in args: inout [String], isFlag: Bool = false) -> String? {
    guard let i = args.firstIndex(of: name) else { return nil }
    if isFlag {
        args.remove(at: i)
        return "true"
    }
    guard i + 1 < args.count else { fail("\(name) needs a value") }
    let value = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return value
}

func serial(_ args: inout [String], _ sim: ADBSimulation) -> String {
    if let s = option("--serial", in: &args) { return s }
    guard let first = sim.phones.first else { fail("No simulated phones yet. Run: fake-adb sim add-phone") }
    return first.serial
}

func runSim(_ input: [String], store: SimulationStore) throws {
    guard let command = input.first else { print(usage); return }
    var args = Array(input.dropFirst())

    if command == "reset" {
        try store.reset()
        print("Simulation reset.")
        return
    }

    let message: String = try store.withSimulation { sim in
        switch command {
        case "add-phone":
            let phone = sim.addPhone(
                serial: option("--serial", in: &args) ?? "R5CT\(Int.random(in: 1000...9999))",
                model: option("--model", in: &args) ?? "Pixel_8",
                host: option("--host", in: &args),
                autoConnect: option("--no-autoconnect", in: &args, isFlag: true) == nil)
            if option("--refuse-connect", in: &args, isFlag: true) != nil {
                try sim.update(serial: phone.serial) { $0.acceptsConnect = false }
            }
            return "Added \(phone.model) \(phone.serial) at \(phone.host)"
        case "show-code":
            let s = serial(&args, sim)
            let d = try sim.showPairingCode(serial: s, code: option("--code", in: &args))
            return "\(s) shows pairing code \(d.secret) at \(sim.phone(s)!.host):\(d.port)"
        case "scan":
            guard let payload = args.first(where: { !$0.hasPrefix("--") }) else { fail("scan needs the QR payload") }
            args.removeAll { $0 == payload }
            let s = serial(&args, sim)
            let d = try sim.scanQr(serial: s, payload: payload)
            return "\(s) scanned the QR code and advertises \(d.serviceName) at \(sim.phone(s)!.host):\(d.port)"
        case "close":
            let s = serial(&args, sim)
            try sim.closePairingDialog(serial: s)
            return "\(s) closed its pairing dialog"
        case "wifi":
            guard let state = args.first, ["on", "off"].contains(state) else { fail("wifi on|off") }
            args.removeFirst()
            let s = serial(&args, sim)
            try sim.setWirelessDebugging(serial: s, on: state == "on")
            return "\(s): Wireless debugging \(state)"
        case "usb":
            guard let state = args.first, ["on", "off"].contains(state) else { fail("usb on|off") }
            args.removeFirst()
            let s = serial(&args, sim)
            try sim.update(serial: s) { $0.usbConnected = state == "on" }
            return "\(s): USB \(state == "on" ? "plugged in" : "unplugged")"
        case "network":
            guard let state = args.first, ["blocked", "ok"].contains(state) else { fail("network blocked|ok") }
            sim.localNetworkBlocked = state == "blocked"
            return "adb server network: \(state)"
        case "status":
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            return String(decoding: try encoder.encode(sim), as: UTF8.self)
        default:
            fail(usage)
        }
    }
    print(message)
}

let store = SimulationStore.standard()
let argv = Array(CommandLine.arguments.dropFirst())

do {
    switch argv.first {
    case nil, "help", "--help", "-h":
        print(usage)
    case "sim":
        try runSim(Array(argv.dropFirst()), store: store)
    default:
        let result = try store.withSimulation { $0.handle(argv) }
        FileHandle.standardOutput.write(Data(result.stdout.utf8))
        FileHandle.standardError.write(Data(result.stderr.utf8))
        exit(result.status)
    }
} catch {
    fail("fake-adb: \(error)")
}
