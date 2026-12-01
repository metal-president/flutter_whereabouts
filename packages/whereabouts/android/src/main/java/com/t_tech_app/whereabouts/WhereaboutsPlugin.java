package com.t_tech_app.whereabouts;

import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

/**
 * Registration entry point required by Flutter. Dart calls {@link
 * WhereaboutsBridge} through JNI, not a platform channel; the plugin only hands
 * it the application context.
 */
public final class WhereaboutsPlugin implements FlutterPlugin {
  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    WhereaboutsBridge.context = binding.getApplicationContext();
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    // Only this engine's requests end; other engines' go on.
    WhereaboutsBridge.onEngineGone(binding.getEngineId());
  }
}
