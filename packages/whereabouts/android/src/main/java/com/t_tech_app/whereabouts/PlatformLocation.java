package com.t_tech_app.whereabouts;

import android.content.Context;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.location.LocationRequest;
import android.os.Build;
import android.os.Bundle;
import android.os.CancellationSignal;
import android.os.Looper;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import androidx.annotation.RequiresApi;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;

/**
 * Location through the platform {@code LocationManager}, without Google Play
 * services. Used by the {@code whereabouts.useGms=false} build, and by the
 * Play services build on devices that have no Play services. References no
 * Play services class. Called on the main thread.
 */
final class PlatformLocation {
  private PlatformLocation() {}

  private static final Executor MAIN_EXECUTOR = WhereaboutsBridge.MAIN::post;

  static void current(
      @NonNull Context context,
      int accuracy,
      long timeoutMillis,
      long maxAgeMillis,
      @NonNull WhereaboutsBridge.Request request) {
    LocationManager lm = manager(context);
    String provider = lm == null ? null : provider(context, lm, accuracy);
    if (provider == null) {
      request.finish(WhereaboutsBridge.NO_PROVIDER, null, null);
      return;
    }
    // The timeout runs here on every API level, so the request always ends.
    Runnable timeout = () -> request.finish(WhereaboutsBridge.NO_FIX, null, null);
    WhereaboutsBridge.MAIN.postDelayed(timeout, timeoutMillis);
    request.onEnd(() -> WhereaboutsBridge.MAIN.removeCallbacks(timeout));
    try {
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
        CancellationSignal cancel = new CancellationSignal();
        request.onEnd(cancel::cancel);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
          currentS(lm, provider, accuracy, timeoutMillis, cancel, request);
        } else {
          lm.getCurrentLocation(
              provider,
              cancel,
              MAIN_EXECUTOR,
              l -> Positions.deliver(request, l, WhereaboutsBridge.NO_FIX));
        }
      } else {
        currentLegacy(lm, provider, request);
      }
    } catch (SecurityException e) {
      request.finish(WhereaboutsBridge.PERMISSION_MISSING, null, null);
    } catch (RuntimeException e) {
      request.finish(WhereaboutsBridge.ERROR, null, e.toString());
    }
  }

  @RequiresApi(Build.VERSION_CODES.S)
  private static void currentS(
      @NonNull LocationManager lm,
      @NonNull String provider,
      int accuracy,
      long timeoutMillis,
      @NonNull CancellationSignal cancel,
      @NonNull WhereaboutsBridge.Request request) {
    LocationRequest locationRequest =
        new LocationRequest.Builder(0)
            .setQuality(quality(accuracy))
            .setDurationMillis(Math.max(timeoutMillis, 1))
            .build();
    lm.getCurrentLocation(
        provider,
        locationRequest,
        cancel,
        MAIN_EXECUTOR,
        l -> Positions.deliver(request, l, WhereaboutsBridge.NO_FIX));
  }

  /** Before Android 11: one update with requestSingleUpdate. */
  @SuppressWarnings({"deprecation", "MissingPermission"})
  private static void currentLegacy(
      @NonNull LocationManager lm,
      @NonNull String provider,
      @NonNull WhereaboutsBridge.Request request) {
    // Every method is implemented: on these versions LocationListener has no
    // default methods.
    LocationListener listener =
        new LocationListener() {
          @Override
          public void onLocationChanged(@NonNull Location location) {
            Positions.deliver(request, location, WhereaboutsBridge.NO_FIX);
          }

          @Override
          public void onStatusChanged(String p, int status, Bundle extras) {}

          @Override
          public void onProviderEnabled(@NonNull String p) {}

          @Override
          public void onProviderDisabled(@NonNull String p) {
            if (provider.equals(p)) request.finish(WhereaboutsBridge.SERVICE_DISABLED, null, null);
          }
        };
    request.onEnd(() -> lm.removeUpdates(listener));
    lm.requestSingleUpdate(provider, listener, Looper.getMainLooper());
  }

  static void lastKnown(@NonNull Context context, @NonNull WhereaboutsBridge.Request request) {
    LocationManager lm = manager(context);
    Location best = null;
    if (lm != null) {
      for (String p : lm.getProviders(true)) {
        Location l;
        try {
          l = lm.getLastKnownLocation(p);
        } catch (SecurityException | IllegalArgumentException e) {
          continue; // For example GPS with approximate location only.
        }
        if (l != null
            && (best == null || l.getElapsedRealtimeNanos() > best.getElapsedRealtimeNanos())) {
          best = l;
        }
      }
    }
    Positions.deliver(request, best, WhereaboutsBridge.NONE);
  }

  /**
   * Watch updates from the platform {@code LocationManager}. A provider that
   * is turned off stays registered.
   */
  @NonNull
  static Watch.Updates watchUpdates(@NonNull Watch watch) {
    return new Watch.Updates() {
      @Nullable private LocationListener listener;
      @Nullable private LocationManager lm;
      @Nullable private String provider;

      @Override
      @SuppressWarnings("MissingPermission")
      public void request(@NonNull Watch.Config config) {
        LocationManager m = manager(watch.context);
        String p = m == null ? null : watchProvider(watch.context, m, config.accuracy);
        if (p == null) {
          // The device has no location provider at all.
          watch.end(WhereaboutsBridge.NO_PROVIDER, null);
          return;
        }
        // Every method is implemented: before Android 11 LocationListener
        // has no default methods.
        LocationListener l =
            new LocationListener() {
              @Override
              public void onLocationChanged(@NonNull Location location) {
                watch.position(location);
              }

              @Override
              public void onStatusChanged(String name, int status, Bundle extras) {}

              @Override
              public void onProviderEnabled(@NonNull String name) {}

              @Override
              public void onProviderDisabled(@NonNull String name) {
                // Only this provider went off: switch to one that is on.
                // Location services off as a whole is followed on the Dart
                // side.
                if (WhereaboutsBridge.serviceEnabled(watch.context)) watch.update(watch.config());
              }
            };
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
          requestS(m, p, config, l);
        } else {
          m.requestLocationUpdates(
              p, config.intervalMillis, (float) config.distanceFilter, l, Looper.getMainLooper());
        }
        lm = m;
        listener = l;
        provider = p;
      }

      @Override
      public void remove() {
        LocationManager m = lm;
        LocationListener l = listener;
        lm = null;
        listener = null;
        provider = null;
        if (m != null && l != null) m.removeUpdates(l);
      }

      @Override
      public boolean needsSignalTimer() {
        return true;
      }
    };
  }

  /**
   * The provider for a watch: the one {@link #provider} picks, or, while
   * every provider is off, the first one the device has, to wait on. Null if
   * the device has none.
   */
  @Nullable
  static String watchProvider(@NonNull Context context, @NonNull LocationManager lm, int accuracy) {
    String enabled = provider(context, lm, accuracy);
    if (enabled != null) return enabled;
    List<String> all = lm.getAllProviders();
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        && all.contains(LocationManager.FUSED_PROVIDER)) {
      return LocationManager.FUSED_PROVIDER;
    }
    boolean fine = WhereaboutsBridge.hasFinePermission(context);
    if (fine && all.contains(LocationManager.GPS_PROVIDER)) return LocationManager.GPS_PROVIDER;
    if (all.contains(LocationManager.NETWORK_PROVIDER)) return LocationManager.NETWORK_PROVIDER;
    return null;
  }

  @RequiresApi(Build.VERSION_CODES.S)
  @SuppressWarnings("MissingPermission")
  private static void requestS(
      @NonNull LocationManager lm,
      @NonNull String provider,
      @NonNull Watch.Config config,
      @NonNull LocationListener listener) {
    LocationRequest.Builder builder =
        new LocationRequest.Builder(config.intervalMillis)
            .setQuality(quality(config.accuracy))
            .setMinUpdateDistanceMeters((float) config.distanceFilter)
            .setMaxUpdateDelayMillis(config.maxUpdateDelayMillis);
    if (config.minUpdateIntervalMillis >= 0) {
      builder.setMinUpdateIntervalMillis(config.minUpdateIntervalMillis);
    }
    lm.requestLocationUpdates(provider, builder.build(), MAIN_EXECUTOR, listener);
  }

  @Nullable
  private static LocationManager manager(@NonNull Context context) {
    return (LocationManager) context.getSystemService(Context.LOCATION_SERVICE);
  }

  /**
   * The provider for {@code accuracy}: the fused provider from Android 12 if
   * the device has it, else GPS or network by accuracy and permission. Null if
   * none is enabled.
   */
  @Nullable
  static String provider(@NonNull Context context, @NonNull LocationManager lm, int accuracy) {
    List<String> candidates = new ArrayList<>();
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        && lm.hasProvider(LocationManager.FUSED_PROVIDER)) {
      candidates.add(LocationManager.FUSED_PROVIDER);
    }
    boolean fine = WhereaboutsBridge.hasFinePermission(context);
    if (accuracy >= 3 && fine) candidates.add(LocationManager.GPS_PROVIDER);
    candidates.add(LocationManager.NETWORK_PROVIDER);
    if (accuracy < 3 && fine) candidates.add(LocationManager.GPS_PROVIDER);
    for (String p : candidates) {
      try {
        if (lm.isProviderEnabled(p)) return p;
      } catch (IllegalArgumentException ignored) {
        // The device does not have this provider.
      }
    }
    return null;
  }

  @RequiresApi(Build.VERSION_CODES.S)
  static int quality(int accuracy) {
    switch (accuracy) {
      case 0:
      case 1:
        return LocationRequest.QUALITY_LOW_POWER;
      case 2:
        return LocationRequest.QUALITY_BALANCED_POWER_ACCURACY;
      default:
        return LocationRequest.QUALITY_HIGH_ACCURACY;
    }
  }
}
