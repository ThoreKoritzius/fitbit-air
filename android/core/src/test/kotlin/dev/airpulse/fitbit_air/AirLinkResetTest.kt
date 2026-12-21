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

    @Test fun aWatchdogTickJustAfterCleanupWaitsInsteadOfReconnecting() {
        // Cleanup released the link at t=10 000; the 60 s watchdog happens to tick 100 ms later.
        val step = AirLinkReset.warmLinkStep(wanted = true, operationRunning = false,
            releaseRemainingMillis = AirLinkReset.RELEASE_MS - 100)
        assertEquals(AirLinkReset.WarmStep.WAIT, step)
        assertEquals(AirLinkReset.WarmStep.CONNECT, AirLinkReset.warmLinkStep(true, false, 0))
        assertEquals(AirLinkReset.WarmStep.SKIP, AirLinkReset.warmLinkStep(true, true, 0))
        assertEquals(AirLinkReset.WarmStep.SKIP, AirLinkReset.warmLinkStep(false, false, 1_000))
    }

    @Test fun releaseWindowOutlastsSamsungFourSecondGattIdleTimeout() {
        // Samsung's Bluetooth stack starts a 4 s idle timer when the last GATT client disconnects;
        // reconnecting sooner cancels it and keeps the stale ACL open.
        assertTrue(AirLinkReset.RELEASE_MS > 4_000L)
        assertTrue(AirLinkReset.MIN_RELEASE_MS in 500L..AirLinkReset.RELEASE_MS)
        assertTrue(AirLinkReset.POST_DISCONNECT_SETTLE_MS > 0L)
    }

    @Test fun shortenedDeadlineHonorsSettleMinimumAndCeiling() {
        val start = 10_000L
        val ceiling = start + AirLinkReset.RELEASE_MS
        // Pixel (~1 s idle timer): lower bound MIN_RELEASE_MS (2.5 s) keeps the proven baseline.
        assertEquals(
            start + AirLinkReset.MIN_RELEASE_MS,
            AirLinkReset.shortenedDeadline(start, disconnectedAtMillis = 11_000L, ceiling),
        )
        // Samsung (~4 s idle timer): settles 500 ms after the ACL drops (4.5 s).
        assertEquals(
            14_000L + AirLinkReset.POST_DISCONNECT_SETTLE_MS,
            AirLinkReset.shortenedDeadline(start, disconnectedAtMillis = 14_000L, ceiling),
        )
        // Immediate disconnect: lower bound MIN_RELEASE_MS still holds.
        assertEquals(
            start + AirLinkReset.MIN_RELEASE_MS,
            AirLinkReset.shortenedDeadline(start, disconnectedAtMillis = start + 50L, ceiling),
        )
        // Disconnect near the ceiling never extends past the existing deadline.
        assertEquals(
            ceiling,
            AirLinkReset.shortenedDeadline(start, disconnectedAtMillis = ceiling - 100L, ceiling),
        )
    }
}
