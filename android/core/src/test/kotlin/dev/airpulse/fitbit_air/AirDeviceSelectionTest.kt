package dev.airpulse.fitbit_air

import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class AirDeviceSelectionTest {
    private data class Bonded(val address: String, val name: String?)

    private val devices = listOf(
        Bonded("AA:BB:CC:DD:EE:01", "My Renamed Band"),
        Bonded("AA:BB:CC:DD:EE:02", "Fitbit Air"),
        Bonded("AA:BB:CC:DD:EE:03", "Fitbit Air"),
    )

    @Test fun `explicit address selects a renamed device case-insensitively`() {
        val selected = FitbitAirClient.selectBondedAir(
            devices = devices,
            targetAddress = "aa:bb:cc:dd:ee:01",
            addressOf = { it.address },
            nameOf = { it.name },
        )
        assertEquals("AA:BB:CC:DD:EE:01", selected?.address)
    }

    @Test fun `explicit address selects the requested unit among multiple bonded Airs`() {
        val selected = FitbitAirClient.selectBondedAir(
            devices = devices,
            targetAddress = "AA:BB:CC:DD:EE:03",
            addressOf = { it.address },
            nameOf = { it.name },
        )
        assertEquals("AA:BB:CC:DD:EE:03", selected?.address)
    }

    @Test fun `null target falls back to default Fitbit Air name matching`() {
        val selected = FitbitAirClient.selectBondedAir(
            devices = devices,
            targetAddress = null,
            addressOf = { it.address },
            nameOf = { it.name },
        )
        assertEquals("AA:BB:CC:DD:EE:02", selected?.address)
    }

    @Test fun `unmatched explicit address returns null rather than silently picking another Air`() {
        val selected = FitbitAirClient.selectBondedAir(
            devices = devices,
            targetAddress = "11:22:33:44:55:66",
            addressOf = { it.address },
            nameOf = { it.name },
        )
        assertNull(selected)
    }

    @Test fun `deferred bonded command revalidates bond on resume and never falls back to remote handle`() {
        var remoteCalled = false
        val stillBonded = listOf(Bonded("AA:BB:CC:DD:EE:02", "Fitbit Air"))
        val resolved = FitbitAirClient.resolveOperationDevice(
            requireBonded = true,
            deviceId = "AA:BB:CC:DD:EE:01", // unpaired during link-release cooldown
            findBonded = { addr -> FitbitAirClient.selectBondedAir(stillBonded, addr, { it.address }, { it.name }) },
            remoteDevice = { remoteCalled = true; Bonded(it, null) },
        )
        assertNull(resolved)
        assertFalse(remoteCalled, "Bonded operations must not call getRemoteDevice after unpairing")
    }

    @Test fun `explicit unbonded heart-rate sensor uses remote device lookup`() {
        val resolved = FitbitAirClient.resolveOperationDevice(
            requireBonded = false,
            deviceId = "11:22:33:44:55:66",
            findBonded = { null },
            remoteDevice = { Bonded(it, "HR Sensor") },
        )
        assertEquals("11:22:33:44:55:66", resolved?.address)
    }
}
