package dev.airpulse.fitbit_air

/**
 * A secure session that never started because the Air sent nothing back at
 * all, not even the Gattlink reply it gives within a second.
 *
 * Observed (Pixel 7 Pro, Android 17): after a run of link-supervision
 * timeouts, Android kept the Air "connected" while nothing reached either
 * end, for Air Relay and Google Health alike, for over half an hour. A
 * fresh GATT client rides the same stale link, so reconnecting did not help;
 * switching Bluetooth off and on did. AOSP drops an LE link about a second
 * after its last client lets go, but Samsung's Bluetooth stack (observed on
 * Galaxy S24 Ultra / SM-S928B, Android 17) starts a 4-second link idle timer
 * (`gatt_set_idle_timeout: idle_timeout=4`). Letting go for [RELEASE_MS]
 * clears that timer with margin so the stale ACL actually closes (unless
 * another app still holds it).
 *
 * When Google Health is the reason a handshake stalls, the Air does answer
 * (its replies race ours), so a silent Air is reported as
 * [AirCommandFailure.NO_REPLY]: nothing was sent, and it is safe to retry
 * once the link is new.
 */
internal object AirLinkReset {
    /** Long enough for Android (including Samsung's 4 s idle timer) to tear the link down. */
    const val RELEASE_MS = 5_500L

    /** The failure for a handshake that never completed, given what the Air sent back. */
    fun handshakeFailure(packetsFromAir: Int): String =
        if (packetsFromAir == 0) AirCommandFailure.NO_REPLY else "HANDSHAKE_TIMEOUT"

    /** Whether the link has to be let go of completely, not just reconnected. */
    fun needsRelease(code: String, packetsFromAir: Int): Boolean =
        code == AirCommandFailure.NO_REPLY && packetsFromAir == 0

    /**
     * Whether the link itself is stale: the warm link was abandoned for silence
     * and the fresh connection that replaced it heard nothing in the same
     * window. A healthy Air's first packet arrives within about a second
     * (0.06–1.0 s in field logs), so two silent windows in a row say more
     * than two more handshake attempts would.
     */
    fun silentAfterFallback(fellBackForSilence: Boolean, packetsFromAir: Int): Boolean =
        fellBackForSilence && packetsFromAir == 0

    /** What a warm-link opener (cleanup, the watchdog, keepLinkWarm) may do now. */
    enum class WarmStep { CONNECT, WAIT, SKIP }

    /**
     * The one decision every warm-link opener goes through, so none of them
     * reconnects while the link is released: [releaseRemainingMillis] from
     * [AirLinkRelease.remaining].
     */
    fun warmLinkStep(wanted: Boolean, operationRunning: Boolean, releaseRemainingMillis: Long): WarmStep = when {
        !wanted || operationRunning -> WarmStep.SKIP
        releaseRemainingMillis > 0 -> WarmStep.WAIT
        else -> WarmStep.CONNECT
    }
}
