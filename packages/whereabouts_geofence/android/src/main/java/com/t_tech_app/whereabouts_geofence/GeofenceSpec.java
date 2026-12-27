package com.t_tech_app.whereabouts_geofence;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import org.json.JSONException;
import org.json.JSONObject;

/** A geofence as stored and as exchanged with Dart. */
final class GeofenceSpec {
  final String id;
  final double latitude;
  final double longitude;
  final double radius;
  final boolean enter;
  final boolean exit;
  final boolean initialTrigger;

  /** The dwell time in milliseconds, or -1 for no dwell events. */
  final long dwellMillis;

  /** Whether an exit is checked with a precise position before it is reported. */
  final boolean checkExit;

  /** How far outside the border a position must be to count as outside, in meters. */
  final double checkMargin;

  /** How long a precise position is waited for, in milliseconds. */
  final long checkTimeoutMillis;

  /** Whether an exit is reported when no position comes. */
  final boolean reportIfUnknown;

  GeofenceSpec(
      @NonNull String id,
      double latitude,
      double longitude,
      double radius,
      boolean enter,
      boolean exit,
      boolean initialTrigger,
      long dwellMillis,
      boolean checkExit,
      double checkMargin,
      long checkTimeoutMillis,
      boolean reportIfUnknown) {
    this.id = id;
    this.latitude = latitude;
    this.longitude = longitude;
    this.radius = radius;
    this.enter = enter;
    this.exit = exit;
    this.initialTrigger = initialTrigger;
    this.dwellMillis = dwellMillis;
    this.checkExit = checkExit;
    this.checkMargin = checkMargin;
    this.checkTimeoutMillis = checkTimeoutMillis;
    this.reportIfUnknown = reportIfUnknown;
  }

  /** Whether {@code other} has the same content: every field is equal. */
  boolean sameAs(@NonNull GeofenceSpec other) {
    return id.equals(other.id)
        && latitude == other.latitude
        && longitude == other.longitude
        && radius == other.radius
        && enter == other.enter
        && exit == other.exit
        && initialTrigger == other.initialTrigger
        && dwellMillis == other.dwellMillis
        && checkExit == other.checkExit
        && checkMargin == other.checkMargin
        && checkTimeoutMillis == other.checkTimeoutMillis
        && reportIfUnknown == other.reportIfUnknown;
  }

  /** Whether {@code other} has the same center and radius. */
  boolean hasRegionOf(@NonNull GeofenceSpec other) {
    return latitude == other.latitude && longitude == other.longitude && radius == other.radius;
  }

  /** Whether events of {@code transition} ({@code enter}, ...) are wanted. */
  boolean reports(@NonNull String transition) {
    return switch (transition) {
      case "enter" -> enter;
      case "exit" -> exit;
      case "dwell" -> dwellMillis > 0;
      default -> false;
    };
  }

  /** The spec in {@code o}, or null when it is not valid. */
  @Nullable
  static GeofenceSpec parse(@NonNull JSONObject o) {
    String id = o.optString("id", "");
    double latitude = o.optDouble("latitude", Double.NaN);
    double longitude = o.optDouble("longitude", Double.NaN);
    double radius = o.optDouble("radius", Double.NaN);
    if (id.isEmpty() || id.length() > 100 || id.startsWith(Rotation.RESERVED_PREFIX)) return null;
    if (!(latitude >= -90 && latitude <= 90) || !(longitude >= -180 && longitude <= 180)) {
      return null;
    }
    if (!(radius > 0) || Double.isInfinite(radius)) return null;
    boolean enter = o.optBoolean("enter");
    boolean exit = o.optBoolean("exit");
    long dwell = o.optLong("dwellMillis", -1);
    // A geofence reports at least one transition. 0.1.0 stored a dwell time
    // under a millisecond as none (-1); it was a dwell time. (Dart sends
    // every geofence with at least one transition.)
    if (!enter && !exit && dwell <= 0) dwell = 1;
    JSONObject check = o.optJSONObject("exitCheck");
    double margin = check == null ? 0 : check.optDouble("margin", 0);
    long timeout = check == null ? 20_000 : check.optLong("timeoutMillis", 20_000);
    return new GeofenceSpec(
        id,
        latitude,
        longitude,
        radius,
        enter,
        exit,
        o.optBoolean("initialTrigger"),
        dwell > 0 ? dwell : -1,
        check != null,
        Double.isNaN(margin) ? 0 : Math.min(Math.max(margin, 0), 1000),
        Math.min(Math.max(timeout, 5_000), 25_000),
        check == null || check.optBoolean("reportIfUnknown", true));
  }

  @NonNull
  JSONObject toJson() throws JSONException {
    return new JSONObject()
        .put("id", id)
        .put("latitude", latitude)
        .put("longitude", longitude)
        .put("radius", radius)
        .put("enter", enter)
        .put("exit", exit)
        .put("initialTrigger", initialTrigger)
        .put("dwellMillis", dwellMillis)
        .put(
            "exitCheck",
            checkExit
                ? new JSONObject()
                    .put("margin", checkMargin)
                    .put("timeoutMillis", checkTimeoutMillis)
                    .put("reportIfUnknown", reportIfUnknown)
                : JSONObject.NULL);
  }
}
