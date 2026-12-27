package dev.airpulse.fitbit_air

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.fitbit.goldengate.bindings.io.RxSource
import com.fitbit.goldengate.bindings.io.TxSink
import com.fitbit.goldengate.bindings.stack.Stack
import com.fitbit.goldengate.bindings.stack.StackEvent
import io.reactivex.Observable
import io.reactivex.disposables.CompositeDisposable
import io.reactivex.disposables.Disposables
import io.reactivex.subjects.PublishSubject
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import org.mockito.Mockito.*
import java.util.UUID
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/** Real client and serialized worker, with Android, JNI and main-loop scheduling controlled here. */
class AirHandoffTest {
    private val posted = LinkedBlockingQueue<Runnable>()
    private val delayed = mutableListOf<Runnable>()
    private val context = mock(Context::class.java)
    private val gatt = mock(BluetoothGatt::class.java)
    private val device = mock(BluetoothDevice::class.java)
    private val reply = mock(AirReply::class.java)
    private val previous = mock(Stack::class.java)
    private var now = 100L
    private lateinit var client: FitbitAirClient

    // Seed a completed operation at the BLE boundary without adding test APIs to the client.
    private val type = FitbitAirClient::class.java
    private fun field(name: String) = type.getDeclaredField(name).apply { isAccessible = true }
    private fun invoke(name: String, vararg args: Any) {
        type.declaredMethods.single { it.name == name }.apply { isAccessible = true }.invoke(client, *args)
    }
    private fun next() = posted.poll(5, TimeUnit.SECONDS) ?: error("Missing main-loop callback")
    private fun finish() = invoke("finishSuccess", emptyMap<String, Any>())

    @AfterEach fun resetRegistry() = AirLinkRelease.reset()

    private fun fixture(block: () -> Unit) {
        `when`(context.applicationContext).thenReturn(context)
        `when`(gatt.device).thenReturn(device)
        `when`(device.address).thenReturn("11:22:33:44:55:66")
        mockStatic(Looper::class.java).use {
            mockStatic(SystemClock::class.java).use {
                mockStatic(Log::class.java).use {
                    mockConstruction(Handler::class.java) { handler, _ ->
                        doAnswer { posted.add(it.getArgument(0)) }.`when`(handler).post(any(Runnable::class.java))
                        doAnswer { delayed.add(it.getArgument(0)) }.`when`(handler)
                            .postDelayed(any(Runnable::class.java), anyLong())
                        doAnswer { delayed.remove(it.getArgument<Runnable>(0)); null }.`when`(handler)
                            .removeCallbacks(any(Runnable::class.java))
                    }.use {
                        client = FitbitAirClient(context) { now }
                        field("gatt").set(client, gatt)
                        field("stack").set(client, previous)
                        field("txCharacteristic").set(client, mock(BluetoothGattCharacteristic::class.java))
                        field("pendingResult").set(client, reply)
                        block()
                    }
                }
            }
        }
    }

    private fun resetDuring(action: () -> Unit) = fixture {
        val events = PublishSubject.create<StackEvent>()
        mockConstruction(TxSink::class.java) { sink, _ ->
            `when`(sink.dataObservable).thenReturn(Observable.never())
        }.use {
            mockConstruction(RxSource::class.java).use {
                mockConstruction(Stack::class.java) { stack, _ ->
                    `when`(stack.stackEventObservable).thenReturn(events)
                    `when`(stack.dtlsEventObservable).thenReturn(Observable.never())
                }.use { stacks ->
                    finish()
                    val deadline = delayed.single()
                    action()
                    verifyNoInteractions(reply)
                    next().run()
                    val kick = stacks.constructed().single()
                    val order = inOrder(previous, kick)
                    order.verify(previous).close()
                    order.verify(kick).start()
                    events.onNext(StackEvent.GattlinkSessionResent)
                    // A retry already queued on main must stay silent after the reset.
                    val queue = field("txQueue").get(client) as AirTxQueue
                    queue.add(byteArrayOf(1))
                    invoke("writePacket", gatt)
                    verify(gatt, never()).writeCharacteristic(any(BluetoothGattCharacteristic::class.java))
                    next().run()
                    deadline.run()
                    verify(reply).success(emptyMap<String, Any>())
                    verifyNoMoreInteractions(reply)
                    verify(gatt).close()
                    assertFalse(client.isBusy)
                }
            }
        }
    }

    @Test fun `reset wins over late deadline`() = resetDuring {}
    @Test fun `closing client during native drain still returns the channel`() = resetDuring { client.close() }
    @Test fun `late cancellation leaves handoff in charge`() = resetDuring {
        val cancel = mock(AirReply::class.java)
        client.cancelOperation(cancel)
        verify(cancel).success(null)
    }

    @Test fun `timeout invalidates a queued handoff`() = fixture {
        finish()
        val callback = next()
        delayed.single().run()
        callback.run()
        assertNull(field("stack").get(client))
        verify(reply).success(emptyMap<String, Any>())
        verify(gatt).close()
        assertFalse(client.isBusy)
    }

    @Test fun `native close failure skips the replacement stack and releases GATT`() = fixture {
        doThrow(IllegalStateException()).`when`(previous).close()
        mockConstruction(TxSink::class.java).use { sinks ->
            finish()
            next().run()
            assertTrue(sinks.constructed().isEmpty())
            verify(gatt).close()
            verify(reply).success(emptyMap<String, Any>())
        }
    }

    @Test fun `throwing subscription cleanup cannot strand the result`() = fixture {
        (field("disposables").get(client) as CompositeDisposable)
            .add(Disposables.fromAction { error("dispose failed") })
        finish()
        assertFalse(client.isBusy)
        verify(reply).success(emptyMap<String, Any>())
        verify(gatt).close()
    }

    @Test fun `watch is registered before disconnect can drop the ACL`() = fixture {
        field("releaseLink").set(client, true)
        mockConstruction(IntentFilter::class.java).use {
            invoke("closeTransport")
            val order = inOrder(context, gatt)
            order.verify(context).registerReceiver(any(BroadcastReceiver::class.java), any(IntentFilter::class.java))
            order.verify(gatt).disconnect()
        }
    }

    private fun warmFixture(block: () -> Unit) = fixture {
        val init = BundledNativeLoader::class.java.getDeclaredField("initialized").apply { isAccessible = true }
        val old = init.getBoolean(null)
        try {
            init.setBoolean(null, true)
            field("stack").set(client, null)
            val warm = mock(AirWarmLink::class.java)
            `when`(warm.gatt).thenReturn(gatt)
            field("warmLink").set(client, warm)
            field("usingWarmLink").set(client, true)
            block()
        } finally {
            init.setBoolean(null, old)
        }
    }

    @Test fun `expired alert releases the queue while Google Health remains busy`() = warmFixture {
        field("commandExpiry").set(client, now + 200)
        invoke("holdWhileChannelBusy", gatt, device)
        repeat(3) { (field("channelActivity").get(client) as AirChannelActivity).record(0, 200) }
        delayed.removeAt(0).run()
        verifyNoInteractions(reply)
        now += 200
        delayed.removeAt(0).run()
        verify(reply).error(AirCommandFailure.EXPIRED, "The haptic command expired before the handshake.")
        verify(gatt, never()).getService(any(UUID::class.java))
        assertNull(field("channelActivity").get(client))
    }

    @Test fun `Google Health sync beginning during native drain postpones the handshake`() = warmFixture {
        invoke("holdWhileChannelBusy", gatt, device)
        delayed.removeAt(0).run()
        val callback = next()
        repeat(3) { (field("channelActivity").get(client) as AirChannelActivity).record(0, 200) }
        callback.run()
        verify(gatt, never()).getService(any(UUID::class.java))
        assertEquals(1, delayed.size)
    }

    @Test fun `old drain cannot start a session on a reused warm GATT`() = warmFixture {
        invoke("startGoldengate", gatt, device, false)
        val callback = next()
        invoke("finishError", "CANCELLED", "cancel")
        field("gatt").set(client, gatt)
        field("pendingResult").set(client, mock(AirReply::class.java))
        invoke("holdWhileChannelBusy", gatt, device)
        callback.run()
        verify(gatt, never()).getService(any(UUID::class.java))
    }

    @Test fun `disabling a borrowed warm link defers close until handoff ends`() = warmFixture {
        val warm = field("warmLink").get(client) as AirWarmLink
        field("warmLinkWanted").set(client, true)
        field("stack").set(client, previous)
        finish()
        client.keepLinkWarm(false, mock(AirReply::class.java))
        verify(warm, never()).close()
        delayed.single().run()
        next().run()
        verify(warm).close()
        verify(reply).success(emptyMap<String, Any>())
        assertNull(field("warmLink").get(client))
    }

    @Test fun `watchdog survives refused warm connection and receiver registration`() = fixture {
        field("pendingResult").set(client, null)
        bondAir()
        doThrow(SecurityException()).`when`(context)
            .registerReceiver(any(BroadcastReceiver::class.java), any(IntentFilter::class.java))
        mockConstruction(IntentFilter::class.java).use {
            mockConstruction(AirWarmLink::class.java) { link, construction ->
                if (construction.count == 1) doThrow(IllegalStateException()).`when`(link).start(device)
                else `when`(link.gatt).thenReturn(gatt)
            }.use { links ->
                invoke("startWarmLink", device)
                assertNull(field("warmLink").get(client))
                val watchdog = delayed.removeAt(0)
                watchdog.run()
                assertSame(links.constructed()[1], field("warmLink").get(client))
                assertSame(watchdog, delayed.single())
                client.keepLinkWarm(false, mock(AirReply::class.java))
                assertTrue(delayed.isEmpty())
            }
        }
    }

    @Test fun `idle relay never originates a reconnect and joins when the owner returns`() = fixture {
        field("pendingResult").set(client, null)
        field("gatt").set(client, null)
        val manager = bondAir()
        fun connected(value: Boolean) {
            `when`(manager.getConnectionState(device, BluetoothProfile.GATT)).thenReturn(
                if (value) BluetoothProfile.STATE_CONNECTED else BluetoothProfile.STATE_DISCONNECTED)
        }
        connected(false)
        mockConstruction(IntentFilter::class.java).use {
            mockConstruction(AirWarmLink::class.java) { link, _ ->
                `when`(link.gatt).thenReturn(gatt)
                `when`(link.address).thenReturn("11:22:33:44:55:66")
            }.use { links ->
                client.keepLinkWarm(true, reply)
                val watchdog = delayed.removeAt(0)
                watchdog.run()
                assertTrue(links.constructed().isEmpty())
                val watcher = field("warmWatcher").get(client) as AirConnectionWatcher
                val publish = AirConnectionWatcher::class.java.getDeclaredMethod("publish", Boolean::class.javaPrimitiveType)
                publish.isAccessible = true
                connected(true)
                publish.invoke(watcher, true)
                val stale = delayed.last()
                connected(false)
                publish.invoke(watcher, false)
                stale.run()
                assertTrue(links.constructed().isEmpty())
                connected(true)
                publish.invoke(watcher, true)
                delayed.removeAt(delayed.lastIndex).run()
                verify(links.constructed().single()).start(device)
                connected(false)
                publish.invoke(watcher, false)
                verify(links.constructed().single()).close()
                client.keepLinkWarm(false, reply)
                assertTrue(delayed.isEmpty())
            }
        }
    }

    private fun bondAir(): BluetoothManager {
        val manager = mock(BluetoothManager::class.java)
        val adapter = mock(BluetoothAdapter::class.java)
        `when`(context.getSystemService(Context.BLUETOOTH_SERVICE)).thenReturn(manager)
        `when`(manager.adapter).thenReturn(adapter)
        `when`(adapter.bondedDevices).thenReturn(setOf(device))
        `when`(device.name).thenReturn("Fitbit Air")
        `when`(manager.getConnectionState(device, BluetoothProfile.GATT)).thenReturn(BluetoothProfile.STATE_CONNECTED)
        return manager
    }

    private fun directAlert(connected: Boolean, status: Int) = fixture {
        bondAir()
        for (name in listOf("pendingResult", "gatt", "stack")) field(name).set(client, null)
        `when`(device.connectGatt(eq(context), eq(false), any(BluetoothGattCallback::class.java),
            eq(BluetoothDevice.TRANSPORT_LE))).thenReturn(gatt)
        `when`(gatt.discoverServices()).thenReturn(true)
        client.tap(null, reply, now + 30_000)
        val callback = field("operationCallback").get(client) as BluetoothGattCallback
        if (connected) {
            callback.onConnectionStateChange(gatt, BluetoothGatt.GATT_SUCCESS, BluetoothProfile.STATE_CONNECTED)
            next().run()
            verify(gatt).discoverServices()
        }
        callback.onConnectionStateChange(gatt, status, BluetoothProfile.STATE_DISCONNECTED)
        next().run()
        val code = if (connected) "GATT_CONNECT" else "GATT_NOT_ESTABLISHED"
        verify(reply).error(code, if (connected) "Bluetooth connection failed (status $status)." else "Bluetooth did not establish the link (status $status).")
        assertFalse(client.isBusy)
        assertFalse(AirTransportLease.isHeld())
    }

    @Test fun `status 133 before connection is safe to retry`() = directAlert(false, 133)
    @Test fun `disconnected before first connection is safe to retry`() = directAlert(false, BluetoothGatt.GATT_SUCCESS)
    @Test fun `status 133 after connection is never classified as unsent`() = directAlert(true, 133)

    @Test fun `a warm link lost during an alert is never classified as unsent`() = fixture {
        bondAir()
        for (name in listOf("pendingResult", "gatt", "stack")) field(name).set(client, null)
        val warm = mock(AirWarmLink::class.java)
        `when`(warm.gatt).thenReturn(gatt)
        `when`(warm.address).thenReturn("11:22:33:44:55:66")
        `when`(warm.isSettled(anyLong())).thenReturn(true)
        `when`(warm.refreshSubscription()).thenReturn(true)
        field("warmLink").set(client, warm)
        client.tap(null, reply, now + 30_000)
        assertTrue(field("usingWarmLink").getBoolean(client))
        val callback = field("operationCallback").get(client) as BluetoothGattCallback
        callback.onConnectionStateChange(gatt, 133, BluetoothProfile.STATE_DISCONNECTED)
        next().run()
        verify(reply).error("GATT_CONNECT", "Bluetooth connection failed (status 133).")
        assertFalse(client.isBusy)
    }

    @Test fun `expiry during an actual release wait prevents a late tap`() = fixture {
        bondAir()
        field("pendingResult").set(client, null)
        field("gatt").set(client, null)
        field("stack").set(client, null)
        AirLinkRelease.begin(device.address, 0)
        client.tap(null, reply, now + 500)
        verifyNoInteractions(reply)
        assertTrue(client.isBusy)
        now += 500
        delayed.single().run()
        verify(reply).error(AirCommandFailure.EXPIRED, "The haptic command expired before connection.")
        assertFalse(client.isBusy)
        assertFalse(AirTransportLease.isHeld())
    }

    @Test fun `expired command cannot start another connection`() = fixture {
        field("pendingResult").set(client, null)
        client.tap(null, reply, 0L)
        verify(reply).error(AirCommandFailure.EXPIRED, "The haptic command expired before connection.")
        assertFalse(client.isBusy)
    }

    @Test fun `link loss during drain keeps the completed result and frees the lease`() = fixture {
        val owner = field("transportOwner").get(client)
        assertTrue(AirTransportLease.tryAcquire(owner))
        try {
            finish()
            val callback = next()
            invoke("finishError", "GATT_DISCONNECTED", "gone")
            callback.run()
            verify(reply).success(emptyMap<String, Any>())
            verifyNoMoreInteractions(reply)
            verify(gatt).close()
            assertFalse(AirTransportLease.isHeld())
        } finally {
            AirTransportLease.release(owner)
        }
    }
}
