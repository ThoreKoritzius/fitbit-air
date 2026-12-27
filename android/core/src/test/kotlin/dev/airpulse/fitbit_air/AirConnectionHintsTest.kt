package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class AirConnectionHintsTest {
    private val events = mutableListOf<Boolean>()
    private var pending: Runnable? = null
    private var delay = 0L
    private var queries = 0
    private var connected = false
    private val hints = AirConnectionHints(
        query = { queries++; connected },
        schedule = { task, ms ->
            assertNull(pending)
            pending = task
            delay = ms
        },
        cancel = { if (pending === it) pending = null },
        emit = { events.add(it) },
    )

    private fun tick() {
        val task = requireNotNull(pending)
        pending = null
        task.run()
    }

    @Test fun missedReconnectOrLateDisconnect() {
        hints.update(true)
        assertNull(pending)
        hints.update(false)
        connected = true
        assertEquals(10_000L, delay)
        tick()
        assertEquals(listOf(true, false, true), events)
        assertNull(pending)
        hints.update(false)
        assertEquals(10_000L, delay)
        tick()
        assertEquals(listOf(true, false, true, false, true), events)
    }

    @Test fun disconnectedBacksOffAndDuplicateBroadcastsDoNotPostponeRecovery() {
        hints.update(false)
        for (ms in listOf(10_000L, 20_000L, 40_000L, 60_000L, 60_000L)) {
            hints.update(false)
            assertEquals(ms, delay)
            tick()
        }
        assertEquals(listOf(false), events)
        connected = true
        tick()
        assertEquals(listOf(false, true), events)
        assertNull(pending)
    }

    @Test fun realReconnectOrCloseWinsOverQueuedCheck() {
        hints.update(false)
        val stale = requireNotNull(pending)
        hints.update(true)
        assertNull(pending)
        stale.run()
        hints.update(false)
        hints.close()
        assertNull(pending)
        stale.run()
        hints.update(true)
        assertEquals(0, queries)
        assertEquals(listOf(false, true, false), events)
    }

    @Test fun warmWatcherRemainsBroadcastOnly() {
        val warm = AirConnectionHints(null, { _, _ -> error("no extra watchdog") }, {}, { events.add(it) })
        warm.update(false)
        warm.update(true)
        warm.update(false)
        warm.close()
        assertEquals(listOf(false, true, false), events)
    }
}
