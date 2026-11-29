package dev.airpulse.fitbit_air_example

import org.junit.Assert.*
import org.junit.Test

class RelayRemindersTest {
    private val timers = mutableMapOf<() -> Unit, Long>()
    private var active = true
    private val deliveries = mutableListOf<String>()
    private val reminders = RelayReminders(
        { delay, task -> timers[task] = delay; { timers.remove(task); Unit } },
        { active }, { deliveries += it.key },
    )
    private fun reminder(key: String) = RelayReminders.Reminder(key, "app") { it.match("app", emptySet()) }
    private fun tick() {
        val task = timers.keys.single()
        timers.remove(task)
        task()
    }

    @Test fun repostReplacesOneTimerAndDismissalInvalidatesQueuedRepeatEvenIfKeyIsReused() {
        val original = reminder("key")
        reminders.track(original, 30)
        val update = reminder("key")
        reminders.track(update, 30)
        assertFalse(reminders.current(original))
        tick()
        assertEquals(listOf("key"), deliveries)
        assertEquals(listOf(30_000L), timers.values.toList())
        reminders.remove("key")
        assertTrue(timers.isEmpty())
        reminders.track(reminder("key"), 30)
        assertFalse(reminders.current(update))
    }

    @Test fun groupedReminderFollowsTheChildEvenWhenTheSummaryStaysActive() {
        val groups = RelayGroupAlerts()
        val config = RelayRuleConfig(apps = mapOf("app" to RelayAppRule(true, repeatSeconds = 30)))
        val child = RelayGroupAlerts.Message(emptySet(), postedAt = 100, key = "message")
        groups.hold("inbox", child)
        val summary = groups.summary("inbox", "summary", android.app.Notification.GROUP_ALERT_SUMMARY, 101)!!
        val chosen = config.strongestGroupMessage("app", summary)!!.first

        val visible = mutableSetOf("message", "summary", "other-message")
        val grouped = RelayReminders(
            { delay, task -> timers[task] = delay; { timers.remove(task); Unit } },
            visible::contains, { deliveries += it.key },
        )
        val tracked = RelayReminders.Reminder(chosen.key!!, "app") { it.matchGroupMessage("app", chosen) }
        grouped.track(tracked, 30)
        tick()
        assertEquals(listOf("message"), deliveries)

        // Exercise the active-key check even if Android missed the removal callback.
        visible.remove("message")
        assertTrue("summary" in visible)
        assertFalse(grouped.current(tracked))
        tick()
        assertEquals(listOf("message"), deliveries)
        assertTrue(timers.isEmpty())
    }

    @Test fun removedChildDoesNotSupplyTheNextSummaryRule() {
        val groups = RelayGroupAlerts()
        groups.hold("inbox", RelayGroupAlerts.Message(emptySet(), postedAt = 100, key = "gone"))
        groups.removed("gone")
        assertNull(groups.summary("inbox", "summary", android.app.Notification.GROUP_ALERT_ALL, 101))
    }

    @Test fun missedRemovalIsCaughtBeforeDelivery() {
        reminders.track(reminder("key"), 60)
        active = false
        tick()
        assertTrue(deliveries.isEmpty())
        assertTrue(timers.isEmpty())
    }

    @Test fun activeRemindersAdoptNewIntervalAndStopWhenDisabled() {
        reminders.track(reminder("key"), 30)
        fun setInterval(seconds: Int) = reminders.refresh(RelayRuleConfig(
            apps = mapOf("app" to RelayAppRule(true, repeatSeconds = seconds))))
        setInterval(300)
        assertEquals(listOf(300_000L), timers.values.toList())
        setInterval(0)
        assertTrue(timers.isEmpty())
    }
}
