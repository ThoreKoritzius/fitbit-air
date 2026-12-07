package dev.airpulse.fitbit_air

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class AirLinkReleaseTest {
    private val air = "00:11:22:33:44:55"
    private val other = "66:77:88:99:AA:BB"

    @AfterEach fun forget() = AirLinkRelease.reset()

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

    /** A handler stand-in: runnables run only when the test says so. */
    private class FakeScheduler {
        val posted = mutableListOf<Pair<Long, Runnable>>()
        fun schedule(delay: Long, run: Runnable) { posted += delay to run }
        fun unschedule(run: Runnable) { posted.removeAll { it.second === run } }
        fun runAll() = posted.toList().also { posted.clear() }.forEach { it.second.run() }
    }

    @Test fun `a ring cancelled while it waits for the release never starts and fails once`() {
        val scheduler = FakeScheduler()
        val deferred = AirDeferredStart(scheduler::schedule, scheduler::unschedule)
        var rang = 0
        val failures = mutableListOf<String>()
        deferred.defer(2_000, { rang++ }) { code, _ -> failures += code }
        assertTrue(deferred.isWaiting)
        assertEquals(2_000L, scheduler.posted.single().first)
        // The user taps Stop ringing: cancelOperation finds it waiting.
        assertTrue(deferred.cancel("CANCELLED", "cancelled"))
        assertTrue(scheduler.posted.isEmpty())
        scheduler.runAll()
        assertEquals(0, rang)
        assertEquals(listOf("CANCELLED"), failures)
        // Closing afterwards has nothing left to fail.
        assertFalse(deferred.cancel("CANCELLED", "closed"))
        assertEquals(listOf("CANCELLED"), failures)
    }

    @Test fun `a late timer after cancelling is ignored`() {
        val captured = mutableListOf<Runnable>()
        val deferred = AirDeferredStart({ _, run -> captured += run }, { })
        var started = 0
        deferred.defer(1_000, { started++ }) { _, _ -> }
        deferred.cancel("CANCELLED", "closed")
        // Even if the handler still delivers the old runnable, it does nothing.
        captured.single().run()
        assertEquals(0, started)
    }

    @Test fun `a waiting operation starts once when the release ends and blocks a second one`() {
        val scheduler = FakeScheduler()
        val deferred = AirDeferredStart(scheduler::schedule, scheduler::unschedule)
        var started = 0
        deferred.defer(500, { started++ }) { _, _ -> fail("must not fail") }
        assertThrows<IllegalStateException> { deferred.defer(500, { }) { _, _ -> } }
        scheduler.runAll()
        assertEquals(1, started)
        assertFalse(deferred.isWaiting)
        assertFalse(deferred.cancel("CANCELLED", "too late"))
    }
}
