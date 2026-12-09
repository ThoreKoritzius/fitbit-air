package dev.airpulse.fitbit_air

import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.suspendCancellableCoroutine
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
 * Rings the Air inside one secure session. Cancelling the coroutine stops the
 * ring cleanly (restoring the wearer's strength).
 */
suspend fun FitbitAir.awaitRing(
    intensity: HapticIntensity? = null,
    gapMillis: Long = 700,
    maxMillis: Long = 45_000,
    pulses: Int? = null,
): AirRingResult = suspendCancellableCoroutine { cont ->
    cont.invokeOnCancellation { stopRing() }
    ring(intensity, gapMillis, maxMillis, pulses) { result ->
        if (cont.isActive) {
            result.fold(cont::resume, cont::resumeWithException)
        }
    }
}

suspend fun FitbitAir.awaitPulse(): HapticChangeResult = awaitResult(::pulse)

suspend fun FitbitAir.awaitVibrate(): VibrationResult = awaitResult(::vibrate)

suspend fun FitbitAir.awaitKeepLinkWarm(enabled: Boolean) =
    awaitResult<Unit> { keepLinkWarm(enabled, it) }

suspend fun FitbitAir.awaitCancelOperation() = awaitResult<Unit>(::cancelOperation)

/** Submits [command] through this dispatcher and suspends until its [AirHapticDispatchResult]. */
suspend fun AirHapticDispatcher.awaitSubmit(command: AirHapticCommand): AirHapticDispatchResult =
    suspendCancellableCoroutine { cont ->
        submit(command) { result ->
            if (cont.isActive) cont.resume(result)
        }
    }

/** Cold [Flow] of heart-rate measurements; cancels the underlying subscription when collection stops. */
fun FitbitAir.heartRateFlow(deviceId: String? = null): Flow<AirHeartRate> = callbackFlow {
    val subscription = watchHeartRate(
        deviceId = deviceId,
        onError = { close(it) },
        onReading = { trySend(it) },
    )
    awaitClose { subscription.cancel() }
}

/** Cold [Flow] of Air Bluetooth connection state changes. */
fun FitbitAir.connectionFlow(): Flow<AirConnectionEvent> = callbackFlow {
    val subscription = watchConnection(
        onError = { close(it) },
        onEvent = { trySend(it) },
    )
    awaitClose { subscription.cancel() }
}

/** Cold [Flow] of live proximity readings for finding a misplaced Air. */
fun FitbitAir.proximityFlow(): Flow<AirFinderReading> = callbackFlow {
    val subscription = watchProximity(
        onError = { close(it) },
        onReading = { trySend(it) },
    )
    awaitClose { subscription.cancel() }
}

internal suspend inline fun <T> awaitResult(
    crossinline start: ((Result<T>) -> Unit) -> Unit,
): T = suspendCancellableCoroutine { cont ->
    start { result ->
        if (cont.isActive) {
            result.fold(cont::resume, cont::resumeWithException)
        }
    }
}
