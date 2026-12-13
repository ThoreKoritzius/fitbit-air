package dev.airpulse.fitbit_air_example

import org.junit.Assert.*
import org.junit.Test

class RelayRingingCallsTest {
    @Test fun sameRingingNotificationOnlyStartsOneAlert() {
        val calls = RelayRingingCalls()
        val ring = checkNotNull(calls.onIncoming("phone"))
        assertNull(calls.onIncoming("phone"))
        assertTrue(calls.isRinging(ring))
    }

    @Test fun endingOrReplacingACallInvalidatesTheQueuedRing() {
        val calls = RelayRingingCalls()
        val first = checkNotNull(calls.onIncoming("phone"))
        calls.onEnded("phone")
        assertFalse(calls.isRinging(first))
        val next = checkNotNull(calls.onIncoming("phone"))
        assertFalse(calls.isRinging(first))
        assertTrue(calls.isRinging(next))
    }

    @Test fun incomingCallsOutrankQueuedMessagesAndDefaultOff() {
        assertNull(RelayCallRule().match())
        val queuedCall = RelayBurstChoice(checkNotNull(RelayCallRule(enabled = true).match()), 1)
        val urgentMessage = RelayBurstChoice(RelayMatch(RelayPreset.HIGH, 2), 2)
        assertSame(queuedCall, urgentMessage.prefer(queuedCall))
        // By default a call rings at the Air's own strength.
        assertEquals(RelayPreset.CURRENT, queuedCall.match.preset)
    }

    @Test fun `phone calls always buzz and app calls follow the appCalls toggle regardless of message selection`() {
        val selected = setOf("com.whatsapp")
        assertTrue(RelayCallPolicy.accepts("com.google.android.dialer", selected, phoneApp = true, appCalls = false))
        assertTrue(RelayCallPolicy.accepts("com.google.android.dialer", selected, phoneApp = true, appCalls = true))
        // App calls buzz even when the app is muted for regular messages.
        assertTrue(RelayCallPolicy.accepts("org.thoughtcrime.securesms", selected, phoneApp = false, appCalls = true))
        assertTrue(RelayCallPolicy.accepts("com.whatsapp", selected, phoneApp = false, appCalls = true))
        // Turning app calls off blocks VoIP apps even if selected for messages.
        assertFalse(RelayCallPolicy.accepts("com.whatsapp", selected, phoneApp = false, appCalls = false))
        assertFalse(RelayCallPolicy.accepts("org.thoughtcrime.securesms", selected, phoneApp = false, appCalls = false))
    }


    @Test fun `a ringing call re-posted without its call category keeps ringing until answered`() {
        // Pixel Phone app, phone on silent: CallStyle stays, the category goes.
        assertTrue(RelayCallPolicy.stillRinging(callStyle = true, declaredType = 0))
        assertTrue(RelayCallPolicy.stillRinging(callStyle = true, declaredType = 1))
        assertFalse(RelayCallPolicy.stillRinging(callStyle = true, declaredType = 2))
        assertFalse(RelayCallPolicy.stillRinging(callStyle = true, declaredType = 3))
        assertFalse(RelayCallPolicy.stillRinging(callStyle = false, declaredType = 0))
        val calls = RelayRingingCalls()
        calls.onIncoming("k")
        assertTrue(calls.isRinging("k"))
        calls.onEnded("k")
        assertFalse(calls.isRinging("k"))
    }

    @Test fun `audio-stopped VoIP call suppresses stale incoming reposts until cleared or expired`() {
        var now = 1_000L
        val calls = RelayRingingCalls(clock = { now })
        val ring = checkNotNull(calls.onIncoming("wa|23", source = RelayRingingCalls.Source.VOIP))
        assertTrue(calls.isRinging(ring))

        // Answering flips audio mode before WhatsApp updates its notification.
        calls.onAudioStopped("wa|23")
        assertFalse(calls.isRinging("wa|23"))
        assertTrue(calls.isAudioSuppressed("wa|23"))

        // 45 ms later WhatsApp reposts declaredType=1: must NOT start a second ring.
        now += 45L
        assertNull(calls.onIncoming("wa|23", source = RelayRingingCalls.Source.VOIP))

        // Explicit state change (declaredType=2) or removal clears suppression so a later call rings.
        calls.clearAudioSuppression("wa|23")
        assertFalse(calls.isAudioSuppressed("wa|23"))
        assertNotNull(calls.onIncoming("wa|23", source = RelayRingingCalls.Source.VOIP))

        // Even without explicit removal, suppression expires after AUDIO_SUPPRESS_MS.
        calls.onAudioStopped("wa|23")
        now += RelayRingingCalls.AUDIO_SUPPRESS_MS
        assertFalse(calls.isAudioSuppressed("wa|23"))
        assertNotNull(calls.onIncoming("wa|23", source = RelayRingingCalls.Source.VOIP))
    }

    @Test fun `activeVoipKeys excludes SIM call-state and phone-app notification rings`() {
        val calls = RelayRingingCalls()
        calls.onIncoming(RelayPhoneCalls.KEY, source = RelayRingingCalls.Source.PHONE_STATE)
        calls.onIncoming("dialer|1", source = RelayRingingCalls.Source.PHONE_APP)
        calls.onIncoming("wa|23", source = RelayRingingCalls.Source.VOIP)
        assertEquals(listOf("wa|23"), calls.activeVoipKeys())
    }

    @Test fun `posts route to ringing, ending or nothing`() {
        val route = RelayCallPolicy::route
        assertEquals(RelayCallPolicy.Route.INCOMING, route(1, true, false, true, 1))
        // Category dropped while the relay still tracks the key: the call goes on.
        assertEquals(RelayCallPolicy.Route.INCOMING, route(0, false, true, true, 1))
        assertEquals(RelayCallPolicy.Route.NONE, route(0, false, false, true, 1))
        assertEquals(RelayCallPolicy.Route.NOT_RINGING, route(2, true, true, true, 2))
        // Explicit ONGOING or SCREENING clears suppression even without CATEGORY_CALL or active tracking.
        assertEquals(RelayCallPolicy.Route.NOT_RINGING, route(2, false, false, true, 2))
        assertEquals(RelayCallPolicy.Route.NOT_RINGING, route(3, false, false, true, 3))
        assertEquals(RelayCallPolicy.Route.NOT_RINGING, route(0, false, true, false, 0))
        assertEquals(RelayCallPolicy.Route.NONE, route(0, false, false, false, 0))
    }

    @Test fun `category-less ongoing update after audio stop clears suppression for rapid redial`() {
        var now = 1_000L
        val calls = RelayRingingCalls(clock = { now })
        assertNotNull(calls.onIncoming("wa|23", source = RelayRingingCalls.Source.VOIP))
        calls.onAudioStopped("wa|23")
        // App posts ONGOING (declaredType=2) without CATEGORY_CALL after audio stop:
        val route = RelayCallPolicy.route(
            callType = RelayCallPolicy.ONGOING,
            isCall = false,
            tracked = calls.isRinging("wa|23"),
            callStyle = true,
            declaredType = RelayCallPolicy.ONGOING,
        )
        assertEquals(RelayCallPolicy.Route.NOT_RINGING, route)
        calls.clearAudioSuppression("wa|23")
        // Rapid redial reusing the same key within 10 s must ring.
        now += 500L
        assertNotNull(calls.onIncoming("wa|23", source = RelayRingingCalls.Source.VOIP))
    }

    @Test fun `disabled app call is not accepted and must not seed repeat-caller history`() {
        val repeatCallers = RelayRepeatCallers()
        val caller = RelayCaller(setOf("Alex"), setOf("tel:+15551234567"))
        val voipAccepted = RelayCallPolicy.accepts("com.whatsapp", emptySet(), phoneApp = false, appCalls = false)
        assertFalse(voipAccepted)
        if (voipAccepted) {
            repeatCallers.called("wa|1", "com.whatsapp", phoneCall = false, caller = caller, now = 1_000L)
        }
        // Regular phone call from the same person within 15 minutes must NOT count as a repeat.
        assertFalse(repeatCallers.called("phone|1", "com.dialer", phoneCall = true, caller = caller, now = 2_000L))
    }

    @Test fun `a ringing call is recognised with or without CallStyle's declared type`() {
        // CallStyle apps declare the type.
        assertEquals(1, RelayCallPolicy.callType(isCall = true, summary = false, declaredType = 1, fullScreen = false))
        assertEquals(2, RelayCallPolicy.callType(isCall = true, summary = false, declaredType = 2, fullScreen = true))
        // WhatsApp sets FLAG_GROUP_SUMMARY on its CallStyle incoming & ongoing call notifications.
        assertEquals(
            1,
            RelayCallPolicy.callType(
                isCall = true, summary = true, declaredType = 1, fullScreen = true, callStyle = true,
            ),
        )
        assertEquals(
            2,
            RelayCallPolicy.callType(
                isCall = true, summary = true, declaredType = 2, fullScreen = false, callStyle = true,
            ),
        )
        // Google's Phone app rings without a type, but with the full-screen call screen.
        assertEquals(1, RelayCallPolicy.callType(isCall = true, summary = false, declaredType = 0, fullScreen = true))
        // VoIP app without CATEGORY_CALL using CallStyle + answerIntent.
        assertEquals(
            1,
            RelayCallPolicy.callType(
                isCall = false, summary = false, declaredType = 0, fullScreen = false,
                callStyle = true, hasAnswerIntent = true,
            ),
        )
        // Uncategorized full-screen alerts (e.g. timers) and alarms are never treated as calls.
        assertEquals(
            0,
            RelayCallPolicy.callType(isCall = false, summary = false, declaredType = 0, fullScreen = true),
        )
        assertEquals(
            0,
            RelayCallPolicy.callType(
                isCall = false, summary = false, declaredType = 0, fullScreen = true, isAlarm = true,
            ),
        )
        // Plain group summaries (missed calls / chat summaries) without CallStyle or fullScreen are ignored.
        assertEquals(0, RelayCallPolicy.callType(isCall = true, summary = true, declaredType = 0, fullScreen = false))
        assertEquals(0, RelayCallPolicy.callType(isCall = false, summary = true, declaredType = 0, fullScreen = false))
        // Once answered it stays a call notification without the full-screen screen.
        assertEquals(0, RelayCallPolicy.callType(isCall = true, summary = false, declaredType = 0, fullScreen = false))
    }
}

class RelayCallSignalsTest {
    @org.junit.Before fun reset() = RelayCallSignals.clear()

    @org.junit.Test fun keepsTheLatestFewNewestFirstWithTheirOutcome() {
        repeat(RelayCallSignals.MAX + 2) { RelayCallSignals.seen("k$it", mapOf("package" to "p$it", "recognized" to (it % 2 == 0))) }
        RelayCallSignals.outcome("k7", "app_not_selected")
        RelayCallSignals.outcome("k0", "ignored") // Already dropped: no effect.
        val snapshot = RelayCallSignals.snapshot()
        org.junit.Assert.assertEquals(RelayCallSignals.MAX, snapshot.size)
        org.junit.Assert.assertEquals("p7", snapshot.first()["package"])
        org.junit.Assert.assertEquals("app_not_selected", snapshot.first()["outcome"])
        org.junit.Assert.assertEquals("recognized", snapshot[1]["outcome"])
        org.junit.Assert.assertEquals("not_a_ringing_call", snapshot[2]["outcome"])
    }

    @org.junit.Test fun aReRingUpdatesTheNewestEntryForThatKey() {
        RelayCallSignals.seen("call", mapOf("recognized" to true))
        RelayCallSignals.seen("call", mapOf("recognized" to true))
        RelayCallSignals.outcome("call", "air_verified")
        val snapshot = RelayCallSignals.snapshot()
        org.junit.Assert.assertEquals("air_verified", snapshot[0]["outcome"])
        org.junit.Assert.assertEquals("recognized", snapshot[1]["outcome"])
    }
}

class RelayPhoneCallTrackerTest {
    private val idle = android.telephony.TelephonyManager.CALL_STATE_IDLE
    private val ringing = android.telephony.TelephonyManager.CALL_STATE_RINGING
    private val offhook = android.telephony.TelephonyManager.CALL_STATE_OFFHOOK

    @Test fun `a call rings until answered or over`() {
        val tracker = RelayPhoneCallTracker()
        assertEquals(PhoneCallState.IDLE, tracker.update(1, idle))
        assertEquals(PhoneCallState.RINGING, tracker.update(1, ringing))
        assertEquals(PhoneCallState.IN_CALL, tracker.update(1, offhook))
        assertEquals(PhoneCallState.IDLE, tracker.update(1, idle))
    }

    @Test fun `a call waiting on the same SIM during a call does not ring`() {
        // Android reports RINGING for a waiting call, replacing OFFHOOK.
        val tracker = RelayPhoneCallTracker()
        tracker.update(1, offhook)
        assertEquals(PhoneCallState.IN_CALL, tracker.update(1, ringing))
        assertEquals(PhoneCallState.IDLE, tracker.update(1, idle))
    }

    @Test fun `a call on the other SIM during a call does not ring`() {
        val tracker = RelayPhoneCallTracker()
        tracker.update(1, offhook)
        assertEquals(PhoneCallState.IN_CALL, tracker.update(2, ringing))
        assertEquals(PhoneCallState.RINGING, tracker.update(1, idle))
    }
}

class RelayPhoneCallRouterTest {
    private val phone = RelayPhoneCalls.KEY
    private fun router() = RelayPhoneCallRouter().apply { listening = true }

    @Test fun `without the call state a phone app notification rings at once`() {
        val router = RelayPhoneCallRouter()
        assertEquals(RelayPhoneCallRouter.Ring("n"), router.notification("n"))
    }

    @Test fun `call state first - one ring, ended by answering`() {
        val router = router()
        assertEquals(listOf(RelayPhoneCallRouter.Ring(phone)), router.callState(PhoneCallState.RINGING))
        assertEquals(RelayPhoneCallRouter.Skip("n", "via_call_state"), router.notification("n"))
        assertEquals(listOf(RelayPhoneCallRouter.End(setOf(phone))), router.callState(PhoneCallState.IN_CALL))
    }

    @Test fun `notification first - the call state takes over within the wait`() {
        val router = router()
        assertEquals(RelayPhoneCallRouter.Wait("n"), router.notification("n"))
        assertNull(router.notification("n")) // re-posted while waiting
        assertEquals(
            listOf(RelayPhoneCallRouter.Skip("n", "via_call_state"), RelayPhoneCallRouter.Ring(phone)),
            router.callState(PhoneCallState.RINGING),
        )
        assertEquals(listOf(RelayPhoneCallRouter.End(setOf(phone))), router.callState(PhoneCallState.IDLE))
    }

    @Test fun `notification rings after the wait and answering still stops it`() {
        // Regression: the late call state must not start a second ring, and must end the notification's ring.
        val router = router()
        router.notification("n")
        assertEquals(RelayPhoneCallRouter.Ring("n"), router.fallbackDue("n"))
        assertEquals(emptyList<RelayPhoneCallRouter.Action>(), router.callState(PhoneCallState.RINGING))
        assertEquals(listOf(RelayPhoneCallRouter.End(setOf(phone, "n"))), router.callState(PhoneCallState.IN_CALL))
    }

    @Test fun `answering ends a notification ring even if the call state never reported ringing`() {
        val router = router()
        router.notification("n")
        router.fallbackDue("n")
        assertEquals(listOf(RelayPhoneCallRouter.End(setOf(phone, "n"))), router.callState(PhoneCallState.IN_CALL))
    }

    @Test fun `a waiting call's notification never rings during a call`() {
        val router = router()
        router.callState(PhoneCallState.IN_CALL)
        assertEquals(RelayPhoneCallRouter.Skip("n", "call_waiting"), router.notification("n"))
        // Posted just before the call was answered: answering drops it without a ring.
        val other = router()
        other.notification("m")
        assertEquals(
            listOf(RelayPhoneCallRouter.Skip("m", "call_waiting"), RelayPhoneCallRouter.End(setOf(phone))),
            other.callState(PhoneCallState.IN_CALL),
        )
    }

    @Test fun `a removed notification is forgotten`() {
        val router = router()
        router.notification("n")
        router.fallbackDue("n")
        router.notificationGone("n")
        assertEquals(listOf(RelayPhoneCallRouter.End(setOf(phone))), router.callState(PhoneCallState.IN_CALL))
    }
}

class RelayPhoneCallTrackerSimChangeTest {
    @Test fun `turning on another SIM keeps a call in progress on the first`() {
        // Review: re-registration used to forget OFFHOOK, so a waiting call then rang.
        val tracker = RelayPhoneCallTracker()
        tracker.update(1, android.telephony.TelephonyManager.CALL_STATE_OFFHOOK)
        tracker.retain(setOf(1, 2))
        assertEquals(PhoneCallState.IN_CALL, tracker.update(1, android.telephony.TelephonyManager.CALL_STATE_RINGING))
        tracker.retain(setOf(2))
        assertEquals(PhoneCallState.IDLE, tracker.current())
    }
}
