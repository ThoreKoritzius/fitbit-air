package dev.airpulse.fitbit_air

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper

/**
 * Reports whether the Air's Bluetooth link is up, from Android's system
 * connection broadcasts. Opens no connection of its own; Google Health keeps
 * the link while the Air is in range, so a disconnect usually means out of
 * range, Bluetooth off, or the Air shut down.
 *
 * Switching Bluetooth off does not send a per-device disconnect, so adapter
 * state changes are watched too. Only actual changes are reported.
 */
@SuppressLint("MissingPermission")
internal class AirConnectionWatcher(
    private val context: Context,
    private val device: BluetoothDevice,
    recheckDisconnected: Boolean = false,
    private val emit: (Map<String, Any>) -> Unit,
) {
    private var registered = false
    private val handler = Handler(Looper.getMainLooper())
    private val hints = AirConnectionHints(
        query = if (recheckDisconnected) ({ isConnected(context, device) }) else null,
        schedule = { task, delay -> handler.postDelayed(task, delay) },
        cancel = { handler.removeCallbacks(it) },
    ) { connected ->
        emit(mapOf("connected" to connected, "receivedAtMillis" to System.currentTimeMillis()))
    }
    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (!registered) return
            if (intent.action == BluetoothAdapter.ACTION_STATE_CHANGED) {
                when (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)) {
                    BluetoothAdapter.STATE_TURNING_OFF, BluetoothAdapter.STATE_OFF -> publish(false)
                    BluetoothAdapter.STATE_ON -> publish(isConnected(context, device))
                }
                return
            }
            val changed = if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
            } else {
                @Suppress("DEPRECATION") intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
            }
            if (changed?.address != device.address) return
            when (intent.action) {
                BluetoothDevice.ACTION_ACL_CONNECTED -> publish(true)
                BluetoothDevice.ACTION_ACL_DISCONNECTED -> publish(false)
            }
        }
    }

    fun start() {
        val filter = IntentFilter().apply {
            addAction(BluetoothDevice.ACTION_ACL_CONNECTED)
            addAction(BluetoothDevice.ACTION_ACL_DISCONNECTED)
            addAction(BluetoothAdapter.ACTION_STATE_CHANGED)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
        registered = true
        publish(isConnected(context, device))
    }

    fun close() {
        if (!registered) return
        registered = false
        hints.close()
        runCatching { context.unregisterReceiver(receiver) }
    }

    private fun publish(connected: Boolean) = hints.update(connected)

    companion object {
        internal fun isConnected(
            isServiceDeath: (Throwable) -> Boolean = { AirBluetoothService.died(it) },
            query: () -> Int,
        ): Boolean = try {
            query() == BluetoothProfile.STATE_CONNECTED
        } catch (_: SecurityException) {
            false
        } catch (error: RuntimeException) {
            if (isServiceDeath(error)) false else throw error
        }

        fun isConnected(context: Context, device: BluetoothDevice): Boolean = isConnected {
            val manager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
            manager?.getConnectionState(device, BluetoothProfile.GATT) ?: BluetoothProfile.STATE_DISCONNECTED
        }
    }
}

/**
 * A reconnect broadcast may be missing, or an old disconnect may arrive last.
 * Reconcile a negative hint with Android's passive GATT snapshot only. Never
 * scan, open a GATT client or shorten the link release for Google Health.
 * All callbacks, including close, run on the main thread.
 */
internal class AirConnectionHints(
    private val query: (() -> Boolean)?,
    private val schedule: (Runnable, Long) -> Unit,
    private val cancel: (Runnable) -> Unit,
    private val emit: (Boolean) -> Unit,
) {
    private var last: Boolean? = null
    private var closed = false
    private var delay = AirLinkReset.RELEASE_MS
    private val recheck = object : Runnable {
        override fun run() {
            if (closed || last != false || query == null) return
            if (query()) {
                update(true)
            } else {
                delay = minOf(delay * 2, 60_000L)
                schedule(this, delay)
            }
        }
    }

    fun update(connected: Boolean) {
        if (closed || last == connected) return
        last = connected
        if (connected) {
            cancel(recheck)
        } else if (query != null) {
            delay = AirLinkReset.RELEASE_MS
            schedule(recheck, delay)
        }
        emit(connected)
    }

    fun close() {
        closed = true
        cancel(recheck)
    }
}
