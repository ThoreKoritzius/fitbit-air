package dev.airpulse.fitbit_air

import io.reactivex.Scheduler
import io.reactivex.Single
import io.reactivex.schedulers.Schedulers
import java.util.concurrent.TimeUnit

/** A failed or uncertain tap ends the pattern. Never replay a partial pattern. */
internal object AirTapPattern {
    fun <T : Any> run(count: Int, scheduler: Scheduler = Schedulers.computation(), tap: () -> Single<T>): Single<T> {
        require(count in 1..4)
        var sequence = Single.defer { tap() }
        repeat(count - 1) {
            sequence = sequence.flatMap {
                Single.timer(700, TimeUnit.MILLISECONDS, scheduler).flatMap { tap() }
            }
        }
        return sequence
    }
}
