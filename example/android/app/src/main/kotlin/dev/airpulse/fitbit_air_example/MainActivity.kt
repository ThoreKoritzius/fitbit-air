package dev.airpulse.fitbit_air_example

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.content.ActivityNotFoundException
import android.content.Intent
import android.provider.ContactsContract
import android.net.Uri
import android.os.Build
import android.Manifest
import android.content.pm.PackageManager
import android.provider.Settings

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fitbit_air_example/calendar")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "readRelayBattery", "readRelaySignal", "readRelayDeviceInfo" -> {
                            val relay = CalendarRelayService.active
                            if (relay == null) result.error("BUSY", "The relay is changing state.", null)
                            else when (call.method) {
                                "readRelaySignal" -> relay.readSignal(result)
                                "readRelayDeviceInfo" -> relay.readDeviceInfo(result)
                                else -> relay.readBattery(result)
                            }
                        }
                        "deviceCache" -> {
                            val cache = getSharedPreferences("air_device", MODE_PRIVATE)
                            result.success(mapOf(
                                "firmware" to cache.getString("firmware", null),
                                "readAt" to cache.getLong("readAt", 0),
                                "dismissedFirmware" to cache.getString("dismissedFirmware", null),
                                "workingFirmware" to cache.getString("workingFirmware", null)))
                        }
                        "saveDevice" -> {
                            val edit = getSharedPreferences("air_device", MODE_PRIVATE).edit()
                            call.argument<String>("firmware")?.let {
                                require(it.length <= 64)
                                edit.putString("firmware", it)
                                    .putLong("readAt", requireNotNull(call.argument<Number>("readAt")).toLong())
                            }
                            for (key in listOf("dismissedFirmware", "workingFirmware")) {
                                call.argument<String>(key)?.let {
                                    require(it.length <= 64)
                                    edit.putString(key, it)
                                }
                            }
                            edit.apply()
                            result.success(null)
                        }
                        "openGoogleHealth" -> {
                            val launch = packageManager.getLaunchIntentForPackage("com.fitbit.FitbitMobile")
                            result.success(launch != null && try {
                                startActivity(launch)
                                true
                            } catch (_: ActivityNotFoundException) { false }
                              catch (_: SecurityException) { false })
                        }
                        "invalidateBattery" -> {
                            val edit = getSharedPreferences("air_battery", MODE_PRIVATE).edit().clear()
                            call.argument<String>("deniedFirmware")?.let { edit.putString("deniedFirmware", it) }
                            edit.apply()
                            result.success(null)
                        }
                        "batteryCache" -> {
                            val cache = getSharedPreferences("air_battery", MODE_PRIVATE)
                            result.success(if (!cache.contains("percent")) mapOf(
                                "deniedFirmware" to cache.getString("deniedFirmware", null)
                            ) else mapOf(
                                "percent" to cache.getInt("percent", 0),
                                "readAt" to cache.getLong("readAt", 0),
                                "onCharger" to if (cache.contains("onCharger")) cache.getBoolean("onCharger", false) else null))
                        }
                        "saveBattery" -> {
                            val percent = requireNotNull(call.argument<Int>("percent"))
                            val readAt = requireNotNull(call.argument<Number>("readAt")).toLong()
                            require(percent in 0..100 && readAt > 0)
                            val edit = getSharedPreferences("air_battery", MODE_PRIVATE).edit()
                                .remove("deniedFirmware").putInt("percent", percent).putLong("readAt", readAt)
                            val charging = call.argument<Boolean>("onCharger")
                            if (charging == null) edit.remove("onCharger") else edit.putBoolean("onCharger", charging)
                            edit.apply()
                            result.success(null)
                        }
                        "status" -> result.success(CalendarRelayService.status(this))
                        "appSettings" -> {
                            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:$packageName")))
                            result.success(null)
                        }
                        "batterySettings" -> {
                            // The app's own battery page where the phone supports it, else App info.
                            val uri = android.net.Uri.parse("package:$packageName")
                            val battery = Intent("android.settings.VIEW_ADVANCED_POWER_USAGE_DETAIL", uri)
                            startActivity(if (battery.resolveActivity(packageManager) != null) battery
                                else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri))
                            result.success(null)
                        }
                        "allowNotificationControls" -> {
                            if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 902)
                            } else {
                                startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:$packageName")))
                            }
                            result.success(null)
                        }
                        "allowPhoneCalls" -> {
                            // Asked before and "Don't ask again": only App info can still allow it.
                            val prefs = getSharedPreferences("relay_permissions", MODE_PRIVATE)
                            when {
                                RelayPhoneCalls.granted(this) -> Unit
                                prefs.getBoolean("phoneAsked", false) &&
                                    !shouldShowRequestPermissionRationale(Manifest.permission.READ_PHONE_STATE) -> {
                                    if (call.argument<Boolean>("openSettings") != false) {
                                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:$packageName")))
                                    }
                                }
                                else -> {
                                    prefs.edit().putBoolean("phoneAsked", true).apply()
                                    requestPermissions(arrayOf(Manifest.permission.READ_PHONE_STATE), 903)
                                }
                            }
                            result.success(null)
                        }
                        "notificationControlsSettings" -> {
                            val settingsIntent = if (Build.VERSION.SDK_INT >= 26) {
                                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            } else {
                                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, android.net.Uri.parse("package:$packageName"))
                            }
                            startActivity(settingsIntent)
                            result.success(null)
                        }
                        "saveSetupStep" -> {
                            val step = requireNotNull(call.argument<Int>("step"))
                            // Welcome, Air, notifications, apps, ready.
                            require(step in 0..4)
                            getSharedPreferences("relay_onboarding", MODE_PRIVATE).edit().putInt("step", step).apply()
                            result.success(null)
                        }
                        "completeSetup" -> {
                            getSharedPreferences("relay_onboarding", MODE_PRIVATE).edit()
                                .putBoolean("completed", true).apply()
                            result.success(null)
                        }
                        "saveAppRule" -> {
                            val pkg = requireNotNull(call.argument<String>("packageName"))
                            val enabled = requireNotNull(call.argument<Boolean>("enabled"))
                            val preset = call.argument<String>("preset")?.let { RelayPreset.parse(it) }
                            val repeat = call.argument<Int>("repeatSeconds")
                            RelayRuleStore.update(this) { config ->
                                val previous = config.apps[pkg] ?: RelayAppRule(false)
                                val rule = previous.copy(enabled = enabled, preset = preset, repeatSeconds = repeat ?: previous.repeatSeconds)
                                config.copy(apps = config.apps + (pkg to rule))
                            }
                            result.success(null)
                        }
                        "saveChat" -> {
                            // Adds a chat found in the last capture, or changes a saved chat's vibration.
                            val id = requireNotNull(call.argument<String>("id"))
                            val preset = call.argument<String>("preset")?.let { RelayPreset.parse(it) }
                            RelayRuleStore.update(this) { config ->
                                val chat = config.chats[id] ?: checkNotNull(RelayConversations.candidate(id)) {
                                    "Find this chat again, then add it."
                                }
                                config.copy(chats = config.chats + (id to chat.copy(preset = preset)))
                            }
                            result.success(null)
                        }
                        "removeChat" -> {
                            val id = requireNotNull(call.argument<String>("id"))
                            RelayRuleStore.update(this) { it.copy(chats = it.chats - id) }
                            result.success(null)
                        }
                        "setOnlySavedChats" -> {
                            val pkg = requireNotNull(call.argument<String>("packageName"))
                            val enabled = requireNotNull(call.argument<Boolean>("enabled"))
                            RelayRuleStore.update(this) {
                                it.copy(onlySavedChats = if (enabled) it.onlySavedChats + pkg else it.onlySavedChats - pkg)
                            }
                            result.success(null)
                        }
                        "saveDefaultPreset" -> {
                            val preset = RelayPreset.parse(requireNotNull(call.argument<String>("preset")))
                            RelayRuleStore.update(this) { it.copy(defaultPreset = preset) }
                            result.success(null)
                        }
                        "setPause" -> {
                            val duration = requireNotNull(call.argument<Int>("minutes"))
                            require(duration in setOf(-1, 0, 15, 60))
                            RelayRuleStore.update(this) { it.copy(silence = it.silence.copy(pauseUntil = when(duration) {
                                -1 -> -1L; 0 -> 0L; else -> System.currentTimeMillis() + duration * 60_000L
                            })) }
                            result.success(null)
                        }
                        "saveQuietHours" -> {
                            val enabled = requireNotNull(call.argument<Boolean>("enabled"))
                            val start = requireNotNull(call.argument<Int>("startMinute"))
                            val end = requireNotNull(call.argument<Int>("endMinute"))
                            RelayRuleStore.update(this) { it.copy(silence = it.silence.copy(quietEnabled = enabled, startMinute = start, endMinute = end)) }
                            result.success(null)
                        }
                        "setOnlyWhileAsleep" -> {
                            val enabled = requireNotNull(call.argument<Boolean>("enabled"))
                            RelayRuleStore.update(this) { it.copy(silence = it.silence.copy(onlyWhileAsleep = enabled)) }
                            result.success(null)
                        }
                        "setCallAlertsEnabled" -> {
                            val enabled = requireNotNull(call.argument<Boolean>("enabled"))
                            RelayRuleStore.update(this) { it.copy(calls = it.calls.copy(enabled = enabled)) }
                            result.success(null)
                        }
                        "setAppCallsEnabled" -> {
                            val enabled = requireNotNull(call.argument<Boolean>("enabled"))
                            RelayRuleStore.update(this) { it.copy(calls = it.calls.copy(appCalls = enabled)) }
                            result.success(null)
                        }
                        "saveCallPreset" -> {
                            val preset = RelayPreset.parse(requireNotNull(call.argument<String>("preset")))
                            val ring = call.argument<Boolean>("ring") ?: false
                            RelayRuleStore.update(this) { it.copy(calls = it.calls.copy(preset = preset, ring = ring)) }
                            result.success(null)
                        }
                        "pickCaller" -> pickCaller(result)
                        "removeCaller" -> {
                            val id = requireNotNull(call.argument<String>("id"))
                            RelayRuleStore.update(this) { it.copy(calls = it.calls.copy(callers = it.calls.callers.filter { c -> c.id != id })) }
                            result.success(null)
                        }
                        "setUrgentCalls" -> {
                            val people = call.argument<Boolean>("callers")
                            val repeat = call.argument<Boolean>("repeat")
                            RelayRuleStore.update(this) {
                                it.copy(calls = it.calls.copy(
                                    urgentCallers = people ?: it.calls.urgentCallers,
                                    repeatCallers = repeat ?: it.calls.repeatCallers,
                                ))
                            }
                            result.success(null)
                        }
                        "setOnlyCallers" -> {
                            val enabled = requireNotNull(call.argument<Boolean>("enabled"))
                            RelayRuleStore.update(this) { it.copy(calls = it.calls.copy(onlyCallers = enabled)) }
                            result.success(null)
                        }
                        "saveToneRules" -> {
                            val enabled = requireNotNull(call.argument<Boolean>("enabled"))
                            fun preset(key: String) = call.argument<String>(key)?.let { RelayPreset.parse(it) }
                            val tone = RelayToneRules(enabled, preset("urgent"), preset("negative"), preset("neutral"))
                            RelayRuleStore.update(this) { it.copy(tone = tone) }
                            result.success(null)
                        }
                        "saveKeywordRules" -> {
                            val rules = requireNotNull(call.argument<List<Map<String, Any?>>>("rules")).map { rule ->
                                @Suppress("UNCHECKED_CAST")
                                val words = (rule["words"] as List<String>).map(String::trim).filter(String::isNotEmpty).distinct()
                                RelayKeywordRule(words, RelayPreset.parse(rule["preset"] as String))
                            }
                            RelayRuleStore.update(this) { it.copy(keywords = rules) }
                            result.success(null)
                        }
                        "createMode" -> {
                            val name = requireNotNull(call.argument<String>("name")).trim()
                            val icon = requireNotNull(call.argument<String>("icon"))
                            RelayRuleStore.updateModes(this) { it.create(java.util.UUID.randomUUID().toString(), name, icon) }
                            result.success(null)
                        }
                        "switchMode" -> {
                            val id = requireNotNull(call.argument<String>("id"))
                            RelayRuleStore.updateModes(this) { it.switchTo(id) }
                            result.success(null)
                        }
                        "editMode" -> {
                            val id = requireNotNull(call.argument<String>("id"))
                            val name = requireNotNull(call.argument<String>("name")).trim()
                            val icon = requireNotNull(call.argument<String>("icon"))
                            RelayRuleStore.updateModes(this) { it.edit(id, name, icon) }
                            result.success(null)
                        }
                        "deleteMode" -> {
                            val id = requireNotNull(call.argument<String>("id"))
                            RelayRuleStore.updateModes(this) { it.delete(id) }
                            result.success(null)
                        }
                        "apps" -> Thread {
                            try {
                                val apps = RelayAppSelection.available(this)
                                runOnUiThread { result.success(apps) }
                            } catch (error: Exception) {
                                runOnUiThread { result.error("APP_LIST", "Could not load apps.", null) }
                            }
                        }.start()
                        "clearHistory" -> {
                            RelayHistory.clear(this)
                            result.success(null)
                        }
                        "previewPreset" -> {
                            checkNotNull(CalendarRelayService.active) { "Start the relay first." }
                                .testPulse(requireNotNull(call.argument<String>("preset"))) { outcome ->
                                    if (outcome.stage == "verified") result.success(null)
                                    else result.error(outcome.errorCode ?: "PREVIEW_FAILED", "Vibration was not verified.", null)
                                }
                        }
                        "findRing" -> {
                            checkNotNull(CalendarRelayService.active) { "Start the relay first." }
                                .findRing { outcome ->
                                    if (outcome.stage == "verified") result.success(null)
                                    else result.error(outcome.errorCode ?: "RING_FAILED", "The ring did not reach your Air.", null)
                                }
                        }
                        "stopFindRing" -> {
                            CalendarRelayService.active?.stopFindRing()
                            result.success(null)
                        }
                        "testPulse" -> {
                            checkNotNull(CalendarRelayService.active) { "Start the relay first." }.testPulse(call.argument<String>("preset"))
                            result.success(null)
                        }
                        "bluetoothSettings" -> {
                            startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                            result.success(null)
                        }
                        "labSettings" -> result.success(mapOf("secureDurationSeconds" to
                            getSharedPreferences("demo_lab", MODE_PRIVATE).getInt("duration", 30)))
                        "setLabSettings" -> {
                            val seconds = requireNotNull(call.argument<Int>("secureDurationSeconds"))
                            require(seconds in setOf(30, 60, 90))
                            getSharedPreferences("demo_lab", MODE_PRIVATE).edit().putInt("duration", seconds).apply()
                            result.success(null)
                        }
                        "captureConversations" -> {
                            RelayConversations.capture(this, requireNotNull(call.argument<Boolean>("enabled")))
                            result.success(null)
                        }
                        "setPulseStyle" -> {
                            val style = requireNotNull(call.argument<String>("style"))
                            require(style in setOf("single", "double"))
                            RelayRuleStore.update(this) { it.copy(defaultPreset = RelayPreset.parse(style)) }
                            result.success(null)
                        }
                        "selectApps" -> {
                            val packages = requireNotNull(call.argument<List<String>>("packages")).toSet()
                            RelayRuleStore.update(this) { config -> config.copy(apps =
                                (config.apps.keys + packages).associateWith { pkg ->
                                    (config.apps[pkg] ?: RelayAppRule(false)).copy(enabled = pkg in packages)
                                }) }
                            result.success(null)
                        }
                        "openRepository" -> {
                            // Fixed URLs only; the channel never opens arbitrary links.
                            val url = when (call.argument<String>("page")) {
                                "releases" -> "$REPOSITORY_URL/releases"
                                "issues" -> "$REPOSITORY_URL/issues"
                                "privacy" -> "$REPOSITORY_URL/blob/main/PRIVACY.md"
                                else -> REPOSITORY_URL
                            }
                            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                            result.success(null)
                        }
                        "retryNotificationAccess" -> {
                            retryNotificationAccess(
                                granted = CalendarRelayService.hasAccess(this),
                                connected = CalendarNotificationListener.connected,
                            ) {
                                android.service.notification.NotificationListenerService.requestRebind(
                                    android.content.ComponentName(this, CalendarNotificationListener::class.java)
                                )
                            }
                            // The next status read, never the request, determines readiness.
                            result.success(null)
                        }
                        "settings" -> {
                            startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                            result.success(null)
                        }
                        "start" -> {
                            if (!CalendarRelayService.hasAccess(this) || !CalendarNotificationListener.connected) {
                                result.error("NOTIFICATION_ACCESS", "Enable notification access and wait for connection first.", null)
                            } else {
                                require(RelayRuleStore.read(this).buzzesSomething) { "Turn on an app or calls first." }
                                RelayAutoResume.setWanted(this, true)
                                CalendarRelayService.start(this)
                                result.success(null)
                            }
                        }
                        "stop" -> {
                            RelayAutoResume.setWanted(this, false)
                            CalendarRelayService.stop()
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("CALENDAR_RELAY", error.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "fitbit_air_example/background")
            .setMethodCallHandler { call, result ->
                if (call.method == "startTest") {
                    val intent = Intent(this, HeadlessHapticService::class.java)
                    intent.putExtra("operation", call.argument<String>("operation") ?: "vibrate")
                    try {
                        if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent)
                        else startService(intent)
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("BACKGROUND_START", error.message, null)
                    }
                } else if (call.method == "getLastResult") {
                    result.success(getSharedPreferences("headless_test", MODE_PRIVATE).getString("result", null))
                } else result.notImplemented()
            }
    }

    /** The Dart call waiting for the contact picker; one pick at a time. */
    private var pendingPick: MethodChannel.Result? = null

    /**
     * Opens the phone's own contact picker for a phone number. Android grants
     * read access to just the picked number, so no Contacts permission is needed
     * and it works with any contacts app (Google, Samsung, …).
     */
    private fun pickCaller(result: MethodChannel.Result) {
        if (pendingPick != null) { result.error("BUSY", "Finish picking the contact first.", null); return }
        val pick = Intent(Intent.ACTION_PICK).setType(ContactsContract.CommonDataKinds.Phone.CONTENT_TYPE)
        try {
            startActivityForResult(pick, PICK_CALLER)
            pendingPick = result
        } catch (_: ActivityNotFoundException) {
            result.error("NO_CONTACTS_APP", "No contacts app on this phone can pick a contact.", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK_CALLER) return
        val result = pendingPick ?: return
        pendingPick = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) { result.success(null); return }
        Thread {
            val reply = runCatching { addPickedCaller(uri) }
            runOnUiThread {
                reply.fold({ result.success(it) }, { result.error("PICK_CALLER", it.message ?: "Could not add that contact.", null) })
            }
        }.start()
    }

    /** Reads the picked number once and keeps only what matching needs. Returns the caller's label. */
    private fun addPickedCaller(uri: Uri): Map<String, Any?> {
        val columns = arrayOf(
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.LOOKUP_KEY,
            ContactsContract.CommonDataKinds.Phone.NORMALIZED_NUMBER,
            ContactsContract.CommonDataKinds.Phone.NUMBER,
        )
        val row = contentResolver.query(uri, columns, null, null, null)?.use { cursor ->
            if (!cursor.moveToFirst()) null
            else columns.map { name -> cursor.getColumnIndex(name).takeIf { it >= 0 }?.let(cursor::getString) }
        } ?: error("Could not read that contact. Try again.")
        val (label, lookupKey, normalized, number) = row
        var added: SavedCaller? = null
        RelayRuleStore.update(this) { config ->
            val (callers, caller) = RelayCallerPolicy.add(config.calls.callers, label, lookupKey, normalized ?: number)
            added = caller
            config.copy(calls = config.calls.copy(callers = callers))
        }
        return mapOf("id" to added?.id, "label" to added?.label)
    }

    private companion object {
        const val REPOSITORY_URL = "https://github.com/ThoreKoritzius/fitbit-air"
        const val PICK_CALLER = 904
    }

    override fun onResume() {
        super.onResume()
        // The Phone permission may have changed in App info.
        CalendarRelayService.active?.refreshPhoneCalls()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != 903) return
        // Declined: stop suggesting it on Home; the Incoming calls sheet still offers it.
        val granted = grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
        getSharedPreferences("relay_permissions", MODE_PRIVATE).edit().putBoolean("phoneDeclined", !granted).apply()
        CalendarRelayService.active?.refreshPhoneCalls()
    }
}
