package com.t_tech_app.whereabouts_tracking_always;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * Resumes the tracking after the app has ended when the device has restarted
 * or the app has been updated, which end it.
 */
public final class BootReceiver extends BroadcastReceiver {
  @Override
  public void onReceive(Context context, Intent intent) {
    String action = intent.getAction();
    if (Intent.ACTION_BOOT_COMPLETED.equals(action)
        || Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)) {
      WhereaboutsTrackingAlwaysBridge.resumeAfterRestart(context.getApplicationContext());
    }
  }
}
