package com.t_tech_app.whereabouts_geofence;

import android.content.Context;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import io.flutter.FlutterInjector;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.dart.DartExecutor;
import io.flutter.embedding.engine.loader.FlutterLoader;
import io.flutter.view.FlutterCallbackInformation;

/**
 * A headless Flutter engine running the Dart dispatcher, for events that come
 * while no app isolate receives them. Plugins are registered with it as with
 * the app's engine. Main thread only.
 */
final class BackgroundEngine implements Delivery.Background {
  @Nullable private FlutterEngine engine;

  @Override
  public boolean start(@NonNull Context context, long dispatcher) {
    if (engine != null) return true;
    FlutterLoader loader = FlutterInjector.instance().flutterLoader();
    loader.startInitialization(context);
    loader.ensureInitializationComplete(context, null);
    FlutterCallbackInformation info =
        FlutterCallbackInformation.lookupCallbackInformation(dispatcher);
    if (info == null) return false;
    // The engine registers the plugins, ours too: not an app start.
    WhereaboutsGeofencePlugin.registeredAgain = true;
    FlutterEngine headless = new FlutterEngine(context);
    headless
        .getDartExecutor()
        .executeDartCallback(
            new DartExecutor.DartCallback(context.getAssets(), loader.findAppBundlePath(), info));
    engine = headless;
    return true;
  }

  @Override
  public void stop() {
    FlutterEngine headless = engine;
    engine = null;
    if (headless != null) headless.destroy();
  }
}
