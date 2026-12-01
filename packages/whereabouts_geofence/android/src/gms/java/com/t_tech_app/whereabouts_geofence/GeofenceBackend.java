package com.t_tech_app.whereabouts_geofence;

import android.annotation.SuppressLint;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.location.Location;
import android.os.Build;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import com.google.android.gms.common.ConnectionResult;
import com.google.android.gms.common.GoogleApiAvailability;
import com.google.android.gms.common.api.ApiException;
import com.google.android.gms.location.CurrentLocationRequest;
import com.google.android.gms.location.Geofence;
import com.google.android.gms.location.GeofenceStatusCodes;
import com.google.android.gms.location.GeofencingClient;
import com.google.android.gms.location.GeofencingEvent;
import com.google.android.gms.location.GeofencingRequest;
import com.google.android.gms.location.LocationServices;
import com.google.android.gms.location.Priority;
import com.google.android.gms.tasks.Task;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import org.json.JSONException;
import org.json.JSONObject;

/**
 * Geofencing with Google Play services. Compiled when the Gradle property
 * {@code whereabouts.useGms} is {@code true} (the default). Main thread only.
 *
 * <p>The stored geofences are the truth; {@link #sync} brings the system's
 * registrations in line with them. With more geofences than the system allows,
 * the nearest ones are registered, plus a boundary region (see {@link
 * Rotation}); leaving the boundary chooses again.
 */
final class GeofenceBackend {
  static final boolean USES_GMS = true;

  /** The geofence limit of Google Play services for an app. */
  static final int SYSTEM_LIMIT = 100;

  /** How long a position for choosing the geofences is waited for. */
  static final long POSITION_MILLIS = 20_000;

  private GeofenceBackend() {}

  /** {@code playServicesUnavailable} when Google Play services cannot be used, else null. */
  @Nullable
  static String unavailableReason(@NonNull Context context) {
    int status = GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(context);
    return status == ConnectionResult.SUCCESS ? null : "playServicesUnavailable";
  }

  /**
   * Stores {@code specs}, replacing those with the same ids, and registers them.
   * All or none: on failure the stored geofences are put back.
   */
  static void add(
      @NonNull Context context,
      @NonNull List<GeofenceSpec> specs,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    GeofenceStore store = new GeofenceStore(context);
    Map<String, GeofenceSpec> previous = store.geofences();
    Map<String, GeofenceSpec> next = new LinkedHashMap<>(previous);
    Set<String> ids = new LinkedHashSet<>();
    for (GeofenceSpec spec : specs) {
      // Moved to the end: the newest for the "newest" rotation.
      next.remove(spec.id);
      next.put(spec.id, spec);
      ids.add(spec.id);
    }
    if (next.size() > SYSTEM_LIMIT && store.rotation().equals(Rotation.NONE)) {
      result.finish(
          WhereaboutsGeofenceBridge.LIMIT,
          WhereaboutsGeofenceBridge.put(new JSONObject(), "limit", SYSTEM_LIMIT));
      return;
    }
    store.putGeofences(next);
    // Added again: whatever was known about being inside no longer holds.
    Set<String> held = store.heldExits();
    if (held.removeAll(ids)) store.putHeldExits(held);
    position(
        context,
        needsPosition(store, next.size()),
        position ->
            sync(
                context,
                position,
                ids,
                false,
                (code, fields) -> {
                  if (code != WhereaboutsGeofenceBridge.OK) {
                    // Read again: other requests may have changed it meanwhile.
                    Map<String, GeofenceSpec> now = store.geofences();
                    Set<String> replaced = new HashSet<>();
                    for (String id : ids) {
                      GeofenceSpec old = previous.get(id);
                      if (old != null) {
                        now.put(id, old);
                        replaced.add(id);
                      } else {
                        now.remove(id);
                      }
                    }
                    store.putGeofences(now);
                    syncQuietly(context, position, replaced);
                  }
                  result.finish(code, fields);
                }));
  }

  /** Forgets the geofences with {@code ids} and unregisters them. */
  static void remove(
      @NonNull Context context,
      @NonNull List<String> ids,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    GeofenceStore store = new GeofenceStore(context);
    Map<String, GeofenceSpec> geofences = store.geofences();
    // Removed from the store first: a geofence the system still reports is
    // ignored.
    for (String id : ids) geofences.remove(id);
    store.putGeofences(geofences);
    if (unavailableReason(context) != null) {
      result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
      return;
    }
    position(
        context,
        needsPosition(store, geofences.size()),
        position -> sync(context, position, Collections.emptySet(), false, result));
  }

  /** Forgets every geofence and unregisters them all. */
  static void removeAll(
      @NonNull Context context, @NonNull WhereaboutsGeofenceBridge.Result result) {
    GeofenceStore store = new GeofenceStore(context);
    store.putGeofences(new LinkedHashMap<>());
    if (unavailableReason(context) != null) {
      store.putMonitored(Collections.emptySet(), null);
      result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
      return;
    }
    try {
      complete(
          client(context).removeGeofences(pendingIntent(context)),
          (code, fields) -> {
            if (code == WhereaboutsGeofenceBridge.OK) {
              store.putMonitored(Collections.emptySet(), null);
            }
            result.finish(code, fields);
          });
    } catch (RuntimeException e) {
      result.finish(WhereaboutsGeofenceBridge.FAILED, WhereaboutsGeofenceBridge.message(e.toString()));
    }
  }

  /**
   * Registers the stored geofences again, without initial triggers: the
   * system has dropped them (restart, update). Failures (no permission,
   * location off) are ignored: the next app start tries again.
   */
  static void registerAgain(@NonNull Context context, @NonNull Runnable done) {
    GeofenceStore store = new GeofenceStore(context);
    Map<String, GeofenceSpec> geofences = store.geofences();
    if (geofences.isEmpty()
        || unavailableReason(context) != null
        || WhereaboutsGeofenceBridge.missingPermission(context) != null) {
      done.run();
      return;
    }
    position(
        context,
        needsPosition(store, geofences.size()),
        position -> sync(context, position, Collections.emptySet(), true, (code, f) -> done.run()));
  }

  /** Sets the rotation mode and chooses the monitored geofences again. */
  static void setRotation(
      @NonNull Context context,
      @NonNull String mode,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    GeofenceStore store = new GeofenceStore(context);
    int count = store.geofences().size();
    if (mode.equals(Rotation.NONE) && count > SYSTEM_LIMIT) {
      result.finish(
          WhereaboutsGeofenceBridge.LIMIT,
          WhereaboutsGeofenceBridge.put(new JSONObject(), "limit", SYSTEM_LIMIT));
      return;
    }
    store.putRotation(mode);
    if (count == 0 || unavailableReason(context) != null) {
      result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
      return;
    }
    position(
        context,
        needsPosition(store, count),
        position -> sync(context, position, Collections.emptySet(), false, result));
  }

  /** Whether choosing needs the device's position: nearest rotation beyond the limit. */
  private static boolean needsPosition(@NonNull GeofenceStore store, int count) {
    return count > SYSTEM_LIMIT && store.rotation().equals(Rotation.NEAREST);
  }

  private static void syncQuietly(
      @NonNull Context context, @Nullable double[] position, @NonNull Set<String> replace) {
    sync(context, position, replace, false, (code, fields) -> {});
  }

  /**
   * Registers the geofences that {@link Rotation} chooses and unregisters the
   * others.
   *
   * @param fresh ids registered again even if already registered, with their
   *     own initialTrigger: geofences the app has just added.
   * @param again when true, the system has dropped every registration: all
   *     chosen geofences are registered, without initial triggers.
   */
  static void sync(
      @NonNull Context context,
      @Nullable double[] position,
      @NonNull Set<String> fresh,
      boolean again,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    GeofenceStore store = new GeofenceStore(context);
    Map<String, GeofenceSpec> all = store.geofences();
    String mode = store.rotation();
    boolean nearest = mode.equals(Rotation.NEAREST);
    if (position == null && nearest) position = store.lastCenter();
    Rotation.Selection selection = Rotation.select(all.values(), SYSTEM_LIMIT, position, mode);
    Set<String> current = again ? new HashSet<>() : store.monitored();
    boolean hadBoundary = !again && store.hasBoundary();

    List<String> gone = new ArrayList<>();
    for (String id : current) if (!selection.ids.contains(id)) gone.add(id);
    // No longer monitored, so far away: no exit is held back any more.
    Set<String> held = store.heldExits();
    if (held.removeAll(gone)) store.putHeldExits(held);
    if (hadBoundary && selection.boundary == null) gone.add(Rotation.BOUNDARY_ID);
    List<Geofence> initial = new ArrayList<>();
    List<Geofence> quiet = new ArrayList<>();
    for (String id : selection.ids) {
      GeofenceSpec spec = all.get(id);
      if (spec == null) continue;
      if (fresh.contains(id)) {
        (spec.initialTrigger && !again ? initial : quiet).add(build(spec));
      } else if (!current.contains(id)) {
        // Chosen now by the nearest rotation: if the device is inside, that is
        // a real entry, so it is reported. After a restart, or chosen by
        // another mode, nothing is reported.
        (again || !nearest ? quiet : initial).add(build(spec));
      }
    }
    List<Geofence> boundary = new ArrayList<>();
    if (selection.boundary != null) {
      Rotation.Boundary b = selection.boundary;
      boundary.add(
          new Geofence.Builder()
              .setRequestId(Rotation.BOUNDARY_ID)
              .setCircularRegion(b.latitude, b.longitude, (float) b.radius)
              .setExpirationDuration(Geofence.NEVER_EXPIRE)
              .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_EXIT)
              .build());
    }
    Runnable save =
        () -> {
          store.putMonitored(new LinkedHashSet<>(selection.ids), selection.boundary);
        };
    removeIds(
        context,
        gone,
        (code, fields) -> {
          if (code != WhereaboutsGeofenceBridge.OK) {
            result.finish(code, fields);
            return;
          }
          addGroup(
              context,
              initial,
              GeofencingRequest.INITIAL_TRIGGER_ENTER | GeofencingRequest.INITIAL_TRIGGER_DWELL,
              (code2, fields2) -> {
                if (code2 != WhereaboutsGeofenceBridge.OK) {
                  result.finish(code2, fields2);
                  return;
                }
                addGroup(
                    context,
                    quiet,
                    0,
                    (code3, fields3) -> {
                      if (code3 != WhereaboutsGeofenceBridge.OK) {
                        result.finish(code3, fields3);
                        return;
                      }
                      // With an initial exit: a device already outside (the
                      // position was out of date) chooses again at once.
                      addGroup(
                          context,
                          boundary,
                          GeofencingRequest.INITIAL_TRIGGER_EXIT,
                          (code4, fields4) -> {
                            if (code4 == WhereaboutsGeofenceBridge.OK) save.run();
                            result.finish(code4, fields4);
                          });
                    });
              });
        });
  }

  private static void removeIds(
      @NonNull Context context,
      @NonNull List<String> ids,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    if (ids.isEmpty()) {
      result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
      return;
    }
    try {
      complete(client(context).removeGeofences(ids), result);
    } catch (RuntimeException e) {
      result.finish(WhereaboutsGeofenceBridge.FAILED, WhereaboutsGeofenceBridge.message(e.toString()));
    }
  }

  private static void addGroup(
      @NonNull Context context,
      @NonNull List<Geofence> geofences,
      int initialTrigger,
      @NonNull WhereaboutsGeofenceBridge.Result result) {
    if (geofences.isEmpty()) {
      result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
      return;
    }
    GeofencingRequest request =
        new GeofencingRequest.Builder()
            .setInitialTrigger(initialTrigger)
            .addGeofences(geofences)
            .build();
    try {
      complete(client(context).addGeofences(request, pendingIntent(context)), result);
    } catch (SecurityException e) {
      result.finish(
          WhereaboutsGeofenceBridge.PERMISSION_MISSING,
          WhereaboutsGeofenceBridge.permission("always"));
    } catch (RuntimeException e) {
      result.finish(WhereaboutsGeofenceBridge.FAILED, WhereaboutsGeofenceBridge.message(e.toString()));
    }
  }

  /** Receives a position, or null. */
  interface PositionCallback {
    void onPosition(@Nullable double[] position);
  }

  /**
   * The last known position, when {@code needed} (rotation). Without one, a
   * new position is asked for, and once it comes the geofences are chosen
   * again with it.
   */
  @SuppressLint("MissingPermission")
  private static void position(
      @NonNull Context context, boolean needed, @NonNull PositionCallback callback) {
    if (!needed) {
      callback.onPosition(null);
      return;
    }
    try {
      LocationServices.getFusedLocationProviderClient(context)
          .getLastLocation()
          .addOnCompleteListener(
              t -> {
                Location l = t.isSuccessful() ? t.getResult() : null;
                if (l != null) {
                  callback.onPosition(new double[] {l.getLatitude(), l.getLongitude()});
                  return;
                }
                callback.onPosition(null);
                freshPosition(
                    context,
                    Priority.PRIORITY_BALANCED_POWER_ACCURACY,
                    POSITION_MILLIS,
                    fix -> {
                      if (fix != null) {
                        syncQuietly(
                            context,
                            new double[] {fix.getLatitude(), fix.getLongitude()},
                            Collections.emptySet());
                      }
                    });
              });
    } catch (RuntimeException e) {
      callback.onPosition(null);
    }
  }

  /** Receives a fix, or null. */
  interface FixCallback {
    void onFix(@Nullable Location fix);
  }

  @SuppressLint("MissingPermission")
  private static void freshPosition(
      @NonNull Context context, int priority, long durationMillis, @NonNull FixCallback callback) {
    CurrentLocationRequest request =
        new CurrentLocationRequest.Builder()
            .setPriority(priority)
            .setDurationMillis(durationMillis)
            .setMaxUpdateAgeMillis(0)
            .build();
    try {
      LocationServices.getFusedLocationProviderClient(context)
          .getCurrentLocation(request, null)
          .addOnCompleteListener(t -> callback.onFix(t.isSuccessful() ? t.getResult() : null));
    } catch (RuntimeException e) {
      callback.onFix(null);
    }
  }

  /** Receives the events of a broadcast, without {@code seq}; possibly none. */
  interface EventsCallback {
    void onEvents(@NonNull List<JSONObject> events);
  }

  /**
   * Handles a broadcast from Google Play services: chooses the geofences
   * again when the device left the boundary, checks exits with the
   * geofences' exit checks, and passes on one event for each triggering
   * geofence that is still stored and reports the transition. An enter of a
   * geofence whose exit was held back is not passed on: the device counted as
   * inside. {@code callback} is called once.
   */
  static void handle(
      @NonNull Context context, @NonNull Intent intent, @NonNull EventsCallback callback) {
    GeofencingEvent event = GeofencingEvent.fromIntent(intent);
    // Errors, such as GEOFENCE_NOT_AVAILABLE when location is turned off, mean
    // that the system dropped the geofences: the next app start or device
    // restart registers them again.
    if (event == null || event.hasError()) {
      callback.onEvents(Collections.emptyList());
      return;
    }
    String transition =
        switch (event.getGeofenceTransition()) {
          case Geofence.GEOFENCE_TRANSITION_ENTER -> "enter";
          case Geofence.GEOFENCE_TRANSITION_EXIT -> "exit";
          case Geofence.GEOFENCE_TRANSITION_DWELL -> "dwell";
          default -> null;
        };
    List<Geofence> triggering = event.getTriggeringGeofences();
    if (transition == null || triggering == null) {
      callback.onEvents(Collections.emptyList());
      return;
    }
    Location location = event.getTriggeringLocation();
    GeofenceStore store = new GeofenceStore(context);
    Map<String, GeofenceSpec> stored = store.geofences();
    Set<String> held = store.heldExits();
    boolean heldChanged = false;
    boolean boundary = false;
    List<GeofenceSpec> report = new ArrayList<>();
    List<GeofenceSpec> check = new ArrayList<>();
    for (Geofence g : triggering) {
      if (Rotation.BOUNDARY_ID.equals(g.getRequestId())) {
        boundary = true;
        continue;
      }
      GeofenceSpec spec = stored.get(g.getRequestId());
      if (spec == null) continue;
      if (!transition.equals("dwell") && held.remove(spec.id)) {
        heldChanged = true;
        // Back inside after an exit that was held back: not reported.
        if (transition.equals("enter")) continue;
      }
      if (!spec.reports(transition)) continue;
      if (transition.equals("exit") && spec.checkExit && !surelyOutside(spec, location)) {
        check.add(spec);
      } else {
        report.add(spec);
      }
    }
    if (heldChanged) store.putHeldExits(held);
    Runnable finish = () -> confirm(context, check, location, report, transition, callback);
    if (!boundary) {
      finish.run();
    } else if (location != null) {
      syncQuietlyThen(
          context, new double[] {location.getLatitude(), location.getLongitude()}, finish);
    } else {
      freshPosition(
          context,
          Priority.PRIORITY_BALANCED_POWER_ACCURACY,
          POSITION_MILLIS,
          fix -> {
            if (fix == null) {
              finish.run();
            } else {
              syncQuietlyThen(context, new double[] {fix.getLatitude(), fix.getLongitude()}, finish);
            }
          });
    }
  }

  private static void syncQuietlyThen(
      @NonNull Context context, @NonNull double[] position, @NonNull Runnable then) {
    sync(context, position, Collections.emptySet(), false, (code, fields) -> then.run());
  }

  private static boolean surelyOutside(@NonNull GeofenceSpec spec, @Nullable Location l) {
    return l != null
        && l.hasAccuracy()
        && Rotation.surelyOutside(spec, l.getLatitude(), l.getLongitude(), l.getAccuracy());
  }

  /**
   * Checks the exits in {@code check} with a new precise position: reported
   * when it is past the margin outside the region, or when no position comes
   * and {@code reportIfUnknown} is set. Otherwise the exit is held back: the
   * device counts as inside, and the geofence is registered again so that the
   * system reports the next transition.
   */
  private static void confirm(
      @NonNull Context context,
      @NonNull List<GeofenceSpec> check,
      @Nullable Location trigger,
      @NonNull List<GeofenceSpec> report,
      @NonNull String transition,
      @NonNull EventsCallback callback) {
    if (check.isEmpty()) {
      callback.onEvents(events(report, transition, trigger));
      return;
    }
    long timeout = 0;
    for (GeofenceSpec spec : check) timeout = Math.max(timeout, spec.checkTimeoutMillis);
    freshPosition(
        context,
        Priority.PRIORITY_HIGH_ACCURACY,
        timeout,
        fix -> {
          List<GeofenceSpec> confirmed = new ArrayList<>();
          List<Geofence> rearm = new ArrayList<>();
          GeofenceStore store = new GeofenceStore(context);
          Set<String> held = store.heldExits();
          for (GeofenceSpec spec : check) {
            boolean outside =
                fix == null
                    ? spec.reportIfUnknown
                    : Rotation.outside(spec, fix.getLatitude(), fix.getLongitude());
            if (outside) {
              confirmed.add(spec);
            } else {
              held.add(spec.id);
              rearm.add(build(spec));
            }
          }
          if (!rearm.isEmpty()) store.putHeldExits(held);
          List<JSONObject> events = events(report, transition, trigger);
          events.addAll(events(confirmed, transition, fix != null ? fix : trigger));
          // Registered again without an initial trigger: the system reports
          // the next transition, an exit (checked again) or an enter (not
          // reported, since the device counts as inside).
          addGroup(context, rearm, 0, (code, fields) -> callback.onEvents(events));
        });
  }

  @NonNull
  private static List<JSONObject> events(
      @NonNull List<GeofenceSpec> specs,
      @NonNull String transition,
      @Nullable Location l) {
    JSONObject location = location(l);
    long now = System.currentTimeMillis();
    List<JSONObject> result = new ArrayList<>();
    for (GeofenceSpec spec : specs) {
      try {
        JSONObject e =
            new JSONObject()
                .put("id", spec.id)
                .put("transition", transition)
                .put("timestamp", now);
        if (location != null) e.put("location", location);
        result.add(e);
      } catch (JSONException ignored) {
        // Only thrown for invalid numbers.
      }
    }
    return result;
  }

  @Nullable
  private static JSONObject location(@Nullable Location l) {
    if (l == null) return null;
    try {
      return new JSONObject()
          .put("latitude", l.getLatitude())
          .put("longitude", l.getLongitude())
          .put("accuracy", l.hasAccuracy() ? (Object) (double) l.getAccuracy() : JSONObject.NULL)
          .put("timestamp", l.getTime());
    } catch (JSONException e) {
      return null;
    }
  }

  @NonNull
  private static Geofence build(@NonNull GeofenceSpec spec) {
    int transitions = 0;
    if (spec.enter) transitions |= Geofence.GEOFENCE_TRANSITION_ENTER;
    if (spec.exit) transitions |= Geofence.GEOFENCE_TRANSITION_EXIT;
    Geofence.Builder builder =
        new Geofence.Builder()
            .setRequestId(spec.id)
            .setCircularRegion(spec.latitude, spec.longitude, (float) spec.radius)
            .setExpirationDuration(Geofence.NEVER_EXPIRE);
    if (spec.dwellMillis > 0) {
      transitions |= Geofence.GEOFENCE_TRANSITION_DWELL;
      builder.setLoiteringDelay((int) Math.min(spec.dwellMillis, Integer.MAX_VALUE));
    }
    return builder.setTransitionTypes(transitions).build();
  }

  @NonNull
  private static GeofencingClient client(@NonNull Context context) {
    return LocationServices.getGeofencingClient(context);
  }

  /** The broadcast for {@link GeofenceReceiver}; mutable, the system adds the event. */
  @NonNull
  private static PendingIntent pendingIntent(@NonNull Context context) {
    int flags = PendingIntent.FLAG_UPDATE_CURRENT;
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) flags |= PendingIntent.FLAG_MUTABLE;
    Intent intent = new Intent(context, GeofenceReceiver.class);
    return PendingIntent.getBroadcast(context, 0, intent, flags);
  }

  private static void complete(
      @NonNull Task<Void> task, @NonNull WhereaboutsGeofenceBridge.Result result) {
    task.addOnCompleteListener(
        t -> {
          if (t.isSuccessful()) {
            result.finish(WhereaboutsGeofenceBridge.OK, new JSONObject());
          } else {
            failed(t.getException(), result);
          }
        });
  }

  private static void failed(
      @Nullable Exception e, @NonNull WhereaboutsGeofenceBridge.Result result) {
    if (e instanceof SecurityException) {
      result.finish(
          WhereaboutsGeofenceBridge.PERMISSION_MISSING,
          WhereaboutsGeofenceBridge.permission("always"));
      return;
    }
    if (e instanceof ApiException api) {
      switch (api.getStatusCode()) {
        case GeofenceStatusCodes.GEOFENCE_NOT_AVAILABLE -> {
          result.finish(
              WhereaboutsGeofenceBridge.UNAVAILABLE,
              WhereaboutsGeofenceBridge.put(
                  WhereaboutsGeofenceBridge.message(
                      "Geofencing is not available: location is off, or Google Location"
                          + " Accuracy is off."),
                  "reason",
                  "serviceDisabled"));
          return;
        }
        case GeofenceStatusCodes.GEOFENCE_TOO_MANY_GEOFENCES -> {
          result.finish(
              WhereaboutsGeofenceBridge.LIMIT,
              WhereaboutsGeofenceBridge.put(new JSONObject(), "limit", SYSTEM_LIMIT));
          return;
        }
        case GeofenceStatusCodes.GEOFENCE_INSUFFICIENT_LOCATION_PERMISSION -> {
          result.finish(
              WhereaboutsGeofenceBridge.PERMISSION_MISSING,
              WhereaboutsGeofenceBridge.permission("always"));
          return;
        }
        default -> {
          String text = GeofenceStatusCodes.getStatusCodeString(api.getStatusCode());
          result.finish(
              WhereaboutsGeofenceBridge.FAILED,
              WhereaboutsGeofenceBridge.message("Google Play services: " + text));
          return;
        }
      }
    }
    result.finish(
        WhereaboutsGeofenceBridge.FAILED,
        WhereaboutsGeofenceBridge.message(e == null ? "Geofencing failed." : e.toString()));
  }
}
