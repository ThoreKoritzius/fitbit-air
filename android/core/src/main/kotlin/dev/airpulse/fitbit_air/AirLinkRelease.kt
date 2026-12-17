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

    /** Told when an active release of [address] shortens after the ACL actually drops. */
    fun interface ShortenListener {
        fun onReleaseShortened(address: String, untilMillis: Long)
    }

    private data class Release(val startedAt: Long, var deadline: Long)

    private val active = mutableMapOf<String, Release>()
    private val idleJoins = mutableMapOf<String, Long>()

    /** A fresh command can itself cause ACL_CONNECTED. Give its link time to
     * disappear before treating it as a persistent connection owned elsewhere.
     * This only delays idle joins, never the next command. */
    @Synchronized
    fun freshClosed(address: String, nowMillis: Long) {
        idleJoins.entries.removeAll { it.value <= nowMillis }
        idleJoins[address] = nowMillis + AirLinkReset.RELEASE_MS
    }

    @Synchronized
    fun idleWait(address: String, nowMillis: Long): Long =
        maxOf(0L, (idleJoins[address] ?: 0L) - nowMillis)

    private val listeners = LinkedHashSet<Listener>()
    private val shortenListeners = LinkedHashSet<ShortenListener>()

    /**
     * Starts (or extends) a release of [address] until [nowMillis] plus
     * [lengthMillis]; returns its deadline. Every listener hears of it, the
     * one that began it included, so each closes what it holds.
     */
    fun begin(address: String, nowMillis: Long, lengthMillis: Long = AirLinkReset.RELEASE_MS): Long {
        val (deadline, notify) = synchronized(this) {
            val existing = active[address]
            val deadline = maxOf(existing?.deadline ?: 0L, nowMillis + lengthMillis)
            active[address] = Release(startedAt = nowMillis, deadline = deadline)
            deadline to listeners.toList()
        }
        notify.forEach { it.onRelease(address, deadline) }
        return deadline
    }

    /**
     * Records that the OS dropped [address]'s ACL at [nowMillis], shortening an
     * active release to [AirLinkReset.shortenedDeadline] and waking waiters.
     * Returns the new deadline if shortened, or null if no change was made.
     */
    fun aclDisconnected(address: String, nowMillis: Long): Long? {
        val (shortened, notify) = synchronized(this) {
            val entry = active[address] ?: return null
            if (entry.deadline <= nowMillis) {
                active.remove(address)
                return null
            }
            val next = AirLinkReset.shortenedDeadline(entry.startedAt, nowMillis, entry.deadline)
            if (next >= entry.deadline) return null
            entry.deadline = next
            next to shortenListeners.toList()
        }
        notify.forEach { it.onReleaseShortened(address, shortened) }
        return shortened
    }

    /** How long [address] is still being released; 0 when connecting is fine. */
    @Synchronized
    fun remaining(address: String?, nowMillis: Long): Long {
        if (address == null) return 0
        val entry = active[address] ?: return 0
        if (entry.deadline <= nowMillis) {
            active.remove(address)
            return 0
        }
        return (entry.deadline - nowMillis).coerceAtMost(AirLinkReset.RELEASE_MS)
    }

    @Synchronized
    fun addListener(listener: Listener) {
        listeners += listener
    }

    @Synchronized
    fun removeListener(listener: Listener) {
        listeners -= listener
    }

    @Synchronized
    fun addShortenListener(listener: ShortenListener) {
        shortenListeners += listener
    }

    @Synchronized
    fun removeShortenListener(listener: ShortenListener) {
        shortenListeners -= listener
    }

    /** Tests only: forget every release and listener. */
    @Synchronized
    internal fun reset() {
        active.clear()
        idleJoins.clear()
        listeners.clear()
        shortenListeners.clear()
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

    /** Reschedules the waiting operation to run after [delayMillis], when it [matches]. */
    fun reschedule(delayMillis: Long, matches: (T) -> Boolean = { true }): Boolean {
        val current = waiting?.takeIf { matches(it.tag) } ?: return false
        unschedule(current.runnable)
        schedule(delayMillis, current.runnable)
        return true
    }

    private fun end(matches: (T) -> Boolean): Pending<T>? {
        val pending = waiting?.takeIf { matches(it.tag) } ?: return null
        waiting = null
        unschedule(pending.runnable)
        return pending
    }
}

/** A monitor waiting to connect. Recheck the live deadline on every wakeup. */
internal class AirMonitorWait(
    private val now: () -> Long,
    private val schedule: (Runnable, Long) -> Unit,
    private val cancel: (Runnable) -> Unit,
    private val post: (Runnable) -> Unit,
) {
    private var pending: Runnable? = null
    private var listener: AirLinkRelease.ShortenListener? = null

    fun start(address: String, connect: () -> Unit) {
        stop()
        val check = object : Runnable {
            override fun run() {
                if (pending !== this) return
                cancel(this)
                val wait = AirLinkRelease.remaining(address, now())
                if (wait > 0) schedule(this, wait)
                else {
                    stop()
                    connect()
                }
            }
        }
        pending = check
        listener = AirLinkRelease.ShortenListener { changed, _ ->
            if (changed == address) post(check)
        }.also(AirLinkRelease::addShortenListener)
        check.run()
    }

    fun stop() {
        listener?.let(AirLinkRelease::removeShortenListener)
        listener = null
        pending?.let(cancel)
        pending = null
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

    /** Permission can disappear between a successful check and the next Bluetooth call. */
    fun unavailable(error: Throwable): Boolean = error is SecurityException || died(error)

    /** Only handle loss of Bluetooth access. Surface unrelated programming errors. */
    inline fun guard(onDeath: (Throwable) -> Unit, action: () -> Unit) {
        try {
            action()
        } catch (error: RuntimeException) {
            if (unavailable(error)) onDeath(error) else throw error
        }
    }
}
