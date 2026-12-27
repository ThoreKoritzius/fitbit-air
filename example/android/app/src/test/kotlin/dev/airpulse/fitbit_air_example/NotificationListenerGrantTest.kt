package dev.airpulse.fitbit_air_example

import org.junit.Assert.*
import org.junit.Test

class NotificationListenerGrantTest {
    @Test fun directGrantWorksWithMissingSettingsEntry() {
        assertTrue(notificationListenerGranted(27, { true }, { false }))
    }

    @Test fun revocationWinsOverStaleSettingsEntry() {
        assertFalse(notificationListenerGranted(36, { false }, { true }))
    }

    @Test fun oldDevicesNeverCallTheNewApi() {
        assertTrue(notificationListenerGranted(26, { error("Unavailable") }, { true }))
        assertFalse(notificationListenerGranted(24, { error("Unavailable") }, { false }))
    }

    @Test fun inaccessibleServiceFallsBackAndMissingEvidenceFailsClosed() {
        assertTrue(notificationListenerGranted(35, { throw SecurityException() }, { true }))
        assertFalse(notificationListenerGranted(35, { error("Unavailable") }, { throw SecurityException() }))
    }

    @Test fun retryOnlyRequestsBindingForAnApprovedDisconnectedListener() {
        var requests = 0
        for (granted in listOf(false, true)) for (connected in listOf(false, true)) {
            retryNotificationAccess(granted, connected) {
                assertTrue(granted)
                assertFalse(connected)
                requests++
            }
        }
        assertEquals(1, requests)
    }

    @Test fun revocationDuringRetryDoesNotCrashSetup() {
        retryNotificationAccess(true, false) { throw SecurityException() }
    }
}
