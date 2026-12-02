package com.t_tech_app.whereabouts_tracking_always;

import android.content.Context;
import android.location.Location;
import androidx.annotation.NonNull;

/** Location updates for the tracking after the app has ended: the platform only. */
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
   * The updates. {@code failed} is for Google Play services, which this
   * build does not use: {@code start} tells whether they started.
   */
  static Updates create(
      @NonNull Context context, @NonNull Receiver receiver, @NonNull Runnable failed) {
    return new PlatformSource(context, receiver);
  }
}
