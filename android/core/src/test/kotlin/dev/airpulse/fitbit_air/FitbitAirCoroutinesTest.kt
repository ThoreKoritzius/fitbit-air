package dev.airpulse.fitbit_air

import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class FitbitAirCoroutinesTest {
    @Test fun `awaitResult returns value on success and throws FitbitAirException on failure`() = runBlocking {
        val value = awaitResult<Int> { cb -> cb(Result.success(42)) }
        assertEquals(42, value)

        val error = assertThrows<FitbitAirException> {
            awaitResult<Int> { cb -> cb(Result.failure(FitbitAirException("BUSY", "busy"))) }
        }
        assertEquals("BUSY", error.code)
    }

    @Test fun `awaitRingWith on an already-cancelled coroutine never starts or stops a ring`() = runBlocking {
        var started = false
        var stopped = false
        val job = launch {
            cancel()
            awaitRingWith(
                start = { _, _, _ -> started = true },
                stop = { stopped = true },
            )
        }
        job.join()
        assertFalse(started, "Cancelled caller must never start a ring")
        assertFalse(stopped, "Cancelled caller must not stop an unrelated ring")
    }

    @Test fun `cancelling awaitRingWith only stops its own token and leaves another ring untouched`() = runBlocking {
        val stoppedTokens = mutableListOf<Any>()
        var startedToken: Any? = null
        val job = launch {
            awaitRingWith(
                start = { token, _, _ -> startedToken = token },
                stop = { token -> stoppedTokens += token },
            )
        }
        while (startedToken == null) kotlinx.coroutines.yield()
        job.cancelAndJoin()
        assertEquals(listOf(startedToken), stoppedTokens)

        // Verify token scoping on deferred waiting rings: cancelling tokenB does not stop tokenA.
        val tokenA = Any()
        val tokenB = Any()
        val deferred = AirDeferredStart<FitbitAirClient.Operation>({ _, _ -> }, {})
        val replies = mutableListOf<Any?>()
        val replyA = object : AirReply {
            override fun success(value: Any?) { replies += value }
            override fun error(code: String, message: String) { fail<Unit>("unexpected error: $code") }
        }
        deferred.defer(FitbitAirClient.Operation.Ring(null, 700, 10_000, null, tokenA), 1_000L, replyA) {}
        assertFalse(FitbitAirClient.stopWaitingRing(deferred, tokenB))
        assertTrue(deferred.isWaiting)
        assertTrue(FitbitAirClient.stopWaitingRing(deferred, tokenA))
        assertFalse(deferred.isWaiting)
        assertEquals(1, replies.size)
    }

    @Test fun `replacing a stream or clearing the hub completes displaced callbackFlow collectors`() = runBlocking {
        val hub = AirStreamHub(isMainThread = { true }, postMain = { it() })
        val sinks = mutableListOf<AirEventSink>()

        fun flow() = callbackFlow<Int> {
            val sub = hub.watch<Int>(
                stream = "connection",
                parse = { it["v"] as Int },
                onValue = { trySend(it) },
                onError = { close(it) },
                start = { sinks += it },
                stop = {},
                onClosed = { close() },
            )
            awaitClose { sub.cancel() }
        }

        val first = async { flow().toList() }
        while (sinks.isEmpty()) kotlinx.coroutines.yield()
        sinks.last().success(mapOf("v" to 1))

        // Starting a second collector displaces and completes the first instead of hanging it.
        val second = async { flow().toList() }
        while (sinks.size < 2) kotlinx.coroutines.yield()
        assertEquals(listOf(1), first.await())

        sinks.last().success(mapOf("v" to 2))
        // Closing the SDK client (hub.clear()) completes the remaining collector.
        hub.clear()
        assertEquals(listOf(2), second.await())
    }

    @Test fun `AirHapticDispatcher awaitSubmit suspends until completion`() = runBlocking {
        val now = 1_000L
        val timers = AirTimers { _, task -> task(); ({}) }
        val dispatcher = AirHapticDispatcher(
            runner = AirHapticRunner { _, done -> done(Result.success(Unit)) },
            timers = timers,
            clock = { now },
            minimumIntervalMillis = 0,
            deduplicationWindowMillis = 60_000,
            maxPending = 4,
            maxRemembered = 16,
            retryUnsent = false,
            retryDelayMillis = 0,
        )

        val result = dispatcher.awaitSubmit(
            AirHapticCommand(id = "cmd-1", expiresAtMillis = now + 10_000, kind = AirHapticKind.TAP),
        )
        assertEquals(AirHapticDispatchStatus.COMPLETED, result.status)
    }
}
