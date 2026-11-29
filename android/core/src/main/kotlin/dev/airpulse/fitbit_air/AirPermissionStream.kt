package dev.airpulse.fitbit_air

/** Owns one channel's subscription across an asynchronous Android permission request. */
internal class AirPermissionStream(private val stop: () -> Unit) {
    private var active: AirEventSink? = null
    private var started = false

    fun listen(
        sink: AirEventSink,
        request: (AirReply, () -> Unit) -> Unit,
        start: (AirEventSink) -> Unit,
    ) {
        cancel()
        val listener = object : AirEventSink {
            override fun success(event: Any?) { if (active === this) sink.success(event) }
            override fun error(code: String, message: String) { if (active === this) sink.error(code, message) }
            override fun endOfStream() {
                if (active !== this) return
                active = null
                started = false
                sink.endOfStream()
            }
        }
        active = listener
        val reply = object : AirReply {
            override fun success(value: Any?) {}
            override fun error(code: String, message: String) {
                listener.error(code, message)
                listener.endOfStream()
            }
        }
        request(reply) {
            if (active === listener) {
                started = true
                start(listener)
            }
        }
    }

    fun cancel() {
        active = null
        val shouldStop = started
        started = false
        if (shouldStop) stop()
    }
}
