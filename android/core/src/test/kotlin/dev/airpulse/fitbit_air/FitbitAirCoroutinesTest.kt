package dev.airpulse.fitbit_air

import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class FitbitAirCoroutinesTest {
    @Test fun `awaitResult returns value on success and throws FitbitAirException on failure`() = runBlocking {
        val value = awaitResult<Int> { cb -> cb(Result.success(42)) }
        assertEquals(42, value)

        val error = assertThrows<FitbitAirException> {
            awaitResult<Int> { cb -> cb(Result.failure(FitbitAirException("BUSY", "busy"))) }
        }
        assertEquals("BUSY", error.code)
    }

    @Test fun `AirHapticDispatcher awaitSubmit suspends until completion`() = runBlocking {
        var now = 1_000L
        val timers = AirTimers { _, task -> task(); ({}) }
        val dispatcher = AirHapticDispatcher(
            runner = AirHapticRunner { _, done -> done(Result.success(Unit)) },
            timers = timers,
            clock = { now },
            minimumIntervalMillis = 0,
            deduplicationWindowMillis = 60_000,
            maxPending = 4,
            maxRemembered = 16,
            retryUnsent = false,
            retryDelayMillis = 0,
        )

        val result = dispatcher.awaitSubmit(
            AirHapticCommand(id = "cmd-1", expiresAtMillis = now + 10_000, kind = AirHapticKind.TAP),
        )
        assertEquals(AirHapticDispatchStatus.COMPLETED, result.status)
    }
}
