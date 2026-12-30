import AppIntents
import fitbit_air

@available(iOS 16.0, *)
struct TapFitbitAirIntent: AppIntent {
    static let title: LocalizedStringResource = "Tap Fitbit Air"
    static let description = IntentDescription("Send one to four taps to your connected Fitbit Air.")
    static let openAppWhenRun = false

    @Parameter(title: "Pulses", default: 1, inclusiveRange: (1, 4))
    var pulses: Int

    func perform() async throws -> some IntentResult {
        try await FitbitAirIOS.tap(pulses: pulses)
        return .result()
    }
}

@available(iOS 16.0, *)
struct FitbitAirProbeShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: TapFitbitAirIntent(),
            phrases: ["Tap my Fitbit Air with \(.applicationName)"],
            shortTitle: "Tap Fitbit Air",
            systemImageName: "waveform"
        )
    }
}

@available(iOS 16.0, *)
struct RingFitbitAirIntent: AppIntent {
    static let title: LocalizedStringResource = "Ring Fitbit Air"
    static let description = IntentDescription("Ring your connected Air at its current strength for up to 15 seconds.")
    static let openAppWhenRun = false

    @Parameter(title: "Seconds", default: 5, inclusiveRange: (1, 15))
    var seconds: Int

    func perform() async throws -> some IntentResult {
        try await FitbitAirIOS.ring(seconds: seconds)
        return .result()
    }
}

@available(iOS 16.0, *)
struct StopFitbitAirIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Ringing Fitbit Air"
    static let openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        await FitbitAirIOS.stopRing()
        return .result()
    }
}
