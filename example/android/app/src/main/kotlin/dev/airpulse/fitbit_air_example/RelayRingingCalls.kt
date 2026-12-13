package dev.airpulse.fitbit_air_example

/** One alert per ringing episode, even when Android updates the same notification. */
internal class RelayRingingCalls(
    private val clock: () -> Long = System::currentTimeMillis,
) {
    /** Where a ringing episode came from, so VoIP-only audio heuristics never stop SIM calls. */
    enum class Source { PHONE_STATE, PHONE_APP, VOIP }

    /** [caller]: who the call's notification named, for "only my callers"; never stored. */
    class Ring(
        val key: String,
        val caller: RelayCaller? = null,
        val source: Source = Source.VOIP,
    ) {
        /** It rings during quiet hours or a pause: its caller is chosen, or calls again. */
        var throughSilence = false
    }

    private val active = mutableMapOf<String, Ring>()

    /** Keys stopped by an audio-mode transition, suppressed briefly against stale reposts. */
    private val audioSuppressedUntil = mutableMapOf<String, Long>()

    fun onIncoming(
        key: String,
        caller: RelayCaller? = null,
        source: Source = Source.VOIP,
    ): Ring? {
        if (key in active) return null
        val until = audioSuppressedUntil[key]
        if (until != null) {
            if (clock() < until) return null
            audioSuppressedUntil.remove(key)
        }
        return Ring(key, caller, source).also { active[key] = it }
    }

    /** Stops a ringing VoIP call on audio transition and suppresses stale incoming reposts briefly. */
    fun onAudioStopped(key: String) {
        active.remove(key)
        if (audioSuppressedUntil.size >= 16) audioSuppressedUntil.clear()
        audioSuppressedUntil[key] = clock() + AUDIO_SUPPRESS_MS
    }

    /** Clears audio-stop suppression once the notification changes state or is removed. */
    fun clearAudioSuppression(key: String) {
        audioSuppressedUntil.remove(key)
    }

    fun isAudioSuppressed(key: String): Boolean {
        val until = audioSuppressedUntil[key] ?: return false
        if (clock() < until) return true
        audioSuppressedUntil.remove(key)
        return false
    }

    fun onEnded(key: String) { active.remove(key) }

    /** Whether the call behind this notification key is still ringing. */
    fun isRinging(key: String): Boolean = key in active

    // A later call may reuse the notification key. It cannot revive a queued alert.
    fun isRinging(ring: Ring): Boolean = active[ring.key] === ring

    /** Keys of currently ringing VoIP calls (excludes SIM call-state and phone-app notifications). */
    fun activeVoipKeys(): List<String> =
        active.values.filter { it.source == Source.VOIP }.map { it.key }

    companion object {
        const val AUDIO_SUPPRESS_MS = 10_000L
    }
}

/**
 * The shape of the last few call-like notifications and what the relay did
 * with them, for the diagnostic report. Never the caller: only the posting
 * app and notification metadata. In memory only.
 */
internal object RelayCallSignals {
    const val MAX = 6
    private val entries = ArrayDeque<MutableMap<String, Any?>>()
    private val keys = ArrayDeque<String>()

    @Synchronized
    fun seen(key: String, signal: Map<String, Any?>) {
        if (entries.size == MAX) { entries.removeFirst(); keys.removeFirst() }
        entries.addLast(signal.toMutableMap().apply { put("outcome", if (signal["recognized"] == true) "recognized" else "not_a_ringing_call") })
        keys.addLast(key)
    }

    /** What happened to the latest signal for [key]: "ringing", "app_not_selected", "relay_off", … */
    @Synchronized
    fun outcome(key: String, outcome: String) {
        val index = keys.lastIndexOf(key)
        if (index >= 0) entries[index]["outcome"] = outcome
    }

    @Synchronized
    fun snapshot(): List<Map<String, Any?>> = entries.map { it.toMap() }.asReversed()

    @Synchronized
    fun clear() { entries.clear(); keys.clear() }
}

/** Which ringing calls may buzz. */
internal object RelayCallPolicy {
    // Notification.CallStyle.CALL_TYPE_*, spelled out so older Android never needs CallStyle.
    const val INCOMING = 1
    const val ONGOING = 2
    const val SCREENING = 3

    /**
     * Notification.EXTRA_CALL_TYPE. Public from Android 14, but CallStyle
     * (Android 12+) already writes it, and the key reads as absent before that.
     */
    const val EXTRA_CALL_TYPE = "android.callType"

    /** Notification.EXTRA_ANSWER_INTENT, set by CallStyle.forIncomingCall (API 31+). */
    const val EXTRA_ANSWER_INTENT = "android.answerIntent"

    /**
     * The call type of a call notification, or 0.
     *
     * - Apps using CallStyle declare [EXTRA_CALL_TYPE] (even when they omit
     *   `CATEGORY_CALL` or set `FLAG_GROUP_SUMMARY`, as WhatsApp does on its
     *   incoming call notification), or attach [EXTRA_ANSWER_INTENT].
     * - Dialers (such as Google Phone on Android 17) post `CATEGORY_CALL` with
     *   a full-screen incoming call screen.
     * - Alarms and plain (non-CallStyle, non-full-screen) group summaries are
     *   excluded, and uncategorized non-CallStyle notifications are never
     *   treated as calls.
     */
    fun callType(
        isCall: Boolean,
        summary: Boolean,
        declaredType: Int,
        fullScreen: Boolean,
        callStyle: Boolean = false,
        hasAnswerIntent: Boolean = false,
        isAlarm: Boolean = false,
    ): Int = when {
        isAlarm -> 0
        declaredType != 0 -> declaredType
        callStyle && hasAnswerIntent -> INCOMING
        isCall && fullScreen -> INCOMING
        else -> 0
    }

    /**
     * Whether a re-post of a call that is ringing still rings. Google's Phone
     * app (seen on a Pixel with Android 17, phone on silent) moves a ringing
     * call to a CallStyle notification without the call category about a
     * second after it appears, while the call keeps ringing. Only a post that
     * declares the call ongoing (answered) or screened, or drops CallStyle,
     * ends the ring.
     */
    fun stillRinging(callStyle: Boolean, declaredType: Int): Boolean =
        callStyle && declaredType != ONGOING && declaredType != SCREENING

    enum class Route { INCOMING, NOT_RINGING, NONE }

    /**
     * What a posted notification means for calls. [tracked]: the relay is
     * ringing for its key, or still deciding (waiting for the call state or
     * for a removed notification to come back).
     */
    fun route(
        callType: Int,
        isCall: Boolean,
        tracked: Boolean,
        callStyle: Boolean,
        declaredType: Int,
    ): Route = when {
        callType == INCOMING -> Route.INCOMING
        // The Phone app or a VoIP app may re-post a ringing call without its call category: the call goes on.
        tracked && stillRinging(callStyle, declaredType) -> Route.INCOMING
        // Explicit ongoing/screening call updates (even without CATEGORY_CALL or after audio-stop)
        // or any tracked/call notification that no longer rings: answered or ended.
        callType == ONGOING || callType == SCREENING || isCall || tracked -> Route.NOT_RINGING
        else -> Route.NONE
    }

    /**
     * Phone (SIM) calls are always accepted whenever incoming calls are on.
     * App calls (WhatsApp, Signal, Telegram, …) are accepted whenever
     * [appCalls] is enabled—even if that app is muted for regular messages.
     */
    fun accepts(
        packageName: String,
        selected: Set<String>,
        phoneApp: Boolean,
        appCalls: Boolean = true,
    ): Boolean = phoneApp || appCalls
}
