package com.t_tech_app.whereabouts_tracking_always;

import android.annotation.SuppressLint;
import android.content.Context;
import android.location.Location;
import android.os.Looper;
import androidx.annotation.NonNull;
import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.location.FusedLocationProviderClient;
import com.google.android.gms.location.LocationCallback;
import com.google.android.gms.location.LocationRequest;
import com.google.android.gms.location.LocationResult;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;

/**
 * Location updates for the tracking after the app has ended: Google Play
 * services, or the platform on devices without it.
 */
final class LocationSource {
  private LocationSource() {}

  /** Receives the locations. */
  interface Receiver {
    void onLocation(@NonNull Location location);
  }

  /** Started and stopped updates. */
  interface Updates {
    void start(@NonNull TrackingConfig config);

    void stop();
  }

  static Updates create(@NonNull Context context, @NonNull Receiver receiver) {
    boolean available;
    try {
      available =
          GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context)
              == ConnectionResult.SUCCESS;
    } catch (RuntimeException e) {
      available = false;
    }
    return available ? new Fused(context, receiver) : new PlatformSource(context, receiver);
  }

  /** Google Play services' fused location provider. */
  private static final class Fused implements Updates {
    private final FusedLocationProviderClient client;
    private final LocationCallback callback;

    Fused(Context context, Receiver receiver) {
      client = LocationServices.getFusedLocationProviderClient(context);
      callback =
          new LocationCallback() {
            @Override
            public void onLocationResult(@NonNull LocationResult result) {
              for (Location location : result.getLocations()) receiver.onLocation(location);
            }
          };
    }

    @SuppressLint("MissingPermission")
    @Override
    public void start(@NonNull TrackingConfig config) {
      LocationRequest.Builder request =
          new LocationRequest.Builder(priority(config.accuracy), Math.max(config.intervalMillis, 0))
              .setMinUpdateDistanceMeters((float) config.distanceFilter)
              .setMaxUpdateDelayMillis(Math.max(config.maxDelayMillis, 0));
      if (config.minIntervalMillis >= 0) {
        request.setMinUpdateIntervalMillis(config.minIntervalMillis);
      }
      try {
        client.requestLocationUpdates(request.build(), callback, Looper.getMainLooper());
      } catch (SecurityException e) {
        // No permission: nothing to track.
      }
    }

    @Override
    public void stop() {
      client.removeLocationUpdates(callback);
    }

    private static int priority(int accuracy) {
      if (accuracy >= 3) return Priority.PRIORITY_HIGH_ACCURACY;
      if (accuracy == 2) return Priority.PRIORITY_BALANCED_POWER_ACCURACY;
      return Priority.PRIORITY_LOW_POWER;
    }
  }
}
