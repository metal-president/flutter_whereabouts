package com.t_tech_app.whereabouts_tracking_always;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.location.LocationManager;
import android.os.Build;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

/**
 * Follows the location services setting while tracking goes on after the app
 * has ended, so that the handler hears when it is turned off or on. Main
 * thread only.
 */
final class ServiceState {
  private ServiceState() {}

  /** Receives the setting after a change. */
  interface Listener {
    void onChanged(boolean enabled);
  }

  @Nullable private static BroadcastReceiver receiver;
  private static boolean enabled;

  static void start(@NonNull Context c, @NonNull Listener listener) {
    if (receiver != null) return;
    enabled = isEnabled(c);
    receiver =
        new BroadcastReceiver() {
          @Override
          public void onReceive(Context context, Intent intent) {
            boolean now = isEnabled(context);
            if (now == enabled) return;
            enabled = now;
            listener.onChanged(now);
          }
        };
    IntentFilter filter = new IntentFilter(LocationManager.PROVIDERS_CHANGED_ACTION);
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
      // A system broadcast: delivered to a receiver that is not exported.
      c.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED);
    } else {
      c.registerReceiver(receiver, filter);
    }
  }

  static void stop(@NonNull Context c) {
    BroadcastReceiver registered = receiver;
    receiver = null;
    if (registered != null) {
      try {
        c.unregisterReceiver(registered);
      } catch (IllegalArgumentException e) {
        // Not registered any more.
      }
    }
  }

  static boolean isEnabled(Context c) {
    LocationManager manager = (LocationManager) c.getSystemService(Context.LOCATION_SERVICE);
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) return manager.isLocationEnabled();
    return manager.isProviderEnabled(LocationManager.GPS_PROVIDER)
        || manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER);
  }
}
