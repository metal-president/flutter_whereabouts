package com.t_tech_app.whereabouts;

import android.location.Location;
import android.os.Build;
import androidx.annotation.NonNull;

/** Encodes a {@link Location} for {@link WhereaboutsBridge.ResultListener}. */
final class Positions {
  private Positions() {}

  /** Flag bit: the position comes from a mock provider. */
  static final int MOCKED = 2;

  /**
   * The values, NaN when unknown: latitude, longitude, horizontal accuracy,
   * time (milliseconds since 1970, UTC), ellipsoidal altitude, its accuracy,
   * altitude above mean sea level, its accuracy, speed, speed accuracy,
   * bearing, bearing accuracy, flags ({@link #MOCKED}), floor (always NaN).
   */
  @NonNull
  static double[] encode(@NonNull Location l) {
    double nan = Double.NaN;
    int sdk = Build.VERSION.SDK_INT;
    double verticalAccuracy = nan;
    double speedAccuracy = nan;
    double bearingAccuracy = nan;
    if (sdk >= Build.VERSION_CODES.O) {
      if (l.hasVerticalAccuracy()) verticalAccuracy = l.getVerticalAccuracyMeters();
      if (l.hasSpeedAccuracy()) speedAccuracy = l.getSpeedAccuracyMetersPerSecond();
      if (l.hasBearingAccuracy()) bearingAccuracy = l.getBearingAccuracyDegrees();
    }
    double msl = nan;
    double mslAccuracy = nan;
    if (sdk >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
      if (l.hasMslAltitude()) msl = l.getMslAltitudeMeters();
      if (l.hasMslAltitudeAccuracy()) mslAccuracy = l.getMslAltitudeAccuracyMeters();
    }
    return new double[] {
      l.getLatitude(),
      l.getLongitude(),
      l.hasAccuracy() ? l.getAccuracy() : nan,
      l.getTime(),
      l.hasAltitude() ? l.getAltitude() : nan,
      verticalAccuracy,
      msl,
      mslAccuracy,
      l.hasSpeed() ? l.getSpeed() : nan,
      speedAccuracy,
      l.hasBearing() ? l.getBearing() : nan,
      bearingAccuracy,
      isMock(l) ? MOCKED : 0,
      nan,
    };
  }

  @SuppressWarnings("deprecation")
  private static boolean isMock(@NonNull Location l) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) return l.isMock();
    return l.isFromMockProvider();
  }

  /** Sends {@code location} to {@code request}, or code 6 if null. */
  static void deliver(@NonNull WhereaboutsBridge.Request request, Location location, int ifNull) {
    if (location == null) {
      request.finish(ifNull, null, null);
    } else {
      request.finish(WhereaboutsBridge.POSITION, encode(location), location.getProvider());
    }
  }
}
