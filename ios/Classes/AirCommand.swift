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

/// A ring occupies one secure session. Count attempts separately from replies
/// so losing an acknowledgement never adds an extra pulse to a fixed pattern.
struct AirRing {
    let gap: Duration
    let maximum: Duration
    let limit: Int?

    init(gapMillis: Int, maxMillis: Int, pulses: Int?) throws {
        guard (250...5000).contains(gapMillis) else {
            throw AirFailure("INVALID_GAP", "Choose a gap from 250 to 5000 ms.")
        }
        guard (1000...300000).contains(maxMillis) else {
            throw AirFailure("INVALID_DURATION", "Choose a duration from 1 to 300 seconds.")
        }
        if let pulses, !(1...100).contains(pulses) {
            throw AirFailure("INVALID_PULSES", "Choose 1 to 100 pulses.")
        }
        gap = .milliseconds(gapMillis)
        maximum = .milliseconds(maxMillis)
        limit = pulses
    }

    @MainActor
    func run(stopped: () -> Bool, poll: () throws -> Void,
             post: () async throws -> Void, restore: () async -> Bool) async throws -> (Int, Bool) {
        let clock = ContinuousClock()
        let deadline = clock.now + maximum
        var attempted = 0, accepted = 0, drops = 0
        do {
            while !stopped(), clock.now < deadline, attempted < (limit ?? Int.max) {
                try poll()
                guard !stopped(), clock.now < deadline else { break }
                attempted += 1
                do {
                    try await post()
                    accepted += 1
                    drops = 0
                } catch let error as AirFailure where error.code == "HAPTIC_TAP_FAILED" {
                    drops += 1
                    if drops >= 3 {
                        throw AirFailure("HAPTIC_UNCONFIRMED", "The Air stopped confirming pulses.")
                    }
                }
                if attempted == limit { break }
                let next = min(clock.now + gap, deadline)
                while !stopped(), clock.now < next {
                    try poll()
                    try await clock.sleep(until: min(next, clock.now + .milliseconds(20)))
                }
            }
        } catch {
            if attempted > 0 { _ = await restore() }
            throw error
        }
        if attempted == 0 { return (0, true) }
        return (accepted, await restore())
    }
}
