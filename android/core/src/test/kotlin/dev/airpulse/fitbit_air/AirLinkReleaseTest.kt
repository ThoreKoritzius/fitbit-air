package dev.airpulse.fitbit_air

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class AirLinkReleaseTest {
    private val air = "00:11:22:33:44:55"
    private val other = "66:77:88:99:AA:BB"

    @AfterEach fun forget() = AirLinkRelease.reset()

    @Test fun `a fresh command cannot pin its own link through another engine's idle join`() {
        AirLinkRelease.freshClosed(air, 100)
        assertEquals(0L, AirLinkRelease.remaining(air, 101))
        assertEquals(0L, AirLinkRelease.idleWait(other, 101))
        assertEquals(6_000L, AirLinkRelease.idleWait(air, 4_100))
        AirLinkRelease.freshClosed(air, 8_000)
        assertEquals(7_900L, AirLinkRelease.idleWait(air, 10_100))
        assertEquals(0L, AirLinkRelease.idleWait(air, 18_000))
    }

    @Test fun `a release by one client holds every client in the process back`() {
        // Two clients (one per Flutter engine) and the finder, all listening.
        val heard = mutableListOf<String>()
        AirLinkRelease.addListener { address, _ -> heard += "relay:$address" }
        AirLinkRelease.addListener { address, _ -> heard += "app:$address" }
        val until = AirLinkRelease.begin(air, nowMillis = 10_000)
        assertEquals(10_000 + AirLinkReset.RELEASE_MS, until)
        assertEquals(listOf("relay:$air", "app:$air"), heard)
        // Whoever asks next, from either client, waits for the same deadline.
        assertEquals(AirLinkReset.RELEASE_MS - 500, AirLinkRelease.remaining(air, 10_500))
        assertEquals(0L, AirLinkRelease.remaining(other, 10_500))
        assertEquals(0L, AirLinkRelease.remaining(null, 10_500))
        assertEquals(0L, AirLinkRelease.remaining(air, until))
    }

    @Test fun `a second release extends the first and never shortens it`() {
        AirLinkRelease.begin(air, nowMillis = 10_000)
        AirLinkRelease.begin(air, nowMillis = 11_000)
        assertEquals(AirLinkReset.RELEASE_MS - 500, AirLinkRelease.remaining(air, 11_500))
        AirLinkRelease.begin(air, nowMillis = 11_000, lengthMillis = 100)
        assertEquals(AirLinkReset.RELEASE_MS - 500, AirLinkRelease.remaining(air, 11_500))
    }

    @Test fun `a closed client no longer hears releases`() {
        var heard = 0
        val listener = AirLinkRelease.Listener { _, _ -> heard++ }
        AirLinkRelease.addListener(listener)
        AirLinkRelease.removeListener(listener)
        AirLinkRelease.begin(air, 0)
        assertEquals(0, heard)
    }

    @Test fun `aclDisconnected shortens an active release and wakes only shorten listeners`() {
        val begun = mutableListOf<String>()
        val shortened = mutableListOf<Pair<String, Long>>()
        AirLinkRelease.addListener { address, _ -> begun += address }
        AirLinkRelease.addShortenListener { address, until -> shortened += address to until }

        AirLinkRelease.begin(air, nowMillis = 10_000)
        assertEquals(listOf(air), begun)
        assertTrue(shortened.isEmpty())

        // Samsung ACL drops at +4 s: deadline moves from 20_000 to 14_500.
        val expected = 14_000L + AirLinkReset.POST_DISCONNECT_SETTLE_MS
        assertEquals(expected, AirLinkRelease.aclDisconnected(air, nowMillis = 14_000))
        assertEquals(AirLinkReset.POST_DISCONNECT_SETTLE_MS, AirLinkRelease.remaining(air, 14_000))
        assertEquals(0L, AirLinkRelease.remaining(air, expected))
        // Shorten listeners woke up; begin listeners were NOT fired again (monitors don't abort).
        assertEquals(listOf(air), begun)
        assertEquals(listOf(air to expected), shortened)
    }

    @Test fun `aclDisconnected enforces MIN_RELEASE_MS and ignores unknown or late addresses`() {
        AirLinkRelease.begin(air, nowMillis = 10_000)
        // Immediate disconnect (50 ms later) still holds for MIN_RELEASE_MS.
        val expectedMin = 10_000L + AirLinkReset.MIN_RELEASE_MS
        assertEquals(expectedMin, AirLinkRelease.aclDisconnected(air, nowMillis = 10_050))
        assertEquals(expectedMin - 10_050, AirLinkRelease.remaining(air, 10_050))
        // Unknown device or duplicate late disconnect does nothing.
        assertNull(AirLinkRelease.aclDisconnected(other, nowMillis = 10_100))
        assertNull(AirLinkRelease.aclDisconnected(air, nowMillis = expectedMin - 100))
    }

    @Test fun `deferredStart reschedule moves the timer earlier while preserving cancel`() {
        val reply = Reply()
        var started = 0
        deferred.defer(FitbitAirClient.Operation.ReadBattery, 10_000, reply) { started++ }
        assertEquals(listOf(10_000L), scheduler.posted.map { it.first })

        assertTrue(deferred.reschedule(500))
        assertEquals(listOf(500L), scheduler.posted.map { it.first })

        // Cancelling after reschedule still prevents execution and answers once.
        assertTrue(deferred.cancel("CANCELLED", "Stopped."))
        assertTrue(scheduler.posted.isEmpty())
        scheduler.advancePastCooldown()
        assertEquals(0, started)
        assertEquals(listOf("CANCELLED"), reply.answers)
    }

    /** A handler stand-in: runnables run only when the test advances it. */
    private class FakeScheduler {
        val posted = mutableListOf<Pair<Long, Runnable>>()
        fun schedule(delay: Long, run: Runnable) { posted += delay to run }
        fun unschedule(run: Runnable) { posted.removeAll { it.second === run } }
        fun advancePastCooldown() = posted.toList().also { posted.clear() }.forEach { it.second.run() }
    }

    /** Records how an operation's call was answered. */
    private class Reply : AirReply {
        val answers = mutableListOf<String>()
        var value: Any? = null
        override fun success(value: Any?) { answers += "success"; this.value = value }
        override fun error(code: String, message: String) { answers += code }
    }

    private val scheduler = FakeScheduler()
    private val deferred = AirDeferredStart<FitbitAirClient.Operation>(scheduler::schedule, scheduler::unschedule)
    private val ring = FitbitAirClient.Operation.Ring(intensity = 3, gapMillis = 800, maxMillis = 45_000, pulses = null)

    @Test fun `ring then stopRing during the cooldown never rings and reports zero pulses`() {
        // Air Relay: a call rings during the release, then ends; the worker calls stopRing().
        val reply = Reply()
        var pulsesStarted = 0
        deferred.defer(ring, 2_000, reply) { pulsesStarted++ }
        assertTrue(FitbitAirClient.stopWaitingRing(deferred))
        assertTrue(scheduler.posted.isEmpty())
        scheduler.advancePastCooldown()
        assertEquals(0, pulsesStarted)
        assertEquals(listOf("success"), reply.answers)
        assertEquals(FitbitAirClient.STOPPED_BEFORE_START, reply.value)
        assertEquals(0, (reply.value as Map<*, *>)["pulses"])
        // A stray stop later must not answer it again.
        assertFalse(FitbitAirClient.stopWaitingRing(deferred))
        assertEquals(1, reply.answers.size)
    }

    @Test fun `stopRing leaves a waiting operation that is not a ring alone`() {
        val reply = Reply()
        var started = 0
        deferred.defer(FitbitAirClient.Operation.ReadBattery, 2_000, reply) { started++ }
        assertFalse(FitbitAirClient.stopWaitingRing(deferred))
        scheduler.advancePastCooldown()
        assertEquals(1, started)
        assertTrue(reply.answers.isEmpty())
    }

    @Test fun `unsubscribing a stream drops its own waiting start and nothing else`() {
        val heartRate = Reply()
        var started = 0
        deferred.defer(FitbitAirClient.Operation.ReadHeartRate, 2_000, heartRate) { started++ }
        // Secure events were not the one waiting: nothing happens.
        assertFalse(FitbitAirClient.cancelWaitingStream(deferred, FitbitAirClient.Operation.CaptureSecureEvents))
        assertTrue(deferred.isWaiting)
        assertTrue(FitbitAirClient.cancelWaitingStream(deferred, FitbitAirClient.Operation.ReadHeartRate))
        scheduler.advancePastCooldown()
        assertEquals(0, started)
        assertEquals(listOf("CANCELLED"), heartRate.answers)
        assertFalse(deferred.isWaiting)
    }

    @Test fun `cancelling or closing fails a waiting operation once and it never starts`() {
        val reply = Reply()
        var started = 0
        deferred.defer(ring, 2_000, reply) { started++ }
        assertTrue(deferred.cancel("CANCELLED", "cancelled"))
        assertFalse(deferred.cancel("CANCELLED", "closed"))
        scheduler.advancePastCooldown()
        assertEquals(0, started)
        assertEquals(listOf("CANCELLED"), reply.answers)
    }

    @Test fun `a late timer after the wait ended is ignored`() {
        val captured = mutableListOf<Runnable>()
        val late = AirDeferredStart<FitbitAirClient.Operation>({ _, run -> captured += run }, { })
        var started = 0
        late.defer(ring, 1_000, Reply()) { started++ }
        FitbitAirClient.stopWaitingRing(late)
        captured.single().run()
        assertEquals(0, started)
    }

    @Test fun `a waiting operation counts as busy until it starts once`() {
        val reply = Reply()
        var started = 0
        deferred.defer(ring, 500, reply) { started++ }
        // isBusy includes it: a scan or another command is refused instead of overtaking it.
        assertTrue(deferred.isWaiting)
        assertEquals(ring, deferred.waitingFor)
        assertThrows<IllegalStateException> { deferred.defer(FitbitAirClient.Operation.ReadBattery, 500, Reply()) { } }
        scheduler.advancePastCooldown()
        assertEquals(1, started)
        assertFalse(deferred.isWaiting)
        assertTrue(reply.answers.isEmpty())
    }

    @Test fun `monitor follows the actual disconnect and ignores wakes after cancellation`() {
        var now = 0L
        val timers = mutableMapOf<Runnable, Long>()
        val posted = mutableListOf<Runnable>()
        var starts = 0
        val monitor = AirMonitorWait({ now }, { task, delay -> timers[task] = now + delay },
            { timers.remove(it) }, { posted.add(it) })
        AirLinkRelease.begin(air, now)
        monitor.start(air) { starts++ }
        assertEquals(10_000L, timers.values.single())
        now = 4_000
        AirLinkRelease.aclDisconnected(air, now)
        posted.removeAt(0).run()
        assertEquals(4_500L, timers.values.single())
        now = 4_500
        val wake = timers.keys.single()
        wake.run()
        wake.run()
        assertEquals(1, starts)
        assertTrue(timers.isEmpty())
        AirLinkRelease.begin(air, now)
        monitor.start(air) { starts++ }
        AirLinkRelease.aclDisconnected(air, now)
        monitor.stop()
        now += 10_000
        posted.single().run()
        assertEquals(1, starts)
        assertTrue(timers.isEmpty())
    }
}
