package dev.airpulse.fitbit_air_example

/** Listener and relay callbacks run on the main thread. A replacement can bind
 * before the previous listener or the draining foreground service is destroyed. */
internal class RelayListenerBinding<T : Any> {
    var current: T? = null
        private set
    private var deferred = false

    /** True when the normal resume check can run immediately. */
    fun connect(listener: T, stopping: Boolean): Boolean {
        current = listener
        deferred = stopping
        return !stopping
    }

    /** Ignore late callbacks belonging to a replaced listener. */
    fun detach(listener: T): Boolean {
        if (current !== listener) return false
        current = null
        deferred = false
        return true
    }

    /** Only consume a reconnect that happened during this teardown. The
     * caller must still check user intent, access and enabled rules. */
    fun takeDeferredResume(): Boolean {
        if (!deferred) return false
        deferred = false
        return current != null
    }
}

// Only on an explicit Retry. A device can revoke the grant during the request.
internal fun retryNotificationAccess(granted: Boolean, connected: Boolean, rebind: () -> Unit) {
    if (!granted || connected) return
    try {
        rebind()
    } catch (_: RuntimeException) {
        // Settings remains available, and Flutter re-reads both grant and binding.
    }
}
