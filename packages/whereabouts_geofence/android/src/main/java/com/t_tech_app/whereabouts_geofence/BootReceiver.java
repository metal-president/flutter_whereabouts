package com.t_tech_app.whereabouts_geofence;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import androidx.annotation.NonNull;

/**
 * Registers the stored geofences again after the device restarts or the app is
 * updated: Android drops them then. Also delivers the events kept from before.
 */
public final class BootReceiver extends BroadcastReceiver {
  @Override
  public void onReceive(@NonNull Context context, @NonNull Intent intent) {
    String action = intent.getAction();
    if (!Intent.ACTION_BOOT_COMPLETED.equals(action)
        && !Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)) {
      return;
    }
    Context app = context.getApplicationContext();
    WhereaboutsGeofenceBridge.init(app);
    Delivery.Hold hold = Delivery.hold(goAsync()::finish);
    // Then the events kept from before the restart are delivered, with the
    // broadcast kept open while the background isolate handles them.
    GeofenceBackend.registerAgain(
        app, () -> Delivery.record(app, java.util.Collections.emptyList(), hold));
  }
}
