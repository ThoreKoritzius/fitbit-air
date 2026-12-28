package dev.airpulse.fitbit_air

/** Fixed labels only: never retain exception messages, device IDs or payloads. */
internal class AirCleanupTrace {
    private val steps = linkedMapOf<String, String>()

    fun step(name: String, present: Boolean = true, action: () -> Unit) {
        steps[name] = if (!present) "not_present" else {
            try {
                action()
                "returned"
            } catch (_: Exception) {
                "failed"
            }
        }
    }

    /** Records a fixed outcome label rather than a call result. */
    fun note(name: String, outcome: String) {
        steps[name] = outcome
    }

    fun snapshot(): Map<String, String> = steps.toMap()
}

/** Shared by UI and worker engines; intentionally limited to this process lifetime. */
internal object AirTransportDiagnostics {
    private const val HISTORY_LIMIT = 100
    private val history = ArrayDeque<Map<String, Any>>()
    private val processStartedAtMillis = System.currentTimeMillis()
    private val linkRecoveries = mutableMapOf<String, Int>()
    private var lastLinkRecoveryAtMillis = 0L

    /** Counts warm-link recoveries by fixed reason label. */
    @Synchronized
    fun recordLinkRecovery(reason: String) {
        linkRecoveries[reason] = (linkRecoveries[reason] ?: 0) + 1
        lastLinkRecoveryAtMillis = System.currentTimeMillis()
    }

    @Synchronized
    fun record(operation: String, steps: Map<String, String>) {
        if (history.size >= HISTORY_LIMIT) history.removeFirst()
        history.addLast(mapOf(
            "operation" to operation,
            "completedAtMillis" to System.currentTimeMillis(),
            "steps" to steps.toMap(),
        ))
    }

    @Synchronized
    fun snapshot(): Map<String, Any> = mapOf(
        "scope" to "command_cleanup_current_process",
        "processStartedAtMillis" to processStartedAtMillis,
        "appLeaseHeld" to AirTransportLease.isHeld(),
        "cleanupHistory" to history.toList(),
        "linkRecoveries" to linkRecoveries.toMap(),
        "lastLinkRecoveryAtMillis" to lastLinkRecoveryAtMillis,
    )
}

/** Elapsed milestones for one native operation, never payloads, identifiers or wall times.
 * The first POST is the request, not proof the wearer felt it. */
internal class AirCommandTiming(private val clock: () -> Long) {
    private val start = clock()
    private val first = linkedMapOf<Stage, Long>()
    enum class Stage(val label: String) {
        LINK("linkReadyMs"), HANDSHAKE("handshakeStartMs"), SESSION("sessionReadyMs"),
        POST("firstWriteMs"), ACK("firstAckMs"), HANDOFF("handoffStartMs"), FINISH("transportEndMs")
    }

    private var handshakes = 0
    private var writes = 0
    private var acknowledgments = 0

    @Synchronized fun mark(stage: Stage) {
        when (stage) {
            Stage.HANDSHAKE -> handshakes++
            Stage.POST -> writes++
            Stage.ACK -> acknowledgments++
            else -> Unit
        }
        if (stage !in first) first[stage] = clock() - start
    }

    @Synchronized fun appendTo(trace: AirCleanupTrace) {
        if (handshakes > 0) trace.note("handshakeRetries", (handshakes - 1).toString())
        if (writes > 0) {
            trace.note("settingsWrites", writes.toString())
            trace.note("settingsAcks", acknowledgments.toString())
        }
        first.forEach { (stage, elapsed) -> trace.note(stage.label, elapsed.toString()) }
    }
}

/** Elapsed times since transport start. Missing stages stay null. */
data class AirCommandMetrics(
    val operation: String,
    val transportMs: Long?,
    val handshakeMs: Long?,
    val handshakeRetries: Int,
    val firstWriteMs: Long?,
    val firstAckMs: Long?,
    val handoffMs: Long?,
    val handoffOutcome: String?,
) {
    internal companion object {
        fun parse(row: Map<*, *>): AirCommandMetrics? {
            val steps = row["steps"] as? Map<*, *> ?: return null
            fun ms(name: String) = steps[name]?.toString()?.toLongOrNull()
            fun elapsed(from: String, to: String): Long? {
                val start = ms(from) ?: return null
                val end = ms(to) ?: return null
                return (end - start).takeIf { it >= 0 }
            }
            return AirCommandMetrics(
                row["operation"] as? String ?: return null, ms("transportEndMs"),
                elapsed("handshakeStartMs", "sessionReadyMs"), ms("handshakeRetries")?.toInt() ?: 0,
                ms("firstWriteMs"), ms("firstAckMs"), elapsed("handoffStartMs", "transportEndMs"),
                steps["channelHandoff"] as? String,
            )
        }
    }
}
