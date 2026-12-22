package dev.airpulse.nativecheck

import android.app.Activity
import android.os.Bundle
import android.util.Log
import android.widget.TextView
import dev.airpulse.fitbit_air.*
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.first

/** Standalone minified consumer. Only phone builds may touch Bluetooth. */
class MainActivity : Activity() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        setContentView(TextView(this).apply { text = "Checking the native Fitbit Air SDK…" })
        if (state != null) return
        val mode = when {
            BuildConfig.PHONE && BuildConfig.TAP -> "tap"
            BuildConfig.PHONE -> "phone"
            else -> "emulator"
        }
        if (intent.getStringExtra("mode") != mode) {
            report("FAIL expected $mode")
            return
        }
        scope.launch {
            val air = FitbitAir(applicationContext)
            try {
                if (!BuildConfig.PHONE) {
                    System.loadLibrary("gg")
                    System.loadLibrary("xp")
                }
                try {
                    check(FitbitAir.capabilitiesFor("67.20001.254.14").battery == AirSupport.RESTRICTED)
                    check(FitbitAir.capabilitiesFor(null).battery == AirSupport.UNKNOWN)
                    val failure = runCatching { air.awaitSetTargetDevice("invalid") }.exceptionOrNull()
                    check((failure as? FitbitAirException)?.code == "INVALID_DEVICE")
                    air.awaitSetTargetDevice(null)
                    check(air.commandMetrics().isEmpty())
                    if (BuildConfig.PHONE) checkDevice(air)
                } finally {
                    air.close()
                }
                report("PASS $mode")
            } catch (error: Exception) {
                val reason = (error as? FitbitAirException)?.code ?: error.javaClass.simpleName
                report("FAIL $reason")
            }
        }
    }

    private suspend fun checkDevice(air: FitbitAir) {
        check(air.awaitIsAirPaired() && air.awaitIsAirConnected())
        check(withTimeout(10_000) { air.connectionFlow().first().connected })
        val info = air.awaitReadDeviceInfo()
        val caps = air.awaitCurrentCapabilities()
        check(info.firmware != null && info.firmware == caps.firmware)
        report("firmware=${caps.firmware} battery=${caps.battery} signal=${air.awaitReadSignalStrength()}")
        if (caps.battery == AirSupport.RESTRICTED) {
            for (force in listOf(false, true, false)) {
                val before = air.commandMetrics().size
                val error = runCatching { air.awaitReadBattery(force) }.exceptionOrNull()
                check((error as? FitbitAirException)?.batteryAccessDenied == true)
                val sessions = air.commandMetrics().size - before
                report("denied force=$force sessions=$sessions")
                check(sessions == if (force) 1 else 0)
            }
        } else {
            check(air.awaitReadBattery().percent in 0..100)
        }
        checkHandoff(air, "ReadBattery")
        if (BuildConfig.TAP) {
            delay(12_000)
            val tap = air.awaitTap()
            check(tap.verified && tap.intensity == tap.previousIntensity)
            check(checkHandoff(air, "Tap").firstAckMs != null)
        }
        check(air.awaitIsAirConnected())
        report("connected signal=${air.awaitReadSignalStrength()}")
    }

    private fun checkHandoff(air: FitbitAir, name: String): AirCommandMetrics {
        val last = air.commandMetrics().last()
        report("$name ack=${last.firstAckMs} retries=${last.handshakeRetries} handoff=${last.handoffOutcome}")
        check(last.operation == name && last.handoffOutcome == "reset_observed")
        return last
    }

    private fun report(message: String) {
        Log.i("NativeAirCheck", message)
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }
}
