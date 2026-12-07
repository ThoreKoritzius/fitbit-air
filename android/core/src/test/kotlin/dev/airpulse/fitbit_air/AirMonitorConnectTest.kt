package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class AirMonitorConnectTest {
    private val failures = mutableListOf<String>()
    private val fail: (String, String) -> Unit = { code, _ -> failures += code }

    @Test fun `a revoked permission on a delayed connect ends the stream instead of escaping`() {
        // The monitor's connect after a link release runs from a timer, outside any caller's catch.
        val gatt = AirMonitorConnect.open<Any>("EVENT_CONNECT", fail) { throw SecurityException("revoked") }
        assertNull(gatt)
        assertEquals(listOf("BLUETOOTH_PERMISSION"), failures)
    }

    @Test fun `any other refused connection fails with the monitor's own code`() {
        assertNull(AirMonitorConnect.open<Any>("CHANNEL_CONNECT", fail) { throw IllegalStateException("adapter off") })
        assertNull(AirMonitorConnect.open<Any>("CHANNEL_CONNECT", fail) { null })
        assertEquals(listOf("CHANNEL_CONNECT", "CHANNEL_CONNECT"), failures)
    }

    @Test fun `a connection that opens is returned and reports nothing`() {
        val connection = Any()
        assertSame(connection, AirMonitorConnect.open("EVENT_CONNECT", fail) { connection })
        assertTrue(failures.isEmpty())
    }
}
