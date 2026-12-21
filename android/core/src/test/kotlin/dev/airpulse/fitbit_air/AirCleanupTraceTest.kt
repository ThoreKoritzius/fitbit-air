package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class AirCleanupTraceTest {
    @Test fun `timing preserves first write through verification and multiple pulses`() {
        var now = 900L
        val timing = AirCommandTiming { now }
        val trace = AirCleanupTrace()
        now += 80
        timing.mark(AirCommandTiming.Stage.POST)
        now += 700
        timing.mark(AirCommandTiming.Stage.POST)
        now += 100
        timing.mark(AirCommandTiming.Stage.HANDOFF)
        now += 300
        timing.mark(AirCommandTiming.Stage.FINISH)
        timing.appendTo(trace)
        assertEquals(mapOf("firstWriteMs" to "80", "handoffStartMs" to "880", "transportEndMs" to "1180"), trace.snapshot())
    }

    @Test fun `failed disconnect does not prevent close or expose exception text`() {
        val trace = AirCleanupTrace()
        var closed = false
        trace.step("gattDisconnect") { throw IllegalStateException("private device data") }
        trace.step("gattClose") { closed = true }
        trace.step("stack", false) { fail<Unit>("Absent resources must not be touched") }
        assertTrue(closed)
        assertEquals(mapOf("gattDisconnect" to "failed", "gattClose" to "returned", "stack" to "not_present"), trace.snapshot())
    }

    @Test fun `handoff outcome is recorded as a fixed label before cleanup steps`() {
        val trace = AirCleanupTrace()
        trace.note("channelHandoff", "reset_observed")
        trace.step("gattClose") { }
        assertEquals(listOf("channelHandoff", "gattClose"), trace.snapshot().keys.toList())
        assertEquals("reset_observed", trace.snapshot()["channelHandoff"])
    }

    @Test fun `history is bounded and shared independently of engine ownership`() {
        repeat(20) { AirTransportDiagnostics.record("PreviewHaptic", mapOf("gattClose" to "returned")) }
        val owner = Any()
        assertTrue(AirTransportLease.tryAcquire(owner))
        try {
            assertEquals(true, AirTransportDiagnostics.snapshot()["appLeaseHeld"])
            assertEquals(16, (AirTransportDiagnostics.snapshot()["cleanupHistory"] as List<*>).size)
        } finally {
            AirTransportLease.release(owner)
        }
        assertEquals(false, AirTransportDiagnostics.snapshot()["appLeaseHeld"])
    }
}
