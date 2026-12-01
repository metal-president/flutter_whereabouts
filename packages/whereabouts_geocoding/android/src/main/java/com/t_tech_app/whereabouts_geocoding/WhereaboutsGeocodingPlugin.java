package com.t_tech_app.whereabouts_geocoding;

import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

/**
 * Registration entry point required by Flutter. Dart calls {@link WhereaboutsGeocodingBridge}
 * through JNI, not a platform channel; the plugin only hands it the application context.
 */
public final class WhereaboutsGeocodingPlugin implements FlutterPlugin {
  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    WhereaboutsGeocodingBridge.context = binding.getApplicationContext();
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    // Only this engine's requests end, without results; other engines' go on.
    WhereaboutsGeocodingBridge.detach(binding.getEngineId());
  }
}
