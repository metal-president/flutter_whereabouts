package com.t_tech_app.whereabouts_geofence;

import androidx.annotation.NonNull;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

/**
 * Registration entry point required by Flutter. Dart calls {@link
 * WhereaboutsGeofenceBridge} through JNI, not a platform channel; the plugin
 * hands it the application context and, once per process, registers the
 * stored geofences again (the system drops them when the app is updated or
 * force stopped, and when the data of Google Play services is cleared; it may
 * when location is turned off).
 */
public final class WhereaboutsGeofencePlugin implements FlutterPlugin {
  /**
   * Whether this process has registered the geofences again, or must not:
   * the background engine sets it, so that an event does not register every
   * geofence again.
   */
  static boolean registeredAgain;

  @Override
  public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
    WhereaboutsGeofenceBridge.init(binding.getApplicationContext());
    if (!registeredAgain) {
      registeredAgain = true;
      GeofenceBackend.registerAgain(binding.getApplicationContext(), () -> {});
    }
  }

  @Override
  public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
    // Events sent to this engine's isolate go to another receiver.
    WhereaboutsGeofenceBridge.detach(binding.getEngineId());
  }
}
