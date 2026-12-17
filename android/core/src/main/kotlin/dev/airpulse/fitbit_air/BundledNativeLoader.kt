package dev.airpulse.fitbit_air

import com.fitbit.goldengate.bindings.GoldenGate
import java.io.Closeable
import java.util.concurrent.Executor
import java.util.concurrent.Executors

/**
 * Loads the Golden Gate transport built from the public Apache-2.0 source and
 * bundled with this plugin (`libgg.so` core and `libxp.so` JNI bridge). Nothing
 * is read from Google Health.
 *
 * Initialization and native teardown are serialized on a single daemon thread
 * so `System.loadLibrary`, `RunLoop` startup, and JNI `close()` calls never
 * block Android's main thread.
 */
internal object BundledNativeLoader {
    @Volatile
    private var initialized = false

    val isInitialized: Boolean get() = initialized

    private val worker: Executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "fitbit-air-native").apply { isDaemon = true }
    }

    @Synchronized
    fun initialize() {
        if (initialized) return
        // libxp.so links against libgg.so; load the core first.
        System.loadLibrary("gg")
        GoldenGate.init(loggingEnabled = false)
        initialized = true
    }

    /** Initializes Golden Gate on the native worker thread if not already loaded. */
    fun initializeAsync(
        executor: Executor = worker,
        loader: () -> Unit = ::initialize,
        onReady: () -> Unit,
        onError: (Throwable) -> Unit,
    ) {
        if (initialized && loader === ::initialize) {
            onReady()
            return
        }
        executor.execute {
            try {
                loader()
                onReady()
            } catch (error: Throwable) {
                onError(error)
            }
        }
    }

    /**
     * Closes native resources in order on the serialized native worker thread,
     * then optionally runs [onClosed] on that same thread once teardown is done.
     */
    fun closeAsync(
        vararg resources: Closeable?,
        executor: Executor = worker,
        onClosed: (() -> Unit)? = null,
    ) {
        val hasResources = resources.any { it != null }
        if (!hasResources && onClosed == null) return
        executor.execute {
            for (resource in resources) {
                if (resource != null) runCatching { resource.close() }
            }
            onClosed?.invoke()
        }
    }

    /** Runs [action] on the native worker thread after every queued close has finished. */
    fun whenDrained(executor: Executor = worker, action: () -> Unit) {
        executor.execute(action)
    }
}
