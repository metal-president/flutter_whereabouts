package com.t_tech_app.whereabouts_tracking_always;

import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

/**
 * Registration entry point required by Flutter. Dart calls {@link
 * WhereaboutsTrackingAlwaysBridge} through JNI, not a platform channel; the plugin
 * hands it the application context and ends an engine's sessions when the
 * engine goes away.
 */
public final class WhereaboutsTrackingAlwaysPlugin implements FlutterPlugin {
  /** Set while the package starts its own background engine. */
  static boolean headlessStarting;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    WhereaboutsTrackingAlwaysBridge.context = binding.getApplicationContext();
    // An app start: tracking after the app has ended that the system did not
    // restart goes on now.
    if (!headlessStarting) WhereaboutsTrackingAlwaysBridge.onAppStart();
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    // Only this engine's sessions end; other engines' go on. After the last
    // one, the tracking goes on after the app has ended.
    WhereaboutsTrackingAlwaysBridge.onEngineGone(binding.getEngineId());
  }
}
