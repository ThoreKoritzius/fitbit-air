package dev.airpulse.fitbit_air_example

/** All callbacks run on the relay thread. No wake lock is held between reminders. */
internal class RelayReminders(
    private val schedule: (Long, () -> Unit) -> (() -> Unit),
    private val isActive: (String) -> Boolean,
    private val deliver: (Reminder) -> Unit,
) {
    class Reminder(val key: String, val app: String, val match: (RelayRuleConfig) -> RelayMatch?) {
        var seconds = 0
        var cancel: () -> Unit = {}
    }

    private val entries = mutableMapOf<String, Reminder>()

    fun remove(key: String) { entries.remove(key)?.cancel?.invoke() }

    fun clear() {
        entries.values.forEach { it.cancel() }
        entries.clear()
    }

    fun track(reminder: Reminder, seconds: Int) {
        remove(reminder.key)
        if (seconds == 0) return
        entries[reminder.key] = reminder
        arm(reminder, seconds)
    }

    fun current(reminder: Reminder) = entries[reminder.key] === reminder && isActive(reminder.key)

    fun refresh(config: RelayRuleConfig) {
        for (r in entries.values.toList()) {
            val seconds = config.apps[r.app]?.repeatSeconds ?: 0
            if (seconds == 0 || r.match(config) == null) remove(r.key)
            else if (seconds != r.seconds) track(Reminder(r.key, r.app, r.match), seconds)
        }
    }

    private fun arm(r: Reminder, seconds: Int) {
        r.seconds = seconds
        r.cancel = schedule(seconds * 1000L) {
            if (entries[r.key] === r) {
                if (!isActive(r.key)) remove(r.key)
                else {
                    deliver(r)
                    if (entries[r.key] === r) arm(r, seconds)
                }
            }
        }
    }
}
