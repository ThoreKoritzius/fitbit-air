package dev.airpulse.fitbit_air

/** Unknown features may be tried. Restricted means the tracker denied access. */
enum class AirSupport { SUPPORTED, RESTRICTED, UNSUPPORTED, UNKNOWN }

/** Evidence for individual features, never a version gate for the entire Air. */
data class AirCapabilities(
    val firmware: String?,
    val battery: AirSupport,
    val haptics: AirSupport,
    val signal: AirSupport,
    val deviceInfo: AirSupport,
) {
    companion object {
        @JvmStatic
        fun forFirmware(firmware: String?): AirCapabilities {
            val battery = when (firmware) {
                "67.20001.253.2" -> AirSupport.SUPPORTED
                "67.20001.254.14" -> AirSupport.RESTRICTED
                else -> AirSupport.UNKNOWN
            }
            val other = if (battery == AirSupport.UNKNOWN) AirSupport.UNKNOWN else AirSupport.SUPPORTED
            return AirCapabilities(firmware, battery, other, other, other)
        }
    }

    internal fun toMap() = mapOf(
        "firmware" to firmware, "battery" to battery.name.lowercase(),
        "haptics" to haptics.name.lowercase(), "signal" to signal.name.lowercase(),
        "deviceInfo" to deviceInfo.name.lowercase(),
    )
}

/** Main-thread, client-local. Never persist or expose the address. */
internal class AirCapabilityCache(private val now: () -> Long) {
    private var device: String? = null
    private var firmware: String? = null
    private var observed: AirSupport? = null
    private companion object {
        const val FIRMWARE_TTL_MS = 60 * 60 * 1000L
        const val RESULT_TTL_MS = 15 * 60 * 1000L
    }

    private var firmwareAt = 0L
    private var observedAt = 0L

    fun clear() {
        device = null
        firmware = null
        observed = null
    }

    fun select(address: String) {
        if (device != address) {
            clear()
            device = address
        }
    }

    fun recordFirmware(version: String?) {
        if (version.isNullOrBlank()) return
        if (firmware != version) observed = null
        firmware = version
        firmwareAt = now()
    }

    /** Only explicit outcomes change cached evidence. Never remember a link failure. */
    fun recordBattery(errorCode: String? = null) {
        observed = when (errorCode) {
            null -> AirSupport.SUPPORTED
            "BATTERY_ACCESS_DENIED" -> AirSupport.RESTRICTED
            "BATTERY_UNSUPPORTED" -> AirSupport.UNSUPPORTED
            else -> return
        }
        observedAt = now()
    }

    fun blockedBatteryCode(force: Boolean): String? = if (force) null else when (current().battery) {
        AirSupport.RESTRICTED -> "BATTERY_ACCESS_DENIED"
        AirSupport.UNSUPPORTED -> "BATTERY_UNSUPPORTED"
        else -> null
    }

    fun current(): AirCapabilities {
        val time = now()
        val known = AirCapabilities.forFirmware(firmware?.takeIf { time - firmwareAt < FIRMWARE_TTL_MS })
        val recent = observed?.takeIf { time - observedAt < RESULT_TTL_MS }
        return if (recent == null) known else known.copy(battery = recent)
    }
}
