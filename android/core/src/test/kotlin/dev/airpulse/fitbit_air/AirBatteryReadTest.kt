package dev.airpulse.fitbit_air

import io.reactivex.Single
import io.reactivex.schedulers.TestScheduler
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import java.util.concurrent.TimeUnit.SECONDS

class AirBatteryReadTest {
    @Test fun `only a timed out GET gets one fresh request`() {
        val clock = TestScheduler()
        var calls = 0
        val result = AirBatteryRead.request(clock) {
            if (++calls == 1) Single.never() else Single.just(AirBatteryRead.parse(byteArrayOf(104, 36)))
        }.test()
        clock.advanceTimeBy(5, SECONDS)
        result.assertResult(mapOf("percent" to 36))
        assertEquals(2, calls)
    }

    @Test fun `a silent endpoint stops after two attempts and retires the silent link`() {
        val clock = TestScheduler()
        var calls = 0
        val result = AirBatteryRead.request(clock) { calls++; Single.never() }.test()
        clock.advanceTimeBy(60, SECONDS)
        result.assertError { AirBatteryRead.code(it) == "BATTERY_TIMEOUT" }
        assertEquals(2, calls)
        assertTrue(AirCommandFailure.distrustsLink("BATTERY_TIMEOUT"))
    }

    @Test fun `invalid battery values and explicit rejections never retry or produce a percentage`() {
        for (bytes in listOf(null, byteArrayOf(), byteArrayOf(104, 101), byteArrayOf(104))) {
            var calls = 0
            val result = AirBatteryRead.request {
                calls++
                if (bytes == null) Single.error(AirBatteryRead.Rejected())
                else Single.just(AirBatteryRead.parse(bytes))
            }.test()
            val code = if (bytes == null) "BATTERY_REJECTED" else "BATTERY_FORMAT"
            result.assertError { AirBatteryRead.code(it) == code }
            assertEquals(1, calls)
        }
    }
}
