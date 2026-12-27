package dev.airpulse.fitbit_air

import android.annotation.SuppressLint
import android.bluetooth.*
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.SystemClock

/** A separate, read-only GATT client. Never discovers services or writes to the Air. */
@SuppressLint("MissingPermission")
internal class AirFinder(
    private val context: Context,
    private val device: BluetoothDevice,
    private val events: AirEventSink,
) {
    private val handler = Handler(Looper.getMainLooper())
    private var gatt: BluetoothGatt? = null
    private var closed = false
    private var connected = false
    private var requestedAt = 0L
    private var connectingAt = 0L
    private var nextAttempt = 0L
    private var lastReading = 0L
    private var smoothed: Double? = null
    /** Drops the connection while the Air's link is being released, then searches again. */
    private val releaseListener = AirLinkRelease.Listener { address, untilMillis ->
        handler.post {
            if (closed || address != device.address) return@post
            reset()
            nextAttempt = maxOf(nextAttempt, untilMillis)
            emit("searching")
        }
    }
    /** Wakes up sooner when the OS finishes tearing down the released ACL. */
    private val shortenListener = AirLinkRelease.ShortenListener { address, untilMillis ->
        handler.post {
            if (closed || address != device.address) return@post
            nextAttempt = minOf(nextAttempt, untilMillis)
        }
    }
    private val tick = object : Runnable {
        override fun run() {
            if (closed) return
            try {
                val now = SystemClock.elapsedRealtime()
                if (gatt == null && now >= nextAttempt &&
                    AirLinkRelease.remaining(device.address, now) == 0L) connect()
                else if (gatt != null && ((!connected && now - connectingAt > 20000) ||
                    (requestedAt != 0L && now - requestedAt > 5000))) {
                    reset()
                    emit("searching")
                } else if (connected && requestedAt == 0L) {
                    requestedAt = now
                    if (gatt?.readRemoteRssi() != true) {
                        reset()
                        emit("searching")
                    }
                }
                if (lastReading != 0L && now - lastReading > 5000) {
                    lastReading = 0L
                    smoothed = null
                    emit("searching")
                }
            } catch (_: SecurityException) {
                events.error("BLUETOOTH_PERMISSION", "Nearby devices permission was revoked.")
                close()
                events.endOfStream()
            } catch (_: IllegalStateException) {
                reset()
                emit("searching")
            } catch (error: RuntimeException) {
                // Android's Bluetooth service died: search again rather than crash.
                if (!AirBluetoothService.died(error)) throw error
                reset()
                emit("searching")
            }
            if (!closed) handler.postDelayed(this, 1000)
        }
    }
    private val callback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, state: Int) {
            post {
                if (closed || g !== gatt) return@post
                if (status == BluetoothGatt.GATT_SUCCESS && state == BluetoothProfile.STATE_CONNECTED) {
                    connected = true
                } else if (status != BluetoothGatt.GATT_SUCCESS || state == BluetoothProfile.STATE_DISCONNECTED) {
                    reset()
                    emit("searching")
                }
            }
        }
        override fun onReadRemoteRssi(g: BluetoothGatt, rssi: Int, status: Int) {
            post {
                if (closed || g !== gatt) return@post
                requestedAt = 0L
                if (status != BluetoothGatt.GATT_SUCCESS || rssi !in -127..-1) {
                    reset()
                    emit("searching")
                    return@post
                }
                lastReading = SystemClock.elapsedRealtime()
                smoothed = smoothed?.let { it + .3 * (rssi - it) } ?: rssi.toDouble()
                emit("signal", rssi)
            }
        }
    }
    /** Runs a callback on the main thread; a dead Bluetooth service means searching again. */
    private fun post(block: () -> Unit) {
        handler.post {
            AirBluetoothService.guard({
                reset()
                emit("searching")
            }) { block() }
        }
    }

    fun start() {
        AirLinkRelease.addListener(releaseListener)
        AirLinkRelease.addShortenListener(shortenListener)
        emit("searching")
        handler.post(tick)
    }
    private fun connect() {
        connectingAt = SystemClock.elapsedRealtime()
        // Direct connection gives quick discovery of the bonded device even if
        // it is not advertising. A null result has no callback. Use the same
        // backoff as a failed callback instead of reconnecting on every tick.
        gatt = device.connectGatt(context, false, callback, BluetoothDevice.TRANSPORT_LE)
        if (gatt == null) reset()
    }
    private fun emit(state: String, rssi: Int? = null) {
        if (closed) return
        events.success(mapOf("state" to state, "rssi" to rssi,
            "smoothedRssi" to if (rssi != null) smoothed else null,
            "receivedAtMillis" to System.currentTimeMillis()))
    }
    private fun reset() {
        nextAttempt = SystemClock.elapsedRealtime() + 3000
        val old = gatt
        gatt = null
        connected = false
        requestedAt = 0L
        lastReading = 0L
        smoothed = null
        // Both can throw when Android's Bluetooth service died; this cleanup is what recovers.
        try { old?.disconnect() } catch (_: RuntimeException) { }
        try { old?.close() } catch (_: RuntimeException) { }
    }
    fun close() {
        closed = true
        AirLinkRelease.removeListener(releaseListener)
        AirLinkRelease.removeShortenListener(shortenListener)
        handler.removeCallbacks(tick)
        reset()
    }
}
