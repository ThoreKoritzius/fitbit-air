import AirGoldenGate
import fitbit_air
import XCTest

final class RunnerTests: XCTestCase {
    @MainActor
    func testNativeTransportLifecycle() throws {
        for handoff in [false, true] {
            let session = try XCTUnwrap(air_session_open(nil, { _, _, _ in true }, handoff))
            air_session_poll(session)
            XCTAssertFalse(air_session_ready(session))
            air_session_close(session)
        }
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testTapReportsUnavailableWithoutHardware() async {
        do {
            try await FitbitAirIOS.tap()
            XCTFail("The simulator has no Fitbit Air")
        } catch {
            XCTAssertTrue(
                error.localizedDescription.contains("Bluetooth") ||
                error.localizedDescription.contains("Sync one Fitbit Air"),
                error.localizedDescription
            )
        }
    }
    #endif
}

#if targetEnvironment(simulator)
@testable import fitbit_air

final class PatternTests: XCTestCase {
    @MainActor
    func testPattern() async throws {
        var count = 0
        try await AirCommand(pulses: 4).perform { count += 1 }
        XCTAssertEqual(count, 4)
        XCTAssertThrowsError(try AirCommand(pulses: 5))
        XCTAssertThrowsError(try AirCommand(intensity: 3, pulses: 2))
    }

    @MainActor
    func testExpiredAndPartialCommandsNeverReplay() async throws {
        var count = 0
        do {
            try await AirCommand(deadline: 1).perform { count += 1 }
            XCTFail("Expired command ran")
        } catch let error as AirFailure { XCTAssertEqual(error.code, "COMMAND_EXPIRED") }
        XCTAssertEqual(count, 0)
        do {
            try await AirCommand(pulses: 4).perform {
                count += 1
                if count == 2 { throw AirFailure("UNCERTAIN", "No acknowledgement") }
            }
            XCTFail("Partial pattern succeeded")
        } catch let error as AirFailure { XCTAssertEqual(error.code, "UNCERTAIN") }
        XCTAssertEqual(count, 2)
    }
}
#endif

#if targetEnvironment(simulator)
final class RingTests: XCTestCase {
    @MainActor
    func testStopBeforeFirstAndDuringGap() async throws {
        let ring = try AirRing(gapMillis: 5000, maxMillis: 45000, pulses: nil)
        let empty = try await ring.run(stopped: { true }, poll: {}, post: { XCTFail() }, restore: { XCTFail(); return false })
        XCTAssertEqual(empty.0, 0)
        var sent = 0, restored = 0
        var stop = false
        let result = try await ring.run(stopped: { stop }, poll: { stop = sent > 0 },
                                        post: { sent += 1 }, restore: { restored += 1; return true })
        XCTAssertEqual(sent, 1)
        XCTAssertEqual(result.0, 1)
        XCTAssertEqual(restored, 1)
        XCTAssertTrue(result.1)
    }

    @MainActor
    func testDropsAreNotReplayedAndFailuresStillRestore() async throws {
        var sent = 0, restored = 0
        let pattern = try AirRing(gapMillis: 250, maxMillis: 5000, pulses: 2)
        let result = try await pattern.run(stopped: { false }, poll: {}, post: {
            sent += 1
            if sent == 1 { throw AirFailure("HAPTIC_TAP_FAILED", "Lost") }
        }, restore: { false })
        XCTAssertEqual(sent, 2)
        XCTAssertEqual(result.0, 1)
        XCTAssertFalse(result.1)
        let ring = try AirRing(gapMillis: 250, maxMillis: 5000, pulses: nil)
        sent = 0
        do {
            _ = try await ring.run(stopped: { false }, poll: {}, post: {
                sent += 1
                throw AirFailure("HAPTIC_TAP_FAILED", "Lost")
            }, restore: { restored += 1; return true })
            XCTFail("Three unanswered writes must stop the ring")
        } catch let error as AirFailure { XCTAssertEqual(error.code, "HAPTIC_UNCONFIRMED") }
        XCTAssertEqual(sent, 3)
        XCTAssertEqual(restored, 1)
    }

    @MainActor
    func testDeadlineAndBounds() async throws {
        XCTAssertThrowsError(try AirRing(gapMillis: 249, maxMillis: 1000, pulses: 1))
        XCTAssertThrowsError(try AirRing(gapMillis: 250, maxMillis: 300001, pulses: 1))
        XCTAssertThrowsError(try AirRing(gapMillis: 250, maxMillis: 1000, pulses: 101))
        let ring = try AirRing(gapMillis: 5000, maxMillis: 1000, pulses: nil)
        let result = try await ring.run(stopped: { false }, poll: {}, post: {}, restore: { true })
        XCTAssertEqual(result.0, 1)
    }
}
#endif
