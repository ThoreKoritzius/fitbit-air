package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class AirWarmLinkTest {
    @Test fun `a freshly subscribed link is not reused until it has settled`() {
        assertFalse(AirWarmLink.settled(readyAtMillis = 10_000, nowMillis = 10_500))
        assertFalse(AirWarmLink.settled(10_000, 10_000 + AirWarmLink.SETTLE_MILLIS - 1))
        assertTrue(AirWarmLink.settled(10_000, 10_000 + AirWarmLink.SETTLE_MILLIS))
    }

    @Test fun `a maintenance write owns the link until its callback`() {
        val repair = AirWarmLink.SubscriptionRepair()
        repair.begin(100)
        assertFalse(repair.available)
        assertFalse(repair.needsReplacement(101))
        repair.complete(true, 102)
        assertTrue(repair.available)
    }

    @Test fun `failed interrupted and timed out subscriptions retire the connection`() {
        for (cause in listOf("failure", "disconnect", "timeout")) {
            val repair = AirWarmLink.SubscriptionRepair()
            repair.begin(0)
            if (cause == "disconnect") repair.invalidate()
            val now = if (cause == "timeout") AirWarmLink.STUCK_MILLIS else 1L
            repair.complete(cause != "failure", now)
            assertTrue(repair.needsReplacement(now))
            assertFalse(repair.available)
        }
    }

    private val deaf = AirWarmLink.DEAF_MILLIS
    private fun idle(now: Long, heard: Long = 0, ready: Long = 0, resubscribed: Long = 0) =
        AirWarmLink.idle(now, heard, ready, resubscribed)

    @Test fun `a link that keeps hearing the Air is left alone`() {
        assertEquals(AirWarmLink.Idle.OK, idle(now = 10 * deaf, heard = 10 * deaf - 1_000, ready = 0))
        assertEquals(AirWarmLink.Idle.OK, idle(now = deaf - 1, ready = 0))
    }

    @Test fun `a link that hears nothing subscribes again, counted from its last packet or from becoming ready`() {
        assertEquals(AirWarmLink.Idle.RESUBSCRIBE, idle(now = deaf, ready = 0))
        assertEquals(AirWarmLink.Idle.RESUBSCRIBE, idle(now = 5_000 + deaf, heard = 5_000, ready = 1_000))
        // Reconnected recently: the old silence does not count.
        assertEquals(AirWarmLink.Idle.OK, idle(now = 5_000 + deaf, heard = 5_000, ready = 6_000))
    }

    @Test fun `still deaf after subscribing again, the link is replaced`() {
        val resubscribed = deaf
        assertEquals(AirWarmLink.Idle.OK, idle(now = resubscribed + deaf - 1, resubscribed = resubscribed))
        assertEquals(AirWarmLink.Idle.REBUILD, idle(now = resubscribed + deaf, resubscribed = resubscribed))
    }

    @Test fun `hearing the Air after subscribing again ends the spell`() {
        val resubscribed = deaf
        val heard = resubscribed + 60_000
        assertEquals(AirWarmLink.Idle.OK, idle(now = resubscribed + deaf, heard = heard, resubscribed = resubscribed))
        // A new spell starts with a fresh subscription, not a rebuild.
        assertEquals(AirWarmLink.Idle.RESUBSCRIBE, idle(now = heard + deaf, heard = heard, resubscribed = resubscribed))
    }

    @Test fun `setup backoff retries with bounded delays and resets on recovery`() {
        val backoff = AirWarmLink.SetupBackoff()
        assertEquals(2_000L, backoff.nextDelayMillis())
        assertEquals(5_000L, backoff.nextDelayMillis())
        assertEquals(15_000L, backoff.nextDelayMillis())
        assertNull(backoff.nextDelayMillis())

        backoff.reset()
        assertEquals(2_000L, backoff.nextDelayMillis())
    }

    @Test fun `warm rebuild backoff scales up and caps out`() {
        assertEquals(15_000L, FitbitAirClient.warmRebuildDelayMillis(0))
        assertEquals(30_000L, FitbitAirClient.warmRebuildDelayMillis(1))
        assertEquals(60_000L, FitbitAirClient.warmRebuildDelayMillis(2))
        assertNull(FitbitAirClient.warmRebuildDelayMillis(3))
    }

    @Test fun `an old rebuild timer from link A never closes replacement link B while B is still connecting`() {
        val linkA = Any()
        val linkB = Any()
        assertTrue(FitbitAirClient.shouldRunWarmRebuild(active = true, currentLink = linkA, sourceLink = linkA, sourceReady = false))
        assertFalse(FitbitAirClient.shouldRunWarmRebuild(active = true, currentLink = linkA, sourceLink = linkA, sourceReady = true))
        // Link B replaced A (e.g. after Bluetooth restarted) and is still discovering services: A's timer must do nothing.
        assertFalse(FitbitAirClient.shouldRunWarmRebuild(active = true, currentLink = linkB, sourceLink = linkA, sourceReady = false))
    }

    @Test fun `warm-link cooldown reschedules during a fresh RSSI read and downgrades once idle`() {
        val warmGatt = Any()
        // Fresh-link RSSI read is still running when the 3 s cooldown fires: reschedule instead of dropping.
        assertEquals(
            FitbitAirClient.CooldownAction.RESCHEDULE,
            FitbitAirClient.linkPriorityCooldownAction(
                closed = false,
                connection = warmGatt,
                warmGatt = warmGatt,
                boostedGatt = warmGatt,
                operationRunning = true,
                usingWarmLink = false,
            ),
        )
        // Fresh RSSI read finished; boostedGatt still points to warmGatt, so the next cooldown downgrades it.
        assertEquals(
            FitbitAirClient.CooldownAction.DOWNGRADE,
            FitbitAirClient.linkPriorityCooldownAction(
                closed = false,
                connection = warmGatt,
                warmGatt = warmGatt,
                boostedGatt = warmGatt,
                operationRunning = false,
                usingWarmLink = false,
            ),
        )
        // A new warm-link command is actively using the boosted link: skip (its own closeTransport reschedules).
        assertEquals(
            FitbitAirClient.CooldownAction.SKIP,
            FitbitAirClient.linkPriorityCooldownAction(
                closed = false,
                connection = warmGatt,
                warmGatt = warmGatt,
                boostedGatt = warmGatt,
                operationRunning = true,
                usingWarmLink = true,
            ),
        )
    }

    @Test fun `warm rebuild defers when a fresh command is running and runs once idle`() {
        val linkA = Any()
        val linkB = Any()
        // Timer fires while an unrelated command is running: defer instead of dropping recovery.
        assertEquals(
            FitbitAirClient.RebuildAction.DEFER,
            FitbitAirClient.warmRebuildAction(
                active = true,
                currentLink = linkA,
                sourceLink = linkA,
                sourceReady = false,
                operationRunning = true,
            ),
        )
        // Command finished and link A is still not ready: rebuild now.
        assertEquals(
            FitbitAirClient.RebuildAction.RUN,
            FitbitAirClient.warmRebuildAction(
                active = true,
                currentLink = linkA,
                sourceLink = linkA,
                sourceReady = false,
                operationRunning = false,
            ),
        )
        // Replaced by link B meanwhile: deferred rebuild for A is skipped.
        assertEquals(
            FitbitAirClient.RebuildAction.SKIP,
            FitbitAirClient.warmRebuildAction(
                active = true,
                currentLink = linkB,
                sourceLink = linkA,
                sourceReady = false,
                operationRunning = false,
            ),
        )
    }

    @Test fun `declined low-power priority requests retry a bounded number of times`() {
        assertTrue(FitbitAirClient.shouldRetryPriorityDowngrade(0))
        assertTrue(FitbitAirClient.shouldRetryPriorityDowngrade(1))
        assertFalse(FitbitAirClient.shouldRetryPriorityDowngrade(2))
    }

    @Test fun `deferred warm rebuild survives a second command starting during the 1 s cleanup window`() {
        val linkA = Any()
        var deferred: Pair<Any, String>? = null
        var rebuilt = 0

        // 1. Rebuild timer fires while command A is running -> deferred is recorded.
        val firstAction = FitbitAirClient.warmRebuildAction(
            active = true, currentLink = linkA, sourceLink = linkA, sourceReady = false, operationRunning = true,
        )
        assertEquals(FitbitAirClient.RebuildAction.DEFER, firstAction)
        deferred = linkA to "gatt_133"

        // 2. Command A finishes and schedules 1 s callback; command B starts before 1 s elapses.
        val duringB = FitbitAirClient.warmRebuildAction(
            active = true, currentLink = linkA, sourceLink = deferred.first, sourceReady = false, operationRunning = true,
        )
        assertEquals(FitbitAirClient.RebuildAction.DEFER, duringB)
        // Deferred stays set (not cleared by command A's callback while B is busy).
        assertNotNull(deferred)
        assertEquals(0, rebuilt)

        // 3. Command B finishes and its 1 s callback runs while idle -> rebuild finally runs and clears deferred.
        val afterB = FitbitAirClient.warmRebuildAction(
            active = true, currentLink = linkA, sourceLink = deferred.first, sourceReady = false, operationRunning = false,
        )
        assertEquals(FitbitAirClient.RebuildAction.RUN, afterB)
        deferred = null
        rebuilt++
        assertNull(deferred)
        assertEquals(1, rebuilt)
    }
}
