package dev.airpulse.fitbit_air_example

import android.media.AudioManager
import org.junit.Assert.*
import org.junit.Test

class RelayCallAudioTest {
    @Test fun `answering a VoIP call transitions to in-communication and returns a stop reason`() {
        val tracker = RelayVoipAudioTracker()
        assertNull(tracker.onModeChanged(AudioManager.MODE_RINGTONE))
        assertNotNull(tracker.onModeChanged(AudioManager.MODE_IN_COMMUNICATION))
        // Subsequent normal transition after already answered does not fire again.
        assertNull(tracker.onModeChanged(AudioManager.MODE_NORMAL))
    }

    @Test fun `answering on a silent phone without ringtone mode still returns a stop reason`() {
        val tracker = RelayVoipAudioTracker()
        assertNotNull(tracker.onModeChanged(AudioManager.MODE_IN_COMMUNICATION))
        // Repeated same-mode callback is ignored.
        assertNull(tracker.onModeChanged(AudioManager.MODE_IN_COMMUNICATION))
    }

    @Test fun `declining or missing a VoIP call transitions from ringtone to normal`() {
        val tracker = RelayVoipAudioTracker()
        assertNull(tracker.onModeChanged(AudioManager.MODE_RINGTONE))
        assertNotNull(tracker.onModeChanged(AudioManager.MODE_NORMAL))
    }

    @Test fun `non-ringing mode changes do not signal call end`() {
        val tracker = RelayVoipAudioTracker()
        assertNull(tracker.onModeChanged(AudioManager.MODE_NORMAL))
        assertNull(tracker.onModeChanged(AudioManager.MODE_RINGTONE))
    }
}
