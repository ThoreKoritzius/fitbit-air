package dev.airpulse.fitbit_air

import io.reactivex.Scheduler
import io.reactivex.Single
import io.reactivex.schedulers.Schedulers
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/** Secure, read-only battery GET. Never resend haptics or retry an explicit rejection. */
internal object AirBatteryRead {
    class AccessDenied : Exception()
    class Unsupported : Exception()
    class Rejected : Exception()

    fun rejection(responseClass: Int, detail: Int): Exception = when {
        responseClass != 4 -> Rejected()
        detail == 1 || detail == 3 -> AccessDenied()
        detail == 4 || detail == 5 -> Unsupported()
        else -> Rejected()
    }

    private class InvalidPayload : Exception()

    fun request(
        timer: Scheduler = Schedulers.computation(),
        get: () -> Single<Map<String, Any>>,
    ): Single<Map<String, Any>> = Single.defer { get() }
        .timeout(5, TimeUnit.SECONDS, timer)
        .retry(1) { it is TimeoutException }

    fun code(error: Throwable): String = when (error) {
        is TimeoutException -> "BATTERY_TIMEOUT"
        is AccessDenied -> "BATTERY_ACCESS_DENIED"
        is Unsupported -> "BATTERY_UNSUPPORTED"
        is Rejected -> "BATTERY_REJECTED"
        is InvalidPayload -> "BATTERY_FORMAT"
        else -> "BATTERY_READ_FAILED"
    }

    fun parse(bytes: ByteArray): Map<String, Any> {
        val fields = try {
            AirBatteryDecoder.decode(bytes)
        } catch (_: IllegalArgumentException) {
            throw InvalidPayload()
        } catch (_: IllegalStateException) {
            throw InvalidPayload()
        }
        val level = fields["rawBatteryLevel"]?.takeIf { it in 0..100 } ?: throw InvalidPayload()
        return buildMap {
            put("percent", level)
            fields["rawOnCharger"]?.let { put("onCharger", it != 0) }
            fields["rawVoltage"]?.let { put("voltageMillivolts", it) }
        }
    }
}
