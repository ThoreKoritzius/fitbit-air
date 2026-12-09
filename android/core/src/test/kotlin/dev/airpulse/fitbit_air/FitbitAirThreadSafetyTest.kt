package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class FitbitAirThreadSafetyTest {
    @Test fun `off-main calls are marshalled onto the main thread`() {
        val posted = mutableListOf<() -> Unit>()
        val hub = AirStreamHub(isMainThread = { false }, postMain = { posted += it })
        val ran = mutableListOf<String>()

        hub.onMain { ran += "first" }
        hub.onMain { ran += "second" }

        assertTrue(ran.isEmpty())
        assertEquals(2, posted.size)

        posted.forEach { it() }
        assertEquals(listOf("first", "second"), ran)
    }

    @Test fun `main-thread calls execute directly without extra posting`() {
        val posted = mutableListOf<() -> Unit>()
        val hub = AirStreamHub(isMainThread = { true }, postMain = { posted += it })
        var ran = false

        hub.onMain { ran = true }

        assertTrue(ran)
        assertTrue(posted.isEmpty())
    }

    @Test fun `cancelling a stream before its marshalled start prevents starting`() {
        val posted = mutableListOf<() -> Unit>()
        val hub = AirStreamHub(isMainThread = { false }, postMain = { posted += it })
        var started = false
        var stopped = false

        val subscription = hub.watch<Int>(
            stream = "connection",
            parse = { it["v"] as Int },
            onValue = {},
            onError = {},
            start = { started = true },
            stop = { stopped = true },
        )
        subscription.cancel()

        posted.forEach { it() }
        assertFalse(started)
        assertFalse(stopped)
    }

    @Test fun `cancelling a stream stops delivery of already-posted events`() {
        val posted = mutableListOf<() -> Unit>()
        val hub = AirStreamHub(isMainThread = { true }, postMain = { posted += it })
        var sink: AirEventSink? = null
        val received = mutableListOf<Int>()
        var stopped = false

        val subscription = hub.watch<Int>(
            stream = "connection",
            parse = { it["v"] as Int },
            onValue = { received += it },
            onError = {},
            start = { sink = it },
            stop = { stopped = true },
        )
        sink!!.success(mapOf("v" to 1))
        subscription.cancel()
        posted.forEach { it() }

        assertTrue(stopped)
        assertTrue(received.isEmpty())
    }
}
