package com.trackeralarm.app

import android.location.Location
import android.os.SystemClock

/** A location must be plausible and precise enough to support an arrival alert. */
internal object LocationEvidence {
    /** Oldest a fix may be and still say where the phone is now. */
    const val MAX_AGE_MS = 30_000L

    fun validCoordinates(location: Location): Boolean =
        location.latitude.isFinite() && location.longitude.isFinite() &&
            location.latitude in -90.0..90.0 && location.longitude in -180.0..180.0

    fun usableAccuracy(accuracy: Float, radius: Float): Boolean =
        accuracy.isFinite() && accuracy >= 0f && accuracy <= maxOf(100f, radius)

    fun usable(location: Location, radius: Float): Boolean =
        validCoordinates(location) && location.hasAccuracy() &&
            usableAccuracy(location.accuracy, radius)

    /**
     * Milliseconds since the platform produced [location].
     *
     * A fix's own timestamp comes from its provider (GPS time for the GPS
     * provider), while the phone's wall clock may be set by hand, drift, or
     * jump when the network corrects it. Comparing the two rejected every fix on
     * a phone whose clock was a few seconds out, so the alarm never rang. The
     * monotonic clock has no such disagreement, so it is used whenever the fix
     * carries it. [now] only serves fixes that do not.
     */
    fun ageMillis(location: Location, now: Long = System.currentTimeMillis()): Long =
        if (location.elapsedRealtimeNanos > 0L)
            (SystemClock.elapsedRealtimeNanos() - location.elapsedRealtimeNanos) / 1_000_000L
        else now - location.time

    /** True for a fix produced within the last [MAX_AGE_MS], never one from the future. */
    fun fresh(location: Location, now: Long = System.currentTimeMillis()): Boolean =
        ageMillis(location, now) in 0..MAX_AGE_MS

    /**
     * When the fix happened on the phone's own clock. Unlike [Location.getTime]
     * this is comparable with timestamps the app stored, such as when an alarm
     * began monitoring.
     */
    fun phoneTime(location: Location, now: Long = System.currentTimeMillis()): Long =
        now - ageMillis(location, now)

    /** False only when [location] is provably older than [other]. */
    fun notOlder(location: Location, other: Location): Boolean =
        if (location.elapsedRealtimeNanos > 0L && other.elapsedRealtimeNanos > 0L)
            location.elapsedRealtimeNanos >= other.elapsedRealtimeNanos
        else location.time >= other.time
}
