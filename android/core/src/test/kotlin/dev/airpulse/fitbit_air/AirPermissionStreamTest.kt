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

    @Test fun `concurrent permission requests share one prompt and queue scan upgrades`() {
        val queue = AirPermissionQueue()
        val ran = mutableListOf<String>()
        val errors = mutableListOf<String>()
        fun reply(tag: String) = object : AirReply {
            override fun success(value: Any?) {}
            override fun error(code: String, message: String) { errors += "$tag:$code" }
        }

        // Two connect-only callers share one prompt.
        assertEquals(false, queue.enqueue(needsScan = false, reply("a")) { ran += "a" })
        assertEquals(null, queue.enqueue(needsScan = false, reply("b")) { ran += "b" })
        // A scan caller waits for the connect prompt to finish before launching its own.
        assertEquals(null, queue.enqueue(needsScan = true, reply("scan")) { ran += "scan" })

        assertEquals(true, queue.onResult { true })
        assertEquals(listOf("a", "b"), ran)
        assertEquals(emptyList<String>(), errors)

        assertEquals(null, queue.onResult { false })
        assertEquals(listOf("scan:BLUETOOTH_PERMISSION"), errors)
    }

    @Test fun `partial grant lets connect-only callers succeed while failing only scan callers`() {
        val queue = AirPermissionQueue()
        val ran = mutableListOf<String>()
        val errors = mutableListOf<String>()
        fun reply(tag: String) = object : AirReply {
            override fun success(value: Any?) {}
            override fun error(code: String, message: String) { errors += "$tag:$code" }
        }

        // Scan prompt starts, then a connect-only caller joins the same in-flight prompt.
        assertEquals(true, queue.enqueue(needsScan = true, reply("scan")) { ran += "scan" })
        assertEquals(null, queue.enqueue(needsScan = false, reply("connect")) { ran += "connect" })

        // Android grants BLUETOOTH_CONNECT (!needsScan) but denies BLUETOOTH_SCAN (needsScan).
        assertEquals(null, queue.onResult { needsScan -> !needsScan })
        assertEquals(listOf("connect"), ran)
        assertEquals(listOf("scan:BLUETOOTH_PERMISSION"), errors)
    }

    @Test fun `cancelAll fails both in-flight and queued permission requests`() {
        val queue = AirPermissionQueue()
        val errors = mutableListOf<String>()
        fun reply(tag: String) = object : AirReply {
            override fun success(value: Any?) {}
            override fun error(code: String, message: String) { errors += "$tag:$code" }
        }

        assertEquals(false, queue.enqueue(needsScan = false, reply("a")) { error("should not run") })
        assertEquals(null, queue.enqueue(needsScan = true, reply("b")) { error("should not run") })
        queue.cancelAll()

        assertEquals(listOf("a:CANCELLED", "b:CANCELLED"), errors)
        assertEquals(false, queue.isPending)
    }
}
