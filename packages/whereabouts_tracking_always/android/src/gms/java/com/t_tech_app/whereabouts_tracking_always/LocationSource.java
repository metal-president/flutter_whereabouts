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
    /** Starts the updates; false when they cannot start (no permission or provider). */
    boolean start(@NonNull TrackingConfig config);

    void stop();
  }

  /**
   * The updates; {@code failed} runs on the main thread when Google Play
   * services refuses them after {@code start} returned (no permission).
   */
  static Updates create(
      @NonNull Context context, @NonNull Receiver receiver, @NonNull Runnable failed) {
    boolean available;
    try {
      available =
          GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context)
              == ConnectionResult.SUCCESS;
    } catch (RuntimeException e) {
      available = false;
    }
    return available
        ? new Fused(context, receiver, failed)
        : new PlatformSource(context, receiver);
  }

  /** Google Play services' fused location provider. */
  private static final class Fused implements Updates {
    private final FusedLocationProviderClient client;
    private final LocationCallback callback;
    private final Runnable failed;

    Fused(Context context, Receiver receiver, Runnable failed) {
      this.failed = failed;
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
    public boolean start(@NonNull TrackingConfig config) {
      LocationRequest.Builder request =
          new LocationRequest.Builder(priority(config.accuracy), Math.max(config.intervalMillis, 0))
              .setMinUpdateDistanceMeters((float) config.distanceFilter)
              .setMaxUpdateDelayMillis(Math.max(config.maxDelayMillis, 0));
      if (config.minIntervalMillis >= 0) {
        request.setMinUpdateIntervalMillis(config.minIntervalMillis);
      }
      try {
        client
            .requestLocationUpdates(request.build(), callback, Looper.getMainLooper())
            // Also refused this way without permission. Other errors may
            // pass: the request stays.
            .addOnFailureListener(
                e -> {
                  if (e instanceof SecurityException) failed.run();
                });
        return true;
      } catch (SecurityException e) {
        // No permission: nothing to track.
        return false;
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
