package dev.airpulse.fitbit_air

import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.suspendCancellableCoroutine
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * Kotlin Coroutines (`suspend` + `Flow`) facade over [FitbitAir] and
 * [AirHapticDispatcher]. Safe to call from any coroutine dispatcher.
 */

suspend fun FitbitAir.awaitIsAirPaired(): Boolean = awaitResult(::isAirPaired)

suspend fun FitbitAir.awaitIsAirConnected(): Boolean = awaitResult(::isAirConnected)

suspend fun FitbitAir.awaitSetTargetDevice(deviceAddress: String?) =
    awaitResult<Unit> { setTargetDevice(deviceAddress, it) }

suspend fun FitbitAir.awaitReadDeviceInfo(): AirDeviceInfo = awaitResult(::readDeviceInfo)

suspend fun FitbitAir.awaitReadBattery(): AirBattery = awaitResult(::readBattery)

suspend fun FitbitAir.awaitReadBattery(force: Boolean): AirBattery = awaitResult { readBattery(force, it) }

suspend fun FitbitAir.awaitCurrentCapabilities(): AirCapabilities = awaitResult(::currentCapabilities)

suspend fun FitbitAir.awaitReadSignalStrength(): Int = awaitResult(::readSignalStrength)

suspend fun FitbitAir.awaitReadHeartRate(deviceId: String? = null): AirHeartRate =
    awaitResult { readHeartRate(deviceId, it) }

suspend fun FitbitAir.awaitScanHeartRateDevices(): List<AirHeartRateDevice> =
    awaitResult(::scanHeartRateDevices)

suspend fun FitbitAir.awaitGetHapticIntensity(): HapticIntensity =
    awaitResult(::getHapticIntensity)

suspend fun FitbitAir.awaitSetHapticIntensity(intensity: HapticIntensity): HapticChangeResult =
    awaitResult { setHapticIntensity(intensity, it) }

suspend fun FitbitAir.awaitTap(intensity: HapticIntensity? = null): TapResult =
    awaitResult { tap(intensity, it) }

/**
 * Rings the Air inside one secure session. Cancelling the coroutine stops only
 * this ring request (never an unrelated active ring) and prevents starting a
 * ring if the caller was already cancelled.
 */
suspend fun FitbitAir.awaitRing(
    intensity: HapticIntensity? = null,
    gapMillis: Long = 700,
    maxMillis: Long = 45_000,
    pulses: Int? = null,
): AirRingResult = awaitRingWith(
    start = { token, isCancelled, cb ->
        ringWithToken(token, isCancelled, intensity, gapMillis, maxMillis, pulses, cb)
    },
    stop = { token -> stopRing(token) },
)

suspend fun FitbitAir.awaitPulse(): HapticChangeResult = awaitResult(::pulse)

suspend fun FitbitAir.awaitVibrate(): VibrationResult = awaitResult(::vibrate)

suspend fun FitbitAir.awaitKeepLinkWarm(enabled: Boolean) =
    awaitResult<Unit> { keepLinkWarm(enabled, it) }

suspend fun FitbitAir.awaitCancelOperation() = awaitResult<Unit>(::cancelOperation)

/** Submits [command] through this dispatcher and suspends until its [AirHapticDispatchResult]. */
suspend fun AirHapticDispatcher.awaitSubmit(command: AirHapticCommand): AirHapticDispatchResult =
    suspendCancellableCoroutine { cont ->
        if (!cont.isActive) return@suspendCancellableCoroutine
        submit(command) { result ->
            if (cont.isActive) cont.resume(result)
        }
    }

/**
 * Cold [Flow] of heart-rate measurements. Completes cleanly if replaced by a
 * newer collector or when [FitbitAir.close] is called.
 */
fun FitbitAir.heartRateFlow(deviceId: String? = null): Flow<AirHeartRate> = callbackFlow {
    val subscription = watchHeartRateInternal(
        deviceId = deviceId,
        onError = { close(it) },
        onClosed = { close() },
        onReading = { trySend(it) },
    )
    awaitClose { subscription.cancel() }
}

/**
 * Cold [Flow] of Air Bluetooth connection state changes. Completes cleanly if
 * replaced by a newer collector or when [FitbitAir.close] is called.
 */
fun FitbitAir.connectionFlow(): Flow<AirConnectionEvent> = callbackFlow {
    val subscription = watchConnectionInternal(
        onError = { close(it) },
        onClosed = { close() },
        onEvent = { trySend(it) },
    )
    awaitClose { subscription.cancel() }
}

/**
 * Cold [Flow] of live proximity readings for finding a misplaced Air.
 * Completes cleanly if replaced by a newer collector or when [FitbitAir.close]
 * is called.
 */
fun FitbitAir.proximityFlow(): Flow<AirFinderReading> = callbackFlow {
    val subscription = watchProximityInternal(
        onError = { close(it) },
        onClosed = { close() },
        onReading = { trySend(it) },
    )
    awaitClose { subscription.cancel() }
}

internal suspend inline fun <T> awaitResult(
    crossinline start: ((Result<T>) -> Unit) -> Unit,
): T = suspendCancellableCoroutine { cont ->
    if (!cont.isActive) return@suspendCancellableCoroutine
    start { result ->
        if (cont.isActive) {
            result.fold(cont::resume, cont::resumeWithException)
        }
    }
}

internal suspend fun awaitRingWith(
    start: (token: Any, isCancelled: () -> Boolean, callback: (Result<AirRingResult>) -> Unit) -> Unit,
    stop: (token: Any) -> Unit,
): AirRingResult = suspendCancellableCoroutine { cont ->
    if (!cont.isActive) return@suspendCancellableCoroutine
    val token = Any()
    val cancelled = AtomicBoolean(false)
    cont.invokeOnCancellation {
        cancelled.set(true)
        stop(token)
    }
    if (!cont.isActive || cancelled.get()) return@suspendCancellableCoroutine
    start(token, cancelled::get) { result ->
        if (cont.isActive) {
            result.fold(cont::resume, cont::resumeWithException)
        }
    }
}
