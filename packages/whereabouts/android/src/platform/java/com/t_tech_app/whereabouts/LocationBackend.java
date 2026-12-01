package com.t_tech_app.whereabouts;

import android.content.Context;
import androidx.annotation.NonNull;

/**
 * The location backend without Google Play services: the platform {@code
 * LocationManager}. Compiled when the Gradle property {@code
 * whereabouts.useGms} is {@code false}. Called on the main thread.
 */
final class LocationBackend {
  static final boolean USES_GMS = false;

  private LocationBackend() {}

  static void current(
      @NonNull Context context,
      int accuracy,
      long timeoutMillis,
      long maxAgeMillis,
      @NonNull WhereaboutsBridge.Request request) {
    PlatformLocation.current(context, accuracy, timeoutMillis, maxAgeMillis, request);
  }

  static void lastKnown(@NonNull Context context, @NonNull WhereaboutsBridge.Request request) {
    PlatformLocation.lastKnown(context, request);
  }

  @NonNull
  static Watch.Updates watchUpdates(@NonNull Context context, @NonNull Watch watch) {
    return PlatformLocation.watchUpdates(watch);
  }
}
