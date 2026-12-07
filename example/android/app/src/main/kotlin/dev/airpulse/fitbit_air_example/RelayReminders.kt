package dev.airpulse.fitbit_air_example

/**
 * Repeats an alert until its notification is gone. All callbacks run on the
 * relay thread; [schedule] has to keep counting while the phone sleeps.
 *
 * Reminders that share a [Reminder.group] (one app's notification group,
 * e.g. an inbox) buzz once per interval together: only the newest one still
 * on the phone delivers, and an older one takes over when it is dismissed.
 */
internal class RelayReminders(
    private val schedule: (Long, () -> Unit) -> (() -> Unit),
    private val isActive: (String) -> Boolean,
    private val deliver: (Reminder) -> Unit,
) {
    class Reminder(
        val key: String,
        val app: String,
        val group: String? = null,
        val match: (RelayRuleConfig) -> RelayMatch?,
    ) {
        var seconds = 0
        var cancel: () -> Unit = {}
        /** When it was tracked, relative to the other reminders: the newest of a group buzzes. */
        internal var order = 0L
    }

    private val entries = LinkedHashMap<String, Reminder>()
    private var nextOrder = 0L

    fun remove(key: String) { entries.remove(key)?.cancel?.invoke() }

    fun clear() {
        entries.values.forEach { it.cancel() }
        entries.clear()
    }

    fun track(reminder: Reminder, seconds: Int) {
        remove(reminder.key)
        if (seconds == 0) return
        reminder.order = nextOrder++
        entries[reminder.key] = reminder
        arm(reminder, seconds)
    }

    fun current(reminder: Reminder) = entries[reminder.key] === reminder && isActive(reminder.key)

    fun refresh(config: RelayRuleConfig) {
        for (r in entries.values.toList()) {
            val seconds = config.apps[r.app]?.repeatSeconds ?: 0
            if (seconds == 0 || r.match(config) == null) remove(r.key)
            else if (seconds != r.seconds) {
                // Keeps its place in its group: the newest message still buzzes.
                val order = r.order
                track(Reminder(r.key, r.app, r.group, r.match), seconds)
                entries[r.key]?.order = order
            }
        }
    }

    /** A newer reminder of the same group that is still on the phone buzzes instead. */
    private fun shadowed(r: Reminder): Boolean = r.group != null &&
        entries.values.any { it !== r && it.group == r.group && it.order > r.order && isActive(it.key) }

    private fun arm(r: Reminder, seconds: Int) {
        r.seconds = seconds
        r.cancel = schedule(seconds * 1000L) {
            if (entries[r.key] === r) {
                if (!isActive(r.key)) remove(r.key)
                else {
                    if (!shadowed(r)) deliver(r)
                    if (entries[r.key] === r) arm(r, seconds)
                }
            }
        }
    }
}
