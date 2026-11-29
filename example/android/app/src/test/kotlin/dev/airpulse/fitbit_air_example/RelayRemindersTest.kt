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
