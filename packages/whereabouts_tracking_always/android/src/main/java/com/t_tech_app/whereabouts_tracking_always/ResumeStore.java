package com.t_tech_app.whereabouts_tracking_always;

import android.content.Context;
import android.content.SharedPreferences;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

/**
 * What is kept on the device for the tracking after the app has ended: the
 * settings of the newest session (none when no session runs) and
 * the Dart callback handles. A shared preferences file.
 */
final class ResumeStore {
  static final String NAME = "whereabouts_tracking_always";

  private ResumeStore() {}

  private static SharedPreferences prefs(Context c) {
    return c.getSharedPreferences(NAME, Context.MODE_PRIVATE);
  }

  @Nullable
  static TrackingConfig active(@NonNull Context c) {
    return TrackingConfig.fromJson(prefs(c).getString("active", null));
  }

  static void setActive(@NonNull Context c, @Nullable TrackingConfig config) {
    SharedPreferences.Editor editor = prefs(c).edit();
    if (config == null) {
      editor.remove("active");
    } else {
      editor.putString("active", config.toJson());
      // A new watch: the previous end is no longer news.
      editor.remove("lastEnd").remove("lastEndTime");
    }
    editor.apply();
  }

  /**
   * Records that the tracking ended for {@code reason} ({@code
   * stopped}, {@code taskRemoved}, {@code permissionMissing}, {@code failed})
   * and forgets its settings.
   */
  static void recordEnd(@NonNull Context c, @NonNull String reason) {
    prefs(c)
        .edit()
        .remove("active")
        .putString("lastEnd", reason)
        .putLong("lastEndTime", System.currentTimeMillis())
        .apply();
  }

  /**
   * Records that the tracking could not go on now, for {@code reason}, keeping
   * its settings for the next try (the next app start or system restart).
   */
  static void recordFailure(@NonNull Context c, @NonNull String reason) {
    prefs(c)
        .edit()
        .putString("lastEnd", reason)
        .putLong("lastEndTime", System.currentTimeMillis())
        .apply();
  }

  /** Why and when the tracking last ended, as JSON, or null. */
  @Nullable
  static String lastEnd(@NonNull Context c) {
    SharedPreferences p = prefs(c);
    String reason = p.getString("lastEnd", null);
    if (reason == null) return null;
    try {
      return new org.json.JSONObject()
          .put("reason", reason)
          .put("time", p.getLong("lastEndTime", 0))
          .toString();
    } catch (org.json.JSONException e) {
      return null;
    }
  }

  static long dispatcher(@NonNull Context c) {
    return prefs(c).getLong("dispatcher", 0);
  }

  static long handler(@NonNull Context c) {
    return prefs(c).getLong("handler", 0);
  }

  static void setHandles(@NonNull Context c, long dispatcher, long handler) {
    prefs(c).edit().putLong("dispatcher", dispatcher).putLong("handler", handler).apply();
  }
}
