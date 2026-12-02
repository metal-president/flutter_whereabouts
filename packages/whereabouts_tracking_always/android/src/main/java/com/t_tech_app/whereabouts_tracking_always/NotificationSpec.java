package com.t_tech_app.whereabouts_tracking_always;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.os.Build;
import android.service.notification.StatusBarNotification;
import android.util.Log;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.util.Objects;

/** The notification of the foreground service, as Dart describes it. */
final class NotificationSpec {
  private static final String TAG = "whereabouts_tracking_always";

  final int id;

  /** Whether the app already shows the notification (posted without a tag). */
  final boolean existing;

  @Nullable final String channelId;
  @Nullable final String channelName;
  @Nullable final String title;
  @Nullable final String text;
  @Nullable final String icon;

  NotificationSpec(
      int id,
      boolean existing,
      @Nullable String channelId,
      @Nullable String channelName,
      @Nullable String title,
      @Nullable String text,
      @Nullable String icon) {
    this.id = id;
    this.existing = existing;
    this.channelId = channelId;
    this.channelName = channelName;
    this.title = title;
    this.text = text;
    this.icon = icon;
  }

  /**
   * The notification to show, or null if it names an existing notification
   * that the app does not show.
   */
  @Nullable
  Notification build(@NonNull Context context) {
    NotificationManager manager =
        (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
    if (existing) return findShown(context, manager);
    String channel = channelId == null ? "whereabouts_tracking_always" : channelId;
    Notification.Builder builder;
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
      if (manager.getNotificationChannel(channel) == null) {
        // Low importance: no sound, which suits a notification that stays.
        manager.createNotificationChannel(
            new NotificationChannel(
                channel,
                channelName == null ? "Location" : channelName,
                NotificationManager.IMPORTANCE_LOW));
      }
      builder = new Notification.Builder(context, channel);
    } else {
      builder = legacyBuilder(context);
    }
    ApplicationInfo app = context.getApplicationInfo();
    PackageManager pm = context.getPackageManager();
    builder
        .setContentTitle(title != null ? title : pm.getApplicationLabel(app))
        .setSmallIcon(iconResource(context, app))
        .setOngoing(true)
        .setShowWhen(false)
        .setCategory(Notification.CATEGORY_SERVICE);
    if (text != null) builder.setContentText(text);
    Intent launch = pm.getLaunchIntentForPackage(context.getPackageName());
    if (launch != null) {
      // Tapping the notification opens the app.
      // Its own request code, so that no PendingIntent of the app is replaced.
      builder.setContentIntent(
          PendingIntent.getActivity(context, id, launch, PendingIntent.FLAG_IMMUTABLE));
    }
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      // Shown right away instead of up to 10 seconds later.
      builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE);
    }
    return builder.build();
  }

  @SuppressWarnings("deprecation")
  private static Notification.Builder legacyBuilder(Context context) {
    return new Notification.Builder(context).setPriority(Notification.PRIORITY_LOW);
  }

  /** The notification with this id that the app shows without a tag. */
  @Nullable
  private Notification findShown(Context context, NotificationManager manager) {
    for (StatusBarNotification shown : manager.getActiveNotifications()) {
      if (shown.getId() == id
          && shown.getTag() == null
          && context.getPackageName().equals(shown.getPackageName())) {
        return shown.getNotification();
      }
    }
    return null;
  }

  /** The drawable named by {@link #icon}, else the app's icon. */
  private int iconResource(Context context, ApplicationInfo app) {
    if (icon != null) {
      int id = resource(context, icon, "drawable");
      if (id == 0) id = resource(context, icon, "mipmap");
      if (id != 0) return id;
      Log.w(TAG, "No drawable named \"" + icon + "\"; using the app's icon.");
    }
    return app.icon != 0 ? app.icon : android.R.drawable.ic_menu_mylocation;
  }

  @SuppressWarnings("DiscouragedApi")
  private static int resource(Context context, String name, String type) {
    // The name comes from Dart, so it cannot be a compile-time R reference.
    return context.getResources().getIdentifier(name, type, context.getPackageName());
  }

  @Override
  public boolean equals(Object o) {
    if (!(o instanceof NotificationSpec)) return false;
    NotificationSpec other = (NotificationSpec) o;
    return id == other.id
        && existing == other.existing
        && Objects.equals(channelId, other.channelId)
        && Objects.equals(channelName, other.channelName)
        && Objects.equals(title, other.title)
        && Objects.equals(text, other.text)
        && Objects.equals(icon, other.icon);
  }

  @Override
  public int hashCode() {
    return Objects.hash(id, existing, channelId, channelName, title, text, icon);
  }
}
