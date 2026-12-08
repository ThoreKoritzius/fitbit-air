package dev.airpulse.fitbit_air_example

import android.os.Build
import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

class CalendarNotificationListener : NotificationListenerService() {
    override fun onListenerConnected() {
        instance = this
        connected = true
        RelayAutoResume.resume(applicationContext, "listener")
    }

    override fun onListenerDisconnected() {
        RelayConversations.stopCapture()
        instance = null
        connected = false
        if (!CalendarRelayService.hasAccess(this)) {
            // Access revoked: the user turned notifications off.
            RelayAutoResume.setWanted(this, false)
            CalendarRelayService.active?.requestStop("Notification access was turned off. Allow it to start again.")
            return
        }
        // A temporary unbind: resume when Android reconnects the listener.
        CalendarRelayService.active?.requestStop("Notification access disconnected. Air Relay resumes when Android reconnects it.")
        runCatching { NotificationListenerService.requestRebind(android.content.ComponentName(this, CalendarNotificationListener::class.java)) }
    }

    override fun onDestroy() {
        RelayConversations.stopCapture()
        instance = null
        connected = false
        CalendarRelayService.active?.requestStop("Notification listener stopped. Start the relay again when access is available.")
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val relay = CalendarRelayService.active
        val callType = callType(sbn.notification)
        val ringing = relay?.isCallTracked(sbn.key) == true
        val callStyle = runCatching { sbn.notification.extras.getString(Notification.EXTRA_TEMPLATE) }.getOrNull()
            ?.endsWith("\$CallStyle") == true
        val declaredType = runCatching { sbn.notification.extras.getInt(RelayCallPolicy.EXTRA_CALL_TYPE) }.getOrDefault(0)
        if (sbn.notification.category == Notification.CATEGORY_CALL || sbn.notification.fullScreenIntent != null || ringing) runCatching {
            // Shape only, never the caller: shows in the diagnostic report whether a call was recognized.
            // Diagnostics only: a failure here must never keep a call from ringing.
            val n = sbn.notification
            val signal = mapOf(
                "atMillis" to System.currentTimeMillis(), "package" to sbn.packageName,
                "category" to n.category, "declaredType" to runCatching { n.extras.getInt(RelayCallPolicy.EXTRA_CALL_TYPE) }.getOrDefault(0),
                "fullScreen" to (n.fullScreenIntent != null), "ongoing" to (n.flags and Notification.FLAG_ONGOING_EVENT != 0),
                "style" to n.extras.getString(Notification.EXTRA_TEMPLATE)?.substringAfterLast('$'),
                "recognized" to (callType == RelayCallPolicy.INCOMING), "whileRinging" to ringing,
            )
            RelayCallSignals.seen(sbn.key, signal)
            android.util.Log.i("AirRelay", "call-like notification: $signal")
        }
        when (RelayCallPolicy.route(callType, sbn.notification.category == Notification.CATEGORY_CALL, ringing, callStyle, declaredType)) {
            RelayCallPolicy.Route.INCOMING -> {
                if (relay == null) RelayCallSignals.outcome(sbn.key, "relay_off")
                relay?.onIncomingCallNotification(sbn.packageName, sbn.key, sbn.postTime, caller(sbn.notification))
                return
            }
            RelayCallPolicy.Route.NOT_RINGING -> relay?.onCallNotRinging(sbn.key, "no longer ringing")
            RelayCallPolicy.Route.NONE -> Unit
        }
        if (callType == RelayCallPolicy.ONGOING ||
            callType == RelayCallPolicy.SCREENING) return
        runCatching { RelayConversations.observe(sbn.packageName, sbn.notification, sbn.isOngoing, appLabel(sbn.packageName)) }
            .onFailure { RelayConversations.captureError() }
        if (relay == null) return
        if (!relay.acceptsPackage(sbn.packageName)) return
        if (sbn.packageName == TaskerRelaySignal.PACKAGE &&
            TaskerRelaySignal.isTriggerTitle(sbn.notification.extras.getCharSequence(Notification.EXTRA_TITLE))) {
            // An explicit trigger from a Tasker task (e.g. a BuzzKill rule). Its channel may be
            // silent on purpose, so the silent policy does not apply; the fresh timestamp in its
            // text tells a new run from a redelivered update of the same notification.
            val timestamp = TaskerRelaySignal.timestamp(
                sbn.notification.extras.getCharSequence(Notification.EXTRA_TEXT)?.toString(), sbn.postTime,
            ) ?: return
            relay.onAlert(sbn.packageName, sbn.key, sbn.postTime, sbn.isOngoing, summary = false,
                messageTimestamp = timestamp, conversationIds = emptySet())
            return
        }
        val ranking = runCatching {
            NotificationListenerService.Ranking().takeIf { currentRanking?.getRanking(sbn.key, it) == true }
        }.getOrNull()
        val n = sbn.notification
        val summary = n.flags and Notification.FLAG_GROUP_SUMMARY != 0
        val importance = ranking?.importance ?: android.app.NotificationManager.IMPORTANCE_UNSPECIFIED
        val groupAlertBehavior = if (Build.VERSION.SDK_INT >= 26) n.groupAlertBehavior else Notification.GROUP_ALERT_ALL
        val silent = RelaySilentPolicy.silent(importance, groupChild = n.group != null && !summary, groupAlertBehavior)
        val heldForSummary = RelaySilentPolicy.heldForSummary(importance, groupChild = n.group != null && !summary, groupAlertBehavior)
        // Opt-in: the text stays local to this call; only the tone and matched rule reach the relay.
        // A silent notification never buzzes, so its text is not read at all.
        val keywordRules = relay.keywordRules
        // A message held for its group summary may still buzz (RelayGroupAlerts), so its text counts.
        val quiet = silent && !heldForSummary
        val text = if (quiet || (!relay.toneEnabled && keywordRules.isEmpty())) null
            else runCatching { latestMessageText(sbn.notification)?.toString() }.getOrNull()
        val keyword = runCatching { RelayKeywordMatcher.firstMatch(keywordRules, text)?.let(keywordRules::get) }.getOrNull()
        val tone = if (quiet || !relay.toneEnabled) null else runCatching {
            RelayToneClassifier.classify(text,
                RelayNotificationSignals.from(sbn.notification, ranking, System.currentTimeMillis()),
                RelayToneLexicons.shared(this))
        }.getOrNull()
        relay.onAlert(
            sbn.packageName, sbn.key, sbn.postTime, sbn.isOngoing, summary,
            latestMessageTimestamp(sbn.notification),
            RelayConversations.identities(sbn.packageName, sbn.notification, appLabel(sbn.packageName)), tone, keyword,
            silent = silent, alertOnce = n.flags and Notification.FLAG_ONLY_ALERT_ONCE != 0,
            group = n.group, groupAlertBehavior = groupAlertBehavior, heldForSummary = heldForSummary,
        )
    }

    private val labels = mutableMapOf<String, String?>()

    /** The app's display name, so a notification titled just "Signal" is never taken for a chat. */
    fun appLabel(packageName: String): String? = synchronized(labels) {
        labels.getOrPut(packageName) {
            runCatching {
                packageManager.getApplicationLabel(packageManager.getApplicationInfo(packageName, 0)).toString()
            }.getOrNull()
        }
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        CalendarRelayService.active?.onAlertRemoved(sbn.key, call = sbn.notification.category == Notification.CATEGORY_CALL)
    }

    companion object {
        fun isActive(key: String): Boolean = runCatching {
            instance?.getActiveNotifications(arrayOf(key))?.any { it.key == key && !it.isOngoing } == true
        }.getOrDefault(false)

        private var instance: CalendarNotificationListener? = null

        @Suppress("DEPRECATION")
        fun latestMessageTimestamp(notification: Notification): Long? {
            // This public framework parser is available from Android 11.
            // Older devices retain conservative once-per-notification behavior.
            if (Build.VERSION.SDK_INT < 30) return null
            return runCatching {
                Notification.MessagingStyle.Message.getMessagesFromBundleArray(
                    notification.extras.getParcelableArray(Notification.EXTRA_MESSAGES)
                ).maxOfOrNull { it.timestamp }?.takeIf { it > 0 }
            }.getOrNull()
        }

        @Suppress("DEPRECATION")
        fun latestMessageText(notification: Notification): CharSequence? {
            if (Build.VERSION.SDK_INT >= 30) runCatching {
                Notification.MessagingStyle.Message.getMessagesFromBundleArray(
                    notification.extras.getParcelableArray(Notification.EXTRA_MESSAGES)
                ).maxByOrNull { it.timestamp }?.text
            }.getOrNull()?.let { return it }
            return notification.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
                ?: notification.extras.getCharSequence(Notification.EXTRA_TEXT)
        }

        fun captureExisting() {
            runCatching {
                val listener = instance ?: return
                listener.activeNotifications?.take(128)?.forEach { sbn ->
                        runCatching { RelayConversations.observe(sbn.packageName, sbn.notification, sbn.isOngoing,
                            listener.appLabel(sbn.packageName), existing = true) }
                            .onFailure { RelayConversations.captureError() }
                    }
            }.onFailure { RelayConversations.captureError() }
        }

        fun existingKeys(selectedPackages: Set<String>): Map<String, Long?> = instance?.activeNotifications
            ?.filter { it.packageName in selectedPackages }
            ?.associate { it.key to latestMessageTimestamp(it.notification) } ?: emptyMap()

        fun existingRingingKeys(): List<String> = instance?.activeNotifications.orEmpty()
            .filter { callType(it.notification) == RelayCallPolicy.INCOMING }
            .map { it.key }

        /**
         * Who a ringing call's notification names, for "only my callers": the
         * CallStyle person (Android 12+), the people Android's Do Not Disturb
         * reads (phone apps attach the contact or `tel:` number for it), and the
         * title (the caller's name, or the number of an unknown caller). Read
         * in memory only. Anything unreadable just leaves the caller unknown.
         */
        private fun caller(notification: Notification): RelayCaller = runCatching {
            val extras = notification.extras
            val names = LinkedHashSet<String>()
            val uris = LinkedHashSet<String>()
            fun add(set: MutableSet<String>, value: CharSequence?) {
                val text = value?.toString()?.trim()?.take(256)
                if (!text.isNullOrEmpty() && set.size < 8) set += text
            }
            if (Build.VERSION.SDK_INT >= 28) {
                fun person(value: Any?) {
                    val person = value as? android.app.Person ?: return
                    add(names, person.name)
                    add(uris, person.uri)
                }
                @Suppress("DEPRECATION")
                person(runCatching { extras.getParcelable<android.os.Parcelable>(EXTRA_CALL_PERSON) }.getOrNull())
                @Suppress("DEPRECATION")
                runCatching { extras.getParcelableArrayList<android.os.Parcelable>(Notification.EXTRA_PEOPLE_LIST) }
                    .getOrNull()?.forEach(::person)
            }
            // Before Android 9, people were plain URI strings.
            @Suppress("DEPRECATION")
            runCatching { extras.getStringArray(Notification.EXTRA_PEOPLE) }.getOrNull()?.forEach { add(uris, it) }
            add(names, extras.getCharSequence(Notification.EXTRA_TITLE))
            RelayCaller(names, uris)
        }.getOrDefault(RelayCaller())

        /** Notification.EXTRA_CALL_PERSON, spelled out so older Android never needs it. */
        private const val EXTRA_CALL_PERSON = "android.callPerson"

        /** Works on every Android version: older ones just never declare a call type. */
        private fun callType(notification: Notification): Int = RelayCallPolicy.callType(
            isCall = notification.category == Notification.CATEGORY_CALL,
            summary = notification.flags and Notification.FLAG_GROUP_SUMMARY != 0,
            declaredType = runCatching { notification.extras.getInt(RelayCallPolicy.EXTRA_CALL_TYPE) }.getOrDefault(0),
            fullScreen = notification.fullScreenIntent != null,
        )

        var connected = false
            private set
    }
}
