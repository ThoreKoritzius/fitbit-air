package dev.airpulse.fitbit_air_example

/**
 * Merges notification bursts so each Air session is followed by a quiet window.
 *
 * Every command opens a tracker session that competes with Google Health. The
 * first alert dispatches immediately; alerts arriving while a command runs or
 * within the quiet window after it finished join one follow-up command, sent
 * when the cooldown ends. Calls bypass that timer but never overlap a command.
 * Keep queued messages separate so an ended call cannot release them early.
 *
 * Give Google Health time to sync after handoff. Manual syncs on a Pixel 7
 * Pro took 5–12 s. Only a verified standalone notification can shorten the
 * next window. Sustained bursts, previews, calls and errors keep the full gap.
 */
internal class RelayCoalescer(private val cooldownMillis: Long = 12_000) {
    sealed interface Decision {
        /** Dispatch a command for this alert now. */
        data object DispatchNow : Decision
        /** Alert joined the follow-up; schedule it at [atMillis] when non-null. */
        data class Merged(val scheduleAtMillis: Long?) : Decision
    }

    private var running = false
    private var lastFinishedAt: Long? = null
    private var windowMillis = cooldownMillis
    private var standalone = false
    private val waiting = mutableListOf<String>()
    private val calls = mutableSetOf<String>()

    val hasFollowUp: Boolean get() = waiting.isNotEmpty()

    /** A manual preview can skip idle cooldown, never a delivery or queued alert. */
    fun startPreview(): Boolean {
        if (running || waiting.isNotEmpty()) return false
        running = true
        return true
    }

    fun onAlert(alertId: String, nowMillis: Long, call: Boolean = false): Decision {
        val cooled = lastFinishedAt.let { it == null || nowMillis - it >= windowMillis }
        if (!running && waiting.isEmpty() && (call || cooled)) {
            running = true
            standalone = !call && lastFinishedAt.let { it == null || nowMillis - it >= cooldownMillis }
            return Decision.DispatchNow
        }
        waiting.add(alertId)
        if (call) calls.add(alertId)
        // Replace a pending ordinary timer if a call joins an idle queue.
        if (call && !running) return Decision.Merged(nowMillis)
        // A running command schedules the follow-up when it finishes.
        val scheduleAt = if (!running && waiting.size == 1) lastFinishedAt!! + windowMillis else null
        return Decision.Merged(scheduleAt)
    }

    /** Returns when to send the follow-up, or null when nothing is waiting. */
    fun onFinished(nowMillis: Long, verifiedHandoff: Boolean = false): Long? {
        windowMillis = if (standalone && verifiedHandoff) minOf(cooldownMillis, 8_000L) else cooldownMillis
        standalone = false
        running = false
        lastFinishedAt = nowMillis
        return nextDeadline(nowMillis)
    }

    /** No transport work took place. Keep the last actual command's deadline. */
    fun onSkipped(nowMillis: Long): Long? {
        standalone = false
        running = false
        return nextDeadline(nowMillis)
    }

    private fun nextDeadline(nowMillis: Long): Long? = when {
        waiting.isEmpty() -> null
        calls.isNotEmpty() -> nowMillis
        else -> maxOf(nowMillis, (lastFinishedAt ?: nowMillis) + windowMillis)
    }

    /** Starts the follow-up command and returns the alerts it represents. */
    fun takeFollowUp(): List<String> {
        check(!running && waiting.isNotEmpty()) { "No follow-up is ready." }
        running = true
        if (calls.isEmpty()) return cancelFollowUp()
        val batch = waiting.filter { it in calls }
        waiting.removeAll(calls)
        calls.clear()
        return batch
    }

    /** Drops a waiting follow-up (relay stopping) and returns its alerts. */
    fun cancelFollowUp(): List<String> = waiting.toList().also { waiting.clear(); calls.clear() }

    /** The alerts waiting for the follow-up, without taking them. */
    val followUp: List<String> get() = waiting.toList()
}
