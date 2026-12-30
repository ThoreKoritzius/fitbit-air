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
