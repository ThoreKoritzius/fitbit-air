package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import java.io.Closeable
import java.util.concurrent.Executor

class BundledNativeLoaderTest {
    @Test fun `initializeAsync runs loader on executor and signals ready`() {
        val queued = mutableListOf<Runnable>()
        val executor = Executor { queued += it }
        var loaded = false
        var ready = false

        BundledNativeLoader.initializeAsync(
            executor = executor,
            loader = { loaded = true },
            onReady = { ready = true },
            onError = { fail("Unexpected error: $it") },
        )

        assertFalse(loaded, "Loader must not run synchronously on the caller's thread")
        assertFalse(ready)
        assertEquals(1, queued.size)

        queued.single().run()
        assertTrue(loaded)
        assertTrue(ready)
    }

    @Test fun `initializeAsync forwards UnsatisfiedLinkError to onError`() {
        val executor = Executor { it.run() }
        var caught: Throwable? = null

        BundledNativeLoader.initializeAsync(
            executor = executor,
            loader = { throw UnsatisfiedLinkError("missing abi") },
            onReady = { fail("Should not succeed") },
            onError = { caught = it },
        )

        assertTrue(caught is UnsatisfiedLinkError)
        assertEquals("missing abi", caught?.message)
    }

    @Test fun `closeAsync closes resources in order off-thread even when one throws`() {
        val queued = mutableListOf<Runnable>()
        val executor = Executor { queued += it }
        val closed = mutableListOf<String>()

        BundledNativeLoader.closeAsync(
            Closeable { closed += "endpoint"; throw IllegalStateException("boom") },
            null,
            Closeable { closed += "stack" },
            Closeable { closed += "rxSource" },
            Closeable { closed += "txSink" },
            executor = executor,
        )

        assertTrue(closed.isEmpty(), "Close must not run synchronously on the caller's thread")
        assertEquals(1, queued.size)

        queued.single().run()
        assertEquals(listOf("endpoint", "stack", "rxSource", "txSink"), closed)
    }

    @Test fun `closeAsync does not enqueue work when all resources are null`() {
        var ran = false
        BundledNativeLoader.closeAsync(null, null, executor = Executor { ran = true })
        assertFalse(ran)
    }

    @Test fun `closeAsync runs onClosed only after every resource has closed`() {
        val queued = mutableListOf<Runnable>()
        val executor = Executor { queued += it }
        val events = mutableListOf<String>()

        BundledNativeLoader.closeAsync(
            Closeable { events += "close:endpoint" },
            Closeable { events += "close:stack" },
            executor = executor,
            onClosed = { events += "handoff:start" },
        )

        assertTrue(events.isEmpty())
        queued.single().run()
        assertEquals(listOf("close:endpoint", "close:stack", "handoff:start"), events)
    }

    @Test fun `initializeAsync runs after previously queued closeAsync finishes`() {
        val queued = mutableListOf<Runnable>()
        val executor = Executor { queued += it }
        val events = mutableListOf<String>()

        BundledNativeLoader.closeAsync(
            Closeable { events += "close:oldStack" },
            executor = executor,
        )
        BundledNativeLoader.initializeAsync(executor, loader = {},
            onReady = { events += "create:newStack" }, onError = { throw it })

        assertEquals(2, queued.size)
        queued.forEach(Runnable::run)
        assertEquals(listOf("close:oldStack", "create:newStack"), events)
    }
}
