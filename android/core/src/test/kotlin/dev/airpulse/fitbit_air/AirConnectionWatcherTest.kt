package dev.airpulse.fitbit_air

import android.bluetooth.BluetoothProfile
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class AirConnectionWatcherTest {
    private class FakeDeadObject : Exception("binder died")
    private val death = setOf(FakeDeadObject::class.java.name)

    @Test fun `isConnected returns false when BLUETOOTH_CONNECT permission is revoked`() {
        assertFalse(AirConnectionWatcher.isConnected { throw SecurityException("revoked") })
    }

    @Test fun `isConnected returns false when the Bluetooth binder died`() {
        assertFalse(
            AirConnectionWatcher.isConnected(isServiceDeath = { AirBluetoothService.died(it, death) }) {
                throw RuntimeException(FakeDeadObject())
            },
        )
    }

    @Test fun `isConnected returns true when connected and false when disconnected`() {
        assertTrue(AirConnectionWatcher.isConnected { BluetoothProfile.STATE_CONNECTED })
        assertFalse(AirConnectionWatcher.isConnected { BluetoothProfile.STATE_DISCONNECTED })
    }

    @Test fun `isConnected rethrows unrelated runtime exceptions`() {
        assertThrows<IllegalStateException> {
            AirConnectionWatcher.isConnected { throw IllegalStateException("unexpected") }
        }
    }
}
