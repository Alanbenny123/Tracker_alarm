package com.trackeralarm.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.location.Location
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofencingEvent

/** Handles every matching destination without replacing another geofence. */
class MultiGeofenceReceiver : BroadcastReceiver() {
    companion object {
        /** Reject delayed or unverifiable backup events; live GPS can still alert. */
        internal fun verifiedDistance(alarm: MultiAlarmRuntime.Entry, location: Location?, now: Long): Float? {
            if (location == null || !LocationEvidence.usable(location, alarm.radius) ||
                !LocationEvidence.fresh(location, now)) return null
            val fixTime = LocationEvidence.phoneTime(location, now)
            if (fixTime < alarm.monitoringSince || fixTime < alarm.cycleDay) return null
            val distance = FloatArray(1).also {
                Location.distanceBetween(location.latitude, location.longitude,
                    alarm.latitude, alarm.longitude, it)
            }[0]
            // The geofence is only a wake-up hint. Confirm the selected radius
            // with the same rule used by foreground GPS before sounding.
            return distance.takeIf { it <= alarm.radius }
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val event = GeofencingEvent.fromIntent(intent) ?: return
        if (event.hasError() || event.geofenceTransition != Geofence.GEOFENCE_TRANSITION_ENTER) return
        val location = event.triggeringLocation
        val now = System.currentTimeMillis()
        val live = MultiAlarmRuntime.live(context).associateBy { it.id }
        val candidates = event.triggeringGeofences.orEmpty().mapNotNull { fence ->
            val alarm = live[fence.requestId] ?: return@mapNotNull null
            val distance = verifiedDistance(alarm, location, now) ?: return@mapNotNull null
            alarm.id to distance
        }.sortedBy { it.second }
        candidates.forEach { (id, _) ->
            MultiAlarmRuntime.trigger(context, id, "distance")
        }
    }
}
