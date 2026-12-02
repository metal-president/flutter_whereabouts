package com.t_tech_app.whereabouts_tracking_always;

import android.app.Notification;
import android.app.Service;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;
import androidx.annotation.Nullable;

/**
 * The location foreground service that keeps the app running while background
 * watches run, and runs the tracking after the app has ended. {@link
 * WhereaboutsTrackingAlwaysBridge} decides when it is promoted, which notification
 * it shows and when it stops.
 */
public final class TrackingAlwaysService extends Service {
  /** Set by {@link #finish}: the bridge stopped the service. */
  private boolean finishing;

  @Override
  public int onStartCommand(@Nullable Intent intent, int flags, int startId) {
    WhereaboutsTrackingAlwaysBridge.onServiceStarted(this);
    // Restarted after the system ends the process only for the tracking after
    // the app has ended (resume); otherwise nothing in Dart would receive the
    // positions.
    return WhereaboutsTrackingAlwaysBridge.shouldRestart(this) ? START_STICKY : START_NOT_STICKY;
  }

  @Nullable
  @Override
  public IBinder onBind(Intent intent) {
    return null;
  }

  @Override
  public void onTaskRemoved(Intent rootIntent) {
    WhereaboutsTrackingAlwaysBridge.onTaskRemoved(this);
  }

  @Override
  public void onDestroy() {
    WhereaboutsTrackingAlwaysBridge.onServiceDestroyed(this, finishing);
    super.onDestroy();
  }

  /**
   * Makes the service a location foreground service showing {@code
   * notification}, or shows another notification.
   *
   * @throws RuntimeException {@code ForegroundServiceStartNotAllowedException}
   *     (Android 12+, the app is in the background), {@code SecurityException}
   *     (no location permission), or another failure.
   */
  void promote(int id, Notification notification) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      startForeground(id, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION);
    } else {
      startForeground(id, notification);
    }
  }

  /** Removes the notification and stops the service. */
  void finish() {
    finishing = true;
    stopForeground(STOP_FOREGROUND_REMOVE);
    stopSelf();
  }
}
