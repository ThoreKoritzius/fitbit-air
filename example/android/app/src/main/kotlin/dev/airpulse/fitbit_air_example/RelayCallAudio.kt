package dev.airpulse.fitbit_air_example

import android.content.Context
import android.media.AudioManager
import android.os.Build

/**
 * Watches Android's audio mode (API 31+, no extra permission) to detect when
 * a ringing VoIP call (WhatsApp, Signal, …) is answered (`MODE_IN_COMMUNICATION`)
 * or stops ringing (`MODE_RINGTONE` -> `MODE_NORMAL`), so the wrist stops
 * buzzing promptly even if the app is slow to clear its notification.
 */
internal class RelayCallAudio(
    private val context: Context,
    private val onVoipRingStopped: (String) -> Unit,
) {
    private val tracker = RelayVoipAudioTracker()
    private var unregister: (() -> Unit)? = null

    fun start() {
        if (unregister != null || Build.VERSION.SDK_INT < 31) return
        val audio = context.getSystemService(AudioManager::class.java) ?: return
        tracker.reset(runCatching { audio.mode }.getOrDefault(AudioManager.MODE_NORMAL))
        val listener = AudioManager.OnModeChangedListener { mode ->
            tracker.onModeChanged(mode)?.let(onVoipRingStopped)
        }
        runCatching {
            audio.addOnModeChangedListener(context.mainExecutor, listener)
            unregister = { audio.removeOnModeChangedListener(listener) }
        }
    }

    fun stop() {
        unregister?.let { runCatching(it) }
        unregister = null
        tracker.reset(AudioManager.MODE_NORMAL)
    }
}

/** Pure-Kotlin state machine for VoIP audio-mode transitions. */
internal class RelayVoipAudioTracker(initialMode: Int = AudioManager.MODE_NORMAL) {
    private var mode = initialMode

    fun reset(currentMode: Int) {
        mode = currentMode
    }

    /**
     * Returns a stop reason when an audio-mode transition indicates a ringing
     * VoIP call was answered or ended, or null otherwise.
     */
    fun onModeChanged(next: Int): String? {
        val previous = mode
        mode = next
        if (next == previous) return null
        return when {
            next == AudioManager.MODE_IN_COMMUNICATION -> "answered (audio mode)"
            previous == AudioManager.MODE_RINGTONE && next == AudioManager.MODE_NORMAL -> "stopped ringing (audio mode)"
            else -> null
        }
    }
}
