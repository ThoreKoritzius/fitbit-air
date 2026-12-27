package dev.airpulse.fitbit_air

/** One deadline per pre-write handshake, on the same uptime clock as Handler. */
internal class AirHandshakeDeadline(startUptimeMs: Long) {
    var dueAt = startUptimeMs + 6_000L
        private set

    /** A late or repeated collision must never extend an existing wait. */
    fun expedite(nowUptimeMs: Long): Boolean {
        val earlier = nowUptimeMs + 1_500L
        if (earlier >= dueAt) return false
        dueAt = earlier
        return true
    }
}
