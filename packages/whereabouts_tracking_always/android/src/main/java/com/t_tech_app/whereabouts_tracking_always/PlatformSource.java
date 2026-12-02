package com.t_tech_app.whereabouts_tracking_always;

import android.annotation.SuppressLint;
import android.content.Context;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.location.LocationRequest;
import android.os.Build;
import android.os.Bundle;
import android.os.Looper;
import androidx.annotation.NonNull;
import java.util.List;

/**
 * Location updates from the platform {@code LocationManager}, for the tracking
 * after the app has ended: the fused provider from Android 12 when the device
 * has one, else GPS (high and best accuracy) or the network provider. The
 * locations arrive on the main thread.
 */
final class PlatformSource implements LocationSource.Updates {
  private final LocationManager manager;
  private final LocationListener listener;

  private final Context context;

  PlatformSource(Context context, LocationSource.Receiver receiver) {
    this.context = context;
    manager = (LocationManager) context.getSystemService(Context.LOCATION_SERVICE);
    listener =
        new LocationListener() {
          @Override
          public void onLocationChanged(@NonNull Location location) {
            receiver.onLocation(location);
          }

          @Override
          public void onLocationChanged(@NonNull List<Location> locations) {
            for (Location location : locations) receiver.onLocation(location);
          }

          // Needed below API 29, where these are abstract.
          @Override
          @SuppressWarnings("deprecation")
          public void onStatusChanged(String provider, int status, Bundle extras) {}

          @Override
          public void onProviderEnabled(@NonNull String provider) {}

          @Override
          public void onProviderDisabled(@NonNull String provider) {}
        };
  }

  @SuppressLint("MissingPermission")
  @Override
  public void start(@NonNull TrackingConfig config) {
    try {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        String provider =
            manager.hasProvider(LocationManager.FUSED_PROVIDER)
                ? LocationManager.FUSED_PROVIDER
                : provider(config.accuracy);
        LocationRequest.Builder request =
            new LocationRequest.Builder(Math.max(config.intervalMillis, 0))
                .setQuality(quality(config.accuracy))
                .setMinUpdateDistanceMeters((float) config.distanceFilter)
                .setMaxUpdateDelayMillis(Math.max(config.maxDelayMillis, 0));
        if (config.minIntervalMillis >= 0) {
          request.setMinUpdateIntervalMillis(config.minIntervalMillis);
        }
        manager.requestLocationUpdates(
            provider, request.build(), context.getMainExecutor(), listener);
      } else {
        manager.requestLocationUpdates(
            provider(config.accuracy),
            Math.max(config.intervalMillis, 0),
            (float) config.distanceFilter,
            listener,
            Looper.getMainLooper());
      }
    } catch (SecurityException | IllegalArgumentException e) {
      // No permission or no such provider: nothing to track.
    }
  }

  @Override
  public void stop() {
    manager.removeUpdates(listener);
  }

  private String provider(int accuracy) {
    if (accuracy < 3 && manager.getAllProviders().contains(LocationManager.NETWORK_PROVIDER)) {
      return LocationManager.NETWORK_PROVIDER;
    }
    return LocationManager.GPS_PROVIDER;
  }

  private static int quality(int accuracy) {
    if (accuracy >= 3) return LocationRequest.QUALITY_HIGH_ACCURACY;
    if (accuracy == 2) return LocationRequest.QUALITY_BALANCED_POWER_ACCURACY;
    return LocationRequest.QUALITY_LOW_POWER;
  }
}
