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
 * One operation waiting for a link release to end before it starts, tagged
 * with what it is ([T]). It ends exactly once: started, failed by
 * [cancel] (cancelling or closing the client, unsubscribing its stream), or
 * answered by [complete] (stopping a ring that never started). Once ended its
 * timer does nothing, so a ring stopped while it waited never rings.
 */
internal class AirDeferredStart<T : Any>(
    private val schedule: (Long, Runnable) -> Unit,
    private val unschedule: (Runnable) -> Unit,
) {
    private var waiting: Pending<T>? = null

    private class Pending<T>(val tag: T, val reply: AirReply, val runnable: Runnable)

    /** What is waiting, or null. */
    val waitingFor: T? get() = waiting?.tag

    val isWaiting: Boolean get() = waiting != null

    /** Runs [start] after [delayMillis] unless the wait is ended first; [reply] answers that end. */
    fun defer(tag: T, delayMillis: Long, reply: AirReply, start: () -> Unit) {
        check(waiting == null) { "An operation is already waiting." }
        lateinit var pending: Pending<T>
        val runnable = Runnable {
            if (waiting !== pending) return@Runnable
            waiting = null
            start()
        }
        pending = Pending(tag, reply, runnable)
        waiting = pending
        schedule(delayMillis, runnable)
    }

    /** Fails the waiting operation when it [matches]; false when none did. */
    fun cancel(code: String, message: String, matches: (T) -> Boolean = { true }): Boolean =
        end(matches)?.reply?.error(code, message) != null

    /** Answers the waiting operation with [value] instead of starting it, when it [matches]. */
    fun complete(value: Any?, matches: (T) -> Boolean): Boolean =
        end(matches)?.reply?.success(value) != null

    private fun end(matches: (T) -> Boolean): Pending<T>? {
        val pending = waiting?.takeIf { matches(it.tag) } ?: return null
        waiting = null
        unschedule(pending.runnable)
        return pending
    }
}

/**
 * Opens a monitor's own connection to the Air. It can run later from a timer
 * (after a link release, [AirLinkRelease]) where no caller catches anything,
 * so a refused connection fails the monitor's stream once instead of escaping
 * and crashing the app.
 */
internal object AirMonitorConnect {
    /** The connection [connect] made, or null after reporting why through [fail]. */
    fun <T : Any> open(connectCode: String, fail: (String, String) -> Unit, connect: () -> T?): T? {
        val connection = try {
            connect()
        } catch (_: SecurityException) {
            fail("BLUETOOTH_PERMISSION", "Nearby devices permission was revoked.")
            return null
        } catch (error: Exception) {
            fail(connectCode, error.message ?: "Could not connect to the Air.")
            return null
        }
        if (connection == null) fail(connectCode, "Android did not create a Bluetooth connection.")
        return connection
    }
}

/**
 * Android's Bluetooth service can die or restart (a crash of the stack, or
 * Bluetooth switched off mid-call). Every BluetoothGatt call then throws a
 * RuntimeException wrapping DeadObjectException; uncaught on the main thread
 * it crashes the app. Seen in the field from writeCharacteristic, both in a
 * session and in the Google Health handoff.
 */
internal object AirBluetoothService {
    private val binderDeath = setOf("android.os.DeadObjectException", "android.os.RemoteException")

    /** Whether [error] (or a cause) is the Bluetooth service's binder going away. */
    fun died(error: Throwable, names: Set<String> = binderDeath): Boolean =
        generateSequence(error) { it.cause }.take(8).any { cause ->
            generateSequence<Class<*>>(cause.javaClass) { it.superclass }.any { it.name in names }
        }

    /** Runs [action]; a dead Bluetooth service calls [onDeath] instead of crashing. Anything else is rethrown. */
    inline fun guard(onDeath: (Throwable) -> Unit, action: () -> Unit) {
        try {
            action()
        } catch (error: RuntimeException) {
            if (died(error)) onDeath(error) else throw error
        }
    }
}
