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

/**
 * Queues concurrent runtime permission requests so callers starting together
 * (e.g. `isAirPaired()` + `watchConnection()` on app launch) share the
 * in-flight Android permission prompt instead of failing with `BUSY`.
 */
internal class AirPermissionQueue {
    private data class Entry(val needsScan: Boolean, val reply: AirReply, val action: () -> Unit)

    private var activeNeedsScan: Boolean? = null
    private val inFlight = mutableListOf<Entry>()
    private val waiting = mutableListOf<Entry>()

    val isPending: Boolean get() = activeNeedsScan != null

    /**
     * Enqueues a permission-gated action. Returns the `needsScan` flag to pass
     * to `Activity.requestPermissions` if a new OS prompt should be launched
     * now, or `null` if the entry joined an existing prompt / wait queue.
     */
    fun enqueue(needsScan: Boolean, reply: AirReply, action: () -> Unit): Boolean? {
        val entry = Entry(needsScan, reply, action)
        val current = activeNeedsScan
        if (current == null) {
            activeNeedsScan = needsScan
            inFlight += entry
            return needsScan
        }
        if (!needsScan || current) {
            inFlight += entry
        } else {
            // Current prompt is connect-only; ask for scan once it finishes.
            waiting += entry
        }
        return null
    }

    /**
     * Completes the active OS prompt. Checks [hasPermission] per entry so a
     * partial grant (e.g. connect granted, scan denied) lets connect-only
     * callers proceed while failing only the scan callers. Returns the
     * `needsScan` flag for the next queued batch (if any).
     */
    fun onResult(hasPermission: (needsScan: Boolean) -> Boolean): Boolean? {
        val batch = inFlight.toList()
        inFlight.clear()
        activeNeedsScan = null
        for (entry in batch) {
            if (hasPermission(entry.needsScan)) {
                entry.action()
            } else {
                entry.reply.error("BLUETOOTH_PERMISSION", "Nearby devices permission is required.")
            }
        }
        if (waiting.isEmpty()) return null
        val next = waiting.toList()
        waiting.clear()
        val needsScan = next.any { it.needsScan }
        activeNeedsScan = needsScan
        inFlight += next
        return needsScan
    }

    /** Cancels all in-flight and waiting requests (e.g. on Activity detach). */
    fun cancelAll() {
        val all = inFlight + waiting
        inFlight.clear()
        waiting.clear()
        activeNeedsScan = null
        all.forEach { it.reply.error("CANCELLED", "The Bluetooth permission request was interrupted.") }
    }
}
