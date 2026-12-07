package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class AirLinkResetTest {
    @Test fun aSilentAirIsNoReplyAndItsLinkIsReleased() {
        val code = AirLinkReset.handshakeFailure(packetsFromAir = 0)
        assertEquals(AirCommandFailure.NO_REPLY, code)
        assertTrue(AirLinkReset.needsRelease(code, 0))
        // Nothing reached the Air: the dispatcher may retry it, like a stalled handshake.
        assertTrue(code in AirHapticDispatcher.unsentErrorCodes)
        assertTrue(AirCommandFailure.distrustsLink(code))
    }

    @Test fun anAirThatAnsweredButStalledStaysAHandshakeTimeoutOnTheSameLink() {
        // Google Health racing our handshake: the Air does answer.
        val code = AirLinkReset.handshakeFailure(packetsFromAir = 3)
        assertEquals("HANDSHAKE_TIMEOUT", code)
        assertFalse(AirLinkReset.needsRelease(code, 3))
        assertFalse(AirLinkReset.needsRelease(AirCommandFailure.NO_REPLY, 1))
    }

    @Test fun aFreshConnectionThatIsSilentTooMeansTheLinkIsStale() {
        assertTrue(AirLinkReset.silentAfterFallback(fellBackForSilence = true, packetsFromAir = 0))
        // The Air answered on one of them: an ordinary stall, retried as before.
        assertFalse(AirLinkReset.silentAfterFallback(fellBackForSilence = true, packetsFromAir = 2))
        // No silent warm link before: a first fresh connection gets its full attempts.
        assertFalse(AirLinkReset.silentAfterFallback(fellBackForSilence = false, packetsFromAir = 0))
    }

    @Test fun operationsWaitOnlyWhileTheLinkIsReleased() {
        assertEquals(0L, AirLinkReset.startDelay(nowMillis = 10_000, releasedUntilMillis = 0))
        assertEquals(1_500L, AirLinkReset.startDelay(nowMillis = 10_000, releasedUntilMillis = 11_500))
        assertEquals(0L, AirLinkReset.startDelay(nowMillis = 12_000, releasedUntilMillis = 11_500))
        // A clock jump never makes one wait longer than a release.
        assertEquals(AirLinkReset.RELEASE_MS, AirLinkReset.startDelay(0, 1_000_000))
    }
}
