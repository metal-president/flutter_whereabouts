package com.t_tech_app.whereabouts_geofence;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import androidx.annotation.NonNull;

/**
 * Receives the geofence transitions from Google Play services, also while the
 * app is not running, and hands them to {@link Delivery}.
 */
public final class GeofenceReceiver extends BroadcastReceiver {
  @Override
  public void onReceive(@NonNull Context context, @NonNull Intent intent) {
    Context app = context.getApplicationContext();
    WhereaboutsGeofenceBridge.init(app);
    // Kept open while the exits are checked and the background isolate
    // handles the events.
    Delivery.Hold hold = Delivery.hold(goAsync()::finish);
    GeofenceBackend.handle(
        app,
        intent,
        hold,
        events -> {
          if (events.isEmpty()) {
            hold.end();
          } else {
            Delivery.record(app, events, hold);
          }
        });
  }
}
