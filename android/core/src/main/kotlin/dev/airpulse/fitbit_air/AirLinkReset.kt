package dev.airpulse.fitbit_air

/**
 * A secure session that never started because the Air sent nothing back at
 * all, not even the Gattlink reply it gives within a second.
 *
 * Observed (Pixel 7 Pro, Android 17): after a run of link-supervision
 * timeouts, Android kept the Air "connected" while nothing reached either
 * end, for Air Relay and Google Health alike, for over half an hour. A
 * fresh GATT client rides the same stale link, so reconnecting did not help;
 * switching Bluetooth off and on did.
 *
 * Android tears an LE link down once no GATT client holds it, after an
 * OEM-specific idle timeout (about 1 s on AOSP/Pixel; 4 s on Samsung
 * SM-S928B / Android 17, `gatt_set_idle_timeout: idle_timeout=4`). Rather
 * than guessing each OEM's timer, a release holds off for up to [RELEASE_MS]
 * while watching for `ACTION_ACL_DISCONNECTED`, then shortens to
 * [POST_DISCONNECT_SETTLE_MS] after the link actually drops (while always
 * holding at least [MIN_RELEASE_MS] so every in-process client finishes
 * closing its GATT handle and stale broadcasts cannot cut recovery short).
 *
 * When Google Health is the reason a handshake stalls, the Air does answer
 * (its replies race ours), so a silent Air is reported as
 * [AirCommandFailure.NO_REPLY]: nothing was sent, and it is safe to retry
 * once the link is new.
 */
internal object AirLinkReset {
    /** Ceiling when waiting for the OS to tear down a stale LE link (or if another app holds it). */
    const val RELEASE_MS = 10_000L

    /** Minimum hold (matches the proven 2.5 s baseline) even if the ACL drops earlier. */
    const val MIN_RELEASE_MS = 2_500L

    /** Brief settle after `ACTION_ACL_DISCONNECTED` before opening a fresh GATT connection. */
    const val POST_DISCONNECT_SETTLE_MS = 500L

    /**
     * New release deadline once `ACTION_ACL_DISCONNECTED` is observed at [disconnectedAtMillis]:
     * respects both [MIN_RELEASE_MS] from [startedAtMillis] and [POST_DISCONNECT_SETTLE_MS] after
     * the disconnect, and never extends past [currentDeadlineMillis].
     */
    fun shortenedDeadline(
        startedAtMillis: Long,
        disconnectedAtMillis: Long,
        currentDeadlineMillis: Long,
    ): Long = maxOf(
        startedAtMillis + MIN_RELEASE_MS,
        disconnectedAtMillis + POST_DISCONNECT_SETTLE_MS,
    ).coerceAtMost(currentDeadlineMillis)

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
