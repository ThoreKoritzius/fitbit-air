package dev.airpulse.fitbit_air_example

import dev.airpulse.fitbit_air_example.RelayCoalescer.Decision
import org.junit.Assert.*
import org.junit.Test

class RelayCoalescerTest {
    @Test fun receiptWithoutResetKeepsFullGapEvenOnSuccess() {
        for (reset in listOf(null, false, "true", true)) {
            val result = RelayWorkerResult.decode(mapOf("status" to "completed", "resetObserved" to reset))
            val c = RelayCoalescer()
            c.onAlert("first", 0)
            c.onAlert("second", 10)
            assertEquals(if (reset == true) 8_100L else 12_100L, c.onFinished(100, result.verifiedHandoff))
        }
        assertFalse(RelayWorkerResult.decode(mapOf("status" to "failed", "resetObserved" to true)).verifiedHandoff)
    }

    @Test fun onlyFirstVerifiedNotificationShortensAnActiveBurst() {
        val c = RelayCoalescer()
        c.onAlert("first", 0)
        c.onAlert("queued", 50)
        assertEquals(8_100L, c.onFinished(100, verifiedHandoff = true))
        assertEquals(listOf("queued"), c.takeFollowUp())
        c.onAlert("third", 8_150)
        assertEquals(20_200L, c.onFinished(8_200, verifiedHandoff = true))
    }

    @Test fun anEarlyDirectFollowUpCannotStartAnotherShortWindow() {
        val c = RelayCoalescer()
        c.onAlert("first", 0)
        c.onFinished(100, verifiedHandoff = true)
        assertEquals(Decision.DispatchNow, c.onAlert("second", 8_100))
        c.onFinished(8_500, verifiedHandoff = true)
        assertEquals(Decision.Merged(20_500), c.onAlert("third", 16_500))
    }

    @Test fun skippedCallKeepsTheOriginalWindowAndRealCallsRestoreTheFullGap() {
        val c = RelayCoalescer()
        c.onAlert("first", 0)
        c.onFinished(100, verifiedHandoff = true)
        assertEquals(Decision.Merged(8_100), c.onAlert("queued", 500))
        assertEquals(Decision.Merged(600), c.onAlert("ended", 600, call = true))
        assertEquals(listOf("ended"), c.takeFollowUp())
        assertEquals(8_100L, c.onSkipped(620))
        assertEquals(Decision.Merged(700), c.onAlert("call", 700, call = true))
        assertEquals(listOf("call"), c.takeFollowUp())
        assertEquals(13_000L, c.onFinished(1_000, verifiedHandoff = true))
    }

    @Test fun neitherVerifiedPreviewNorDirectCallShortensTheGap() {
        for (call in listOf(false, true)) {
            val c = RelayCoalescer()
            if (call) c.onAlert("call", 0, call = true) else c.startPreview()
            c.onFinished(100, verifiedHandoff = true)
            assertEquals(Decision.Merged(12_100), c.onAlert("next", 101))
        }
    }

    @Test fun previewSkipsIdleCooldownButProtectsRealAlerts() {
        val c = RelayCoalescer()
        assertTrue(c.startPreview())
        assertFalse(c.startPreview())
        c.onFinished(100)
        assertTrue(c.startPreview())
        assertEquals(Decision.Merged(null), c.onAlert("real", 200))
        assertEquals(12300L, c.onFinished(300))
        assertFalse(c.startPreview())
        assertEquals(listOf("real"), c.takeFollowUp())
        assertFalse(c.startPreview())
        c.onFinished(16000)
        assertEquals(Decision.Merged(28000), c.onAlert("next", 17000))
    }

    @Test fun defaultCooldownStartsAtHandoffAndEndsAtTwelveSeconds() {
        fun afterHandoff(arrival: Long): Decision {
            val queue = RelayCoalescer()
            queue.onAlert("first", 0)
            queue.onFinished(3_500)
            return queue.onAlert("second", arrival)
        }
        assertEquals(Decision.Merged(15_500), afterHandoff(15_499))
        assertEquals(Decision.DispatchNow, afterHandoff(15_500))
    }

    @Test fun firstAlertDispatchesImmediately() {
        assertEquals(Decision.DispatchNow, RelayCoalescer(20_000).onAlert("a", 0))
    }

    @Test fun burstDuringCommandBecomesOneFollowUpAfterCooldown() {
        val coalescer = RelayCoalescer(20_000)
        coalescer.onAlert("a", 0)
        assertEquals(Decision.Merged(null), coalescer.onAlert("b", 1_000))
        assertEquals(Decision.Merged(null), coalescer.onAlert("c", 2_000))
        assertEquals(28_000L, coalescer.onFinished(8_000))
        assertEquals(listOf("b", "c"), coalescer.takeFollowUp())
        assertNull(coalescer.onFinished(35_000))
        assertFalse(coalescer.hasFollowUp)
    }

    @Test fun alertDuringCooldownSchedulesFollowUpOnce() {
        val coalescer = RelayCoalescer(20_000)
        coalescer.onAlert("a", 0)
        assertNull(coalescer.onFinished(8_000))
        assertEquals(Decision.Merged(28_000), coalescer.onAlert("b", 10_000))
        assertEquals(Decision.Merged(null), coalescer.onAlert("c", 12_000))
        assertEquals(listOf("b", "c"), coalescer.takeFollowUp())
    }

    @Test fun alertAfterCooldownDispatchesImmediately() {
        val coalescer = RelayCoalescer(20_000)
        coalescer.onAlert("a", 0)
        coalescer.onFinished(8_000)
        assertEquals(Decision.DispatchNow, coalescer.onAlert("b", 28_000))
    }

    @Test fun alertWhileFollowUpRunsJoinsTheNextOne() {
        val coalescer = RelayCoalescer(20_000)
        coalescer.onAlert("a", 0)
        coalescer.onAlert("b", 1_000)
        coalescer.onFinished(8_000)
        coalescer.takeFollowUp()
        assertEquals(Decision.Merged(null), coalescer.onAlert("c", 29_000))
        assertEquals(55_000L, coalescer.onFinished(35_000))
    }

    @Test fun cancelDropsWaitingAlertsAndAllowsImmediateDispatchLater() {
        val coalescer = RelayCoalescer(20_000)
        coalescer.onAlert("a", 0)
        coalescer.onFinished(8_000)
        coalescer.onAlert("b", 10_000)
        assertEquals(listOf("b"), coalescer.cancelFollowUp())
        assertFalse(coalescer.hasFollowUp)
        assertEquals(Decision.DispatchNow, coalescer.onAlert("c", 40_000))
    }
}
