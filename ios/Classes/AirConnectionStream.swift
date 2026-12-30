import CoreBluetooth
import Flutter

/// Observe system links without opening a connection or joining the settings channel.
final class AirConnectionStream: NSObject, FlutterStreamHandler, CBCentralManagerDelegate {
    private var manager: CBCentralManager?
    private var sink: FlutterEventSink?
    private var previous: Bool?

    func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        sink = events
        previous = nil
        manager = CBCentralManager(delegate: self, queue: nil)
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        manager?.delegate = nil
        manager = nil
        sink = nil
        return nil
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === manager else { return }
        switch central.state {
        case .poweredOn:
            central.registerForConnectionEvents(options: [.serviceUUIDs: [AirBluetooth.service]])
            refresh(central)
        case .unauthorized, .unsupported:
            let denied = central.state == .unauthorized
            sink?(FlutterError(code: denied ? "BLUETOOTH_PERMISSION" : "BLUETOOTH_UNAVAILABLE",
                               message: denied ? "Allow Bluetooth access." : "Bluetooth unavailable.", details: nil))
            sink?(FlutterEndOfEventStream)
            _ = onCancel(withArguments: nil)
        case .poweredOff, .resetting: emit(false)
        default: break
        }
    }

    func centralManager(_ central: CBCentralManager, connectionEventDidOccur event: CBConnectionEvent,
                        for peripheral: CBPeripheral) {
        guard central === manager, central.state == .poweredOn else { return }
        refresh(central)
    }

    private func refresh(_ central: CBCentralManager) {
        emit(AirBluetooth.trackers(on: central).count == 1)
    }

    private func emit(_ connected: Bool) {
        guard previous != connected else { return }
        previous = connected
        sink?(["connected": connected, "receivedAtMillis": Int64(Date().timeIntervalSince1970 * 1000)])
    }
}
