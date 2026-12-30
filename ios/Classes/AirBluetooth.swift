import AirGoldenGate
import CoreBluetooth
import Foundation

struct AirFailure: LocalizedError {
    let code: String
    let message: String
    var errorDescription: String? { message }

    init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
}

// One session at a time. CoreBluetooth delegates and the Golden Gate loop use
// the main queue so packet callbacks and transport teardown cannot race.
@MainActor
final class AirBluetooth: NSObject,
    @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    static let shared = AirBluetooth()

    nonisolated static var service: CBUUID { CBUUID(string: "ABBAFF00-E56A-484C-B832-8B17CF6CBFE8") }
    private static let txID = CBUUID(string: "ABBAFF01-E56A-484C-B832-8B17CF6CBFE8")
    private static let rxID = CBUUID(string: "ABBAFF02-E56A-484C-B832-8B17CF6CBFE8")
    private static let probe: [UInt8] = [10, 1, 1]

    private lazy var central = CBCentralManager(delegate: self, queue: nil)
    private var peripheral: CBPeripheral?
    private var tx: CBCharacteristic?
    private var subscribed = false
    private var lastTrackerPacketAt: TimeInterval = 0
    private var failure: AirFailure?
    private var busy = false
    private var session: OpaquePointer?

    private enum Mode { case settings, signal, info }
    private var mode = Mode.settings
    private var rssi: Int?
    private var info: [String: Any] = [:]
    private var discovering = Set<CBUUID>()
    private var reading = Set<CBUUID>()
    private var cancelled = false
    private static let fields = [
        CBUUID(string: "2A26"): "firmware", CBUUID(string: "2A24"): "model",
        CBUUID(string: "2A27"): "hardware", CBUUID(string: "2A29"): "manufacturer",
        CBUUID(string: "2A19"): "batteryPercent"
    ]

    private var ringing = false
    func stopRing() { if ringing { cancelled = true } }

    func cancel() { if busy { cancelled = true } }

    private func ready() async throws {
        _ = central
        try await wait(seconds: 3, error: AirFailure("BLUETOOTH_UNAVAILABLE", "Bluetooth is not ready.")) {
            if self.central.state == .unknown || self.central.state == .resetting { return false }
            if self.central.state == .unsupported {
                throw AirFailure("BLUETOOTH_UNAVAILABLE", "Bluetooth is unavailable on this device.")
            }
            if self.central.state == .unauthorized {
                throw AirFailure("BLUETOOTH_PERMISSION", "Allow Bluetooth access for this app.")
            }
            guard self.central.state == .poweredOn else {
                throw AirFailure("BLUETOOTH_OFF", "Turn on Bluetooth.")
            }
            return true
        }
    }

    nonisolated static func trackers(on central: CBCentralManager) -> [CBPeripheral] {
        central.retrieveConnectedPeripherals(withServices: [Self.service])
            .filter { $0.name?.localizedCaseInsensitiveContains("Fitbit Air") == true }
    }

    func connected() async throws -> Bool {
        try await ready()
        return Self.trackers(on: central).count == 1
    }

    private func connect(_ mode: Mode) async throws {
        self.mode = mode
        try await ready()
        let connected = Self.trackers(on: central)
        guard connected.count == 1, let device = connected.first else {
            throw AirFailure("AIR_NOT_FOUND", "Sync one Fitbit Air in Google Health, then try again.")
        }
        peripheral = device
        device.delegate = self
        central.connect(device)
    }

    // Standard reads never subscribe to the shared Fitbit transport.
    func inspect(signal: Bool) async throws -> [String: Any] {
        guard !busy else { throw AirFailure("BUSY", "A Fitbit Air command is running.") }
        busy = true
        defer { cleanUp() }
        try await connect(signal ? .signal : .info)
        try await wait(seconds: 9, error: AirFailure("GATT_READ", "The Air did not answer the device check.")) {
            if self.cancelled { throw AirFailure("CANCELLED", "Device check cancelled.") }
            return signal ? self.rssi != nil : self.info["services"] != nil &&
                self.discovering.isEmpty && self.reading.isEmpty
        }
        if let rssi { return ["rssi": rssi] }
        info["services"] = (peripheral?.services ?? []).map { service in
            ["uuid": service.uuid.uuidString, "characteristics": (service.characteristics ?? []).map {
                ["uuid": $0.uuid.uuidString, "properties": Int($0.properties.rawValue)] as [String: Any]
            }] as [String: Any]
        }
        return info
    }

    func settings(_ command: AirCommand, ring: AirRing? = nil) async throws -> [String: Any] {
        try command.checkDeadline()
        guard !busy else { throw AirFailure("BUSY", "A Fitbit Air command is running.") }
        busy = true
        defer { cleanUp() }
        ringing = ring != nil
        try await connect(.settings)
        try await wait(seconds: 8, error: AirFailure("GATT_CONNECT", "The Fitbit Air did not connect.")) {
            self.subscribed && self.tx != nil
        }

        // Observe incoming tracker traffic briefly before opening our session.
        // Another client may already be transferring over the shared channel.
        let observationStarted = ProcessInfo.processInfo.systemUptime
        try await wait(seconds: 5, error: AirFailure("BUSY", "Wait for Google Health sync to finish.")) {
            ProcessInfo.processInfo.systemUptime - max(observationStarted, self.lastTrackerPacketAt) >= 0.8
        }
        try command.checkDeadline()
        if cancelled { throw AirFailure("CANCELLED", "Command cancelled.") }
        try openSession(handoff: false)
        let result: Result<[String: Any], Error>
        do {
            try await wait(seconds: 8, error: AirFailure("HANDSHAKE_TIMEOUT", "The Air did not open a secure session.")) {
                guard let session = self.session else { return false }
                return air_session_ready(session)
            }
            let original = try await readIntensity()
            let target = command.method == "pulse" ? (original == 2 ? 3 : 2) : (command.intensity ?? original)
            if let ring {
                let body = entry(target == 2 ? 3 : 2) + entry(target)
                let (count, restored) = try await ring.run(stopped: { self.cancelled }, poll: {
                    if let failure = self.failure { throw failure }
                    if let session = self.session { air_session_poll(session) }
                }, post: {
                    _ = try await self.request(write: true, payload: body)
                }, restore: {
                    guard self.failure == nil else { return false }
                    if target != original {
                        _ = try? await self.request(write: true, payload: self.entry(original))
                    }
                    return (try? await self.readIntensity()) == original
                })
                result = .success(["pulses": count, "restored": restored])
            } else {
                if command.method != "getHapticIntensity" &&
                    (command.method != "setHapticIntensity" || target != original) {
                    try await command.perform {
                        if self.cancelled { throw AirFailure("CANCELLED", "Vibration cancelled.") }
                        try await self.writeTap(original: original, target: target)
                    }
                }
                result = .success(["intensity": target, "currentIntensity": target,
                                   "previousIntensity": original, "changed": original != target,
                                   "verified": true, "pulses": command.pulses,
                                   "originalIntensity": original, "restored": original == target])
            }
        } catch {
            result = .failure(error)
        }

        // Finish the handoff before letting CoreBluetooth release our link.
        closeSession()
        var reset = false
        if failure == nil {
            do {
                try openSession(handoff: true)
                try await wait(seconds: 8, error: AirFailure("HANDOFF_TIMEOUT", "Reset not confirmed.")) {
                    guard let session = self.session else { return false }
                    return air_session_reset_observed(session)
                }
                reset = true
            } catch {
                // Preserve the actual write outcome. Never replay a verified tap.
            }
        }
        var values = try result.get()
        values["resetObserved"] = reset
        return values
    }

    private func writeTap(original: Int, target: Int) async throws {
        let write = target == original ? entry(original == 2 ? 3 : 2) + entry(original) : entry(target)
        let acknowledged = (try? await request(write: true, payload: write)) != nil
        let verified = try? await readIntensity()
        guard verified == target, acknowledged || target != original else {
            if verified != original && target != original {
                _ = try? await request(write: true, payload: entry(original))
                guard (try? await readIntensity()) == original else {
                    throw AirFailure("HAPTIC_TAP_FAILED", "Could not verify the original strength.")
                }
            }
            throw AirFailure("HAPTIC_TAP_FAILED", "The Air did not confirm the requested strength.")
        }
    }

    private func openSession(handoff: Bool) throws {
        session = air_session_open(Unmanaged.passUnretained(self).toOpaque(), { context, bytes, count in
            guard let context, let bytes else { return false }
            return MainActor.assumeIsolated {
                let owner = Unmanaged<AirBluetooth>.fromOpaque(context).takeUnretainedValue()
                return owner.send(Data(bytes: bytes, count: count))
            }
        }, handoff)
        guard session != nil else {
            throw AirFailure("GOLDENGATE", "Could not initialize the Fitbit transport.")
        }
    }

    private func closeSession() {
        let current = session
        session = nil
        if let current { air_session_close(current) }
    }

    private func cleanUp() {
        closeSession()
        if let peripheral {
            peripheral.delegate = nil
            central.cancelPeripheralConnection(peripheral)
        }
        peripheral = nil
        tx = nil
        subscribed = false
        lastTrackerPacketAt = 0
        failure = nil
        rssi = nil
        info = [:]
        discovering.removeAll()
        reading.removeAll()
        ringing = false
        cancelled = false
        busy = false
    }

    private func wait(seconds: TimeInterval, error: AirFailure, until: () throws -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            if ringing && cancelled && session == nil {
                throw AirFailure("CANCELLED", "Ringing stopped.")
            }
            if let failure { throw failure }
            if let session { air_session_poll(session) }
            if try until() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        } while ProcessInfo.processInfo.systemUptime < deadline
        throw error
    }

    private func request(write: Bool, payload: [UInt8]) async throws -> [UInt8] {
        guard let session else { throw AirFailure("GOLDENGATE", "No active Fitbit session.") }
        let sent = payload.withUnsafeBufferPointer {
            air_session_request(session, write, $0.baseAddress, $0.count)
        }
        let error = AirFailure("HAPTIC_TAP_FAILED", "The Air did not accept the haptic command.")
        guard sent == 0 else { throw error }
        defer { air_session_cancel_request(session) }
        var body = [UInt8](repeating: 0, count: 32)
        var size = 0
        try await wait(seconds: 3, error: error) {
            size = body.count
            let response = body.withUnsafeMutableBufferPointer {
                air_session_response(session, $0.baseAddress, &size)
            }
            if response == 0 { return false }
            guard response > 0 && response >> 5 == 2 else { throw error }
            return true
        }
        return Array(body.prefix(size))
    }

    private func entry(_ intensity: Int) -> [UInt8] { [10, 4, 10, 2, 8, UInt8(intensity)] }

    private func readIntensity() async throws -> Int {
        let body = try await request(write: false, payload: Self.probe)
        for intensity in [2, 3] where body == entry(intensity) { return intensity }
        throw AirFailure("HAPTIC_READ_FAILED", "The Air returned an unsupported vibration setting.")
    }

    private func send(_ bytes: Data) -> Bool {
        guard let peripheral, let tx, peripheral.canSendWriteWithoutResponse,
              bytes.count <= peripheral.maximumWriteValueLength(for: .withoutResponse) else { return false }
        peripheral.writeValue(bytes, for: tx, type: .withoutResponse)
        return true
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if peripheral != nil && central.state != .poweredOn {
            failure = AirFailure("BLUETOOTH_UNAVAILABLE", "Bluetooth became unavailable.")
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        switch mode {
        case .signal: peripheral.readRSSI()
        case .info: peripheral.discoverServices([CBUUID(string: "180A"), CBUUID(string: "180F")])
        case .settings: peripheral.discoverServices([Self.service])
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard peripheral === self.peripheral, mode == .signal else { return }
        guard error == nil, (-127...20).contains(RSSI.intValue) else {
            failure = AirFailure("GATT_READ", "Signal unavailable. Try again after syncing.")
            return
        }
        rssi = RSSI.intValue
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        failure = AirFailure("GATT_CONNECT", "The Fitbit Air connection failed.")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral === self.peripheral else { return }
        failure = AirFailure("GATT_DISCONNECTED", "The Fitbit Air disconnected.")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        if mode == .info, error == nil {
            info = ["name": peripheral.name ?? "Fitbit Air", "services": []]
            for service in peripheral.services ?? [] where ["180A", "180F"].contains(service.uuid.uuidString) {
                discovering.insert(service.uuid)
                peripheral.discoverCharacteristics(Array(Self.fields.keys), for: service)
            }
            return
        }
        guard mode == .settings, error == nil, let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
            failure = AirFailure("GATT_CONNECT", "The Fitbit service is unavailable.")
            return
        }
        peripheral.discoverCharacteristics([Self.txID, Self.rxID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === self.peripheral else { return }
        if mode == .info {
            discovering.remove(service.uuid)
            guard error == nil else { info["serviceError"] = "Discovery failed"; return }
            for field in service.characteristics ?? [] where Self.fields[field.uuid] != nil && field.properties.contains(.read) {
                if reading.insert(field.uuid).inserted { peripheral.readValue(for: field) }
            }
            return
        }
        guard mode == .settings, error == nil, let tx = service.characteristics?.first(where: { $0.uuid == Self.txID }),
              tx.properties.contains(.writeWithoutResponse),
              let rx = service.characteristics?.first(where: { $0.uuid == Self.rxID }) else {
            failure = AirFailure("GATT_CONNECT", "The Fitbit service has unsupported characteristics.")
            return
        }
        self.tx = tx
        peripheral.setNotifyValue(true, for: rx)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral, characteristic.uuid == Self.rxID else { return }
        subscribed = error == nil && characteristic.isNotifying
        if !subscribed { failure = AirFailure("GATT_CONNECT", "Could not subscribe to the Fitbit Air.") }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === self.peripheral else { return }
        if mode == .info, reading.remove(characteristic.uuid) != nil, let key = Self.fields[characteristic.uuid] {
            guard error == nil, let data = characteristic.value else { info[key + "Error"] = "Read failed"; return }
            if key == "batteryPercent" {
                if data.count == 1, let level = data.first, level <= 100 { info[key] = Int(level) }
            } else {
                info[key] = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters)
            }
            return
        }
        guard mode == .settings, error == nil, characteristic.uuid == Self.rxID,
              let packet = characteristic.value else { return }
        lastTrackerPacketAt = ProcessInfo.processInfo.systemUptime
        guard let session else { return }
        packet.withUnsafeBytes {
            air_session_receive(session, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard peripheral === self.peripheral, let session else { return }
        air_session_can_send(session)
    }
}
