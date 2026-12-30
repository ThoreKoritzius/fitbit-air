import Flutter
import UIKit

public final class FitbitAirPlugin: NSObject, FlutterPlugin {
    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "fitbit_air", binaryMessenger: registrar.messenger())
        FlutterEventChannel(name: "fitbit_air/connection", binaryMessenger: registrar.messenger())
            .setStreamHandler(AirConnectionStream())
        registrar.addMethodCallDelegate(FitbitAirPlugin(), channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "iosNotificationAutomation":
            if #available(iOS 27.0, *) { result(true) } else { result(false) }
            return
        case "openIosShortcuts":
            Task { @MainActor in
                guard let url = URL(string: "shortcuts://") else { result(false); return }
                result(await UIApplication.shared.open(url))
            }
            return
        default: break
        }
        let args = call.arguments as? [String: Any] ?? [:]
        Task { @MainActor in
            do {
                let air = AirBluetooth.shared
                switch call.method {
                case "tap", "pulse", "vibrate", "getHapticIntensity", "setHapticIntensity":
                    let command = try AirCommand(call.method, intensity: args["intensity"] as? Int,
                                                 pulses: args["pulses"] as? Int ?? 1,
                                                 deadline: (args["expiresAtMillis"] as? NSNumber)?.int64Value)
                    result(try await air.settings(command))
                case "ring":
                    let ring = try AirRing(gapMillis: args["gapMillis"] as? Int ?? 700,
                                           maxMillis: args["maxMillis"] as? Int ?? 45000,
                                           pulses: args["pulses"] as? Int)
                    let command = try AirCommand("ring", intensity: args["intensity"] as? Int)
                    result(try await air.settings(command, ring: ring))
                case "stopRing":
                    air.stopRing()
                    result(nil)
                case "cancelOperation":
                    air.cancel()
                    result(nil)
                case "isAirConnected":
                    result(try await air.connected())
                case "readSignalStrength", "readDeviceInfo":
                    result(try await air.inspect(signal: call.method == "readSignalStrength"))
                case "currentCapabilities":
                    // Firmware evidence from Android does not establish iOS support.
                    result(["battery": "unknown", "haptics": "unknown", "deviceInfo": "unknown", "signal": "unknown"])
                case "readBattery":
                    let info = try await air.inspect(signal: false)
                    guard let percent = info["batteryPercent"] as? Int else {
                        throw AirFailure("BATTERY_UNSUPPORTED", "Check battery in Google Health.")
                    }
                    result(["percent": percent])
                default:
                    throw AirFailure("UNSUPPORTED", "This operation is unavailable on iOS.")
                }
            } catch let error as AirFailure {
                result(FlutterError(code: error.code, message: error.message, details: nil))
            } catch {
                result(FlutterError(code: "HAPTIC_TAP_FAILED", message: error.localizedDescription, details: nil))
            }
        }
    }
}

/// Shared by the Flutter channel and the prototype host's Shortcuts action.
@MainActor
public enum FitbitAirIOS {
    public static func tap(pulses: Int = 1) async throws {
        _ = try await AirBluetooth.shared.settings(AirCommand(pulses: pulses))
    }

    public static func ring(seconds: Int) async throws {
        guard (1...15).contains(seconds) else {
            throw AirFailure("INVALID_DURATION", "Choose 1 to 15 seconds.")
        }
        let ring = try AirRing(gapMillis: 700, maxMillis: seconds * 1000, pulses: nil)
        let result = try await AirBluetooth.shared.settings(AirCommand("ring"), ring: ring)
        guard (result["pulses"] as? Int ?? 0) > 0 else {
            throw AirFailure("HAPTIC_UNCONFIRMED", "No pulses were confirmed.")
        }
    }

    public static func stopRing() {
        AirBluetooth.shared.stopRing()
    }
}
