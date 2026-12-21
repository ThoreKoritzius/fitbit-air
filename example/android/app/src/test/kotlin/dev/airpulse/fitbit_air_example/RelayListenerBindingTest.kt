package dev.airpulse.fitbit_air_example

import org.junit.Assert.*
import org.junit.Test

class RelayListenerBindingTest {
    private val binding = RelayListenerBinding<Any>()
    private val first = Any()
    private val replacement = Any()

    @Test fun reconnectDuringStopIsConsumedExactlyOnce() {
        assertTrue(binding.connect(first, stopping = false))
        assertTrue(binding.detach(first))
        assertFalse(binding.connect(replacement, stopping = true))
        assertFalse(binding.connect(replacement, stopping = true))
        assertTrue(binding.takeDeferredResume())
        assertFalse(binding.takeDeferredResume())
    }

    @Test fun staleDisconnectAndDestroyCannotStopReplacement() {
        binding.connect(first, stopping = false)
        binding.connect(replacement, stopping = true)
        assertFalse(binding.detach(first))
        assertFalse(binding.detach(first))
        assertSame(replacement, binding.current)
        assertTrue(binding.takeDeferredResume())
    }

    @Test fun disconnectedAgainCancelsPendingResume() {
        binding.connect(first, stopping = true)
        assertTrue(binding.detach(first))
        assertNull(binding.current)
        assertFalse(binding.takeDeferredResume())
        assertTrue(binding.connect(replacement, stopping = false))
        assertFalse(binding.takeDeferredResume())
    }

    @Test fun ordinaryStopWithoutRebindDoesNotRequestRestart() {
        assertTrue(binding.connect(first, stopping = false))
        assertFalse(binding.takeDeferredResume())
        assertTrue(binding.detach(first))
        assertFalse(binding.takeDeferredResume())
    }
}
