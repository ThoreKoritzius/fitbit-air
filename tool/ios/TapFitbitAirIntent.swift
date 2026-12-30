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
