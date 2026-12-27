package com.t_tech_app.whereabouts_geofence;

import android.content.Context;
import android.content.Intent;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.json.JSONObject;

/**
 * The backend of builds without Google Play services ({@code
 * whereabouts.useGms=false}): Android itself has no geofencing API, so
 * geofencing is unavailable and nothing references Play services classes.
 */
final class GeofenceBackend {
  static final boolean USES_GMS = false;

  /** No system geofencing: no limit to report beyond the package's. */
  static final int SYSTEM_LIMIT = 0;

  private GeofenceBackend() {}

  @Nullable
  static String unavailableReason(@NonNull Context context) {
    return "playServicesUnavailable";
  }

  /** Nothing is registered: this build has no geofencing. */
  static void locationChanged() {}

  static void add(
      @NonNull Context context,
      @NonNull List<GeofenceSpec> specs,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    result.finish(
        WhereaboutsGeofenceBridge.UNAVAILABLE,
        WhereaboutsGeofenceBridge.unavailable("playServicesUnavailable"));
  }

  static void remove(
      @NonNull Context context,
      @NonNull List<String> ids,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    GeofenceStore store = new GeofenceStore(context);
    Map<String, GeofenceSpec> geofences = store.geofences();
    for (String id : ids) geofences.remove(id);
    store.putGeofences(geofences);
    result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
  }

  static void removeAll(
      @NonNull Context context, @NonNull WhereaboutsGeofenceBridge.Result result) {
    new GeofenceStore(context).putGeofences(new LinkedHashMap<>());
    result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
  }

  static void setRotation(
      @NonNull Context context,
      @NonNull String mode,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    new GeofenceStore(context).putRotation(mode);
    result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
  }

  static void registerAgain(@NonNull Context context, @NonNull Runnable done) {
    done.run();
  }

  /** Receives the events of a broadcast. */
  interface EventsCallback {
    void onEvents(@NonNull List<JSONObject> events);
  }

  static void handle(
      @NonNull Context context,
      @NonNull Intent intent,
      @NonNull Delivery.Hold hold,
      @NonNull EventsCallback callback) {
    callback.onEvents(Collections.emptyList());
  }
}
