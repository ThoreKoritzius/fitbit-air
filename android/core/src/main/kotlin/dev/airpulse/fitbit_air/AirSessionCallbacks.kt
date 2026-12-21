package dev.airpulse.fitbit_air

/** Marshal onto the lifecycle thread, then check identity (never before posting).
 * A queued callback from a closed session must not touch its replacement.
 */
internal class AirSessionCallbacks<T : Any>(
    private val current: () -> T?,
    /** When set, a dead Bluetooth service ends the session here instead of crashing the app. */
    private val onServiceDied: ((Throwable) -> Unit)? = null,
    private val isServiceDeath: (Throwable) -> Boolean = { AirBluetoothService.unavailable(it) },
    private val post: (() -> Unit) -> Unit,
) {
    fun dispatch(session: T, action: () -> Unit) {
        post {
            if (current() !== session) return@post
            val died = onServiceDied ?: return@post action()
            try {
                action()
            } catch (error: RuntimeException) {
                if (isServiceDeath(error)) died(error) else throw error
            }
        }
    }
}
