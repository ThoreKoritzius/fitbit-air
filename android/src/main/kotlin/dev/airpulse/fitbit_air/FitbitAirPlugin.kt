package dev.airpulse.fitbit_air

import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry.RequestPermissionsResultListener

/**
 * Flutter adapter over [FitbitAirClient]: maps the `fitbit_air` channels to
 * the client and asks for Bluetooth permissions through the attached
 * Activity. Everything about the Air lives in the client.
 */
class FitbitAirPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private lateinit var appContext: Context
    private lateinit var client: FitbitAirClient
    private lateinit var channel: MethodChannel
    private val eventChannels = mutableMapOf<EventChannel, AirPermissionStream>()
    private var activity: Activity? = null
    private var activityBinding: ActivityPluginBinding? = null
    private val permissionQueue = AirPermissionQueue()
    private val permissionListener = RequestPermissionsResultListener { requestCode, _, _ ->
        if (requestCode != PERMISSION_REQUEST) return@RequestPermissionsResultListener false
        val nextNeedsScan = permissionQueue.onResult { needsScan ->
            FitbitAirClient.hasPermissions(appContext, needsScan)
        }
        if (nextNeedsScan != null) {
            val host = activity
            if (host == null) permissionQueue.cancelAll()
            else host.requestPermissions(FitbitAirClient.requiredPermissions(nextNeedsScan), PERMISSION_REQUEST)
        }
        true
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        client = FitbitAirClient(appContext)
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
        fun stream(name: String, listen: (Any?, AirEventSink) -> Unit, cancel: () -> Unit) {
            val events = EventChannel(binding.binaryMessenger, "fitbit_air/$name")
            val subscription = AirPermissionStream(cancel)
            events.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                    subscription.listen(sink.asAirSink(), { reply, granted -> withPermission(reply, action = granted) }) {
                        listen(arguments, it)
                    }
                }
                override fun onCancel(arguments: Any?) = subscription.cancel()
            })
            eventChannels[events] = subscription
        }
        stream("heart_rate", { args, sink ->
            client.listenHeartRate((args as? Map<*, *>)?.get("deviceId") as? String, sink)
        }, client::cancelHeartRate)
        stream("secure_events", { args, sink ->
            client.listenSecureEvents((args as? Map<*, *>)?.get("durationSeconds"), sink)
        }, client::cancelSecureEvents)
        stream("finder", { _, sink -> client.listenFinder(sink) }, client::cancelFinder)
        stream("connection", { _, sink -> client.listenConnection(sink) }, client::cancelConnection)
        stream("channel_activity", { _, sink -> client.listenChannelActivity(sink) }, client::cancelChannelActivity)
        stream("device_events", { _, sink -> client.listenDeviceEvents(sink) }, client::cancelDeviceEvents)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val reply = result.asReply()
        fun expiry() = call.argument<Number>("expiresAtMillis")?.toLong()
        when (call.method) {
            "transportDiagnostics" -> result.success(client.transportDiagnostics())
            "setTargetDevice" -> client.setTargetDevice(call.argument<String>("deviceId"), reply)
            "cancelOperation" -> client.cancelOperation(reply)
            "stopRing" -> { client.stopRing(); result.success(null) }
            "keepLinkWarm" -> {
                val enabled = call.argument<Boolean>("enabled") == true
                if (!enabled) client.keepLinkWarm(false, reply)
                else withPermission(reply) { client.keepLinkWarm(true, reply) }
            }
            "scanHeartRateDevices" -> withPermission(reply, needsScan = true) { client.scanHeartRateDevices(reply) }
            "readHeartRate" -> withPermission(reply) { client.readHeartRate(call.argument<String>("deviceId"), reply) }
            "readDeviceInfo" -> withPermission(reply) { client.readDeviceInfo(reply) }
            "isAirPaired" -> withPermission(reply) { client.isAirPaired(reply) }
            "isAirConnected" -> withPermission(reply) { client.isAirConnected(reply) }
            "vibrate" -> withPermission(reply) { client.vibrate(reply, expiry()) }
            "getHapticIntensity" -> withPermission(reply) { client.getHapticIntensity(reply) }
            "readBattery" -> withPermission(reply) { client.readBattery(reply, call.argument<Boolean>("force") == true) }
            "currentCapabilities" -> withPermission(reply) { client.currentCapabilities(reply) }
            "readSignalStrength" -> withPermission(reply) { client.readSignalStrength(reply) }
            "probeBatteryAccess" -> withPermission(reply) { client.probeBatteryAccess(reply) }
            "probeReadOnlyResources" -> withPermission(reply) { client.probeReadOnlyResources(reply) }
            "pulse" -> withPermission(reply) { client.pulse(reply, expiry()) }
            // Invalid arguments are reported before any permission request.
            "setHapticIntensity" -> {
                val intensity = call.boundedIntArgument("intensity", 2..3)
                if (intensity !in setOf(2, 3)) client.setHapticIntensity(intensity, reply)
                else withPermission(reply) { client.setHapticIntensity(intensity, reply) }
            }
            "tap" -> {
                val intensity = call.boundedIntArgument("intensity", 2..3)
                val pulses = call.boundedIntArgument("pulses", 1..4) ?: 1
                if (pulses !in 1..4 || (intensity != null && (intensity !in 2..3 || pulses != 1))) {
                    client.tap(intensity, reply, expiry(), pulses)
                } else withPermission(reply) { client.tap(intensity, reply, expiry(), pulses) }
            }
            "ring" -> {
                val intensity = call.boundedIntArgument("intensity", 2..3)
                val gapMillis = call.argument<Number>("gapMillis")?.toLong() ?: 700L
                val maxMillis = call.argument<Number>("maxMillis")?.toLong() ?: 45_000L
                val pulses = call.boundedIntArgument("pulses", 1..100)
                val valid = (pulses == null || pulses in 1..100) && (intensity == null || intensity in setOf(2, 3)) &&
                    gapMillis in FitbitAirClient.MIN_RING_GAP_MS..5_000L && maxMillis in 1_000L..300_000L
                if (!valid) client.ring(intensity, gapMillis, maxMillis, pulses, reply)
                else withPermission(reply) { client.ring(intensity, gapMillis, maxMillis, pulses, reply) }
            }
            else -> result.notImplemented()
        }
    }

    /** Runs [action] once the Bluetooth permissions are granted, asking through the Activity if needed. */
    private fun withPermission(reply: AirReply, needsScan: Boolean = false, action: () -> Unit) {
        if (FitbitAirClient.hasPermissions(appContext, needsScan)) {
            action()
            return
        }
        val host = activity
        if (host == null) {
            reply.error("NO_ACTIVITY", "Attach the Flutter view before calling Fitbit Air.")
            return
        }
        val launchNeedsScan = permissionQueue.enqueue(needsScan, reply, action)
        if (launchNeedsScan != null) {
            host.requestPermissions(FitbitAirClient.requiredPermissions(launchNeedsScan), PERMISSION_REQUEST)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        eventChannels.forEach { (events, subscription) ->
            subscription.cancel()
            events.setStreamHandler(null)
        }
        cancelPermission()
        eventChannels.clear()
        client.close()
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
        activityBinding = binding
        binding.addRequestPermissionsResultListener(permissionListener)
    }

    override fun onDetachedFromActivityForConfigChanges() = detachActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)
    override fun onDetachedFromActivity() {
        detachActivity()
        cancelPermission()
    }

    private fun cancelPermission() {
        permissionQueue.cancelAll()
    }

    private fun detachActivity() {
        activityBinding?.removeRequestPermissionsResultListener(permissionListener)
        activityBinding = null
        activity = null
    }

    private companion object {
        const val CHANNEL = "fitbit_air"
        const val PERMISSION_REQUEST = 49217
    }
}

private fun MethodCall.boundedIntArgument(key: String, range: IntRange): Int? {
    val value = argument<Number>(key)?.toLong() ?: return null
    return if (value in range.first.toLong()..range.last.toLong()) value.toInt() else -1
}

private fun MethodChannel.Result.asReply() = object : AirReply {
    override fun success(value: Any?) = this@asReply.success(value)
    override fun error(code: String, message: String) = this@asReply.error(code, message, null)
}

private fun EventChannel.EventSink.asAirSink() = object : AirEventSink {
    override fun success(event: Any?) = this@asAirSink.success(event)
    override fun error(code: String, message: String) = this@asAirSink.error(code, message, null)
    override fun endOfStream() = this@asAirSink.endOfStream()
}
