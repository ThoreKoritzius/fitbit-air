package dev.airpulse.fitbit_air_example

import org.junit.Assert.*
import org.junit.Test

/** Call sequences with fake time: which signal rings the Air, and what stops it. */
class RelayCallLifecycleTest {
    private val phone = RelayPhoneCalls.KEY

    private class FakeTimers : RelayTimers {
        var now = 0L
        private val tasks = mutableListOf<Triple<Long, () -> Unit, BooleanArray>>()

        override fun post(delayMillis: Long, task: () -> Unit): () -> Unit {
            val cancelled = booleanArrayOf(false)
            tasks += Triple(now + delayMillis, task, cancelled)
            return { cancelled[0] = true }
        }

        fun advanceTo(time: Long) {
            while (true) {
                val next = tasks.filter { !it.third[0] && it.first <= time }.minByOrNull { it.first } ?: break
                tasks.remove(next)
                now = next.first
                next.second()
            }
            now = time
        }
    }

    /** Stands in for the relay: rings until ended, like RelayRingingCalls plus the wrist ring. */
    private class Relay(timers: FakeTimers) : RelayCallLifecycle.Callbacks {
        val ringing = mutableSetOf<String>()
        val rings = mutableListOf<String>()
        val ends = mutableListOf<String>()
        val outcomes = mutableMapOf<String, String>()
        /** Who each ring said was calling. */
        val callers = mutableMapOf<String, RelayCaller?>()
        var onlyCallers = false
        /** Who counts as chosen; like the relay, a call for anyone else is not registered as ringing. */
        var chosen: (RelayCaller?) -> Boolean = { true }
        val lifecycle = RelayCallLifecycle(timers, this)

        private fun ring(key: String, caller: RelayCaller?) {
            if (key in ringing) return
            if (onlyCallers && !chosen(caller)) { outcomes[key] = "caller_not_chosen"; return }
            ringing += key; rings += key; callers[key] = caller
        }
        override fun ringNotification(packageName: String, key: String, postedAt: Long, caller: RelayCaller?) = ring(key, caller)
        override fun ringPhoneCall(caller: RelayCaller?) = ring(RelayPhoneCalls.KEY, caller)
        override fun needsCaller() = onlyCallers
        override fun end(key: String, reason: String) {
            if (ringing.remove(key)) ends += key
            lifecycle.ended(key)
        }
        override fun outcome(key: String, outcome: String) { outcomes[key] = outcome }
        override fun isRinging(key: String) = key in ringing
    }

    private fun setup(listening: Boolean = true): Pair<FakeTimers, Relay> {
        val timers = FakeTimers()
        return timers to Relay(timers).apply { lifecycle.listening = listening }
    }

    /** What the notification listener does with a post: route it, then hand it to the lifecycle. */
    private fun Relay.post(key: String, callType: Int, isCall: Boolean, callStyle: Boolean = true, declaredType: Int = callType) {
        val tracked = key in ringing || lifecycle.tracks(key)
        when (RelayCallPolicy.route(callType, isCall, tracked, callStyle, declaredType)) {
            RelayCallPolicy.Route.INCOMING -> lifecycle.incoming("dialer", key, 0, phoneApp = true)
            RelayCallPolicy.Route.NOT_RINGING -> lifecycle.notRinging(key, "no longer ringing")
            RelayCallPolicy.Route.NONE -> Unit
        }
    }

    private val incoming = RelayCallPolicy.INCOMING

    @Test fun `a re-post without its call category during the wait still rings`() {
        // Review: the listener only forwarded a category-less re-post for a key already ringing,
        // so a removal during the wait lost the call when the call state missed it.
        val (timers, relay) = setup()
        relay.post("n", callType = incoming, isCall = true)
        timers.advanceTo(500)
        relay.lifecycle.removed("n")
        timers.advanceTo(600)
        relay.post("n", callType = 0, isCall = false, declaredType = incoming)
        timers.advanceTo(2_100)
        assertEquals(listOf("n"), relay.rings)
        // Removed for good: the ring ends after the grace period.
        relay.lifecycle.removed("n")
        timers.advanceTo(4_000)
        assertEquals(listOf("n"), relay.ends)
        assertFalse(relay.lifecycle.tracks("n"))
    }

    @Test fun `a late notification update after the call state ended the call never rings`() {
        // Review: the skipped notification stayed tracked, so a category-less CallStyle update
        // after IDLE counted as the call going on and rang 1.5 s later on an idle phone.
        val (timers, relay) = setup()
        relay.lifecycle.callState(PhoneCallState.RINGING)
        relay.post("n", callType = incoming, isCall = true)
        assertEquals("via_call_state", relay.outcomes["n"])
        relay.lifecycle.callState(PhoneCallState.IDLE)
        assertEquals(listOf(phone), relay.ends)
        assertFalse(relay.lifecycle.tracks("n"))
        relay.post("n", callType = 0, isCall = false, declaredType = 0)
        relay.lifecycle.removed("n")
        timers.advanceTo(1_000)
        relay.post("n", callType = 0, isCall = false, declaredType = 0)
        timers.advanceTo(10_000)
        assertEquals(listOf(phone), relay.rings)
        assertTrue(relay.ringing.isEmpty())
        assertFalse(relay.lifecycle.tracks("n"))
    }

    @Test fun `a call waiting notification stays untracked after the call`() {
        val (timers, relay) = setup()
        relay.lifecycle.callState(PhoneCallState.IN_CALL)
        relay.post("w", callType = incoming, isCall = true)
        relay.lifecycle.callState(PhoneCallState.IDLE)
        relay.post("w", callType = 0, isCall = false, declaredType = 0)
        timers.advanceTo(10_000)
        assertTrue(relay.rings.isEmpty())
    }

    @Test fun `a call notification removed during the wait and not re-posted never rings`() {
        val (timers, relay) = setup()
        relay.post("n", callType = incoming, isCall = true)
        timers.advanceTo(500)
        relay.lifecycle.removed("n")
        assertTrue(relay.lifecycle.tracks("n"))
        timers.advanceTo(10_000)
        assertTrue(relay.rings.isEmpty())
        assertFalse(relay.lifecycle.tracks("n"))
    }

    @Test fun `allowing the call state while a call rings takes over that ring`() {
        // Review: the call state used to start a second ring and answering left the first one going.
        val (_, relay) = setup(listening = false)
        relay.post("n", callType = incoming, isCall = true)
        assertEquals(listOf("n"), relay.rings)
        relay.lifecycle.listening = true
        relay.lifecycle.callState(PhoneCallState.RINGING)
        assertEquals(listOf("n"), relay.rings)
        relay.lifecycle.callState(PhoneCallState.IN_CALL)
        assertEquals(listOf("n"), relay.ends)
        assertTrue(relay.ringing.isEmpty())
    }

    @Test fun `answered re-post ends the ring through the listener route`() {
        val (_, relay) = setup(listening = false)
        relay.post("n", callType = incoming, isCall = true)
        relay.post("n", callType = RelayCallPolicy.ONGOING, isCall = true)
        assertEquals(listOf("n"), relay.ends)
    }

    @Test fun `call state first rings once and answering stops it`() {
        val (timers, relay) = setup()
        relay.lifecycle.callState(PhoneCallState.RINGING)
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true)
        timers.advanceTo(5_000)
        assertEquals(listOf(phone), relay.rings)
        assertEquals("via_call_state", relay.outcomes["n"])
        relay.lifecycle.callState(PhoneCallState.IN_CALL)
        assertEquals(listOf(phone), relay.ends)
        assertTrue(relay.ringing.isEmpty())
    }

    @Test fun `a re-post during the wait still rings when the call state misses the call`() {
        // Review: the end timer of the removal used to fire later and cancel the re-post's fallback.
        val (timers, relay) = setup()
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true)
        timers.advanceTo(500)
        relay.lifecycle.removed("n")
        timers.advanceTo(600)
        relay.lifecycle.incoming("dialer", "n", 600, phoneApp = true)
        timers.advanceTo(10_000)
        assertEquals(listOf("n"), relay.rings)
        assertTrue(relay.ends.isEmpty())
        assertTrue("n" in relay.ringing)
    }

    @Test fun `once the call state confirms the call, a removed notification cannot stop the ring`() {
        // Review: the fallback rang under the notification key; a late RINGING must own its lifetime.
        val (timers, relay) = setup()
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true)
        timers.advanceTo(1_500)
        assertEquals(listOf("n"), relay.rings)
        relay.lifecycle.callState(PhoneCallState.RINGING)
        assertEquals(listOf("n"), relay.rings) // no second ring
        relay.lifecycle.removed("n")
        relay.lifecycle.notRinging("n", "no longer ringing")
        timers.advanceTo(10_000)
        assertTrue(relay.ends.isEmpty())
        relay.lifecycle.callState(PhoneCallState.IN_CALL)
        assertEquals(listOf("n"), relay.ends)
        assertTrue(relay.ringing.isEmpty())
    }

    @Test fun `answering stops a notification ring the call state never confirmed`() {
        val (timers, relay) = setup()
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true)
        timers.advanceTo(2_000)
        relay.lifecycle.callState(PhoneCallState.IN_CALL)
        assertEquals(listOf("n"), relay.ends)
    }

    @Test fun `a notification removed for good ends its ring after the grace period`() {
        val (timers, relay) = setup()
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true)
        timers.advanceTo(1_500)
        relay.lifecycle.removed("n")
        timers.advanceTo(2_900)
        assertTrue(relay.ends.isEmpty())
        timers.advanceTo(3_000)
        assertEquals(listOf("n"), relay.ends)
    }

    @Test fun `a notification removed during the wait never rings`() {
        val (timers, relay) = setup()
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true)
        timers.advanceTo(500)
        relay.lifecycle.removed("n")
        timers.advanceTo(10_000)
        assertTrue(relay.rings.isEmpty())
    }

    @Test fun `a call waiting during a call never rings`() {
        val (timers, relay) = setup()
        relay.lifecycle.callState(PhoneCallState.IN_CALL)
        relay.lifecycle.incoming("dialer", "w", 0, phoneApp = true)
        timers.advanceTo(10_000)
        assertTrue(relay.rings.isEmpty())
        assertEquals("call_waiting", relay.outcomes["w"])
    }

    @Test fun `without the call state notifications ring at once and re-posts keep ringing`() {
        val (timers, relay) = setup(listening = false)
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true)
        assertEquals(listOf("n"), relay.rings)
        relay.lifecycle.removed("n")
        timers.advanceTo(1_000)
        relay.lifecycle.incoming("dialer", "n", 1_000, phoneApp = true)
        timers.advanceTo(10_000)
        assertTrue(relay.ends.isEmpty())
        relay.lifecycle.notRinging("n", "no longer ringing")
        assertEquals(listOf("n"), relay.ends)
    }

    @Test fun `app calls never wait for the call state`() {
        val (_, relay) = setup()
        relay.lifecycle.incoming("com.whatsapp", "wa", 0, phoneApp = false)
        assertEquals(listOf("wa"), relay.rings)
    }

    private val mum = RelayCaller(names = setOf("Mum"), uris = setOf("tel:+4917612345678"))

    @Test fun `with only my callers the call state rings with the caller its notification named`() {
        val (timers, relay) = setup()
        relay.onlyCallers = true
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true, caller = mum)
        timers.advanceTo(300)
        relay.lifecycle.callState(PhoneCallState.RINGING)
        assertEquals(listOf(phone), relay.rings)
        assertEquals(mum, relay.callers[phone])
    }

    @Test fun `with only my callers the call state waits for a late notification to name the caller`() {
        val (timers, relay) = setup()
        relay.onlyCallers = true
        relay.lifecycle.callState(PhoneCallState.RINGING)
        assertTrue(relay.rings.isEmpty())
        assertEquals("waiting_for_caller", relay.outcomes[phone])
        // Some phones post the call notification seconds after the call state.
        timers.advanceTo(4_000)
        relay.lifecycle.incoming("dialer", "n", 4_000, phoneApp = true, caller = mum)
        assertEquals(listOf(phone), relay.rings)
        assertEquals(mum, relay.callers[phone])
        assertEquals("via_call_state", relay.outcomes["n"])
    }

    @Test fun `a caller never named does not ring and does not carry over to the next call`() {
        val (timers, relay) = setup()
        relay.onlyCallers = true
        relay.lifecycle.callState(PhoneCallState.RINGING)
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true, caller = RelayCaller())
        timers.advanceTo(30_000)
        assertTrue(relay.rings.isEmpty())
        relay.lifecycle.callState(PhoneCallState.IDLE)
        relay.lifecycle.callState(PhoneCallState.RINGING)
        assertTrue(relay.rings.isEmpty())
        assertEquals("waiting_for_caller", relay.outcomes[phone])
    }

    @Test fun `an earlier call's caller is forgotten once that call ends`() {
        val (timers, relay) = setup()
        relay.onlyCallers = true
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true, caller = mum)
        relay.lifecycle.callState(PhoneCallState.RINGING)
        relay.lifecycle.callState(PhoneCallState.IDLE)
        relay.lifecycle.ended(phone)
        timers.advanceTo(5_000)
        relay.lifecycle.callState(PhoneCallState.RINGING)
        assertEquals(listOf(phone), relay.rings)
        assertEquals("waiting_for_caller", relay.outcomes[phone])
    }

    @Test fun `the call state rings once a later post names a chosen caller the first post did not`() {
        val (timers, relay) = setup()
        relay.onlyCallers = true
        relay.chosen = { it != null && RelayCallerMatch.matches(SavedCaller("1", "Mum"), it) }
        relay.lifecycle.callState(PhoneCallState.RINGING)
        // The Phone app posts the call before it has looked up the contact.
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true, caller = RelayCaller(names = setOf("Incoming call")))
        assertTrue(relay.rings.isEmpty())
        assertEquals("caller_not_chosen", relay.outcomes[phone])
        timers.advanceTo(800)
        relay.lifecycle.incoming("dialer", "n", 800, phoneApp = true, caller = mum)
        assertEquals(listOf(phone), relay.rings)
        assertEquals(setOf("Incoming call", "Mum"), relay.callers[phone]!!.names)
        // Further posts while it rings do not ring again.
        relay.lifecycle.incoming("dialer", "n", 900, phoneApp = true, caller = mum)
        assertEquals(listOf(phone), relay.rings)
    }

    @Test fun `without the call state a re-post that names a chosen caller rings`() {
        val (_, relay) = setup(listening = false)
        relay.onlyCallers = true
        relay.chosen = { it != null && RelayCallerMatch.matches(SavedCaller("1", "Mum"), it) }
        relay.lifecycle.incoming("dialer", "n", 0, phoneApp = true, caller = RelayCaller(names = setOf("+49 176 12345678")))
        assertTrue(relay.rings.isEmpty())
        relay.lifecycle.incoming("dialer", "n", 500, phoneApp = true, caller = mum)
        assertEquals(listOf("n"), relay.rings)
    }

    @Test fun `without only my callers the call state rings at once`() {
        val (_, relay) = setup()
        relay.lifecycle.callState(PhoneCallState.RINGING)
        assertEquals(listOf(phone), relay.rings)
        assertNull(relay.callers[phone])
    }

    @Test fun `app calls pass their caller along`() {
        val (_, relay) = setup()
        relay.lifecycle.incoming("com.whatsapp", "wa", 0, phoneApp = false, caller = mum)
        assertEquals(mum, relay.callers["wa"])
    }
}
