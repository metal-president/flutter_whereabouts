package com.t_tech_app.whereabouts;

import android.content.Context;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.location.CurrentLocationRequest;
import com.google.android.gms.location.FusedLocationProviderClient;
import com.google.android.gms.location.LocationAvailability;
import com.google.android.gms.location.LocationCallback;
import com.google.android.gms.location.LocationRequest;
import com.google.android.gms.location.LocationResult;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;
import com.google.android.gms.tasks.CancellationTokenSource;
import com.google.android.gms.tasks.Task;

/**
 * The location backend built on Google Play services. Compiled when the
 * Gradle property {@code whereabouts.useGms} is {@code true} (the default).
 * On devices without Play services it uses {@link PlatformLocation}. Called
 * on the main thread.
 */
final class LocationBackend {
  static final boolean USES_GMS = true;

  /** How long after its own duration a request may take before it is ended. */
  private static final long GRACE_MILLIS = 2000;

  private LocationBackend() {}

  static void current(
      @NonNull Context context,
      int accuracy,
      long timeoutMillis,
      long maxAgeMillis,
      @NonNull WhereaboutsBridge.Request request) {
    int status = playServicesStatus(context);
    if (usesPlatformInstead(status)) {
      PlatformLocation.current(context, accuracy, timeoutMillis, maxAgeMillis, request);
      return;
    }
    if (!available(status, request)) return;
    CancellationTokenSource cancel = new CancellationTokenSource();
    request.onEnd(cancel::cancel);
    // getCurrentLocation ends with null after durationMillis; this is the
    // backstop if Play services never answers.
    Runnable timeout = () -> request.finish(WhereaboutsBridge.NO_FIX, null, null);
    WhereaboutsBridge.MAIN.postDelayed(timeout, timeoutMillis + GRACE_MILLIS);
    request.onEnd(() -> WhereaboutsBridge.MAIN.removeCallbacks(timeout));
    CurrentLocationRequest currentRequest =
        new CurrentLocationRequest.Builder()
            .setPriority(priority(accuracy))
            .setDurationMillis(Math.max(timeoutMillis, 1))
            .setMaxUpdateAgeMillis(maxAgeMillis)
            .build();
    try {
      Task<android.location.Location> task =
          client(context).getCurrentLocation(currentRequest, cancel.getToken());
      task.addOnCompleteListener(
          t -> {
            if (t.isSuccessful()) {
              Positions.deliver(request, t.getResult(), WhereaboutsBridge.NO_FIX);
            } else if (t.isCanceled()) {
              request.finish(WhereaboutsBridge.NO_FIX, null, null);
            } else {
              fail(request, t.getException());
            }
          });
    } catch (SecurityException e) {
      request.finish(WhereaboutsBridge.PERMISSION_MISSING, null, null);
    } catch (RuntimeException e) {
      fail(request, e);
    }
  }

  static void lastKnown(@NonNull Context context, @NonNull WhereaboutsBridge.Request request) {
    int status = playServicesStatus(context);
    if (usesPlatformInstead(status)) {
      PlatformLocation.lastKnown(context, request);
      return;
    }
    if (!available(status, request)) return;
    try {
      client(context)
          .getLastLocation()
          .addOnCompleteListener(
              t -> {
                if (t.isSuccessful()) {
                  Positions.deliver(request, t.getResult(), WhereaboutsBridge.NONE);
                } else {
                  fail(request, t.getException());
                }
              });
    } catch (SecurityException e) {
      request.finish(WhereaboutsBridge.PERMISSION_MISSING, null, null);
    } catch (RuntimeException e) {
      fail(request, e);
    }
  }

  /** How often a watch paused for Play services checks whether it is back. */
  static final long PLAY_SERVICES_RETRY_MILLIS = 10_000;

  /**
   * Watch updates from Play services, or from the platform on devices without
   * Play services. While Play services cannot be used (updating, disabled,
   * disconnected, ...) the watch is paused (code 21) and resumes (code 22)
   * once it can.
   */
  @Nullable
  static Watch.Updates watchUpdates(@NonNull Context context, @NonNull Watch watch) {
    if (usesPlatformInstead(playServicesStatus(context))) {
      return PlatformLocation.watchUpdates(watch);
    }
    return new GmsWatchUpdates(context, watch);
  }

  /** Watch updates from the fused location provider of Play services. */
  private static final class GmsWatchUpdates implements Watch.Updates {
    private final Context context;
    private final Watch watch;
    private final FusedLocationProviderClient client;
    private final AvailabilitySignal signal;
    @Nullable private Watch.Config config;
    private boolean registered;

    private final Runnable retry =
        new Runnable() {
          @Override
          public void run() {
            Watch.Config c = config;
            if (c != null) register(c);
          }
        };

    private final LocationCallback callback =
        new LocationCallback() {
          @Override
          public void onLocationResult(@NonNull LocationResult result) {
            signal.position();
            for (android.location.Location l : result.getLocations()) watch.position(l);
          }

          @Override
          public void onLocationAvailability(@NonNull LocationAvailability availability) {
            // Location services off is followed on the Dart side, which also
            // drops the lost signal then.
            if (availability.isLocationAvailable()) {
              signal.available();
            } else {
              signal.unavailable();
            }
          }
        };

    GmsWatchUpdates(@NonNull Context context, @NonNull Watch watch) {
      this.context = context;
      this.watch = watch;
      this.client = client(context);
      this.signal = new AvailabilitySignal(watch::lostSignal);
    }

    @Override
    public void request(@NonNull Watch.Config config) {
      this.config = config;
      register(config);
    }

    @SuppressWarnings("MissingPermission")
    private void register(@NonNull Watch.Config config) {
      WhereaboutsBridge.MAIN.removeCallbacks(retry);
      if (playServicesStatus(context) != ConnectionResult.SUCCESS) {
        pause();
        return;
      }
      LocationRequest.Builder builder =
          new LocationRequest.Builder(priority(config.accuracy), config.intervalMillis)
              .setMinUpdateDistanceMeters((float) config.distanceFilter)
              .setMaxUpdateDelayMillis(config.maxUpdateDelayMillis);
      if (config.minUpdateIntervalMillis >= 0) {
        builder.setMinUpdateIntervalMillis(config.minUpdateIntervalMillis);
      }
      registered = true;
      signal.started(config.intervalMillis);
      try {
        client
            .requestLocationUpdates(builder.build(), WhereaboutsBridge.MAIN::post, callback)
            .addOnSuccessListener(ignored -> watch.resumedBySystem())
            .addOnFailureListener(this::failed);
      } catch (RuntimeException e) {
        // Thrown at once rather than through the task, for example from the
        // retry timer: end the watch instead of the app.
        failed(e);
      }
    }

    private void failed(@NonNull Exception e) {
      if (e instanceof SecurityException) {
        watch.end(WhereaboutsBridge.PERMISSION_MISSING, null);
      } else if (e instanceof ApiException) {
        // Disconnected, updating and the like: wait for it.
        unregister();
        pause();
      } else {
        watch.end(WhereaboutsBridge.ERROR, e.toString());
      }
    }

    /** Pauses the watch until Play services can be used again. */
    private void pause() {
      watch.pausedBySystem();
      WhereaboutsBridge.MAIN.removeCallbacks(retry);
      WhereaboutsBridge.MAIN.postDelayed(retry, PLAY_SERVICES_RETRY_MILLIS);
    }

    private void unregister() {
      signal.cancel();
      if (registered) {
        registered = false;
        client.removeLocationUpdates(callback);
      }
    }

    @Override
    public void remove() {
      config = null;
      WhereaboutsBridge.MAIN.removeCallbacks(retry);
      unregister();
    }

    @Override
    public boolean needsSignalTimer() {
      return false;
    }
  }

  private static int playServicesStatus(@NonNull Context context) {
    return GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context);
  }

  /**
   * Whether the device has no usable Play services at all (not installed, or
   * not genuine), so the platform {@code LocationManager} is used instead.
   * Other problems, such as an update in progress or an outdated version,
   * can be solved on the device and end the request with code 7.
   */
  static boolean usesPlatformInstead(int status) {
    return status == ConnectionResult.SERVICE_MISSING
        || status == ConnectionResult.SERVICE_INVALID;
  }

  /** Ends the request with code 7 unless Play services can be used. */
  private static boolean available(int status, @NonNull WhereaboutsBridge.Request request) {
    if (status == ConnectionResult.SUCCESS) return true;
    request.finish(
        WhereaboutsBridge.PLAY_SERVICES_UNAVAILABLE,
        null,
        "Google Play services: " + GoogleApiAvailability.getInstance().getErrorString(status));
    return false;
  }

  private static void fail(@NonNull WhereaboutsBridge.Request request, @Nullable Exception e) {
    if (e instanceof SecurityException) {
      request.finish(WhereaboutsBridge.PERMISSION_MISSING, null, null);
    } else if (e instanceof ApiException) {
      // Disconnected, updating, missing API and the like.
      request.finish(
          WhereaboutsBridge.PLAY_SERVICES_UNAVAILABLE,
          null,
          "Google Play services: " + e.getMessage());
    } else {
      request.finish(WhereaboutsBridge.ERROR, null, e == null ? "Unknown error." : e.toString());
    }
  }

  private static FusedLocationProviderClient client(@NonNull Context context) {
    return LocationServices.getFusedLocationProviderClient(context);
  }

  static int priority(int accuracy) {
    switch (accuracy) {
      case 0:
      case 1:
        return Priority.PRIORITY_LOW_POWER;
      case 2:
        return Priority.PRIORITY_BALANCED_POWER_ACCURACY;
      default:
        return Priority.PRIORITY_HIGH_ACCURACY;
    }
  }
}
