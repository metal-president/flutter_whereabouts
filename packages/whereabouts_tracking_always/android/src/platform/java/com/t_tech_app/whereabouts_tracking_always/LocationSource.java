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
    void start(@NonNull TrackingConfig config);

    void stop();
  }

  static Updates create(@NonNull Context context, @NonNull Receiver receiver) {
    return new PlatformSource(context, receiver);
  }
}
