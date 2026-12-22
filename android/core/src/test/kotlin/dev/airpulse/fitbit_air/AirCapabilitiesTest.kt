package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class AirCapabilitiesTest {
    private var time = 0L
    private val cache = AirCapabilityCache { time }.also { it.select("first") }

    @Test fun firmwareDoesNotGateOtherFeatures() {
        for (version in FitbitAir.testedFirmware) {
            val profile = FitbitAir.capabilitiesFor(version)
            assertEquals(AirSupport.SUPPORTED, profile.haptics)
            assertEquals(AirSupport.SUPPORTED, profile.signal)
            assertEquals(AirSupport.SUPPORTED, profile.deviceInfo)
        }
        assertEquals(AirSupport.SUPPORTED, FitbitAir.capabilitiesFor("67.20001.253.2").battery)
        assertEquals(AirSupport.RESTRICTED, FitbitAir.capabilitiesFor("67.20001.254.14").battery)
        for (version in listOf(null, "67.20001.254.15", "")) {
            assertEquals(AirSupport.UNKNOWN, FitbitAir.capabilitiesFor(version).battery)
        }
    }

    @Test fun explicitDenialCanBeRecheckedAndSuccessfulEvidenceWins() {
        cache.recordFirmware("67.20001.254.14")
        assertEquals("BATTERY_ACCESS_DENIED", cache.blockedBatteryCode(false))
        assertNull(cache.blockedBatteryCode(true))
        cache.recordBattery()
        assertEquals(AirSupport.SUPPORTED, cache.current().battery)
        cache.recordFirmware("67.20001.254.14")
        assertNull(cache.blockedBatteryCode(false))
        time = 900_000
        assertEquals("BATTERY_ACCESS_DENIED", cache.blockedBatteryCode(false))
        time = 3_600_000
        assertNull(cache.blockedBatteryCode(false))
        assertNull(cache.current().firmware)
    }

    @Test fun cacheDoesNotCrossFirmwareOrDeviceBoundaries() {
        cache.recordFirmware("future")
        cache.recordBattery("BATTERY_ACCESS_DENIED")
        cache.select("first")
        assertEquals("BATTERY_ACCESS_DENIED", cache.blockedBatteryCode(false))
        assertFalse(cache.current().toMap().containsValue("first"))
        cache.recordFirmware("new")
        assertNull(cache.blockedBatteryCode(false))
        cache.recordBattery("BATTERY_UNSUPPORTED")
        assertEquals("BATTERY_UNSUPPORTED", cache.blockedBatteryCode(false))
        cache.select("second")
        assertNull(cache.blockedBatteryCode(false))
        assertNull(cache.current().firmware)
    }

    @Test fun transientFailuresDoNotBecomeRestrictions() {
        for (error in listOf("BATTERY_TIMEOUT", "GATT_CONNECT", "BATTERY_FORMAT", "BATTERY_REJECTED", "CANCELLED")) {
            cache.recordBattery(error)
            assertEquals(AirSupport.UNKNOWN, cache.current().battery)
        }
        cache.recordBattery("BATTERY_ACCESS_DENIED")
        time = 899_999
        cache.recordBattery("BATTERY_TIMEOUT")
        assertEquals(AirSupport.RESTRICTED, cache.current().battery)
        time++
        assertNull(cache.blockedBatteryCode(false))
    }

    @Test fun onlyExplicitClientResponsesIndicateRestrictions() {
        fun code(group: Int, detail: Int) = AirBatteryRead.code(AirBatteryRead.rejection(group, detail))
        for (detail in listOf(1, 3)) assertEquals("BATTERY_ACCESS_DENIED", code(4, detail))
        for (detail in listOf(4, 5)) assertEquals("BATTERY_UNSUPPORTED", code(4, detail))
        assertEquals("BATTERY_REJECTED", code(4, 0))
        assertEquals("BATTERY_REJECTED", code(5, 1))
    }

    @Test fun commandMetricsIncludeRetriesAndOnlyFirstAcknowledgement() {
        val timing = AirCommandTiming { time }
        fun mark(stage: AirCommandTiming.Stage) {
            time += 100
            timing.mark(stage)
        }
        mark(AirCommandTiming.Stage.HANDSHAKE)
        mark(AirCommandTiming.Stage.HANDSHAKE)
        mark(AirCommandTiming.Stage.SESSION)
        mark(AirCommandTiming.Stage.POST)
        mark(AirCommandTiming.Stage.ACK)
        mark(AirCommandTiming.Stage.ACK)
        mark(AirCommandTiming.Stage.HANDOFF)
        mark(AirCommandTiming.Stage.FINISH)
        val trace = AirCleanupTrace()
        timing.appendTo(trace)
        trace.note("channelHandoff", "reset_observed")
        val row = mapOf("operation" to "Tap", "steps" to trace.snapshot())
        assertEquals(AirCommandMetrics("Tap", 800, 200, 1, 400, 500, 100, "reset_observed"),
            AirCommandMetrics.parse(row))
    }
}
