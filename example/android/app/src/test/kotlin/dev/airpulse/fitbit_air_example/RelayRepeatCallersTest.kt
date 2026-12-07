package dev.airpulse.fitbit_air_example

import org.junit.Assert.*
import org.junit.Test

/** Calls that get through quiet hours. Synthetic numbers and names only. */
class RelayRepeatCallersTest {
    private val repeat = RelayRepeatCallers()
    private val mum = RelayCaller(names = setOf("Mum"), uris = setOf("tel:+4917612345678"))
    private val stranger = RelayCaller(names = setOf("+49 30 9876543"))
    private val unknown = RelayCaller(names = setOf("Unknown"))
    private val minute = 60_000L

    private fun phone(key: String, caller: RelayCaller?, at: Long) = repeat.called(key, "dialer", phoneCall = true, caller, at)

    @Test fun `a second call within 15 minutes repeats, re-posts of one call never do`() {
        assertFalse(phone("call", mum, 0))
        assertFalse(phone("call", mum, 5_000))
        repeat.ended("call")
        assertTrue(phone("call", mum, 2 * minute))
    }

    @Test fun `the same number calls again under another key, written differently`() {
        assertFalse(phone("a", stranger, 0))
        repeat.ended("a")
        assertTrue(phone("b", RelayCaller(uris = setOf("tel:030-9876543")), minute))
    }

    @Test fun `after the window the next call is a first call again`() {
        assertFalse(phone("a", mum, 0))
        repeat.ended("a")
        assertFalse(phone("a", mum, 16 * minute))
    }

    @Test fun `different people and unknown callers never repeat`() {
        assertFalse(phone("a", stranger, 0))
        repeat.ended("a")
        assertFalse(phone("a", mum, minute))
        repeat.ended("a")
        assertFalse(phone("a", unknown, 2 * minute))
        repeat.ended("a")
        assertFalse(phone("a", unknown, 3 * minute))
        repeat.ended("a")
        assertFalse(phone("a", null, 4 * minute))
    }

    @Test fun `a caller named only by a later post still counts`() {
        assertFalse(phone("a", unknown, 0))
        assertFalse(phone("a", mum, 800))
        repeat.ended("a")
        assertFalse(phone("a", RelayCaller(names = setOf("Incoming call")), minute))
        assertTrue(phone("a", mum, minute + 800))
    }

    @Test fun `app calls match by the name the app shows, only within that app`() {
        val alex = RelayCaller(names = setOf("Alex"))
        assertFalse(repeat.called("wa", "com.whatsapp", phoneCall = false, alex, 0))
        repeat.ended("wa")
        assertFalse(repeat.called("sig", "org.thoughtcrime.securesms", phoneCall = false, alex, minute))
        repeat.ended("sig")
        assertTrue(repeat.called("wa", "com.whatsapp", phoneCall = false, alex, 2 * minute))
    }

    @Test fun `a key that kept ringing past a call's length is a new call`() {
        assertFalse(phone("a", mum, 0))
        assertTrue(phone("a", mum, RelayRepeatCallers.EPISODE_MAX_MS + 1))
    }

    @Test fun `quiet hours let chosen people and repeat callers through only when on`() {
        val chosen = listOf(SavedCaller("1", "Mum", numberKeys = setOf("612345678")))
        val off = RelayCallRule(true, callers = chosen)
        assertFalse(off.breaksSilence)
        assertFalse(off.throughSilence(mum, repeat = true))
        val people = off.copy(urgentCallers = true)
        assertTrue(people.throughSilence(mum, repeat = false))
        assertFalse(people.throughSilence(stranger, repeat = true))
        val repeats = off.copy(repeatCallers = true)
        assertFalse(repeats.throughSilence(mum, repeat = false))
        assertTrue(repeats.throughSilence(stranger, repeat = true))
        // Calls turned off: nothing gets through.
        assertFalse(people.copy(enabled = false, repeatCallers = true).throughSilence(mum, repeat = true))
        assertFalse(people.copy(enabled = false).breaksSilence)
    }
}
