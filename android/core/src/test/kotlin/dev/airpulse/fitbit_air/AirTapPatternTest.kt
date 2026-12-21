package dev.airpulse.fitbit_air

import io.reactivex.Single
import io.reactivex.schedulers.TestScheduler
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import java.util.concurrent.TimeUnit.MILLISECONDS

class AirTapPatternTest {
    @Test fun `one session sequences each verified tap with a gap`() {
        for (count in 1..4) {
            val clock = TestScheduler()
            val times = mutableListOf<Long>()
            val test = AirTapPattern.run(count, clock) {
                times += clock.now(MILLISECONDS)
                Single.just(times.size).delay(100, MILLISECONDS, clock)
            }.test()
            clock.advanceTimeBy(5000, MILLISECONDS)
            test.assertResult(count)
            assertEquals(List(count) { it * 800L }, times)
        }
    }

    @Test fun `uncertain second tap ends the sequence without replay`() {
        val clock = TestScheduler()
        var attempts = 0
        val test = AirTapPattern.run(4, clock) {
            if (++attempts == 2) Single.error(IllegalStateException()) else Single.just(true)
        }.test()
        clock.advanceTimeBy(5000, MILLISECONDS)
        test.assertError(IllegalStateException::class.java)
        assertEquals(2, attempts)
    }

    @Test fun `teardown cancels pending pulses`() {
        val clock = TestScheduler()
        var attempts = 0
        val test = AirTapPattern.run(4, clock) { Single.just(++attempts) }.test()
        test.dispose()
        clock.advanceTimeBy(5000, MILLISECONDS)
        assertEquals(1, attempts)
    }
}
