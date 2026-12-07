package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows

class AirBluetoothServiceTest {
    /** Stands in for android.os.DeadObjectException, which the JVM tests cannot create. */
    private class FakeDeadObject : Exception("binder died")
    private val death = setOf(FakeDeadObject::class.java.name)

    /** How BluetoothGatt reports it: a RuntimeException wrapping the binder exception. */
    private fun wrapped() = RuntimeException(FakeDeadObject())

    @Test fun `a wrapped binder death is recognised, anything else is not`() {
        assertTrue(AirBluetoothService.died(wrapped(), death))
        assertTrue(AirBluetoothService.died(RuntimeException(RuntimeException(FakeDeadObject())), death))
        assertFalse(AirBluetoothService.died(IllegalStateException("not connected"), death))
        assertFalse(AirBluetoothService.died(wrapped()), "real names only match the real Android classes")
    }

    @Test fun `a callback whose Bluetooth service died ends the session instead of crashing`() {
        // The field crash: writeCharacteristic inside a dispatched GATT callback.
        val died = mutableListOf<Throwable>()
        val callbacks = AirSessionCallbacks({ "session" }, onServiceDied = { died += it },
            isServiceDeath = { AirBluetoothService.died(it, death) }) { it() }
        callbacks.dispatch("session") { throw wrapped() }
        assertEquals(1, died.size)
    }

    @Test fun `other errors in a callback still surface`() {
        val callbacks = AirSessionCallbacks({ "session" }, onServiceDied = { fail("not a death") },
            isServiceDeath = { AirBluetoothService.died(it, death) }) { it() }
        assertThrows<IllegalStateException> { callbacks.dispatch("session") { throw IllegalStateException("bug") } }
    }

    @Test fun `a stale session's callback never runs, death or not`() {
        var ran = false
        val callbacks = AirSessionCallbacks<String>({ "new" }, onServiceDied = { fail("stale") }) { it() }
        callbacks.dispatch("old") { ran = true; throw wrapped() }
        assertFalse(ran)
    }
}
