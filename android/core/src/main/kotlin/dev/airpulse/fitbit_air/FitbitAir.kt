package dev.airpulse.fitbit_air

import android.content.Context
import android.os.Handler
import android.os.Looper

/** A running stream from [FitbitAir]; [cancel] stops it. Cancelling twice, or after it ended, does nothing. */
fun interface AirSubscription {
    fun cancel()
}

/**
 * The Fitbit Air for Android apps, without Flutter: the same operations and
 * results as the Dart `FitbitAir` class.
 *
 * - The Air must be paired in Google Health on the same phone.
 * - Safe to call from any thread; calls are marshalled onto the main thread,
 *   and callbacks and stream events always run there, after the call has
 *   returned (never inside it), exactly once per call.
 * - One operation at a time; others fail with `BUSY`. For notifications, put
 *   an [AirHapticDispatcher] in front, which queues, dedupes and expires.
 * - The library never asks for permissions: request [requiredPermissions]
 *   first, or calls fail with `BLUETOOTH_PERMISSION`.
 * - A success means the Air accepted and the read-back matched. It is not
 *   proof that the wearer felt a vibration.
 *
 * Call [close] when done; it stops streams and the warm link.
 */
class FitbitAir @JvmOverloads constructor(
    context: Context,
    deviceAddress: String? = null,
) {
    internal val client = FitbitAirClient(context).also {
        if (deviceAddress != null) it.targetDeviceAddress = deviceAddress
    }
    private val main = Handler(Looper.getMainLooper())
    private val streams = AirStreamHub(
        isMainThread = { Looper.myLooper() == Looper.getMainLooper() },
        postMain = { action -> main.post(action) },
    )

    private inline fun onMain(crossinline action: () -> Unit) = streams.onMain { action() }

    // Commands

    /** Selects a specific bonded Air by Bluetooth address, or clears selection when null. */
    fun setTargetDevice(deviceAddress: String?, callback: (Result<Unit>) -> Unit = {}) = onMain {
        client.setTargetDevice(deviceAddress, reply(callback) { })
    }

    /** Whether a Fitbit Air is bonded to this phone (paired in Google Health). */
    fun isAirPaired(callback: (Result<Boolean>) -> Unit) = onMain {
        client.isAirPaired(reply(callback) { it as Boolean })
    }

    /** Whether the paired Air is connected to this phone right now. */
    fun isAirConnected(callback: (Result<Boolean>) -> Unit) = onMain {
        client.isAirConnected(reply(callback) { it as Boolean })
    }

    fun readDeviceInfo(callback: (Result<AirDeviceInfo>) -> Unit) = onMain {
        client.readDeviceInfo(map(callback, AirParse::deviceInfo))
    }

    fun readBattery(callback: (Result<AirBattery>) -> Unit) = readBattery(false, callback)

    /** Force bypasses a cached restriction for one explicit, authorized read. */
    fun readBattery(force: Boolean, callback: (Result<AirBattery>) -> Unit) = onMain {
        client.readBattery(map(callback, AirParse::battery), force)
    }

    /** Returns the selected device’s profile without starting a BLE session. */
    fun currentCapabilities(callback: (Result<AirCapabilities>) -> Unit) = onMain {
        client.currentCapabilities(map(callback) { values ->
            AirCapabilities.forFirmware(values["firmware"] as? String).copy(
                battery = AirSupport.valueOf((values["battery"] as String).uppercase())
            )
        })
    }

    /** The Air's signal strength (RSSI, dBm). */
    fun readSignalStrength(callback: (Result<Int>) -> Unit) = onMain {
        client.readSignalStrength(map(callback) { (it["rssi"] as Number).toInt() })
    }

    /** One standard heart-rate measurement, from the Air or from the sensor [deviceId]. */
    fun readHeartRate(deviceId: String? = null, callback: (Result<AirHeartRate>) -> Unit) = onMain {
        client.readHeartRate(deviceId, map(callback, AirParse::heartRate))
    }

    /** Heart-rate sensors nearby, scanned for 8 s. Needs [requiredPermissions] with `needsScan`. */
    fun scanHeartRateDevices(callback: (Result<List<AirHeartRateDevice>>) -> Unit) = onMain {
        client.scanHeartRateDevices(map(callback, AirParse::heartRateDevices))
    }

    fun getHapticIntensity(callback: (Result<HapticIntensity>) -> Unit) = onMain {
        client.getHapticIntensity(map(callback) { HapticIntensity.fromWireValue((it["intensity"] as Number).toInt()) })
    }

    /** Changes the Air's persistent strength, which also sets its alarm strength. */
    fun setHapticIntensity(intensity: HapticIntensity, callback: (Result<HapticChangeResult>) -> Unit) = onMain {
        client.setHapticIntensity(intensity.wireValue, map(callback, AirParse::hapticChange))
    }

    /**
     * One pulse, verified by reading the strength back. With [intensity]
     * null the wearer's own strength is kept; otherwise the Air keeps the
     * new strength.
     */
    fun tap(intensity: HapticIntensity? = null, callback: (Result<TapResult>) -> Unit) =
        tap(intensity, null, callback)

    internal fun tap(intensity: HapticIntensity?, expiresAt: Long?, callback: (Result<TapResult>) -> Unit) = onMain {
        client.tap(intensity?.wireValue, map(callback, AirParse::tap), expiresAt)
    }

    /**
     * Pulses about every [gapMillis] inside one secure session, until
     * [stopRing], [cancelOperation], [maxMillis], [pulses], or three
     * unanswered pulses in a row (`HAPTIC_UNCONFIRMED`). The wearer's strength
     * is restored wherever a link remains.
     */
    fun ring(
        intensity: HapticIntensity? = null,
        gapMillis: Long = 700,
        maxMillis: Long = 45_000,
        pulses: Int? = null,
        callback: (Result<AirRingResult>) -> Unit,
    ) = onMain {
        client.ring(intensity?.wireValue, gapMillis, maxMillis, pulses, map(callback, AirParse::ring))
    }

    /** Token-scoped ring for coroutine cancellation; skips starting if [isCancelled] is already true. */
    internal fun ringWithToken(
        token: Any,
        isCancelled: () -> Boolean,
        intensity: HapticIntensity? = null,
        gapMillis: Long = 700,
        maxMillis: Long = 45_000,
        pulses: Int? = null,
        callback: (Result<AirRingResult>) -> Unit,
    ) = onMain {
        if (isCancelled()) return@onMain
        client.ring(intensity?.wireValue, gapMillis, maxMillis, pulses, map(callback, AirParse::ring), token)
    }

    /** Stops the running ring; it then restores and its callback reports. */
    fun stopRing() = onMain { client.stopRing() }

    /** Stops only the ring identified by [token]. */
    internal fun stopRing(token: Any) = onMain { client.stopRing(token) }

    /** One pulse by switching to the other strength, which is kept. */
    fun pulse(callback: (Result<HapticChangeResult>) -> Unit) =
        pulse(null, callback)

    internal fun pulse(expiresAt: Long?, callback: (Result<HapticChangeResult>) -> Unit) = onMain {
        client.pulse(map(callback, AirParse::hapticChange), expiresAt)
    }

    /** A haptic test: switches strength and back, then verifies the original is restored. */
    fun vibrate(callback: (Result<VibrationResult>) -> Unit) =
        vibrate(null, callback)

    internal fun vibrate(expiresAt: Long?, callback: (Result<VibrationResult>) -> Unit) = onMain {
        client.vibrate(map(callback, AirParse::vibration), expiresAt)
    }

    /**
     * Keeps a listen-only link to the Air between commands, so commands skip
     * connection setup (about 0.5 s instead of several). Google Health keeps
     * syncing. Off by default.
     */
    fun keepLinkWarm(enabled: Boolean, callback: (Result<Unit>) -> Unit = {}) = onMain {
        client.keepLinkWarm(enabled, reply(callback) { })
    }

    /**
     * Cancels the running operation. A ring stops and restores; a haptic
     * write being verified cannot be cancelled (`CANNOT_CANCEL_WRITE`).
     */
    fun cancelOperation(callback: (Result<Unit>) -> Unit = {}) = onMain {
        client.cancelOperation(reply(callback) { })
    }

    /** Recent transport cleanups and link recoveries, for bug reports. Contains no identifiers. */
    fun transportDiagnostics(): Map<String, Any> = client.transportDiagnostics()

    /** Recent commands across clients in this process, oldest first. */
    fun commandMetrics(): List<AirCommandMetrics> =
        (transportDiagnostics()["cleanupHistory"] as? List<*>).orEmpty()
            .filterIsInstance<Map<*, *>>().mapNotNull { AirCommandMetrics.parse(it) }

    // Streams: one listener per stream; a new watch replaces the previous one.

    /** Heart-rate measurements until cancelled. The stream ends after [onError]. */
    fun watchHeartRate(
        deviceId: String? = null,
        onError: (FitbitAirException) -> Unit = {},
        onReading: (AirHeartRate) -> Unit,
    ): AirSubscription = watchHeartRateInternal(deviceId, onError, onClosed = {}, onReading = onReading)

    internal fun watchHeartRateInternal(
        deviceId: String? = null,
        onError: (FitbitAirException) -> Unit = {},
        onClosed: () -> Unit = {},
        onReading: (AirHeartRate) -> Unit,
    ): AirSubscription = watch(Stream.HEART_RATE, AirParse::heartRate, onReading, onError, onClosed,
        start = { client.listenHeartRate(deviceId, it) }, stop = client::cancelHeartRate)

    /** The Air's connection state, now and on every change, until cancelled. */
    fun watchConnection(
        onError: (FitbitAirException) -> Unit = {},
        onEvent: (AirConnectionEvent) -> Unit,
    ): AirSubscription = watchConnectionInternal(onError, onClosed = {}, onEvent = onEvent)

    internal fun watchConnectionInternal(
        onError: (FitbitAirException) -> Unit = {},
        onClosed: () -> Unit = {},
        onEvent: (AirConnectionEvent) -> Unit,
    ): AirSubscription = watch(Stream.CONNECTION, AirParse::connection, onEvent, onError, onClosed,
        start = client::listenConnection, stop = client::cancelConnection)

    /** Signal readings for finding a misplaced Air, until cancelled. */
    fun watchProximity(
        onError: (FitbitAirException) -> Unit = {},
        onReading: (AirFinderReading) -> Unit,
    ): AirSubscription = watchProximityInternal(onError, onClosed = {}, onReading = onReading)

    internal fun watchProximityInternal(
        onError: (FitbitAirException) -> Unit = {},
        onClosed: () -> Unit = {},
        onReading: (AirFinderReading) -> Unit,
    ): AirSubscription = watch(Stream.FINDER, AirParse::finder, onReading, onError, onClosed,
        start = client::listenFinder, stop = client::cancelFinder)

    /** Cancels reads and subscriptions. In-flight writes finish verification and
     * restoration before the channel is released. Closing twice is safe. */
    fun close() = onMain {
        streams.clear()
        client.close()
    }

    private enum class Stream { HEART_RATE, CONNECTION, FINDER }

    private fun <T> watch(
        stream: Stream,
        parse: (Map<*, *>) -> T,
        onValue: (T) -> Unit,
        onError: (FitbitAirException) -> Unit,
        onClosed: () -> Unit,
        start: (AirEventSink) -> Unit,
        stop: () -> Unit,
    ): AirSubscription = streams.watch(stream, parse, onValue, onError, start, stop, onClosed)

    companion object {
        /** The runtime permissions to hold before calling; [needsScan] for [scanHeartRateDevices]. */
        @JvmStatic
        @JvmOverloads
        fun requiredPermissions(needsScan: Boolean = false): Array<String> = FitbitAirClient.requiredPermissions(needsScan)

        @JvmStatic
        @JvmOverloads
        fun hasPermissions(context: Context, needsScan: Boolean = false): Boolean =
            FitbitAirClient.hasPermissions(context, needsScan)

        /** Tested firmware. Check [capabilitiesFor] for individual features. */
        @JvmField
        val testedFirmware: Set<String> = setOf("67.20001.253.2", "67.20001.254.14")

        @JvmStatic
        fun capabilitiesFor(firmware: String?) = AirCapabilities.forFirmware(firmware)

    }

    private fun <T> reply(callback: (Result<T>) -> Unit, convert: (Any?) -> T) = object : AirReply {
        override fun success(value: Any?) {
            val result = runCatching { convert(value) }.recoverCatching { error ->
                throw error as? FitbitAirException ?: FitbitAirException("INVALID_RESPONSE", "The Air sent an unexpected result.")
            }
            streams.post { callback(result) }
        }
        override fun error(code: String, message: String) {
            streams.post { callback(Result.failure(FitbitAirException(code, message))) }
        }
    }

    private fun <T> map(callback: (Result<T>) -> Unit, convert: (Map<*, *>) -> T) = reply(callback) { value ->
        convert(value as? Map<*, *> ?: throw FitbitAirException("EMPTY_RESULT", "No result returned."))
    }
}

/** Marshals [FitbitAir] calls and stream subscriptions onto the main thread. */
internal class AirStreamHub(
    private val isMainThread: () -> Boolean,
    private val postMain: (() -> Unit) -> Unit,
) {
    private class Registration(val sink: AirEventSink, val terminate: () -> Unit)

    /** The live sink per stream, so cancelling an old subscription leaves a newer one running. */
    private val current = mutableMapOf<Any, Registration>()

    fun onMain(action: () -> Unit) {
        if (isMainThread()) action() else postMain(action)
    }

    fun post(action: () -> Unit) = postMain(action)

    /** Completes and removes every active stream registration (e.g. on [FitbitAir.close]). */
    fun clear() {
        val active = current.values.toList()
        current.clear()
        active.forEach { it.terminate() }
    }

    fun <T> watch(
        stream: Any,
        parse: (Map<*, *>) -> T,
        onValue: (T) -> Unit,
        onError: (FitbitAirException) -> Unit,
        start: (AirEventSink) -> Unit,
        stop: () -> Unit,
        onClosed: () -> Unit = {},
    ): AirSubscription {
        // Events are posted, so none arrives before this returns the subscription,
        // and none after it was cancelled.
        var ended = false
        var closedNotified = false
        fun notifyClosed() {
            ended = true
            if (!closedNotified) {
                closedNotified = true
                onClosed()
            }
        }
        val sink = object : AirEventSink {
            @Volatile var cancelled = false
            private fun live() = !cancelled && !ended && current[stream]?.sink === this
            override fun success(event: Any?) = postMain {
                if (!live()) return@postMain
                // Like Dart: an event that cannot be read is reported; the stream goes on.
                runCatching { parse(event as Map<*, *>) }.fold(onValue) {
                    onError(FitbitAirException("INVALID_RESPONSE", "The Air sent an unexpected event."))
                }
            }
            override fun error(code: String, message: String) = postMain {
                if (live()) onError(FitbitAirException(code, message))
            }
            override fun endOfStream() = postMain {
                if (current[stream]?.sink === this) current.remove(stream)
                notifyClosed()
            }
        }
        val registration = Registration(sink) {
            sink.cancelled = true
            notifyClosed()
        }
        onMain {
            if (sink.cancelled) {
                notifyClosed()
                return@onMain
            }
            current.remove(stream)?.let { displaced ->
                displaced.terminate()
                stop()
            }
            current[stream] = registration
            start(sink)
        }
        return AirSubscription {
            sink.cancelled = true
            onMain {
                if (current[stream]?.sink === sink) {
                    current.remove(stream)
                    stop()
                }
                notifyClosed()
            }
        }
    }
}
