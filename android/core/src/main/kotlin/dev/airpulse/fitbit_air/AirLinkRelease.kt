package dev.airpulse.fitbit_air

/**
 * The Air links being let go of in this process ([AirLinkReset]), by Bluetooth
 * address. Process-wide like [AirTransportLease]: every [FitbitAirClient] (one
 * per Flutter engine), its warm link, the finder and the diagnostic monitors
 * check it before opening a connection, and drop theirs when a release
 * begins. Android only tears a link down once no client in any app holds it;
 * this covers the clients in this app.
 */
internal object AirLinkRelease {
    /** Told when a release of [address] begins, on the thread that began it. */
    fun interface Listener {
        fun onRelease(address: String, untilMillis: Long)
    }

    private val until = mutableMapOf<String, Long>()
    private val listeners = LinkedHashSet<Listener>()

    /**
     * Starts (or extends) a release of [address] until [nowMillis] plus
     * [lengthMillis]; returns its deadline. Every listener hears of it, the
     * one that began it included, so each closes what it holds.
     */
    fun begin(address: String, nowMillis: Long, lengthMillis: Long = AirLinkReset.RELEASE_MS): Long {
        val (deadline, notify) = synchronized(this) {
            val deadline = maxOf(until[address] ?: 0L, nowMillis + lengthMillis)
            until[address] = deadline
            deadline to listeners.toList()
        }
        notify.forEach { it.onRelease(address, deadline) }
        return deadline
    }

    /** How long [address] is still being released; 0 when connecting is fine. */
    @Synchronized
    fun remaining(address: String?, nowMillis: Long): Long {
        if (address == null) return 0
        val deadline = until[address] ?: return 0
        if (deadline <= nowMillis) {
            until.remove(address)
            return 0
        }
        return (deadline - nowMillis).coerceAtMost(AirLinkReset.RELEASE_MS)
    }

    @Synchronized
    fun addListener(listener: Listener) {
        listeners += listener
    }

    @Synchronized
    fun removeListener(listener: Listener) {
        listeners -= listener
    }

    /** Tests only: forget every release and listener. */
    @Synchronized
    internal fun reset() {
        until.clear()
        listeners.clear()
    }
}

/**
 * One operation waiting for a link release to end before it starts. It is
 * either started or failed, exactly once: cancelling or closing the client
 * fails it, and a cancelled start never runs, so a ring stopped while it
 * waited never rings.
 */
internal class AirDeferredStart(
    private val schedule: (Long, Runnable) -> Unit,
    private val unschedule: (Runnable) -> Unit,
) {
    private var waiting: Pending? = null

    private class Pending(val runnable: Runnable, val fail: (String, String) -> Unit)

    val isWaiting: Boolean get() = waiting != null

    /** Runs [start] after [delayMillis], unless [cancel] comes first, which calls [fail]. */
    fun defer(delayMillis: Long, start: () -> Unit, fail: (String, String) -> Unit) {
        check(waiting == null) { "An operation is already waiting." }
        lateinit var pending: Pending
        val runnable = Runnable {
            if (waiting !== pending) return@Runnable
            waiting = null
            start()
        }
        pending = Pending(runnable, fail)
        waiting = pending
        schedule(delayMillis, runnable)
    }

    /** Fails the waiting operation with [code]; false when none was waiting. */
    fun cancel(code: String, message: String): Boolean {
        val pending = waiting ?: return false
        waiting = null
        unschedule(pending.runnable)
        pending.fail(code, message)
        return true
    }
}
