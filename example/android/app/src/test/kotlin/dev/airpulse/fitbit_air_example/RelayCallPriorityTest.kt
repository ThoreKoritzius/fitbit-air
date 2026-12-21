package dev.airpulse.fitbit_air_example

import dev.airpulse.fitbit_air_example.RelayCoalescer.Decision
import org.junit.Assert.*
import org.junit.Test

class RelayCallPriorityTest {
    private val queue = RelayCoalescer()

    @Test fun callAfterPreviewBypassesCooldownAndProtectsNextMessage() {
        assertTrue(queue.startPreview())
        queue.onFinished(1_000)
        assertEquals(Decision.DispatchNow, queue.onAlert("call", 2_000, call = true))
        assertFalse(queue.startPreview())
        assertNull(queue.onFinished(5_000))
        assertEquals(Decision.Merged(20_000), queue.onAlert("message", 6_000))
    }

    @Test fun occupiedTransportHandsOffBeforeStartingCallWithoutAnotherFifteenSeconds() {
        for (finish in listOf(1_000L, 8_000L, 16_000L, 45_000L)) {
            val q = RelayCoalescer()
            q.onAlert("first", 0)
            assertEquals(Decision.Merged(null), q.onAlert("call", 500, call = true))
            assertEquals(finish, q.onFinished(finish))
            assertEquals(listOf("call"), q.takeFollowUp())
            // The service revalidates the original 30 s expiry and call identity at dispatch.
            if (finish >= 30_500) assertNull(q.onSkipped(finish))
        }
    }

    @Test fun idleCallReschedulesTimerWithoutTakingQueuedMessages() {
        queue.onAlert("first", 0)
        queue.onFinished(1_000)
        assertEquals(Decision.Merged(16_000), queue.onAlert("a", 1_200))
        assertEquals(Decision.Merged(1_500), queue.onAlert("call", 1_500, call = true))
        assertEquals(listOf("call"), queue.takeFollowUp())
        assertEquals(Decision.Merged(null), queue.onAlert("b", 1_600))
        assertEquals(19_000L, queue.onFinished(4_000))
        assertEquals(listOf("a", "b"), queue.takeFollowUp())
        assertNull(queue.onFinished(20_000))
    }

    @Test fun callEndedBeforeDispatchPreservesOriginalMessageDeadline() {
        queue.onAlert("first", 0)
        queue.onAlert("call", 40, call = true)
        queue.onAlert("message", 50)
        assertEquals(1_000L, queue.onFinished(1_000))
        assertEquals(listOf("call"), queue.takeFollowUp())
        assertEquals(16_000L, queue.onSkipped(1_050))
        assertEquals(listOf("message"), queue.takeFollowUp())
    }

    @Test fun stopClearsBothKindsOfWaitingAlertAndPriority() {
        queue.onAlert("first", 0)
        queue.onAlert("call", 500, call = true)
        queue.onAlert("message", 600)
        assertEquals(listOf("call", "message"), queue.cancelFollowUp())
        assertNull(queue.onFinished(1_000))
        assertEquals(Decision.Merged(16_000), queue.onAlert("new", 1_500))
        assertEquals(listOf("new"), queue.takeFollowUp())
    }

    @Test fun skippedBatchDoesNotCreateAnotherCooldown() {
        queue.onAlert("first", 0)
        queue.onAlert("removed", 500)
        queue.onFinished(1_000)
        queue.takeFollowUp()
        assertNull(queue.onSkipped(16_000))
        assertEquals(Decision.DispatchNow, queue.onAlert("fresh", 16_100))
    }
}
