package com.t_tech_app.whereabouts_tracking_always;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * The settings of a session, stored for the tracking after the app
 * has ended: the position settings, the position filter and the
 * notification.
 */
final class TrackingConfig {
  /** 0 lowest, 1 low, 2 balanced, 3 high, 4 best. */
  final int accuracy;

  final double distanceFilter;
  final long intervalMillis;

  /** -1 for the default. */
  final long minIntervalMillis;

  final long maxDelayMillis;
  final NotificationSpec notification;

  /** Whether positions waiting for the handler are kept on the device. */
  final boolean persistPending;

  /** Whether removing the app from the recent apps screen ends it. */
  final boolean stopOnTaskRemoved;

  /**
   * The position filter, which Dart applies to the positions of the tracking
   * after the app has ended: meters, microseconds and meters per second, 0 or
   * less for no limit.
   */
  final double maxAccuracy;

  final long maxAgeMicros;
  final double maxSpeed;

  TrackingConfig(
      int accuracy,
      double distanceFilter,
      long intervalMillis,
      long minIntervalMillis,
      long maxDelayMillis,
      @NonNull NotificationSpec notification,
      boolean persistPending) {
    this(
        accuracy,
        distanceFilter,
        intervalMillis,
        minIntervalMillis,
        maxDelayMillis,
        notification,
        persistPending,
        true);
  }

  TrackingConfig(
      int accuracy,
      double distanceFilter,
      long intervalMillis,
      long minIntervalMillis,
      long maxDelayMillis,
      @NonNull NotificationSpec notification,
      boolean persistPending,
      boolean stopOnTaskRemoved) {
    this(
        accuracy,
        distanceFilter,
        intervalMillis,
        minIntervalMillis,
        maxDelayMillis,
        notification,
        persistPending,
        stopOnTaskRemoved,
        0,
        0,
        0);
  }

  TrackingConfig(
      int accuracy,
      double distanceFilter,
      long intervalMillis,
      long minIntervalMillis,
      long maxDelayMillis,
      @NonNull NotificationSpec notification,
      boolean persistPending,
      boolean stopOnTaskRemoved,
      double maxAccuracy,
      long maxAgeMicros,
      double maxSpeed) {
    this.accuracy = accuracy;
    this.distanceFilter = distanceFilter;
    this.intervalMillis = intervalMillis;
    this.minIntervalMillis = minIntervalMillis;
    this.maxDelayMillis = maxDelayMillis;
    this.notification = notification;
    this.persistPending = persistPending;
    this.stopOnTaskRemoved = stopOnTaskRemoved;
    this.maxAccuracy = maxAccuracy;
    this.maxAgeMicros = maxAgeMicros;
    this.maxSpeed = maxSpeed;
  }

  TrackingConfig withPosition(
      int accuracy,
      double distanceFilter,
      long intervalMillis,
      long minIntervalMillis,
      long maxDelayMillis,
      double maxAccuracy,
      long maxAgeMicros,
      double maxSpeed) {
    return new TrackingConfig(
        accuracy,
        distanceFilter,
        intervalMillis,
        minIntervalMillis,
        maxDelayMillis,
        notification,
        persistPending,
        stopOnTaskRemoved,
        maxAccuracy,
        maxAgeMicros,
        maxSpeed);
  }

  TrackingConfig withStopOnTaskRemoved(boolean stop) {
    return new TrackingConfig(
        accuracy,
        distanceFilter,
        intervalMillis,
        minIntervalMillis,
        maxDelayMillis,
        notification,
        persistPending,
        stop,
        maxAccuracy,
        maxAgeMicros,
        maxSpeed);
  }

  TrackingConfig withNotification(@NonNull NotificationSpec spec) {
    return new TrackingConfig(
        accuracy,
        distanceFilter,
        intervalMillis,
        minIntervalMillis,
        maxDelayMillis,
        spec,
        persistPending,
        stopOnTaskRemoved,
        maxAccuracy,
        maxAgeMicros,
        maxSpeed);
  }

  /**
   * The position filter as the {@code filter} of a Dart event ({@code
   * maxAccuracy}, {@code maxAge} in microseconds, {@code maxSpeed}, each only
   * when set), or null when it filters nothing.
   */
  @Nullable
  JSONObject filterJson() {
    if (maxAccuracy <= 0 && maxAgeMicros <= 0 && maxSpeed <= 0) return null;
    try {
      JSONObject o = new JSONObject();
      if (maxAccuracy > 0) o.put("maxAccuracy", maxAccuracy);
      if (maxAgeMicros > 0) o.put("maxAge", maxAgeMicros);
      if (maxSpeed > 0) o.put("maxSpeed", maxSpeed);
      return o;
    } catch (JSONException e) {
      throw new IllegalStateException(e);
    }
  }

  String toJson() {
    try {
      JSONObject n = new JSONObject();
      n.put("id", notification.id);
      n.put("existing", notification.existing);
      n.putOpt("channelId", notification.channelId);
      n.putOpt("channelName", notification.channelName);
      n.putOpt("title", notification.title);
      n.putOpt("text", notification.text);
      n.putOpt("icon", notification.icon);
      return new JSONObject()
          .put("accuracy", accuracy)
          .put("distanceFilter", distanceFilter)
          .put("interval", intervalMillis)
          .put("minInterval", minIntervalMillis)
          .put("maxDelay", maxDelayMillis)
          .put("persist", persistPending)
          .put("stopOnTaskRemoved", stopOnTaskRemoved)
          .put("maxAccuracy", maxAccuracy)
          .put("maxAge", maxAgeMicros)
          .put("maxSpeed", maxSpeed)
          .put("notification", n)
          .toString();
    } catch (JSONException e) {
      throw new IllegalStateException(e);
    }
  }

  @Nullable
  static TrackingConfig fromJson(@Nullable String json) {
    if (json == null) return null;
    try {
      JSONObject o = new JSONObject(json);
      JSONObject n = o.getJSONObject("notification");
      NotificationSpec spec =
          new NotificationSpec(
              n.getInt("id"),
              n.getBoolean("existing"),
              optString(n, "channelId"),
              optString(n, "channelName"),
              optString(n, "title"),
              optString(n, "text"),
              optString(n, "icon"));
      // Settings stored by 0.1.0 have no filter.
      return new TrackingConfig(
          o.getInt("accuracy"),
          o.getDouble("distanceFilter"),
          o.getLong("interval"),
          o.getLong("minInterval"),
          o.getLong("maxDelay"),
          spec,
          o.optBoolean("persist", false),
          o.optBoolean("stopOnTaskRemoved", true),
          o.optDouble("maxAccuracy", 0),
          o.optLong("maxAge", 0),
          o.optDouble("maxSpeed", 0));
    } catch (JSONException e) {
      return null;
    }
  }

  @Nullable
  private static String optString(JSONObject o, String key) {
    return o.isNull(key) ? null : o.optString(key, null);
  }
}
