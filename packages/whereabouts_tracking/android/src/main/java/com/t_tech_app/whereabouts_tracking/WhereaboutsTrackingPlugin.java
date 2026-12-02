package com.t_tech_app.whereabouts_tracking;

import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

/**
 * Registration entry point required by Flutter. Dart calls {@link
 * WhereaboutsTrackingBridge} through JNI, not a platform channel; the plugin
 * hands it the application context and ends an engine's sessions when the
 * engine goes away.
 */
public final class WhereaboutsTrackingPlugin implements FlutterPlugin {
  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    WhereaboutsTrackingBridge.context = binding.getApplicationContext();
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    // Only this engine's sessions end; other engines' go on. The service stops
    // with the last session.
    WhereaboutsTrackingBridge.onEngineGone(binding.getEngineId());
  }
}
