package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

class AirPermissionStreamTest {
    @Test fun `only the current listener may start after a permission prompt`() {
        var starts = 0
        var stops = 0
        val subscription = AirPermissionStream { stops++ }
        val grants = mutableListOf<() -> Unit>()
        val requests = mutableListOf<AirReply>()
        val sink = object : AirEventSink {
            override fun success(event: Any?) = error("unexpected event")
            override fun error(code: String, message: String) = error("stale error")
            override fun endOfStream() = error("stale end")
        }
        fun listen() = subscription.listen(sink, { reply, grant -> requests += reply; grants += grant }) { starts++ }
        listen()
        subscription.cancel()
        listen()
        requests.first().error("BLUETOOTH_PERMISSION", "denied")
        grants.first()()
        assertEquals(0, starts)
        grants.last()()
        subscription.cancel()
        subscription.cancel()
        assertEquals(1, starts)
        assertEquals(1, stops)
    }
}
