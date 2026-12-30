import Foundation

struct AirCommand {
    let method: String
    let intensity: Int?
    let pulses: Int
    let deadline: Int64?

    init(_ method: String = "tap", intensity: Int? = nil, pulses: Int = 1, deadline: Int64? = nil) throws {
        guard (1...4).contains(pulses), pulses == 1 || (intensity == nil && method == "tap"),
              intensity == nil || intensity == 2 || intensity == 3,
              method != "setHapticIntensity" || intensity != nil else {
            throw AirFailure("INVALID_ARGUMENT", "Use 1–4 taps at the current strength or a single low or high tap.")
        }
        self.method = method
        self.intensity = intensity
        self.pulses = pulses
        self.deadline = deadline
    }

    func checkDeadline() throws {
        if let deadline, Int64(Date().timeIntervalSince1970 * 1000) >= deadline {
            throw AirFailure("COMMAND_EXPIRED", "The vibration deadline passed.")
        }
    }

    @MainActor
    func perform(_ tap: () async throws -> Void) async throws {
        for index in 0..<pulses {
            if index > 0 { try await Task.sleep(nanoseconds: 700_000_000) }
            try checkDeadline()
            try await tap()
        }
    }
}
