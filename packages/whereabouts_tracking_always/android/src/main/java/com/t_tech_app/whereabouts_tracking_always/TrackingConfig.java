package com.t_tech_app.whereabouts_tracking_always;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * The settings of a session, stored for the tracking after the app
 * has ended: the position settings and the notification.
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
    this.accuracy = accuracy;
    this.distanceFilter = distanceFilter;
    this.intervalMillis = intervalMillis;
    this.minIntervalMillis = minIntervalMillis;
    this.maxDelayMillis = maxDelayMillis;
    this.notification = notification;
    this.persistPending = persistPending;
    this.stopOnTaskRemoved = stopOnTaskRemoved;
  }

  TrackingConfig withPosition(
      int accuracy,
      double distanceFilter,
      long intervalMillis,
      long minIntervalMillis,
      long maxDelayMillis) {
    return new TrackingConfig(
        accuracy,
        distanceFilter,
        intervalMillis,
        minIntervalMillis,
        maxDelayMillis,
        notification,
        persistPending,
        stopOnTaskRemoved);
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
        stop);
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
        stopOnTaskRemoved);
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
      return new TrackingConfig(
          o.getInt("accuracy"),
          o.getDouble("distanceFilter"),
          o.getLong("interval"),
          o.getLong("minInterval"),
          o.getLong("maxDelay"),
          spec,
          o.optBoolean("persist", false),
          o.optBoolean("stopOnTaskRemoved", true));
    } catch (JSONException e) {
      return null;
    }
  }

  @Nullable
  private static String optString(JSONObject o, String key) {
    return o.isNull(key) ? null : o.optString(key, null);
  }
}
