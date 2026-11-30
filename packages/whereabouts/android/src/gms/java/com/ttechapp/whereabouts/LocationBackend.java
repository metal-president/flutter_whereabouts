package com.ttechapp.whereabouts;

import android.content.Context;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.location.CurrentLocationRequest;
import com.google.android.gms.location.FusedLocationProviderClient;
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
