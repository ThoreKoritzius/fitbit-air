package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class AirHandshakeDeadlineTest {
    @Test fun `a late collision leaves even an overdue callback in place`() {
        val deadline = AirHandshakeDeadline(10_000)
        assertEquals(16_000L, deadline.dueAt)
        for (now in listOf(14_500L, 15_950L, 16_000L, 16_100L)) {
            assertFalse(deadline.expedite(now))
            assertEquals(16_000L, deadline.dueAt)
        }
    }

    @Test fun `only the first collision shortens this attempt`() {
        val deadline = AirHandshakeDeadline(10_000)
        assertTrue(deadline.expedite(11_000))
        for (now in 11_000L..12_600L step 100) {
            assertFalse(deadline.expedite(now))
            assertEquals(12_500L, deadline.dueAt)
        }
    }

    @Test fun `each new attempt gets its own six seconds`() {
        val first = AirHandshakeDeadline(1_000)
        first.expedite(1_500)
        val next = AirHandshakeDeadline(first.dueAt)
        assertEquals(9_000L, next.dueAt)
        assertTrue(next.expedite(3_100))
        assertEquals(4_600L, next.dueAt)
    }
}
